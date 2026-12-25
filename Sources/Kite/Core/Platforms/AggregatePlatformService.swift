import Foundation

/// Stage 5: aggregate search / playlist / comments / lyrics across the
/// built-in QQ platform and enabled plugin platforms, on top of the
/// stage-4 `Platform*` models and `PluginRuntime.platformRequest`.
/// NetEase stays on its native path; this service only fans out to the
/// other platforms and groups results by source for the UI.

/// One source's slice of an aggregate result, with its own error state
/// so one platform failing never blanks the others.
struct PlatformResultGroup: Identifiable {
    var platformID: String
    var displayName: String
    var tracks: [PlatformTrackRef] = []
    var playlists: [PlatformPlaylistRef] = []
    var artists: [PlatformArtistRef] = []
    var albums: [PlatformPlaylistRef] = []
    /// NetEase native results (aggregate search): kept as real
    /// `Track`s so playback/scrobbling stay on the native path
    /// instead of masquerading as a platform ref.
    var nativeTracks: [Track] = []
    var nativePlaylists: [PlaylistSummary] = []
    var errorMessage: String?

    var id: String { platformID }
    var isEmpty: Bool {
        tracks.isEmpty && playlists.isEmpty && artists.isEmpty
            && albums.isEmpty
            && nativeTracks.isEmpty && nativePlaylists.isEmpty
    }
}

enum AggregatePlatformService {
    /// Display name for a platform id: built-ins by key, plugins by
    /// manifest name, anything else verbatim.
    @MainActor
    static func displayName(for platformID: String) -> String {
        if platformID == "netease" { return String(localized: "网易云") }
        if platformID == QQMusicClient.platformID { return QQMusicClient.displayName }
        if platformID == SodaMusicClient.platformID { return SodaMusicClient.displayName }
        if let plugin = PluginManager.shared.plugin(id: platformID) {
            return plugin.manifest.name
        }
        return platformID
    }

    @MainActor
    static func enabledPlugins(capability: PluginCapability) -> [InstalledPlugin] {
        PluginManager.shared.enabledPlugins
            .filter { $0.manifest.capabilities.contains(capability) }
    }

    /// Pure grouping/merging covered by tests: stamp refs that arrive
    /// without a platform id, dedupe by ref id, keep source order.
    static func normalizedGroup(platformID: String, displayName: String,
                                result: PlatformSearchResult) -> PlatformResultGroup {
        var seen = Set<String>()
        let tracks = result.tracks.map { ref -> PlatformTrackRef in
            var ref = ref
            if ref.platformID.isEmpty { ref.platformID = platformID }
            return ref
        }.filter { seen.insert($0.id).inserted }
        var seenPlaylists = Set<String>()
        let playlists = result.playlists.map { ref -> PlatformPlaylistRef in
            var ref = ref
            if ref.platformID.isEmpty { ref.platformID = platformID }
            return ref
        }.filter { seenPlaylists.insert($0.id).inserted }
        var seenArtists = Set<String>()
        let artists = result.artists.map { ref -> PlatformArtistRef in
            var ref = ref
            if ref.platformID.isEmpty { ref.platformID = platformID }
            return ref
        }.filter { seenArtists.insert($0.id).inserted }
        var seenAlbums = Set<String>()
        let albums = result.albums.map { ref -> PlatformPlaylistRef in
            var ref = ref
            if ref.platformID.isEmpty { ref.platformID = platformID }
            return ref
        }.filter { seenAlbums.insert($0.id).inserted }
        return PlatformResultGroup(
            platformID: platformID, displayName: displayName,
            tracks: tracks, playlists: playlists,
            artists: artists, albums: albums)
    }

