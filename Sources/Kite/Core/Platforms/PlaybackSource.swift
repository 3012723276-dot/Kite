import Foundation

/// Beta8: 播放源 — which platform actually serves the audio.
///
/// Four sources exist: NetEase (native tracks), QQ Music, Soda Music
/// and plugin platforms (any enabled search-capable plugin, presented
/// as one「插件」source). The user can reorder them in
/// Settings → 播放源顺序； playback then prefers the first source that
/// has the song, walking down the order when a source has no match.
/// Manually switching source in the player menu pins that source
/// (persisted) ahead of the order until the next manual switch.
/// Queues whose tracks carry an explicit platform link (local
/// aggregate playlists, platform playlists, aggregate search) keep
/// their own source and are never rerouted.
enum PlaybackSourceID: String, CaseIterable, Identifiable, Codable {
    case netease
    case qqmusic
    case qishui
    case plugin

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .netease: return AppLanguageBundle.localizedString("网易云音乐")
        case .qqmusic: return AppLanguageBundle.localizedString("QQ音乐")
        case .qishui: return AppLanguageBundle.localizedString("汽水音乐")
        case .plugin: return AppLanguageBundle.localizedString("插件")
        }
    }

    /// The source a track belongs to as stored. Local files belong to
    /// no source (nil) and are never rerouted or matched.
    static func of(_ track: Track) -> PlaybackSourceID? {
        if track.isLocal { return nil }
        guard let ref = track.platformRef else { return .netease }
        switch ref.platformID {
        case QQMusicClient.platformID: return .qqmusic
        case SodaMusicClient.platformID: return .qishui
        default: return .plugin
        }
    }

    // MARK: - Ordering (pure, tested)

    /// Repairs a persisted order: unknown ids dropped, duplicates
    /// removed, missing sources appended in canonical order.
    static func normalizedOrder(_ raw: [String]) -> [PlaybackSourceID] {
        var seen = Set<PlaybackSourceID>()
        var order = raw.compactMap(PlaybackSourceID.init(rawValue:))
            .filter { seen.insert($0).inserted }
        for source in allCases where !seen.contains(source) {
            order.append(source)
        }
        return order
    }

    /// Resolution chain for a track: a manual switch pins its source
    /// first, then the user's order fills in the rest.
    static func fallbackChain(manual: PlaybackSourceID?,
                              order: [PlaybackSourceID]) -> [PlaybackSourceID] {
        guard let manual else { return order }
        return [manual] + order.filter { $0 != manual }
    }

    /// Player-menu order: the source in use first (checked), then the
    /// remaining sources in the user's order.
    static func menuOrder(current: PlaybackSourceID?,
                          order: [PlaybackSourceID]) -> [PlaybackSourceID] {
        guard let current else { return order }
        return [current] + order.filter { $0 != current }
    }

    // MARK: - Quality tiers per source (pure, tested)

    /// Tiers each source actually offers, mapped onto the shared
    /// `AudioQuality` ladder the clients already take. QQ and Soda
    /// have no separate「较高」step, so it is not offered there.
    var qualityTiers: [AudioQuality] {
        switch self {
        case .netease, .plugin:
            return AudioQuality.allCases
        case .qqmusic, .qishui:
            return [.standard, .exhigh, .lossless, .hires]
        }
    }

    /// Each platform's own quality names: QQ calls 320k「高品质」and
    /// FLAC「SQ无损」; NetEase keeps 标准/较高/极高/无损/Hi-Res.
    func qualityName(_ quality: AudioQuality) -> String {
        switch (self, quality) {
        case (.qqmusic, .standard), (.qishui, .standard):
            return AppLanguageBundle.localizedString("标准")
        case (.qqmusic, .higher), (.qqmusic, .exhigh),
             (.qishui, .higher), (.qishui, .exhigh):
            return AppLanguageBundle.localizedString("高品质")
        case (.qqmusic, .lossless):
            return AppLanguageBundle.localizedString("SQ无损")
        case (.qishui, .lossless):
            return AppLanguageBundle.localizedString("无损")
        case (.qqmusic, .hires), (.qishui, .hires):
            return "Hi-Res"
        case (.netease, _), (.plugin, _):
            return quality.displayName
        }
    }

    /// The tier to show as selected for a stored quality: itself when
    /// offered, otherwise the nearest offered tier at or below it
    /// (QQ has no「较高」, so a stored 较高 shows as 标准 there until
    /// the user picks 高品质）.
    func selectedTier(for quality: AudioQuality) -> AudioQuality {
        let tiers = qualityTiers
        if tiers.contains(quality) { return quality }
        let ladder = AudioQuality.allCases
        let wanted = ladder.firstIndex(of: quality) ?? 0
        return tiers.last {
            (ladder.firstIndex(of: $0) ?? 0) <= wanted
        } ?? tiers[0]
    }
}

