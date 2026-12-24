import Foundation

/// 汽水音乐 (Soda Music / Luna) built-in platform, reimplemented
/// against the public Luna PC web endpoints the qishui web player
/// uses (`api.qishui.com/luna/pc/...`, aid 386088). Parsing is
/// deliberately tolerant — Luna wraps tracks in `result_groups` /
/// `entity` envelopes whose exact nesting shifts between releases —
/// and every parser is a pure function over `Data` so tests can pin
/// the shapes.
///
/// The search endpoint sometimes answers with an empty body when it
/// wants request signing (a_bogus) or a signed-in session; that is
/// surfaced as an explicit error, never fake results. When the user
/// has signed in (see `PlatformAccountStore`), the stored cookie is
/// attached. Cookies never enter logs or the plugin sandbox.
enum SodaMusicClient {
    static let platformID = "qishui"
    static let displayName = String(localized: "汽水音乐")

    enum ClientError: LocalizedError {
        case badResponse
        case emptyResponse
        case noPlayableURL
        case playlistSyncUnavailable
        case roamingUnavailable

        var errorDescription: String? {
            switch self {
            case .badResponse:
                return String(localized: "汽水音乐接口返回异常")
            case .emptyResponse:
                return String(localized:
                    "汽水搜索暂不可用：接口未返回数据，可能需要先登录汽水音乐账号后重试")
            case .noPlayableURL:
                return String(localized:
                    "汽水音乐未能提供播放地址：接口未返回数据（需要签名或登录态失效），请重新扫码登录后重试")
            case .roamingUnavailable:
                return String(localized:
                    "汽水漫游暂不可用：接口未返回推荐歌曲，可能需要先登录汽水音乐账号后重试")
            case .playlistSyncUnavailable:
                return String(localized:
                    "已登录汽水音乐，但暂无法同步歌单（接口未开放或需要签名）")
            }
        }
    }

    // MARK: - Search

    static func searchSongs(keyword: String) async throws
        -> PlatformSearchResult {
        // Verified 2026-12-24 unauthenticated: `search/track`
        // answers 200 with an empty body (it wants a_bogus
        // signing), while `search/all` and `search/playlist`
        // return full result_groups without signing or login.
        // So search goes through those two; the stored cookie is
        // still attached when signed in.
        func search(_ path: String) async throws -> Data {
            var components = URLComponents(
                string: "https://api.qishui.com/luna/pc/search/\(path)")!
            components.queryItems = baseQueryItems() + [
                .init(name: "q", value: keyword),
                .init(name: "cursor", value: ""),
                .init(name: "search_id", value: ""),
                .init(name: "search_method", value: "input"),
                .init(name: "from_search_id", value: ""),
                .init(name: "search_scene", value: ""),
            ]
            return try await fetch(components.url!)
        }
        let all = try parseSearch(try await search("all"))
        var playlists = all.playlists
        if let data = try? await search("playlist"),
           let more = try? parseSearch(data) {
            let known = Set(playlists.map(\.playlistID))
            playlists += more.playlists.filter {
                !known.contains($0.playlistID)
            }
        }
        return PlatformSearchResult(tracks: all.tracks,
                                    playlists: playlists)
    }

    // MARK: - Playback

    /// Two-stage Luna playback: `track_v2` returns a player-info URL,
    /// whose payload carries the actual audio stream URL.
    static func playbackURL(ref: PlatformTrackRef) async throws -> URL {
        // Compared against folia / qishui-music-api interface
        // shapes (reimplemented, no code copied) and probed live
        // 2026-12-24: pc/track_v2 answers native requests with an
        // empty body (signature gating), while the h5 shapes
        // answer unsigned with device_platform=web —
        // h5/seo_track carries track_player.url_player_info
        // (signed GetPlayInfo URL) whose payload has main_url.
        // So h5 goes first, pc last; native first, web JS as
        // degradation. Every stage logs why it failed.
        var reasons: [String] = []
        if let car = await carPlaybackURL(trackID: ref.trackID) {
            return car
        }
        reasons.append("车机通道无播放信息")
        for path in ["h5/track_v2", "h5/seo_track",
                     "pc/track_v2", "track_v2"] {
            var components = URLComponents(
                string: "https://api.qishui.com/luna/\(path)")!
            components.queryItems = baseQueryItems() + [
                .init(name: "track_id", value: ref.trackID),
                .init(name: "media_type", value: "track"),
                .init(name: "queue_type", value: ""),
            ]
            guard let url = components.url else { continue }
            let data: Data
            do {
                data = try await fetchWithWebFallback(url)
            } catch {
                reasons.append("\(path): \(error.localizedDescription)")
                continue
            }
            if let direct = parsePlayableURL(data) { return direct }
            guard let playerInfo = parsePlayerInfoURL(data) else {
                reasons.append("\(path): 无播放信息（\(data.count) 字节）")
                continue
            }
            do {
                let infoData = try await fetchWithWebFallback(playerInfo)
                if let url = parsePlayableURL(infoData) { return url }
                reasons.append("\(path): 播放信息无音频地址")
            } catch {
                reasons.append(
                    "\(path) player-info: \(error.localizedDescription)")
            }
        }
        let loggedIn = PlatformAccountStore.storedQishuiCookie != nil
        await logFailure(
            "汽水播放解析失败（已登录=\(loggedIn)）："
                + reasons.joined(separator: "；"))
        throw ClientError.noPlayableURL
    }

    // MARK: - Car (Luna open platform) channel
    //
    // Interface shapes referenced from public third-party
    // implementations (Folia AGPL / qishui-music-api MIT,
    // checked 2026-12-24; reimplemented, no code copied).
    // QR generation verified live 2026-12-24. This channel
    // needs no a_bogus signing and no cookie.

    static var carDeviceID: String {
        let key = "qishuiCarDeviceID"
        if let saved = UserDefaults.standard.string(forKey: key) {
            return saved
        }
        let digits = (0..<19).map { _ in String(Int.random(in: 0...9)) }
            .joined()
        UserDefaults.standard.set(digits, forKey: key)
        return digits
    }

    static func carQueryItems() -> [URLQueryItem] {
        let device = carDeviceID
        return [
            .init(name: "aid", value: "765213"),
            .init(name: "app_id", value: "765213"),
            .init(name: "app_name", value: "byte_autoservice_lite"),
            .init(name: "version_code", value: "100010"),
            .init(name: "version_name", value: "1.0.10"),
            .init(name: "channel", value: "bydSong"),
            .init(name: "sdk_aid", value: "753999"),
            .init(name: "caller_name", value: "luna_open_sdk"),
            .init(name: "sdk_version_code", value: "100000100"),
            .init(name: "sdk_version_name", value: "0.0.1"),
            .init(name: "sdk_channel", value: "Test"),
            .init(name: "vehicle_type", value: "BYD"),
            .init(name: "device_brand", value: "BYD"),
            .init(name: "device_type", value: "BYD"),
            .init(name: "device_platform", value: "android"),
            .init(name: "resolution", value: "1920x1080"),
            .init(name: "os_version", value: "13"),
            .init(name: "ac", value: "wifi"),
            .init(name: "device_id", value: device),
            .init(name: "did", value: device),
            .init(name: "iid", value: device),
            .init(name: "vehicle_id", value: "qishui-\(device)"),
            .init(name: "_timestamp",
                  value: String(Int(Date().timeIntervalSince1970))),
            .init(name: "_nonce", value: String(Int.random(in: 0...65535))),
        ]
    }

    private static func carOAuthItems() -> [URLQueryItem] {
        [
            .init(name: "aid", value: "1128"),
            .init(name: "client_key", value: "aw4bbxfujo741d09"),
            .init(name: "scope",
                  value: "user_info,luna.openapi.platform.interaction,"
                    + "luna.openapi.platform.me_tab,"
                    + "luna.commerce.openapi_platform.vip_info"),
            .init(name: "state", value: ""),
            .init(name: "next", value: ""),
            .init(name: "jump_type", value: "native"),
            .init(name: "optional_scope_check", value: ""),
            .init(name: "optional_scope_uncheck", value: ""),
            .init(name: "customize_params",
                  value: "{\"source\":\"pc_auth\","
                    + "\"not_skip_confirm\":\"true\"}"),
            .init(name: "source_from", value: "native"),
            .init(name: "device_platform", value: "android"),
            // md5("com.luna.music.car")
            .init(name: "app_identity",
                  value: "82a0737a3f8d93d9958c8a7938bbc365"),
            .init(name: "signature",
                  value: "cf9024ea72d9c71813238b13ea107a3d"),
        ]
    }

    struct CarQRCode {
        var token: String
        var imageData: Data
    }

    static func carQRCode() async throws -> CarQRCode {
        var components = URLComponents(
            string: "https://open.douyin.com/oauth/get_qrcode/")!
        components.queryItems = carOAuthItems()
        let data = try await fetch(components.url!)
        guard let parsed = parseCarQRCode(data) else {
            throw ClientError.badResponse
        }
        return parsed
    }

