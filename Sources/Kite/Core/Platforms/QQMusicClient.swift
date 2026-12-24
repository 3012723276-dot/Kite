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

    /// Quality ladder for the vkey `filename` parameter, best first.
    /// `standard` asks for the default (no filename) which QQ serves as
    /// 128k mp3.
    static func vkeyFilenames(mediaMid: String, quality: String) -> [String] {
        let ladder: [(quality: String, file: String)] = [
            ("hires", "RS01\(mediaMid).flac"),
            ("lossless", "F000\(mediaMid).flac"),
            ("exhigh", "M800\(mediaMid).mp3"),
            ("higher", "M500\(mediaMid).mp3"),
            ("standard", "C400\(mediaMid).m4a"),
        ]
        let order = ["standard", "higher", "exhigh", "lossless", "hires"]
        let wanted = order.firstIndex(of: quality) ?? 0
        return ladder.filter { (order.firstIndex(of: $0.quality) ?? 0) <= wanted }
            .map(\.file)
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
        let filenames = vkeyFilenames(mediaMid: mediaMid, quality: quality)
        // Beta9 切歌加速：the quality ladder is requested
        // concurrently and collected in quality order, instead of
        // one serial vkey round trip per rung — when the requested
        // quality is unavailable, the walk down used to cost a full
        // request (up to the 15s timeout) per step before any audio.
        let attempts = (filenames.map { Optional($0) } + [nil]).map { filename in
            Task { () -> Result<URL, Error> in
                do { return .success(try await vkeyURL(songMid: ref.trackID, filename: filename)) }
                catch { return .failure(error) }
            }
        }
        defer { attempts.forEach { $0.cancel() } }
        var reasons: [String] = []
        for (index, attempt) in attempts.enumerated() {
            switch await attempt.value {
            case .success(let url): return url
            case .failure(let error):
                let name = index < filenames.count ? filenames[index] : "默认"
                reasons.append("\(name): \(error.localizedDescription)")
            }
        }
        let fields = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQQCookie ?? "")
        await logFailure(
            "QQ取链失败 songmid=\(ref.trackID) mediaMid=\(mediaMid) "
            + "uin有=\(PlatformAccountStore.storedQQUin != nil) "
            + "authst有=\(fields["qm_keyst"] != nil || fields["qqmusic_key"] != nil) "
            + "cookie名=\(fields.keys.sorted().joined(separator: ",")) "
            + reasons.joined(separator: "；"))
        throw ClientError.noPlayableURL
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
        return try parseVkey(data)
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
    struct UserPlaylists: Equatable {
        var created: [PlatformPlaylistRef] = []
        var subscribed: [PlatformPlaylistRef] = []
        var isEmpty: Bool { created.isEmpty && subscribed.isEmpty }
    }

    /// Pulls the signed-in account's playlists from QQ's profile
    /// homepage endpoint (the same one the y.qq.com profile page
    /// uses); the QR-login cookie rides along via `fetch`. Throws an
    /// explicit error when signed out or when QQ returns nothing
    /// usable — never fabricates playlists.
    static func userPlaylists() async throws -> UserPlaylists {
        guard let uin = PlatformAccountStore.storedQQUin else {
            throw ClientError.badResponse
        }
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
    /// for the account switcher. Tries the musicu login-user-info
    /// module first, then the profile-homepage payload; the parser
    /// is tolerant about field spellings, and a payload with no
    /// usable profile still yields a placeholder account (QQ avatar
    /// by uin) rather than an error — never a fabricated level.
    static func accountProfile() async throws -> PlatformAccountInfo {
        guard let uin = PlatformAccountStore.storedQQUin else {
            throw ClientError.badResponse
        }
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
           let info = parseAccountProfile(data, uin: uin),
           info.nickname != String(localized: "QQ音乐账号") {
            return info
        }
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
        return parseAccountProfile(data, uin: uin)
            ?? PlatformAccountInfo(
                platformID: platformID,
                nickname: String(localized: "QQ音乐账号"),
                avatarURL: "https://q.qlogo.cn/headimg_dl?dst_uin=\(uin)&spec=100",
                membership: nil,
                signature: nil)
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
        let uin = PlatformAccountStore.storedQQUin ?? "0"
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "req_1": ["module": module, "method": method, "param": param],
            "comm": ["uin": Int(uin) ?? 0, "format": "json",
                     "ct": 24, "cv": 0],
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

    /// Play reporting, finish-only: writes the song into the
    /// account's recent plays with listenCnt = current + 1,
    /// plus listening seconds via imusic_tj (below)
    /// (read-back first; public probes suggest absolute-value
    /// semantics, so a constant 1 would pin the count at 1).
    /// This channel carries no duration field — QQ listening
    /// time is a separate Android statistics gateway
    /// (stat6.y.qq.com imusic_tj) bound to the actual stream
    /// vkey, not implemented here; duration therefore still may
    /// not move, counts/recent should. Failures are swallowed.
    static func reportPlayStart(ref: PlatformTrackRef) async {
        // No start write: one finish write per play session.
    }

    static func reportPlayFinish(ref: PlatformTrackRef,
                                 seconds: Int) async {
        guard PlatformAccountStore.storedQQCookie != nil,
              PlatformAccountStore.storedQQUin != nil,
              seconds >= 5,
              let songID = ref.extra?["songID"], !songID.isEmpty
        else { return }
        let current = (try? await recentPlayCounts(period: .all))?
            .first { $0.ref.trackID == ref.trackID }?.plays ?? 0
        let body = playReportBody(songMid: ref.trackID,
                                  songID: songID,
                                  listenCnt: current + 1,
                                  lastTime: Int(Date()
                                      .timeIntervalSince1970))
        _ = try? await musicu(
            module: "music.musicasset.PlayRecentlyWrite",
            method: "ReportPlayRecentlyInfo",
            param: body)
        await reportListeningTime(ref: ref, songID: songID,
                                  seconds: seconds)
    }

    /// Listening-time channel: the web player's statistics
    /// gateway (stat.y.qq.com/3g/fcgi-bin/imusic_tj, verified in
    /// the y.qq.com bundle 2026-12-24) takes gzip-compressed XML:
    /// <root><uid/><cv/><ct/><qq/><cid>228</cid><authst/>
    /// <item optime QQ cmd id songid songmid playtime/></root>.
    /// Recent-play writes carry no duration, so without this the
    /// account's listening time never moves. Result is logged
    /// (HTTP + body prefix) for on-device verification.
    static func reportListeningTime(ref: PlatformTrackRef,
                                    songID: String,
                                    seconds: Int) async {
        guard let uin = PlatformAccountStore.storedQQUin,
              let cookie = PlatformAccountStore.storedQQCookie
        else { return }
        let fields = PlatformAccountStore.cookieFields(cookie)
        let authst = fields["qm_keyst"] ?? fields["qqmusic_key"] ?? ""
        let xml = listeningTimeXML(
            uin: uin, authst: authst, songID: songID,
            songMid: ref.trackID, seconds: seconds,
            optime: Int(Date().timeIntervalSince1970))
        guard let gz = gzip(Data(xml.utf8)),
              let url = URL(string:
                "https://stat.y.qq.com/3g/fcgi-bin/imusic_tj")
        else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = gz
        request.timeoutInterval = 10
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue("https://y.qq.com/",
                         forHTTPHeaderField: "Referer")
        request.setValue("application/octet-stream",
                         forHTTPHeaderField: "Content-Type")
        do {
            let (data, response) = try await URLSession.shared
                .data(for: request)
            let http = (response as? HTTPURLResponse)?
                .statusCode ?? -1
            let prefix = String(data: data.prefix(80),
                                encoding: .utf8) ?? "binary"
            await MainActor.run {
                RunLogStore.shared.log(
                    "QQ听歌时长上报 imusic_tj：HTTP \(http)，"
                    + "秒数 \(seconds)，authst有=\(!authst.isEmpty)，"
                    + "回包 \(prefix)",
                    level: .info, category: "qqmusic")
            }
        } catch {
            await MainActor.run {
                RunLogStore.shared.log(
                    "QQ听歌时长上报失败：\(error.localizedDescription)",
                    level: .warning, category: "qqmusic")
            }
        }
    }

    /// Pure XML builder (testable) for imusic_tj.
    static func listeningTimeXML(uin: String, authst: String,
                                 songID: String, songMid: String,
                                 seconds: Int, optime: Int) -> String {
        func esc(_ v: String) -> String {
            v.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "\"", with: "&quot;")
             .replacingOccurrences(of: "<", with: "&lt;")
        }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
            + "<root><uid></uid><cv>0</cv><ct>24</ct>"
            + "<qq>\(esc(uin))</qq><cid>228</cid>"
            + "<authst>\(esc(authst))</authst>"
            + "<item optime=\"\(optime)\" QQ=\"\(esc(uin))\" "
            + "cmd=\"1000011\" id=\"\(esc(songID))\" "
            + "songid=\"\(esc(songID))\" "
            + "songmid=\"\(esc(songMid))\" "
            + "playtime=\"\(seconds)\" duration=\"\(seconds)\" "
            + "type=\"2\" /></root>"
    }

    /// Minimal gzip wrapper over raw DEFLATE (Compression).
    static func gzip(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        var dst = [UInt8](repeating: 0, count: data.count + 64)
        let written = data.withUnsafeBytes { src -> Int in
            guard let base = src.baseAddress else { return 0 }
            return compression_encode_buffer(
                &dst, dst.count,
                base.assumingMemoryBound(to: UInt8.self),
                data.count, nil, COMPRESSION_ZLIB)
        }
        // COMPRESSION_ZLIB emits a zlib wrapper; strip its
        // 2-byte header and 4-byte Adler trailer for raw DEFLATE.
        guard written > 6 else { return nil }
        var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255])
        out.append(contentsOf: dst[2..<(written - 4)])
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
                    coverURL: "https://y.gtimg.cn/music/photo_new/"
                        + "T002R300x300M000\(mid).jpg",
                    trackCount: int(item, ["song_count", "songnum"]))
            }
        let playlists = albums + array(dict(body["songlist"])["list"])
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
        return PlatformSearchResult(tracks: tracks, playlists: albums)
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

    /// Profile-homepage payload: `data.mymusic` holds the account's
    /// own playlists (liked songs first), `data.mydiss.list` the
    /// collected ones. Field spellings vary by generation, so both
    /// lists go through the same tolerant row parser; a payload with
    /// neither list is an error, not an empty library.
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
        func rows(_ value: Any?) -> [PlatformPlaylistRef] {
            var seen = Set<String>()
            return array(value).compactMap { item -> PlatformPlaylistRef? in
                guard let id = string(item, ["dissid", "tid", "id"]),
                      id != "0", seen.insert(id).inserted else { return nil }
                return PlatformPlaylistRef(
                    platformID: platformID,
                    playlistID: id,
                    title: string(item, ["dissname", "title", "name"]) ?? "",
                    coverURL: string(item, ["picurl", "imgurl", "cover", "logo"]),
                    trackCount: int(item, ["songnum", "song_count", "num0"]))
            }
        }
        // mymusic only carries system lists （我喜欢 etc.); playlists
        // the user created in QQ Music sit in mydiss.list next to
        // collected ones, marked by creator uin == own uin (or
        // ismine). Beta14 labelled them all 收藏， so created
        // playlists never reached Library's 创建区.
        func isMine(_ item: [String: Any]) -> Bool {
            if (int(item, ["ismine", "is_mine", "isMine"]) ?? 0) > 0 { return true }
            guard let ownUin else { return false }
            let creator = dict(item["creator"])
            let candidates = [
                string(item, ["uin", "creator_uin", "owner_uin",
                              "host_uin", "encrypt_uin"]),
                string(creator, ["uin", "id", "encrypt_uin"]),
            ].compactMap { $0 }
            return candidates.contains {
                $0.filter(\.isNumber) == ownUin.filter(\.isNumber)
                    && !$0.filter(\.isNumber).isEmpty
            }
        }
        var created = rows(payload["mymusic"])
        var subscribed: [PlatformPlaylistRef] = []
        for item in array(dict(payload["mydiss"])["list"]) {
            guard let ref = rows([item]).first,
                  !created.contains(where: { $0.playlistID == ref.playlistID }),
                  !subscribed.contains(where: { $0.playlistID == ref.playlistID })
            else { continue }
            if isMine(item) { created.append(ref) } else { subscribed.append(ref) }
        }
        return UserPlaylists(created: created, subscribed: subscribed)
    }

    /// Tolerant profile parser over either payload generation
    /// (musicu `GetLoginUserInfo` or profile-homepage `creator`).
    /// Nickname/avatar come from the first profile-shaped dict;
    /// membership only from explicit vip fields — a generic user
    /// `level` is not a 绿钻 level and is ignored on purpose.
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

        var membership: MembershipBadgeInfo?
        for dict in dicts {
            let svipLevel = int(dict, ["svip_level", "sviplevel"])
            let isSVIP = int(dict, ["is_svip", "issvip", "svip"]) ?? 0
            let greenLevel = int(dict, [
                "green_vip_level", "greenviplevel", "vip_level",
                "viplevel", "green_level",
            ])
            let isGreen = int(dict, [
                "is_green_vip", "isgreenvip", "is_vip", "isvip",
                "green_vip", "greenvip",
            ]) ?? 0
            let isLuxury = int(dict, [
                "is_luxury_vip", "isluxuryvip", "luxury_vip",
                "is_super_vip", "issupervip",
            ]) ?? 0
            if isSVIP > 0 || (svipLevel ?? 0) > 0 {
                membership = MembershipBadgeInfo(
                    kind: .qqSVIP, level: svipLevel)
                break
            }
            if isLuxury > 0 {
                membership = MembershipBadgeInfo(
                    kind: .qqLuxuryGreenDiamond, level: greenLevel)
                break
            }
            if isGreen > 0 || (greenLevel ?? 0) > 0 {
                membership = MembershipBadgeInfo(
                    kind: .qqGreenDiamond, level: greenLevel)
                break
            }
        }

        return PlatformAccountInfo(
            platformID: platformID,
            nickname: nickname ?? String(localized: "QQ音乐账号"),
            avatarURL: avatar
                ?? "https://q.qlogo.cn/headimg_dl?dst_uin=\(uin)&spec=100",
            membership: membership,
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
