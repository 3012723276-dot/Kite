import Foundation

/// QQ Music QR-code login via QQ Connect's public ptlogin flow — the
/// same one the y.qq.com web player uses when you click 登录:
///
/// 1. `ptqrshow` returns the QR image and sets the `qrsig` cookie.
/// 2. `ptqrlogin` is polled with `ptqrtoken = hash33(qrsig)`; the
///    `ptuiCB(...)` payload reports waiting / scanned / expired /
///    success (with a `check_sig` jump URL).
/// 3. Following the jump URL plus the QQ Connect OAuth authorize step
///    for the QQ Music app lands on y.qq.com with a usable web cookie
///    (`uin` + `p_skey`/`qm_keyst`), which `PlatformAccountStore`
///    keeps in the Keychain for `QQMusicClient`.
///
/// Reimplemented from the publicly documented parameter shapes; no
/// third-party code. Cookies and tokens never enter the run log.
final class QQQRLoginClient {
    // QQ Music web app identifiers (public, shipped in y.qq.com pages).
    static let appID = "716027609"
    static let daid = "383"
    static let thirdPartyAppID = "100497308"

    enum LoginError: LocalizedError {
        case badResponse
        case missingQRSig
        /// Stage-tagged so a failure says where the chain broke:
        /// check_sig (no p_skey), authorize (no code), exchange
        /// (musicu refused the code), cookie (nothing usable).
        case stageFailed(String)

        var errorDescription: String? {
            switch self {
            case .badResponse:
                return String(localized: "QQ登录接口返回异常，请重试")
            case .missingQRSig:
                return String(localized: "未能获取登录二维码，请重试")
            case .stageFailed(let stage):
                return String(
                    format: String(localized:
                        "扫码成功但登录未完成（卡在 %@），请重试"),
                    stage)
            }
        }
    }

    enum PollStatus: Equatable {
        case waiting
        case scanned(nickname: String?)
        case expired
        case success(jumpURL: URL, nickname: String?)
        case failed(message: String)
    }

    private let session: URLSession
    private let cookieStorage: HTTPCookieStorage
    private var loginSig: String = ""

    init() {
        // Explicit storage: an ephemeral configuration's implicit
        // cookie jar is not reliably the one readable afterwards,
        // which silently dropped the check_sig p_skey/uin cookies
        // (Beta8: every scan ended in "未拿到完整登录态").
        cookieStorage = HTTPCookieStorage()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = cookieStorage
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.timeoutIntervalForRequest = 15
        session = URLSession(configuration: configuration)
    }

    // MARK: - Flow

    /// Fetches a fresh QR code image; returns it with the `qrsig`
    /// token the poll loop needs.
    func fetchQRCode() async throws -> (imageData: Data, qrsig: String) {
        // The xlogin page seeds `pt_login_sig`, which ptqrlogin echoes
        // back as `login_sig`. Best-effort: polling also works empty.
        var page = URLComponents(
            string: "https://xui.ptlogin2.qq.com/cgi-bin/xlogin")!
        page.queryItems = [
            .init(name: "appid", value: Self.appID),
            .init(name: "daid", value: Self.daid),
            .init(name: "style", value: "33"),
            .init(name: "login_text", value: "授权并登录"),
            .init(name: "hide_title_bar", value: "1"),
            .init(name: "hide_border", value: "1"),
            .init(name: "target", value: "self"),
            .init(name: "s_url",
                  value: "https://graph.qq.com/oauth2.0/login_jump"),
            .init(name: "pt_3rd_aid", value: Self.thirdPartyAppID),
        ]
        _ = try? await get(page.url!)
        loginSig = cookieValue(named: "pt_login_sig") ?? ""

        var components = URLComponents(
            string: "https://ssl.ptlogin2.qq.com/ptqrshow")!
        components.queryItems = [
            .init(name: "appid", value: Self.appID),
            .init(name: "e", value: "2"),
            .init(name: "l", value: "M"),
            .init(name: "s", value: "3"),
            .init(name: "d", value: "72"),
            .init(name: "v", value: "4"),
            .init(name: "t", value: String(Double.random(in: 0..<1))),
            .init(name: "daid", value: Self.daid),
            .init(name: "pt_3rd_aid", value: Self.thirdPartyAppID),
            .init(name: "u1",
                  value: "https://graph.qq.com/oauth2.0/login_jump"),
        ]
        let data = try await get(components.url!)
        guard let qrsig = cookieValue(named: "qrsig"), !qrsig.isEmpty else {
            await logFailure("QQ扫码登录：ptqrshow 未返回 qrsig")
            throw LoginError.missingQRSig
        }
        guard !data.isEmpty else { throw LoginError.badResponse }
        return (data, qrsig)
    }