    /// Searches QQ Music plus every enabled search-capable plugin.
    /// `includeQQ` / `includePlugins` back the source picker.
    /// Sources run concurrently with a per-source timeout, so one
    /// hung platform (Beta11: QQ's dead endpoint) cannot stall
    /// switching to the others. Cancellation is silent — a
    /// superseded search never surfaces as an error group.
    /// Group order for aggregate search: the user's playback-source
    /// order (插件 last among its slot), NetEase included — Beta12's
    /// aggregate omitted NetEase entirely.
    static func orderedGroups(
        _ groups: [PlatformResultGroup],
        order: [PlaybackSourceID]) -> [PlatformResultGroup] {
        func rank(_ group: PlatformResultGroup) -> Int {
            let source: PlaybackSourceID
            switch group.platformID {
            case "netease": source = .netease
            case QQMusicClient.platformID: source = .qqmusic
            case SodaMusicClient.platformID: source = .qishui
            default: source = .plugin
            }
            return order.firstIndex(of: source) ?? order.count
        }
        return groups.enumerated()
            .sorted { (rank($0.element), $0.offset)
                < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    @MainActor
    static func search(keyword: String, includeQQ: Bool,
                       includeSoda: Bool = false,
                       includePlugins: Bool,
                       includeNetease: Bool = false,
                       order: [PlaybackSourceID] = PlaybackSourceID.allCases)
        async -> [PlatformResultGroup] {
        async let netease: PlatformResultGroup? = includeNetease
            ? await neteaseGroup(keyword: keyword) : nil
        async let qq: PlatformResultGroup? = includeQQ
            ? await sourceGroup(
                platformID: QQMusicClient.platformID,
                displayName: QQMusicClient.displayName,
                { try await QQMusicClient.searchSongs(keyword: keyword) })
            : nil
        async let soda: PlatformResultGroup? = includeSoda
            ? await sourceGroup(
                platformID: SodaMusicClient.platformID,
                displayName: SodaMusicClient.displayName,
                { try await SodaMusicClient.searchSongs(keyword: keyword) })
            : nil
        async let plugins: [PlatformResultGroup] = includePlugins
            ? await pluginGroups(keyword: keyword) : []
        var groups: [PlatformResultGroup] = []
        if let group = await netease { groups.append(group) }
        if let group = await qq { groups.append(group) }
        if let group = await soda { groups.append(group) }
        groups += await plugins
        return includeNetease ? orderedGroups(groups, order: order) : groups
    }

    @MainActor
    private static func neteaseGroup(keyword: String) async
        -> PlatformResultGroup {
        var group = PlatformResultGroup(
            platformID: "netease",
            displayName: String(localized: "网易云音乐"))
        do {
            let songs = try await withTimeout(seconds: 8) {
                try await NeteaseAPI.search(keyword, type: .songs, limit: 30)
            }
            group.nativeTracks = songs.songs ?? []
            if let playlists = try? await withTimeout(seconds: 8, {
                try await NeteaseAPI.search(
                    keyword, type: .playlists, limit: 12)
            }) {
                group.nativePlaylists = playlists.playlists ?? []
            }
        } catch is CancellationError {
            // silent, like other sources
        } catch {
            if (error as? URLError)?.code != .cancelled {
                group.errorMessage = error.localizedDescription
            }
        }
        return group
    }

    @MainActor
    private static func pluginGroups(keyword: String) async
        -> [PlatformResultGroup] {
        var groups: [PlatformResultGroup] = []
        for plugin in enabledPlugins(capability: .search) {
            if Task.isCancelled { break }
            groups.append(await sourceGroup(
                platformID: plugin.id,
                displayName: plugin.manifest.name) {
                try await pluginSearch(plugin: plugin, keyword: keyword)
            })
        }
        return groups
    }

    @MainActor
    private static func sourceGroup(
        platformID: String, displayName: String,
        _ work: @escaping () async throws -> PlatformSearchResult
    ) async -> PlatformResultGroup {
        do {
            let result = try await withTimeout(seconds: 8, work)
            return normalizedGroup(platformID: platformID,
                                   displayName: displayName,
                                   result: result)
        } catch is CancellationError {
            return PlatformResultGroup(platformID: platformID,
                                       displayName: displayName)
        } catch {
            if (error as? URLError)?.code == .cancelled {
                return PlatformResultGroup(platformID: platformID,
                                           displayName: displayName)
            }
            RunLogStore.shared.log(
                "平台搜索失败（\(displayName)）：\(error.localizedDescription)",
                level: .warning, category: "platforms")
            return PlatformResultGroup(
                platformID: platformID, displayName: displayName,
                errorMessage: error.localizedDescription)
        }
    }

    private static func withTimeout<T: Sendable>(
        seconds: Double,
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw URLError(.timedOut)
            }
            return first
        }
    }

