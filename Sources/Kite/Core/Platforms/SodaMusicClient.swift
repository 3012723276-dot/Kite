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
        /// Beta33: catalog track resolved preview-only.
        /// Same-name search cannot fix entitlement and its
        /// endpoint currently returns empty, so skip it and
        /// go straight to the gray-source chain.
        case previewOnly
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
            case .previewOnly:
                return String(localized:
                    "汽水音乐只有试听片段，按灰度歌曲处理")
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

    // MARK: - Lyrics (Beta36 原平台)

    /// Lyrics from 汽水音乐 itself. Until Beta36 this client
    /// had no lyric path at all, so `platformLyrics` returned
    /// nil for every Soda track and the player fell through
    /// to the cross-platform fallback, which searched
    /// QQ音乐 by title — device logs literally read
    /// 「歌词来自QQ音乐」 under a Soda song (user
    /// 2026-12-26: 不要从QQ音乐里面取歌词，要从对应的
    /// 软件里提取歌词）. The PC track detail carries the
    /// lyric inline: `GET /luna/pc/track_v2` answers
    /// `lyric.content` (plus `lyric.lang_translations`),
    /// checked 2026-12-26 against public protocol notes
    /// (music-lib Soda lyrics, lyrix soda_music fetcher;
    /// shapes only, reimplemented). Content is Soda's
    /// word-timed format `[startMs,durMs]<offMs,durMs,0>字…`
    /// (or plain LRC on some tracks); `parseLyrics`
    /// converts it to LRC + `yrc`-shaped verbatim so the
    /// karaoke wipe keeps Soda's own per-word timing.
    /// Nil means Soda has no lyric for this track — the
    /// player shows none rather than another platform's.
    static func lyrics(ref: PlatformTrackRef) async
        -> PlatformLyricsResult? {
        let mediaType = ref.extra?["mediaType"] ?? "track"
        func url(_ base: String, _ query: [URLQueryItem]) -> URL? {
            var components = URLComponents(string: base)
            components?.queryItems = query
            return components?.url
        }
        let shapes: [(String, URL?)] = [
            ("pc/track_v2", url(
                "https://api.qishui.com/luna/pc/track_v2",
                pcClientQueryItems() + [
                    .init(name: "track_id", value: ref.trackID),
                    .init(name: "media_type", value: mediaType),
                    .init(name: "queue_type", value: ""),
                ])),
            ("pc/track", url(
                "https://api.qishui.com/luna/track", [
                    .init(name: "aid", value: "386088"),
                    .init(name: "track_id", value: ref.trackID),
                    .init(name: "media_type", value: mediaType),
                    .init(name: "device_platform", value: "web"),
                ])),
            ("pc/track_v2网页身份", url(
                "https://api.qishui.com/luna/pc/track_v2",
                baseQueryItems() + [
                    .init(name: "track_id", value: ref.trackID),
                    .init(name: "media_type", value: mediaType),
                    .init(name: "queue_type", value: ""),
                ])),
        ]
        var reasons: [String] = []
        for (label, shapeURL) in shapes {
            guard let shapeURL else { continue }
            var request = URLRequest(url: shapeURL)
            request.setValue(
                "LunaPC/\(pcClientVersion)(452316191)",
                forHTTPHeaderField: "User-Agent")
            do {
                let data = try await fetch(request,
                                           logsFailure: false)
                if let result = parseLyrics(data) {
                    await logInfo("歌词来自汽水音乐（\(label)）")
                    return result
                }
                reasons.append(
                    "\(label)无歌词（\(data.count)字节，"
                    + "status_code "
                    + "\(statusCode(data).map(String.init) ?? "无")）")
            } catch {
                reasons.append(
                    "\(label): \(error.localizedDescription)")
            }
        }
        await logFailure(
            "汽水音乐歌词获取失败 track=\(ref.trackID)："
            + reasons.joined(separator: "；"))
        return nil
    }

    /// Pure parser for the track-detail lyric payload.
    /// Tolerates the envelope shifting (`lyric` at the root,
    /// under `track`/`data`/`entity`, or a bare string) the
    /// same way the search parser tolerates Luna nesting.
    static func parseLyrics(_ data: Data) -> PlatformLyricsResult? {
        guard let root = try? JSONSerialization.jsonObject(with: data),
              let lyric = findLyricObject(in: root),
              let content = lyric["content"] as? String,
              !content.trimmingCharacters(
                  in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        let converted = convertLyricContent(content)
        guard !converted.lrc.isEmpty
                || !(converted.verbatim ?? "").isEmpty
        else { return nil }
        var translation: String?
        if let translations = lyric["lang_translations"]
            as? [String: Any] {
            // Prefer a Chinese translation; a lone entry is
            // used as-is, several non-Chinese ones are left
            // alone rather than guessing a language.
            let entries: [(key: String, content: String)] =
                translations.compactMap { key, value in
                    if let text = value as? String,
                       !text.isEmpty {
                        return (key, text)
                    }
                    if let dict = value as? [String: Any],
                       let text = dict["content"] as? String,
                       !text.isEmpty {
                        let lang = dict["lang"] as? String ?? key
                        return (lang, text)
                    }
                    return nil
                }
            let chinese = entries.first {
                let key = $0.key.lowercased()
                return key.contains("zh") || key.contains("cn")
                    || key.contains("chinese")
            }
            let chosen = chinese
                ?? (entries.count == 1 ? entries.first : nil)
            if let chosen {
                let text = convertLyricContent(chosen.content).lrc
                translation = text.isEmpty ? nil : text
            }
        }
        return PlatformLyricsResult(
            lyric: converted.lrc, translation: translation,
            verbatim: converted.verbatim)
    }

    private static func findLyricObject(in object: Any)
        -> [String: Any]? {
        if let dict = object as? [String: Any] {
            if let lyric = dict["lyric"] as? [String: Any],
               let content = lyric["content"] as? String,
               !content.isEmpty {
                return lyric
            }
            if let lyric = dict["lyric"] as? String,
               !lyric.isEmpty {
                return ["content": lyric]
            }
            if let content = dict["content"] as? String,
               !content.isEmpty,
               dict["lang_translations"] != nil
                || dict["lang"] != nil {
                return dict
            }
            let preferred = ["track", "data", "result", "entity"]
            let keys = preferred.filter { dict[$0] != nil }
                + dict.keys.filter { !preferred.contains($0) }
                    .sorted()
            for key in keys {
                guard let value = dict[key] else { continue }
                if let found = findLyricObject(in: value) {
                    return found
                }
            }
            return nil
        }
        if let array = object as? [Any] {
            for item in array {
                if let found = findLyricObject(in: item) {
                    return found
                }
            }
        }
        return nil
    }

    /// Soda lyric content → (LRC, verbatim `yrc` or nil).
    /// Line heads are `[startMs,durMs]`; word tags inside a
    /// line are `<offsetMs,durMs,0>字` (KRC-style, offset
    /// from the line start), `<offsetMs>字` markers, or
    /// already-`yrc`-shaped `(startMs,durMs,0)字`. Plain
    /// LRC lines pass through with word tags stripped.
    /// Untimed/metadata lines are dropped.
    static func convertLyricContent(_ content: String)
        -> (lrc: String, verbatim: String?) {
        var lrcLines: [String] = []
        var verbatimLines: [String] = []
        let lineTag = #/^\[(\d+),(\d+)\](.*)$/#
        let lrcTag = #/^\[(\d+):(\d+)(?:[.:]\d+)?\]/#
        for raw in content.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.firstMatch(of: lrcTag) != nil {
                let stripped = stripLyricWordTags(line)
                if !stripped.isEmpty { lrcLines.append(stripped) }
                continue
            }
            guard let head = line.firstMatch(of: lineTag),
                  let startMS = Int(head.output.1),
                  let durationMS = Int(head.output.2)
            else { continue }
            let body = String(head.output.3)
            let words = lyricWords(
                in: body, lineStartMS: startMS,
                lineDurationMS: durationMS)
            let text = words.map(\.text).joined()
                .trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            let minutes = startMS / 60_000
            let seconds = (startMS % 60_000) / 1000
            let centiseconds = (startMS % 1000) / 10
            lrcLines.append(String(
                format: "[%02d:%02d.%02d]%@",
                minutes, seconds, centiseconds, text))
            if words.contains(where: { $0.timed }) {
                let verbatimWords = words.map { word in
                    "(\(word.startMS),\(max(word.durationMS, 1)),0)"
                        + word.text
                }.joined()
                verbatimLines.append(
                    "[\(startMS),\(durationMS)]\(verbatimWords)")
            }
        }
        return (lrcLines.joined(separator: "\n"),
                verbatimLines.isEmpty
                    ? nil
                    : verbatimLines.joined(separator: "\n"))
    }

    private struct LyricWordSegment {
        var text: String
        var startMS: Int
        var durationMS: Int
        var timed: Bool
    }

    private static func lyricWords(
        in body: String, lineStartMS: Int, lineDurationMS: Int
    ) -> [LyricWordSegment] {
        let lineEndMS = lineStartMS + max(lineDurationMS, 0)
        // <off,dur[,x]> / <off> / (start,dur,x)
        let tagPattern =
            #"<(\d+)(?:,(\d+))?(?:,\d+)?>|\((\d+),(\d+),\d+\)"#
        guard let regex = try? NSRegularExpression(
            pattern: tagPattern) else {
            return [LyricWordSegment(
                text: body, startMS: lineStartMS,
                durationMS: lineDurationMS, timed: false)]
        }
        let nsBody = body as NSString
        let matches = regex.matches(
            in: body, range: NSRange(location: 0,
                                     length: nsBody.length))
        guard !matches.isEmpty else {
            return [LyricWordSegment(
                text: body, startMS: lineStartMS,
                durationMS: lineDurationMS, timed: false)]
        }
        var segments: [LyricWordSegment] = []
        func appendSegment(text: String, startMS: Int,
                           durationMS: Int?, timed: Bool) {
            if text.allSatisfy(\.isWhitespace) {
                if let last = segments.indices.last {
                    segments[last].text += text
                }
                return
            }
            segments.append(LyricWordSegment(
                text: text, startMS: startMS,
                durationMS: durationMS ?? 0, timed: timed))
        }
        if let first = matches.first, first.range.location > 0 {
            appendSegment(
                text: nsBody.substring(
                    to: first.range.location),
                startMS: lineStartMS, durationMS: nil,
                timed: false)
        }
        for (index, match) in matches.enumerated() {
            let textStart = match.range.location + match.range.length
            let textEnd = index + 1 < matches.count
                ? matches[index + 1].range.location
                : nsBody.length
            let text = nsBody.substring(
                with: NSRange(location: textStart,
                              length: max(textEnd - textStart, 0)))
            func group(_ number: Int) -> Int? {
                let range = match.range(at: number)
                guard range.location != NSNotFound else {
                    return nil
                }
                return Int(nsBody.substring(with: range))
            }
            let startMS: Int
            var durationMS: Int?
            if let absolute = group(3) {
                // (startMs,durMs,0) — already absolute.
                startMS = absolute
                durationMS = group(4)
            } else if let offset = group(1) {
                // <offsetMs[,durMs]> — KRC-style offset from
                // the line start; an offset that only makes
                // sense as an absolute time is read as one.
                if offset <= lineDurationMS + 5000 {
                    startMS = lineStartMS + offset
                } else if offset >= lineStartMS,
                          offset <= lineEndMS + 5000 {
                    startMS = offset
                } else {
                    startMS = lineStartMS + offset
                }
                durationMS = group(2)
            } else {
                continue
            }
            appendSegment(text: text, startMS: startMS,
                          durationMS: durationMS, timed: true)
        }
        // Fill missing durations from the next word / line end.
        for index in segments.indices
        where segments[index].durationMS <= 0 {
            let next = index + 1 < segments.count
                ? segments[index + 1].startMS : lineEndMS
            segments[index].durationMS =
                max(next - segments[index].startMS, 1)
        }
        if let first = segments.indices.first {
            segments[first].text = String(
                segments[first].text.drop(while: \.isWhitespace))
        }
        if let last = segments.indices.last {
            var trimmed = Substring(segments[last].text)
            while let character = trimmed.last,
                  character.isWhitespace {
                trimmed = trimmed.dropLast()
            }
            segments[last].text = String(trimmed)
        }
        return segments.filter { !$0.text.isEmpty }
    }

    private static func stripLyricWordTags(_ line: String) -> String {
        line.replacingOccurrences(
            of: #"<\d+(?:,\d+){0,2}>|\(\d+,\d+,\d+\)"#,
            with: "", options: .regularExpression)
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
            if case ClientError.previewOnly = error {
                throw error
            }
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

    /// Beta26 full-track order: h5 with the web-login cookie
    /// first (the only channel that can recognise the
    /// account's VIP and hand back the full song — car mget
    /// is risk-gated with no player_info and car search only
    /// previews SVIP tracks, both verified on device
    /// 2026-12-25), then h5 anonymous (free tracks resolve
    /// full anonymously; also escapes a poisoned cookie),
    /// then the car channel. Beta32: a preview is never
    /// returned as playable — preview-only means gray, the
    /// player tries the 查看音源 chain instead of playing
    /// the clip. Every leg logs its outcome, success
    /// included, so the next device log shows exactly
    /// which leg gave what.
    private static func playbackURLOnce(
        ref: PlatformTrackRef
    ) async throws -> URL {
        var reasons: [String] = []
        let mediaType = ref.extra?["mediaType"] ?? "track"
        var previewFallback: URL?
        // Non-track entities (Douyin originals/clips) were
        // only ever resolved through the car channel; keep
        // car first for them, h5 first for catalog tracks.
        if mediaType != "track",
           let car = await carPlaybackURL(
               trackID: ref.trackID, mediaType: mediaType,
               title: ref.title, artist: ref.artist,
               expectedDurationMS: ref.durationMS ?? 0) {
            if !car.isPreview { return car.url }
            previewFallback = car.url
            reasons.append("车机通道只有试听片段")
        }
        // Beta27: PC client identity first for catalog
        // tracks — the PC session from the new scan login is
        // what the official client plays with; h5/car follow.
        if mediaType == "track" {
            let pc = await pcAttempt(ref: ref,
                                     mediaType: mediaType)
            reasons.append(pc.reason)
            if let resolved = pc.url {
                if !pc.isPreview {
                    await logInfo(
                        "汽水整曲取链成功（PC客户端）："
                        + pc.reason)
                    return resolved
                }
                if previewFallback == nil {
                    previewFallback = resolved
                }
            }
        }
        // Beta33 speed: catalog tracks already tried PC.
        // Running h5 track_v2/seo_track x login/anonymous
        // serially (then car) took seconds and every leg
        // answered the same 60s preview on device. One h5
        // leg only: logged-in when a session exists, else
        // anonymous. Non-track entities keep both paths.
        let h5Paths = mediaType == "track"
            ? ["h5/track_v2"] : ["h5/track_v2", "h5/seo_track"]
        for path in h5Paths {
            var components = URLComponents(
                string: "https://api.qishui.com/luna/\(path)")!
            var items = baseQueryItems() + [
                .init(name: "track_id", value: ref.trackID),
                .init(name: "media_type", value: mediaType),
                .init(name: "queue_type", value: ""),
            ]
            if mediaType != "track" {
                items.append(.init(name: "media_id",
                                   value: ref.trackID))
            }
            components.queryItems = items
            guard let url = components.url else { continue }
            let anonymousModes = mediaType == "track"
                ? [PlatformAccountStore.storedQishuiCookie == nil]
                : [false, true]
            for anonymous in anonymousModes {
                let label = "\(path)\(anonymous ? "匿名" : "带网页登录")"
                let attempt = await h5Attempt(
                    url: url, anonymous: anonymous,
                    trackID: ref.trackID,
                    expectedDurationMS: ref.durationMS ?? 0)
                reasons.append("\(label): \(attempt.reason)")
                if let resolved = attempt.url {
                    if !attempt.isPreview {
                        await logInfo(
                            "汽水整曲取链成功（\(label)）："
                            + attempt.reason)
                        return resolved
                    }
                    if previewFallback == nil {
                        previewFallback = resolved
                    }
                }
            }
        }
        // Beta33: no car leg here. Catalog tracks use PC
        // login, which has no car ticket (device log:
        // 有票据=false); car mget is risk-gated and only
        // previews, so it added seconds and confusing 车机
        // logs. Non-track entities already tried car first
        // above; roaming keeps its own car path.
        if previewFallback != nil {
            // Beta32 灰度不试听：only a preview exists for
            // this account — throw so same-name fallback and
            // then the player's 查看音源 chain get their
            // turn; never hand the clip to the player (or a
            // download).
            await logFailure(
                "汽水只有试听片段，按灰度歌曲处理，不播试听："
                + reasons.joined(separator: "；"))
            throw mediaType == "track"
                ? ClientError.previewOnly
                : ClientError.noPlayableURL
        }
        let loggedIn = PlatformAccountStore.storedQishuiCookie != nil
        await logFailure(
            "汽水播放解析失败（已登录=\(loggedIn)）："
                + reasons.joined(separator: "；"))
        throw ClientError.noPlayableURL
    }

    /// One h5 leg: fetch track_v2/seo_track, follow
    /// track_player.url_player_info to GetPlayInfo, and
    /// classify full vs preview by markers + duration.
    private static func h5Attempt(
        url: URL, anonymous: Bool, trackID: String,
        expectedDurationMS: Int
    ) async -> (url: URL?, isPreview: Bool, reason: String) {
        let data: Data
        do {
            data = anonymous
                ? try await fetchAnonymous(url)
                : try await fetchWithWebFallback(url)
        } catch {
            return (nil, false, error.localizedDescription)
        }
        let marker = h5PreviewMarker(data)
        guard let playerInfo = parsePlayerInfoURL(data) else {
            if let direct = parsePlayableURL(data) {
                return (direct, marker,
                        marker ? "直出试听地址" : "直出整曲地址")
            }
            return (nil, false,
                    "无播放信息（\(data.count) 字节，status_code "
                    + "\(statusCode(data).map(String.init) ?? "无")）")
        }
        do {
            let infoData = anonymous
                ? try await fetchAnonymous(playerInfo)
                : try await fetchWithWebFallback(playerInfo)
            guard let stream = parsePlayableStream(infoData)
            else {
                return (nil, false, "播放信息无音频地址")
            }
            let seconds = playInfoDurationSeconds(infoData)
            let preview = marker || (seconds.map {
                isPreviewDuration($0,
                                  expectedDurationMS: expectedDurationMS)
            } ?? false)
            let detail = seconds.map { "\(Int($0))秒" } ?? "时长未知"
            // Beta32: full-track PlayInfo streams are CENC
            // ciphertext; materialize decrypts to a local
            // file. Plain previews pass through as URLs.
            let resolved = try await materialize(
                stream, trackID: trackID, userAgent: nil)
            return (resolved, preview,
                    preview ? "只有试听片段（\(detail)）"
                            : "整曲（\(detail)"
                            + (stream.playAuth == nil
                               ? "）" : "，已解密）"))
        } catch {
            return (nil, false,
                    "player-info: \(error.localizedDescription)")
        }
    }

    // MARK: - PC client channel (Beta27)
    //
    // Replaces the car QR in the login page (user request
    // 2026-12-25: 把车机的码换成汽水客户端). Shapes checked
    // against the official SodaMusic 3.7.0 PC login component
    // as documented by the MIT xTreeRoot/mygo-music-soda
    // plugin (protocol facts only, reimplemented) and
    // verified live anonymously 2026-12-25 from this machine:
    // desktop device_register returns device/install ids,
    // passport get_qrcode with PC params returns error_code 0
    // + token + qrcode_index_url on bff-pc.qishui.com, and
    // check_qrconnect answers status=new. The QR shown is
    // qrcode_index_url verbatim (Beta28; Beta27's invented
    // scan_login link scanned to error_code=7), rendered
    // locally and scanned with the Soda Music app. Confirmation
    // sets a real PC session (sessionid) — the identity the
    // car ticket never was: car mget stayed risk-gated
    // (risk_result=2, no player_info) and every channel only
    // previewed for this free_vip account (Beta25/26 logs).

    static let pcClientVersion = "3.7.0"
    // Beta31: back to the PC client (user 2026-12-26:
    // 就做pc端的接口吧), done the way that actually
    // completes: manual HTTP QR polling answered
    // error_code=7 after every scan (PC Beta28/29 and
    // Android Beta30 alike) because the passport flow is
    // bound to the official security SDK session (ttwid +
    // bdms signing inside a browser). The login page now
    // runs that SDK in an isolated WKWebView and does
    // get_qrcode/check_qrconnect from inside it — the
    // shape xTreeRoot/mygo-music-soda 0.4.0 verified on
    // iOS (protocol facts only, reimplemented). Two
    // tickets stay separate: the QR encodes scan_login
    // with the token from qrcode_index_url, polling uses
    // the response token. Beta27 mixed them up and
    // Beta28 showed the generic SDK URL, which enters a
    // different authorization flow.
    static let pcUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
        + "AppleWebKit/537.36 (KHTML, like Gecko) "
        + "Chrome/120.0 Safari/537.36"

    struct PCDevice: Equatable {
        var id: String
        var install: String
    }

    /// Registered PC device identity, persisted across
    /// logins (the official client reuses one install).
    static var storedPCDevice: PCDevice? {
        let defaults = UserDefaults.standard
        guard let id = defaults.string(forKey: "qishuiPCDeviceID"),
              let install = defaults.string(
                  forKey: "qishuiPCInstallID"),
              !id.isEmpty, !install.isEmpty,
              id.allSatisfy(\.isNumber),
              install.allSatisfy(\.isNumber)
        else { return nil }
        return PCDevice(id: id, install: install)
    }

    static func parsePCDevice(_ data: Data) -> PCDevice? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else { return nil }
        func text(_ key: String) -> String? {
            if let value = root[key] as? String, !value.isEmpty {
                return value
            }
            return (root[key] as? NSNumber)?.stringValue
        }
        guard let id = text("device_id_str") ?? text("device_id"),
              let install = text("install_id_str")
                  ?? text("install_id"),
              id.allSatisfy(\.isNumber),
              install.allSatisfy(\.isNumber)
        else { return nil }
        return PCDevice(id: id, install: install)
    }

    static func pcDevice() async throws -> PCDevice {
        if let stored = storedPCDevice { return stored }
        var components = URLComponents(
            string: "https://api.qishui.com/service/2/"
                + "desktop/device_register/")!
        components.queryItems = [
            .init(name: "aid", value: "386088"),
            .init(name: "channel", value: "official"),
            .init(name: "os", value: "Windows"),
            .init(name: "os_version", value: "Windows 10: 10.0"),
            .init(name: "device_platform", value: "PC"),
            .init(name: "app_version", value: pcClientVersion),
        ]
        let header: [String: Any] = [
            "aid": 386088, "channel": "official",
            "os": "Windows", "os_version": "Windows 10: 10.0",
            "device_platform": "PC",
            "app_version": pcClientVersion,
            "device_id": "", "install_id": "",
            "sdk_version": "1.0", "sdk_version_code": 1,
            "mc": "00:00:00:00:00:00",
            "package": "com.soda.music", "language": "zh-CN",
            "device_model": "no detected",
            "time_zone": "Asia/Shanghai",
            "tz_name": "Asia/Shanghai", "tz_offset": 0,
            "resolution": "no detected", "app_region": "cn",
            "app_language": "zh-CN", "display_name": "汽水音乐",
            "pc_uuid": UUID().uuidString.lowercased(),
            "pc_serial": "",
        ]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("LunaPC/\(pcClientVersion)(official)",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: [
                "header": header,
                "gen_time": Int64(
                    Date().timeIntervalSince1970 * 1000),
                "magic_tag": "ss_app_log",
            ])
        let (data, response) = try await pcLoginSession.data(
            for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let device = parsePCDevice(data)
        else { throw ClientError.badResponse }
        UserDefaults.standard.set(
            device.id, forKey: "qishuiPCDeviceID")
        UserDefaults.standard.set(
            device.install, forKey: "qishuiPCInstallID")
        await logInfo("汽水PC客户端已注册（device_id长度"
            + "\(device.id.count)）")
        return device
    }

    /// Dedicated cookie jar for the PC QR flow: get_qrcode
    /// sets passport_csrf_token, confirmation sets the
    /// session — both must ride the same session, and none
    /// of it may leak into the shared web-login storage.
    private static let pcCookieStorage = HTTPCookieStorage()
    private static let pcLoginSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = pcCookieStorage
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        return URLSession(configuration: config)
    }()

    static func pcPassportQueryItems(
        device: PCDevice
    ) -> [URLQueryItem] {
        [
            .init(name: "aid", value: "386088"),
            .init(name: "passport_jssdk_version", value: "2.4.13"),
            .init(name: "passport_jssdk_type", value: "normal"),
            .init(name: "is_from_ttaccountsdk", value: "1"),
            .init(name: "account_sdk_source", value: "web"),
            .init(name: "language", value: "zh"),
            .init(name: "device_platform", value: "PC"),
            .init(name: "version_code",
                  value: pcClientVersion),
            .init(name: "is_new_login", value: "1"),
            .init(name: "is_from_iesaccountsaas", value: "1"),
            .init(name: "device_id", value: device.id),
            .init(name: "did", value: device.id),
            .init(name: "install_id", value: device.install),
            .init(name: "iid", value: device.install),
        ]
    }

    struct PCQRCode {
        var token: String
        var scanURL: URL
    }

    /// The QR content is the dedicated scan_login entry
    /// carrying the token from qrcode_index_url — NOT the
    /// response token (that one is only for polling) and
    /// NOT qrcode_index_url itself (the generic SDK page,
    /// a different authorization flow; Beta28/30 scans
    /// answered error_code=7).
    static func pcScanURL(qrcodeIndexURL: String) -> URL? {
        guard let url = URL(string: qrcodeIndexURL),
              url.scheme == "https",
              url.host == "bff-pc.qishui.com",
              let token = URLComponents(
                  url: url, resolvingAgainstBaseURL: false)?
                  .queryItems?
                  .first(where: { $0.name == "token" })?.value,
              !token.isEmpty
        else { return nil }
        var components = URLComponents(
            string: "https://bff-pc.qishui.com"
                + "/light/invoke/scan_login")!
        components.queryItems = [
            .init(name: "token", value: token),
            .init(name: "os", value: "Windows"),
            .init(name: "computer_name", value: "Pinely"),
        ]
        return components.url
    }

    static func parsePCQRCode(_ data: Data) -> PCQRCode? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let inner = root["data"] as? [String: Any],
              (inner["error_code"] as? NSNumber)?.intValue == 0,
              let token = inner["token"] as? String,
              !token.isEmpty,
              let index = inner["qrcode_index_url"] as? String,
              let scanURL = pcScanURL(qrcodeIndexURL: index)
        else { return nil }
        return PCQRCode(token: token, scanURL: scanURL)
    }

    private static func pcCSRFToken() -> String {
        let cookies = pcCookieStorage.cookies ?? []
        return cookies.first {
            $0.name == "passport_csrf_token"
        }?.value ?? cookies.first {
            $0.name == "passport_csrf_token_default"
        }?.value ?? ""
    }

    private static func pcPassportRequest(
        path: String, device: PCDevice,
        extraQuery: [URLQueryItem] = [],
        form: [URLQueryItem]? = nil
    ) async throws -> Data {
        var components = URLComponents(
            string: "https://api.qishui.com\(path)")!
        components.queryItems = pcPassportQueryItems(device: device)
            + extraQuery
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        request.setValue(pcUserAgent,
                         forHTTPHeaderField: "User-Agent")
        request.setValue(pcCSRFToken(),
                         forHTTPHeaderField:
                             "x-tt-passport-csrf-token")
        if let form {
            request.httpMethod = "POST"
            request.setValue(
                "application/x-www-form-urlencoded",
                forHTTPHeaderField: "Content-Type")
            var body = URLComponents()
            body.queryItems = form
            request.httpBody = body.percentEncodedQuery?
                .data(using: .utf8)
        }
        let (data, response) = try await pcLoginSession.data(
            for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode)
        else { throw ClientError.badResponse }
        return data
    }

    static func pcQRCode() async throws -> PCQRCode {
        let device = try await pcDevice()
        // Fresh jar per QR so a previous account's session
        // can never be harvested as this login's result.
        for cookie in pcCookieStorage.cookies ?? [] {
            pcCookieStorage.deleteCookie(cookie)
        }
        let data = try await pcPassportRequest(
            path: "/passport/web/get_qrcode/", device: device,
            extraQuery: [
                .init(name: "next",
                      value: "https://api.qishui.com"),
                .init(name: "need_logo", value: "false"),
                .init(name: "need_short_url", value: "false"),
            ])
        guard let parsed = parsePCQRCode(data) else {
            let code = (try? JSONSerialization.jsonObject(
                with: data) as? [String: Any])
                .flatMap { $0["data"] as? [String: Any] }
                .flatMap {
                    ($0["error_code"] as? NSNumber)?.intValue
                }
            await logFailure("汽水PC客户端二维码获取失败 error_code="
                + "\(code.map(String.init) ?? "无")"
                + "（\(data.count)字节）")
            throw ClientError.badResponse
        }
        return parsed
    }

    enum PCQRStatus {
        case waiting, scanned, confirmed(String), expired
        case failed(String)
    }

    /// Pure status parse: (status, redirect_url, error_code).
    static func parsePCQRStatus(
        _ data: Data
    ) -> (status: String, redirect: String?, errorCode: Int?) {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let inner = root["data"] as? [String: Any]
        else { return ("", nil, nil) }
        return (
            (inner["status"] as? String) ?? "",
            inner["redirect_url"] as? String,
            (inner["error_code"] as? NSNumber)?.intValue)
    }

    private static func pcSessionHeader() -> String? {
        let cookies = pcCookieStorage.cookies ?? []
        let header = PlatformAccountStore.qishuiCookieHeader(
            from: cookies.map {
                (name: $0.name, value: $0.value,
                 domain: $0.domain)
            })
        let fields = PlatformAccountStore.cookieFields(header)
        guard fields["sessionid"] != nil
                || fields["sessionid_ss"] != nil
        else { return nil }
        return header
    }

    static func pcQRStatus(token: String) async throws
        -> PCQRStatus {
        let device = try await pcDevice()
        let data = try await pcPassportRequest(
            path: "/passport/web/check_qrconnect/",
            device: device,
            form: [
                .init(name: "next",
                      value: "https://api.qishui.com"),
                .init(name: "need_logo", value: "false"),
                .init(name: "need_short_url", value: "false"),
                .init(name: "is_new_login", value: "1"),
                .init(name: "is_frontier", value: "true"),
                .init(name: "token", value: token),
            ])
        let parsed = parsePCQRStatus(data)
        switch parsed.status.lowercased() {
        case "new", "1":
            return .waiting
        case "scanned", "2":
            return .scanned
        case "expired", "expire", "timeout", "refused":
            return .expired
        case "confirmed", "success", "3":
            if let header = pcSessionHeader() {
                return .confirmed(header)
            }
            // Some confirmations hand the session over via a
            // redirect chain instead of Set-Cookie here.
            if let redirect = parsed.redirect,
               let url = URL(string: redirect),
               url.scheme == "https" {
                _ = try? await pcLoginSession.data(from: url)
                if let header = pcSessionHeader() {
                    return .confirmed(header)
                }
            }
            await logFailure(
                "汽水PC客户端扫码已确认但没拿到 sessionid，cookie名="
                + (pcCookieStorage.cookies ?? [])
                    .map(\.name).sorted().joined(separator: ","))
            return .failed(String(localized:
                "扫码已确认但没拿到登录态，请刷新二维码重试"))
        default:
            if let code = parsed.errorCode, code != 0 {
                await logFailure(
                    "汽水PC客户端扫码轮询 error_code=\(code)"
                    + " status=\(parsed.status)")
                if code == 2046 {
                    return .failed(String(localized:
                        "汽水要求额外安全验证，请先在汽水音乐 App 里完成验证后重试"))
                }
                // 7: token invalid (Beta27 scan_login scan
                // poisoned it) — refresh instead of polling
                // a dead token forever.
                if code == 2 || code == 7 { return .expired }
            }
            return .waiting
        }
    }

    /// PC client query identity for luna/pc endpoints.
    static func pcClientQueryItems() -> [URLQueryItem] {
        var items: [URLQueryItem] = [
            .init(name: "aid", value: "386088"),
            .init(name: "app_name", value: "luna_pc"),
            .init(name: "region", value: "cn"),
            .init(name: "geo_region", value: "cn"),
            .init(name: "os_region", value: "cn"),
            .init(name: "sim_region", value: ""),
            .init(name: "cdid", value: ""),
            .init(name: "version_name", value: pcClientVersion),
            .init(name: "version_code", value: "30070000"),
            .init(name: "channel", value: "official"),
            .init(name: "build_mode", value: "master"),
            .init(name: "network_carrier", value: ""),
            .init(name: "ac", value: "wifi"),
            .init(name: "tz_name", value: "Asia/Shanghai"),
            .init(name: "resolution", value: ""),
            .init(name: "device_platform", value: "windows"),
            .init(name: "device_type", value: "Windows"),
            .init(name: "os_version", value: "Windows 10"),
        ]
        if let device = storedPCDevice {
            items += [
                .init(name: "device_id", value: device.id),
                .init(name: "iid", value: device.install),
                .init(name: "fp", value: device.id),
            ]
        }
        return items
    }

    /// One PC-identity playback leg. `/luna/track` with the
    /// PC session is the contract the PC client itself uses
    /// (mygo-music-soda verified it carries the membership
    /// authorization); `/luna/pc/track_v2` with full PC
    /// client params is the second shape. Both parse through
    /// the same player-info/preview classification as h5.
    private static func pcAttempt(
        ref: PlatformTrackRef, mediaType: String
    ) async -> (url: URL?, isPreview: Bool, reason: String) {
        let shapes: [(String, String, [URLQueryItem])] = [
            ("pc/track", "https://api.qishui.com/luna/track", [
                .init(name: "aid", value: "386088"),
                .init(name: "track_id", value: ref.trackID),
                .init(name: "media_type", value: mediaType),
                .init(name: "device_platform", value: "web"),
            ]),
            ("pc/track_v2",
             "https://api.qishui.com/luna/pc/track_v2",
             pcClientQueryItems() + [
                .init(name: "track_id", value: ref.trackID),
                .init(name: "media_type", value: mediaType),
             ]),
        ]
        var reasons: [String] = []
        var preview: URL?
        for (label, base, query) in shapes {
            var components = URLComponents(string: base)!
            components.queryItems = query
            guard let url = components.url else { continue }
            var request = URLRequest(url: url)
            request.setValue(
                "LunaPC/\(pcClientVersion)(452316191)",
                forHTTPHeaderField: "User-Agent")
            let data: Data
            do {
                data = try await fetch(request)
            } catch {
                reasons.append(
                    "\(label): \(error.localizedDescription)")
                continue
            }
            let marker = h5PreviewMarker(data)
            if let playerInfo = parsePlayerInfoURL(data) {
                do {
                    var infoRequest = URLRequest(url: playerInfo)
                    infoRequest.setValue(
                        "LunaPC/\(pcClientVersion)(452316191)",
                        forHTTPHeaderField: "User-Agent")
                    let infoData = try await fetch(infoRequest)
                    if let stream = parsePlayableStream(infoData) {
                        let seconds = playInfoDurationSeconds(
                            infoData)
                        let isPreview = marker || (seconds.map {
                            isPreviewDuration(
                                $0,
                                expectedDurationMS:
                                    ref.durationMS ?? 0)
                        } ?? false)
                        let detail = seconds.map {
                            "\(Int($0))秒"
                        } ?? "时长未知"
                        // Beta32: the PC full-track stream is
                        // CENC ciphertext (Beta31 handed it to
                        // AVPlayer raw and it would not play);
                        // decrypt to a local file first.
                        let resolved = try await materialize(
                            stream, trackID: ref.trackID,
                            userAgent:
                                "LunaPC/\(pcClientVersion)(452316191)")
                        if !isPreview {
                            return (resolved, false,
                                    "\(label)整曲（\(detail)"
                                    + (stream.playAuth == nil
                                       ? "）" : "，已解密）"))
                        }
                        if preview == nil { preview = resolved }
                        reasons.append(
                            "\(label)只有试听片段（\(detail)）")
                        continue
                    }
                    reasons.append("\(label)播放信息无音频地址")
                } catch {
                    reasons.append(
                        "\(label)player-info: "
                        + error.localizedDescription)
                }
            } else if let direct = parsePlayableURL(data) {
                if !marker {
                    return (direct, false, "\(label)直出整曲地址")
                }
                if preview == nil { preview = direct }
                reasons.append("\(label)直出试听地址")
            } else {
                reasons.append(
                    "\(label)无播放信息（\(data.count)字节，"
                    + "status_code "
                    + "\(statusCode(data).map(String.init) ?? "无")）")
            }
        }
        return (preview, preview != nil,
                reasons.joined(separator: "；"))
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
        if let saved = UserDefaults.standard.string(forKey: key),
           isValidCarDeviceID(saved) {
            return saved
        }
        // Beta21 (对照 qishui-music-api protocol.cjs): the car
        // device id is a 19-digit number starting 1-9
        // (1e18..<1e19). Beta19 generated any 19 digits, so a
        // leading zero made an 18-digit id the car service may
        // treat as a different/invalid device and answer mget
        // without player_info. Regenerate once if invalid;
        // the next 汽水扫码 rebinds the credential to it.
        let digits = String(Int.random(in: 1...9))
            + (0..<18).map { _ in String(Int.random(in: 0...9)) }
                .joined()
        UserDefaults.standard.set(digits, forKey: key)
        return digits
    }

    static func isValidCarDeviceID(_ value: String) -> Bool {
        value.count == 19 && value.first != "0"
            && value.allSatisfy(\.isNumber)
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
            .init(name: "device_platform", value: "PC"),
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
            .init(name: "device_platform", value: "PC"),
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
            .init(name: "device_platform", value: "PC"),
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
        credential: CarCredential, path: String,
        accessToken: String? = nil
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
            "access-token": accessToken ?? credential.ticket,
            "bd-ticket-guard-version": "1",
            "bd-ticket-guard-client-cert": credential.guardCert,
            "bd-ticket-guard-client-data":
                data.base64EncodedString(),
        ]
    }

    /// `/me/info/` with the ticket credential -> account id,
    /// the `user_id` car playback needs. Beta21: read exactly
    /// `data.my_info.id` like qishui-music-api auth.cjs
    /// getUser — Beta19 recursively hunted any nested
    /// `my_info` in unordered dictionary order, which can
    /// pick a different entity's id; a wrong user_id makes
    /// media/mget answer err_no=0 with no player_info at all
    /// (Beta20 真机日志 shape). Body is `{common_params:{}}`
    /// on first fetch (the package sends no user_id until it
    /// knows it).
    /// Beta22: 真机 user_id 长度 36、非纯数字，mget 仍无
    /// player_info。my_info 里可能同时有 UUID 形状的 `id`
    /// 和纯数字的 uid/user_id，服务器认哪个没法离线断定，
    /// 所以把 my_info 里所有 id 形状字段都收成候选（纯数字
    /// 优先），播放时逐个试 mget，哪个下发 player_info
    /// 就用哪个并持久化。只记键名和形状，不记值。
    static func parseCarMeUserIDs(_ data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              ((root["err_no"] as? NSNumber)?.intValue ?? 0) == 0,
              let inner = root["data"] as? [String: Any],
              let info = inner["my_info"] as? [String: Any]
        else { return [] }
        let keys = ["uid", "user_id", "account_id", "douyin_id",
                    "id", "open_id", "open_uid"]
        var numeric: [String] = []
        var other: [String] = []
        for key in keys {
            let value: String?
            if let text = info[key] as? String, !text.isEmpty {
                value = text
            } else if let number = info[key] as? NSNumber {
                value = number.stringValue
            } else {
                value = nil
            }
            guard let value, !numeric.contains(value),
                  !other.contains(value) else { continue }
            if value.allSatisfy(\.isNumber) {
                numeric.append(value)
            } else {
                other.append(value)
            }
        }
        return numeric + other
    }

    static func parseCarMeUserID(_ data: Data) -> String? {
        parseCarMeUserIDs(data).first
    }

    /// my_info 键名 + id 形状摘要（无值），供日志定位
    /// 36 位 id 到底是哪个字段。
    static func carMeInfoShape(_ data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let inner = root["data"] as? [String: Any],
              let info = inner["my_info"] as? [String: Any]
        else { return "无my_info" }
        let shapes = info.keys.sorted().map { key -> String in
            if let text = info[key] as? String {
                return "\(key):字符串\(text.count)位"
                    + (text.allSatisfy(\.isNumber) ? "纯数字" : "")
            }
            if info[key] is NSNumber { return "\(key):数字" }
            if info[key] is [String: Any] { return "\(key):对象" }
            if info[key] is [Any] { return "\(key):数组" }
            return "\(key):其他"
        }
        return shapes.joined(separator: ",")
    }

    /// is_vip / vip_stage values only (no identity), so the
    /// log can tell a non-VIP account (preview-only is then
    /// the server's answer, not a signing bug) from a VIP
    /// account being refused the full track.
    static func carMeVipSummary(_ data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let info = (root["data"] as? [String: Any])?["my_info"]
                as? [String: Any]
        else { return "vip=无" }
        func show(_ key: String) -> String {
            if let flag = info[key] as? Bool { return "\(flag)" }
            if let number = info[key] as? NSNumber {
                return number.stringValue
            }
            if let text = info[key] as? String { return text }
            return "无"
        }
        return "is_vip=\(show("is_vip")) vip_stage=\(show("vip_stage"))"
    }

    static func carMeUserID(
        credential: CarCredential
    ) async -> String? {
        await carMeUserIDs(credential: credential).first
    }

    static func carMeUserIDs(
        credential: CarCredential
    ) async -> [String] {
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
        else { return [] }
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = try? JSONSerialization.data(
            withJSONObject: ["common_params": [String: Any]()])
        guard let (data, _) = try? await fetchCar(request)
        else { return [] }
        let ids = parseCarMeUserIDs(data)
        if !ids.isEmpty {
            await logInfo(
                "汽水车机 /me/info/ id候选"
                + "\(ids.map { "长度\($0.count)纯数字=\($0.allSatisfy(\.isNumber))" }.joined(separator: "/"))"
                + " my_info形状=[\(carMeInfoShape(data))]"
                + " \(carMeVipSummary(data))")
            return ids
        }
        let errNo = (try? JSONSerialization.jsonObject(with: data)
            as? [String: Any])?["err_no"] as? NSNumber
        await logFailure(
            "汽水车机 /me/info/ 没返回账号 id（err_no="
            + "\(errNo?.intValue.description ?? "无")，\(data.count)字节）")
        return []
    }

    /// Beta21 credential renewal, mirroring qishui-music-api
    /// renew(): access/code/refresh -> get_access_ticket with
    /// the stored guard cert -> /me/info/ must return the same
    /// account. Beta20 真机日志 showed the ticket attempt
    /// answering err_no=28001003 (the package's auth-required
    /// code) — the stored ticket was dead and nothing ever
    /// renewed it. Returns the refreshed credential and
    /// persists it into the active account slot.
    static func renewCarCredential(
        fields: [String: String], existing: CarCredential
    ) async -> CarCredential? {
        guard let access = fields["luna_access_code"] else {
            return nil
        }
        var components = URLComponents(
            string: "https://open.qishui.com/api/luna/v1/platform/"
                + "access/code/refresh/")!
        components.queryItems = carQueryItems() + [
            .init(name: "access_code", value: access),
        ]
        guard let (data, _) = try? await fetchCar(
                URLRequest(url: components.url!)),
              let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        else { return nil }
        let inner = (root["data"] as? [String: Any]) ?? root
        func text(_ key: String) -> String? {
            if let value = inner[key] as? String, !value.isEmpty {
                return value
            }
            return (inner[key] as? NSNumber)?.stringValue
        }
        guard let refreshed = text("access_code") else { return nil }
        let openID = text("open_id") ?? text("open_uid")
            ?? fields["luna_open_id"] ?? ""
        guard let credential = try? await carTicket(
                accessCode: refreshed, openID: openID,
                existing: existing),
              let userID = await carMeUserID(credential: credential)
        else { return nil }
        var updated = credential
        updated.userID = userID
        var persist = updated.fields
        persist["luna_access_code"] = refreshed
        if !openID.isEmpty { persist["luna_open_id"] = openID }
        if let expires = text("expires_time") {
            persist["luna_expires_at"] = expires
        }
        PlatformAccountStore.updateQishuiCookie(refreshed: persist)
        await logInfo("汽水车机票据已续期，账号 id 已刷新")
        return updated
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

    private static let carSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        return URLSession(configuration: config)
    }()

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
        // Beta22: URLSession.shared 会自动附上网页登录请求
        // 存进共享 cookie 存储的 cookie，上面清 Cookie 头
        // 根本挡不住——车机请求实际带着网页 session 在跑。
        // 车机通道用无 cookie 存储的 ephemeral 会话。
        let (data, response) = try await carSession.data(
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
            await logInfo(
                "汽水会话换取 \(base) HTTP \(http.statusCode) "
                + "status_code \(statusCode(data).map(String.init) ?? "无") "
                + "拿到 \(fields.keys.sorted().joined(separator: ","))")
            if fields["sessionid"] != nil || fields["sessionid_ss"] != nil {
                return fields
            }
        }
        return [:]
    }

    /// Car-channel playback. Beta20 真机日志: ticket +
    /// user_id present, yet mget answered err_no=0, no
    /// player_info, and the ticket-signed attempt answered
    /// 28001003 (auth-required in qishui-music-api). Beta21
    /// 对照该包 client.cjs/auth.cjs 逐项对齐:
    /// 1. mget is a *public* read: client_token header +
    ///    `common_params.user_id` (string), never ticket
    ///    signing, never cookie — ticket headers only guard
    ///    account endpoints (/me/info/ etc.).
    /// 2. user_id is re-read from /me/info/ (data.my_info.id
    ///    exactly) before playing; if that fails the
    ///    credential is renewed (access/code/refresh + new
    ///    ticket) like the package renew(), and the fresh
    ///    id is persisted. A stale/wrong stored id was the
    ///    prime suspect for err_no=0-without-player_info.
    /// 3. Playlist track ids come from the Luna PC/web API;
    ///    if mget still issues no player_info, search the
    ///    car catalogue by title+artist (package search
    ///    shape) and mget the car-native id instead.
    static func carPlaybackURL(trackID: String,
                               mediaType: String = "track",
                               title: String = "",
                               artist: String = "",
                               expectedDurationMS: Int = 0)
        async -> (url: URL, isPreview: Bool)? {
        let fields = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQishuiCookie ?? "")
        var credential = CarCredential(fields: fields)
        var userID = credential?.userID ?? fields["luna_user_id"]
        var userIDs: [String] = userID.map { [$0] } ?? []
        if let current = credential {
            let fresh = await carMeUserIDs(credential: current)
            if !fresh.isEmpty {
                userIDs = fresh
                userID = fresh.first
                credential?.userID = fresh.first
            } else if let renewed = await renewCarCredential(
                        fields: fields, existing: current) {
                credential = renewed
                userID = renewed.userID
                userIDs = renewed.userID.map { [$0] } ?? userIDs
            } else {
                await logFailure(
                    "汽水车机票据已失效且续期失败，请用汽水扫码"
                    + "重新登录一次")
            }
        }
        // Beta25: open_id as an extra user_id candidate —
        // my_info only carries the 36-char id, and if the
        // media endpoint keys accounts by open_id instead,
        // every mget answers without player_info.
        if let openID = fields["luna_open_id"], !openID.isEmpty,
           !userIDs.contains(openID) {
            userIDs.append(openID)
        }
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
        guard let clientToken else {
            await logFailure("汽水车机 client_token 获取失败")
            return nil
        }

        var reasons: [String] = []
        var previewFallback: URL?

        // Beta24: Beta23 真机能播但只有 1 分钟——搜索直取
        // 拿到的是 preview 试听片段（full 加密、preview
        // 明文时旧解析把试听当成功直接返回）。现在每条路
        // 都分清整曲/试听：full 变体明文、GetPlayInfo
        // Duration 与曲目时长对得上才算整曲；试听只收集
        // 作最后兜底，继续试下一条路。路的顺序：每个
        // user_id 候选依次 client_token mget → 票据签名
        // mget（access-token=ticket + guard 签名头，账号
        // 身份带全）→ client_token 搜索 → 票据签名搜索；
        // 最后匿名 mget+搜索（2026-12-25 匿名实测搜索
        // full 的 url_player_info 给整曲明文，账号被认成
        // 非会员时反而只给试听，匿名不能少）。
        func resolvePlayerInfo(
            _ infoURL: URL, label: String
        ) async -> (full: URL?, preview: URL?) {
            guard let (infoData, _) = try? await fetchCar(
                    URLRequest(url: infoURL)),
                  let url = parsePlayableURL(infoData)
                      ?? parseCarPlayableURL(infoData)
            else {
                reasons.append("\(label): url_player_info无明文")
                return (nil, nil)
            }
            let seconds = playInfoDurationSeconds(infoData)
            if let seconds, isPreviewDuration(
                seconds, expectedDurationMS: expectedDurationMS) {
                reasons.append(
                    "\(label): 试听片段\(Int(seconds))秒")
                return (nil, url)
            }
            if let seconds {
                reasons.append("\(label): 整曲\(Int(seconds))秒")
            }
            return (url, nil)
        }

        func mget(_ id: String, _ type: String, label: String,
                  uid: String?, headers: [String: String])
            async -> (full: URL?, preview: URL?) {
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
            if let uid { common["user_id"] = uid }
            request.httpBody = try? JSONSerialization.data(
                withJSONObject: [
                    "media_list": [["id": id, "type": type]],
                    "card_context": [String: Any](),
                    "common_params": common,
                ])
            let data: Data
            do {
                (data, _) = try await fetchCar(request)
            } catch {
                reasons.append("\(label): 请求失败 "
                    + error.localizedDescription)
                return (nil, nil)
            }
            if let url = parseCarPlayableURL(data, fullOnly: true) {
                return (url, nil)
            }
            var preview: URL?
            if let infoURL = parseCarPlayerInfoURL(
                    data, fullOnly: true) {
                let resolved = await resolvePlayerInfo(
                    infoURL, label: label)
                if let full = resolved.full { return (full, nil) }
                preview = resolved.preview
            }
            if preview == nil {
                preview = parseCarPlayableURL(data)
            }
            if preview == nil,
               let infoURL = parseCarPlayerInfoURL(data) {
                let resolved = await resolvePlayerInfo(
                    infoURL, label: label + "试听")
                if let full = resolved.full { return (full, nil) }
                preview = resolved.preview
            }
            reasons.append("\(label): \(data.count)字节 "
                + carMgetDiagnostics(data)
                + (preview != nil ? " 有试听" : ""))
            return (nil, preview)
        }

        func searchAndResolve(
            uid: String?, signed: Bool, label: String
        ) async -> (full: URL?, preview: URL?) {
            guard mediaType == "track", !title.isEmpty,
                  let hit = await carSearchTrack(
                      title: title, artist: artist,
                      preferredID: trackID,
                      clientToken: clientToken, userID: uid,
                      credential: signed ? credential : nil)
            else { return (nil, nil) }
            if let url = hit.url { return (url, nil) }
            var preview = hit.previewURL
            if let infoURL = hit.playerInfoURL {
                let resolved = await resolvePlayerInfo(
                    infoURL, label: label)
                if let full = resolved.full { return (full, nil) }
                if preview == nil { preview = resolved.preview }
            }
            if hit.id != trackID {
                let headers: [String: String]
                if signed, let credential,
                   let guardHeaders = carGuardHeaders(
                       credential: credential,
                       path: "/media/mget/",
                       accessToken: clientToken) {
                    headers = guardHeaders
                } else {
                    headers = ["access-token": clientToken]
                }
                let retried = await mget(
                    hit.id, "track", label: label + "搜索id",
                    uid: uid, headers: headers)
                if let full = retried.full { return (full, nil) }
                if preview == nil { preview = retried.preview }
            }
            if preview == nil, let infoURL = hit.previewPlayerInfoURL {
                let resolved = await resolvePlayerInfo(
                    infoURL, label: label + "试听")
                if let full = resolved.full { return (full, nil) }
                preview = resolved.preview
            }
            reasons.append(
                "\(label): 搜索命中同id=\(hit.id == trackID)"
                + (preview != nil ? " 只有试听" : " 无明文"))
            return (nil, preview)
        }

        func attempt(
            _ result: (full: URL?, preview: URL?), uid: String?
        ) -> URL? {
            if previewFallback == nil {
                previewFallback = result.preview
            }
            guard let full = result.full else { return nil }
            if let uid, uid != fields["luna_user_id"] {
                PlatformAccountStore.updateQishuiCookie(
                    refreshed: ["luna_user_id": uid])
            }
            return full
        }

        let candidates: [String?] = userIDs.isEmpty
            ? [nil] : userIDs.prefix(4).map { Optional($0) }
        for uid in candidates {
            let shape = uid.map {
                "长度\($0.count)纯数字=\($0.allSatisfy(\.isNumber))"
            } ?? "无"
            if let full = attempt(await mget(
                trackID, mediaType,
                label: "client_token+user_id(\(shape))", uid: uid,
                headers: ["access-token": clientToken]), uid: uid) {
                return (full, false)
            }
            // Beta25: pure ticket-signed mget/search answered
            // err_no=28001003 on device even right after a
            // fresh 汽水扫码, while signed /me/info/ works —
            // the public media endpoints reject the ticket as
            // access-token (qishui-music-api never signs
            // them). Keep the public client_token and attach
            // the guard proof alongside instead.
            if let credential,
               let guardHeaders = carGuardHeaders(
                   credential: credential, path: "/media/mget/",
                   accessToken: clientToken),
               let full = attempt(await mget(
                   trackID, mediaType,
                   label: "混合签名+user_id(\(shape))", uid: uid,
                   headers: guardHeaders), uid: uid) {
                await logInfo("汽水车机混合签名 mget 拿到整曲")
                return (full, false)
            }
            if let full = attempt(await searchAndResolve(
                uid: uid, signed: false,
                label: "client_token搜索(\(shape))"), uid: uid) {
                await logInfo("汽水车机搜索直取拿到整曲地址")
                return (full, false)
            }
            if credential != nil,
               let full = attempt(await searchAndResolve(
                   uid: uid, signed: true,
                   label: "混合签名搜索(\(shape))"), uid: uid) {
                await logInfo("汽水车机混合签名搜索拿到整曲")
                return (full, false)
            }
        }
        // Anonymous last: an account the server treats as
        // non-VIP can be issued preview only, while the
        // anonymous catalogue read issued the full track in
        // the 2026-12-25 probe.
        if !userIDs.isEmpty {
            if let full = attempt(await mget(
                trackID, mediaType, label: "匿名mget", uid: nil,
                headers: ["access-token": clientToken]), uid: nil) {
                return (full, false)
            }
            if let full = attempt(await searchAndResolve(
                uid: nil, signed: false, label: "匿名搜索"),
                uid: nil) {
                await logInfo("汽水车机匿名搜索拿到整曲地址")
                return (full, false)
            }
        }
        let idShape = userID.map {
            "长度\($0.count)纯数字=\($0.allSatisfy(\.isNumber))"
        } ?? "无"
        await logFailure(
            "汽水车机整曲无明文播放地址（有票据=\(credential != nil)，"
            + "user_id \(idShape)，试听兜底=\(previewFallback != nil)）："
            + reasons.joined(separator: "；"))
        if let previewFallback {
            return (previewFallback, true)
        }
        return nil
    }

    /// Car catalogue search (qishui-music-api catalog.cjs
    /// search shape) -> track id whose title matches and
    /// whose artist overlaps. Public read: client_token +
    /// common_params.user_id, no cookie.
    static func carSearchTrack(
        title: String, artist: String,
        preferredID: String? = nil,
        clientToken: String, userID: String?,
        credential: CarCredential? = nil
    ) async -> (id: String, url: URL?, playerInfoURL: URL?,
                previewURL: URL?,
                previewPlayerInfoURL: URL?)? {
        // Title alone first, then title+artist. Beta24: the
        // caller drives identity (client_token+user_id,
        // ticket-signed, anonymous as separate attempts) so
        // a preview-only answer under one identity never
        // blocks the full track under another. With a
        // credential the search itself is ticket-guard
        // signed (access-token=ticket + guard headers).
        var queries = [title]
        if !artist.isEmpty { queries.append(title + " " + artist) }
        let uids: [String?] = [userID]
        var fallback: (id: String, url: URL?,
                       playerInfoURL: URL?, previewURL: URL?,
                       previewPlayerInfoURL: URL?)?
        for query in queries {
            for uid in uids {
                var components = URLComponents(
                    string: "https://open.douyin.com/api/luna/v1/"
                        + "platform/search/")!
                components.queryItems = carQueryItems()
                let searchID = UUID().uuidString.lowercased()
                var common: [String: Any] = [:]
                if let uid { common["user_id"] = uid }
                var request = URLRequest(url: components.url!)
                request.httpMethod = "POST"
                request.setValue("application/json",
                                 forHTTPHeaderField: "Content-Type")
                if let credential,
                   let guardHeaders = carGuardHeaders(
                       credential: credential, path: "/search/",
                       accessToken: clientToken) {
                    for (key, value) in guardHeaders {
                        request.setValue(value,
                                         forHTTPHeaderField: key)
                    }
                } else {
                    request.setValue(clientToken,
                                     forHTTPHeaderField: "access-token")
                }
                request.httpBody = try? JSONSerialization.data(
                    withJSONObject: [
                        "q": query, "cursor": "0",
                        "search_id": searchID,
                        "from_search_id": searchID,
                        "search_method": "input",
                        "search_type": "track",
                        "search_scene": "normal",
                        "scene_name": "search",
                        "ab_param": "",
                        "last_viewed_media": [String: Any](),
                        "common_params": common,
                    ])
                guard let (data, _) = try? await fetchCar(request)
                else { continue }
                guard let hit = parseCarSearchTrack(
                          data, title: title, artist: artist,
                          preferredID: preferredID)
                else {
                    let errNo = (try? JSONSerialization.jsonObject(
                        with: data) as? [String: Any])?["err_no"]
                        as? NSNumber
                    if let errNo, errNo.intValue != 0 {
                        await logFailure(
                            "汽水车机搜索被拒 err_no="
                            + "\(errNo.intValue)（签名="
                            + "\(credential != nil)）")
                    }
                    continue
                }
                if hit.url != nil || hit.playerInfoURL != nil {
                    return hit
                }
                if fallback == nil,
                   hit.previewURL != nil
                       || hit.previewPlayerInfoURL != nil {
                    fallback = hit
                    continue
                }
                if fallback == nil { fallback = hit }
            }
        }
        return fallback
    }

    static func parseCarSearchTrack(
        _ data: Data, title: String, artist: String,
        preferredID: String? = nil
    ) -> (id: String, url: URL?, playerInfoURL: URL?,
          previewURL: URL?, previewPlayerInfoURL: URL?)? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let inner = root["data"] as? [String: Any],
              let groups = inner["result_groups"] as? [[String: Any]]
        else { return nil }
        let wantedTitle = PlaybackSourceMatcher.normalized(title)
        let wantedArtist = PlaybackSourceMatcher.normalized(artist)
        // Rank: same id as the playlist track > exact title +
        // artist > exact title > title prefix + artist.
        var best: (rank: Int, id: String, url: URL?,
                   playerInfoURL: URL?, previewURL: URL?,
                   previewPlayerInfoURL: URL?)?
        for group in groups {
            for item in (group["data"] as? [[String: Any]]) ?? [] {
                let entity = (item["entity"] as? [String: Any])?["track"]
                    as? [String: Any]
                let track = (entity?["track_entity"] as? [String: Any])
                    ?? entity
                guard let track else { continue }
                let base = track["base_info"] as? [String: Any]
                let id = (base?["id"] as? String)
                    ?? (base?["id"] as? NSNumber)?.stringValue
                    ?? (track["id"] as? String)
                guard let id, !id.isEmpty else { continue }
                let name = (base?["name"] as? String)
                    ?? (base?["title"] as? String) ?? ""
                let normalizedName =
                    PlaybackSourceMatcher.normalized(name)
                // Artist lives in related_info.artist_links[]
                // (2026-12-25 probe); display/related
                // artist_name are usually absent, which made
                // the old check pass for any same-title track.
                let related = track["related_info"] as? [String: Any]
                let display = track["display_info"] as? [String: Any]
                var artistNames = [
                    display?["artist_name"] as? String,
                    related?["artist_name"] as? String,
                ].compactMap { $0 }
                for link in (related?["artist_links"]
                                as? [[String: Any]]) ?? [] {
                    if let linkName = link["name"] as? String {
                        artistNames.append(linkName)
                    }
                }
                let artistMatch = !wantedArtist.isEmpty
                    && artistNames.contains {
                        let candidate =
                            PlaybackSourceMatcher.normalized($0)
                        return !candidate.isEmpty
                            && (candidate.contains(wantedArtist)
                                || wantedArtist.contains(candidate))
                    }
                let exactTitle = normalizedName == wantedTitle
                let prefixTitle = !wantedTitle.isEmpty
                    && (normalizedName.hasPrefix(wantedTitle)
                        || wantedTitle.hasPrefix(normalizedName))
                let rank: Int
                if let preferredID, id == preferredID {
                    rank = 0
                } else if exactTitle && artistMatch {
                    rank = 1
                } else if exactTitle && wantedArtist.isEmpty {
                    rank = 2
                } else if prefixTitle && artistMatch {
                    rank = 3
                } else if exactTitle {
                    rank = 4
                } else {
                    continue
                }
                if let current = best, current.rank <= rank {
                    continue
                }
                // Only parse this track, never the whole
                // response, so another song's address can
                // never be picked up.
                let trackData = try? JSONSerialization.data(
                    withJSONObject: track)
                // Beta24: full and preview kept apart — a
                // plaintext preview must never masquerade as
                // the full track (Beta23 played 1 minute).
                let fullURL = trackData.flatMap {
                    parseCarPlayableURL($0, fullOnly: true)
                }
                let anyURL = trackData.flatMap {
                    parseCarPlayableURL($0)
                }
                let fullInfo = trackData.flatMap {
                    parseCarPlayerInfoURL($0, fullOnly: true)
                }
                let anyInfo = trackData.flatMap {
                    parseCarPlayerInfoURL($0)
                }
                best = (rank: rank, id: id, url: fullURL,
                        playerInfoURL: fullInfo,
                        previewURL: anyURL == fullURL
                            ? nil : anyURL,
                        previewPlayerInfoURL: anyInfo == fullInfo
                            ? nil : anyInfo)
                if rank == 0 { break }
            }
            if best?.rank == 0 { break }
        }
        guard let best else { return nil }
        return (id: best.id, url: best.url,
                playerInfoURL: best.playerInfoURL,
                previewURL: best.previewURL,
                previewPlayerInfoURL: best.previewPlayerInfoURL)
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
        // Scalar playability/commerce flags (vip, can_play…)
        // so a preview-only answer can be told apart from a
        // signing failure in the shared log. No URLs/ids.
        var flags: [String] = []
        func collectFlags(_ node: Any, depth: Int) {
            guard depth < 8, flags.count < 14 else { return }
            if let dict = node as? [String: Any] {
                for key in ["media_state", "commerce_info",
                            "risk_info"] {
                    if let sub = dict[key] as? [String: Any] {
                        for (name, value) in sub.sorted(
                            by: { $0.key < $1.key }) {
                            if let number = value as? NSNumber {
                                flags.append(
                                    "\(key).\(name)=\(number.stringValue)")
                            } else if let flag = value as? Bool {
                                flags.append("\(key).\(name)=\(flag)")
                            }
                        }
                    }
                }
                for value in dict.values {
                    collectFlags(value, depth: depth + 1)
                }
            } else if let array = node as? [Any] {
                array.forEach { collectFlags($0, depth: depth + 1) }
            }
        }
        collectFlags(root, depth: 0)
        let errNo = (root["err_no"] as? NSNumber)?.intValue
        return "err_no=\(errNo.map(String.init) ?? "无") "
            + "track_entity键=[\(entityKeys.joined(separator: ","))] "
            + "player_info=\(playerInfo) video_model=\(videoModel) "
            + "播放地址条目=\(mainURLs) 其中加密=\(encrypted) "
            + "url_player_info=\(playerInfoURLs)"
            + (flags.isEmpty ? ""
               : " 标志=[\(flags.joined(separator: ","))]")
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

    /// GetPlayInfo payload duration in seconds
    /// (`Result.Data.Duration` / PlayInfoList entry), nil
    /// when the payload carries none.
    static func playInfoDurationSeconds(_ data: Data) -> Double? {
        guard let root = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        var found: Double?
        func walk(_ node: Any, depth: Int) {
            guard depth < 12, found == nil else { return }
            if let dict = node as? [String: Any] {
                if dict["PlayInfoList"] != nil
                    || dict["MainPlayUrl"] != nil,
                   let duration = (dict["Duration"] as? NSNumber)?
                       .doubleValue, duration > 0 {
                    found = duration
                    return
                }
                for value in dict.values {
                    walk(value, depth: depth + 1)
                }
            } else if let array = node as? [Any] {
                for value in array {
                    walk(value, depth: depth + 1)
                }
            }
        }
        walk(root, depth: 0)
        return found
    }

    /// A resolved stream much shorter than the track is a
    /// preview clip, not the full song (Beta23: 193s track,
    /// 60s stream). Unknown track duration never rejects —
    /// short songs are legitimate.
    static func isPreviewDuration(
        _ seconds: Double, expectedDurationMS: Int
    ) -> Bool {
        guard expectedDurationMS > 120_000 else { return false }
        return seconds * 1000 < Double(expectedDurationMS) * 0.8
    }

    /// `url_player_info` inside a car player_info variant
    /// (full before preview), including inside stringified
    /// JSON such as video_model.
    static func parseCarPlayerInfoURL(_ data: Data,
                                      fullOnly: Bool = false) -> URL? {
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
        return fullOnly ? full : (full ?? preview)
    }

    /// Plain (unencrypted) playable URL inside player_info,
    /// full before preview, highest bitrate first, main
    /// before backup. The real payload nests the list inside
    /// `video_model_info.video_model`, a JSON *string*, and
    /// main_url itself may be base64 — both are decoded
    /// here (Beta20; Beta19 only handled the stringified
    /// model and dropped base64 addresses).
    static func parseCarPlayableURL(_ data: Data,
                                    fullOnly: Bool = false) -> URL? {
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
                if !isEncryptedCarEntry(dict),
                   !(fullOnly && inPreview) {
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
        // Beta21 漫游真机一首播不了：PC feed 请求回异常，
        // 且 PC id 进车机 mget 常无 player_info。有车机票据
        // 时车机 feed 优先（client_token + luna_user_id，
        // 曲目是车机原生 id、能直接取链）；PC feed 带网页
        // 登录态兜底（网页登录照常参与播放，不做分离）。
        let hasCarTicket = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQishuiCookie ?? "")
            .keys.contains { $0.hasPrefix("luna_") }
        if hasCarTicket,
           let tracks = await carRoamingTracks(body: body),
           !tracks.isEmpty {
            rememberRoamingBatch(tracks)
            return tracks
        }
        if hasCarTicket {
            reasons.append("车机 feed/song-tab 无歌曲")
        }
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
        // No car ticket: anonymous car feed as last resort.
        if !hasCarTicket,
           let tracks = await carRoamingTracks(body: body),
           !tracks.isEmpty {
            rememberRoamingBatch(tracks)
            return tracks
        }
        if !hasCarTicket {
            reasons.append("车机 feed/song-tab 无歌曲")
        }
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
        guard let (tokenData, _) = try? await fetchCar(
                URLRequest(url: tokenComponents.url!)),
              let tokenRoot = try? JSONSerialization.jsonObject(
                with: tokenData) as? [String: Any],
              let token = tokenRoot["client_token"] as? String
        else { return nil }
        var payload = body
        let fields = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQishuiCookie ?? "")
        // common_params.user_id is the account id from
        // /me/info/ (luna_user_id), NOT luna_open_id — the
        // open id made the feed answer like a stranger.
        if let userID = fields["luna_user_id"] {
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
        guard let (data, _) = try? await fetchCar(request)
        else {
            await logFailure("汽水车机漫游 feed 请求失败")
            return nil
        }
        let tracks = parseRoaming(data)
        if tracks?.isEmpty != false {
            let errNo = (try? JSONSerialization.jsonObject(
                with: data) as? [String: Any])?["err_no"]
                as? NSNumber
            await logFailure(
                "汽水车机漫游 feed 无歌曲（err_no="
                + "\(errNo?.intValue.description ?? "无")，"
                + "\(data.count)字节，有user_id="
                + "\(fields["luna_user_id"] != nil)）")
        }
        return tracks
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
                + "pc/me 必然 1000016；请到登录页用网页登录重新登录")
        }
        await logInfo(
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
        var douyinHandle: String?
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
            if douyinHandle == nil {
                douyinHandle = string(dict, [
                    "unique_id", "douyin_id", "short_id",
                    "display_id",
                ])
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
            signature: nil,
            accountHandle: douyinHandle.map {
                String(localized: "抖音号 \($0)")
            })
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

    /// Play reporting, three channels (official-client
    /// channel table cross-checked 2026-12-26 against
    /// CurrentMusicX #416 and the libresoda/myMusic protocol
    /// notes; AGPL sources, shapes only, reimplemented):
    ///
    /// 1. Recently played: POST /luna/me/recently-played
    ///    `{track_ids:[id]}` at play start, PC identity,
    ///    verified by native readback (Beta32; measured
    ///    landing in qishui-api's write round). This is
    ///    history, NOT play count or listening duration —
    ///    Beta34 device log proved it lands for most tracks
    ///    while 次数/时长 never moved, because channels
    ///    2/3 below were missing entirely. That was missing
    ///    code, not the PC route being impossible.
    /// 2. Listening duration: applog events to
    ///    mcs.zijieapi.com/v1/json (audio_play at start;
    ///    audio_over + audio_finish + player_metrics(finish)
    ///    with played milliseconds at finish). Not a signed
    ///    endpoint; identity rides in the envelope
    ///    (caller/user/header/events, user_id + the same
    ///    PC device_id as the business requests).
    /// 3. Play count: POST /luna/pc/action
    ///    `{actions:[{action_type:"play",...}]}`. Official
    ///    client signs this (x-helios/x-medusa) and Pinely
    ///    has no PC signer, and the endpoint answers 200
    ///    with no status_code even anonymous (probed
    ///    2026-12-25), so a 200 here is logged as sent,
    ///    never as counted — whether Soda credits the play
    ///    is only visible in the Soda app.
    private nonisolated(unsafe) static var lastSodaReport: (trackID: String,
                                        at: Date)?
    private static let sodaReportLock = NSLock()

    static func reportPlayStart(ref: PlatformTrackRef) async {
        await enqueueSodaReport(trackID: ref.trackID, seconds: 0)
        await sendSodaApplog(
            events: [applogEvent("audio_play",
                                 trackID: ref.trackID,
                                 params: [:])],
            isPlaying: true,
            label: "开播", trackID: ref.trackID, seconds: 0)
        await reportSodaPlayAction(trackID: ref.trackID)
    }

    struct SodaReportEntry: Codable, Equatable {
        var id = UUID()
        var trackID: String
        var seconds: Int
        /// Beta35: bounded retries. One track
        /// (7563886965283900194) never lands in readback and
        /// sat in the outbox re-logging 未生效 on every
        /// play (device log 2026-12-26); after
        /// `sodaReportMaxAttempts` it is dropped with one
        /// final warning instead of spamming forever.
        var attempts: Int = 0

        private enum CodingKeys: String, CodingKey {
            case id, trackID, seconds, attempts
        }
        init(id: UUID = UUID(), trackID: String, seconds: Int,
             attempts: Int = 0) {
            self.id = id
            self.trackID = trackID
            self.seconds = seconds
            self.attempts = attempts
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
            trackID = try c.decode(String.self, forKey: .trackID)
            seconds = (try? c.decode(Int.self, forKey: .seconds)) ?? 0
            attempts = (try? c.decode(Int.self, forKey: .attempts)) ?? 0
        }
    }
    static let sodaReportMaxAttempts = 3
    private static let sodaOutboxKey = "sodaPlayReportOutbox.v1"
    private static let sodaOutboxLock = NSLock()

    static func reportPlayFinish(ref: PlatformTrackRef,
                                 seconds: Int) async {
        guard seconds >= 5, !ref.trackID.isEmpty else { return }
        // Duration applog fires on every finish, start
        // write or not — it is the only channel carrying
        // listened seconds.
        let playedMS = seconds * 1000
        let totalSeconds = Double(ref.durationMS ?? 0) / 1000
        let pct = totalSeconds > 0
            ? min(1, Double(playedMS) / (totalSeconds * 1000)) : 0
        await sendSodaApplog(events: [
            applogEvent("audio_over", trackID: ref.trackID,
                        params: ["duration": playedMS,
                                 "duration_pct": pct,
                                 "audio_over_status": "finished"]),
            applogEvent("audio_finish", trackID: ref.trackID,
                        params: ["duration": playedMS,
                                 "duration_pct": pct,
                                 "audio_finish_status": "finished",
                                 "foreground_dur": playedMS,
                                 "background_dur": 0,
                                 "is_lyrics_move": 0,
                                 "is_progress_bar_move": 0]),
            applogEvent("player_metrics", trackID: ref.trackID,
                        params: ["type": "finish",
                                 "engine_version": "v4",
                                 "cost": playedMS,
                                 "duration": totalSeconds,
                                 "extra_data": ""]),
        ], isPlaying: false, label: "时长",
           trackID: ref.trackID, seconds: seconds)
        // Recently-played: start already wrote this play; a
        // finish write would just re-head the same row.
        // Only backfill when the start write never happened
        // (e.g. resumed session).
        sodaReportLock.lock()
        let last = lastSodaReport
        sodaReportLock.unlock()
        if let last, last.trackID == ref.trackID,
           Date().timeIntervalSince(last.at) < 3600 {
            await flushSodaReportOutbox()
            return
        }
        await enqueueSodaReport(trackID: ref.trackID,
                                seconds: seconds)
    }

    // MARK: Applog (listening duration)

    /// One applog event; params travel as a JSON string.
    static func applogEvent(
        _ name: String, trackID: String, params: [String: Any],
        at date: Date = Date()
    ) -> [String: Any] {
        var merged: [String: Any] = [
            "group_type": "track", "group_id": trackID,
            "media_type": "track",
        ]
        for (key, value) in params { merged[key] = value }
        let paramsJSON = (try? JSONSerialization.data(
            withJSONObject: merged))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return ["event": name, "params": paramsJSON,
                "time": Int(date.timeIntervalSince1970)]
    }

    /// Applog envelope carrying account + device identity;
    /// without user_id the events cannot be credited to
    /// the account's listening duration.
    static func applogBody(
        deviceID: String, userID: String, isPlaying: Bool,
        events: [[String: Any]]
    ) -> [String: Any] {
        let custom: [String: Any] = [
            "pc_channel": "official",
            "is_playing": isPlaying ? 1 : 0,
            "background_type": "foreground",
        ]
        let customJSON = (try? JSONSerialization.data(
            withJSONObject: custom))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let loggedIn = !userID.isEmpty
        return [
            "caller": "luna.desktop.client",
            "user": [
                "user_unique_id": deviceID, "user_type": 12,
                "user_id": userID, "user_is_auth": loggedIn,
                "user_is_login": loggedIn, "device_id": deviceID,
            ] as [String: Any],
            "header": [
                "app_id": "386088", "app_channel": "official",
                "channel": "official", "pc_channel": "official",
                "app_version": pcClientVersion,
                "os_name": "windows", "os_version": "Windows 10",
                "ab_version": "", "resolution": "",
                "custom": customJSON,
            ] as [String: Any],
            "events": events,
        ]
    }

    /// Play-count action body (official shape).
    static func playActionBody(trackID: String) -> [String: Any] {
        ["actions": [[
            "action_type": "play", "item_type": "track",
            "item_id": trackID, "scene_name": "",
            "queue_type": "", "sub_queue_type": "",
            "is_collected": false, "need_report_feed": false,
            "feed_request_id": "", "is_listen_video": false,
        ] as [String: Any]]]
    }

    /// status_info message text, for failure logs (the
    /// envelope that answered the stuck track carried
    /// only status_info; Beta34 logged field names only,
    /// hiding the actual reason).
    static func statusInfoMessage(_ data: Data) -> String? {
        guard let root = (try? JSONSerialization.jsonObject(
            with: data)) as? [String: Any] else { return nil }
        if let info = root["status_info"] as? String,
           !info.isEmpty { return info }
        if let info = root["status_info"] as? [String: Any] {
            for key in ["message", "msg", "status_msg", "desc"] {
                if let text = info[key] as? String,
                   !text.isEmpty { return text }
            }
            if let code = (info["code"] as? NSNumber)?.intValue {
                return "code=\(code)"
            }
        }
        return nil
    }

    private nonisolated(unsafe) static var cachedSodaUserID:
        (account: String, userID: String)?

    /// Account user_id for applog identity, from pc/me,
    /// cached per signed-in account.
    private static func sodaUserID() async -> String {
        guard let cookie = PlatformAccountStore.storedQishuiCookie
        else { return "" }
        let account = PlatformAccountStore.qishuiAccountID(cookie)
        sodaReportLock.lock()
        let cached = cachedSodaUserID
        sodaReportLock.unlock()
        if let cached, cached.account == account {
            return cached.userID
        }
        var components = URLComponents(
            string: "https://api.qishui.com/luna/pc/me")!
        components.queryItems = baseQueryItems()
        guard let url = components.url,
              let data = try? await fetch(url),
              let userID = parseUserID(data), !userID.isEmpty
        else { return "" }
        sodaReportLock.lock()
        cachedSodaUserID = (account, userID)
        sodaReportLock.unlock()
        return userID
    }

    private static func applogDeviceID() -> String {
        if let device = storedPCDevice { return device.id }
        let key = "qishuiApplogFallbackDID"
        if let saved = UserDefaults.standard.string(forKey: key),
           !saved.isEmpty { return saved }
        let seed = Int64(Date().timeIntervalSince1970 * 1000)
            % 10_000_000_000_000
        let did = "100000" + String(format: "%013lld", seed)
        UserDefaults.standard.set(did, forKey: key)
        return did
    }

    private static func sendSodaApplog(
        events: [[String: Any]], isPlaying: Bool, label: String,
        trackID: String, seconds: Int
    ) async {
        guard PlatformAccountStore.storedQishuiCookie != nil
        else { return }
        let body = applogBody(deviceID: applogDeviceID(),
                              userID: await sodaUserID(),
                              isPlaying: isPlaying, events: events)
        guard let data = try? JSONSerialization.data(
            withJSONObject: body) else { return }
        var request = URLRequest(url: URL(
            string: "https://mcs.zijieapi.com/v1/json")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.httpBody = data
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        let stub = Insecure.MD5.hash(data: data)
            .map { String(format: "%02X", $0) }.joined()
        request.setValue(stub, forHTTPHeaderField: "X-SS-STUB")
        do {
            let (_, response) = try await URLSession.shared
                .data(for: request)
            let http = (response as? HTTPURLResponse)?.statusCode
            if let http, (200..<300).contains(http) {
                await logInfo(
                    "汽水听歌\(label)已上报 applog track=\(trackID)"
                    + (seconds > 0 ? " 秒数\(seconds)" : "")
                    + "（是否计入官方时长看汽水音乐 App）")
            } else {
                await logFailure(
                    "汽水听歌\(label)上报失败 applog HTTP "
                    + "\(http.map(String.init) ?? "无") "
                    + "track=\(trackID)")
            }
        } catch {
            await logFailure(
                "汽水听歌\(label)上报失败 applog："
                + error.localizedDescription)
        }
    }

    private static func reportSodaPlayAction(
        trackID: String
    ) async {
        guard PlatformAccountStore.storedQishuiCookie != nil,
              !trackID.isEmpty else { return }
        do {
            let data = try await post(
                path: "pc/action",
                body: playActionBody(trackID: trackID))
            if let code = statusCode(data), code != 0 {
                await logFailure(
                    "汽水播放计数上报被拒 pc/action "
                    + "status_code=\(code) track=\(trackID)"
                    + (statusInfoMessage(data).map { " \($0)" }
                       ?? ""))
            } else {
                // No signer: a 200 proves nothing (anonymous
                // gets the same), so say sent, not counted.
                await logInfo(
                    "汽水播放计数已发送 pc/action track=\(trackID)"
                    + "（无官方签名，是否计数看汽水音乐 App）")
            }
        } catch {
            await logFailure(
                "汽水播放计数上报失败 pc/action："
                + error.localizedDescription)
        }
    }

    private static func enqueueSodaReport(
        trackID: String, seconds: Int
    ) async {
        guard !trackID.isEmpty else { return }
        guard let cookie = PlatformAccountStore.storedQishuiCookie
        else {
            await logFailure("汽水最近播放上报跳过：未登录 track=\(trackID)")
            return
        }
        let fields = PlatformAccountStore.cookieFields(cookie)
        if fields["sessionid"] == nil, fields["sessionid_ss"] == nil {
            await logFailure(
                "汽水最近播放上报：无 sessionid（只有车机凭证），"
                + "接口必回1000016，请扫码登录重登")
        }
        sodaReportLock.lock()
        lastSodaReport = (trackID, Date())
        sodaReportLock.unlock()
        sodaOutboxLock.lock()
        var entries = loadSodaOutbox()
            .filter { $0.trackID != trackID }
        entries.append(SodaReportEntry(trackID: trackID,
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
        var bumped: [UUID: Int] = [:]
        for entry in entries {
            do {
                let data = try await post(
                    path: "me/recently-played",
                    body: recentlyPlayedBody(trackID: entry.trackID,
                                             seconds: entry.seconds))
                let code = statusCode(data)
                guard code == nil || code == 0 else {
                    bumped[entry.id] = entry.attempts + 1
                    await logFailure(
                        "汽水最近播放上报被拒 track=\(entry.trackID) "
                        + "status_code=\(code!)"
                        + (statusInfoMessage(data).map { " \($0)" }
                           ?? "")
                        + "，待重试")
                    continue
                }
                // Verify it landed in recently-played, read
                // back natively with the same PC identity
                // (the web bridge can answer from a stale
                // page session).
                let rows = await recentPlayedTrackIDsNative()
                guard rows.contains(entry.trackID) else {
                    let attempts = entry.attempts + 1
                    bumped[entry.id] = attempts
                    await logFailure(
                        "汽水最近播放上报未生效 track=\(entry.trackID) "
                        + "status_code=\(code.map(String.init) ?? "无")"
                        + (statusInfoMessage(data)
                           .map { " status_info=\($0)" } ?? "")
                        + " 响应\(data.count)字节"
                        + " 回读\(rows.count)首无此曲"
                        + (attempts >= sodaReportMaxAttempts
                           ? "，重试\(attempts)次仍不落地，放弃这条"
                           : "，待重试"))
                    continue
                }
                done.insert(entry.id)
                await logInfo(
                    "汽水最近播放上报成功 track=\(entry.trackID)")
            } catch {
                bumped[entry.id] = entry.attempts + 1
                await logFailure(
                    "汽水最近播放上报失败 track=\(entry.trackID)："
                    + error.localizedDescription + "，待重试")
            }
        }
        if !done.isEmpty || !bumped.isEmpty {
            sodaOutboxLock.lock()
            var remaining = loadSodaOutbox()
                .filter { !done.contains($0.id) }
            for index in remaining.indices {
                if let attempts = bumped[remaining[index].id] {
                    remaining[index].attempts = attempts
                }
            }
            remaining.removeAll {
                $0.attempts >= sodaReportMaxAttempts }
            saveSodaOutbox(remaining)
            sodaOutboxLock.unlock()
        }
    }

    /// Pure body builder (testable). Measured shape is
    /// exactly `{track_ids:[id]}` — invented duration fields
    /// made Beta31's write land nowhere.
    static func recentlyPlayedBody(trackID: String,
                                   seconds: Int = 0) -> [String: Any] {
        ["track_ids": [trackID]]
    }

    /// Native readback of recently-played track ids with the
    /// PC client identity (report verification only).
    private static func recentPlayedTrackIDsNative() async
        -> [String] {
        var components = URLComponents(
            string: "https://api.qishui.com/luna/me/recently-played")!
        components.queryItems = pcClientQueryItems() + [
            .init(name: "cursor", value: "0"),
            .init(name: "count", value: "100"),
        ]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.setValue(
            "LunaPC/\(pcClientVersion)(452316191)",
            forHTTPHeaderField: "User-Agent")
        guard let data = try? await fetch(request) else {
            return []
        }
        return parseRecentPlays(data).map { $0.ref.trackID }
    }

    private static func post(path: String,
                             body: [String: Any]) async throws -> Data {
        var components = URLComponents(
            string: "https://api.qishui.com/luna/\(path)")!
        // Beta32: PC client identity, not the empty-device
        // web query — the session now comes from PC scan
        // login and the write must present as that client.
        components.queryItems = pcClientQueryItems()
        guard let url = components.url else { throw ClientError.badResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body)
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        request.setValue(
            "LunaPC/\(pcClientVersion)(452316191)",
            forHTTPHeaderField: "User-Agent")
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
        // Beta26: truly cookie-free — the shared session's
        // cookie storage would re-attach the web-login
        // session this retry exists to escape.
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        let (data, response) = try await URLSession(
            configuration: config).data(for: request)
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
            await logInfo(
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

    private static func fetch(_ request: URLRequest,
                              logsFailure: Bool = true) async throws -> Data {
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
            // Beta36: multi-shape callers (lyrics) log one
            // combined failure themselves; a warning per
            // shape would read as several failures.
            if logsFailure {
                await logFailure(
                    "汽水音乐请求失败：\(error.localizedDescription)")
            }
            throw error
        }
    }

    private static func logFailure(_ message: String) async {
        await MainActor.run {
            RunLogStore.shared.log(message, level: .warning,
                                   category: "qishui")
        }
    }

    /// Beta35: successes/diagnostics are info, not warning.
    /// logFailure was the only helper, so every 汽水 line —
    /// 整曲取链成功 / 已解密 / 上报成功 included — showed
    /// as 警告 and the log looked like all failures.
    private static func logInfo(_ message: String) async {
        await MainActor.run {
            RunLogStore.shared.log(message, level: .info,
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
            extra: {
                var extra: [String: String] = [:]
                if let mediaType { extra["mediaType"] = mediaType }
                // Beta26: long-press 查看专辑/查看歌手 need ids,
                // not just names.
                if let albumID = album.flatMap({
                    idString($0, ["id", "album_id"])
                }) { extra["albumID"] = albumID }
                let artistIDs = (dict["artists"] as? [[String: Any]] ?? [])
                    .compactMap { idString($0, ["id", "artist_id"]) }
                if !artistIDs.isEmpty {
                    extra["artistIDs"] = artistIDs.joined(separator: ",")
                }
                return extra.isEmpty ? nil : extra
            }())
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
        // Beta26: seo_track payloads embed other songs
        // (album/artist/chart shelves); a whole-payload DFS
        // can return another track's player info. Prefer
        // track_player.url_player_info, fall back to DFS.
        if let dict = object as? [String: Any] {
            for container in [dict, dict["data"] as? [String: Any] ?? [:]] {
                if let player = container["track_player"] as? [String: Any],
                   let raw = player["url_player_info"] as? String,
                   let url = URL(string: raw) {
                    return url
                }
            }
        }
        return findString(in: object, keys: [
            "url_player_info", "URLPlayerInfo", "player_info_url",
            "urlPlayerInfo",
        ]).flatMap { URL(string: $0) }
    }

    /// Beta26 h5 preview markers (probed live 2026-12-25):
    /// VIP tracks answered anonymously carry
    /// label_info.only_vip_playable=true and track_player
    /// pointing at the preview entity (media_id ==
    /// preview.vid, video_model_type=2), while free tracks
    /// point at the track itself (type=1). Duration alone
    /// misses previews of short tracks, so check markers.
    static func h5PreviewMarker(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { return false }
        var marker = false
        func walk(_ node: Any, depth: Int) {
            guard depth < 12, !marker else { return }
            if let dict = node as? [String: Any] {
                if let player = dict["track_player"] as? [String: Any] {
                    if (player["video_model_type"] as? NSNumber)?
                        .intValue == 2 {
                        marker = true
                        return
                    }
                    if let mediaID = idString(player, ["media_id"]),
                       let preview = dict["preview"] as? [String: Any],
                       let vid = idString(preview, ["vid", "id"]),
                       mediaID == vid {
                        marker = true
                        return
                    }
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let array = node as? [Any] {
                for value in array { walk(value, depth: depth + 1) }
            }
        }
        walk(object, depth: 0)
        return marker
    }

    /// One resolved stream. `playAuth` non-nil means the
    /// bytes at `url` are CENC ciphertext and must go through
    /// `materialize` (download + decrypt to a local file)
    /// before AVPlayer sees them — Beta31 skipped that and
    /// full tracks would not play at all.
    struct PlayableStream: Equatable {
        var url: URL
        var playAuth: String?
    }

    /// Finds a playable stream. Beta17 真修： the GetPlayInfo
    /// payload behind `url_player_info` carries
    /// `Result.Data.PlayInfoList[]` with `MainPlayUrl` per
    /// bitrate (verified live 2026-12-25 on a roaming track) —
    /// the old parser only looked for `main_url`, so every Soda
    /// track that reached this stage failed with no playable
    /// URL. Highest bitrate wins (encrypted entries included,
    /// with their PlayAuth); then `main_url` (plain or
    /// base64, as Douyin play-info payloads use) when the
    /// payload carries no spade_a; then any https
    /// audio-looking URL.
    static func parsePlayableStream(_ data: Data)
        -> PlayableStream? {
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        if let playInfo = bestPlayInfoStream(in: object) {
            return playInfo
        }
        // A bare main_url beside a spade_a is ciphertext
        // without its key in hand here — never hand it out
        // as if plain.
        let hasSpade = findString(
            in: object, keys: ["spade_a", "PlayAuth",
                               "play_auth"]) != nil
        if !hasSpade,
           let main = findString(in: object, keys: ["main_url", "mainUrl",
                                                     "MainPlayUrl",
                                                     "BackupPlayUrl"]) {
            if let url = decodePlayableURLString(main) {
                return PlayableStream(url: url, playAuth: nil)
            }
        }
        var found: URL?
        walkStrings(in: object) { value in
            guard found == nil, value.hasPrefix("https://") else { return }
            let lower = value.lowercased()
            // Beta26: url_player_info is a GetPlayInfo JSON
            // endpoint whose query carries stream_type=eaudio;
            // the old bare "audio" rule returned that API URL
            // as if it were the stream, so h5 never actually
            // followed it and the web-login cookie never got
            // a chance at the full track. Only real audio
            // file extensions count, never GetPlayInfo.
            if (lower.contains(".m4a") || lower.contains(".mp3"))
                && !lower.contains("action=getplayinfo")
                && !lower.contains("vod-luna.douyin.com") {
                found = URL(string: value)
            }
        }
        return found.map { PlayableStream(url: $0, playAuth: nil) }
    }

    /// Plain-URL view of `parsePlayableStream` for callers
    /// that cannot decrypt (car channel): encrypted entries
    /// answer nil instead of ciphertext AVPlayer chokes on.
    static func parsePlayableURL(_ data: Data) -> URL? {
        guard let stream = parsePlayableStream(data),
              stream.playAuth == nil else { return nil }
        return stream.url
    }

    /// Highest-bitrate `MainPlayUrl` in any `PlayInfoList`
    /// (or snake_case `play_info_list`) in the payload, with
    /// its PlayAuth when the entry is CENC-encrypted. An
    /// entry with a non-empty EncryptionMethod but no
    /// PlayAuth is unusable and skipped; a plain entry at
    /// the same bitrate beats an encrypted one.
    static func bestPlayInfoStream(in node: Any)
        -> PlayableStream? {
        var best: (bitrate: Int, stream: PlayableStream)?
        func consider(_ entry: [String: Any]) {
            let raw = (entry["MainPlayUrl"] as? String)
                ?? (entry["main_play_url"] as? String)
                ?? (entry["BackupPlayUrl"] as? String)
                ?? (entry["backup_play_url"] as? String)
            guard let raw, let url = URL(string: raw),
                  url.scheme == "https" else { return }
            let playAuth = ((entry["PlayAuth"] as? String)
                ?? (entry["play_auth"] as? String))?
                .trimmingCharacters(in: .whitespaces)
            let encryption = (entry["EncryptionMethod"] as? String)
                ?? (entry["encryption_method"] as? String) ?? ""
            let auth: String? = (playAuth?.isEmpty == false)
                ? playAuth : nil
            guard auth != nil || encryption.isEmpty else { return }
            let bitrate = ((entry["Bitrate"] as? NSNumber)
                ?? (entry["bitrate"] as? NSNumber))?.intValue ?? 0
            let stream = PlayableStream(url: url, playAuth: auth)
            if let current = best {
                if bitrate < current.bitrate { return }
                if bitrate == current.bitrate,
                   current.stream.playAuth == nil { return }
            }
            best = (bitrate, stream)
        }
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                for key in ["PlayInfoList", "play_info_list"] {
                    if let list = dict[key] as? [[String: Any]] {
                        list.forEach(consider)
                    }
                }
                dict.values.forEach(walk)
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(node)
        return best?.stream
    }

    /// Turns a resolved stream into something AVPlayer can
    /// play: plain streams pass through; CENC streams are
    /// downloaded, decrypted with their PlayAuth, and cached
    /// as a local .m4a (reused while the signed URL matches).
    static func materialize(
        _ stream: PlayableStream, trackID: String,
        userAgent: String?
    ) async throws -> URL {
        guard let playAuth = stream.playAuth else {
            return stream.url
        }
        // Beta33: validate the key before downloading the
        // whole ciphertext; a bad PlayAuth used to cost a
        // full download on every fallback leg.
        guard SodaAudioDecryptor.key(
            fromPlayAuth: playAuth) != nil else {
            await logFailure(
                "汽水PlayAuth解不出密钥 head="
                + SodaAudioDecryptor.playAuthHead(playAuth)
                + " 长度\(playAuth.count)")
            throw SodaAudioDecryptor.DecryptError.badPlayAuth
        }
        let digest = SHA256.hash(
            data: Data((stream.url.absoluteString + playAuth)
                .utf8))
        let stamp = digest.map { String(format: "%02x", $0) }
            .joined().prefix(16)
        let directory = FileManager.default.urls(
            for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PinelySodaDecrypted",
                                    isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(
            "\(trackID)-\(stamp).m4a")
        if let attributes = try? FileManager.default
            .attributesOfItem(atPath: file.path),
           let size = attributes[.size] as? NSNumber,
           size.intValue > 0 {
            return file
        }
        var request = URLRequest(url: stream.url)
        request.timeoutInterval = 60
        request.setValue("https://qishui.douyin.com/",
                         forHTTPHeaderField: "Referer")
        request.setValue(
            userAgent ?? "Mozilla/5.0 (Macintosh; Intel Mac OS X "
                + "10_15_7) AppleWebKit/537.36 (KHTML, like "
                + "Gecko) Chrome/120.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent")
        let (encrypted, response) = try await URLSession.shared
            .data(for: request)
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            throw ClientError.badResponse
        }
        let plain = try SodaAudioDecryptor.decrypt(
            encrypted, playAuth: playAuth)
        try plain.write(to: file, options: .atomic)
        await logInfo(
            "汽水整曲已解密 track=\(trackID) "
            + "\(plain.count) 字节")
        pruneDecryptedCache(directory)
        return file
    }

    private static func pruneDecryptedCache(_ directory: URL) {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        guard files.count > 24 else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(
                forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            let b = (try? $1.resourceValues(
                forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            return a < b
        }
        for file in sorted.prefix(files.count - 24) {
            try? manager.removeItem(at: file)
        }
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