    /// One poll of the QR state.
    func poll(qrsig: String) async throws -> PollStatus {
        var components = URLComponents(
            string: "https://ssl.ptlogin2.qq.com/ptqrlogin")!
        let millis = Int64(Date().timeIntervalSince1970 * 1000)
        components.queryItems = [
            .init(name: "u1",
                  value: "https://graph.qq.com/oauth2.0/login_jump"),
            .init(name: "ptqrtoken",
                  value: String(Self.ptqrToken(qrsig: qrsig))),
            .init(name: "ptredirect", value: "0"),
            .init(name: "h", value: "1"),
            .init(name: "t", value: "1"),
            .init(name: "g", value: "1"),
            .init(name: "from_ui", value: "1"),
            .init(name: "ptlang", value: "2052"),
            .init(name: "action", value: "0-0-\(millis)"),
            .init(name: "js_ver", value: "20102616"),
            .init(name: "js_type", value: "1"),
            .init(name: "login_sig", value: loginSig),
            .init(name: "pt_uistyle", value: "40"),
            .init(name: "aid", value: Self.appID),
            .init(name: "daid", value: Self.daid),
            .init(name: "pt_3rd_aid", value: Self.thirdPartyAppID),
        ]
        let data = try await get(components.url!)
        let text = String(data: data, encoding: .utf8) ?? ""
        return Self.parsePollResponse(text)
    }

    /// After a successful scan: check_sig plants `uin`/`p_skey`,
    /// QQ Connect authorize (POST, signed with g_tk from p_skey)
    /// redirects back with a one-time `code`, and musicu's
    /// QQConnectLogin trades that code for the QQ Music session key
    /// (`qm_keyst`). If the code trade fails but uin+p_skey are
    /// present, that cookie alone still logs in (requests carry a
    /// g_tk derived from p_skey), so it is kept as a fallback.
    func exchangeCookie(jumpURL: URL) async throws -> String {
        _ = try? await get(jumpURL)
        var fields = currentCookieFields()
        guard fields["uin"] != nil, let pSkey = fields["p_skey"] else {
            await logFailure("QQ扫码登录：check_sig 后缺少 uin/p_skey")
            throw LoginError.stageFailed("check_sig")
        }

        if let code = try? await authorizeCode(pSkey: pSkey),
           let credential = try? await exchangeCode(code) {
            for (key, value) in credential { fields[key] = value }
            await logFailure("QQ扫码登录：已换取 qm_keyst")
        } else {
            await logFailure("QQ扫码登录：authorize/换证未成功，回退 p_skey 登录态")
        }
        _ = try? await get(URL(string: "https://y.qq.com/")!)
        for (key, value) in currentCookieFields()
        where fields[key] == nil { fields[key] = value }

        let header = Self.cookieHeader(from: fields)
        guard PlatformAccountStore.isPlausibleQQCookie(header) else {
            await logFailure("QQ扫码登录：换取登录态不完整")
            throw LoginError.stageFailed("cookie")
        }
        return header
    }

    private func currentCookieFields() -> [String: String] {
        Self.qqCookieFields(
            from: (cookieStorage.cookies ?? []).map {
                (name: $0.name, value: $0.value, domain: $0.domain)
            })
    }

