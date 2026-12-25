import Foundation
import CryptoKit
import Compression

/// Stage 5: built-in QQ Music platform, reimplemented against QQ's public
/// web endpoints (the same shapes the y.qq.com web player uses). Parsing
/// is deliberately tolerant — QQ renames fields between endpoint
/// generations (`mid` vs `songmid`, `name` vs `songname`) — and every
/// parser is a pure function over `Data` so tests can pin the shapes.
///
/// No credentials are required for search/browse/lyrics. Playback URLs
/// come from the vkey service; the QR-login cookie (see
/// `PlatformAccountStore`) is attached when present so VIP tracks the
/// user is entitled to can resolve. The cookie never enters logs or the
/// plugin sandbox.
enum QQMusicClient {
    static let platformID = "qqmusic"
    static let displayName = String(localized: "QQ音乐")

    /// g_tk derived from the stored session key (p_skey/qm_keyst);
    /// 5381 when signed out. Signed requests need the real value.
    static var gTK: Int32 {
        let fields = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQQCookie ?? "")
        for key in ["qm_keyst", "qqmusic_key", "p_skey", "skey"] {
            if let value = fields[key] { return QQQRLoginClient.gTK(value) }
        }
        return 5381
    }

    enum ClientError: LocalizedError {
        case badResponse
        case httpStatus(Int)
        case apiCode(Int)
        case noPlayableURL

        var errorDescription: String? {
            switch self {
            case .badResponse: return String(localized: "QQ音乐接口返回异常")
            case .httpStatus(let code):
                return String(format: String(localized:
                    "QQ音乐接口返回异常（HTTP %lld）"), Int64(code))
            case .apiCode(let code):
                return String(format: String(localized:
                    "QQ音乐接口返回异常（code %lld）"), Int64(code))
            case .noPlayableURL: return String(localized: "QQ音乐未能提供播放地址（可能需要登录或会员）")
            }
        }
    }

    /// musicu comm block with the signed-in identity when present;
    /// the desktop search module filters anonymous requests
    /// (is_filter < 0, empty lists) when these fields are missing.
    static func musicuComm() -> [String: Any] {
        let uin = Int(PlatformAccountStore.storedQQUin ?? "") ?? 0
        return ["ct": 24, "cv": 4747474, "format": "json",
                "inCharset": "utf-8", "outCharset": "utf-8",
                "notice": 0, "platform": "yqq.json",
                "needNewCode": 1, "uin": uin,
                "g_tk_new_20200303": Int(gTK), "g_tk": Int(gTK)]
    }

    // MARK: - Search / browse

    /// Beta12: the legacy soso endpoints now answer 500 /
    /// code -3003 unsigned, so search moved to musicu's desktop
    /// search module (the one the current web player uses), with
    /// the stored cookie attached by `fetch`. When musicu still
    /// filters the result list empty (is_filter < 0), smartbox —
    /// verified live — supplies a small unpaged fallback instead
    /// of an error or fake results.
    static func searchSongs(keyword: String, page: Int = 1,
                            pageSize: Int = 30) async throws -> PlatformSearchResult {
        let data = try await musicuSearch(keyword: keyword, page: page,
                                          pageSize: pageSize)
        var result = try parseMusicuSearch(data)
        if result.tracks.isEmpty, page == 1 {
            await logFailure(
                "QQ音乐搜索结果为空（is_filter=\(musicuSearchFilter(data) ?? 0)），改用智能提示兜底")
            if var fallback = try? await smartboxSearch(keyword: keyword),
               !fallback.tracks.isEmpty {
                // smartbox rows lack media_mid/album/duration/cover:
                // enrich each via song detail (verified live
                // 2026-12-24) so playback and rows are complete.
                fallback.tracks = await enrichedTracks(fallback.tracks)
                if fallback.playlists.isEmpty {
                    fallback.playlists = result.playlists
                }
                result = fallback
            }
        }
        return result
    }

    static func searchPlaylists(keyword: String, page: Int = 0,
                                pageSize: Int = 20) async throws -> [PlatformPlaylistRef] {
        let data = try await musicuSearch(keyword: keyword,
                                          page: page + 1,
                                          pageSize: pageSize,
                                          searchType: 3)
        return try parseMusicuSearch(data).playlists
    }

    /// Beta17 categorized search, same tabs as NetEase
    /// （综合/单曲/歌手/专辑/歌单）. Verified live 2026-12-25:
    /// search_type 0=song 1=singer 2=album 3=songlist, each
    /// fills only its own body list. 综合 fans out to all four
    /// with small pages; a category tab pages its own type.
    static func searchCategory(keyword: String,
                               category: PlatformSearchCategory)
        async throws -> PlatformSearchResult {
        switch category {
        case .all:
            async let songs = searchSongs(keyword: keyword, pageSize: 12)
            async let artists = musicuSearch(keyword: keyword, page: 1,
                                             pageSize: 10, searchType: 1)
            async let albums = musicuSearch(keyword: keyword, page: 1,
                                            pageSize: 10, searchType: 2)
            async let playlists = musicuSearch(keyword: keyword, page: 1,
                                               pageSize: 10, searchType: 3)
            var result = try await songs
            if let data = try? await artists,
               let parsed = try? parseMusicuSearch(data) {
                result.artists = parsed.artists
            }
            if let data = try? await albums,
               let parsed = try? parseMusicuSearch(data) {
                result.albums = parsed.albums
            }
            if let data = try? await playlists,
               let parsed = try? parseMusicuSearch(data) {
                result.playlists = parsed.playlists
            }
            return result
        case .songs:
            return try await searchSongs(keyword: keyword, pageSize: 50)
        case .artists, .albums, .playlists:
            let type = category == .artists ? 1
                : category == .albums ? 2 : 3
            let data = try await musicuSearch(
                keyword: keyword, page: 1, pageSize: 50,
                searchType: type)
            return try parseMusicuSearch(data)
        }
    }

    /// Encrypted ag-1 channel (musics.fcg): the plaintext
    /// musicu.fcg search is risk-filtered empty (is_filter < 0)
    /// with or without a cookie — verified live 2026-12-24 —
    /// while the web player's encrypted channel answers normally.
    /// Envelope carries only req_1 (a comm block gets it
    /// filtered); body is AES-128-GCM, reply XOR-obfuscated.
    /// Constants are the public web player's, reimplemented.
    private static func musicuSearch(keyword: String, page: Int,
                                     pageSize: Int,
                                     searchType: Int = 0) async throws -> Data {
        let plain = try JSONSerialization.data(withJSONObject: [
            "req_1": [
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicDesktop",
                "param": [
                    "remoteplace": "txt.mqq.all",
                    "searchid": String(Int64(
                        Date().timeIntervalSince1970 * 1000)),
                    "search_type": searchType,
                    "query": keyword,
                    "page_num": page,
                    "num_per_page": pageSize,
                ],
            ],
        ])
        let millis = Int64(Date().timeIntervalSince1970 * 1000)
        var components = URLComponents(
            string: "https://u.y.qq.com/cgi-bin/musics.fcg")!
        components.queryItems = [
            .init(name: "_", value: String(millis)),
            .init(name: "encoding", value: "ag-1"),
            .init(name: "sign", value: Self.ag1Sign(plain)),
        ]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        request.setValue("application/octet-stream",
                         forHTTPHeaderField: "Accept")
        request.setValue("https://y.qq.com", forHTTPHeaderField: "Origin")
        request.httpBody = try Self.ag1Encrypt(plain)
        let data = try await fetch(request)
        // Plain JSON replies (errors) pass through; encrypted
        // replies decrypt to the same JSON shape.
        if (try? JSONSerialization.jsonObject(with: data)) != nil {
            return data
        }
        return Self.ag1Decrypt(data)
    }

    static func ag1Sign(_ plain: Data) -> String {
        let hex = Insecure.SHA1.hash(data: plain)
            .map { String(format: "%02X", $0) }.joined()
        let chars = Array(hex)
        func pick(_ indices: [Int]) -> String {
            // Index 40 falls off the 40-char hex digest; the web
            // player's JS yields undefined there and join drops it.
            String(indices.compactMap {
                $0 < chars.count ? chars[$0] : nil
            })
        }
        let part1 = pick([23, 14, 6, 36, 16, 40, 7, 19])
        let part2 = pick([16, 1, 32, 12, 19, 27, 8, 5])
        let mask: [UInt8] = [89, 39, 179, 150, 218, 82, 58, 252, 177,
                             52, 186, 123, 120, 64, 242, 133, 143,
                             161, 121, 179]
        let digest = Array(Insecure.SHA1.hash(data: plain))
        let xored = Data(zip(digest, mask).map { $0 ^ $1 })
        let b64 = xored.base64EncodedString()
            .filter { !"/+=".contains($0) }
        return ("zzc" + part1 + b64 + part2).lowercased()
    }

    static func ag1Encrypt(_ plain: Data) throws -> Data {
        let key = SymmetricKey(data: Data([
            0xbd, 0x30, 0x5f, 0x10, 0xd0, 0xff, 0x74, 0xb6,
            0xef, 0x54, 0xda, 0xb8, 0x35, 0xb5, 0xe1, 0xcf,
        ]))
        let sealed = try AES.GCM.seal(plain, using: key)
        guard let combined = sealed.combined else {
            throw ClientError.badResponse
        }
        return Data(combined.base64EncodedString().utf8)
    }

    static func ag1Decrypt(_ data: Data) -> Data {
        let key: [UInt8] = [122, 63, 140, 29, 94, 155, 47, 10, 108,
                            77, 126, 139, 31, 58, 92, 157, 14, 43,
                            111, 74, 129]
        return Data(data.enumerated().map {
            $0.element ^ key[$0.offset % key.count]
        })
    }

    private static func smartboxSearch(keyword: String) async throws
        -> PlatformSearchResult {
        var components = URLComponents(
            string: "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg")!
        components.queryItems = [
            .init(name: "key", value: keyword),
            .init(name: "format", value: "json"),
            .init(name: "g_tk", value: String(gTK)),
        ]
        return try parseSmartboxSearch(try await fetch(components.url!))
    }

    private static func logFailure(_ message: String) async {
        await MainActor.run {
            RunLogStore.shared.log(message, level: .warning,
                                   category: "qqmusic")
        }
    }

    private static func logInfo(_ message: String) async {
        await MainActor.run {
            RunLogStore.shared.log(message, level: .info,
                                   category: "qqmusic")
        }
    }

    static func playlistDetail(id: String) async throws -> PlatformPlaylistResult {
        var components = URLComponents(
            string: "https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg")!
        components.queryItems = [
            .init(name: "type", value: "1"),
            .init(name: "json", value: "1"),
            .init(name: "utf8", value: "1"),
            .init(name: "onlysong", value: "0"),
            .init(name: "new_format", value: "1"),
            .init(name: "disstid", value: id),
            .init(name: "format", value: "json"),
            .init(name: "g_tk", value: String(gTK)),
            .init(name: "loginUin", value: "0"),
            .init(name: "hostUin", value: "0"),
            .init(name: "inCharset", value: "utf8"),
            .init(name: "outCharset", value: "utf-8"),
            .init(name: "notice", value: "0"),
            .init(name: "platform", value: "yqq.json"),
            .init(name: "needNewCode", value: "0"),
        ]
        let data = try await fetch(components.url!)
        return try parsePlaylistDetail(data, playlistID: id)
    }

    struct Toplist: Identifiable, Hashable {
        var id: String
        var title: String
        var coverURL: String?
        var preview: [String]
    }

    static func toplists() async throws -> [Toplist] {
        var components = URLComponents(
            string: "https://c.y.qq.com/v8/fcg-bin/fcg_myqq_toplist.fcg")!
        components.queryItems = [
            .init(name: "format", value: "json"),
            .init(name: "g_tk", value: String(gTK)),
            .init(name: "uin", value: "0"),
            .init(name: "inCharset", value: "utf-8"),
            .init(name: "outCharset", value: "utf-8"),
            .init(name: "notice", value: "0"),
            .init(name: "platform", value: "h5"),
            .init(name: "needNewCode", value: "1"),
        ]
        let data = try await fetch(components.url!)
        return try parseToplists(data)
    }

    static func toplistDetail(id: String) async throws -> PlatformPlaylistResult {
        var components = URLComponents(
            string: "https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg")!
        components.queryItems = [
            .init(name: "tpl", value: "3"),
            .init(name: "page", value: "detail"),
            .init(name: "topid", value: id),
            .init(name: "type", value: "top"),
            .init(name: "song_begin", value: "0"),
            .init(name: "song_num", value: "100"),
            .init(name: "g_tk", value: String(gTK)),
            .init(name: "loginUin", value: "0"),
            .init(name: "hostUin", value: "0"),
            .init(name: "format", value: "json"),
            .init(name: "inCharset", value: "utf8"),
            .init(name: "outCharset", value: "utf-8"),
            .init(name: "notice", value: "0"),
            .init(name: "platform", value: "yqq.json"),
            .init(name: "needNewCode", value: "0"),
        ]
        let data = try await fetch(components.url!)
        return try parseToplistDetail(data, toplistID: id)
    }

    // MARK: - Playback / lyrics / comments

    /// Quality ladder for the vkey `filename` parameter, best
    /// first. QQ音乐's own tiers, really requested by filename
    /// prefix (interface shapes from public measurements,
    /// reimplemented; anonymous vkey probes 2026-12-25 confirm
    /// the endpoint answers per-filename, result 104003 without
    /// an entitled session):
    /// 臻品全景声 Q001/Q000.flac → 臻品音质 AI00/RS01.flac →
    /// SQ无损 F000.flac → HQ M800.mp3 → NAC TL01.nac →
    /// 标准 M500.mp3/C400.m4a → 默认 (no filename).
    static func vkeyFilenames(mediaMid: String, quality: String) -> [String] {
        vkeyAttempts(mediaMid: mediaMid, quality: quality)
            .compactMap(\.filename)
    }

    /// Beta16: one rung of the downgrade ladder. `filename == nil`
    /// is the last rung — no filename, QQ's default stream.
    struct VkeyAttempt: Equatable {
        var quality: String
        var filename: String?
    }

    /// Downgrade ladder from the requested QQ tier down. A lower
    /// requested tier starts at that rung (never asks above what
    /// the user picked); legacy stored tiers map onto QQ rungs
    /// (hires → RS01 inside 臻品音质， higher → 标准）; an unknown
    /// quality falls back to 标准 → 默认. NAC is only requested
    /// when NAC itself is picked — downgrading from HQ must not
    /// land on the proprietary .nac codec AVPlayer cannot decode
    /// when 标准 is right below it.
    static func vkeyAttempts(mediaMid: String,
                             quality: String) -> [VkeyAttempt] {
        let ladder: [VkeyAttempt] = [
            .init(quality: "atmos", filename: "Q001\(mediaMid).flac"),
            .init(quality: "atmos", filename: "Q000\(mediaMid).flac"),
            .init(quality: "zhenpin", filename: "AI00\(mediaMid).flac"),
            .init(quality: "zhenpin", filename: "RS01\(mediaMid).flac"),
            .init(quality: "lossless", filename: "F000\(mediaMid).flac"),
            .init(quality: "exhigh", filename: "M800\(mediaMid).mp3"),
            .init(quality: "nac", filename: "TL01\(mediaMid).nac"),
            .init(quality: "standard", filename: "M500\(mediaMid).mp3"),
            .init(quality: "standard", filename: "C400\(mediaMid).m4a"),
        ]
        let start: Int
        switch quality {
        case "atmos": start = 0
        case "zhenpin": start = 2
        case "hires": start = 3
        case "lossless": start = 4
        case "exhigh": start = 5
        case "nac": start = 6
        default: start = 7 // standard / higher / unknown
        }
        return ladder[start...].filter {
            quality == "nac" || $0.quality != "nac"
        } + [VkeyAttempt(quality: "默认", filename: nil)]
    }

    struct VkeyResolution: Equatable {
        var url: URL
        /// Rung that succeeded ("hires" … "standard" / "默认").
        var quality: String
        var filename: String?
        /// Rungs that failed before the success, best first;
        /// empty when the requested quality worked first try.
        var failedQualities: [String]
    }

    /// Every rung failed; carries the per-rung reasons for the log.
    struct VkeyDowngradeFailure: Error {
        var reasons: [String]
    }

    /// Beta16: sequential downgrade — request one rung, and only
    /// when it fails ask for the next one down. The previous
    /// concurrent fan-out fired every rung at once; on device a
    /// Hi-Res request that QQ would not serve still ended with
    /// the whole QQ source abandoned (playback jumped to another
    /// source) instead of settling on a lower QQ rung. Stops at
    /// the first success (lower rungs are never requested) and
    /// throws only after the 默认 rung also fails, so the caller
    /// switches source only when QQ truly has nothing. A
    /// cancelled task (track switch / stale prefetch) aborts
    /// instead of walking the rest of the ladder.
    static func resolveVkeySequentially(
        attempts: [VkeyAttempt],
        fetch: (String?) async throws -> URL
    ) async throws -> VkeyResolution {
        var failedQualities: [String] = []
        var reasons: [String] = []
        for attempt in attempts {
            do {
                let url = try await fetch(attempt.filename)
                return VkeyResolution(
                    url: url, quality: attempt.quality,
                    filename: attempt.filename,
                    failedQualities: failedQualities)
            } catch {
                if error is CancellationError || Task.isCancelled {
                    throw CancellationError()
                }
                failedQualities.append(attempt.quality)
                let name = attempt.filename ?? "默认"
                reasons.append(
                    "\(attempt.quality)（\(name)）: "
                    + error.localizedDescription)
            }
        }
        throw VkeyDowngradeFailure(reasons: reasons)
    }

    static func playbackURL(ref: PlatformTrackRef, quality: String) async throws -> URL {
        // smartbox-sourced refs may still lack media_mid (older
        // queues/favorites): complete from song detail first,
        // otherwise vkey filenames are built from the wrong mid
        // and QQ refuses playback.
        var ref = ref
        if ref.extra?["mediaMid"] == nil,
           let full = await songDetail(mid: ref.trackID) {
            ref = full
        }
        let mediaMid = ref.extra?["mediaMid"] ?? ref.trackID
        // Beta16: sequential downgrade (see
        // resolveVkeySequentially) — one rung at a time from the
        // requested quality down to 默认, instead of Beta9's
        // concurrent fan-out of every rung. Only when every rung
        // fails does this throw, and only then does the caller
        // switch to another source.
        let trackID = ref.trackID
        do {
            let resolution = try await resolveVkeySequentially(
                attempts: vkeyAttempts(mediaMid: mediaMid,
                                       quality: quality)
            ) { filename in
                try await vkeyURL(songMid: trackID, filename: filename)
            }
            if !resolution.failedQualities.isEmpty {
                await logInfo(
                    "QQ取链降档成功 songmid=\(trackID) "
                    + "请求音质=\(quality) "
                    + "失败档=\(resolution.failedQualities.joined(separator: "→")) "
                    + "降到=\(resolution.quality)"
                    + "（\(resolution.filename ?? "默认")）")
            }
            return resolution.url
        } catch let failure as VkeyDowngradeFailure {
            let fields = PlatformAccountStore.cookieFields(
                PlatformAccountStore.storedQQCookie ?? "")
            await logFailure(
                "QQ取链失败 songmid=\(ref.trackID) mediaMid=\(mediaMid) "
                + "uin有=\(PlatformAccountStore.storedQQUin != nil) "
                + "authst有=\(fields["qm_keyst"] != nil || fields["qqmusic_key"] != nil) "
                + "cookie名=\(fields.keys.sorted().joined(separator: ",")) "
                + failure.reasons.joined(separator: "；"))
            throw ClientError.noPlayableURL
        }
    }

    /// Persistent random guid: QQ binds the issued vkey to it;
    /// a shared constant ("10000") is risk-flagged for VIP songs.
    static var vkeyGuid: String {
        let key = "qqmusicVkeyGuid"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let guid = String(Int.random(in: 100_000_000...999_999_999))
        UserDefaults.standard.set(guid, forKey: key)
        return guid
    }

    /// `vkey` query value of an issued purl
    /// (`…mp3?guid=…&vkey=…&uin=…`), nil when absent.
    static func extractVkey(from url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == "vkey" }?
            .value
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    private static let vkeyCacheKey = "qqVkeyCache.v1"
    private static let vkeyCacheLock = NSLock()

    /// Last issued vkey per songMid, persisted so a play that
    /// finishes after an app restart can still report duration
    /// with it. Bounded; the just-added entry is never evicted.
    static func cacheVkey(_ vkey: String?, songMid: String,
                          defaults: UserDefaults = .standard) {
        guard let vkey, !vkey.isEmpty else { return }
        vkeyCacheLock.lock()
        defer { vkeyCacheLock.unlock() }
        var cache = defaults.dictionary(forKey: vkeyCacheKey)
            as? [String: String] ?? [:]
        cache[songMid] = vkey
        while cache.count > 200,
              let victim = cache.keys.first(where: { $0 != songMid }) {
            cache.removeValue(forKey: victim)
        }
        defaults.set(cache, forKey: vkeyCacheKey)
    }

    static func cachedVkey(songMid: String,
                           defaults: UserDefaults = .standard)
        -> String? {
        vkeyCacheLock.lock()
        defer { vkeyCacheLock.unlock() }
        let cache = defaults.dictionary(forKey: vkeyCacheKey)
            as? [String: String] ?? [:]
        return cache[songMid].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// vkey comm in the shape the web player sends (cv 0, not the
    /// desktop-search cv): mismatched comm makes QQ answer VIP
    /// songs with an empty purl despite a valid musickey.
    static func vkeyComm(authst: String?) -> [String: Any] {
        var comm: [String: Any] = [
            "uin": Int(PlatformAccountStore.storedQQUin ?? "") ?? 0,
            "format": "json", "ct": 24, "cv": 0,
            "platform": "yqq", "needNewCode": 1,
            "g_tk": Int(gTK), "g_tk_new_20200303": Int(gTK),
        ]
        if let authst { comm["authst"] = authst }
        return comm
    }

    private static func vkeyURL(songMid: String, filename: String?) async throws -> URL {
        var param: [String: Any] = [
            "guid": vkeyGuid,
            "songmid": [songMid],
            "songtype": [0],
            "uin": PlatformAccountStore.storedQQUin ?? "0",
            "loginflag": 1,
            "platform": "20",
        ]
        if let filename { param["filename"] = [filename] }
        // VIP tracks need the membership credential in the param
        // itself (authst = musickey), not only the Cookie header,
        // and comm must carry the real uin/g_tk — with uin 0 QQ
        // treats the request as anonymous and returns an empty
        // purl for VIP songs even when the account has membership.
        let fields = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQQCookie ?? "")
        if let authst = fields["qm_keyst"] ?? fields["qqmusic_key"] {
            param["authst"] = authst
        }
        let body: [String: Any] = [
            "req_1": [
                "module": "vkey.GetVkeyServer",
                "method": "CgiGetVkey",
                "param": param,
            ],
            "comm": vkeyComm(authst: param["authst"] as? String),
        ]
        var request = URLRequest(url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let data = try await fetch(request)
        let url = try parseVkey(data)
        // Cache the issued vkey for the Android listening-time
        // report, which carries it as the item's `vkey` attr.
        cacheVkey(extractVkey(from: url), songMid: songMid)
        // 真取链降档： QQ sometimes issues a purl whose CDN file
        // does not exist (publicly measured on RS01); handing
        // that dead link to the player fails the whole QQ source
        // instead of downgrading. A 1-byte Range probe rejects
        // only a definitive 404/410 — any other answer (including
        // a probe network error) keeps the URL.
        if await isDeadStreamURL(url) {
            throw ClientError.noPlayableURL
        }
        return url
    }

    private static func isDeadStreamURL(_ url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.setValue("https://y.qq.com/",
                         forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
                + "AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await URLSession.shared
                .data(for: request),
              let http = response as? HTTPURLResponse
        else { return false }
        return http.statusCode == 404 || http.statusCode == 410
    }

    static func lyrics(songMid: String) async throws -> PlatformLyricsResult {
        var components = URLComponents(
            string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg")!
        components.queryItems = [
            .init(name: "songmid", value: songMid),
            .init(name: "format", value: "json"),
            .init(name: "nobase64", value: "1"),
            .init(name: "g_tk", value: String(gTK)),
            .init(name: "loginUin", value: "0"),
            .init(name: "hostUin", value: "0"),
            .init(name: "inCharset", value: "utf8"),
            .init(name: "outCharset", value: "utf-8"),
            .init(name: "notice", value: "0"),
            .init(name: "platform", value: "yqq.json"),
            .init(name: "needNewCode", value: "0"),
        ]
        let data = try await fetch(components.url!)
        return try parseLyrics(data)
    }

    static func comments(songID: String, page: Int = 0,
                         pageSize: Int = 20) async throws -> PlatformCommentsResult {
        var components = URLComponents(
            string: "https://c.y.qq.com/base/fcgi-bin/fcg_global_comment_h5.fcg")!
        components.queryItems = [
            .init(name: "biztype", value: "1"),
            .init(name: "topid", value: songID),
            .init(name: "cmd", value: "8"),
            .init(name: "pagenum", value: String(page)),
            .init(name: "pagesize", value: String(pageSize)),
            .init(name: "format", value: "json"),
        ]
        let data = try await fetch(components.url!)
        return try parseComments(data, pageSize: pageSize)
    }

    // MARK: - Signed-in user's playlists

    /// Playlists on the signed-in QQ account, split the way QQ splits
    /// them: created by the user vs collected from others.
    /// `classificationBasis` carries one log line per playlist saying
    /// why it landed in its bucket. Beta15 split `mydiss` by a
    /// per-item creator uin the payload does not carry, so every
    /// created playlist silently fell into `subscribed` and Library
    /// (which renders only `created` for QQ) showed just「我喜欢」;
    /// the basis lines make the next misclassification visible in
    /// the run log instead of silent.
    struct UserPlaylists: Equatable {
        var created: [PlatformPlaylistRef] = []
        var subscribed: [PlatformPlaylistRef] = []
        var classificationBasis: [String] = []
        var isEmpty: Bool { created.isEmpty && subscribed.isEmpty }
    }

    /// One row of musicu `GetPlaylistByUin`: the account's own
    /// created playlists (`dirID` 201 is「我喜欢」).
    struct CreatedByUinEntry: Equatable {
        var ref: PlatformPlaylistRef
        var dirID: Int?
    }

    /// The signed-in account's playlists from two sources, merged:
    /// the profile homepage (`mymusic` system lists + `mydiss`
    /// created lists) and musicu `GetPlaylistByUin`, the
    /// authoritative own-created list, which also carries private
    /// playlists the public homepage payload omits. Either source
    /// alone is enough; both failing throws the homepage error.
    /// Every playlist's classification basis is logged.
    static func userPlaylists() async throws -> UserPlaylists {
        guard let uin = PlatformAccountStore.storedQQUin else {
            throw ClientError.badResponse
        }
        func attempt<T>(
            _ work: @escaping () async throws -> T
        ) async -> Result<T, Error> {
            do { return .success(try await work()) }
            catch { return .failure(error) }
        }
        async let profile = attempt { try await profileHomePlaylists(uin: uin) }
        async let byUin = attempt { try await createdPlaylistsByUin(uin: uin) }
        let profileResult = await profile
        let byUinResult = await byUin

        var profilePlaylists: UserPlaylists?
        var profileNote = ""
        switch profileResult {
        case .success(let playlists):
            profilePlaylists = playlists
            profileNote = "主页创建\(playlists.created.count)"
                + "/收藏\(playlists.subscribed.count)"
        case .failure(let error):
            profileNote = "主页失败（\(error.localizedDescription)）"
        }
        var byUinEntries: [CreatedByUinEntry] = []
        var byUinNote = ""
        switch byUinResult {
        case .success(let entries):
            byUinEntries = entries
            byUinNote = "GetPlaylistByUin \(entries.count)个"
        case .failure(let error):
            byUinNote = "GetPlaylistByUin失败（\(error.localizedDescription)）"
        }
        if profilePlaylists == nil, byUinEntries.isEmpty,
           case .failure(let error) = profileResult {
            await logFailure(
                "QQ歌单分类：\(profileNote)；\(byUinNote)，无可用来源")
            throw error
        }
        let merged = mergeUserPlaylists(profile: profilePlaylists,
                                        byUin: byUinEntries)
        await logInfo(
            "QQ歌单分类：\(profileNote)；\(byUinNote)；"
            + "合并后创建\(merged.created.count)"
            + "/收藏\(merged.subscribed.count)")
        for line in merged.classificationBasis {
            await logInfo("QQ歌单分类依据 \(line)")
        }
        return merged
    }

    /// Profile-homepage source of `userPlaylists()` (the same
    /// endpoint the y.qq.com profile page uses); the QR-login
    /// cookie rides along via `fetch`.
    private static func profileHomePlaylists(
        uin: String
    ) async throws -> UserPlaylists {
        var components = URLComponents(
            string: "https://c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg")!
        components.queryItems = [
            .init(name: "g_tk", value: String(gTK)),
            .init(name: "inCharset", value: "utf-8"),
            .init(name: "outCharset", value: "utf-8"),
            .init(name: "notice", value: "0"),
            .init(name: "format", value: "json"),
            .init(name: "platform", value: "h5"),
            .init(name: "needNewCode", value: "1"),
            .init(name: "cid", value: "205360838"),
            .init(name: "ct", value: "20"),
            .init(name: "userid", value: uin),
            .init(name: "reqfrom", value: "1"),
            .init(name: "reqtype", value: "0"),
        ]
        let data = try await fetch(components.url!)
        return try parseUserPlaylists(data, ownUin: uin)
    }

    /// musicu `music.musicasset.PlaylistBaseRead.GetPlaylistByUin`
    /// — the created-playlist list QQ's own clients read
    /// (`{uin}` → `data.v_playlist[]` with `dirId`/`dirName`/`tid`/
    /// `songNum`; public references: L-1124/QQMusicApi user module,
    /// Coda qqmusic.md). Unlike the homepage payload it is the
    /// signed-in account's own list, private playlists included.
    private static func createdPlaylistsByUin(
        uin: String
    ) async throws -> [CreatedByUinEntry] {
        // Beta17: on device Beta16's single shape evidently
        // yielded nothing usable (Library showed only 我喜欢
        // from the homepage), so try the documented shape
        // variants in turn — uin as number vs string, desktop
        // comm vs web comm (cv 0), hostUin param — and log
        // each attempt's code/count/payload keys. First
        // non-empty wins; an all-empty code-0 answer is a
        // real empty list, not an error.
        let uinInt = Int(uin) ?? 0
        let webComm: [String: Any] = [
            "ct": 24, "cv": 0, "format": "json",
            "inCharset": "utf-8", "outCharset": "utf-8",
            "notice": 0, "platform": "yqq.json",
            "needNewCode": 1, "uin": uinInt,
            "g_tk_new_20200303": Int(gTK), "g_tk": Int(gTK),
        ]
        let shapes: [(String, [String: Any], [String: Any])] = [
            ("uin数字+桌面comm", ["uin": uinInt], musicuComm()),
            ("uin字符串+网页comm", ["uin": uin], webComm),
            ("hostUin+网页comm",
             ["hostUin": uinInt, "uin": uinInt], webComm),
        ]
        var lastError: Error?
        for (label, param, comm) in shapes {
            var request = URLRequest(
                url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!)
            request.httpMethod = "POST"
            let body: [String: Any] = [
                "req_1": [
                    "module": "music.musicasset.PlaylistBaseRead",
                    "method": "GetPlaylistByUin",
                    "param": param,
                ],
                "comm": comm,
            ]
            request.httpBody = try JSONSerialization.data(
                withJSONObject: body)
            request.setValue("application/json",
                             forHTTPHeaderField: "Content-Type")
            do {
                let data = try await fetch(request)
                let entries = try parseCreatedByUin(data)
                await logInfo(
                    "QQ GetPlaylistByUin[\(label)]："
                    + "\(createdByUinDiagnostics(data))，"
                    + "解析出\(entries.count)个创建歌单"
                    + "（\(entries.map(\.ref.title).joined(separator: "、"))）")
                if !entries.isEmpty { return entries }
            } catch {
                lastError = error
                await logFailure(
                    "QQ GetPlaylistByUin[\(label)]失败："
                    + error.localizedDescription)
            }
        }
        if let lastError { throw lastError }
        return []
    }

    /// One-line shape summary of a GetPlaylistByUin reply for
    /// the run log: module code plus payload/list keys, so an
    /// empty parse says whether QQ sent nothing or sent a
    /// shape the parser does not know. No credential values.
    static func createdByUinDiagnostics(_ data: Data) -> String {
        guard let root = try? jsonObject(data) else {
            return "回包非JSON（\(data.count)字节）"
        }
        var req = dict(root["req_1"])
        if req.isEmpty { req = dict(root["req_0"]) }
        var payload = dict(req["data"])
        if payload.isEmpty { payload = dict(root["data"]) }
        let code = int(req, ["code"]) ?? int(root, ["code"]) ?? -1
        let payloadKeys = payload.keys.sorted().joined(separator: ",")
        var listNote = "无列表字段"
        for key in ["v_playlist", "v_list", "list", "playlist"] {
            let rows = array(payload[key])
            if !rows.isEmpty {
                let fields = rows.first?.keys.sorted()
                    .joined(separator: ",") ?? ""
                listNote = "\(key)共\(rows.count)条，首条字段:\(fields)"
                break
            }
        }
        return "code=\(code)，data字段:[\(payloadKeys)]，\(listNote)"
    }

    static func parseCreatedByUin(
        _ data: Data
    ) throws -> [CreatedByUinEntry] {
        let root = try jsonObject(data)
        var req = dict(root["req_1"])
        if req.isEmpty { req = dict(root["req_0"]) }
        var payload = dict(req["data"])
        if payload.isEmpty { payload = dict(root["data"]) }
        let code = int(req, ["code"]) ?? int(root, ["code"]) ?? 0
        guard code == 0 else { throw ClientError.apiCode(code) }
        var list = array(payload["v_playlist"])
        if list.isEmpty { list = array(payload["v_list"]) }
        if list.isEmpty { list = array(payload["list"]) }
        if list.isEmpty { list = array(payload["playlist"]) }
        if list.isEmpty {
            list = array(dict(payload["data"])["v_playlist"])
        }
        var seen = Set<String>()
        return list.compactMap { item -> CreatedByUinEntry? in
            guard let id = string(item, ["tid", "dissid", "id"]),
                  id != "0", seen.insert(id).inserted else { return nil }
            let dirID = int(item, ["dirId", "dir_id", "dirid"])
            var title = string(item, ["dirName", "dir_name",
                                      "dissname", "name",
                                      "title"]) ?? ""
            if title.isEmpty, dirID == 201 { title = "我喜欢" }
            guard !title.isEmpty else { return nil }
            return CreatedByUinEntry(
                ref: PlatformPlaylistRef(
                    platformID: platformID,
                    playlistID: id,
                    title: title,
                    coverURL: string(item, ["picurl", "imgurl", "cover",
                                            "logo", "picUrl"]),
                    trackCount: int(item, ["songNum", "songnum",
                                           "song_count", "num0"])),
                dirID: dirID)
        }
    }

    /// Folds the `GetPlaylistByUin` rows into the homepage split.
    /// A row the homepage already has stays put (basis notes the
    /// confirmation); a row the homepage demoted to `subscribed`
    /// is promoted — `GetPlaylistByUin` only lists own playlists;
    /// a row only it has (private, or homepage failed) is added
    /// to `created`. Its「我喜欢」(dirId 201) merges into the
    /// homepage「我喜欢」even when the ids differ, so Library
    /// never shows it twice.
    static func mergeUserPlaylists(
        profile: UserPlaylists?,
        byUin: [CreatedByUinEntry]
    ) -> UserPlaylists {
        var result = profile ?? UserPlaylists()
        for entry in byUin {
            let ref = entry.ref
            let dirNote = entry.dirID.map { "dirId=\($0)" } ?? "dirId缺失"
            if result.created.contains(where: {
                $0.playlistID == ref.playlistID
            }) {
                result.classificationBasis.append(
                    "「\(ref.title)」(id=\(ref.playlistID))→创建："
                    + "GetPlaylistByUin确认（\(dirNote)），与主页重复合并")
            } else if let index = result.subscribed.firstIndex(where: {
                $0.playlistID == ref.playlistID
            }) {
                result.subscribed.remove(at: index)
                result.created.append(ref)
                result.classificationBasis.append(
                    "「\(ref.title)」(id=\(ref.playlistID))→创建："
                    + "主页误判收藏，GetPlaylistByUin确认自建（\(dirNote)）")
            } else if entry.dirID == 201,
                      result.created.contains(where: {
                          $0.title.contains("我喜欢")
                      }) {
                result.classificationBasis.append(
                    "「\(ref.title)」(id=\(ref.playlistID))→创建："
                    + "GetPlaylistByUin的我喜欢（\(dirNote)），"
                    + "与主页我喜欢合并")
            } else {
                result.created.append(ref)
                result.classificationBasis.append(
                    "「\(ref.title)」(id=\(ref.playlistID))→创建："
                    + "仅GetPlaylistByUin返回（\(dirNote)，"
                    + "主页未返回，可能是私密歌单）")
            }
        }
        return result
    }

    /// The account's「我喜欢」playlist: QQ lists it in `mymusic`
    /// (created) under that title. Title match only — guessing the
    /// first created playlist could show the wrong songs.
    static func likedPlaylist(
        in playlists: UserPlaylists
    ) -> PlatformPlaylistRef? {
        (playlists.created + playlists.subscribed).first {
            $0.title.contains("我喜欢")
        }
    }

    /// Signed-in account profile (nickname/avatar/绿钻·SVIP level)
    /// for the account switcher. Nickname/avatar come from the
    /// musicu login-user-info module, falling back to the
    /// profile-homepage payload, then a placeholder account (QQ
    /// avatar by uin). Membership is merged in afterwards from
    /// `VipLogin.VipLoginInter/vip_login_base` — the only payload
    /// that actually carries the 绿钻/SVIP flags. The previous
    /// shape returned as soon as a nickname was found and read
    /// guessed vip field spellings off the profile payload, so
    /// membership was always nil on device. A vip-login failure
    /// keeps the nickname profile with no badge, never a
    /// fabricated level.
    static func accountProfile() async throws -> PlatformAccountInfo {
        guard let uin = PlatformAccountStore.storedQQUin else {
            throw ClientError.badResponse
        }
        var info: PlatformAccountInfo?
        var request = URLRequest(
            url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!)
        request.httpMethod = "POST"
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "req_1": [
                "module": "music.UserInfo.userInfoServer",
                "method": "GetLoginUserInfo",
                "param": [String: Any](),
            ],
            "comm": ["uin": Int(uin) ?? 0, "format": "json",
                     "ct": 24, "cv": 0],
        ])
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        if let data = try? await fetch(request),
           let parsed = parseAccountProfile(data, uin: uin),
           parsed.nickname != String(localized: "QQ音乐账号") {
            info = parsed
        }
        if info == nil {
            // Fall back to the profile-homepage payload (creator block).
            var components = URLComponents(
                string: "https://c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg")!
            components.queryItems = [
                .init(name: "g_tk", value: String(gTK)),
                .init(name: "inCharset", value: "utf-8"),
                .init(name: "outCharset", value: "utf-8"),
                .init(name: "notice", value: "0"),
                .init(name: "format", value: "json"),
                .init(name: "platform", value: "h5"),
                .init(name: "needNewCode", value: "1"),
                .init(name: "cid", value: "205360838"),
                .init(name: "ct", value: "20"),
                .init(name: "userid", value: uin),
                .init(name: "reqfrom", value: "1"),
                .init(name: "reqtype", value: "0"),
            ]
            let data = try await fetch(components.url!)
            info = parseAccountProfile(data, uin: uin)
                ?? PlatformAccountInfo(
                    platformID: platformID,
                    nickname: String(localized: "QQ音乐账号"),
                    avatarURL: "https://q.qlogo.cn/headimg_dl?dst_uin=\(uin)&spec=100",
                    membership: nil,
                    signature: nil)
        }
        var result = info!
        result.accountHandle = PlatformAccountProfileStore.qqHandle(uin)
        // Membership merge: vip_login_base is authoritative for
        // the badge; its absence/failure leaves membership nil.
        do {
            let data = try await musicu(
                module: "VipLogin.VipLoginInter",
                method: "vip_login_base", param: [:])
            await logInfo(
                "QQ会员标识 vip_login_base：\(qqVipDiagnostics(data))")
            if let membership = parseQQVipMembership(data) {
                result.membership = membership
            }
        } catch {
            await logFailure(
                "QQ会员标识 vip_login_base 失败："
                + error.localizedDescription + "，本轮不显示会员标识")
        }
        return result
    }

    /// Membership from `vip_login_base` (`req_1.data`): top-level
    /// `svip` plus the `identity` block (`vip` / `HugeVip` /
    /// `level`) — the real field spellings (public reference:
    /// YAQMC/qm-api-rs user module, reimplemented). Priority
    /// SVIP > 豪华绿钻 > 绿钻； level is `identity.level` when
    /// positive. All flags zero/missing means no membership.
    static func parseQQVipMembership(
        _ data: Data
    ) -> MembershipBadgeInfo? {
        let flags = qqVipFlags(data)
        let level = flags.level.flatMap { $0 > 0 ? $0 : nil }
        if (flags.svip ?? 0) > 0 {
            return MembershipBadgeInfo(kind: .qqSVIP, level: level)
        }
        if (flags.hugeVip ?? 0) > 0 {
            return MembershipBadgeInfo(
                kind: .qqLuxuryGreenDiamond, level: level)
        }
        if (flags.vip ?? 0) > 0 {
            return MembershipBadgeInfo(
                kind: .qqGreenDiamond, level: level)
        }
        return nil
    }

    /// Raw vip_login_base flags; nil = field absent (logged as
    /// -1 so a missing field is distinguishable from a real 0).
    static func qqVipFlags(
        _ data: Data
    ) -> (svip: Int?, hugeVip: Int?, vip: Int?, level: Int?) {
        guard let root = try? jsonObject(data) else {
            return (nil, nil, nil, nil)
        }
        var payload = dict(dict(root["req_1"])["data"])
        if payload.isEmpty {
            payload = dict(dict(root["req_0"])["data"])
        }
        if payload.isEmpty { payload = dict(root["data"]) }
        let identity = dict(payload["identity"])
        return (int(payload, ["svip"]),
                int(identity, ["HugeVip"]),
                int(identity, ["vip"]),
                int(identity, ["level"]))
    }

    /// One-line flag summary for the run log (values are
    /// membership flags/level only, no credentials).
    static func qqVipDiagnostics(_ data: Data) -> String {
        let flags = qqVipFlags(data)
        func show(_ value: Int?) -> String {
            value.map(String.init) ?? "-1(缺失)"
        }
        return "code=\(musicuCode(data).map(String.init) ?? "无")"
            + " svip=\(show(flags.svip))"
            + " identity.HugeVip=\(show(flags.hugeVip))"
            + " identity.vip=\(show(flags.vip))"
            + " identity.level=\(show(flags.level))"
    }

    // MARK: - Listening report + play reporting
    //
    // Interface shapes from public projects with signed-in
    // verification notes (yakult-green-tea/qq-music-api, commits
    // 2026-11; LuckyLxi/kanade docs, 2026-12-07; read-back probe
    // eohh-zhou/lx-flow-music-desktop, 2026-09-12). Tencent has no
    // public musicu documentation; the old
    // music.recentplay.RecentPlay/GetRecentPlay + ReportRecentPlay
    // pairing used before Beta14 does not exist on the wire, which
    // is why counts/duration never moved.

    /// One musicu POST with the signed-in cookie (fetch adds it).
    private static func musicu(module: String, method: String,
                               param: [String: Any]) async throws -> Data {
        var request = URLRequest(
            url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!)
        request.httpMethod = "POST"
        // Full comm + authst, same identity shape as search /
        // vkey: the stripped comm (uin/ct/cv0 only) reads fine
        // but writes were silently not counted (Beta16/17:
        // counts/duration never moved on QQ's side).
        var comm = musicuComm()
        let fields = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQQCookie ?? "")
        if let authst = fields["qm_keyst"] ?? fields["qqmusic_key"] {
            comm["authst"] = authst
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "req_1": ["module": module, "method": method, "param": param],
            "comm": comm,
        ])
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        return try await fetch(request)
    }

    /// Synced play counts for the listening report.
    /// - week/month/year: official ListenReport rank
    ///   (`music.individuation.ListenReportSvr/GetRank`, type
    ///   2/3/4) — real per-period counts.
    /// - all: recent-play window (`PlayRecentlyRead/
    ///   GetPlayRecentlyInfo`, type 2 = songs) with `listenCnt`
    ///   per song; only the recent window (<=2500 songs), not a
    ///   lifetime total, and labelled synced as-is.
    /// Throws when signed out or no counted rows come back; the
    /// report falls back to local stats, never fabricating counts.
    static func recentPlayCounts(
        period: ListeningStatsStore.Period
    ) async throws -> [(ref: PlatformTrackRef, plays: Int)] {
        guard PlatformAccountStore.storedQQUin != nil else {
            throw ClientError.badResponse
        }
        let data: Data
        switch period {
        case .week, .month, .year:
            let type = period == .week ? 2 : (period == .month ? 3 : 4)
            data = try await musicu(
                module: "music.individuation.ListenReportSvr",
                method: "GetRank",
                param: ["type": type, "uin": "", "version": "v2",
                        "token": ""])
        case .all:
            data = try await musicu(
                module: "music.musicasset.PlayRecentlyRead",
                method: "GetPlayRecentlyInfo",
                param: ["requestCnt": 2500, "type": 2,
                        "updateTime": 0, "lastTime": 0])
        }
        let rows = parseRecentPlayCounts(data)
        guard !rows.isEmpty else { throw ClientError.badResponse }
        return rows
    }

    /// Recent plays for the 最近播放 page: week = ListenReport
    /// rank (type 2), all = PlayRecentlyRead window; both carry
    /// real listenCnt.
    static func recentPlays(week: Bool) async throws
        -> [(ref: PlatformTrackRef, plays: Int?)] {
        try await recentPlayCounts(period: week ? .week : .all)
            .map { ($0.ref, $0.plays) }
    }

    /// Latest plays first: PlayRecentlyRead rows carry `lastTime`
    /// (epoch seconds); rows without it keep payload order after
    /// timestamped rows. Counts only when present.
    static func latestPlays() async throws
        -> [(ref: PlatformTrackRef, plays: Int?, playedAt: Date?)] {
        guard PlatformAccountStore.storedQQUin != nil else {
            throw ClientError.badResponse
        }
        let data = try await musicu(
            module: "music.musicasset.PlayRecentlyRead",
            method: "GetPlayRecentlyInfo",
            param: ["requestCnt": 2500, "type": 2,
                    "updateTime": 0, "lastTime": 0])
        let rows = parseLatestPlays(data)
        guard !rows.isEmpty else { throw ClientError.badResponse }
        return rows
    }

    static func parseLatestPlays(
        _ data: Data
    ) -> [(ref: PlatformTrackRef, plays: Int?, playedAt: Date?)] {
        guard let root = try? jsonObject(data) else { return [] }
        var rows: [(ref: PlatformTrackRef, plays: Int?, playedAt: Date?)] = []
        var seen = Set<String>()
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let track = dict["track"] as? [String: Any],
                   let ref = trackRef(from: track),
                   seen.insert(ref.trackID).inserted {
                    let plays = int(dict, ["listenCnt", "listen_cnt"])
                    let stamp = int(dict, ["lastTime", "last_time",
                                           "updateTime", "playTime"])
                    rows.append((ref, plays.flatMap { $0 > 0 ? $0 : nil },
                                 stamp.flatMap { $0 > 0
                                    ? Date(timeIntervalSince1970:
                                        $0 > 10_000_000_000
                                            ? Double($0) / 1000
                                            : Double($0))
                                    : nil }))
                    return
                }
                for value in dict.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(root)
        return rows.enumerated().sorted { a, b in
            switch (a.element.playedAt, b.element.playedAt) {
            case let (x?, y?): return x == y ? a.offset < b.offset : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
    }

    /// Parser for both shapes: recent-play `songList[]`
    /// ({track, listenCnt, lastTime}) and ListenReport `rank[]`
    /// ({track, listenCnt}). Only rows with an explicit positive
    /// listenCnt count; a bare recent list is not play counts.
    static func parseRecentPlayCounts(
        _ data: Data
    ) -> [(ref: PlatformTrackRef, plays: Int)] {
        guard let root = try? jsonObject(data) else { return [] }
        var rows: [(ref: PlatformTrackRef, plays: Int)] = []
        var seen = Set<String>()
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let track = dict["track"] as? [String: Any],
                   let ref = trackRef(from: track),
                   let plays = int(dict, ["listenCnt", "listen_cnt"]),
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

    /// Play reporting with a persistent outbox （本机次数/时长
    /// 同步上传真修）. The old fire-and-forget finish report lost
    /// the play whenever anything failed — offline, read-back
    /// error (which then wrote listenCnt=1 over the real count),
    /// a non-zero module code nobody checked, or the app dying
    /// before the detached task ran — so QQ counts/duration
    /// never moved even though local stats recorded every play.
    /// Now each finished play is enqueued on disk first (scoped
    /// to the signed-in uin), and flushing merges pending plays
    /// per song, writes count then duration, checks the module
    /// code / HTTP status, and only then drops the entry. A
    /// stage that already succeeded is marked, so a retry never
    /// double-counts. Flush runs on finish, on the next QQ play
    /// start, and before the listening report reads QQ counts.
    struct PlayReportEntry: Codable, Equatable {
        var id: UUID = UUID()
        var uin: String
        var songMid: String
        var songID: String?
        var seconds: Int
        var lastTime: Int
        var countDone: Bool = false
        var durationDone: Bool = false
        // Android imusic_tj item fields captured at finish time.
        // Optional so outbox JSON written by older builds (which
        // lacks them) still decodes.
        var audioDurationMS: Int? = nil
        var vkey: String? = nil
        var singerID: String? = nil
        var coSinger: String? = nil
    }

    private static let playReportOutboxKey = "qqPlayReportOutbox.v1"
    private static let playReportLock = NSLock()
    private nonisolated(unsafe) static var playReportFlushing = false

    static func loadPlayReportOutbox(
        defaults: UserDefaults = .standard
    ) -> [PlayReportEntry] {
        guard let data = defaults.data(
            forKey: playReportOutboxKey),
              let entries = try? JSONDecoder().decode(
                [PlayReportEntry].self, from: data)
        else { return [] }
        return entries
    }

    static func savePlayReportOutbox(
        _ entries: [PlayReportEntry],
        defaults: UserDefaults = .standard
    ) {
        if entries.isEmpty {
            defaults.removeObject(forKey: playReportOutboxKey)
        } else if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: playReportOutboxKey)
        }
    }

    /// Pending plays merged per song: total plays, total
    /// seconds, latest time, and which stages still owe QQ.
    /// Pure for tests.
    struct MergedPlayReport: Equatable {
        var songMid: String
        var songID: String?
        var plays: Int
        var seconds: Int
        var lastTime: Int
        var entryIDs: [UUID]
        var countPending: Bool
        var durationPending: Bool
        var audioDurationMS: Int? = nil
        var vkey: String? = nil
        var singerID: String? = nil
        var coSinger: String? = nil
    }

    static func mergePlayReports(
        _ entries: [PlayReportEntry]
    ) -> [MergedPlayReport] {
        var order: [String] = []
        var bySong: [String: MergedPlayReport] = [:]
        for entry in entries {
            if bySong[entry.songMid] == nil {
                order.append(entry.songMid)
                bySong[entry.songMid] = MergedPlayReport(
                    songMid: entry.songMid, songID: entry.songID,
                    plays: 0, seconds: 0, lastTime: 0,
                    entryIDs: [], countPending: false,
                    durationPending: false)
            }
            var merged = bySong[entry.songMid]!
            if merged.songID == nil { merged.songID = entry.songID }
            merged.plays += entry.countDone ? 0 : 1
            merged.seconds += entry.durationDone ? 0 : entry.seconds
            merged.lastTime = max(merged.lastTime, entry.lastTime)
            merged.entryIDs.append(entry.id)
            merged.countPending = merged.countPending
                || !entry.countDone
            merged.durationPending = merged.durationPending
                || !entry.durationDone
            if merged.audioDurationMS == nil {
                merged.audioDurationMS = entry.audioDurationMS
            }
            if merged.vkey == nil { merged.vkey = entry.vkey }
            if merged.singerID == nil {
                merged.singerID = entry.singerID
            }
            if merged.coSinger == nil {
                merged.coSinger = entry.coSinger
            }
            bySong[entry.songMid] = merged
        }
        return order.compactMap { bySong[$0] }
    }

    static func reportPlayStart(ref: PlatformTrackRef) async {
        // No start write (one finish write per play session),
        // but a new QQ play is a good moment to retry whatever
        // the outbox still owes from earlier sessions.
        await flushPlayReportOutbox()
    }

    static func reportPlayFinish(ref: PlatformTrackRef,
                                 seconds: Int) async {
        guard seconds >= 5 else { return }
        guard PlatformAccountStore.storedQQCookie != nil,
              let uin = PlatformAccountStore.storedQQUin else {
            await logFailure("QQ播放上报跳过：未登录 songmid=\(ref.trackID)")
            return
        }
        playReportLock.lock()
        var entries = loadPlayReportOutbox()
        entries.append(PlayReportEntry(
            uin: uin, songMid: ref.trackID,
            songID: ref.extra?["songID"],
            seconds: seconds,
            lastTime: Int(Date().timeIntervalSince1970),
            audioDurationMS: ref.durationMS,
            vkey: cachedVkey(songMid: ref.trackID),
            singerID: ref.extra?["singerID"],
            coSinger: ref.artist.isEmpty ? nil : ref.artist))
        // Bound the queue: a permanently failing account must
        // not grow it without limit (oldest plays drop first).
        if entries.count > 500 {
            entries.removeFirst(entries.count - 500)
        }
        savePlayReportOutbox(entries)
        playReportLock.unlock()
        await flushPlayReportOutbox()
    }

    /// Uploads every pending play for the currently signed-in
    /// uin. Entries for another account stay queued untouched.
    /// Serialized: a second flush while one runs is a no-op (the
    /// running one re-reads the queue before finishing).
    static func flushPlayReportOutbox() async {
        guard PlatformAccountStore.storedQQCookie != nil,
              let uin = PlatformAccountStore.storedQQUin else { return }
        playReportLock.lock()
        if playReportFlushing {
            playReportLock.unlock()
            return
        }
        playReportFlushing = true
        playReportLock.unlock()
        defer {
            playReportLock.lock()
            playReportFlushing = false
            playReportLock.unlock()
        }
        while true {
            playReportLock.lock()
            let mine = loadPlayReportOutbox().filter { $0.uin == uin }
            playReportLock.unlock()
            guard !mine.isEmpty else { return }
            var progressed = false
            for merged in mergePlayReports(mine) {
                if await uploadPlayReport(merged, uin: uin) {
                    progressed = true
                }
            }
            // Nothing moved (offline / QQ refusing): keep the
            // entries for the next trigger instead of spinning.
            if !progressed { return }
        }
    }

    /// One merged song: count stage and duration stage are
    /// independent — a count failure (read-back refused, write
    /// rejected, verify mismatch) must not block the duration
    /// stage, and vice versa. Each succeeded stage is persisted
    /// before the next is attempted; entries drop only when
    /// both stages are done. Returns whether any stage
    /// completed (or the entry was dropped).
    private static func uploadPlayReport(
        _ merged: MergedPlayReport, uin: String
    ) async -> Bool {
        var songID = merged.songID ?? ""
        var audioDurationMS = merged.audioDurationMS
        var singerID = merged.singerID
        var coSinger = merged.coSinger
        if songID.isEmpty || audioDurationMS == nil,
           let full = await songDetail(mid: merged.songMid) {
            if songID.isEmpty { songID = full.extra?["songID"] ?? "" }
            if audioDurationMS == nil {
                audioDurationMS = full.durationMS
            }
            if singerID == nil { singerID = full.extra?["singerID"] }
            if coSinger == nil, !full.artist.isEmpty {
                coSinger = full.artist
            }
        }
        guard !songID.isEmpty else {
            await logFailure(
                "QQ播放上报待重试：拿不到数字songID songmid=\(merged.songMid)")
            return false
        }
        var progressed = false
        var countOK = !merged.countPending
        if merged.countPending {
            countOK = await uploadPlayCount(merged, songID: songID)
            if countOK {
                markPlayReportStage(
                    ids: merged.entryIDs, count: true, songID: songID)
                progressed = true
            }
        }
        var durationOK = !merged.durationPending
        if merged.durationPending {
            durationOK = await reportListeningTime(
                songMid: merged.songMid, songID: songID,
                seconds: merged.seconds,
                audioDurationMS: audioDurationMS,
                vkey: merged.vkey, singerID: singerID,
                coSinger: coSinger)
            if durationOK {
                markPlayReportStage(
                    ids: merged.entryIDs, count: false,
                    songID: songID)
                progressed = true
            }
        }
        if countOK, durationOK {
            playReportLock.lock()
            var entries = loadPlayReportOutbox()
            let done = Set(merged.entryIDs)
            entries.removeAll { done.contains($0.id) }
            savePlayReportOutbox(entries)
            playReportLock.unlock()
            return true
        }
        return progressed
    }

    /// Count stage only: read back, absolute-value write,
    /// read back again to verify. False (retry later) on any
    /// failure; never writes listenCnt over a failed read.
    private static func uploadPlayCount(
        _ merged: MergedPlayReport, songID: String
    ) async -> Bool {
        guard let rows = try? await recentPlayRowsAll() else {
            await logFailure(
                "QQ播放次数上报待重试：回读最近播放失败 songmid=\(merged.songMid)")
            return false
        }
        let current = rows.first {
            $0.ref.trackID == merged.songMid
        }?.plays ?? 0
        let body = playReportBody(
            songMid: merged.songMid, songID: songID,
            listenCnt: current + merged.plays,
            lastTime: merged.lastTime)
        do {
            let data = try await musicu(
                module: "music.musicasset.PlayRecentlyWrite",
                method: "ReportPlayRecentlyInfo", param: body)
            guard musicuCode(data) == 0 else {
                await logFailure(
                    "QQ播放次数上报被拒 songmid=\(merged.songMid) "
                    + "code=\(musicuCode(data).map(String.init) ?? "无")，待重试")
                return false
            }
        } catch {
            await logFailure(
                "QQ播放次数上报失败 songmid=\(merged.songMid)："
                + error.localizedDescription + "，待重试")
            return false
        }
        // code 0 alone is not proof (QQ silently drops
        // writes it dislikes): read back and only mark
        // done when listenCnt actually reached the target.
        let verify = (try? await recentPlayRowsAll())?
            .first { $0.ref.trackID == merged.songMid }?.plays ?? 0
        guard verify >= current + merged.plays else {
            await logFailure(
                "QQ播放次数上报未生效 songmid=\(merged.songMid) "
                + "目标\(current + merged.plays) 回读\(verify)，待重试")
            return false
        }
        await logInfo(
            "QQ播放次数上报成功 songmid=\(merged.songMid) "
            + "listenCnt=\(current + merged.plays)"
            + "（本机新增\(merged.plays)次）")
        return true
    }

    private static func markPlayReportStage(
        ids: [UUID], count: Bool, songID: String
    ) {
        playReportLock.lock()
        defer { playReportLock.unlock() }
        var entries = loadPlayReportOutbox()
        let wanted = Set(ids)
        for index in entries.indices where wanted.contains(entries[index].id) {
            if count { entries[index].countDone = true }
            else { entries[index].durationDone = true }
            if entries[index].songID == nil {
                entries[index].songID = songID
            }
        }
        savePlayReportOutbox(entries)
    }

    /// musicu module code (`req_1.code`); 0 = accepted.
    static func musicuCode(_ data: Data) -> Int? {
        guard let root = try? jsonObject(data) else { return nil }
        return int(dict(root["req_1"]), ["code"])
    }

    /// Recent-play rows for count read-back: throws when QQ
    /// refuses (module code != 0) instead of returning empty,
    /// so callers can tell "no plays yet" from "read failed".
    private static func recentPlayRowsAll() async throws
        -> [(ref: PlatformTrackRef, plays: Int)] {
        let data = try await musicu(
            module: "music.musicasset.PlayRecentlyRead",
            method: "GetPlayRecentlyInfo",
            param: ["requestCnt": 2500, "type": 2,
                    "updateTime": 0, "lastTime": 0])
        guard musicuCode(data) == 0 else {
            throw ClientError.apiCode(musicuCode(data) ?? -1)
        }
        return parseRecentPlayCounts(data)
    }

    // MARK: - Android listening-time report (imusic_tj)
    //
    // The web statistics gateway shape used before
    // (stat.y.qq.com/3g, cmd=1000011) never moved QQ's
    // listening time. The Android client instead posts
    // gzip XML to stat6.y.qq.com/android/fcgi-bin/imusic_tj
    // with a cmd=1 item (time / play_duration_mi / audiotime /
    // timekey / string27), an Android comm block carrying the
    // GetSession uid/sid, and a persistent device identity;
    // the reply is 5 zero bytes + zlib JSON whose code==0 is
    // the only success signal. Interface shape from the public
    // YAQMC/qm-api-rs play-report module, reimplemented.
    // QIMEI is not implemented (QIMEI36 stays empty) — if QQ
    // rejects on that, the logged code will say so and the
    // outbox keeps retrying instead of marking done.

    /// Persistent Android device identity for the report comm.
    /// Generated once and stored, so uid/sid and the stat
    /// gateway see a stable device across launches.
    struct QQAndroidDevice: Equatable {
        var openUDID: String
        var openUDID2: String
        var androidID: String
        var model: String = "Pixel 8"
        var osVersion: String = "14"
    }

    static func qqAndroidDevice(
        defaults: UserDefaults = .standard
    ) -> QQAndroidDevice {
        func persisted(_ key: String, make: () -> String) -> String {
            if let saved = defaults.string(forKey: key),
               !saved.isEmpty {
                return saved
            }
            let value = make()
            defaults.set(value, forKey: key)
            return value
        }
        func hexID(_ length: Int) -> String {
            String(UUID().uuidString
                .replacingOccurrences(of: "-", with: "")
                .lowercased().prefix(length))
        }
        return QQAndroidDevice(
            openUDID: persisted("qqAndroidOpenUDID") { hexID(32) },
            openUDID2: persisted("qqAndroidOpenUDID2") { hexID(32) },
            androidID: persisted("qqAndroidAid") { hexID(16) })
    }

    /// GetSession uid/sid pair for the Android comm.
    struct QQAndroidSession: Equatable {
        var uid: String
        var sid: String
    }

    private static let androidSessionLock = NSLock()

    /// Cached session for this uin (24h), else a fresh
    /// `music.getSession.session/GetSession` with the Android
    /// comm. Nil on failure — the caller still attempts the
    /// report with empty uid/sid and lets the gateway code
    /// decide (success is never assumed).
    static func qqAndroidSession(
        uin: String, authst: String, loginType: String?,
        cookie: String, device: QQAndroidDevice
    ) async -> QQAndroidSession? {
        let defaults = UserDefaults.standard
        androidSessionLock.lock()
        let cachedUin = defaults.string(forKey: "qqAndroidSessionUin")
        let cachedUID = defaults.string(forKey: "qqAndroidSessionUID")
        let cachedSID = defaults.string(forKey: "qqAndroidSessionSID")
        let cachedAt = defaults.integer(forKey: "qqAndroidSessionAt")
        androidSessionLock.unlock()
        let now = Int(Date().timeIntervalSince1970)
        if cachedUin == uin, let cachedUID, !cachedUID.isEmpty,
           let cachedSID, !cachedSID.isEmpty,
           now - cachedAt < 86_400 {
            return QQAndroidSession(uid: cachedUID, sid: cachedSID)
        }
        var comm: [String: Any] = [:]
        for (key, value) in androidComm(
            uin: uin, authst: authst, loginType: loginType,
            device: device, session: nil, optime: now) {
            comm[key] = value
        }
        var request = URLRequest(
            url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.httpBody = try? JSONSerialization.data(
            withJSONObject: [
                "comm": comm,
                "req_0": [
                    "module": "music.getSession.session",
                    "method": "GetSession",
                    "param": ["uid": "", "vkey": 0, "caller": 0],
                ],
            ])
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue(
            "QQMusic 20090008(android \(device.osVersion))",
            forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared
                .data(for: request)
            let http = (response as? HTTPURLResponse)?
                .statusCode ?? -1
            guard (200..<300).contains(http),
                  let session = parseQQAndroidSession(data) else {
                await logFailure(
                    "QQ GetSession 失败：HTTP \(http)，"
                    + "时长上报将以空 uid/sid 尝试")
                return nil
            }
            androidSessionLock.lock()
            defaults.set(uin, forKey: "qqAndroidSessionUin")
            defaults.set(session.uid, forKey: "qqAndroidSessionUID")
            defaults.set(session.sid, forKey: "qqAndroidSessionSID")
            defaults.set(now, forKey: "qqAndroidSessionAt")
            androidSessionLock.unlock()
            await logInfo("QQ GetSession 成功，uid/sid 已缓存")
            return session
        } catch {
            await logFailure(
                "QQ GetSession 失败：\(error.localizedDescription)，"
                + "时长上报将以空 uid/sid 尝试")
            return nil
        }
    }

    /// `req_0.data.session.{uid,sid}` (req_1/root tolerated).
    static func parseQQAndroidSession(
        _ data: Data
    ) -> QQAndroidSession? {
        guard let root = try? jsonObject(data) else { return nil }
        for box in [dict(root["req_0"]), dict(root["req_1"]), root] {
            let session = dict(dict(box["data"])["session"])
            if let uid = string(session, ["uid"]),
               let sid = string(session, ["sid"]) {
                return QQAndroidSession(uid: uid, sid: sid)
            }
        }
        return nil
    }

    /// Android comm as ordered pairs (XML root element order
    /// follows it). All values are strings, as the Android
    /// client sends them. uid/sid keys appear only with a
    /// session, matching GetSession's own comm.
    static func androidComm(
        uin: String, authst: String, loginType: String?,
        device: QQAndroidDevice, session: QQAndroidSession?,
        optime: Int
    ) -> [(String, String)] {
        var comm: [(String, String)] = [
            ("ct", "11"), ("cv", "20090008"), ("v", "20090008"),
            ("chid", "10003505"), ("qq", uin), ("authst", authst),
            ("tmeAppID", "qqmusic"),
            ("tmeLoginType", loginType ?? "2"),
            ("traceid", "10002_\(uin)_\(optime)"),
            ("QIMEI36", ""),
            ("OpenUDID", device.openUDID),
            ("udid", device.openUDID),
        ]
        if let session { comm.append(("uid", session.uid)) }
        comm.append(("OpenUDID2", device.openUDID2))
        if let session { comm.append(("sid", session.sid)) }
        comm.append(("aid", device.androidID))
        comm.append(("os_ver", device.osVersion))
        comm.append(("phonetype", device.model))
        return comm
    }

    /// `timekey` checksum: uppercase MD5 of
    /// optime + playedSeconds + uin + salt (Android client
    /// salt, public in qm-api-rs).
    static func qqTimekey(optime: Int, seconds: Int,
                          uin: String) -> String {
        let raw = "\(optime)\(seconds)\(uin)gk2$Lh-&l4#!4iow"
        return Insecure.MD5.hash(data: Data(raw.utf8))
            .map { String(format: "%02X", $0) }.joined()
    }

    /// Listening-time upload (Android imusic_tj). True only
    /// when the gateway answers HTTP 2xx AND its decoded
    /// business code is 0; anything else stays in the outbox.
    @discardableResult
    static func reportListeningTime(
        songMid: String, songID: String, seconds: Int,
        audioDurationMS: Int? = nil, vkey: String? = nil,
        singerID: String? = nil, coSinger: String? = nil
    ) async -> Bool {
        guard let uin = PlatformAccountStore.storedQQUin,
              let cookie = PlatformAccountStore.storedQQCookie
        else { return false }
        guard (1...86_400).contains(seconds),
              let songIDValue = Int(songID), songIDValue > 0 else {
            await logFailure(
                "QQ听歌时长上报跳过：参数无效 songid=\(songID) 秒数=\(seconds)")
            return false
        }
        let fields = PlatformAccountStore.cookieFields(cookie)
        let authst = fields["qm_keyst"] ?? fields["qqmusic_key"] ?? ""
        let loginType = fields["tmeLoginType"] ?? fields["login_type"]
        let device = qqAndroidDevice()
        let session = await qqAndroidSession(
            uin: uin, authst: authst, loginType: loginType,
            cookie: cookie, device: device)
        let optime = Int(Date().timeIntervalSince1970)
        let resolvedVkey = vkey ?? cachedVkey(songMid: songMid) ?? ""
        let xml = listeningTimeXML(
            uin: uin, authst: authst, loginType: loginType,
            songID: songID, seconds: seconds,
            audioDurationMS: audioDurationMS ?? seconds * 1000,
            vkey: resolvedVkey, singerID: singerID ?? "0",
            coSinger: coSinger ?? "", optime: optime,
            session: session, device: device)
        guard let gz = gzip(Data(xml.utf8)),
              let url = URL(string:
                "https://stat6.y.qq.com/android/fcgi-bin/imusic_tj")
        else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = gz
        request.timeoutInterval = 10
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
        request.setValue("application/octet-stream",
                         forHTTPHeaderField: "Content-Type")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(
            "QQMusic 20090008(android \(device.osVersion))",
            forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared
                .data(for: request)
            let http = (response as? HTTPURLResponse)?
                .statusCode ?? -1
            let decoded = parseImusicTjResponse(data)
            let ok = (200..<300).contains(http)
                && decoded?.code == 0
            await logInfo(
                "QQ听歌时长上报 imusic_tj：HTTP \(http)，"
                + "code=\(decoded.map { String($0.code) } ?? "解码失败")"
                + (decoded?.msg.isEmpty == false
                   ? " msg=\(decoded!.msg)" : "")
                + "，秒数 \(seconds)，songid=\(songID)，"
                + "authst有=\(!authst.isEmpty)，"
                + "uid/sid有=\(session != nil)，"
                + "vkey有=\(!resolvedVkey.isEmpty)，"
                + (ok ? "已确认" : "未确认，待重试"))
            return ok
        } catch {
            await logFailure(
                "QQ听歌时长上报失败：\(error.localizedDescription)，待重试")
            return false
        }
    }

    /// Pure XML builder (testable): Android comm elements +
    /// cid 228 + one cmd=1 item.
    static func listeningTimeXML(
        uin: String, authst: String, loginType: String?,
        songID: String, seconds: Int, audioDurationMS: Int,
        vkey: String, singerID: String, coSinger: String,
        optime: Int, session: QQAndroidSession?,
        device: QQAndroidDevice
    ) -> String {
        func escAttr(_ v: String) -> String {
            v.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
             .replacingOccurrences(of: "\"", with: "&quot;")
             .replacingOccurrences(of: "'", with: "&apos;")
             .replacingOccurrences(of: "\n", with: "")
             .replacingOccurrences(of: "\r", with: "")
        }
        func escText(_ v: String) -> String {
            v.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
        }
        // string27: base64 scene JSON (foreground, screen on,
        // play page ~40% of the play), Android client shape.
        let scene = "{\"screen_on\":1,\"app_in\":1,"
            + "\"app_time\":\(seconds),"
            + "\"playpage_time\":\(seconds * 2 / 5)}"
        let sceneB64 = Data(scene.utf8).base64EncodedString()
        let attrs: [(String, String)] = [
            ("cmd", "1"), ("optime", String(optime)),
            ("nettype", "1030"), ("QQ", uin),
            ("uid", session?.uid ?? ""),
            ("os", device.osVersion), ("model", device.model),
            ("version", "20.9.0.8"), ("songtype", "0"),
            ("playtype", "5"), ("from", "8,"),
            ("openstore", "0"), ("crytype", "2"),
            ("paytype", "1"), ("hijackflag", "1001"),
            ("desktoplyric", "0"), ("playdevice", "0"),
            ("playlist_mode", "0"), ("outdev", "0"),
            ("url", "16"), ("playmode", "1"),
            ("repeat_times", "-1"), ("string25", "free"),
            ("string26", "n"), ("string29", "0"),
            ("supersound", "5"), ("cdn", ""), ("cdnip", ""),
            ("hasFirstBuffer", "3"), ("filetype", "4"),
            ("err", "0"), ("time2", "161"),
            ("issoftdecode", "1"), ("component_type", "-1"),
            ("wait_time", "325"), ("player_retry", "0"),
            ("audiotime", String(audioDurationMS)),
            ("timekey", qqTimekey(optime: optime,
                                  seconds: seconds, uin: uin)),
            ("co_singer", coSinger), ("vkey", vkey),
            ("time", String(seconds)),
            ("play_duration_mi", String(seconds * 1000)),
            ("errcode", ""), ("play_speed", "1.0"),
            ("vip_level", "69632"), ("audio_effect", "0:0"),
            ("string27", sceneB64), ("songid", songID),
            ("singerid", singerID), ("fversion", "0"),
            ("buildver", "1"),
        ]
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\r\n<root>\r\n"
        // XML root always carries uid/sid elements (empty when
        // GetSession failed), unlike the GetSession comm.
        let comm = androidComm(
            uin: uin, authst: authst, loginType: loginType,
            device: device,
            session: session ?? QQAndroidSession(uid: "", sid: ""),
            optime: optime)
        for (key, value) in comm {
            xml += "    <\(key)>\(escText(value))</\(key)>\r\n"
        }
        xml += "    <cid>228</cid>\r\n    <item"
        for (key, value) in attrs {
            xml += " \(key)=\"\(escAttr(value))\""
        }
        xml += "/>\r\n</root>"
        return xml
    }

    /// Decoded imusic_tj business reply.
    struct ImusicTjResponse: Equatable {
        var code: Int
        var msg: String
    }

    /// Reply shape: 5 zero bytes + zlib JSON (plain JSON also
    /// accepted). Nil on any other encoding or bad JSON, so a
    /// garbled reply never counts as success.
    static func parseImusicTjResponse(
        _ data: Data
    ) -> ImusicTjResponse? {
        let payload: Data
        if data.first == UInt8(ascii: "{") {
            payload = data
        } else if data.count > 5,
                  data.prefix(5).allSatisfy({ $0 == 0 }) {
            guard let inflated = inflateZlib(Data(data.dropFirst(5)))
            else { return nil }
            payload = inflated
        } else {
            return nil
        }
        guard let root = try? jsonObject(payload),
              let code = int(root, ["code"]) else { return nil }
        return ImusicTjResponse(
            code: code, msg: string(root, ["msg", "errmsg"]) ?? "")
    }

    /// zlib (RFC 1950) inflate capped at 64 KiB. Apple's
    /// COMPRESSION_ZLIB is raw DEFLATE, so the 2-byte zlib
    /// header and 4-byte Adler trailer are stripped first
    /// (a payload without a valid zlib header is tried raw).
    static func inflateZlib(_ data: Data) -> Data? {
        var raw = data
        if data.count > 6 {
            let cmf = data[data.startIndex]
            let flg = data[data.index(after: data.startIndex)]
            if cmf & 0x0F == 8,
               (Int(cmf) << 8 | Int(flg)) % 31 == 0 {
                raw = Data(data.dropFirst(2).dropLast(4))
            }
        }
        guard !raw.isEmpty else { return nil }
        var dst = [UInt8](repeating: 0, count: 64 * 1024)
        let written = raw.withUnsafeBytes { src -> Int in
            guard let base = src.baseAddress else { return 0 }
            return compression_decode_buffer(
                &dst, dst.count,
                base.assumingMemoryBound(to: UInt8.self),
                raw.count, nil, COMPRESSION_ZLIB)
        }
        guard written > 0 else { return nil }
        return Data(dst.prefix(written))
    }

    /// Minimal gzip wrapper over raw DEFLATE (Compression).
    /// COMPRESSION_ZLIB emits raw DEFLATE (no zlib wrapper),
    /// so the output goes between the gzip header and the
    /// CRC/size trailer untouched — the previous version
    /// stripped 2+4 bytes off it, corrupting every body.
    static func gzip(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        var dst = [UInt8](
            repeating: 0, count: data.count + data.count / 10 + 64)
        let written = data.withUnsafeBytes { src -> Int in
            guard let base = src.baseAddress else { return 0 }
            return compression_encode_buffer(
                &dst, dst.count,
                base.assumingMemoryBound(to: UInt8.self),
                data.count, nil, COMPRESSION_ZLIB)
        }
        guard written > 0 else { return nil }
        var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255])
        out.append(contentsOf: dst.prefix(written))
        var crc = crc32(data)
        var size = UInt32(truncatingIfNeeded: data.count)
        withUnsafeBytes(of: &crc) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &size) { out.append(contentsOf: $0) }
        return out
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc >> 1)
                    ^ (0xEDB8_8320 & (0 &- (crc & 1)))
            }
        }
        return ~crc
    }

    /// Pure param builder (testable) for ReportPlayRecentlyInfo.
    static func playReportBody(songMid: String, songID: String,
                               listenCnt: Int,
                               lastTime: Int) -> [String: Any] {
        ["data": [[
            "id": songID,
            "type": 2,
            "lastTime": lastTime,
            "listenCnt": max(1, listenCnt),
            "auxillaryID": songMid,
        ]]]
    }

    // MARK: - Transport

    private static func fetch(_ url: URL) async throws -> Data {
        try await fetch(URLRequest(url: url))
    }

    private static func fetch(_ request: URLRequest) async throws -> Data {
        var request = request
        request.timeoutInterval = 10 // Beta9: fail faster on a hung platform request
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent")
        if let cookie = PlatformAccountStore.storedQQCookie {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw ClientError.httpStatus(http.statusCode)
            }
            return data
        } catch {
            await MainActor.run {
                RunLogStore.shared.log(
                    "QQ音乐请求失败（\(request.url?.path ?? "?")）：\(error.localizedDescription)",
                    level: .warning, category: "qqmusic")
            }
            throw error
        }
    }

    // MARK: - Pure parsers (testable)

    private static func jsonObject(_ data: Data) throws -> [String: Any] {
        // Some QQ endpoints wrap JSON in a callback despite format=json.
        var text = String(data: data, encoding: .utf8) ?? ""
        if let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}") {
            text = String(text[open...close])
        }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
              let dict = object as? [String: Any] else {
            throw ClientError.badResponse
        }
        return dict
    }

    private static func dict(_ value: Any?) -> [String: Any] {
        value as? [String: Any] ?? [:]
    }

    private static func array(_ value: Any?) -> [[String: Any]] {
        (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    private static func string(_ dict: [String: Any], _ keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty { return value }
            if let value = dict[key] as? NSNumber { return value.stringValue }
        }
        return nil
    }

    private static func int(_ dict: [String: Any], _ keys: [String]) -> Int? {
        for key in keys {
            if let value = dict[key] as? NSNumber { return value.intValue }
            if let value = dict[key] as? String { return Int(value) }
        }
        return nil
    }

    /// One QQ song object in either endpoint generation.
    static func trackRef(from song: [String: Any]) -> PlatformTrackRef? {
        guard let mid = string(song, ["mid", "songmid"]) else { return nil }
        let singers = array(song["singer"]).compactMap { string($0, ["name"]) }
        let album = dict(song["album"])
        let albumMid = string(album, ["pmid", "mid"])
            ?? string(song, ["albummid"])
        let file = dict(song["file"])
        var extra: [String: String] = [:]
        if let songID = string(song, ["id", "songid"]) { extra["songID"] = songID }
        if let mediaMid = string(file, ["media_mid"]) ?? string(song, ["strMediaMid"]) {
            extra["mediaMid"] = mediaMid
        }
        if let singerID = array(song["singer"]).first
            .flatMap({ string($0, ["id", "singerid"]) }) {
            extra["singerID"] = singerID
        }
        // Beta26: long-press 查看专辑/查看歌手/复制链接.
        if let albumMid { extra["albumID"] = albumMid }
        let singerMids = array(song["singer"]).compactMap {
            string($0, ["mid", "singermid", "singerMID"])
        }
        if !singerMids.isEmpty {
            extra["artistIDs"] = singerMids.joined(separator: ",")
        }
        extra["shareURL"] =
            "https://y.qq.com/n/ryqq_v2/songDetail/\(mid)"
        return PlatformTrackRef(
            platformID: platformID,
            trackID: mid,
            title: string(song, ["name", "songname", "title"]) ?? "",
            artist: singers.joined(separator: " / "),
            album: string(album, ["name"]) ?? string(song, ["albumname"]),
            durationMS: int(song, ["interval"]).map { $0 * 1000 },
            coverURL: albumMid.map {
                "https://y.gtimg.cn/music/photo_new/T002R300x300M000\($0).jpg"
            },
            extra: extra.isEmpty ? nil : extra)
    }

    static func parseSearchSongs(_ data: Data) throws -> PlatformSearchResult {
        let root = try jsonObject(data)
        let song = dict(dict(root["data"])["song"])
        let tracks = array(song["list"]).compactMap(trackRef(from:))
        let total = int(song, ["totalnum"]) ?? tracks.count
        return PlatformSearchResult(tracks: tracks, hasMore: tracks.count < total)
    }

    static func parseSearchPlaylists(_ data: Data) throws -> [PlatformPlaylistRef] {
        let root = try jsonObject(data)
        return array(dict(root["data"])["list"]).compactMap { item in
            guard let id = string(item, ["dissid", "tid", "id"]) else { return nil }
            return PlatformPlaylistRef(
                platformID: platformID,
                playlistID: id,
                title: string(item, ["dissname", "name", "title"]) ?? "",
                coverURL: string(item, ["imgurl", "picurl", "cover"]),
                trackCount: int(item, ["song_count", "songnum"]))
        }
    }

    /// musicu desktop search: `req_1.data.body.song.list` /
    /// `songlist.list`, song objects in the same shape trackRef
    /// already reads. A non-zero module code is an explicit error.
    static func parseMusicuSearch(_ data: Data) throws -> PlatformSearchResult {
        let root = try jsonObject(data)
        let req = dict(root["req_1"])
        if let code = int(req, ["code"]), code != 0 {
            throw ClientError.apiCode(code)
        }
        let body = dict(dict(req["data"])["body"])
        let tracks = array(dict(body["song"])["list"])
            .compactMap(trackRef(from:))
        let albums = array(dict(body["album"])["list"])
            .compactMap { item -> PlatformPlaylistRef? in
                guard let mid = string(item, ["albumMID", "albumMid", "mid"])
                else { return nil }
                return PlatformPlaylistRef(
                    platformID: platformID,
                    playlistID: "album:\(mid)",
                    title: string(item, ["albumName", "name", "title"]) ?? "",
                    coverURL: string(item, ["albumPic", "pic"]).map {
                        $0.replacingOccurrences(of: "http://", with: "https://")
                    } ?? "https://y.gtimg.cn/music/photo_new/"
                        + "T002R300x300M000\(mid).jpg",
                    trackCount: int(item, ["song_count", "songnum"]))
            }
        // Verified live 2026-12-25: search_type 1 singer rows carry
        // singerMID/singerName/singerPic/songNum/albumNum.
        let artists = array(dict(body["singer"])["list"])
            .compactMap { item -> PlatformArtistRef? in
                guard let mid = string(item, ["singerMID", "singerMid", "mid"])
                else { return nil }
                return PlatformArtistRef(
                    platformID: platformID, artistID: mid,
                    name: string(item, ["singerName", "name"]) ?? "",
                    avatarURL: string(item, ["singerPic", "pic"]).map {
                        $0.replacingOccurrences(of: "http://", with: "https://")
                    } ?? "https://y.gtimg.cn/music/photo_new/"
                        + "T001R300x300M000\(mid).jpg",
                    trackCount: int(item, ["songNum", "song_num"]),
                    albumCount: int(item, ["albumNum", "album_num"]))
            }
        let playlists = array(dict(body["songlist"])["list"])
            .compactMap { item -> PlatformPlaylistRef? in
                guard let id = string(item, ["dissid", "tid", "id"])
                else { return nil }
                return PlatformPlaylistRef(
                    platformID: platformID, playlistID: id,
                    title: string(item, ["dissname", "name", "title"]) ?? "",
                    coverURL: string(item, ["imgurl", "picurl", "cover"]),
                    trackCount: int(item, ["song_count", "songnum"]))
            }
        let meta = dict(dict(req["data"])["meta"])
        let total = int(meta, ["sum"]) ?? tracks.count
        return PlatformSearchResult(
            tracks: tracks, playlists: playlists,
            artists: artists, albums: albums,
            hasMore: tracks.count < total)
    }

    static func musicuSearchFilter(_ data: Data) -> Int? {
        guard let root = try? jsonObject(data) else { return nil }
        return int(dict(dict(dict(root["req_1"])["data"])["meta"]),
                   ["is_filter"])
    }

    /// smartbox fallback: `data.song.itemlist` rows carry
    /// mid/name/singer only — no album or duration, left nil
    /// rather than invented.
    static func parseSmartboxSearch(_ data: Data) throws -> PlatformSearchResult {
        let root = try jsonObject(data)
        if let code = int(root, ["code"]), code != 0 {
            throw ClientError.apiCode(code)
        }
        let tracks = array(dict(dict(root["data"])["song"])["itemlist"])
            .compactMap { item -> PlatformTrackRef? in
                guard let mid = string(item, ["mid"]) else { return nil }
                var extra: [String: String] = [:]
                if let songID = string(item, ["id", "docid"]) {
                    extra["songID"] = songID
                }
                return PlatformTrackRef(
                    platformID: platformID, trackID: mid,
                    title: string(item, ["name"]) ?? "",
                    artist: string(item, ["singer"]) ?? "",
                    album: nil, durationMS: nil, coverURL: nil,
                    extra: extra.isEmpty ? nil : extra)
            }
        let albums = array(dict(dict(root["data"])["album"])["itemlist"])
            .compactMap { item -> PlatformPlaylistRef? in
                guard let mid = string(item, ["mid"]) else { return nil }
                return PlatformPlaylistRef(
                    platformID: platformID,
                    playlistID: "album:\(mid)",
                    title: string(item, ["name"]) ?? "",
                    coverURL: string(item, ["pic"]).map {
                        $0.replacingOccurrences(
                            of: "http://", with: "https://")
                    },
                    trackCount: nil)
            }
        return PlatformSearchResult(tracks: tracks, albums: albums)
    }

    /// Full song object via musicu song detail; nil on any failure.
    static func songDetail(mid: String) async -> PlatformTrackRef? {
        var request = URLRequest(
            url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!)
        request.httpMethod = "POST"
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "comm": musicuComm(),
            "req_1": [
                "module": "music.pf_song_detail_svr",
                "method": "get_song_detail_yqq",
                "param": ["song_mid": mid],
            ],
        ])
        guard let data = try? await fetch(request) else { return nil }
        return parseSongDetail(data)
    }

    static func parseSongDetail(_ data: Data) -> PlatformTrackRef? {
        guard let root = try? jsonObject(data) else { return nil }
        let info = dict(dict(dict(root["req_1"])["data"])["track_info"])
        return info.isEmpty ? nil : trackRef(from: info)
    }

    /// Fills missing media_mid/album/duration/cover in one
    /// CgiGetTrackInfo batch (verified live 2026-12-24; types
    /// must match mids in length), preserving order; failures
    /// keep the original refs.
    static func enrichedTracks(
        _ tracks: [PlatformTrackRef]) async -> [PlatformTrackRef] {
        let needy = tracks.filter {
            $0.extra?["mediaMid"] == nil || $0.coverURL == nil
        }
        guard !needy.isEmpty else { return tracks }
        var request = URLRequest(
            url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!)
        request.httpMethod = "POST"
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "comm": musicuComm(),
            "req_1": [
                "module": "music.trackInfo.UniformRuleCtrl",
                "method": "CgiGetTrackInfo",
                "param": [
                    "ids": [Int](),
                    "mids": needy.map(\.trackID),
                    "types": Array(repeating: 0, count: needy.count),
                    "scene": 0, "modify_stamp": [Int](),
                    "ctx": 0, "client": 1,
                ],
            ],
        ])
        guard let data = try? await fetch(request),
              let full = parseTrackInfoBatch(data) else { return tracks }
        let byMid = Dictionary(
            full.map { ($0.trackID, $0) },
            uniquingKeysWith: { first, _ in first })
        return tracks.map { track in
            guard var merged = byMid[track.trackID] else { return track }
            if merged.title.isEmpty { merged.title = track.title }
            if merged.artist.isEmpty { merged.artist = track.artist }
            return merged
        }
    }

    static func parseTrackInfoBatch(_ data: Data) -> [PlatformTrackRef]? {
        guard let root = try? jsonObject(data) else { return nil }
        let list = array(dict(dict(root["req_1"])["data"])["tracks"])
        let tracks = list.compactMap(trackRef(from:))
        return tracks.isEmpty ? nil : tracks
    }

    /// Album detail (search album cards, playlistID "album:<mid>").
    static func albumDetail(mid: String) async throws
        -> PlatformPlaylistResult {
        var components = URLComponents(
            string: "https://c.y.qq.com/v8/fcg-bin/fcg_v8_album_info_cp.fcg")!
        components.queryItems = [
            .init(name: "albummid", value: mid),
            .init(name: "format", value: "json"),
            .init(name: "g_tk", value: String(gTK)),
            .init(name: "platform", value: "yqq.json"),
            .init(name: "needNewCode", value: "0"),
        ]
        return try parseAlbumDetail(try await fetch(components.url!),
                                    mid: mid)
    }

    static func parseAlbumDetail(_ data: Data, mid: String) throws
        -> PlatformPlaylistResult {
        let root = try jsonObject(data)
        let album = dict(root["data"])
        guard !album.isEmpty else { throw ClientError.badResponse }
        let tracks = array(album["list"]).compactMap(trackRef(from:))
        return PlatformPlaylistResult(
            playlist: PlatformPlaylistRef(
                platformID: platformID, playlistID: "album:\(mid)",
                title: string(album, ["name"]) ?? "",
                coverURL: "https://y.gtimg.cn/music/photo_new/"
                    + "T002R300x300M000\(mid).jpg",
                trackCount: int(album, ["total_song_num"]) ?? tracks.count),
            tracks: tracks)
    }

    static func parsePlaylistDetail(_ data: Data,
                                    playlistID: String) throws -> PlatformPlaylistResult {
        let root = try jsonObject(data)
        guard let cd = array(root["cdlist"]).first else { throw ClientError.badResponse }
        let tracks = array(cd["songlist"]).compactMap(trackRef(from:))
        let playlist = PlatformPlaylistRef(
            platformID: platformID,
            playlistID: playlistID,
            title: string(cd, ["dissname", "name"]) ?? "",
            coverURL: string(cd, ["logo", "picurl"]),
            trackCount: int(cd, ["songnum"]) ?? tracks.count)
        return PlatformPlaylistResult(playlist: playlist, tracks: tracks)
    }

    static func parseToplists(_ data: Data) throws -> [Toplist] {
        let root = try jsonObject(data)
        return array(dict(root["data"])["topList"]).compactMap { item in
            guard let id = string(item, ["id", "topId"]) else { return nil }
            let preview = array(item["songList"]).prefix(3).map { song in
                let name = string(song, ["songname", "name"]) ?? ""
                let singer = string(song, ["singername", "singer"]) ?? ""
                return singer.isEmpty ? name : "\(name) - \(singer)"
            }
            return Toplist(
                id: id,
                title: string(item, ["topTitle", "title", "name"]) ?? "",
                coverURL: string(item, ["picUrl", "picurl"]),
                preview: preview)
        }
    }

    static func parseToplistDetail(_ data: Data,
                                   toplistID: String) throws -> PlatformPlaylistResult {
        let root = try jsonObject(data)
        let tracks = array(root["songlist"]).compactMap { entry -> PlatformTrackRef? in
            trackRef(from: dict(entry["data"]).isEmpty ? entry : dict(entry["data"]))
        }
        let topinfo = dict(root["topinfo"])
        let playlist = PlatformPlaylistRef(
            platformID: platformID,
            playlistID: "top:\(toplistID)",
            title: string(topinfo, ["ListName", "name"]) ?? "",
            coverURL: string(topinfo, ["pic_v12", "picUrl"]),
            trackCount: tracks.count)
        return PlatformPlaylistResult(playlist: playlist, tracks: tracks)
    }

    static func parseVkey(_ data: Data) throws -> URL {
        let root = try jsonObject(data)
        let req = dict(root["req_1"])
        let payload = dict(req["data"])
        let sip = (payload["sip"] as? [Any])?.compactMap { $0 as? String } ?? []
        let infos = array(payload["midurlinfo"])
        guard let purl = infos.first.flatMap({ string($0, ["purl"]) }),
              let host = sip.first else {
            // Surface why purl is empty: module code + per-song
            // result (e.g. 104003 = no permission/VIP) in the log.
            let code = int(req, ["code"]) ?? int(root, ["code"]) ?? -1
            let result = infos.first.flatMap { int($0, ["result"]) } ?? -1
            throw ClientError.apiCode(code != 0 ? code : result)
        }
        let joined = host + purl
        guard let url = URL(string: joined.replacingOccurrences(
            of: "http://", with: "https://")) else {
            throw ClientError.noPlayableURL
        }
        return url
    }

    static func parseLyrics(_ data: Data) throws -> PlatformLyricsResult {
        let root = try jsonObject(data)
        func decode(_ value: String?) -> String? {
            guard let value, !value.isEmpty else { return nil }
            if value.contains("[") { return value }
            // nobase64 is sometimes ignored; fall back to base64.
            if let decoded = Data(base64Encoded: value),
               let text = String(data: decoded, encoding: .utf8) {
                return text
            }
            return value
        }
        guard let lyric = decode(root["lyric"] as? String) else {
            throw ClientError.badResponse
        }
        return PlatformLyricsResult(
            lyric: lyric, translation: decode(root["trans"] as? String))
    }

    /// Profile-homepage payload semantics (jsososo/QQMusicApi
    /// routes/user.js `/detail`; Coda qqmusic.md): `data.mymusic`
    /// holds the system lists （我喜欢 first), `data.mydiss.list`
    /// the playlists the user CREATED. Collected playlists live
    /// on a different endpoint (`fcg_get_profile_order_asset`)
    /// and never appear here.
    ///
    /// Beta17 root cause of「创建区只有我喜欢」: Beta16 still
    /// demoted a `mydiss` row when an "explicit creator uin"
    /// disagreed with the account — but the creator fields QQ
    /// sends are encrypted (`encrypt_uin` / `hostuin`), and the
    /// old `numericUin` extracted the digits out of that
    /// alphanumeric string, producing a number that never
    /// equals the account uin. Every created playlist
    /// (Kite/凛江劍起雪…) was demoted to `subscribed` again.
    /// The homepage is already queried with `userid=<own uin>`,
    /// so `mydiss` rows are created unconditionally; creator
    /// fields are only recorded (names, never values) in the
    /// classification basis for the run log.
    static func parseUserPlaylists(_ data: Data,
                                   ownUin: String? = nil) throws -> UserPlaylists {
        let root = try jsonObject(data)
        let payload = dict(root["data"])
        guard !payload.isEmpty else {
            // Signed-out / fallback-only cookies answer code 1000
            // with empty data; surface the code instead of a
            // generic failure so the log says why.
            if let code = int(root, ["code"]), code != 0 {
                throw ClientError.apiCode(code)
            }
            throw ClientError.badResponse
        }
        func row(_ item: [String: Any]) -> PlatformPlaylistRef? {
            guard let id = string(item, ["dissid", "diss_id", "tid",
                                         "id"]),
                  id != "0" else { return nil }
            return PlatformPlaylistRef(
                platformID: platformID,
                playlistID: id,
                title: string(item, ["dissname", "dirName", "title",
                                     "name"]) ?? "",
                coverURL: string(item, ["picurl", "imgurl", "cover",
                                        "logo"]),
                trackCount: int(item, ["songnum", "song_num",
                                       "song_count", "num0"]))
        }
        /// Only a purely numeric value (optional `o` prefix) is
        /// comparable with the account uin. An encrypted uin is
        /// alphanumeric — extracting its digits (the Beta16
        /// bug) invents a number that matches nobody.
        func numericUin(_ value: String?) -> String? {
            guard var value else { return nil }
            value = value.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("o") { value.removeFirst() }
            guard !value.isEmpty, value.allSatisfy(\.isNumber)
            else { return nil }
            let trimmed = value.drop(while: { $0 == "0" })
            return trimmed.isEmpty ? "0" : String(trimmed)
        }
        let own = numericUin(ownUin)
        let creatorBlock = dict(payload["creator"])
        let profileCreatorUin = numericUin(
            string(creatorBlock, ["uin", "hostuin", "host_uin"]))
        let creatorFields = creatorBlock.keys.sorted()
            .joined(separator: ",")

        // Tolerant list locations: mymusic/mydiss have shipped
        // as bare arrays and as {list:[…]} dicts across
        // endpoint generations.
        func rows(_ value: Any?) -> [[String: Any]] {
            let direct = array(value)
            if !direct.isEmpty { return direct }
            let box = dict(value)
            for key in ["list", "v_list", "v_playlist"] {
                let nested = array(box[key])
                if !nested.isEmpty { return nested }
            }
            return []
        }
        let mymusicRows = rows(payload["mymusic"])
        let mydissRows = rows(payload["mydiss"])
        let mydissBox = dict(payload["mydiss"])
        let mydissNum = int(mydissBox, ["num", "total", "count"])

        var created: [PlatformPlaylistRef] = []
        var subscribed: [PlatformPlaylistRef] = []
        var basis: [String] = [
            "主页回包：data字段["
            + payload.keys.sorted().joined(separator: ",")
            + "]，mymusic \(mymusicRows.count)条，"
            + "mydiss \(mydissRows.count)条"
            + (mydissNum.map { "（num=\($0)）" } ?? "")
            + "，creator字段[\(creatorFields)]，"
            + "主页creator纯数字uin"
            + (profileCreatorUin == nil ? "无（加密或缺失）"
               : profileCreatorUin == own ? "=本人" : "≠本人")
            + "，本人uin纯数字=\(own != nil)",
        ]
        func add(_ ref: PlatformPlaylistRef, toCreated: Bool, _ why: String) {
            let bucket = toCreated ? "创建" : "收藏"
            if created.contains(where: { $0.playlistID == ref.playlistID })
                || subscribed.contains(where: {
                    $0.playlistID == ref.playlistID
                }) {
                basis.append("「\(ref.title)」(id=\(ref.playlistID))"
                             + "→重复合并：\(why)")
                return
            }
            if toCreated { created.append(ref) } else { subscribed.append(ref) }
            basis.append("「\(ref.title)」(id=\(ref.playlistID))"
                         + "→\(bucket)：\(why)")
        }
        for item in mymusicRows {
            guard let ref = row(item) else {
                basis.append("mymusic条目无可用id，跳过（字段:"
                             + item.keys.sorted()
                                 .joined(separator: ",") + "）")
                continue
            }
            add(ref, toCreated: true, "mymusic系统列表")
        }
        for item in mydissRows {
            guard let ref = row(item) else {
                basis.append("mydiss条目无可用id，跳过（字段:"
                             + item.keys.sorted()
                                 .joined(separator: ",") + "）")
                continue
            }
            let fields = item.keys.sorted().joined(separator: ",")
            add(ref, toCreated: true,
                "mydiss.list自建列表（主页已按本人userid查询，"
                + "creator字段不作降级依据；字段:\(fields)）")
        }
        return UserPlaylists(created: created, subscribed: subscribed,
                             classificationBasis: basis)
    }

    /// Tolerant profile parser over either payload generation
    /// (musicu `GetLoginUserInfo` or profile-homepage `creator`).
    /// Nickname/avatar come from the first profile-shaped dict.
    /// Membership is always nil here (see below).
    static func parseAccountProfile(
        _ data: Data, uin: String
    ) -> PlatformAccountInfo? {
        guard let root = try? jsonObject(data) else { return nil }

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

        let nicknameKeys = ["nick", "nickname", "name", "user_name"]
        let avatarKeys = ["headpic", "headurl", "head_url", "avatar",
                          "avatarurl", "avatar_url", "picurl"]
        var nickname: String?
        var avatar: String?
        for dict in dicts {
            if nickname == nil {
                nickname = string(dict, nicknameKeys)
            }
            if avatar == nil {
                avatar = string(dict, avatarKeys)
            }
            if nickname != nil, avatar != nil { break }
        }

        // Membership is NOT read here: the profile payloads do
        // not carry the real 绿钻/SVIP flags, and the spellings
        // guessed before never matched on device (always nil).
        // accountProfile() merges it from vip_login_base.
        return PlatformAccountInfo(
            platformID: platformID,
            nickname: nickname ?? String(localized: "QQ音乐账号"),
            avatarURL: avatar
                ?? "https://q.qlogo.cn/headimg_dl?dst_uin=\(uin)&spec=100",
            membership: nil,
            signature: nil)
    }

    static func parseComments(_ data: Data,
                              pageSize: Int) throws -> PlatformCommentsResult {
        let root = try jsonObject(data)
        let comment = dict(root["comment"])
        let comments = array(comment["commentlist"]).map { item in
            PlatformComment(
                commentID: string(item, ["rootcommentid", "commentid"])
                    ?? UUID().uuidString,
                author: string(item, ["nick", "nickname"]) ?? "",
                avatarURL: string(item, ["avatarurl", "avatar"]),
                content: string(item, ["rootcommentcontent", "content"]) ?? "",
                likedCount: int(item, ["praisenum", "likenum"]) ?? 0,
                timeMS: int(item, ["time"]).map { Int64($0) * 1000 })
        }
        let total = int(comment, ["commenttotal", "total"]) ?? comments.count
        return PlatformCommentsResult(
            comments: comments, total: total,
            hasMore: comments.count >= pageSize)
    }
}
