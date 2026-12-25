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
    /// QQ Music's WeChat Open Platform app id (public, shipped in
    /// y.qq.com pages) for the 微信扫码 channel.
    static let weChatAppID = "wx48db31d50e334801"

    enum LoginError: LocalizedError {
        case badResponse
        case network
        case httpStatus(Int)
        case missingQRSig
        case qrBadImage
        /// Stage-tagged so a failure says where the chain broke:
        /// check_sig (no p_skey), authorize (no code), exchange
        /// (musicu refused the code), cookie (nothing usable).
        case stageFailed(String)

        var errorDescription: String? {
            switch self {
            case .badResponse:
                return String(localized: "QQ登录接口返回异常，请重试")
            case .network:
                return String(localized: "获取二维码失败：网络请求未完成，请重试")
            case .httpStatus(let code):
                return String(
                    format: String(localized:
                        "获取二维码失败：接口返回 HTTP %lld，请重试"),
                    Int64(code))
            case .missingQRSig:
                return String(localized:
                    "获取二维码失败：接口未返回 qrsig，请重试")
            case .qrBadImage:
                return String(localized:
                    "获取二维码失败：返回的不是二维码图片，请重试")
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
    private let harvester = CookieHarvester()
    private var loginSig: String = ""

    init() {
        // Use the ephemeral configuration's own jar (Beta8 proved it
        // stores qrsig). A plain `HTTPCookieStorage()` assigned in
        // Beta9 never surfaced any cookie back, so the QR fetch
        // failed with missing qrsig before the code even appeared.
        // Redirect-hop Set-Cookie headers (check_sig's uin/p_skey)
        // are additionally harvested manually via the delegate, so
        // the exchange chain does not depend on jar read-back.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.timeoutIntervalForRequest = 15
        cookieStorage = configuration.httpCookieStorage ?? .shared
        cookieStorage.cookieAcceptPolicy = .always
        harvester.storage = cookieStorage
        session = URLSession(configuration: configuration,
                             delegate: harvester, delegateQueue: nil)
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
        _ = try? await get(page.url!, referer: Self.ptloginReferer)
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
        let (data, response) = try await perform(
            URLRequest(url: components.url!),
            referer: Self.ptloginReferer)
        // qrsig straight from this response's Set-Cookie first;
        // jar/harvested copies are only fallbacks.
        let headerQRSig = Self.setCookieFields(
            from: response.allHeaderFields, url: components.url!)
            .first { $0.name == "qrsig" }?.value
        guard let qrsig = headerQRSig ?? cookieValue(named: "qrsig"),
              !qrsig.isEmpty else {
            await logFailure("QQ扫码登录：ptqrshow 未返回 qrsig")
            throw LoginError.missingQRSig
        }
        guard Self.isImageData(data) else {
            await logFailure("QQ扫码登录：ptqrshow 返回非图片数据")
            throw LoginError.qrBadImage
        }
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
        let data = try await get(components.url!, referer: Self.ptloginReferer)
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
        // Stop at check_sig's 302 instead of following it into
        // login_jump: known-good ptlogin flows read uin/p_skey off
        // that first response (allow_redirects=False), and the
        // landing page can overwrite/delete the very cookies the
        // exchange needs. Only if p_skey is still missing do we
        // follow the Location once, as a fallback.
        var checkStatus: Int?
        var checkLocation: URL?
        do {
            let (_, response) = try await perform(
                URLRequest(url: jumpURL),
                referer: Self.ptloginReferer, stopRedirects: true)
            checkStatus = response.statusCode
            if let location = response.value(
                forHTTPHeaderField: "Location") {
                checkLocation = URL(string: location,
                                    relativeTo: jumpURL)?.absoluteURL
            }
        } catch LoginError.httpStatus(let code) {
            checkStatus = code
        } catch {
            await logFailure("QQ扫码登录：check_sig 网络请求未完成")
            throw LoginError.stageFailed("check_sig: network")
        }
        var fields = currentCookieFields()
        if fields["p_skey"] == nil, let checkLocation,
           checkLocation != jumpURL {
            _ = try? await get(checkLocation,
                               referer: Self.ptloginReferer)
            fields = currentCookieFields()
        }
        if fields["uin"] == nil,
           let uin = Self.resolvedUin(fields: fields, jumpURL: jumpURL) {
            fields["uin"] = uin
        }
        guard let pSkey = fields["p_skey"] else {
            let detail = checkStatus.map { "check_sig: no p_skey (HTTP \($0))" }
                ?? "check_sig: no p_skey"
            await logFailure("QQ扫码登录：\(detail)")
            throw LoginError.stageFailed(detail)
        }
        guard fields["uin"] != nil else {
            await logFailure("QQ扫码登录：check_sig 后无 uin")
            throw LoginError.stageFailed("check_sig: no uin")
        }

        if let code = try? await authorizeCode(pSkey: pSkey),
           let credential = try? await exchangeCode(code) {
            for (key, value) in credential { fields[key] = value }
            await logFailure("QQ扫码登录：已换取 qm_keyst")
        } else {
            await logFailure("QQ扫码登录：authorize/换证未成功，回退 p_skey 登录态")
        }
        // Names only, never values: tells a fallback-only session
        // (uin+p_skey, which QQ Music endpoints reject) apart from
        // a full qm_keyst session in the run log.
        await logFailure(
            "QQ扫码登录 cookie 名：\(fields.keys.sorted().joined(separator: ","))")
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

    /// uin sometimes only appears as p_uin/pt2gguin cookies or as
    /// the check_sig URL's uin/from_uin parameter.
    nonisolated static func resolvedUin(
        fields: [String: String], jumpURL: URL
    ) -> String? {
        let candidates = [fields["p_uin"], fields["pt2gguin"],
                          queryValue("uin", in: jumpURL),
                          queryValue("from_uin", in: jumpURL)]
        for candidate in candidates {
            guard var value = candidate, !value.isEmpty else { continue }
            if value.hasPrefix("o") { value.removeFirst() }
            let digits = value.filter(\.isNumber)
            if !digits.isEmpty { return "o\(digits)" }
        }
        return nil
    }

    private func currentCookieFields() -> [String: String] {
        var fields = Self.qqCookieFields(
            from: (cookieStorage.cookies ?? []).map {
                (name: $0.name, value: $0.value, domain: $0.domain)
            })
        // Manually harvested redirect cookies win: they are what
        // check_sig actually sent, even if the jar dropped them.
        for (key, value) in harvester.fields
        where !value.isEmpty && Self.wantedCookieNames.contains(key) {
            fields[key] = value
        }
        return fields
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
                + "?login_type=1&surl=https://y.qq.com/"),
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
        // Explicit Cookie header: harvested cookies may be scoped
        // to ptlogin hosts and never reach graph.qq.com via jar.
        request.setValue(Self.cookieHeader(from: currentCookieFields()),
                         forHTTPHeaderField: "Cookie")
        let (data, response) = try await perform(
            request, referer: Self.ptloginReferer,
            stopRedirects: true)
        if let location = response.value(
            forHTTPHeaderField: "Location"),
           let url = URL(string: location,
                         relativeTo: request.url)?.absoluteURL,
           let code = Self.queryValue("code", in: url) {
            return code
        }
        if let url = response.url,
           let code = Self.queryValue("code", in: url) {
            return code
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        if let code = Self.codeInText(text) { return code }
        // Second attempt: GET authorize following redirects (the
        // harvester keeps every hop's cookies); an already-granted
        // app redirects straight to wx_redirect with the code.
        var get = URLComponents(
            string: "https://graph.qq.com/oauth2.0/authorize")!
        get.queryItems = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: Self.thirdPartyAppID),
            .init(name: "redirect_uri",
                  value: "https://y.qq.com/portal/wx_redirect.html"
                    + "?login_type=1&surl=https://y.qq.com/"),
            .init(name: "scope", value: "get_user_info,get_app_friends"),
            .init(name: "state", value: "state"),
        ]
        let (pageData, pageResponse) = try await perform(
            URLRequest(url: get.url!), referer: "https://graph.qq.com/")
        if let url = pageResponse.url,
           let code = Self.queryValue("code", in: url) {
            return code
        }
        if let code = Self.codeInText(
            String(data: pageData, encoding: .utf8) ?? "") {
            return code
        }
        await logFailure(
            "QQ扫码登录：authorize 未返回 code（HTTP \(response.statusCode)/\(pageResponse.statusCode)）")
        throw LoginError.stageFailed("authorize")
    }

    /// Trades the authorize code for the QQ Music session credential
    /// via musicu (the same call the web player makes after the
    /// wx_redirect landing).
    private func exchangeCode(_ code: String) async throws -> [String: String] {
        // QQ Connect web code trades via QQConnectLogin.LoginServer
        // / QQLogin (verified against public implementations and
        // live schema probe 2026-12-24; the previous
        // music.login.LoginServer/QQConnectLogin pairing is the
        // WeChat module with this method name and returns no
        // musickey). comm carries tmeLoginType=2 (QQ).
        var request = URLRequest(
            url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!)
        request.httpMethod = "POST"
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "comm": ["g_tk": 5381, "platform": "yqq", "ct": 24,
                     "cv": 0, "tmeLoginType": 2],
            "req": ["module": "QQConnectLogin.LoginServer",
                    "method": "QQLogin",
                    "param": ["code": code]],
        ]
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body)
        let (data, _) = try await perform(request)
        if let fields = Self.parseCredential(data) {
            return fields
        }
        await logFailure(
            "QQ扫码登录：QQLogin 未返回 musickey，code=\(Self.responseCodes(data))")
        throw LoginError.stageFailed("exchange")
    }

    /// Numeric `code` fields anywhere in a musicu reply, for the
    /// run log (codes only — never credential values).
    nonisolated static func responseCodes(_ data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data)
        else { return "unparseable" }
        var codes: [String] = []
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let code = dict["code"] as? NSNumber {
                    codes.append(code.stringValue)
                }
                dict.values.forEach(walk)
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(root)
        return codes.isEmpty ? "none" : codes.joined(separator: "/")
    }


    // MARK: - WeChat QR channel

    enum WeChatPollStatus: Equatable {
        case waiting
        case scanned
        case expired
        case refused
        case confirmed(code: String)
    }

    /// Fetches a WeChat QR code: the qrconnect page carries the
    /// uuid, the QR image lives under /connect/qrcode/<uuid>.
    func fetchWeChatQRCode() async throws -> (imageData: Data, uuid: String) {
        var page = URLComponents(
            string: "https://open.weixin.qq.com/connect/qrconnect")!
        page.queryItems = [
            .init(name: "appid", value: Self.weChatAppID),
            .init(name: "scope", value: "snsapi_login"),
            .init(name: "redirect_uri",
                  value: "https://y.qq.com/wkframe/client/login_success.html"),
            .init(name: "state", value: "state"),
            .init(name: "login_type", value: "jssdk"),
            .init(name: "self_redirect", value: "false"),
        ]
        let data = try await get(page.url!, referer: "https://y.qq.com/")
        let text = String(data: data, encoding: .utf8) ?? ""
        guard let uuid = Self.weChatUUID(in: text) else {
            await logFailure("QQ微信扫码登录：qrconnect 未返回 uuid")
            throw LoginError.stageFailed("wechat: no uuid")
        }
        let imageURL = URL(string:
            "https://open.weixin.qq.com/connect/qrcode/\(uuid)")!
        let (image, _) = try await perform(
            URLRequest(url: imageURL), referer: "https://open.weixin.qq.com/")
        guard Self.isImageData(image) else {
            await logFailure("QQ微信扫码登录：二维码非图片数据")
            throw LoginError.qrBadImage
        }
        return (image, uuid)
    }

    func pollWeChat(uuid: String) async throws -> WeChatPollStatus {
        var components = URLComponents(
            string: "https://lp.open.weixin.qq.com/connect/l/qrconnect")!
        components.queryItems = [.init(name: "uuid", value: uuid)]
        let data = try await get(components.url!,
                                 referer: "https://open.weixin.qq.com/")
        return Self.parseWeChatPoll(
            String(data: data, encoding: .utf8) ?? "")
    }

    /// Trades the WeChat code via music.login.LoginServer/Login
    /// (tmeLoginType=1 + strAppid; the QQ OAuth QQLogin channel
    /// rejects wx codes with 1000). Returns the cookie header to
    /// store in the Keychain, same shape as the QQ channel.
    func exchangeWeChatCode(_ code: String) async throws -> String {
        var request = URLRequest(
            url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!)
        request.httpMethod = "POST"
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "comm": ["g_tk": 5381, "platform": "yqq", "ct": 24,
                     "cv": 0, "tmeLoginType": 1],
            "req": ["module": "music.login.LoginServer",
                    "method": "Login",
                    "param": ["code": code,
                              "strAppid": Self.weChatAppID]],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await perform(request)
        guard var fields = Self.parseCredential(
            data, loginType: "2", tmeLoginType: "1") else {
            await logFailure(
                "QQ微信扫码登录：Login 未返回 musickey，code=\(Self.responseCodes(data))")
            throw LoginError.stageFailed("wechat exchange")
        }
        await logFailure(
            "QQ微信扫码登录 cookie 名：\(fields.keys.sorted().joined(separator: ","))")
        let header = Self.cookieHeader(from: fields)
        guard PlatformAccountStore.isPlausibleQQCookie(header) else {
            await logFailure("QQ微信扫码登录：换取登录态不完整")
            throw LoginError.stageFailed("wechat cookie")
        }
        return header
    }

    nonisolated static func weChatUUID(in text: String) -> String? {
        // qrconnect page: .../connect/qrcode/<uuid> or uuid: "<uuid>"
        for marker in ["/connect/qrcode/", "uuid"] {
            var search = text.startIndex
            while let range = text.range(
                of: marker, range: search..<text.endIndex) {
                let tail = text[range.upperBound...]
                let uuid = tail.drop { !$0.isLetter && !$0.isNumber }
                    .prefix { $0.isLetter || $0.isNumber }
                if uuid.count >= 16 { return String(uuid) }
                search = range.upperBound
            }
        }
        return nil
    }

    /// Parses `window.wx_errcode=405;window.wx_code='...';`
    /// (408 waiting, 404 scanned, 403 refused, 402/500 expired).
    nonisolated static func parseWeChatPoll(
        _ text: String
    ) -> WeChatPollStatus {
        func value(_ name: String) -> String? {
            guard let range = text.range(of: name) else { return nil }
            let tail = text[range.upperBound...]
                .drop { $0 == "=" || $0 == " " }
            if tail.first == "'" || tail.first == "\"" {
                return String(tail.dropFirst().prefix {
                    $0 != "'" && $0 != "\""
                })
            }
            return String(tail.prefix { $0.isNumber || $0 == "-" })
        }
        switch value("wx_errcode") {
        case "405":
            if let code = value("wx_code"), !code.isEmpty {
                return .confirmed(code: code)
            }
            return .expired
        case "404": return .scanned
        case "403": return .refused
        case "402", "500": return .expired
        default: return .waiting
        }
    }

    // MARK: - Transport

    private func get(
        _ url: URL, referer: String = "https://y.qq.com/"
    ) async throws -> Data {
        try await perform(URLRequest(url: url), referer: referer).0
    }

    /// ptlogin endpoints expect the xlogin page as referer; the
    /// y.qq.com referer used before is not what the web flow sends
    /// and check_sig may refuse to plant cookies for it.
    static let ptloginReferer = "https://xui.ptlogin2.qq.com/"

    private func perform(
        _ base: URLRequest,
        referer: String = "https://y.qq.com/",
        stopRedirects: Bool = false
    ) async throws -> (Data, HTTPURLResponse) {
        var request = base
        request.timeoutInterval = 15
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/537.36 (KHTML, like Gecko) "
                + "Chrome/120.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        harvester.stopRedirects = stopRedirects
        defer { harvester.stopRedirects = false }
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            await logFailure(
                "QQ扫码登录请求失败：\(error.localizedDescription)")
            throw LoginError.network
        }
        guard let http = response as? HTTPURLResponse else {
            throw LoginError.badResponse
        }
        harvester.harvest(http)
        guard (200..<400).contains(http.statusCode) else {
            await logFailure(
                "QQ扫码登录请求失败：HTTP \(http.statusCode)")
            throw LoginError.httpStatus(http.statusCode)
        }
        return (data, http)
    }

    private func cookieValue(named name: String) -> String? {
        harvester.fields[name]
            ?? (cookieStorage.cookies ?? []).first { $0.name == name }?.value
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
    nonisolated static let wantedCookieNames: Set<String> = [
        "uin", "p_uin", "skey", "p_skey", "p_lskey", "pt2gguin",
        "qm_keyst", "qqmusic_key", "qqmusic_uin", "login_type",
        "tmeLoginType", "pt_oauth_token", "psrf_qqopenid", "psrf_qqunionid",
        "psrf_qqaccess_token", "psrf_qqrefresh_token",
        "wxopenid", "wxunionid", "wxskey", "euin",
        "qm_str_musicid", "qm_refresh_key",
        "psrf_access_token_expiresAt", "psrf_musickey_createtime",
    ]

    nonisolated static func qqCookieFields(
        from cookies: [(name: String, value: String, domain: String)]
    ) -> [String: String] {
        let wanted = wantedCookieNames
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
        // OAuth codes are long; short code= values in the page are
        // error codes. Scan every occurrence, keep the first long
        // one.
        var search = text.startIndex
        while let range = text.range(of: "code=",
                                     range: search..<text.endIndex) {
            let code = text[range.upperBound...].prefix {
                $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-"
            }
            if code.count >= 16 { return String(code) }
            search = range.upperBound
        }
        return nil
    }

    /// Extracts the QQ Music credential from a QQConnectLogin reply,
    /// tolerantly: any nesting, musickey/qm_keyst + musicid/uin.
    nonisolated static func parseCredential(
        _ data: Data, loginType: String = "1",
        tmeLoginType: String = "2"
    ) -> [String: String]? {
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
                        case "musickey", "qm_keyst", "qqmusic_key", "keyst", "music_key":
                            if found["qm_keyst"] == nil {
                                found["qm_keyst"] = text
                            }
                        case "musicid", "uin", "qqmusic_uin":
                            if found["uin"] == nil {
                                found["uin"] = text.hasPrefix("o")
                                    ? text : "o\(text)"
                            }
                        case "refresh_key":
                            found["qm_refresh_key"] = text
                        case "refresh_token":
                            found["psrf_qqrefresh_token"] = text
                        case "access_token":
                            found["psrf_qqaccess_token"] = text
                        case "openid":
                            found["psrf_qqopenid"] = text
                            found["wxopenid"] = text
                        case "unionid":
                            found["psrf_qqunionid"] = text
                            found["wxunionid"] = text
                        case "encryptuin", "euin":
                            found["euin"] = text
                        case "expired_at", "expiredat":
                            found["psrf_access_token_expiresAt"] = text
                        case "musickeycreatetime":
                            found["psrf_musickey_createtime"] = text
                        case "str_musicid":
                            found["qm_str_musicid"] = text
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
        found["login_type"] = loginType
        found["tmeLoginType"] = tmeLoginType
        if let uin = found["uin"] {
            let digits = uin.hasPrefix("o")
                ? String(uin.dropFirst()) : uin
            found["qqmusic_uin"] = digits
            if found["qm_str_musicid"] == nil {
                found["qm_str_musicid"] = digits
            }
        }
        return found
    }

    /// Parses the Set-Cookie header(s) of one response into fields,
    /// independent of any cookie jar. URLSession merges multiple
    /// Set-Cookie headers into one comma-joined string, and
    /// HTTPCookie's parser drops cookies whose Expires date contains
    /// a comma — check_sig sets a batch of expiring cookies at
    /// once, so p_skey can silently vanish. Parse manually instead:
    /// a new cookie starts at ", " followed by `token=`.
    nonisolated static func setCookieFields(
        from headerFields: [AnyHashable: Any], url: URL
    ) -> [(name: String, value: String, domain: String, path: String)] {
        var combined: String?
        for (key, value) in headerFields {
            guard let key = key as? String,
                  key.lowercased() == "set-cookie",
                  let value = value as? String else { continue }
            combined = value
        }
        guard let combined else { return [] }
        return splitSetCookieHeader(combined).compactMap { cookie in
            let segments = cookie.split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = segments.first,
                  let equals = first.firstIndex(of: "=") else { return nil }
            let name = String(first[..<equals])
            let value = String(first[first.index(after: equals)...])
            guard !name.isEmpty else { return nil }
            var domain = url.host ?? ""
            var path = "/"
            for segment in segments.dropFirst() {
                let pair = segment.split(separator: "=", maxSplits: 1)
                guard pair.count == 2 else { continue }
                switch pair[0].lowercased() {
                case "domain": domain = String(pair[1])
                case "path": path = String(pair[1])
                default: break
                }
            }
            return (name: name, value: value, domain: domain, path: path)
        }
    }

    nonisolated static func splitSetCookieHeader(
        _ header: String
    ) -> [String] {
        var cookies: [String] = []
        var start = header.startIndex
        var index = header.startIndex
        while index < header.endIndex {
            if header[index] == ",",
               header.index(after: index) < header.endIndex,
               header[header.index(after: index)] == " " {
                // Look ahead for `token=`; an Expires date
                // ("Thu, 24 Dec ...") has no '=' before ';'/','.
                var cursor = header.index(index, offsetBy: 2)
                var token = ""
                while cursor < header.endIndex,
                      header[cursor].isLetter || header[cursor].isNumber
                        || header[cursor] == "_" || header[cursor] == "-" {
                    token.append(header[cursor])
                    cursor = header.index(after: cursor)
                }
                if !token.isEmpty, cursor < header.endIndex,
                   header[cursor] == "=" {
                    cookies.append(String(header[start..<index]))
                    start = header.index(index, offsetBy: 2)
                    index = start
                    continue
                }
            }
            index = header.index(after: index)
        }
        cookies.append(String(header[start...]))
        return cookies.filter { !$0.isEmpty }
    }

    nonisolated static func isImageData(_ data: Data) -> Bool {
        let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
        let jpeg: [UInt8] = [0xFF, 0xD8]
        return data.starts(with: png) || data.starts(with: jpeg)
    }
}