    /// Beta17 categorized single-platform search (QQ/汽水 tabs
    /// like NetEase). Nil platform = unsupported.
    @MainActor
    static func searchCategory(platformID: String, keyword: String,
                               category: PlatformSearchCategory)
        async -> PlatformResultGroup {
        let name = displayName(for: platformID)
        if platformID == QQMusicClient.platformID {
            return await sourceGroup(platformID: platformID,
                                     displayName: name) {
                try await QQMusicClient.searchCategory(
                    keyword: keyword, category: category)
            }
        }
        return await sourceGroup(platformID: platformID,
                                 displayName: name) {
            try await SodaMusicClient.searchCategory(
                keyword: keyword, category: category)
        }
    }

    /// Artist page tracks: no unsigned singer-song-list endpoint
    /// answered for either platform (probed 2026-12-25), so the
    /// page searches the artist name and keeps rows actually by
    /// that artist — never unrelated search hits.
    @MainActor
    static func artistTracks(_ artist: PlatformArtistRef) async throws
        -> [PlatformTrackRef] {
        let result: PlatformSearchResult
        if artist.platformID == QQMusicClient.platformID {
            result = try await QQMusicClient.searchSongs(
                keyword: artist.name, pageSize: 50)
        } else if artist.platformID == SodaMusicClient.platformID {
            result = try await SodaMusicClient.searchSongs(
                keyword: artist.name)
        } else {
            // Beta26: plugin artist page searches that plugin,
            // never falls through to 汽水音乐.
            let groups = await search(
                keyword: artist.name, includeQQ: false,
                includePlugins: true)
            result = PlatformSearchResult(
                tracks: groups.first {
                    $0.platformID == artist.platformID
                }?.tracks ?? [])
        }
        let mine = result.tracks.filter {
            $0.artist.localizedCaseInsensitiveContains(artist.name)
        }
        return mine.isEmpty ? result.tracks : mine
    }

    @MainActor
    static func playlistDetail(ref: PlatformPlaylistRef) async throws -> PlatformPlaylistResult {
        if ref.platformID == QQMusicClient.platformID {
            if ref.playlistID.hasPrefix("album:") {
                return try await QQMusicClient.albumDetail(
                    mid: String(ref.playlistID.dropFirst(6)))
            }
            if ref.playlistID.hasPrefix("top:") {
                return try await QQMusicClient.toplistDetail(
                    id: String(ref.playlistID.dropFirst(4)))
            }
            return try await QQMusicClient.playlistDetail(id: ref.playlistID)
        }
        if ref.platformID == SodaMusicClient.platformID {
            if ref.playlistID.hasPrefix("album:") {
                // No unsigned album-detail endpoint (404 probed
                // 2026-12-25): the album page is the album's own
                // tracks from search, filtered by album name.
                let result = try await SodaMusicClient.searchSongs(
                    keyword: ref.title)
                let mine = result.tracks.filter {
                    $0.album == ref.title
                }
                return PlatformPlaylistResult(
                    playlist: ref,
                    tracks: mine.isEmpty ? result.tracks : mine)
            }
            return try await SodaMusicClient.playlistDetail(id: ref.playlistID)
        }
        guard let plugin = PluginManager.shared.plugin(id: ref.platformID),
              plugin.isEnabled else {
            throw QQMusicClient.ClientError.badResponse
        }
        let payload = try jsonPayload(PlatformPlaylistRequest(playlistID: ref.playlistID))
        let data = try await PluginRuntime.shared.platformRequest(
            plugin: plugin, capability: .playlist, payload: payload)
        var result = try JSONDecoder().decode(PlatformPlaylistResult.self, from: data)
        result.tracks = result.tracks.map { track in
            var track = track
            if track.platformID.isEmpty { track.platformID = plugin.id }
            return track
        }
        return result
    }

