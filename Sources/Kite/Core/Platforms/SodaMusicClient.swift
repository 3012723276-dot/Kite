import CryptoKit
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
        /// Beta18: the entity is a Douyin-side original/clip that
        /// Luna's catalog does not carry, and a same-name search
        /// inside 汽水音乐 found no corresponding version either.
        /// Distinct from `noPlayableURL` (signing/login trouble)
        /// so the player can say so plainly instead of implying
        /// re-login would fix it.
        case noCorrespondingVersion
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
            case .noCorrespondingVersion:
                return String(localized:
                    "汽水音乐里没有这首歌的对应版本（可能是抖音原声/剪辑，未收录进汽水音乐曲库）")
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
        let all = try parseSearch(try await searchData("all", keyword))
        var playlists = all.playlists
        if let data = try? await searchData("playlist", keyword),
           let more = try? parseSearch(data) {
            let known = Set(playlists.map(\.playlistID))
            playlists += more.playlists.filter {
                !known.contains($0.playlistID)
            }
        }
        return PlatformSearchResult(
            tracks: all.tracks, playlists: playlists,
            artists: all.artists, albums: all.albums)
    }

    private static func searchData(_ path: String,
                                   _ keyword: String) async throws -> Data {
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

    /// Beta17 categorized search, same tabs as NetEase
    /// （综合/单曲/歌手/专辑/歌单）. Verified live 2026-12-25
    /// unauthenticated: search/all groups top_results/artists/
    /// tracks/albums/playlists; search/artist, search/album and
    /// search/playlist each return their own full group.
    /// 单曲 has no unsigned endpoint (search/track is empty),
    /// so it reads the tracks group of search/all.
    static func searchCategory(keyword: String,
                               category: PlatformSearchCategory)
        async throws -> PlatformSearchResult {
        switch category {
        case .all, .songs:
            return try parseSearch(
                try await searchData("all", keyword))
        case .artists:
            return try parseSearch(
                try await searchData("artist", keyword))
        case .albums:
            return try parseSearch(
                try await searchData("album", keyword))
        case .playlists:
            return try parseSearch(
                try await searchData("playlist", keyword))
        }
    }

    // MARK: - Playback

    /// Beta18 原平台优先：汽水歌单的歌先在汽水音乐内把路走完——
    /// 按实体真实 `media_type` 取链（抖音收藏里的原声/剪辑实体
    /// 不是 Luna `track`，以前 trackRef 把 media_type 丢了、取链
    /// 又写死 track，这类歌必然失败），失败再按歌名+歌手在汽水
    /// 音乐内搜同名版本兜底（时长接近优先）。只有汽水音乐内
    /// 确实没有对应版本才抛 `noCorrespondingVersion`，由播放器
    /// 决定要不要兜底其他平台音源；绝不直接跳 QQ音乐等其他源。
    static func playbackURL(ref: PlatformTrackRef) async throws -> URL {
        do {
            return try await playbackURLOnce(ref: ref)
        } catch {
            let fallback = await sameNameFallbackRefs(for: ref)
            switch fallback {
            case .candidates(let candidates):
                for candidate in candidates {
                    await logFailure(
                        "汽水原实体取链失败（media_type="
                        + "\(ref.extra?["mediaType"] ?? "track")），"
                        + "改用汽水音乐同名版本 track="
                        + candidate.trackID)
                    if let url = try? await playbackURLOnce(
                        ref: candidate) {
                        return url
                    }
                }
                // A same-name version exists in the catalog but
                // would not resolve either — that is signing /
                // login trouble, not a missing version.
                throw error
            case .noMatch:
                await logFailure(
                    "汽水音乐无对应版本：《\(ref.title)》"
                    + "（media_type="
                    + "\(ref.extra?["mediaType"] ?? "track")）"
                    + "同名搜索无匹配")
                throw ClientError.noCorrespondingVersion
            case .searchFailed:
                throw error
            }
        }
    }

    private enum SameNameFallback {
        case candidates([PlatformTrackRef])
        case noMatch
        case searchFailed
    }

    /// Same title+artist versions inside 汽水音乐, best first
    /// (exact title, artist overlap, closest duration). The
    /// original entity itself is excluded; non-`track` entities
    /// are excluded too — the point is finding the Luna catalog
    /// version of a Douyin-side original/clip. Duration is a
    /// preference, not a gate: a 30-second clip's full version
    /// is minutes long, so the matcher's ±15s rejection must
    /// not apply here.
    private static func sameNameFallbackRefs(
        for ref: PlatformTrackRef
    ) async -> SameNameFallback {
        let keyword = ref.artist.isEmpty
            ? ref.title : "\(ref.title) \(ref.artist)"
        guard let result = try? await searchSongs(keyword: keyword)
        else { return .searchFailed }
        let ranked = rankedSameNameRefs(
            result.tracks, wantedTitle: ref.title,
            wantedArtist: ref.artist,
            wantedDurationMS: ref.durationMS ?? 0,
            excludingTrackID: ref.trackID)
        return ranked.isEmpty ? .noMatch : .candidates(ranked)
    }

    /// Pure ranking for the same-name fallback (testable):
    /// title must match (exact after normalization, or one
    /// containing the other); when both sides name an artist
    /// they must overlap; closer duration ranks higher.
    static func rankedSameNameRefs(
        _ refs: [PlatformTrackRef], wantedTitle: String,
        wantedArtist: String, wantedDurationMS: Int,
        excludingTrackID: String
    ) -> [PlatformTrackRef] {
        let wantedTitleKey = PlaybackSourceMatcher.normalized(wantedTitle)
        guard !wantedTitleKey.isEmpty else { return [] }
        let wantedArtistKey =
            PlaybackSourceMatcher.normalized(wantedArtist)
        var scored: [(ref: PlatformTrackRef, score: Int)] = []
        for candidate in refs {
            guard candidate.platformID == platformID,
                  candidate.trackID != excludingTrackID,
                  (candidate.extra?["mediaType"] ?? "track") == "track"
            else { continue }
            let titleKey =
                PlaybackSourceMatcher.normalized(candidate.title)
            guard !titleKey.isEmpty else { continue }
            var score: Int
            if titleKey == wantedTitleKey {
                score = 100
            } else if titleKey.contains(wantedTitleKey)
                        || wantedTitleKey.contains(titleKey) {
                score = 70
            } else {
                continue
            }
            let artistKey =
                PlaybackSourceMatcher.normalized(candidate.artist)
            if !wantedArtistKey.isEmpty, !artistKey.isEmpty {
                if artistKey == wantedArtistKey {
                    score += 40
                } else if artistKey.contains(wantedArtistKey)
                            || wantedArtistKey.contains(artistKey) {
                    score += 25
                } else {
                    let wantedParts = wantedArtist
                        .split(whereSeparator: { "/、,&".contains($0) })
                        .map { PlaybackSourceMatcher.normalized(String($0)) }
                        .filter { !$0.isEmpty }
                    guard wantedParts.contains(
                        where: { artistKey.contains($0) })
                    else { continue }
                    score += 15
                }
            }
            if wantedDurationMS > 0,
               let duration = candidate.durationMS, duration > 0 {
                // Closer is better, capped so duration never
                // outweighs a title/artist difference.
                let diffSeconds =
                    abs(wantedDurationMS - duration) / 1000
                score += max(0, 20 - diffSeconds / 10)
            }
            scored.append((candidate, score))
        }
        return scored
            .sorted { $0.score > $1.score }
            .prefix(5)
            .map(\.ref)
    }

    /// Two-stage Luna playback: `track_v2` returns a player-info URL,
    /// whose payload carries the actual audio stream URL.
    private static func playbackURLOnce(
        ref: PlatformTrackRef
    ) async throws -> URL {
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
        // Beta18: the entity's real media_type (kept in
        // `extra["mediaType"]` by trackRef), never hardcoded —
        // Douyin-side originals/clips in 抖音收藏 are not Luna
        // `track` entities and resolve only under their own type.
        let mediaType = ref.extra?["mediaType"] ?? "track"
        if let car = await carPlaybackURL(trackID: ref.trackID,
                                          mediaType: mediaType) {
            return car
        }
        reasons.append("车机通道无播放信息")
        for path in ["h5/track_v2", "h5/seo_track",
                     "pc/track_v2", "track_v2"] {
            var components = URLComponents(
                string: "https://api.qishui.com/luna/\(path)")!
            var items = baseQueryItems() + [
                .init(name: "track_id", value: ref.trackID),
                .init(name: "media_type", value: mediaType),
                .init(name: "queue_type", value: ""),
            ]
            if mediaType != "track" {
                // Non-track entities are keyed by media_id in
                // Luna's media envelopes; send both spellings.
                items.append(.init(name: "media_id",
                                   value: ref.trackID))
            }
            components.queryItems = items
            guard let url = components.url else { continue }
            let data: Data
            do {
                data = try await fetchWithWebFallback(url)
            } catch {
                reasons.append("\(path): \(error.localizedDescription)")
                continue
            }
            if let direct = parsePlayableURL(data) { return direct }
            var playerInfo = parsePlayerInfoURL(data)
            if playerInfo == nil {
                // Beta19: a stale web-login cookie can poison
                // an otherwise anonymous-playable track (200 +
                // status_code error body). Retry once with no
                // cookie at all before giving up on this path.
                if let anon = try? await fetchAnonymous(url) {
                    if let direct = parsePlayableURL(anon) {
                        return direct
                    }
                    playerInfo = parsePlayerInfoURL(anon)
                    if playerInfo != nil {
                        reasons.append("\(path): 带登录 cookie 失败，匿名重试拿到播放信息")
                    }
                }
            }
            guard let playerInfo else {
                reasons.append("\(path): 无播放信息（\(data.count) 字节，status_code \(statusCode(data).map(String.init) ?? "无")）")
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

    /// auth_code -> access_code/open_id, then the full car
    /// ticket-guard credential (Beta19). Interface shapes
    /// reimplemented from the MIT qishui-music-api protocol
    /// description (checked 2026-12-25, no code copied):
    /// access_code alone never made playback work — the car
    /// media endpoint only issues player_info when
    /// `common_params.user_id` carries the account id, and
    /// that id comes from `/me/info/` signed with the
    /// ticket-guard credential (P-256 key + CSR exchanged at
    /// `get_access_ticket`). The credential rides in the
    /// stored cookie string as `luna_*` fields (per account
    /// slot, Keychain) and is stripped from every Cookie
    /// header before sending.
    static func carExchange(authCode: String) async throws -> String {
        var components = URLComponents(
            string: "https://open.qishui.com/api/luna/v1/platform/"
                + "access/code/get/")!
        components.queryItems = carQueryItems() + [
            .init(name: "auth_code", value: authCode),
        ]
        let (data, _) = try await fetchCar(URLRequest(url: components.url!))
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { throw ClientError.badResponse }
        func find(_ node: Any, _ key: String) -> String? {
            if let dict = node as? [String: Any] {
                if let value = dict[key] as? String, !value.isEmpty {
                    return value
                }
                if let value = dict[key] as? NSNumber {
                    return value.stringValue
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
        if let expires = find(root, "expires_time") {
            fields["luna_expires_at"] = expires
        }
        // Ticket-guard credential + account user id: the half
        // Beta18 was missing, without which car playback
        // returns no player_info at all.
        do {
            let credential = try await carTicket(
                accessCode: access,
                openID: fields["luna_open_id"] ?? "",
                existing: nil)
            for (key, value) in credential.fields {
                fields[key] = value
            }
            if let userID = await carMeUserID(credential: credential) {
                fields["luna_user_id"] = userID
            } else {
                await logFailure(
                    "汽水车机票据已拿到但 /me/info/ 没返回账号 id，"
                    + "车机播放仍可能无播放信息")
            }
        } catch {
            await logFailure(
                "汽水车机票据换取失败：\(error.localizedDescription)")
        }
        // Best-effort session harvest stays as a fallback for
        // playlist sync; the ticket above is what playback
        // actually needs.
        for (key, value) in await exchangeSession(
            accessCode: access, openID: fields["luna_open_id"]) {
            fields[key] = value
        }
        return fields.keys.sorted()
            .map { "\($0)=\(fields[$0] ?? "")" }
            .joined(separator: "; ")
    }

    /// Car ticket-guard credential for one account slot.
    struct CarCredential {
        var ticket: String
        var guardKeyRaw: Data
        var guardCert: String
        var guardTsSign: String
        var userID: String?

        var fields: [String: String] {
            var out = [
                "luna_ticket": ticket,
                "luna_guard_key": guardKeyRaw.base64EncodedString(),
                "luna_guard_cert": guardCert,
                "luna_guard_ts_sign": guardTsSign,
            ]
            if let userID { out["luna_user_id"] = userID }
            return out
        }

        init(ticket: String, guardKeyRaw: Data, guardCert: String,
             guardTsSign: String, userID: String? = nil) {
            self.ticket = ticket
            self.guardKeyRaw = guardKeyRaw
            self.guardCert = guardCert
            self.guardTsSign = guardTsSign
            self.userID = userID
        }

        init?(fields: [String: String]) {
            guard let ticket = fields["luna_ticket"],
                  let keyB64 = fields["luna_guard_key"],
                  let key = Data(base64Encoded: keyB64),
                  let cert = fields["luna_guard_cert"],
                  let tsSign = fields["luna_guard_ts_sign"]
            else { return nil }
            self.init(ticket: ticket, guardKeyRaw: key,
                      guardCert: cert, guardTsSign: tsSign,
                      userID: fields["luna_user_id"])
        }
    }

    /// access_code -> ticket/ts_sign/client_cert. A fresh
    /// P-256 key + PKCS#10 CSR is generated per authorization
    /// (renewal reuses the stored key/cert pair).
    static func carTicket(accessCode: String, openID: String,
                          existing: CarCredential?)
        async throws -> CarCredential {
        let privateKey: P256.Signing.PrivateKey
        var headers = ["bd-ticket-guard-version": "1"]
        if let existing,
           let key = try? P256.Signing.PrivateKey(
               rawRepresentation: existing.guardKeyRaw) {
            privateKey = key
            headers["bd-ticket-guard-client-cert"] = existing.guardCert
        } else {
            privateKey = P256.Signing.PrivateKey()
            headers["bd-ticket-guard-client-csr"] =
                carCSRBase64(privateKey: privateKey)
        }
        var components = URLComponents(
            string: "https://open-client.douyin.com/passport/open/"
                + "get_access_ticket/")!
        components.queryItems = [
            .init(name: "aid", value: "1128"),
            .init(name: "client_key", value: "aw4bbxfujo741d09"),
            .init(name: "device_platform", value: "android"),
        ]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded",
                         forHTTPHeaderField: "Content-Type")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        var form = URLComponents()
        form.queryItems = [
            .init(name: "access_code", value: accessCode),
            .init(name: "open_id", value: openID),
        ]
        request.httpBody = form.percentEncodedQuery?
            .data(using: .utf8)
        let (_, response) = try await fetchCar(request)
        guard let raw = response.value(
                forHTTPHeaderField: "bd-ticket-guard-server-data"),
              let decoded = Data(base64Encoded: raw),
              let object = try? JSONSerialization.jsonObject(
                  with: decoded) as? [String: Any],
              let ticket = object["ticket"] as? String,
              let tsSign = object["ts_sign"] as? String,
              let cert = object["client_cert"] as? String,
              !ticket.isEmpty, !tsSign.isEmpty, !cert.isEmpty
        else { throw ClientError.badResponse }
        return CarCredential(
            ticket: ticket,
            guardKeyRaw: privateKey.rawRepresentation,
            guardCert: cert.contains("-----BEGIN")
                ? Data(cert.utf8).base64EncodedString() : cert,
            guardTsSign: tsSign,
            userID: existing?.userID)
    }

    /// Ticket-guard signed account request headers: the
    /// private key signs `ticket/path/timestamp` per request.
    static func carGuardHeaders(
        credential: CarCredential, path: String
    ) -> [String: String]? {
        guard let key = try? P256.Signing.PrivateKey(
                rawRepresentation: credential.guardKeyRaw)
        else { return nil }
        let timestamp = Int(Date().timeIntervalSince1970)
        let content = "ticket=\(credential.ticket)"
            + "&path=/api/luna/v1/platform\(path)"
            + "&timestamp=\(timestamp)"
        guard let signature = try? key.signature(
                for: Data(content.utf8)) else { return nil }
        let clientData: [String: Any] = [
            "ts_sign": credential.guardTsSign,
            "req_content": "ticket,path,timestamp",
            "req_sign": signature.derRepresentation
                .base64EncodedString(),
            "timestamp": timestamp,
        ]
        guard let data = try? JSONSerialization.data(
                withJSONObject: clientData) else { return nil }
        return [
            "access-token": credential.ticket,
            "bd-ticket-guard-version": "1",
            "bd-ticket-guard-client-cert": credential.guardCert,
            "bd-ticket-guard-client-data":
                data.base64EncodedString(),
        ]
    }

    /// `/me/info/` with the ticket credential -> account id
    /// (`my_info.id`), the `user_id` car playback needs.
    static func carMeUserID(
        credential: CarCredential
    ) async -> String? {
        var components = URLComponents(
            string: "https://open.douyin.com/api/luna/v1/platform/"
                + "me/info/")!
        components.queryItems = carQueryItems()
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        guard let headers = carGuardHeaders(
            credential: credential, path: "/me/info/")
        else { return nil }
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        var common: [String: Any] = [:]
        if let userID = credential.userID {
            common["user_id"] = userID
        }
        request.httpBody = try? JSONSerialization.data(
            withJSONObject: ["common_params": common])
        guard let (data, _) = try? await fetchCar(request),
              let root = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        func findMyInfo(_ node: Any) -> [String: Any]? {
            if let dict = node as? [String: Any] {
                if let info = dict["my_info"] as? [String: Any] {
                    return info
                }
                for value in dict.values {
                    if let hit = findMyInfo(value) { return hit }
                }
            } else if let array = node as? [Any] {
                for value in array {
                    if let hit = findMyInfo(value) { return hit }
                }
            }
            return nil
        }
        guard let info = findMyInfo(root) else { return nil }
        if let id = info["id"] as? String, !id.isEmpty { return id }
        if let id = info["id"] as? NSNumber { return id.stringValue }
        return nil
    }

    /// PKCS#10 CSR (subject CN=bd-ticket-guard) for the
    /// ticket-guard key, base64 of the PEM text — the shape
    /// `get_access_ticket` expects in the client-csr header.
    static func carCSRBase64(
        privateKey: P256.Signing.PrivateKey
    ) -> String {
        func der(_ tag: UInt8, _ values: [Data]) -> Data {
            let body = values.reduce(Data(), +)
            var out = Data([tag])
            if body.count < 128 {
                out.append(UInt8(body.count))
            } else if body.count < 256 {
                out.append(contentsOf: [0x81, UInt8(body.count)])
            } else {
                out.append(contentsOf: [
                    0x82, UInt8(body.count >> 8),
                    UInt8(body.count & 0xff)])
            }
            out.append(body)
            return out
        }
        func oid(_ bytes: [UInt8]) -> Data { der(0x06, [Data(bytes)]) }
        func utf8(_ value: String) -> Data {
            der(0x0c, [Data(value.utf8)])
        }
        let subject = der(0x30, [(3, "bd-ticket-guard"),
                                 (11, ""), (10, "")].map { id, value in
            der(0x31, [der(0x30, [oid([0x55, 0x04, UInt8(id)]),
                                  utf8(value)])])
        })
        // SubjectPublicKeyInfo: ecPublicKey + prime256v1,
        // BIT STRING wrapping the uncompressed point.
        let spki = der(0x30, [
            der(0x30, [oid([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01]),
                       oid([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01,
                            0x07])]),
            der(0x03, [Data([0x00])
                       + privateKey.publicKey.x963Representation]),
        ])
        let info = der(0x30, [der(0x02, [Data([0x00])]), subject,
                              spki, der(0xa0, [])])
        let algorithm = der(0x30, [
            oid([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02])])
        let signature = (try? privateKey.signature(for: info))?
            .derRepresentation ?? Data()
        let request = der(0x30, [
            info, algorithm,
            der(0x03, [Data([0x00]) + signature])])
        let b64 = request.base64EncodedString()
        var lines: [String] = []
        var index = b64.startIndex
        while index < b64.endIndex {
            let next = b64.index(index, offsetBy: 64,
                                 limitedBy: b64.endIndex)
                ?? b64.endIndex
            lines.append(String(b64[index..<next]))
            index = next
        }
        let pem = "-----BEGIN CERTIFICATE REQUEST-----\n"
            + lines.joined(separator: "\n")
            + "\n-----END CERTIFICATE REQUEST-----\n"
        return Data(pem.utf8).base64EncodedString()
    }

    /// Car-channel transport: no cookie, no Referer, car UA.
    /// The web session cookie must never ride along here —
    /// a stale web cookie is exactly what made anonymous-
    /// playable tracks fail for web-login accounts.
    static func fetchCar(
        _ request: URLRequest
    ) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.timeoutInterval = 15
        request.setValue("LunaOpenSDK/1.0.10",
                         forHTTPHeaderField: "User-Agent")
        request.setValue(nil, forHTTPHeaderField: "Cookie")
        request.setValue(nil, forHTTPHeaderField: "Referer")
        let (data, response) = try await URLSession.shared.data(
            for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClientError.badResponse
        }
        if !(200..<300).contains(http.statusCode) {
            throw ClientError.badResponse
        }
        return (data, http)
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
    // Same-origin passport hosts are tried in order (to dodge the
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

        /// Which candidate channel issued this code, so the
        /// login page can exclude exactly that channel and
        /// re-issue on the next one when polling is
        /// risk-blocked (4031) instead of polling it forever.
        var candidateKey: String { "\(session.host)|\(session.aid)" }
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
        /// error_code 4031: risk gate refused the poll. The
        /// server description rides along so the UI can show
        /// why instead of a silent「扫了没反应」. Polling this
        /// channel further is pointless — switch candidate.
        case riskBlocked(String?)
    }

    private struct PassportCandidate {
        var host: String
        var pathPrefix: String
        var aid: String
        var appName: String
        var service: String
    }

    // Beta17 probe (2026-12-25, unauthenticated): aid 386088
    // (luna_pc) answers get_qrcode with error_code 4031
    // "当前版本过低，需要 2.8.8 及以上版本" on every host —
    // that was the Beta16 二维码获取失败. Douyin web (aid
    // 6383) returns error_code 0 + token + QR image once the
    // passport_jssdk_* params below are present (without
    // them 6383 also 4031s). Same account system, so the
    // sessionid is the one Luna account endpoints accept;
    // 386088 candidates stay as later fallbacks.
    //
    // Beta18 (真机反馈): aid 6383 出码正常，但轮询
    // check_qrconnect 被风控 4031，扫了没反应，轮询首次
    // 4031 时登录页排除该通道重新出码（见
    // `passportQRCode(excluding:)`）。
    // Beta20: 番茄作家通道删掉——扫出来不是抖音/汽水，
    // 用户明确不要。抖音扫码只剩抖音 (6383) 与汽水
    // (386088) 通道。
    private static let passportCandidates: [PassportCandidate] = [
        .init(host: "login.douyin.com", pathPrefix: "/passport/web/",
              aid: "6383", appName: "douyin_web",
              service: "https://www.douyin.com"),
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

    static func passportQueryItems(
        session: PassportQRSession, extra: [URLQueryItem] = []
    ) -> [URLQueryItem] {
        [
            .init(name: "passport_jssdk_version", value: "3.4.4"),
            .init(name: "passport_jssdk_type", value: "normal"),
            .init(name: "is_from_ttaccountsdk", value: "1"),
            .init(name: "is_from_iesaccountsaas", value: "1"),
            .init(name: "account_sdk_source", value: "web"),
            .init(name: "aid", value: session.aid),
            .init(name: "app_name", value: session.appName),
            .init(name: "device_platform", value: "web_app"),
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
    /// `excluding` holds candidate keys (`host|aid`, see
    /// `PassportQRCode.candidateKey`) whose polling was
    /// risk-blocked (4031) — Beta18 auto-switch: the login
    /// page re-issues excluding the blocked channel instead
    /// of leaving the user scanning a dead code.
    static func passportQRCode(
        excluding: Set<String> = []
    ) async throws -> PassportQRCode {
        var reasons: [String] = []
        for candidate in passportCandidates
        where !excluding.contains("\(candidate.host)|\(candidate.aid)") {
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
                    + "说明=\(payload?.description ?? "无") "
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
        if payload.errorCode == 4031 {
            // Beta18: stop here — further polls of this
            // channel stay 4031 (aid 6383 真机实测), so the
            // login page switches candidate and re-issues
            // instead of silently polling a dead code.
            await logFailure(
                "汽水passport扫码被风控4031 host=\(session.host) "
                + "aid=\(session.aid) 说明="
                + "\(payload.description ?? "无")，停止轮询该通道")
            session.urlSession.finishTasksAndInvalidate()
            return .riskBlocked(payload.description)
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
        var description: String?
    }

    static func parsePassportQRCode(
        _ data: Data
    ) -> PassportQRCodePayload? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { return nil }
        let inner = (root["data"] as? [String: Any]) ?? root
        var payload = PassportQRCodePayload(
            token: nil, imageData: nil, content: nil,
            expireSeconds: nil, errorCode: nil,
            description: nil)
        payload.errorCode =
            ((inner["error_code"] as? NSNumber)
             ?? (root["error_code"] as? NSNumber))?.intValue
        payload.description =
            (inner["description"] as? String)
            ?? (root["description"] as? String)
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
        var description: String?
    }

    static func parsePassportQRStatus(
        _ data: Data
    ) -> PassportQRStatusPayload {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else {
            return PassportQRStatusPayload(
                status: nil, errorCode: nil, redirectURL: nil,
                description: nil)
        }
        let inner = (root["data"] as? [String: Any]) ?? root
        return PassportQRStatusPayload(
            status: (inner["status"] as? String)?.lowercased(),
            errorCode: ((inner["error_code"] as? NSNumber)
                        ?? (root["error_code"] as? NSNumber))?.intValue,
            redirectURL: ["redirect_url", "redirectUrl", "next_url"]
                .compactMap { inner[$0] as? String }
                .first { !$0.isEmpty },
            description: (inner["description"] as? String)
                ?? (root["description"] as? String))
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

    /// Car-channel playback. Beta19 真机日志 (2026-12-25):
    /// ticket + user_id both present, yet media/mget answered
    /// 9962/14498 bytes with no plaintext address — the same
    /// size class as an anonymous mget, which carries no
    /// player_info at all (verified live 2026-12-25). So one
    /// fixed request shape is not enough: try, in order,
    /// client_token + string user_id, ticket-guard signed +
    /// string user_id, then both again with a numeric
    /// user_id, parsing each answer (base64 main_url
    /// included) before moving on. Every failed attempt logs
    /// a structural summary (keys/counts only, never URLs or
    /// credential values) so the next round is diagnosable
    /// from the run log alone. No cookie on any attempt.
    static func carPlaybackURL(trackID: String,
                               mediaType: String = "track") async -> URL? {
        let fields = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQishuiCookie ?? "")
        let credential = CarCredential(fields: fields)
        let userID = credential?.userID ?? fields["luna_user_id"]
        if userID == nil {
            await logFailure(
                "汽水车机播放缺账号 user_id（网页登录没有车机票据），"
                + "请用汽水扫码重新登录一次拿票据")
        }
        var tokenComponents = URLComponents(
            string: "https://open.qishui.com/api/luna/v1/platform/"
                + "client/token/get/")!
        tokenComponents.queryItems = carQueryItems() + [
            .init(name: "trigger_type", value: "cold_start"),
        ]
        var clientToken: String?
        if let (tokenData, _) = try? await fetchCar(
                URLRequest(url: tokenComponents.url!)),
           let tokenRoot = try? JSONSerialization.jsonObject(
               with: tokenData) as? [String: Any] {
            clientToken = tokenRoot["client_token"] as? String
        }

        // (label, headers, user_id value) per attempt.
        var attempts: [(String, [String: String], Any?)] = []
        let numericID = userID.flatMap { Int64($0) }
        if let clientToken {
            attempts.append(("client_token+user_id字符串",
                             ["access-token": clientToken], userID))
        }
        if let credential,
           let headers = carGuardHeaders(
               credential: credential, path: "/media/mget/") {
            attempts.append(("票据签名+user_id字符串", headers, userID))
        }
        if let clientToken, let numericID {
            attempts.append(("client_token+user_id数字",
                             ["access-token": clientToken], numericID))
        }
        if let credential, let numericID,
           let headers = carGuardHeaders(
               credential: credential, path: "/media/mget/") {
            attempts.append(("票据签名+user_id数字", headers, numericID))
        }
        if attempts.isEmpty, let clientToken {
            attempts.append(("client_token匿名",
                             ["access-token": clientToken], nil))
        }

        var reasons: [String] = []
        for (label, headers, userIDValue) in attempts {
            var components = URLComponents(
                string: "https://open.douyin.com/api/luna/v1/platform/"
                    + "media/mget/")!
            components.queryItems = carQueryItems()
            var request = URLRequest(url: components.url!)
            request.httpMethod = "POST"
            request.setValue("application/json",
                             forHTTPHeaderField: "Content-Type")
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
            var common: [String: Any] = [:]
            if let userIDValue { common["user_id"] = userIDValue }
            request.httpBody = try? JSONSerialization.data(
                withJSONObject: [
                    "media_list": [["id": trackID, "type": mediaType]],
                    "card_context": [String: Any](),
                    "common_params": common,
                ])
            let data: Data
            do {
                (data, _) = try await fetchCar(request)
            } catch {
                reasons.append("\(label): 请求失败 "
                    + error.localizedDescription)
                continue
            }
            if let url = parseCarPlayableURL(data) { return url }
            // No plaintext main_url: follow url_player_info
            // (GetPlayInfo) cookie-free, wherever it nests
            // (including inside a stringified video_model).
            if let infoURL = parseCarPlayerInfoURL(data),
               let (infoData, _) = try? await fetchCar(
                   URLRequest(url: infoURL)),
               let url = parsePlayableURL(infoData)
                    ?? parseCarPlayableURL(infoData) {
                return url
            }
            reasons.append("\(label): \(data.count)字节 "
                + carMgetDiagnostics(data))
        }
        await logFailure(
            "汽水车机 mget 无明文播放地址（有票据=\(credential != nil)，"
            + "有 user_id=\(userID != nil)）：" + reasons.joined(separator: "；"))
        return nil
    }

    /// Structural summary of an mget answer for the run log:
    /// error code, track_entity keys, and counts of the
    /// playback fields — never values, so no signed URL or
    /// credential can leak into a shared log.
    static func carMgetDiagnostics(_ data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { return "非JSON" }
        var entityKeys: [String] = []
        var playerInfo = false
        var videoModel = false
        var mainURLs = 0
        var encrypted = 0
        var playerInfoURLs = 0
        func walk(_ node: Any, depth: Int) {
            guard depth < 14 else { return }
            if let dict = node as? [String: Any] {
                if let entity = dict["track_entity"] as? [String: Any] {
                    entityKeys = entity.keys.sorted()
                }
                if dict["player_info"] != nil { playerInfo = true }
                if dict["video_model"] != nil
                    || dict["video_model_info"] != nil {
                    videoModel = true
                }
                if dict["url_player_info"] != nil {
                    playerInfoURLs += 1
                }
                if dict["main_url"] != nil || dict["backup_url_1"] != nil
                    || dict["MainPlayUrl"] != nil {
                    mainURLs += 1
                    if isEncryptedCarEntry(dict) { encrypted += 1 }
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let array = node as? [Any] {
                array.forEach { walk($0, depth: depth + 1) }
            } else if let text = node as? String,
                      let parsed = parseJSONString(text) {
                walk(parsed, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        let errNo = (root["err_no"] as? NSNumber)?.intValue
        return "err_no=\(errNo.map(String.init) ?? "无") "
            + "track_entity键=[\(entityKeys.joined(separator: ","))] "
            + "player_info=\(playerInfo) video_model=\(videoModel) "
            + "播放地址条目=\(mainURLs) 其中加密=\(encrypted) "
            + "url_player_info=\(playerInfoURLs)"
    }

    /// Parses a JSON-object/array string (stringified
    /// video_model and friends); nil for plain strings.
    private static func parseJSONString(_ text: String) -> Any? {
        let trimmed = text.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
              let data = trimmed.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    /// Truthy encryption check for one video_list entry:
    /// `encrypt_info.encrypt` (bool/number/string), a
    /// non-empty spade_a / PlayAuth, or Encrypt != 0. An
    /// empty encrypt_info is not encryption.
    private static func isEncryptedCarEntry(
        _ dict: [String: Any]
    ) -> Bool {
        func truthy(_ value: Any?) -> Bool {
            if let flag = value as? Bool { return flag }
            if let number = value as? NSNumber {
                return number.intValue != 0
            }
            if let text = value as? String {
                return ["1", "true", "yes"].contains(
                    text.lowercased())
            }
            return false
        }
        if let info = dict["encrypt_info"] as? [String: Any] {
            if truthy(info["encrypt"]) { return true }
            if let spade = info["spade_a"] as? String,
               !spade.isEmpty { return true }
        }
        if truthy(dict["encrypt"]) || truthy(dict["is_encrypt"])
            || truthy(dict["encrypted"]) || truthy(dict["Encrypt"]) {
            return true
        }
        if let spade = dict["spade_a"] as? String, !spade.isEmpty {
            return true
        }
        if let auth = dict["PlayAuth"] as? String, !auth.isEmpty {
            return true
        }
        return false
    }

    /// A playable URL from a raw payload string: plain
    /// http(s), protocol-relative, or base64 (standard or
    /// URL-safe, padding optional) — Douyin play-info
    /// payloads carry main_url base64-encoded, which the
    /// Beta19 car parser rejected for having no scheme.
    static func decodePlayableURLString(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let url = URL(string: text),
           url.scheme == "https" || url.scheme == "http" {
            return url
        }
        if text.hasPrefix("//"), let url = URL(string: "https:" + text) {
            return url
        }
        var base64 = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        if let decoded = Data(base64Encoded: base64),
           let decodedText = String(data: decoded, encoding: .utf8) {
            let inner = decodedText.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if let url = URL(string: inner),
               url.scheme == "https" || url.scheme == "http" {
                return url
            }
        }
        return nil
    }

    /// `url_player_info` inside a car player_info variant
    /// (full before preview), including inside stringified
    /// JSON such as video_model.
    static func parseCarPlayerInfoURL(_ data: Data) -> URL? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        var full: URL?
        var preview: URL?
        func walk(_ node: Any, inPreview: Bool, depth: Int) {
            guard depth < 14 else { return }
            if let dict = node as? [String: Any] {
                if let raw = dict["url_player_info"] as? String,
                   let url = decodePlayableURLString(raw),
                   url.scheme == "https" {
                    if inPreview { if preview == nil { preview = url } }
                    else if full == nil { full = url }
                }
                for (key, value) in dict {
                    walk(value,
                         inPreview: inPreview || key == "preview",
                         depth: depth + 1)
                }
            } else if let array = node as? [Any] {
                array.forEach {
                    walk($0, inPreview: inPreview, depth: depth + 1)
                }
            } else if let text = node as? String,
                      let parsed = parseJSONString(text) {
                walk(parsed, inPreview: inPreview, depth: depth + 1)
            }
        }
        walk(root, inPreview: false, depth: 0)
        return full ?? preview
    }

    /// Plain (unencrypted) playable URL inside player_info,
    /// full before preview, highest bitrate first, main
    /// before backup. The real payload nests the list inside
    /// `video_model_info.video_model`, a JSON *string*, and
    /// main_url itself may be base64 — both are decoded
    /// here (Beta20; Beta19 only handled the stringified
    /// model and dropped base64 addresses).
    static func parseCarPlayableURL(_ data: Data) -> URL? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        // (preview, -bitrate, backup rank, url); sorted ascending.
        var candidates: [(Int, Int, Int, URL)] = []
        let urlKeys = ["main_url", "MainPlayUrl", "play_url",
                       "audio_url", "backup_url_1", "backup_url_2",
                       "backup_url", "BackupPlayUrl"]
        func walk(_ node: Any, inPreview: Bool, depth: Int) {
            guard depth < 14 else { return }
            if let dict = node as? [String: Any] {
                if !isEncryptedCarEntry(dict) {
                    let bitrate = ["bitrate", "Bitrate", "vbitrate",
                                   "audio_bitrate"]
                        .compactMap {
                            (dict[$0] as? NSNumber)?.intValue
                        }.first ?? 0
                    for (rank, key) in urlKeys.enumerated() {
                        if let raw = dict[key] as? String,
                           let url = decodePlayableURLString(raw) {
                            candidates.append((
                                inPreview ? 1 : 0, -bitrate, rank, url))
                            break
                        }
                    }
                }
                for (key, value) in dict {
                    walk(value,
                         inPreview: inPreview || key == "preview",
                         depth: depth + 1)
                }
            } else if let array = node as? [Any] {
                array.forEach {
                    walk($0, inPreview: inPreview, depth: depth + 1)
                }
            } else if let text = node as? String,
                      let parsed = parseJSONString(text) {
                walk(parsed, inPreview: inPreview, depth: depth + 1)
            }
        }
        walk(root, inPreview: false, depth: 0)
        return candidates.sorted {
            ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2)
        }.first?.3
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

    /// Soda roaming batch for one of Soda's own modes: the three
    /// preference modes （默认模式 / 熟悉模式 / 新鲜模式） and every
    /// scene mode (DJ / 深夜 EMO / 驾车 / 抖音漫游 / Chill / 助眠 /
    /// 怀旧 / 失恋 / 打游戏 / 快乐 / 洗澡 / 通勤 / 健身 / 电音 /
    /// 好运 / 图书馆 / 粤语 / 躺平； see `SodaRoamingMode`).
    ///
    /// Beta17 真修： the old implementation GET-guessed
    /// `pc/feed/mode` & friends — but `pc/feed/mode` is only the
    /// mode *catalog* (feed_mode_block, no songs) and the rest
    /// 404, so roaming could never return a song. The real feed
    /// is `POST pc/feed/song-tab` with a `feed_preference` body
    /// (official Luna open-platform FeedSongTab schema; the PC
    /// shape answers unsigned and the stored session cookie,
    /// attached by `fetch`, personalizes it — both verified live
    /// 2026-12-25 anonymous: default/familiar/fresh and scene
    /// ids 7/4 each returned 10 track items). If the PC feed
    /// ever signature-gates, the car open-platform twin
    /// (`open.douyin.com/api/luna/v1/platform/feed/song-tab/`,
    /// client-token auth, also verified live) is the fallback.
    static func roamingTracks(mode: SodaRoamingMode) async throws -> [Track] {
        let counts = nextRoamingCounts(for: mode)
        let body = roamingFeedBody(
            mode: mode, totalCount: counts.total,
            modeCount: counts.mode, currentModeCount: counts.current,
            isFirstRequest: counts.total == 1,
            queuedTrackIDs: lastRoamingBatchIDs)
        var reasons: [String] = []
        // PC feed first: carries the signed-in session.
        var components = URLComponents(
            string: "https://api.qishui.com/luna/pc/feed/song-tab")!
        components.queryItems = baseQueryItems()
        if let url = components.url {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json",
                             forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(
                withJSONObject: body)
            do {
                let data = try await fetchWithWebFallback(request)
                if let tracks = parseRoaming(data), !tracks.isEmpty {
                    rememberRoamingBatch(tracks)
                    return tracks
                }
                reasons.append(
                    "pc/feed/song-tab 无歌曲（status_code "
                    + "\(statusCode(data).map(String.init) ?? "无")）")
            } catch {
                reasons.append(
                    "pc/feed/song-tab: \(error.localizedDescription)")
            }
        }
        // Car open-platform feed: anonymous client token, no
        // signing; the signed-in open id rides along when present.
        if let tracks = await carRoamingTracks(body: body),
           !tracks.isEmpty {
            rememberRoamingBatch(tracks)
            return tracks
        }
        reasons.append("车机 feed/song-tab 无歌曲")
        await logFailure(
            "汽水漫游不可用 mode=\(mode.rawValue)："
                + reasons.joined(separator: "；"))
        throw ClientError.roamingUnavailable
    }

    /// Pure FeedSongTab body builder (testable). Preference modes
    /// send `preference_mode`; scene modes send `scene_mode_id`
    /// plus the select time. `played_media` carries the previous
    /// batch as queued-but-unplayed (`played_mills: -1`) so the
    /// next batch does not repeat songs still in the queue.
    static func roamingFeedBody(
        mode: SodaRoamingMode, totalCount: Int, modeCount: Int,
        currentModeCount: Int, isFirstRequest: Bool,
        queuedTrackIDs: [String], count: Int = 10,
        now: Int = Int(Date().timeIntervalSince1970)
    ) -> [String: Any] {
        var preference: [String: Any] = [
            "total_request_count": max(1, totalCount),
            "current_mode_request_count": max(1, currentModeCount),
        ]
        if let sceneID = mode.sceneModeID {
            preference["scene_mode_id"] = sceneID
            preference["scene_mode_select_time"] = now
        } else {
            preference["preference_mode"] = mode.rawValue
            preference["preference_mode_request_count"] =
                max(1, modeCount)
        }
        return [
            "is_first_request": isFirstRequest,
            "played_media": queuedTrackIDs.map {
                ["media_id": $0, "media_type": "track",
                 "played_mills": -1] as [String: Any]
            },
            "count": count,
            "feed_preference": preference,
            "common_params": [String: Any](),
        ]
    }

    // Feed request counters (FeedSongTab schema: total across
    // modes, per-preference-mode, and current-mode counts).
    // In-memory only; a cold start resets them, as the schema
    // describes. Guarded by a lock — roaming fetches can race
    // with the player's prefetch of the next batch.
    private static let roamingCounterLock = NSLock()
    private nonisolated(unsafe) static var roamingTotalCount = 0
    private nonisolated(unsafe) static var roamingModeCounts: [String: Int] = [:]
    private nonisolated(unsafe) static var lastRoamingBatchIDs: [String] = []

    private static func nextRoamingCounts(
        for mode: SodaRoamingMode
    ) -> (total: Int, mode: Int, current: Int) {
        roamingCounterLock.lock()
        defer { roamingCounterLock.unlock() }
        roamingTotalCount += 1
        let modeCount = (roamingModeCounts[mode.rawValue] ?? 0) + 1
        roamingModeCounts[mode.rawValue] = modeCount
        return (roamingTotalCount, modeCount, modeCount)
    }

    private static func rememberRoamingBatch(_ tracks: [Track]) {
        roamingCounterLock.lock()
        defer { roamingCounterLock.unlock() }
        lastRoamingBatchIDs = tracks.compactMap {
            $0.platformRef?.trackID
        }
    }

    /// Car open-platform FeedSongTab (same body as the PC feed,
    /// client-token auth like `carPlaybackURL`). Returns nil on
    /// any failure; the caller then reports roaming unavailable.
    private static func carRoamingTracks(
        body: [String: Any]
    ) async -> [Track]? {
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
        var payload = body
        let fields = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQishuiCookie ?? "")
        if let userID = fields["luna_open_id"] {
            payload["common_params"] = ["user_id": userID]
        }
        var components = URLComponents(
            string: "https://open.douyin.com/api/luna/v1/platform/"
                + "feed/song-tab/")!
        components.queryItems = carQueryItems()
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "access-token")
        request.setValue("LunaOpenSDK/1.0.10",
                         forHTTPHeaderField: "User-Agent")
        request.httpBody = try? JSONSerialization.data(
            withJSONObject: payload)
        guard let data = try? await fetch(request) else { return nil }
        return parseRoaming(data)
    }

    /// Pure parser for a roaming feed payload. Two live shapes:
    /// PC items nest `entity.track_wrapper.track` (the tolerant
    /// collector finds those), car items nest
    /// `entity.media.track_entity` with base_info / related_info
    /// (handled explicitly). Returns nil when nothing parseable —
    /// e.g. the `pc/feed/mode` catalog, which must never be
    /// mistaken for songs.
    static func parseRoaming(_ data: Data) -> [Track]? {
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        var refs: [PlatformTrackRef] = []
        var seen = Set<String>()
        collectTracks(from: object, into: &refs, seen: &seen)
        if refs.isEmpty {
            collectCarFeedTracks(from: object, into: &refs, seen: &seen)
        }
        guard !refs.isEmpty else { return nil }
        return refs.map { Track(platformRef: $0) }
    }

    /// Car feed rows: `track_entity.base_info` (id/name/
    /// duration_ms), artists/album under `related_info`
    /// (artist_links / album_link), cover under
    /// `display_info.cover_url` (Luna image envelope).
    private static func collectCarFeedTracks(
        from node: Any, into refs: inout [PlatformTrackRef],
        seen: inout Set<String>
    ) {
        if let dict = node as? [String: Any] {
            if let entity = dict["track_entity"] as? [String: Any],
               let base = entity["base_info"] as? [String: Any],
               let id = idString(base, ["id"]), !id.isEmpty,
               let name = string(base, ["name"]), !name.isEmpty {
                let related = entity["related_info"] as? [String: Any]
                let artists = (related?["artist_links"]
                    as? [[String: Any]] ?? [])
                    .compactMap { string($0, ["name"]) }
                if !artists.isEmpty, seen.insert(id).inserted {
                    let display = entity["display_info"]
                        as? [String: Any]
                    let cover = (display?["cover_url"]
                        as? [String: Any])
                        .flatMap { lunaImageURL(from: $0) }
                    refs.append(PlatformTrackRef(
                        platformID: platformID, trackID: id,
                        title: name,
                        artist: artists.joined(separator: " / "),
                        album: (related?["album_link"]
                            as? [String: Any])
                            .flatMap { string($0, ["name"]) },
                        durationMS: intValue(base, ["duration_ms"]),
                        coverURL: cover?.absoluteString,
                        extra: (mediaTypeValue(
                                    entity, ["media_type", "mediaType"])
                            ?? mediaTypeValue(
                                    base, ["media_type", "mediaType"]))
                            .map { ["mediaType": $0] }))
                }
                return
            }
            for value in dict.values {
                collectCarFeedTracks(from: value, into: &refs,
                                     seen: &seen)
            }
        } else if let array = node as? [Any] {
            for value in array {
                collectCarFeedTracks(from: value, into: &refs,
                                     seen: &seen)
            }
        }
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
                // Luna 信封形状 url_avatar/avatar {uri,urls,...}
                if avatar == nil {
                    for key in ["url_avatar", "avatar"] {
                        if let env = dict[key] as? [String: Any],
                           let url = lunaImageURL(from: env) {
                            avatar = url.absoluteString
                            break
                        }
                    }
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
            // Dedupe on id + media_type: a Luna track and a
            // Douyin original can share an id (see collectTracks).
            func dedupeKey(_ ref: PlatformTrackRef) -> String {
                ref.trackID + "|" + (ref.extra?["mediaType"] ?? "track")
            }
            if var current = merged {
                current.tracks += page.tracks.filter {
                    seen.insert(dedupeKey($0)).inserted
                }
                merged = current
            } else {
                page.tracks.forEach { seen.insert(dedupeKey($0)) }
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

    /// Latest plays first, keeping played-at when present.
    static func latestPlays() async throws
        -> [(ref: PlatformTrackRef, plays: Int?, playedAt: Date?)] {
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
        return rows.enumerated().sorted { a, b in
            switch (a.element.playedAt, b.element.playedAt) {
            case let (x?, y?): return x == y ? a.offset < b.offset : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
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

    /// Play reporting. Unlike NetEase's weblog (server counts
    /// startplay+play directly), Soda has no public scrobble:
    /// POST /luna/me/recently-played is the real auth-gated
    /// write (anonymous probe 2026-12-25: status_code 1000016
    /// 登录状态已失效）, while pc/action answers 200 with no
    /// status_code even anonymous — a catch-all, not a counter,
    /// which is why Beta7-16 reports never moved anything and
    /// try? swallowed the evidence. Now: one POST at finish
    /// (start+finish would double-write), status_code checked
    /// and logged, success verified by reading recently-played
    /// back; failures stay in an outbox and retry next play.
    static func reportPlayStart(ref: PlatformTrackRef) async {
        await flushSodaReportOutbox()
    }

    struct SodaReportEntry: Codable, Equatable {
        var id = UUID()
        var trackID: String
        var seconds: Int
    }
    private static let sodaOutboxKey = "sodaPlayReportOutbox.v1"
    private static let sodaOutboxLock = NSLock()

    static func reportPlayFinish(ref: PlatformTrackRef,
                                 seconds: Int) async {
        guard seconds >= 5, !ref.trackID.isEmpty else { return }
        guard let cookie = PlatformAccountStore.storedQishuiCookie
        else {
            await logFailure("汽水播放上报跳过：未登录 track=\(ref.trackID)")
            return
        }
        let fields = PlatformAccountStore.cookieFields(cookie)
        if fields["sessionid"] == nil, fields["sessionid_ss"] == nil {
            await logFailure(
                "汽水播放上报：无 sessionid（只有车机凭证），"
                + "接口必回1000016，请 passport 扫码重登")
        }
        sodaOutboxLock.lock()
        var entries = loadSodaOutbox()
        entries.append(SodaReportEntry(trackID: ref.trackID,
                                       seconds: seconds))
        if entries.count > 500 {
            entries.removeFirst(entries.count - 500)
        }
        saveSodaOutbox(entries)
        sodaOutboxLock.unlock()
        await flushSodaReportOutbox()
    }

    static func loadSodaOutbox(
        defaults: UserDefaults = .standard) -> [SodaReportEntry] {
        guard let data = defaults.data(forKey: sodaOutboxKey),
              let e = try? JSONDecoder().decode(
                [SodaReportEntry].self, from: data) else { return [] }
        return e
    }
    static func saveSodaOutbox(
        _ entries: [SodaReportEntry],
        defaults: UserDefaults = .standard) {
        if entries.isEmpty {
            defaults.removeObject(forKey: sodaOutboxKey)
        } else if let d = try? JSONEncoder().encode(entries) {
            defaults.set(d, forKey: sodaOutboxKey)
        }
    }

    static func flushSodaReportOutbox() async {
        guard PlatformAccountStore.storedQishuiCookie != nil
        else { return }
        sodaOutboxLock.lock()
        let entries = loadSodaOutbox()
        sodaOutboxLock.unlock()
        guard !entries.isEmpty else { return }
        var done = Set<UUID>()
        for entry in entries {
            do {
                let data = try await post(
                    path: "me/recently-played",
                    body: recentlyPlayedBody(trackID: entry.trackID,
                                             seconds: entry.seconds))
                let code = statusCode(data)
                guard code == nil || code == 0 else {
                    await logFailure(
                        "汽水播放上报被拒 track=\(entry.trackID) "
                        + "status_code=\(code!)，待重试")
                    continue
                }
                // Verify it landed in recently-played.
                let rows = (try? await recentPlays(week: false)) ?? []
                guard rows.contains(where: {
                    $0.ref.trackID == entry.trackID }) else {
                    await logFailure(
                        "汽水播放上报未生效 track=\(entry.trackID) "
                        + "status_code=\(code.map(String.init) ?? "无")"
                        + " 回读无此曲，待重试")
                    continue
                }
                done.insert(entry.id)
                await logFailure(
                    "汽水播放上报成功 track=\(entry.trackID) "
                    + "秒数\(entry.seconds)")
            } catch {
                await logFailure(
                    "汽水播放上报失败 track=\(entry.trackID)："
                    + error.localizedDescription + "，待重试")
            }
        }
        if !done.isEmpty {
            sodaOutboxLock.lock()
            saveSodaOutbox(loadSodaOutbox().filter {
                !done.contains($0.id) })
            sodaOutboxLock.unlock()
        }
    }

    /// Pure body builder (testable).
    static func recentlyPlayedBody(trackID: String,
                                   seconds: Int = 0) -> [String: Any] {
        ["track_ids": [trackID], "track_id": trackID,
         "play_duration": max(0, seconds),
         "duration": max(0, seconds)]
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
        do {
            let data = try await fetch(url)
            // Beta19: HTTP 200 with a status_code error body
            // (expired session / risk gate) used to count as
            // success data and the web fallback never fired.
            if let code = statusCode(data), code != 0 {
                #if os(iOS)
                if let web = try? await SodaWebBridge.fetch(url),
                   statusCode(web) == nil || statusCode(web) == 0 {
                    return web
                }
                #endif
            }
            return data
        } catch {
            #if os(iOS)
            if let data = try? await SodaWebBridge.fetch(url) { return data }
            #endif
            throw error
        }
    }

    /// Cookie-free GET for the h5 playback paths: same web
    /// shape, but the stored session never rides along.
    private static func fetchAnonymous(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("https://qishui.douyin.com/",
                         forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/537.36 (KHTML, like Gecko) "
                + "Chrome/120.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(
            for: request)
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            throw ClientError.badResponse
        }
        if data.isEmpty { throw ClientError.emptyResponse }
        return data
    }

    /// POST variant (roaming feed): the web bridge only replays
    /// GETs, so a native failure is rethrown and the caller falls
    /// back to the car channel instead.
    private static func fetchWithWebFallback(
        _ request: URLRequest
    ) async throws -> Data {
        try await fetch(request)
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
            // luna_* fields are the car ticket credential, not
            // cookies — never send them as a Cookie header.
            let session = PlatformAccountStore.cookieFields(cookie)
                .filter { !$0.key.hasPrefix("luna_") }
            if !session.isEmpty {
                request.setValue(
                    session.keys.sorted()
                        .map { "\($0)=\(session[$0] ?? "")" }
                        .joined(separator: "; "),
                    forHTTPHeaderField: "Cookie")
            }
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
        var artists: [PlatformArtistRef] = []
        var seenArtists = Set<String>()
        collectArtists(from: object, into: &artists, seen: &seenArtists)
        var albums: [PlatformPlaylistRef] = []
        var seenAlbums = Set<String>()
        collectAlbums(from: object, into: &albums, seen: &seenAlbums)
        return PlatformSearchResult(tracks: tracks,
                                    playlists: playlists,
                                    artists: artists, albums: albums)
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

    /// entity.artist rows (verified live 2026-12-25):
    /// {id, name, count_tracks, count_albums, url_avatar}.
    private static func collectArtists(
        from node: Any, into artists: inout [PlatformArtistRef],
        seen: inout Set<String>
    ) {
        if let dict = node as? [String: Any] {
            if let inner = dict["artist"] as? [String: Any],
               let name = string(inner, ["name"]), !name.isEmpty,
               let id = idString(inner, ["id"]), !id.isEmpty,
               inner["count_tracks"] != nil || inner["url_avatar"] != nil {
                if seen.insert(id).inserted {
                    artists.append(PlatformArtistRef(
                        platformID: platformID, artistID: id, name: name,
                        avatarURL: coverURL(from: inner)?.absoluteString,
                        trackCount: intValue(inner, ["count_tracks"]),
                        albumCount: intValue(inner, ["count_albums"])))
                }
                return
            }
            for value in dict.values {
                collectArtists(from: value, into: &artists, seen: &seen)
            }
        } else if let array = node as? [Any] {
            for value in array {
                collectArtists(from: value, into: &artists, seen: &seen)
            }
        }
    }

    /// entity.album rows: {id, name, artists[], url_cover}.
    /// A track's nested album dict has no artists list, so it
    /// never masquerades as a search album.
    private static func collectAlbums(
        from node: Any, into albums: inout [PlatformPlaylistRef],
        seen: inout Set<String>
    ) {
        if let dict = node as? [String: Any] {
            if let inner = dict["album"] as? [String: Any],
               let name = string(inner, ["name", "title"]), !name.isEmpty,
               let id = idString(inner, ["id"]), !id.isEmpty,
               !artistNames(from: inner).isEmpty {
                if seen.insert(id).inserted {
                    albums.append(PlatformPlaylistRef(
                        platformID: platformID,
                        playlistID: "album:\(id)", title: name,
                        coverURL: coverURL(from: inner)?.absoluteString,
                        trackCount: intValue(
                            inner, ["count_tracks", "track_count"])))
                }
                return
            }
            for value in dict.values {
                collectAlbums(from: value, into: &albums, seen: &seen)
            }
        } else if let array = node as? [Any] {
            for value in array {
                collectAlbums(from: value, into: &albums, seen: &seen)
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
                // Same id under two media_types is two entities
                // (Luna track vs Douyin original) — dedupe on
                // both, or one silently swallows the other.
                let key = ref.trackID + "|"
                    + (ref.extra?["mediaType"] ?? "track")
                if seen.insert(key).inserted { tracks.append(ref) }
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
        from dict: [String: Any],
        inheritedMediaType: String? = nil
    ) -> PlatformTrackRef? {
        // Beta18: keep the entity's real media_type. 抖音收藏
        // mixes Luna `track` entities with Douyin-side
        // originals/clips whose envelope carries a different
        // media_type (often as a sibling of the nested
        // track/entity dict); dropping it made playback ask
        // Luna for a `track` that does not exist. `type` only
        // counts next to a media_id — alone it means too many
        // other things in Luna payloads.
        let mediaType = mediaTypeValue(dict, ["media_type", "mediaType"])
            ?? (dict["media_id"] != nil
                ? mediaTypeValue(dict, ["type"]) : nil)
            ?? inheritedMediaType
        // Unwrap entity/track envelopes one level, carrying
        // the envelope's media_type down with it.
        for key in ["track", "entity", "media"] {
            if let inner = dict[key] as? [String: Any],
               let ref = trackRef(from: inner,
                                  inheritedMediaType: mediaType) {
                return ref
            }
        }
        guard let name = string(dict, ["name", "title"]), !name.isEmpty,
              let id = idString(dict, ["id", "track_id", "trackId",
                                       "media_id", "mediaId"]),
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
            coverURL: cover?.absoluteString,
            extra: mediaType.map { ["mediaType": $0] })
    }

    /// media_type as Luna sent it — string (`track`, …) or a
    /// numeric enum; either way the real value is kept and
    /// sent back verbatim at取链 time.
    private static func mediaTypeValue(
        _ dict: [String: Any], _ keys: [String]
    ) -> String? {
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

    /// Finds a playable audio URL. Beta17 真修： the GetPlayInfo
    /// payload behind `url_player_info` carries
    /// `Result.Data.PlayInfoList[]` with `MainPlayUrl` per
    /// bitrate (verified live 2026-12-25 on a roaming track) —
    /// the old parser only looked for `main_url`, so every Soda
    /// track that reached this stage failed with no playable
    /// URL. Highest unencrypted bitrate wins; then `main_url`
    /// (plain or base64, as Douyin play-info payloads use); then
    /// any https audio-looking URL.
    static func parsePlayableURL(_ data: Data) -> URL? {
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        if let playInfo = bestPlayInfoURL(in: object) {
            return playInfo
        }
        if let main = findString(in: object, keys: ["main_url", "mainUrl",
                                                     "MainPlayUrl",
                                                     "BackupPlayUrl"]) {
            if let url = decodePlayableURLString(main) {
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

    /// Highest-bitrate unencrypted `MainPlayUrl` in any
    /// `PlayInfoList` in the payload.
    private static func bestPlayInfoURL(in node: Any) -> URL? {
        var best: (bitrate: Int, url: URL)?
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let list = dict["PlayInfoList"] as? [[String: Any]] {
                    for entry in list {
                        let encryption = entry["EncryptionMethod"]
                            as? String ?? ""
                        guard encryption.isEmpty,
                              let raw = (entry["MainPlayUrl"] as? String)
                                ?? (entry["BackupPlayUrl"] as? String),
                              let url = URL(string: raw),
                              url.scheme == "https" else { continue }
                        let bitrate = (entry["Bitrate"] as? NSNumber)?
                            .intValue ?? 0
                        if best == nil || bitrate > best!.bitrate {
                            best = (bitrate, url)
                        }
                    }
                }
                dict.values.forEach(walk)
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(node)
        return best?.url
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