/// Cross-platform song matching for source switching: same title and
/// artist (normalized), duration within tolerance when both sides
/// report one. Deliberately strict — a wrong match playing a
/// different song is worse than a greyed-out source.
enum PlaybackSourceMatcher {
    struct Candidate {
        var title: String
        var artist: String
        var durationMS: Int
    }

    static func normalized(_ text: String) -> String {
        var result = ""
        var depth = 0
        for character in text.lowercased() {
            if "（(".contains(character) { depth += 1; continue }
            if "）)".contains(character) { depth = max(0, depth - 1); continue }
            guard depth == 0 else { continue }
            if character.isLetter || character.isNumber {
                result.append(character)
            }
        }
        return result
    }

    /// Score for a candidate against the wanted song, nil = no match.
    static func score(wanted: Candidate, candidate: Candidate) -> Int? {
        let wantedTitle = normalized(wanted.title)
        let title = normalized(candidate.title)
        guard !wantedTitle.isEmpty, !title.isEmpty else { return nil }
        var score: Int
        if title == wantedTitle {
            score = 100
        } else if title.contains(wantedTitle) || wantedTitle.contains(title) {
            score = 70
        } else {
            return nil
        }
        let wantedArtist = normalized(wanted.artist)
        let artist = normalized(candidate.artist)
        if !wantedArtist.isEmpty, !artist.isEmpty {
            if artist == wantedArtist {
                score += 40
            } else if artist.contains(wantedArtist)
                        || wantedArtist.contains(artist) {
                score += 25
            } else {
                // Split multi-artist strings and accept any overlap.
                let wantedParts = wanted.artist
                    .split(whereSeparator: { "/、,&".contains($0) })
                    .map { normalized(String($0)) }
                    .filter { !$0.isEmpty }
                guard wantedParts.contains(where: { artist.contains($0) })
                else { return nil }
                score += 15
            }
        }
        if wanted.durationMS > 0, candidate.durationMS > 0 {
            let diff = abs(wanted.durationMS - candidate.durationMS)
            if diff > 15_000 { return nil }
            score += diff <= 3_000 ? 20 : 5
        }
        return score
    }

    static func bestIndex(wanted: Candidate,
                          candidates: [Candidate]) -> Int? {
        var best: (index: Int, score: Int)?
        for (index, candidate) in candidates.enumerated() {
            guard let score = score(wanted: wanted, candidate: candidate)
            else { continue }
            if best == nil || score > best!.score {
                best = (index, score)
            }
        }
        return best?.index
    }

    // MARK: - Live matching

    /// Whether the plugin source can serve anything right now.
    @MainActor
    static var pluginSourceAvailable: Bool {
        !AggregatePlatformService.enabledPlugins(capability: .search).isEmpty
    }

    /// The same song on `source`, or nil when that platform has no
    /// match (or the lookup failed — the menu greys the row either
    /// way, and the fallback chain moves on).
    @MainActor
    static func match(_ track: Track,
                      on source: PlaybackSourceID) async -> Track? {
        if PlaybackSourceID.of(track) == source { return track }
        let wanted = Candidate(title: track.name,
                               artist: track.artistNames,
                               durationMS: track.durationMS)
        let keyword = track.artistNames.isEmpty
            ? track.name : "\(track.name) \(track.artistNames)"
        switch source {
        case .netease:
            guard let result = try? await NeteaseAPI.search(
                keyword, type: .songs, limit: 10),
                let songs = result.songs else { return nil }
            let candidates = songs.map {
                Candidate(title: $0.name, artist: $0.artistNames,
                          durationMS: $0.durationMS)
            }
            guard let index = bestIndex(wanted: wanted,
                                        candidates: candidates)
            else { return nil }
            return songs[index]
        case .qqmusic:
            guard let result = try? await QQMusicClient.searchSongs(
                keyword: keyword, pageSize: 10)
            else { return nil }
            return bestRef(wanted: wanted, refs: result.tracks)
        case .qishui:
            guard let result = try? await SodaMusicClient.searchSongs(
                keyword: keyword)
            else { return nil }
            return bestRef(wanted: wanted, refs: result.tracks)
        case .plugin:
            let groups = await AggregatePlatformService.search(
                keyword: keyword, includeQQ: false, includePlugins: true)
            let refs = groups.flatMap(\.tracks)
            return bestRef(wanted: wanted, refs: refs)
        }
    }

    private static func bestRef(wanted: Candidate,
                                refs: [PlatformTrackRef]) -> Track? {
        let candidates = refs.map {
            Candidate(title: $0.title, artist: $0.artist,
                      durationMS: $0.durationMS ?? 0)
        }
        guard let index = bestIndex(wanted: wanted, candidates: candidates)
        else { return nil }
        return Track(platformRef: refs[index])
    }
}