    /// Comments for a platform track: QQ by numeric song id, plugins via
    /// their `comments` handler. Nil when the platform has no comment
    /// capability (UI shows an empty state).
    @MainActor
    static func comments(ref: PlatformTrackRef, page: Int,
                         pageSize: Int) async throws -> PlatformCommentsResult? {
        if ref.platformID == QQMusicClient.platformID {
            guard let songID = ref.extra?["songID"] else { return nil }
            return try await QQMusicClient.comments(
                songID: songID, page: page, pageSize: pageSize)
        }
        guard let plugin = PluginManager.shared.plugin(id: ref.platformID),
              plugin.isEnabled,
              plugin.manifest.capabilities.contains(.comments) else {
            return nil
        }
        let payload = try jsonPayload(PlatformCommentsRequest(
            trackID: ref.trackID, page: page + 1, pageSize: pageSize))
        let data = try await PluginRuntime.shared.platformRequest(
            plugin: plugin, capability: .comments, payload: payload)
        return try JSONDecoder().decode(PlatformCommentsResult.self, from: data)
    }

    // MARK: - Lyrics multi-platform preference

    /// Lyrics for a platform track from its own platform.
    @MainActor
    static func platformLyrics(ref: PlatformTrackRef) async -> PlatformLyricsResult? {
        if ref.platformID == QQMusicClient.platformID {
            return try? await QQMusicClient.lyrics(songMid: ref.trackID)
        }
        guard let plugin = PluginManager.shared.plugin(id: ref.platformID),
              plugin.isEnabled,
              plugin.manifest.capabilities.contains(.lyrics),
              let payload = try? jsonPayload(PlatformLyricsRequest(
                trackID: ref.trackID, title: ref.title, artist: ref.artist)),
              let data = try? await PluginRuntime.shared.platformRequest(
                plugin: plugin, capability: .lyrics, payload: payload)
        else { return nil }
        return try? JSONDecoder().decode(PlatformLyricsResult.self, from: data)
    }

    /// Fallback when the owning platform has no lyrics: enabled lyrics
    /// plugins first (they can match by title/artist), then a QQ search
    /// for the same song. Returns parsed lyrics ready for the player.
    @MainActor
    static func fallbackLyrics(title: String, artist: String) async -> ParsedLyrics? {
        for plugin in enabledPlugins(capability: .lyrics) {
            guard let payload = try? jsonPayload(PlatformLyricsRequest(
                    trackID: "", title: title, artist: artist)),
                  let data = try? await PluginRuntime.shared.platformRequest(
                    plugin: plugin, capability: .lyrics, payload: payload),
                  let result = try? JSONDecoder().decode(
                    PlatformLyricsResult.self, from: data),
                  let parsed = parsedLyrics(from: result) else { continue }
            RunLogStore.shared.log(
                "歌词来自插件平台：\(plugin.manifest.name)", category: "platforms")
            return parsed
        }
        let keyword = artist.isEmpty ? title : "\(title) \(artist)"
        if let search = try? await QQMusicClient.searchSongs(
                keyword: keyword, pageSize: 5),
           let match = search.tracks.first(where: {
               $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame
           }) ?? search.tracks.first,
           let result = try? await QQMusicClient.lyrics(songMid: match.trackID),
           let parsed = parsedLyrics(from: result) {
            RunLogStore.shared.log("歌词来自QQ音乐", category: "platforms")
            return parsed
        }
        return nil
    }

    static func parsedLyrics(from result: PlatformLyricsResult) -> ParsedLyrics? {
        guard !result.lyric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        let response = LyricResponse(
            lrc: .init(lyric: result.lyric),
            tlyric: result.translation.map { .init(lyric: $0) },
            romalrc: nil, yrc: nil, ytlrc: nil, yromalrc: nil,
            lyricUser: nil, transUser: nil, nolyric: nil, uncollected: nil)
        let parsed = LyricsParser.parse(response)
        return parsed.isEmpty ? nil : parsed
    }

    // MARK: - Plugin payloads

    private static func pluginSearch(plugin: InstalledPlugin,
                                     keyword: String) async throws -> PlatformSearchResult {
        let payload = try jsonPayload(PlatformSearchRequest(keyword: keyword))
        let data = try await PluginRuntime.shared.platformRequest(
            plugin: plugin, capability: .search, payload: payload)
        return try JSONDecoder().decode(PlatformSearchResult.self, from: data)
    }

    private static func jsonPayload<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        let object = try JSONSerialization.jsonObject(with: data)
        return object as? [String: Any] ?? [:]
    }
}