    /// QQ Connect authorize as the y.qq.com page performs it: a form
    /// POST signed with g_tk; success is a redirect chain ending on
    /// wx_redirect.html carrying `code=...`.
    private func authorizeCode(pSkey: String) async throws -> String {
        var request = URLRequest(
            url: URL(string: "https://graph.qq.com/oauth2.0/authorize")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded",
                         forHTTPHeaderField: "Content-Type")
        let form: [(String, String)] = [
            ("response_type", "code"),
            ("client_id", Self.thirdPartyAppID),
            ("redirect_uri",
             "https://y.qq.com/portal/wx_redirect.html"
                + "?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F"),
            ("scope", "get_user_info,get_app_friends"),
            ("state", "state"),
            ("switch", ""),
            ("from_ptlogin", "1"),
            ("src", "1"),
            ("update_auth", "1"),
            ("openapi", "1010_1030"),
            ("g_tk", String(Self.gTK(pSkey))),
            ("auth_time", String(Int64(Date().timeIntervalSince1970 * 1000))),
            ("ui", UUID().uuidString),
        ]
        request.httpBody = form.map {
            "\($0.0)=\(Self.formEncode($0.1))"
        }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await perform(request)
        if let url = response.url,
           let code = Self.queryValue("code", in: url) {
            return code
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        if let code = Self.codeInText(text) { return code }
        throw LoginError.stageFailed("authorize")
    }

    /// Trades the authorize code for the QQ Music session credential
    /// via musicu (the same call the web player makes after the
    /// wx_redirect landing).
    private func exchangeCode(_ code: String) async throws -> [String: String] {
        var request = URLRequest(
            url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let uin = currentCookieFields()["uin"]
            .map { $0.hasPrefix("o") ? String($0.dropFirst()) : $0 } ?? "0"
        let body: [String: Any] = [
            "comm": ["uin": Int(uin) ?? 0, "format": "json", "ct": 24,
                     "cv": 0, "g_tk": Self.gTK(
                        currentCookieFields()["p_skey"] ?? "")],
            "req": ["module": "music.login.LoginServer",
                    "method": "QQConnectLogin",
                    "param": ["code": code]],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await perform(request)
        guard let fields = Self.parseCredential(data) else {
            throw LoginError.stageFailed("exchange")
        }
        return fields
    }

    // MARK: - Transport

    private func get(_ url: URL) async throws -> Data {
        try await perform(URLRequest(url: url)).0
    }

    private func perform(
        _ base: URLRequest
    ) async throws -> (Data, HTTPURLResponse) {
        var request = base
        request.timeoutInterval = 15
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/537.36 (KHTML, like Gecko) "
                + "Chrome/120.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<400).contains(http.statusCode) else {
                throw LoginError.badResponse
            }
            return (data, http)
        } catch {
            await logFailure(
                "QQ扫码登录请求失败：\(error.localizedDescription)")
            throw error
        }
    }

    private func cookieValue(named name: String) -> String? {
        (cookieStorage.cookies ?? []).first { $0.name == name }?.value
    }

    private func logFailure(_ message: String) async {
        await MainActor.run {
            RunLogStore.shared.log(message, level: .warning,
                                   category: "qqmusic")
        }
    }

    // MARK: - Pure helpers (testable)

    /// ptlogin's `hash33`: `e += (e << 5) + c` over the qrsig bytes,
    /// 32-bit wrapping, masked to a positive 31-bit token.
    nonisolated static func ptqrToken(qrsig: String) -> Int32 {
        var hash: Int32 = 0
        for byte in qrsig.utf8 {
            hash = hash &+ (hash << 5) &+ Int32(byte)
        }
        return hash & 0x7fff_ffff
    }

    /// Parses `ptuiCB('code','0','jumpURL','0','message','nickname')`.
    nonisolated static func parsePollResponse(_ text: String) -> PollStatus {
        let fields = quotedFields(in: text)
        guard let code = fields.first else {
            return .failed(message: String(localized: "QQ登录接口返回异常，请重试"))
        }
        let message = fields.count > 4 ? fields[4] : ""
        let nickname = fields.count > 5 && !fields[5].isEmpty
            ? fields[5] : nil
        switch code {
        case "0":
            guard fields.count > 2, let url = URL(string: fields[2]),
                  url.scheme == "https" else {
                return .failed(
                    message: String(localized: "QQ登录接口返回异常，请重试"))
            }
            return .success(jumpURL: url, nickname: nickname)
        case "65":
            return .expired
        case "66":
            return .waiting
        case "67":
            return .scanned(nickname: nickname)
        default:
            return .failed(message: message.isEmpty
                ? String(localized: "QQ登录失败，请重试") : message)
        }
    }

    /// Single-quoted fields of a ptuiCB payload, honoring `\'`/`\\`.
    nonisolated static func quotedFields(in text: String) -> [String] {
        var fields: [String] = []
        var current: String?
        var escaped = false
        for character in text {
            if escaped {
                current?.append(character)
                escaped = false
            } else if character == "\\", current != nil {
                escaped = true
            } else if character == "'" {
                if let field = current {
                    fields.append(field)
                    current = nil
                } else {
                    current = ""
                }
            } else {
                current?.append(character)
            }
        }
        return fields
    }

    /// Picks the cookies QQ Music requests need out of everything the
    /// login chain set, preferring y.qq.com-scoped values over
    /// .qq.com ones when a name appears twice.
    nonisolated static func qqCookieFields(
        from cookies: [(name: String, value: String, domain: String)]
    ) -> [String: String] {
        let wanted: Set<String> = [
            "uin", "p_uin", "skey", "p_skey", "p_lskey", "pt2gguin",
            "qm_keyst", "qqmusic_key", "qqmusic_uin", "login_type",
            "tmeLoginType", "psrf_qqopenid", "psrf_qqunionid",
            "psrf_qqaccess_token", "psrf_qqrefresh_token",
            "wxopenid", "wxunionid", "wxskey",
        ]
        var fields: [String: String] = [:]
        // Broad domains first so narrower ones overwrite.
        for cookie in cookies.sorted(by: { $0.domain.count < $1.domain.count })
        where wanted.contains(cookie.name) && !cookie.value.isEmpty
            && cookie.domain.hasSuffix("qq.com") {
            fields[cookie.name] = cookie.value
        }
        return fields
    }

    nonisolated static func cookieHeader(
        from fields: [String: String]
    ) -> String {
        fields.keys.sorted()
            .map { "\($0)=\(fields[$0] ?? "")" }
            .joined(separator: "; ")
    }

    /// QQ's g_tk hash (5381 seed) over a session key.
    nonisolated static func gTK(_ key: String) -> Int32 {
        var hash: Int32 = 5381
        for byte in key.utf8 {
            hash = hash &+ (hash << 5) &+ Int32(byte)
        }
        return hash & 0x7fff_ffff
    }

    nonisolated static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(
            withAllowedCharacters: allowed) ?? value
    }