    static func parseCarQRCode(_ data: Data) -> CarQRCode? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let inner = root["data"] as? [String: Any],
              (inner["error_code"] as? NSNumber)?.intValue == 0,
              let token = inner["token"] as? String,
              let b64 = inner["qrcode"] as? String,
              let image = Data(base64Encoded: b64) else { return nil }
        return CarQRCode(token: token, imageData: image)
    }

    enum CarQRStatus {
        case waiting, scanned, confirmed(String), expired, refused
    }

    static func carQRStatus(token: String) async throws -> CarQRStatus {
        var components = URLComponents(
            string: "https://open.douyin.com/oauth/check_qrcode/")!
        components.queryItems = carOAuthItems() + [
            .init(name: "token", value: token),
            .init(name: "timestamp",
                  value: String(Int64(Date().timeIntervalSince1970 * 1000))),
        ]
        let data = try await fetch(components.url!)
        return parseCarQRStatus(data)
    }

    static func parseCarQRStatus(_ data: Data) -> CarQRStatus {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let inner = root["data"] as? [String: Any] else {
            return .waiting
        }
        switch inner["status"] as? String {
        case "scanned": return .scanned
        case "confirmed":
            if let code = (inner["code"] as? String)
                ?? (inner["auth_code"] as? String) {
                return .confirmed(code)
            }
            return .waiting
        case "expired": return .expired
        case "refused": return .refused
        default: return .waiting
        }
    }

    /// auth_code -> access_code/open_id, stored as luna_* fields
    /// alongside (or instead of) the web session cookie.
    static func carExchange(authCode: String) async throws -> String {
        var components = URLComponents(
            string: "https://open.qishui.com/api/luna/v1/platform/"
                + "access/code/get/")!
        components.queryItems = carQueryItems() + [
            .init(name: "auth_code", value: authCode),
        ]
        let data = try await fetch(components.url!)
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { throw ClientError.badResponse }
        func find(_ node: Any, _ key: String) -> String? {
            if let dict = node as? [String: Any] {
                if let value = dict[key] as? String, !value.isEmpty {
                    return value
                }
                for value in dict.values {
                    if let hit = find(value, key) { return hit }
                }
            } else if let array = node as? [Any] {
                for value in array {
                    if let hit = find(value, key) { return hit }
                }
            }
            return nil
        }
        guard let access = find(root, "access_code") else {
            throw ClientError.badResponse
        }
        var fields = ["luna_access_code": access]
        if let openID = find(root, "open_id") ?? find(root, "open_uid") {
            fields["luna_open_id"] = openID
        }
        // Beta15: access_code alone is not a Luna session —
        // account endpoints answer 1000016 with only luna_* fields
        // stored (真机日志 2026-12-24). Trade it for a real
        // sessionid right away and keep both.
        for (key, value) in await exchangeSession(
            accessCode: access, openID: fields["luna_open_id"]) {
            fields[key] = value
        }
        if fields["sessionid"] == nil, fields["sessionid_ss"] == nil {
            await logFailure(
                "汽水车机登录只有 luna_*（cookie名 "
                + fields.keys.sorted().joined(separator: ",")
                + "），pc/me 会回 1000016、歌单无法同步；"
                + "请用 passport 扫码重新登录拿 sessionid")
        }
        return fields.keys.sorted()
            .map { "\($0)=\(fields[$0] ?? "")" }
            .joined(separator: "; ")
    }

    /// access_code -> Luna session (sessionid cookie). Public
    /// car-flow implementations (guowenye/qishui-api, 2026-12-23)
    /// end scan login holding data.auth.sessionid; the exact
    /// trade endpoint is unpublished, so candidates are tried and
    /// any session-shaped Set-Cookie / body field is harvested.
    /// Names/codes logged only, never values.
    static func exchangeSession(accessCode: String,
                                openID: String?) async -> [String: String] {
        let candidates: [(String, [String: Any])] = [
            ("https://open.qishui.com/api/luna/v1/platform/session/get/",
             ["access_code": accessCode]),
            ("https://open.qishui.com/api/luna/v1/platform/access/session/get/",
             ["access_code": accessCode]),
            ("https://api.qishui.com/luna/pc/me",
             ["access_code": accessCode]),
        ]
        for (base, body) in candidates {
            var components = URLComponents(string: base)!
            components.queryItems = (base.contains("open.qishui")
                ? carQueryItems() : baseQueryItems()) + [
                .init(name: "access_code", value: accessCode),
            ]
            guard let url = components.url else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json",
                             forHTTPHeaderField: "Content-Type")
            request.setValue(accessCode, forHTTPHeaderField: "access-token")
            var payload = body
            if let openID { payload["open_id"] = openID }
            request.httpBody = try? JSONSerialization.data(
                withJSONObject: payload)
            guard let (data, response) = try? await URLSession.shared
                    .data(for: request),
                  let http = response as? HTTPURLResponse else { continue }
            var fields: [String: String] = [:]
            for field in QQQRLoginClient.setCookieFields(
                from: http.allHeaderFields, url: url)
            where ["sessionid", "sessionid_ss", "sid_tt", "sid_guard",
                   "uid_tt", "uid_tt_ss"].contains(field.name)
                && !field.value.isEmpty {
                fields[field.name] = field.value
            }
            if let root = try? JSONSerialization.jsonObject(with: data) {
                func walk(_ node: Any) {
                    if let dict = node as? [String: Any] {
                        for (key, value) in dict {
                            if ["sessionid", "session_id", "sessionid_ss"]
                                .contains(key),
                               let text = value as? String, !text.isEmpty {
                                fields["sessionid"] = text
                            }
                            walk(value)
                        }
                    } else if let array = node as? [Any] {
                        array.forEach(walk)
                    }
                }
                walk(root)
            }
            await logFailure(
                "汽水会话换取 \(base) HTTP \(http.statusCode) "
                + "status_code \(statusCode(data).map(String.init) ?? "无") "
                + "拿到 \(fields.keys.sorted().joined(separator: ","))")
            if fields["sessionid"] != nil || fields["sessionid_ss"] != nil {
                return fields
            }
        }
        return [:]
    }

    // MARK: - Passport QR sign-in (real Luna session)
    //
    // Beta16真修: the car OAuth flow above only yields
    // luna_access_code/open_id, which Luna account endpoints
    // reject (pc/me -> status_code 1000016, 真机日志
    // 2026-12-24) — so 我喜欢/歌单同步 can never work from a
    // car login alone, and the guessed access_code->session
    // trade in `exchangeSession` has no published endpoint.
    // The passport web QR flow is the one that ends holding a
    // real session: public shapes (guowenye/qishui-api design
    // doc 2026-05-10, 52pojie Douyin-PC cookie experiment,
    // levyxdev/douyin-cli issue 2026-12-16; reimplemented from
    // the shapes, no code copied) are
    //   GET {host}/passport/web/get_qrcode/?aid=..&service=..
    //     -> data{token, qrcode(base64 PNG), expire_time}
    //   GET {host}/passport/web/check_qrconnect/?token=..
    //     -> data{status: new/scanned/confirmed/expired,
    //        redirect_url?}; on confirmed the sessionid (plus
    //        sid_guard/uid_tt/...) arrives via Set-Cookie,
    //        possibly only after following redirect_url or a
    //        check_login call. error_code 2046 = the phone
    //        must pass an identity check first.
    // Same-origin passport hosts are tried in order (the
    // fanqie same-origin passport is reported to dodge the
    // sso.douyin.com risk gate); aid 386088 is Luna PC, the
    // last candidate is Douyin web (aid 6383) whose passport
    // session is the same account system. Cookies live in a
    // per-login jar (never URLSession.shared, never the stored
    // cookie) and only cookie *names* + status/error codes
    // are logged, never values.

    /// One passport login attempt: candidate host + cookie jar.
    final class PassportQRSession: @unchecked Sendable {
        let host: String
        let pathPrefix: String
        let aid: String
        let appName: String
        let service: String
        var cookies: [String: String] = [:]
        var fingerprint: String = ""
        var lastLoggedStatus: String?
        let urlSession: URLSession
        private let redirectDelegate = NoRedirectDelegate()

        init(host: String, pathPrefix: String, aid: String,
             appName: String, service: String) {
            self.host = host
            self.pathPrefix = pathPrefix
            self.aid = aid
            self.appName = appName
            self.service = service
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.requestCachePolicy =
                .reloadIgnoringLocalCacheData
            configuration.timeoutIntervalForRequest = 10
            urlSession = URLSession(configuration: configuration,
                                    delegate: redirectDelegate,
                                    delegateQueue: nil)
        }

        var origin: String { "https://\(host)" }
    }

    /// Stops URLSession auto-following redirects so every hop's
    /// Set-Cookie can be harvested by hand; an auto-followed
    /// confirmed redirect would swallow the sessionid hop.
    private final class NoRedirectDelegate: NSObject,
        URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    struct PassportQRCode {
        var token: String
        var imageData: Data?
        /// QR content to render locally when the payload carries
        /// a URL/string instead of a base64 image.
        var content: String?
        var expireSeconds: Int?
        var session: PassportQRSession
    }

    enum PassportQRStatus {
        case waiting
        case scanned
        /// Confirmed; header is nil when no sessionid arrived
        /// even after redirect/check_login harvesting.
        case confirmed(String?)
        case expired
        case refused
        case verificationRequired
    }

    private struct PassportCandidate {
        var host: String
        var pathPrefix: String
        var aid: String
        var appName: String
        var service: String
    }

    private static let passportCandidates: [PassportCandidate] = [
        .init(host: "www.qishui.com", pathPrefix: "/passport/web/",
              aid: "386088", appName: "luna_pc",
              service: "https://www.qishui.com"),
        .init(host: "sso.douyin.com", pathPrefix: "/",
              aid: "386088", appName: "luna_pc",
              service: "https://www.qishui.com"),
        .init(host: "login.douyin.com", pathPrefix: "/passport/web/",
              aid: "386088", appName: "luna_pc",
              service: "https://www.qishui.com"),
        .init(host: "www.douyin.com", pathPrefix: "/passport/web/",
              aid: "6383", appName: "douyin_web",
              service: "https://www.douyin.com"),
    ]

    private static let passportUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/537.36 (KHTML, like Gecko) "
        + "Chrome/120.0 Safari/537.36"

    /// Persisted web fingerprint in the public fp shape
    /// (8_8_4_4_4_12 alphanumerics); a real s_v_web_id cookie
    /// from the bootstrap hop wins over this when present.
    static func makePassportFP() -> String {
        let alphabet = Array(
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return [8, 8, 4, 4, 4, 12].map { length in
            String((0..<length).map { _ in
                alphabet[Int.random(in: 0..<alphabet.count)]
            })
        }.joined(separator: "_")
    }

    private static var passportFingerprint: String {
        let key = "qishuiPassportFP"
        if let saved = UserDefaults.standard.string(forKey: key),
           !saved.isEmpty {
            return saved
        }
        let made = makePassportFP()
        UserDefaults.standard.set(made, forKey: key)
        return made
    }

    private static func passportQueryItems(
        session: PassportQRSession, extra: [URLQueryItem] = []
    ) -> [URLQueryItem] {
        [
            .init(name: "aid", value: session.aid),
            .init(name: "app_name", value: session.appName),
            .init(name: "device_platform", value: "web"),
            .init(name: "language", value: "zh"),
            .init(name: "account_app_language", value: "zh-CN"),
            .init(name: "service", value: session.service),
            .init(name: "next", value: session.service),
            .init(name: "is_vcd", value: "1"),
            .init(name: "fp", value: session.fingerprint),
            .init(name: "verifyFp", value: session.fingerprint),
            .init(name: "cookie_enabled", value: "true"),
            .init(name: "screen_width", value: "1920"),
            .init(name: "screen_height", value: "1080"),
            .init(name: "browser_language", value: "zh-CN"),
            .init(name: "browser_platform", value: "MacIntel"),
            .init(name: "browser_name", value: "Chrome"),
            .init(name: "browser_version", value: "120.0.0.0"),
            .init(name: "browser_online", value: "true"),
            .init(name: "timezone_name", value: "Asia/Shanghai"),
            .init(name: "referer", value: session.service + "/"),
            .init(name: "user_agent", value: passportUserAgent),
            .init(name: "_",
                  value: String(Int64(Date().timeIntervalSince1970
                                      * 1000))),
        ] + extra
    }

    /// One passport request against the login jar: sends the
    /// jar, harvests every Set-Cookie name/value back into it,
    /// never follows redirects (callers follow by hand).
    private static func passportRequest(
        session: PassportQRSession, url: URL
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(passportUserAgent,
                         forHTTPHeaderField: "User-Agent")
        request.setValue(session.service + "/",
                         forHTTPHeaderField: "Referer")
        request.setValue("application/json, text/plain, */*",
                         forHTTPHeaderField: "Accept")
        if !session.cookies.isEmpty {
            request.setValue(
                session.cookies.keys.sorted()
                    .map { "\($0)=\(session.cookies[$0] ?? "")" }
                    .joined(separator: "; "),
                forHTTPHeaderField: "Cookie")
        }
        let (data, response) = try await session.urlSession
            .data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClientError.badResponse
        }
        for field in QQQRLoginClient.setCookieFields(
            from: http.allHeaderFields, url: url)
        where !field.value.isEmpty && field.value != "deleted" {
            session.cookies[field.name] = field.value
        }
        return (data, http)
    }

    /// Follows a redirect chain by hand (passport/douyin/qishui
    /// hosts only), harvesting cookies at every hop. Returns
    /// the last response, for logging.
    @discardableResult
    private static func passportFollow(
        session: PassportQRSession, from start: URL,
        label: String, maxHops: Int = 5
    ) async -> HTTPURLResponse? {
        var url: URL? = start
        var last: HTTPURLResponse?
        for hop in 0..<maxHops {
            guard let current = url,
                  current.scheme == "https",
                  let host = current.host,
                  ["douyin.com", "qishui.com", "iesdouyin.com",
                   "snssdk.com"].contains(where: {
                       host == $0 || host.hasSuffix("." + $0)
                   }) else { break }
            guard let (_, http) = try? await passportRequest(
                session: session, url: current) else { break }
            last = http
            await logFailure(
                "汽水passport \(label) 跳\(hop) host=\(host) "
                + "HTTP \(http.statusCode) cookie名 "
                + session.cookies.keys.sorted().joined(separator: ","))
            guard (300..<400).contains(http.statusCode),
                  let location = http.value(
                      forHTTPHeaderField: "Location"),
                  let next = URL(string: location,
                                 relativeTo: current)?.absoluteURL
            else { break }
            url = next
        }
        return last
    }

    /// Fetches a passport QR code, trying each candidate host
    /// until one returns a token plus a renderable QR.
    static func passportQRCode() async throws -> PassportQRCode {
        var reasons: [String] = []
        for candidate in passportCandidates {
            let session = PassportQRSession(
                host: candidate.host, pathPrefix: candidate.pathPrefix,
                aid: candidate.aid, appName: candidate.appName,
                service: candidate.service)
            // Bootstrap hop: the service root sets ttwid /
            // s_v_web_id / passport_csrf_token the QR calls
            // expect to see echoed back.
            if let root = URL(string: candidate.service + "/") {
                await passportFollow(session: session, from: root,
                                     label: "bootstrap", maxHops: 3)
            }
            session.fingerprint = session.cookies["s_v_web_id"]
                ?? passportFingerprint
            var components = URLComponents(
                string: session.origin + session.pathPrefix
                    + "get_qrcode/")!
            components.queryItems = passportQueryItems(session: session)
            guard let url = components.url else { continue }
            do {
                let (data, http) = try await passportRequest(
                    session: session, url: url)
                let payload = parsePassportQRCode(data)
                await logFailure(
                    "汽水passport二维码 host=\(candidate.host) "
                    + "aid=\(candidate.aid) HTTP \(http.statusCode) "
                    + "error_code \(payload?.errorCode.map(String.init) ?? "无") "
                    + "token=\(payload?.token != nil) "
                    + "图片=\(payload?.imageData != nil) "
                    + "内容=\(payload?.content != nil) cookie名 "
                    + session.cookies.keys.sorted()
                        .joined(separator: ","))
                if let payload, let token = payload.token,
                   payload.imageData != nil || payload.content != nil {
                    return PassportQRCode(
                        token: token, imageData: payload.imageData,
                        content: payload.content,
                        expireSeconds: payload.expireSeconds,
                        session: session)
                }
                session.urlSession.finishTasksAndInvalidate()
                reasons.append(
                    "\(candidate.host): error_code "
                    + "\(payload?.errorCode.map(String.init) ?? "无")")
            } catch {
                session.urlSession.finishTasksAndInvalidate()
                reasons.append(
                    "\(candidate.host): \(error.localizedDescription)")
                await logFailure(
                    "汽水passport二维码 host=\(candidate.host) "
                    + "请求失败：\(error.localizedDescription)")
            }
        }
        await logFailure(
            "汽水passport二维码全部失败：" + reasons.joined(separator: "；"))
        throw ClientError.badResponse
    }

    /// Polls check_qrconnect once. On confirmed, harvests the
    /// session from Set-Cookie, then redirect_url, then
    /// check_login — whichever hop actually sets sessionid.
    static func passportQRStatus(
        _ qr: PassportQRCode
    ) async throws -> PassportQRStatus {
        let session = qr.session
        var components = URLComponents(
            string: session.origin + session.pathPrefix
                + "check_qrconnect/")!
        components.queryItems = passportQueryItems(
            session: session,
            extra: [
                .init(name: "token", value: qr.token),
                .init(name: "correct_service",
                      value: session.service),
            ])
        guard let url = components.url else {
            throw ClientError.badResponse
        }
        let (data, http) = try await passportRequest(
            session: session, url: url)
        let payload = parsePassportQRStatus(data)
        let statusKey = "\(payload.status ?? "无")/"
            + "\(payload.errorCode.map(String.init) ?? "无")"
        if session.lastLoggedStatus != statusKey {
            session.lastLoggedStatus = statusKey
            await logFailure(
                "汽水passport扫码状态 host=\(session.host) "
                + "HTTP \(http.statusCode) status=\(payload.status ?? "无") "
                + "error_code \(payload.errorCode.map(String.init) ?? "无") "
                + "cookie名 "
                + session.cookies.keys.sorted().joined(separator: ","))
        }
        if payload.errorCode == 2046 {
            return .verificationRequired
        }
        switch payload.status {
        case "scanned":
            return .scanned
        case "expired":
            return .expired
        case "refused", "canceled", "cancelled":
            return .refused
        case "confirmed":
            if passportCookieHeader(from: session.cookies) == nil,
               let redirect = payload.redirectURL,
               let redirectURL = URL(string: redirect) {
                await passportFollow(session: session,
                                     from: redirectURL,
                                     label: "confirmed重定向")
            }
            if passportCookieHeader(from: session.cookies) == nil {
                for path in [session.pathPrefix + "check_login/",
                             "/check_login/"] {
                    var check = URLComponents(
                        string: session.origin + path)!
                    check.queryItems = passportQueryItems(
                        session: session)
                    guard let checkURL = check.url else { continue }
                    await passportFollow(session: session,
                                         from: checkURL,
                                         label: "check_login")
                    if passportCookieHeader(
                        from: session.cookies) != nil { break }
                }
            }
            // Let the Luna web root set/rotate its own cookies
            // on top of the fresh passport session.
            if passportCookieHeader(from: session.cookies) != nil,
               let root = URL(string: "https://www.qishui.com/") {
                await passportFollow(session: session, from: root,
                                     label: "qishui根", maxHops: 3)
            }
            let header = passportCookieHeader(from: session.cookies)
            await logFailure(
                "汽水passport扫码确认 host=\(session.host) "
                + "拿到sessionid=\(header != nil) cookie名 "
                + session.cookies.keys.sorted().joined(separator: ","))
            session.urlSession.finishTasksAndInvalidate()
            return .confirmed(header)
        default:
            return .waiting
        }
    }

    /// pc/me probe with an explicit (not yet stored) cookie:
    /// proves the passport session is a Luna session before
    /// saving. Names/status only in the log.
    static func verifyPassportSession(
        cookieHeader: String
    ) async -> Bool {
        var components = URLComponents(
            string: "https://api.qishui.com/luna/pc/me")!
        components.queryItems = baseQueryItems()
        guard let url = components.url else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        request.setValue(passportUserAgent,
                         forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.qishui.com/",
                         forHTTPHeaderField: "Referer")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        guard let (data, response) = try? await URLSession(
                configuration: configuration).data(for: request),
              let http = response as? HTTPURLResponse else {
            await logFailure("汽水passport会话验证 pc/me 请求失败")
            return false
        }
        let fields = PlatformAccountStore.cookieFields(cookieHeader)
        let ok = parseUserID(data) != nil
        await logFailure(
            "汽水passport会话验证 pc/me HTTP \(http.statusCode) "
            + "status_code \(statusCode(data).map(String.init) ?? "无") "
            + "账号=\(ok) cookie名 "
            + fields.keys.sorted().joined(separator: ","))
        return ok
    }

    // MARK: Passport pure parsers (testable)

    struct PassportQRCodePayload {
        var token: String?
        var imageData: Data?
        var content: String?
        var expireSeconds: Int?
        var errorCode: Int?
    }

    static func parsePassportQRCode(
        _ data: Data
    ) -> PassportQRCodePayload? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { return nil }
        let inner = (root["data"] as? [String: Any]) ?? root
        var payload = PassportQRCodePayload(
            token: nil, imageData: nil, content: nil,
            expireSeconds: nil, errorCode: nil)
        payload.errorCode =
            ((inner["error_code"] as? NSNumber)
             ?? (root["error_code"] as? NSNumber))?.intValue
        payload.token = ["token", "qr_token", "qrcode_token"]
            .compactMap { inner[$0] as? String }
            .first { !$0.isEmpty }
        payload.expireSeconds =
            ["expire_time", "expire_seconds", "expires_in"]
            .compactMap { (inner[$0] as? NSNumber)?.intValue }
            .first
        if let raw = inner["qrcode"] as? String, !raw.isEmpty {
            if raw.hasPrefix("http://") || raw.hasPrefix("https://")
                || raw.contains("://") {
                payload.content = raw
            } else {
                let base64 = raw.split(separator: ",",
                                       maxSplits: 1).last
                    .map(String.init) ?? raw
                if let image = Data(base64Encoded: base64),
                   isImageData(image) {
                    payload.imageData = image
                } else {
                    // Not an image: it is the QR content string.
                    payload.content = raw
                }
            }
        }
        if payload.imageData == nil, payload.content == nil {
            payload.content = ["qrcode_index_url", "qrcode_url",
                               "qr_url", "content"]
                .compactMap { inner[$0] as? String }
                .first { !$0.isEmpty }
        }
        return payload
    }

    private static func isImageData(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(4))
        guard bytes.count >= 3 else { return false }
        return (bytes[0] == 0x89 && bytes[1] == 0x50)      // PNG
            || (bytes[0] == 0xFF && bytes[1] == 0xD8)      // JPEG
            || (bytes[0] == 0x47 && bytes[1] == 0x49)      // GIF
    }

    struct PassportQRStatusPayload {
        var status: String?
        var errorCode: Int?
        var redirectURL: String?
    }

    static func parsePassportQRStatus(
        _ data: Data
    ) -> PassportQRStatusPayload {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else {
            return PassportQRStatusPayload(
                status: nil, errorCode: nil, redirectURL: nil)
        }
        let inner = (root["data"] as? [String: Any]) ?? root
        return PassportQRStatusPayload(
            status: (inner["status"] as? String)?.lowercased(),
            errorCode: ((inner["error_code"] as? NSNumber)
                        ?? (root["error_code"] as? NSNumber))?.intValue,
            redirectURL: ["redirect_url", "redirectUrl", "next_url"]
                .compactMap { inner[$0] as? String }
                .first { !$0.isEmpty })
    }

    /// Session cookie header from a harvested jar: allowlisted
    /// passport/Luna names only, and only when a real session
    /// id is present — luna_access_code alone is not a session
    /// (that was the 1000016 bug).
    static func passportCookieHeader(
        from fields: [String: String]
    ) -> String? {
        let allowed: Set<String> = [
            "sessionid", "sessionid_ss", "sid_tt", "sid_guard",
            "uid_tt", "uid_tt_ss", "sid_ucp_v1", "ssid_ucp_v1",
            "ttwid", "odin_tt", "passport_csrf_token",
            "s_v_web_id", "msToken", "d_ticket", "x_tt_token",
            "passport_auth_status", "passport_auth_status_ss",
        ]
        let kept = fields.filter {
            allowed.contains($0.key) && !$0.value.isEmpty
        }
        guard kept["sessionid"] != nil
                || kept["sessionid_ss"] != nil else { return nil }
        return kept.keys.sorted()
            .map { "\($0)=\(kept[$0] ?? "")" }
            .joined(separator: "; ")
    }

    static func carPlaybackURL(trackID: String) async -> URL? {
        var tokenComponents = URLComponents(
            string: "https://open.qishui.com/api/luna/v1/platform/"
                + "client/token/get/")!
        tokenComponents.queryItems = carQueryItems() + [
            .init(name: "trigger_type", value: "cold_start"),
        ]
        guard let tokenData = try? await fetch(tokenComponents.url!),
              let tokenRoot = try? JSONSerialization.jsonObject(
                with: tokenData) as? [String: Any],
              let token = tokenRoot["client_token"] as? String
        else { return nil }
        var components = URLComponents(
            string: "https://open.douyin.com/api/luna/v1/platform/"
                + "media/mget/")!
        components.queryItems = carQueryItems()
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "access-token")
        request.setValue("LunaOpenSDK/1.0.10",
                         forHTTPHeaderField: "User-Agent")
        let fields = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQishuiCookie ?? "")
        var common: [String: Any] = [:]
        if let userID = fields["luna_open_id"] {
            common["user_id"] = userID
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "media_list": [["id": trackID, "type": "track"]],
            "card_context": [String: Any](),
            "common_params": common,
        ])
        guard let data = try? await fetch(request) else { return nil }
        return parseCarPlayableURL(data)
    }

    /// Plain (unencrypted) main_url inside player_info, full
    /// before preview; encrypted entries are skipped.
    static func parseCarPlayableURL(_ data: Data) -> URL? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        var full: URL?
        var preview: URL?
        func walk(_ node: Any, inPreview: Bool) {
            if let dict = node as? [String: Any] {
                let encrypted = dict["encrypt_info"] != nil
                    || dict["spade_a"] != nil
                if !encrypted,
                   let raw = (dict["main_url"] as? String)
                    ?? (dict["MainPlayUrl"] as? String),
                   let url = URL(string: raw),
                   url.scheme?.hasPrefix("http") == true {
                    if inPreview { if preview == nil { preview = url } }
                    else if full == nil { full = url }
                }
                for (key, value) in dict {
                    walk(value, inPreview: inPreview || key == "preview")
                }
            } else if let array = node as? [Any] {
                array.forEach { walk($0, inPreview: inPreview) }
            }
        }
        walk(root, inPreview: false)
        return full ?? preview
    }

    // MARK: - Comments (best-effort)

    /// Track comments from the Luna PC candidates. Luna's comment
    /// endpoints are undocumented and may demand request signing;
    /// when every candidate answers with nothing parseable this
    /// returns nil and the aggregated column simply omits 汽水
    /// instead of inventing comments.
    static func comments(trackID: String, page: Int = 0,
                         pageSize: Int = 20) async -> PlatformCommentsResult? {
        let candidates = [
            "pc/track/comment", "pc/comment/list", "pc/track/comments",
        ]
        for path in candidates {
            var components = URLComponents(
                string: "https://api.qishui.com/luna/\(path)")!
            components.queryItems = baseQueryItems() + [
                .init(name: "track_id", value: trackID),
                .init(name: "media_type", value: "track"),
                .init(name: "cursor", value: String(page * pageSize)),
                .init(name: "count", value: String(pageSize)),
            ]
            guard let data = try? await fetch(components.url!),
                  let result = parseComments(data, pageSize: pageSize)
            else { continue }
            return result
        }
        return nil
    }

    /// Tolerant comment extraction: any dict carrying comment text
    /// plus an author-ish field counts, wherever Luna nests it.
    static func parseComments(_ data: Data,
                              pageSize: Int) -> PlatformCommentsResult? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        var comments: [PlatformComment] = []
        var seen = Set<String>()
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                let content = string(dict, ["content", "text", "comment_content"])
                let authorDict = (dict["user"] as? [String: Any])
                    ?? (dict["author"] as? [String: Any]) ?? [:]
                let author = string(authorDict, ["nickname", "name", "nick"])
                    ?? string(dict, ["nickname", "author_name"])
                if let content, !content.isEmpty, let author {
                    let id = idString(dict, ["comment_id", "id", "cid"])
                        ?? "\(author)-\(content.hashValue)"
                    if seen.insert(id).inserted {
                        let rawTime = intValue(dict, ["create_time", "time", "created_at"]) ?? 0
                        comments.append(PlatformComment(
                            commentID: id, author: author,
                            avatarURL: string(authorDict, ["avatar_url", "avatar"])
                                ?? coverURL(from: authorDict)?.absoluteString,
                            content: content,
                            likedCount: intValue(dict, ["digg_count", "like_count", "liked_count"]) ?? 0,
                            timeMS: rawTime > 10_000_000_000
                                ? Int64(rawTime) : Int64(rawTime) * 1000))
                    }
                }
                dict.values.forEach(walk)
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(root)
        guard !comments.isEmpty else { return nil }
        return PlatformCommentsResult(
            comments: comments, total: comments.count,
            hasMore: comments.count >= pageSize)
    }

    // MARK: - Roaming (recommendation feed)

    /// Soda roaming batch for one of Soda's own feed modes
    /// （默认模式 `default` / 熟悉模式 `familiar` / 新鲜模式 `fresh`),
    /// passed as the `mode` parameter. Luna's feed endpoints are
    /// undocumented and may demand request signing (a_bogus) or a
    /// signed-in session; candidates are tried in order and when
    /// none returns parseable tracks this throws
    /// `roamingUnavailable` instead of inventing songs. The stored
    /// session cookie is attached by `fetch` when signed in.
    static func roamingTracks(mode: SodaRoamingMode) async throws -> [Track] {
        for path in ["pc/feed/mode", "feed/mode", "pc/radio/tracks",
                     "pc/feed/recommend", "pc/recommend/feed"] {
            var components = URLComponents(
                string: "https://api.qishui.com/luna/\(path)")!
            components.queryItems = baseQueryItems() + [
                .init(name: "mode", value: mode.rawValue),
                .init(name: "feed_mode", value: mode.rawValue),
                .init(name: "cursor", value: ""),
                .init(name: "count", value: "20"),
            ]
            guard let url = components.url,
                  let data = try? await fetch(url),
                  let tracks = parseRoaming(data), !tracks.isEmpty
            else { continue }
            return tracks
        }
        await logFailure("汽水漫游不可用：接口未返回推荐歌曲")
        throw ClientError.roamingUnavailable
    }

    /// Pure parser for a roaming feed payload: reuses the tolerant
    /// track collector, so any entity/track envelope Luna nests the
    /// songs in is found. Returns nil when nothing parseable.
    static func parseRoaming(_ data: Data) -> [Track]? {
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        var refs: [PlatformTrackRef] = []
        var seen = Set<String>()
        collectTracks(from: object, into: &refs, seen: &seen)
        guard !refs.isEmpty else { return nil }
        return refs.map { Track(platformRef: $0) }
    }

    // MARK: - Signed-in user's playlists

    /// Best-effort pull of the signed-in account's playlists from the
    /// Luna PC endpoints, with the stored session cookie attached.
    /// Luna has no documented playlist-list endpoint and may demand
    /// request signing (a_bogus); when every candidate answers with
    /// nothing usable this throws `playlistSyncUnavailable` so the UI
    /// can say so plainly instead of showing fake playlists.
    static func userPlaylists() async throws -> [PlatformPlaylistRef] {
        guard let cookie = PlatformAccountStore.storedQishuiCookie
        else { throw ClientError.playlistSyncUnavailable }
        // Beta14, from public signed-in measurements (Yinxe/
        // qishui-api APP_ENDPOINTS, probed 2026-10-17..19; Luna PC
        // signing notes in XL1126/SodaMusic-Download): account
        // endpoints need a real Luna session (sessionid cookie);
        // the car OAuth access_code/open_id alone is exchange
        // material, not a session. pc collection paths are
        // BDMS/BDTicket signed in the official client, while
        // account reads with a real session may pass unsigned.
        // GetMyPlaylists' exact upstream path is not published, so
        // candidates are tried in order and each answer's
        // status_code is logged (names/codes only, never values):
        // 1000016 = session invalid, empty body = signing gate.
        var fields = PlatformAccountStore.cookieFields(cookie)
        if fields["sessionid"] == nil, fields["sessionid_ss"] == nil,
           let access = fields["luna_access_code"] {
            let session = await exchangeSession(
                accessCode: access, openID: fields["luna_open_id"])
            if !session.isEmpty {
                PlatformAccountStore.updateQishuiCookie(refreshed: session)
                fields.merge(session) { _, new in new }
            }
        }
        if fields["sessionid"] == nil, fields["sessionid_ss"] == nil {
            await logFailure(
                "汽水歌单同步：存的只有 luna_* 车机凭证、没有 sessionid，"
                + "pc/me 必然 1000016；请到登录页用抖音 passport 扫码重新登录")
        }
        await logFailure(
            "汽水歌单同步尝试：cookie 名 \(fields.keys.sorted().joined(separator: ","))")
        // Probed live 2026-12-24 (anonymous): me/playlist and
        // me/collection/mixed are real account endpoints
        // (1000016 without a session); me/playlists and
        // pc/me/collection/playlist are 404 — pruned. The mixed
        // collection is the shape third-party clients use for
        // liked + created together (folia/qishui-music-api
        // interface shapes referenced, reimplemented).
        let candidates = ["me/playlist", "me/collection/mixed",
                          "pc/me/collection/mixed"]
        for path in candidates {
            var components = URLComponents(
                string: "https://api.qishui.com/luna/\(path)")!
            components.queryItems = baseQueryItems() + [
                .init(name: "cursor", value: "0"),
                .init(name: "count", value: "100"),
            ]
            guard let url = components.url,
                  let data = try? await fetchPreferringWeb(url)
            else { continue }
            if let playlists = try? parseUserPlaylists(data),
               !playlists.isEmpty {
                return playlists
            }
            await logFailure(
                "汽水歌单候选 \(path) 未返回歌单（status_code \(statusCode(data).map(String.init) ?? "无"))")
        }
        // Previous path: pc/me -> pc/user/playlist (both real
        // endpoints, probed 2026-12-24; pc/user/playlist requires
        // user_id). Refresh the session once if pc/me rejects it.
        var meComponents = URLComponents(
            string: "https://api.qishui.com/luna/pc/me")!
        meComponents.queryItems = baseQueryItems()
        var meData = try? await fetchPreferringWeb(meComponents.url!)
        if meData.flatMap(parseUserID) == nil {
            await refreshSession()
            meData = try? await fetchPreferringWeb(meComponents.url!)
        }
        guard let meData, let userID = parseUserID(meData) else {
            await logFailure("汽水歌单同步不可用：pc/me 未返回账号（status_code \(meData.flatMap(statusCode).map(String.init) ?? "无")，登录态可能已失效或非 Luna 会话，请重新扫码登录）")
            throw ClientError.playlistSyncUnavailable
        }
        var components = URLComponents(
            string: "https://api.qishui.com/luna/pc/user/playlist")!
        components.queryItems = baseQueryItems() + [
            .init(name: "user_id", value: userID),
            .init(name: "cursor", value: ""),
            .init(name: "count", value: "100"),
        ]
        guard let data = try? await fetchPreferringWeb(components.url!),
              let playlists = try? parseUserPlaylists(data),
              !playlists.isEmpty else {
            await logFailure("汽水歌单同步不可用：pc/user/playlist 未返回可用歌单")
            throw ClientError.playlistSyncUnavailable
        }
        return playlists
    }

    /// Luna envelope status_code, for failure diagnosis only.
    static func statusCode(_ data: Data) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { return nil }
        return (root["status_code"] as? NSNumber)?.intValue
    }

    /// The signed-in user's id from a pc/me payload (tolerant:
    /// first user-shaped id anywhere in the envelope).
    static func parseUserID(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        func walk(_ node: Any) -> String? {
            if let dict = node as? [String: Any] {
                if let id = idString(dict, ["user_id", "uid"]),
                   !id.isEmpty { return id }
                if dict["nickname"] != nil || dict["is_luna_user"] != nil,
                   let id = idString(dict, ["id"]), !id.isEmpty {
                    return id
                }
                for value in dict.values {
                    if let found = walk(value) { return found }
                }
            } else if let array = node as? [Any] {
                for value in array {
                    if let found = walk(value) { return found }
                }
            }
            return nil
        }
        return walk(root)
    }

    /// The account's「我喜欢」playlist among synced playlists, by
    /// title. Nil when Soda returns no such playlist — the UI then
    /// says so instead of showing some other playlist as liked.
    static func likedPlaylist(
        in playlists: [PlatformPlaylistRef]
    ) -> PlatformPlaylistRef? {
        playlists.first {
            $0.title.contains("我喜欢") || $0.title.contains("喜欢的音乐")
        }
    }

    /// Signed-in account profile (nickname/avatar/membership) for
    /// the account switcher. Luna has no documented profile
    /// endpoint and may demand request signing; when every
    /// candidate answers with nothing usable this returns a
    /// placeholder account (no badge) instead of fake data.
    static func accountProfile() async throws -> PlatformAccountInfo {
        guard PlatformAccountStore.storedQishuiCookie != nil else {
            throw ClientError.playlistSyncUnavailable
        }
        for path in ["pc/me", "me/profile", "pc/user/profile",
                     "pc/me/profile"] {
            var components = URLComponents(
                string: "https://api.qishui.com/luna/\(path)")!
            components.queryItems = baseQueryItems()
            guard let url = components.url,
                  let data = try? await fetch(url),
                  let info = parseAccountProfile(data) else { continue }
            return info
        }
        return PlatformAccountInfo(
            platformID: platformID,
            nickname: String(localized: "汽水音乐账号"),
            avatarURL: nil,
            membership: nil,
            signature: nil)
    }

    /// Tolerant profile parser: first nickname/avatar-shaped fields
    /// anywhere in the payload; membership only from explicit vip
    /// fields. Returns nil when no nickname is present at all.
    static func parseAccountProfile(
        _ data: Data
    ) -> PlatformAccountInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { return nil }

        func collectDicts(_ value: Any, into: inout [[String: Any]]) {
            if let dict = value as? [String: Any] {
                into.append(dict)
                for child in dict.values { collectDicts(child, into: &into) }
            } else if let list = value as? [Any] {
                for child in list { collectDicts(child, into: &into) }
            }
        }
        var dicts: [[String: Any]] = []
        collectDicts(root, into: &dicts)

        var nickname: String?
        var avatar: String?
        var membership: MembershipBadgeInfo?
        for dict in dicts {
            if nickname == nil {
                nickname = string(dict, [
                    "nickname", "nick_name", "nick", "user_name",
                    "name",
                ])
            }
            if avatar == nil {
                avatar = string(dict, [
                    "avatar_url", "avatar", "avatar_thumb", "thumb_url",
                    "head_url", "pic_url",
                ])
                // Luna often wraps images as {url_list: [...]}.
                if avatar == nil,
                   let wrapped = dict["avatar"] as? [String: Any],
                   let urls = wrapped["url_list"] as? [String] {
                    avatar = urls.first
                }
            }
            if membership == nil {
                let level = intValue(dict, [
                    "vip_level", "member_level", "vipLevel",
                ])
                let isVIP = intValue(dict, [
                    "is_vip", "vip_status", "is_member", "member_status",
                ]) ?? 0
                if isVIP > 0 || (level ?? 0) > 0 {
                    membership = MembershipBadgeInfo(
                        kind: .sodaVIP, level: level)
                }
            }
        }
        guard let nickname, !nickname.isEmpty else { return nil }
        return PlatformAccountInfo(
            platformID: platformID,
            nickname: nickname,
            avatarURL: avatar,
            membership: membership,
            signature: nil)
    }

    /// Playlist detail for a synced 汽水 playlist, same best-effort
    /// contract as `userPlaylists`.
    static func playlistDetail(id: String) async throws
        -> PlatformPlaylistResult {
        // Detail answers unsigned (probed live 2026-12-24) but
        // pages via has_more/next_cursor: count=500 still came
        // back capped with next_cursor set, so a single fetch
        // silently truncated big playlists on import. Follow
        // the cursor (bounded) and merge deduped by track id.
        var merged: PlatformPlaylistResult?
        var seen = Set<String>()
        var cursor = ""
        for _ in 0..<20 {
            var components = URLComponents(
                string: "https://api.qishui.com/luna/pc/playlist/detail")!
            components.queryItems = baseQueryItems() + [
                .init(name: "playlist_id", value: id),
                .init(name: "cursor", value: cursor),
                .init(name: "count", value: "100"),
            ]
            let data = try await fetch(components.url!)
            let page = try parsePlaylistDetail(data, playlistID: id)
            if var current = merged {
                current.tracks += page.tracks.filter {
                    seen.insert($0.trackID).inserted
                }
                merged = current
            } else {
                page.tracks.forEach { seen.insert($0.trackID) }
                merged = page
            }
            guard let next = nextCursor(data), next != cursor
            else { break }
            cursor = next
        }
        guard let merged else {
            throw ClientError.playlistSyncUnavailable
        }
        return merged
    }

    /// Pagination cursor from a playlist-detail envelope; nil
    /// when has_more is false/absent or next_cursor is empty.
    static func nextCursor(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              (root["has_more"] as? NSNumber)?.boolValue == true,
              let next = root["next_cursor"] as? String,
              !next.isEmpty else { return nil }
        return next
    }

    // MARK: - Listening report sync

    /// Best-effort pull of recent plays with play counts for the
    /// aggregated listening report.
    static func recentPlayCounts() async throws
        -> [(ref: PlatformTrackRef, plays: Int)] {
        guard PlatformAccountStore.storedQishuiCookie != nil else {
            throw ClientError.playlistSyncUnavailable
        }
        // Real table is the non-pc /luna/me/recently-played
        // (cursor is a string offset, first page "0"; probed
        // 2026-10-17..19 in Yinxe/qishui-api). The pc variant
        // pc/me/recently-played-media answers {} even signed in.
        // Rows dedupe to the latest play and carry no play count
        // in published measurements, so unless a payload actually
        // carries counts this throws and the report stays on
        // local statistics — counts are never invented.
        var components = URLComponents(
            string: "https://api.qishui.com/luna/me/recently-played")!
        components.queryItems = baseQueryItems() + [
            .init(name: "cursor", value: "0"),
            .init(name: "count", value: "100"),
        ]
        guard let url = components.url,
              let data = try? await fetchPreferringWeb(url) else {
            await logFailure("汽水听歌同步不可用：最近播放请求失败")
            throw ClientError.playlistSyncUnavailable
        }
        let rows = parseRecentPlayCounts(data)
        guard !rows.isEmpty else {
            await logFailure(
                "汽水听歌同步不可用：最近播放未返回带次数的行（status_code \(statusCode(data).map(String.init) ?? "无")），报告显示本机统计")
            throw ClientError.playlistSyncUnavailable
        }
        return rows
    }

    /// Recent plays for the 最近播放 page: rows as returned
    /// (latest first), counts only when the payload carries them
    /// — never invented. Week view keeps only rows with a
    /// timestamp inside 7 days; untimestamped rows cannot prove
    /// they belong to this week and are left to 所有时间.
    static func recentPlays(week: Bool) async throws
        -> [(ref: PlatformTrackRef, plays: Int?)] {
        guard PlatformAccountStore.storedQishuiCookie != nil else {
            throw ClientError.playlistSyncUnavailable
        }
        var components = URLComponents(
            string: "https://api.qishui.com/luna/me/recently-played")!
        components.queryItems = baseQueryItems() + [
            .init(name: "cursor", value: "0"),
            .init(name: "count", value: "100"),
        ]
        guard let url = components.url else {
            throw ClientError.playlistSyncUnavailable
        }
        let data = try await fetchPreferringWeb(url)
        let rows = parseRecentPlays(data)
        guard !rows.isEmpty else {
            throw ClientError.playlistSyncUnavailable
        }
        guard week else { return rows.map { ($0.ref, $0.plays) } }
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        return rows.filter { ($0.playedAt ?? .distantPast) >= cutoff }
            .map { ($0.ref, $0.plays) }
    }

    /// Recent-play rows in payload order, deduped; count and
    /// played-at only when explicitly present.
    static func parseRecentPlays(
        _ data: Data
    ) -> [(ref: PlatformTrackRef, plays: Int?, playedAt: Date?)] {
        guard let root = try? JSONSerialization.jsonObject(with: data)
        else { return [] }
        var rows: [(PlatformTrackRef, Int?, Date?)] = []
        var seen = Set<String>()
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let ref = trackRef(from: dict),
                   seen.insert(ref.trackID).inserted {
                    let plays = intValue(
                        dict, ["play_count", "playCount",
                               "listen_count", "listenCount"])
                    let stamp = intValue(
                        dict, ["played_at", "play_time", "last_play_time",
                               "updated_at", "timestamp"])
                    rows.append((ref, plays.flatMap { $0 > 0 ? $0 : nil },
                                 stamp.map {
                                     Date(timeIntervalSince1970:
                                         $0 > 10_000_000_000
                                             ? Double($0) / 1000
                                             : Double($0))
                                 }))
                    return
                }
                for value in dict.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(root)
        return rows
    }

    /// Tolerant recent-play parser: track-shaped dicts carrying an
    /// explicit play-count field. Tracks without a count are
    /// skipped — a bare recent list is not play counts.
    static func parseRecentPlayCounts(
        _ data: Data
    ) -> [(ref: PlatformTrackRef, plays: Int)] {
        guard let root = try? JSONSerialization.jsonObject(with: data)
        else { return [] }
        var rows: [(ref: PlatformTrackRef, plays: Int)] = []
        var seen = Set<String>()
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let ref = trackRef(from: dict),
                   let plays = intValue(dict, ["play_count", "playCount",
                                               "listen_count",
                                               "listenCount", "count"]),
                   plays > 0, seen.insert(ref.trackID).inserted {
                    rows.append((ref, plays))
                    return
                }
                for value in dict.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(root)
        return rows.sorted { $0.plays > $1.plays }
    }

    // MARK: - Play reporting

    /// Start writes the track into the account's recently-played
    /// list (`/luna/me/recently-played`); finish posts the actual
    /// played seconds to the Luna action endpoint. Both may demand
    /// signing we cannot produce; failures are swallowed, signed
    /// out is a no-op.
    static func reportPlayStart(ref: PlatformTrackRef) async {
        guard PlatformAccountStore.storedQishuiCookie != nil,
              !ref.trackID.isEmpty else { return }
        _ = try? await post(path: "me/recently-played",
                            body: recentlyPlayedBody(trackID: ref.trackID))
    }

    static func reportPlayFinish(ref: PlatformTrackRef,
                                 seconds: Int) async {
        guard PlatformAccountStore.storedQishuiCookie != nil,
              !ref.trackID.isEmpty, seconds > 0 else { return }
        _ = try? await post(
            path: "pc/action",
            body: playFinishBody(trackID: ref.trackID, seconds: seconds))
    }

    /// Pure body builders (testable).
    static func recentlyPlayedBody(trackID: String) -> [String: Any] {
        ["track_ids": [trackID]]
    }

    static func playFinishBody(trackID: String,
                               seconds: Int) -> [String: Any] {
        [
            "action": "play_finish",
            "track_id": trackID,
            "play_duration": max(0, seconds),
            "media_type": "track",
        ]
    }

    private static func post(path: String,
                             body: [String: Any]) async throws -> Data {
        var components = URLComponents(
            string: "https://api.qishui.com/luna/\(path)")!
        components.queryItems = baseQueryItems()
        guard let url = components.url else { throw ClientError.badResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body)
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        return try await fetch(request)
    }

    private static func baseQueryItems() -> [URLQueryItem] {
        [
            .init(name: "aid", value: "386088"),
            .init(name: "app_name", value: "luna_pc"),
            .init(name: "device_platform", value: "web"),
            .init(name: "channel", value: "pc_web"),
            .init(name: "version_name", value: ""),
            .init(name: "version_code", value: ""),
            .init(name: "region", value: ""),
            .init(name: "geo_region", value: ""),
            .init(name: "os_region", value: ""),
            .init(name: "sim_region", value: ""),
            .init(name: "device_id", value: ""),
            .init(name: "cdid", value: ""),
            .init(name: "iid", value: ""),
            .init(name: "network_carrier", value: ""),
            .init(name: "ac", value: ""),
            .init(name: "tz_name", value: ""),
            .init(name: "resolution", value: ""),
            .init(name: "device_type", value: ""),
            .init(name: "os_version", value: ""),
            .init(name: "fp", value: ""),
        ]
    }


    // MARK: - Web JS channel (Beta11)

    /// Native first; when it answers empty (signature gating),
    /// retry through the hidden web view. See SodaWebBridge for
    /// why this may still come back empty — then the original
    /// native error is rethrown, never fake data.
    private static func fetchWithWebFallback(_ url: URL) async throws -> Data {
        do { return try await fetch(url) } catch {
            #if os(iOS)
            if let data = try? await SodaWebBridge.fetch(url) { return data }
            #endif
            throw error
        }
    }

    /// Web channel first (playlist sync verification path),
    /// native request as degradation.
    private static func fetchPreferringWeb(_ url: URL) async throws -> Data {
        #if os(iOS)
        if let data = try? await SodaWebBridge.fetch(url) { return data }
        #endif
        return try await fetch(url)
    }

    /// Rotates the stored session against the Luna web client
    /// and merges any refreshed cookies back into the Keychain.
    static func refreshSession() async {
        guard let cookie = PlatformAccountStore.storedQishuiCookie
        else { return }
        var request = URLRequest(
            url: URL(string: "https://www.qishui.com/")!)
        request.timeoutInterval = 10
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                    + "AppleWebKit/537.36 (KHTML, like Gecko) "
                    + "Chrome/120.0 Safari/537.36",
                forHTTPHeaderField: "User-Agent")
        }
        guard let (_, response) = try? await URLSession.shared
                .data(for: request),
              let http = response as? HTTPURLResponse,
              let url = http.url else { return }
        let fields = QQQRLoginClient.setCookieFields(
            from: http.allHeaderFields, url: url)
        var refreshed: [String: String] = [:]
        for field in fields where !field.value.isEmpty {
            refreshed[field.name] = field.value
        }
        if !refreshed.isEmpty {
            PlatformAccountStore.updateQishuiCookie(
                refreshed: refreshed)
            await logFailure(
                "汽水登录态已刷新 cookie 名：\(refreshed.keys.sorted().joined(separator: ","))")
        }
    }

    // MARK: - Share-link import (zero-login fallback)

    /// Extracts a Soda playlist id from pasted share text: a full
    /// share URL (`playlist_id=...`, `/playlist/<id>`), share copy
    /// containing one, or a bare numeric id. Pure for tests.
    static func playlistID(fromShareText text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for pattern in [#"playlist_id=([0-9]+)"#,
                        #"/playlist/([0-9]+)"#,
                        #"playlistId=([0-9]+)"#] {
            if let range = trimmed.range(of: pattern,
                                         options: .regularExpression) {
                let match = String(trimmed[range])
                if let id = match.split(whereSeparator: { !$0.isNumber })
                    .last, id.count >= 5 { return String(id) }
            }
        }
        if trimmed.allSatisfy(\.isNumber), trimmed.count >= 5 {
            return trimmed
        }
        return nil
    }

    /// Imports a shared Soda playlist by id via playlist detail;
    /// no login required on this path.
    static func sharedPlaylist(shareText: String) async throws
        -> PlatformPlaylistResult {
        guard let id = playlistID(fromShareText: shareText) else {
            throw ClientError.badResponse
        }
        return try await playlistDetail(id: id)
    }

    // MARK: - Transport

    private static func fetch(_ url: URL) async throws -> Data {
        try await fetch(URLRequest(url: url))
    }

    private static func fetch(_ request: URLRequest) async throws -> Data {
        var request = request
        request.timeoutInterval = 10 // Beta9: fail faster on a hung platform request
        request.setValue("https://qishui.douyin.com/",
                         forHTTPHeaderField: "Referer")
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                    + "AppleWebKit/537.36 (KHTML, like Gecko) "
                    + "Chrome/120.0 Safari/537.36",
                forHTTPHeaderField: "User-Agent")
        }
        if let cookie = PlatformAccountStore.storedQishuiCookie {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        do {
            let (data, response) = try await URLSession.shared.data(
                for: request)
            if let http = response as? HTTPURLResponse,
               !(200..<300).contains(http.statusCode) {
                throw ClientError.badResponse
            }
            if data.isEmpty { throw ClientError.emptyResponse }
            return data
        } catch {
            await logFailure(
                "汽水音乐请求失败：\(error.localizedDescription)")
            throw error
        }
    }

    private static func logFailure(_ message: String) async {
        await MainActor.run {
            RunLogStore.shared.log(message, level: .warning,
                                   category: "qishui")
        }
    }

    // MARK: - Pure parsers (testable)

    /// Extracts tracks wherever Luna nests them (`result_groups`,
    /// `entity.track`, plain `tracks` arrays, ...). A dict counts as
    /// a track when it carries an id, a name and artist info.
    static func parseSearch(_ data: Data) throws -> PlatformSearchResult {
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { throw ClientError.badResponse }
        var tracks: [PlatformTrackRef] = []
        var seen = Set<String>()
        collectTracks(from: object, into: &tracks, seen: &seen)
        var playlists: [PlatformPlaylistRef] = []
        var seenPlaylists = Set<String>()
        collectPlaylists(from: object, into: &playlists,
                         seen: &seenPlaylists)
        return PlatformSearchResult(tracks: tracks,
                                    playlists: playlists)
    }

    /// Collects playlist-shaped dicts (id + title + a track count or
    /// cover) wherever Luna nests them. Track-shaped dicts are
    /// excluded by requiring playlist-ish fields, so a search payload
    /// never masquerades as a playlist list.
    static func parseUserPlaylists(_ data: Data) throws
        -> [PlatformPlaylistRef] {
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { throw ClientError.badResponse }
        var playlists: [PlatformPlaylistRef] = []
        var seen = Set<String>()
        collectPlaylists(from: object, into: &playlists, seen: &seen)
        return playlists
    }

    private static func collectPlaylists(
        from node: Any, into playlists: inout [PlatformPlaylistRef],
        seen: inout Set<String>
    ) {
        if let dict = node as? [String: Any] {
            if let ref = playlistRef(from: dict) {
                if seen.insert(ref.playlistID).inserted {
                    playlists.append(ref)
                }
                return
            }
            for value in dict.values {
                collectPlaylists(from: value, into: &playlists, seen: &seen)
            }
        } else if let array = node as? [Any] {
            for value in array {
                collectPlaylists(from: value, into: &playlists, seen: &seen)
            }
        }
    }

    private static func playlistRef(
        from dict: [String: Any]
    ) -> PlatformPlaylistRef? {
        if let inner = dict["playlist"] as? [String: Any],
           let ref = playlistRef(from: inner) {
            return ref
        }
        if let entity = dict["entity"] as? [String: Any],
           let ref = playlistRef(from: entity) {
            return ref
        }
        guard let title = string(dict, ["title"]), !title.isEmpty,
              let id = idString(dict, ["playlist_id", "playlistId", "id"]),
              !id.isEmpty else { return nil }
        let count = intValue(dict, ["track_count", "trackCount",
                                    "count_tracks", "song_count",
                                    "count"])
        let cover = coverURL(from: dict)
        // A bare id+title is too weak (albums/artists look like that);
        // require a count or a cover, and no artist list (a track).
        guard count != nil || cover != nil,
              artistNames(from: dict).isEmpty else { return nil }
        return PlatformPlaylistRef(
            platformID: platformID, playlistID: id, title: title,
            coverURL: cover?.absoluteString, trackCount: count)
    }

    static func parsePlaylistDetail(_ data: Data, playlistID: String) throws
        -> PlatformPlaylistResult {
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { throw ClientError.badResponse }
        var tracks: [PlatformTrackRef] = []
        var seen = Set<String>()
        collectTracks(from: object, into: &tracks, seen: &seen)
        guard !tracks.isEmpty else {
            throw ClientError.playlistSyncUnavailable
        }
        let playlist = (try? parseUserPlaylists(data))?
            .first { $0.playlistID == playlistID }
        return PlatformPlaylistResult(
            playlist: playlist ?? PlatformPlaylistRef(
                platformID: platformID, playlistID: playlistID, title: ""),
            tracks: tracks)
    }

    private static func collectTracks(
        from node: Any, into tracks: inout [PlatformTrackRef],
        seen: inout Set<String>
    ) {
        if let dict = node as? [String: Any] {
            if let ref = trackRef(from: dict) {
                if seen.insert(ref.trackID).inserted { tracks.append(ref) }
                return
            }
            for value in dict.values {
                collectTracks(from: value, into: &tracks, seen: &seen)
            }
        } else if let array = node as? [Any] {
            for value in array {
                collectTracks(from: value, into: &tracks, seen: &seen)
            }
        }
    }

    private static func trackRef(
        from dict: [String: Any]
    ) -> PlatformTrackRef? {
        // Unwrap entity/track envelopes one level.
        if let inner = dict["track"] as? [String: Any],
           let ref = trackRef(from: inner) {
            return ref
        }
        if let entity = dict["entity"] as? [String: Any],
           let ref = trackRef(from: entity) {
            return ref
        }
        guard let name = string(dict, ["name", "title"]), !name.isEmpty,
              let id = idString(dict, ["id", "track_id", "trackId"]),
              !id.isEmpty else { return nil }
        let artists = artistNames(from: dict)
        guard !artists.isEmpty else { return nil }

        let album = dict["album"] as? [String: Any]
        let albumName = album.flatMap { string($0, ["name", "title"]) }
        let cover = coverURL(from: album) ?? coverURL(from: dict)
        let duration = intValue(dict, ["duration", "duration_ms",
                                       "durationMs"])
        return PlatformTrackRef(
            platformID: platformID,
            trackID: id,
            title: name,
            artist: artists.joined(separator: " / "),
            album: albumName,
            durationMS: duration.map { $0 < 10_000 ? $0 * 1000 : $0 },
            coverURL: cover?.absoluteString)
    }

    private static func artistNames(from dict: [String: Any]) -> [String] {
        if let artists = dict["artists"] as? [[String: Any]] {
            let names = artists.compactMap { string($0, ["name"]) }
            if !names.isEmpty { return names }
        }
        if let artist = dict["artist"] as? [String: Any],
           let name = string(artist, ["name"]) {
            return [name]
        }
        if let name = string(dict, ["artist_name", "artistName", "singer"]) {
            return [name]
        }
        return []
    }

    /// Luna image envelope (verified live 2026-12-24):
    /// `url_cover: {uri, urls: ["https://p3-luna.douyinpic.com/img/"],
    /// template_prefix: "tplv-b829550vbb"}` — the urls are bare
    /// prefixes; the playable cover is prefix + uri +
    /// "~<template_prefix>-crop-center:300:300.jpeg" (200 JPEG;
    /// prefix alone and prefix+uri both 400). Other envelopes
    /// carry complete urls in `url_list`.
    static func coverURL(from dict: [String: Any]?) -> URL? {
        guard let dict else { return nil }
        for key in ["url_cover", "cover", "cover_url", "pic_url",
                    "album_pic", "url_avatar"] {
            if let cover = dict[key] as? [String: Any] {
                if let url = lunaImageURL(from: cover) { return url }
            }
            if let value = dict[key] as? String,
               let url = URL(string: value), url.scheme == "https",
               !value.hasSuffix("/img/") {
                return url
            }
        }
        return nil
    }

    static func lunaImageURL(from cover: [String: Any]) -> URL? {
        if let list = (cover["url_list"] as? [String])
            ?? (cover["urls"] as? [String]),
           let complete = list.first(where: {
               $0.hasPrefix("https://") && !$0.hasSuffix("/img/")
           }), let url = URL(string: complete) {
            return url
        }
        guard let uri = cover["uri"] as? String, !uri.isEmpty,
              let prefix = (cover["urls"] as? [String])?.first,
              prefix.hasPrefix("https://") else { return nil }
        let template = cover["template_prefix"] as? String
            ?? "tplv-b829550vbb"
        return URL(string: prefix + uri
            + "~\(template)-crop-center:300:300.jpeg")
    }

    /// Finds the player-info URL inside a `track_v2` payload.
    static func parsePlayerInfoURL(_ data: Data) -> URL? {
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        return findString(in: object, keys: [
            "url_player_info", "URLPlayerInfo", "player_info_url",
            "urlPlayerInfo",
        ]).flatMap { URL(string: $0) }
    }

    /// Finds a playable audio URL: `main_url` (plain or base64, as
    /// Douyin play-info payloads use) or any https audio-looking URL.
    static func parsePlayableURL(_ data: Data) -> URL? {
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        if let main = findString(in: object, keys: ["main_url", "mainUrl"]) {
            if let url = URL(string: main), url.scheme == "https" {
                return url
            }
            if let decoded = Data(base64Encoded: main),
               let text = String(data: decoded, encoding: .utf8),
               let url = URL(string: text), url.scheme == "https" {
                return url
            }
        }
        var found: URL?
        walkStrings(in: object) { value in
            guard found == nil, value.hasPrefix("https://") else { return }
            let lower = value.lowercased()
            if lower.contains(".m4a") || lower.contains(".mp3")
                || lower.contains("audio") {
                found = URL(string: value)
            }
        }
        return found
    }

    private static func findString(in node: Any, keys: [String]) -> String? {
        if let dict = node as? [String: Any] {
            for key in keys {
                if let value = dict[key] as? String, !value.isEmpty {
                    return value
                }
            }
            for value in dict.values {
                if let found = findString(in: value, keys: keys) {
                    return found
                }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let found = findString(in: value, keys: keys) {
                    return found
                }
            }
        }
        return nil
    }

    private static func walkStrings(in node: Any,
                                    visit: (String) -> Void) {
        if let dict = node as? [String: Any] {
            for value in dict.values { walkStrings(in: value, visit: visit) }
        } else if let array = node as? [Any] {
            for value in array { walkStrings(in: value, visit: visit) }
        } else if let string = node as? String {
            visit(string)
        }
    }

    private static func string(_ dict: [String: Any],
                               _ keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private static func idString(_ dict: [String: Any],
                                 _ keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty {
                return value
            }
            if let value = dict[key] as? NSNumber {
                return value.stringValue
            }
        }
        return nil
    }

    private static func intValue(_ dict: [String: Any],
                                 _ keys: [String]) -> Int? {
        for key in keys {
            if let value = dict[key] as? NSNumber {
                return value.intValue
            }
        }
        return nil
    }
}
