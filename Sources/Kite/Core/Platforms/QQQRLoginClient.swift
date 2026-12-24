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
        case cookieIncomplete

        var errorDescription: String? {
            switch self {
            case .badResponse:
                return String(localized: "QQ登录接口返回异常，请重试")
            case .missingQRSig:
                return String(localized: "未能获取登录二维码，请重试")
            case .cookieIncomplete:
                return String(localized: "扫码成功但未拿到完整登录态，请重试")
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
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.timeoutIntervalForRequest = 15
        cookieStorage = configuration.httpCookieStorage ?? .shared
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

    /// After a successful scan, walks the `check_sig` jump and the QQ
    /// Connect authorize redirect for the QQ Music app, then assembles
    /// the resulting y.qq.com cookie header for the Keychain.
    func exchangeCookie(jumpURL: URL) async throws -> String {
        _ = try? await get(jumpURL)

        var authorize = URLComponents(
            string: "https://graph.qq.com/oauth2.0/authorize")!
        authorize.queryItems = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: Self.thirdPartyAppID),
            .init(name: "redirect_uri",
                  value: "https://y.qq.com/portal/wx_redirect.html"
                      + "?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F"),
            .init(name: "scope", value: "get_user_info,get_app_friends"),
            .init(name: "state", value: "state"),
        ]
        _ = try? await get(authorize.url!)
        _ = try? await get(URL(string: "https://y.qq.com/")!)

        let fields = Self.qqCookieFields(
            from: (cookieStorage.cookies ?? []).map {
                (name: $0.name, value: $0.value, domain: $0.domain)
            })
        let header = Self.cookieHeader(from: fields)
        guard PlatformAccountStore.isPlausibleQQCookie(header) else {
            await logFailure("QQ扫码登录：换取登录态不完整")
            throw LoginError.cookieIncomplete
        }
        return header
    }

    // MARK: - Transport

    private func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/537.36 (KHTML, like Gecko) "
                + "Chrome/120.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse,
               !(200..<400).contains(http.statusCode) {
                throw LoginError.badResponse
            }
            return data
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
}