    nonisolated static func queryValue(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == name }?.value
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Finds `code=...` inside an authorize HTML/JS landing page.
    nonisolated static func codeInText(_ text: String) -> String? {
        guard let range = text.range(of: "code=") else { return nil }
        let tail = text[range.upperBound...]
        let code = tail.prefix {
            $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-"
        }
        return code.count >= 8 ? String(code) : nil
    }

    /// Extracts the QQ Music credential from a QQConnectLogin reply,
    /// tolerantly: any nesting, musickey/qm_keyst + musicid/uin.
    nonisolated static func parseCredential(_ data: Data) -> [String: String]? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        var found: [String: String] = [:]
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                for (key, value) in dict {
                    let text = (value as? String)
                        ?? (value as? NSNumber)?.stringValue
                    if let text, !text.isEmpty {
                        switch key.lowercased() {
                        case "musickey", "qm_keyst", "qqmusic_key":
                            if found["qm_keyst"] == nil {
                                found["qm_keyst"] = text
                            }
                        case "musicid", "uin", "qqmusic_uin":
                            if found["uin"] == nil {
                                found["uin"] = text.hasPrefix("o")
                                    ? text : "o\(text)"
                            }
                        case "refresh_key":
                            found["psrf_qqrefresh_token"] = text
                        case "access_token":
                            found["psrf_qqaccess_token"] = text
                        default: break
                        }
                    }
                    walk(value)
                }
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(root)
        guard let key = found["qm_keyst"] else { return nil }
        found["qqmusic_key"] = key
        found["login_type"] = "1"
        return found
    }
}