/// Captures Set-Cookie from every redirect hop (check_sig plants
/// uin/p_skey mid-chain, invisible in the final response) and mirrors
/// them into the session jar so later requests carry them.
private final class CookieHarvester: NSObject, URLSessionTaskDelegate,
    @unchecked Sendable {
    weak var storage: HTTPCookieStorage?
    private let lock = NSLock()
    private var harvested: [String: String] = [:]
    private var stopRedirectsFlag = false

    var stopRedirects: Bool {
        get { lock.lock(); defer { lock.unlock() }
              return stopRedirectsFlag }
        set { lock.lock(); stopRedirectsFlag = newValue; lock.unlock() }
    }

    var fields: [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return harvested
    }

    func harvest(_ response: HTTPURLResponse) {
        guard let url = response.url else { return }
        let fields = QQQRLoginClient.setCookieFields(
            from: response.allHeaderFields, url: url)
        guard !fields.isEmpty else { return }
        lock.lock()
        for field in fields where !field.value.isEmpty {
            harvested[field.name] = field.value
        }
        lock.unlock()
        // Mirror into the jar so later requests carry them; skip
        // deletion cookies (empty value) so a landing page cannot
        // wipe the credential check_sig just planted.
        for field in fields where !field.value.isEmpty {
            if let cookie = HTTPCookie(properties: [
                .name: field.name, .value: field.value,
                .domain: field.domain, .path: field.path,
            ]) {
                storage?.setCookie(cookie)
            }
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        harvest(response)
        completionHandler(stopRedirects ? nil : request)
    }
}
