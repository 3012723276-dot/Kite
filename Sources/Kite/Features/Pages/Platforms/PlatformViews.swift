import SwiftUI

extension View {
    /// `textInputAutocapitalization` is iOS-only; these pages also
    /// compile into the Mac target through shared navigation.
    @ViewBuilder
    func noAutocapitalization() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}

/// Stage 5 (iOS entries): aggregate multi-platform UI — grouped search
/// results with platform badges, platform playlist detail and the
/// cross-platform favorites list. Rows play through the unified queue
/// (`Track(platformRef:)`), so the player capsule / NowPlaying four
/// states work unchanged.

struct PlatformBadge: View {
    let platformID: String

    var body: some View {
        Text(AggregatePlatformService.displayName(for: platformID))
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.updateBlue.opacity(0.12), in: Capsule())
            .foregroundStyle(Theme.updateBlue)
    }
}

struct PlatformTrackRow: View {
    let ref: PlatformTrackRef
    var showsBadge = true
    /// In a platform's own 我喜欢 list every row is already liked
    /// there, so the heart renders filled red like NetEase's page.
    var likedHeart = false
    /// Beta26: search rows pass their group play action so
    /// the long-press 播放 keeps the whole group queued;
    /// other lists fall back to playing just this track.
    var onPlay: (() -> Void)? = nil

    @ObservedObject private var favorites = CrossPlatformFavoritesStore.shared
    @EnvironmentObject private var player: PlayerService
    @Environment(\.openDestination) private var openDestination
    @State private var showAddToLocalPlaylist = false

    /// Beta24: playlist/favorite rows mirror NetEase's
    /// playlist page (图2) — 48pt cover, callout title,
    /// footnote artist, red heart before a fixed-width
    /// duration, no platform badge, no separators (the
    /// lists hide them). Badge stays only where platforms
    /// mix in one list (aggregate search / artist page).
    var body: some View {
        HStack(spacing: 12) {
            CachedAsyncImage(url: ref.coverURL?.resizedImageURL(160), animated: false)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small,
                                            style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(ref.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if showsBadge { PlatformBadge(platformID: ref.platformID) }
                    Text(ref.artist)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
            Button {
                favorites.toggle(ref)
            } label: {
                Image(systemName: (likedHeart || favorites.contains(ref))
                      ? "heart.fill" : "heart")
                    .font(.system(size: 12))
                    .foregroundStyle((likedHeart || favorites.contains(ref))
                                     ? Theme.favoriteRed : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorites.contains(ref) ? "取消收藏" : "收藏")
            if let durationMS = ref.durationMS, durationMS > 0 {
                Text(Self.durationText(durationMS))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 36, alignment: .trailing)
            }
            }
        }
        // Beta25: NetEase compact row is 64pt (48 cover +
        // 6+6 padding); the lists zero their row insets so
        // platform rows pitch the same instead of floating
        // apart on default List insets.
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        #if os(iOS)
        .contextMenu { contextMenuItems }
        .sheet(isPresented: $showAddToLocalPlaylist) {
            AddToLocalPlaylistSheet(track: Track(platformRef: ref))
        }
        #endif
    }

    /// Beta26: same long-press menu as NetEase search
    /// （播放/下载/下一首播放/添加到「我喜欢」/收藏到歌单…/
    /// 添加到本地歌单…/查看专辑/查看歌手/复制链接） for
    /// QQ音乐/汽水音乐/插件平台/聚合 rows. 我喜欢 is the
    /// cross-platform favorites heart already on the row;
    /// 收藏到歌单… and 添加到本地歌单… both open the local
    /// playlist sheet (QQ/汽水 have no verified write API
    /// for their own playlists yet — never fake a sync).
    @ViewBuilder
    private var contextMenuItems: some View {
        Button("播放") {
            if let onPlay { onPlay() } else {
                player.play(tracks: [Track(platformRef: ref)],
                            source: .none,
                            startAt: Track(platformRef: ref),
                            preserveTrackSources: true)
            }
        }
        Button("下载") { download() }
        Button("下一首播放") {
            player.addToPlayNext(Track(platformRef: ref))
        }
        Divider()
        Button(favorites.contains(ref)
               ? String(localized: "从「我喜欢」中移除")
               : String(localized: "添加到「我喜欢」")) {
            favorites.toggle(ref)
        }
        Button("收藏到歌单…") { showAddToLocalPlaylist = true }
        Button("添加到本地歌单…") { showAddToLocalPlaylist = true }
        Divider()
        if let albumRef {
            Button("查看专辑") {
                openDestination(.platformPlaylist(albumRef))
            }
        }
        ForEach(artistRefs) { artist in
            Button("查看歌手：\(artist.name)") {
                openDestination(.platformArtist(artist))
            }
        }
        if let shareURL {
            Divider()
            Button("复制链接") {
                Platform.copyToPasteboard(string: shareURL)
                ToastCenter.shared.show(
                    String(localized: "链接已复制"))
            }
        }
    }

    private var albumRef: PlatformPlaylistRef? {
        if let albumID = ref.extra?["albumID"], !albumID.isEmpty {
            return PlatformPlaylistRef(
                platformID: ref.platformID,
                playlistID: "album:\(albumID)",
                title: ref.album ?? "",
                coverURL: ref.coverURL)
        }
        // 汽水 album page resolves by album name search.
        if ref.platformID == SodaMusicClient.platformID,
           let album = ref.album, !album.isEmpty {
            return PlatformPlaylistRef(
                platformID: ref.platformID,
                playlistID: "album:\(album)", title: album,
                coverURL: ref.coverURL)
        }
        return nil
    }

    private var artistRefs: [PlatformArtistRef] {
        let names = ref.artist
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let ids = (ref.extra?["artistIDs"] ?? "")
            .split(separator: ",").map(String.init)
        return names.prefix(3).enumerated().map { index, name in
            PlatformArtistRef(
                platformID: ref.platformID,
                artistID: index < ids.count ? ids[index] : name,
                name: name, avatarURL: nil, trackCount: nil,
                albumCount: nil)
        }
    }

    private var shareURL: String? {
        if let url = ref.extra?["shareURL"], !url.isEmpty {
            return url
        }
        if ref.platformID == QQMusicClient.platformID {
            return "https://y.qq.com/n/ryqq_v2/songDetail/"
                + ref.trackID
        }
        return nil
    }

    /// Beta26 platform download: resolve the stream the
    /// same way playback does, save it into local music.
    private func download() {
        let ref = ref
        Task {
            do {
                let url: URL
                if ref.platformID == QQMusicClient.platformID {
                    url = try await QQMusicClient.playbackURL(
                        ref: ref,
                        quality: SettingsManager.shared
                            .audioQuality.rawValue)
                } else if ref.platformID
                            == SodaMusicClient.platformID {
                    url = try await SodaMusicClient
                        .playbackURL(ref: ref)
                } else if let plugin = PluginManager.shared
                            .plugin(id: ref.platformID),
                          plugin.isEnabled,
                          let resolved = await PluginRuntime.shared
                            .resolveAudioSource(
                                plugin: plugin,
                                track: Track(platformRef: ref),
                                quality: SettingsManager.shared
                                    .audioQuality) {
                    url = resolved.url
                } else {
                    throw QQMusicClient.ClientError.badResponse
                }
                // Beta32: Soda full tracks resolve to a local
                // decrypted file; copy it instead of downloading.
                let ext = url.pathExtension.isEmpty
                    ? "m4a" : url.pathExtension
                let named = FileManager.default.temporaryDirectory
                    .appendingPathComponent(
                        "\(ref.title) - \(ref.artist).\(ext)")
                try? FileManager.default.removeItem(at: named)
                if url.isFileURL {
                    try FileManager.default.copyItem(
                        at: url, to: named)
                } else {
                    let (temp, _) = try await URLSession.shared
                        .download(from: url)
                    try FileManager.default.moveItem(at: temp,
                                                     to: named)
                }
                _ = try await LocalMusicStore.shared
                    .importFiles([named])
                ToastCenter.shared.show(
                    String(localized: "已下载到本地音乐"))
            } catch {
                ToastCenter.shared.show(
                    String(localized: "下载失败：")
                    + error.localizedDescription)
            }
        }
    }

    static func durationText(_ durationMS: Int) -> String {
        let seconds = durationMS / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - Aggregate search

/// Search across QQ Music and/or enabled plugin platforms, grouped by
/// source. Embedded by `SearchView` when the source picker leaves
/// NetEase; each group loads and fails independently.
struct AggregateSearchView: View {
    let query: String
    /// Beta17: single QQ/汽水 source gets NetEase-style category
    /// tabs （综合/单曲/歌手/专辑/歌单）; aggregate/plugins stay grouped.
    var categorizedPlatformID: String? = nil
    var includeQQ: Bool
    var includeSoda: Bool = false
    var includePlugins: Bool
    var includeNetease: Bool = false

    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var pluginManager = PluginManager.shared
    @State private var groups: [PlatformResultGroup] = []
    @State private var isLoading = false
    /// Results cached per query+source-set: switching back to a
    /// source already loaded for this query is instant and never
    /// re-requests (Beta11 keyed only on the query, so switching
    /// sources kept the previous source's content on screen).
    @State private var cache: [String: [PlatformResultGroup]] = [:]
    @State private var generation = 0
    @State private var category: PlatformSearchCategory = .all

    private var cacheKey: String {
        "\(query)|\(includeNetease)|\(includeQQ)|\(includeSoda)|\(includePlugins)|\(categorizedPlatformID ?? "")|\(category.rawValue)"
    }

    private var hasSearchPlugins: Bool {
        !AggregatePlatformService.enabledPlugins(capability: .search).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if categorizedPlatformID != nil {
                Picker("", selection: $category) {
                    ForEach(PlatformSearchCategory.allCases) { tab in
                        Text(LocalizedStringKey(tab.rawValue)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.top, 8)
            }
            resultsScroll
        }
        .task(id: cacheKey) {
            await load()
        }
    }

    private var resultsScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isLoading && groups.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else if groups.allSatisfy(\.isEmpty),
                          groups.allSatisfy({ $0.errorMessage == nil }) {
                    emptyState
                } else {
                    ForEach(groups) { group in
                        groupSection(group)
                    }
                }
                PlayerClearanceSpacer()
            }
            .padding(.top, 12)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 16) {
            EmptyStateView(icon: "magnifyingglass", title: "没有找到相关结果")
                .frame(minHeight: 220)
            if includePlugins && !hasSearchPlugins {
                VStack(spacing: 8) {
                    Text("还没有启用支持搜索的插件平台")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    NavigationLink(value: Destination.plugins) {
                        Label("去插件页安装", systemImage: "puzzlepiece.extension")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                }
            }
            Button("重试") {
                Task { await load(force: true) }
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func groupSection(_ group: PlatformResultGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if categorizedPlatformID == nil {
                HStack(spacing: 8) {
                    Text(group.displayName)
                        .font(.headline)
                    PlatformBadge(platformID: group.platformID)
                    Spacer()
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            }

            if let errorMessage = group.errorMessage, group.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark")
                        .foregroundStyle(.secondary)
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("重试") {
                        Task { await load(force: true) }
                    }
                    .font(.subheadline)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            }

            if categorizedPlatformID != nil {
                categorizedSection(group)
            } else {
            if !group.nativePlaylists.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(group.nativePlaylists) { playlist in
                            NavigationLink(value: Destination.playlist(playlist.id)) {
                                CoverCardBody(
                                    coverURL: playlist.coverURL?.resizedImageURL(384),
                                    title: playlist.name,
                                    subtitle: String(localized: "\(playlist.trackCount) 首"))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Theme.Layout.contentInset)
                }
            }

            if !group.nativeTracks.isEmpty {
                TrackListView(tracks: group.nativeTracks)
                    .padding(.horizontal, Theme.Layout.contentInset - 10)
            }

            if !group.albums.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        playlistCards(group.albums)
                    }
                    .padding(.horizontal, Theme.Layout.contentInset)
                }
            }

            if !group.playlists.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(group.playlists) { playlist in
                            NavigationLink(value: Destination.platformPlaylist(playlist)) {
                                CoverCardBody(
                                    coverURL: playlist.coverURL?.resizedImageURL(384),
                                    title: playlist.title,
                                    subtitle: playlist.trackCount.map {
                                        String(localized: "\($0) 首")
                                    })
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Theme.Layout.contentInset)
                }
            }

            LazyVStack(spacing: 0) {
                ForEach(group.tracks) { ref in
                    Button {
                        play(ref, in: group)
                    } label: {
                        PlatformTrackRow(ref: ref) {
                            play(ref, in: group)
                        }
                    }
                    .buttonStyle(.plain)
                    Divider().opacity(0.25).padding(.leading, 60)
                }
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            }
        }
    }

    /// Beta17 single-platform categories, mirroring NetEase:
    /// 综合 = 单曲 preview + 歌手/专辑/歌单 shelves with see-all;
    /// a category tab is the full list/grid for that kind.
    @ViewBuilder
    private func categorizedSection(_ group: PlatformResultGroup) -> some View {
        switch category {
        case .all:
            if !group.tracks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "单曲") { category = .songs }
                        .padding(.horizontal, Theme.Layout.contentInset)
                    trackRows(Array(group.tracks.prefix(6)), in: group)
                }
            }
            if !group.artists.isEmpty {
                Shelf(title: "歌手", seeAll: { category = .artists }) {
                    artistCards(group.artists.prefix(8))
                }
            }
            if !group.albums.isEmpty {
                Shelf(title: "专辑", seeAll: { category = .albums }) {
                    playlistCards(group.albums.prefix(8))
                }
            }
            if !group.playlists.isEmpty {
                Shelf(title: "歌单", seeAll: { category = .playlists }) {
                    playlistCards(group.playlists.prefix(8))
                }
            }
        case .songs:
            trackRows(group.tracks, in: group)
        case .artists:
            CardGrid(minWidth: 140) { artistCards(group.artists) }
                .padding(.horizontal, Theme.Layout.contentInset)
        case .albums:
            CardGrid { playlistCards(group.albums) }
                .padding(.horizontal, Theme.Layout.contentInset)
        case .playlists:
            CardGrid { playlistCards(group.playlists) }
                .padding(.horizontal, Theme.Layout.contentInset)
        }
    }

    private func trackRows(_ refs: [PlatformTrackRef],
                           in group: PlatformResultGroup) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(refs) { ref in
                Button { play(ref, in: group) } label: {
                    PlatformTrackRow(ref: ref) {
                        play(ref, in: group)
                    }
                }
                .buttonStyle(.plain)
                Divider().opacity(0.25).padding(.leading, 60)
            }
        }
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    private func artistCards(
        _ items: some Collection<PlatformArtistRef>) -> some View {
        ForEach(Array(items)) { artist in
            NavigationLink(value: Destination.platformArtist(artist)) {
                VStack(spacing: 10) {
                    CachedAsyncImage(
                        url: artist.avatarURL?.resizedImageURL(256))
                        .frame(width: 128, height: 128)
                        .clipShape(Circle())
                    Text(artist.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .frame(width: 140)
            }
            .buttonStyle(.plain)
        }
    }

    private func playlistCards(
        _ items: some Collection<PlatformPlaylistRef>) -> some View {
        ForEach(Array(items)) { playlist in
            NavigationLink(value: Destination.platformPlaylist(playlist)) {
                CoverCardBody(
                    coverURL: playlist.coverURL?.resizedImageURL(384),
                    title: playlist.title,
                    subtitle: playlist.trackCount.map {
                        String(localized: "\($0) 首")
                    })
            }
            .buttonStyle(.plain)
        }
    }

    private func play(_ ref: PlatformTrackRef, in group: PlatformResultGroup) {
        let tracks = group.tracks.map { Track(platformRef: $0) }
        player.play(tracks: tracks, source: .none,
                    startAt: Track(platformRef: ref),
                    preserveTrackSources: true)
    }

    private func load(force: Bool = false) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            groups = []
            return
        }
        let key = cacheKey
        if !force, let cached = cache[key] {
            groups = cached
            isLoading = false
            return
        }
        generation += 1
        let ticket = generation
        isLoading = true
        if let platformID = categorizedPlatformID {
            let group = await AggregatePlatformService.searchCategory(
                platformID: platformID, keyword: trimmed,
                category: category)
            guard ticket == generation, !Task.isCancelled else { return }
            isLoading = false
            groups = [group]
            if !group.isEmpty { cache[key] = [group] }
            return
        }
        let result = await AggregatePlatformService.search(
            keyword: trimmed, includeQQ: includeQQ,
            includeSoda: includeSoda, includePlugins: includePlugins,
            includeNetease: includeNetease,
            order: SettingsManager.shared.playbackSourceOrder)
        // A newer switch superseded this load, or the task was
        // cancelled by switching away: drop the result silently
        // instead of painting another source's content or an
        // "已取消" error.
        guard ticket == generation, !Task.isCancelled else { return }
        isLoading = false
        groups = result
        if result.contains(where: { !$0.isEmpty }) {
            cache[key] = result
        }
    }
}

// MARK: - Platform playlist detail

struct PlatformPlaylistView: View {
    let playlist: PlatformPlaylistRef
    /// 我喜欢 page: red hearts on rows. Every platform playlist
    /// uses the NetEase-style header below regardless.
    var isLikedList = false

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var tracks: [PlatformTrackRef] = []
    @State private var title: String
    @State private var loadedCoverURL: String?
    @State private var isLoading = false
    @State private var errorMessage: String?
    /// Beta18: in-playlist search, same entry point as NetEase's
    /// liked list (ellipsis menu → 在歌单内查找）.
    @State private var filter = ""
    @State private var showSearch = false
    @State private var searchFocused = false

    private var filteredTracks: [PlatformTrackRef] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard showSearch, !query.isEmpty else { return tracks }
        return tracks.filter { ref in
            ref.title.localizedCaseInsensitiveContains(query)
                || ref.artist.localizedCaseInsensitiveContains(query)
                || (ref.album?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var isFiltering: Bool {
        showSearch
            && !filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(playlist: PlatformPlaylistRef, isLikedList: Bool = false) {
        self.playlist = playlist
        self.isLikedList = isLikedList
        _title = State(initialValue: playlist.title)
    }

    var body: some View {
        Group {
            if isLoading && tracks.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, tracks.isEmpty {
                VStack(spacing: 12) {
                    EmptyStateView(icon: "wifi.exclamationmark",
                                   title: "歌单加载失败",
                                   subtitle: LocalizedStringKey(errorMessage))
                        .frame(minHeight: 200)
                    Button("重试") { Task { await load() } }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.updateBlue)
                }
            } else if tracks.isEmpty {
                EmptyStateView(icon: "music.note.list", title: "歌单里还没有歌曲")
            } else if showsTrackCoverFlow {
                // Beta17: iPhone landscape shows the tracks as a
                // Cover Flow, same wall as the playlist flow.
                trackCoverFlow
            } else {
                VStack(spacing: 0) {
                    if showSearch {
                        playlistSearchBar
                    }
                    List {
                        Section {
                            playlistHeader
                                .listRowInsets(EdgeInsets(
                                    top: 12, leading: 16,
                                    bottom: 8, trailing: 16))
                                .listRowSeparator(.hidden)
                        }
                        if isFiltering {
                            Section {
                                Text("找到 \(filteredTracks.count) 首匹配歌曲")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .listRowSeparator(.hidden)
                                if filteredTracks.isEmpty {
                                    EmptyStateView(
                                        icon: "magnifyingglass",
                                        title: "没有匹配的歌曲",
                                        subtitle: "试试其他歌名、歌手或专辑")
                                        .frame(minHeight: 180)
                                        .listRowSeparator(.hidden)
                                }
                            }
                        }
                        Section {
                            ForEach(filteredTracks) { ref in
                                Button {
                                    play(ref)
                                } label: {
                                    PlatformTrackRow(
                                        ref: ref, showsBadge: false,
                                        likedHeart: isLikedList)
                                }
                                .buttonStyle(.plain)
                                .listRowInsets(EdgeInsets(
                                    top: 2, leading: 16,
                                    bottom: 2, trailing: 16))
                                .listRowSeparator(.hidden)
                            }
                        }
                        Section {
                            PlayerClearanceSpacer()
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.plain)
                }
            }
        }
        // Beta24: like NetEase's playlist page (图2) — no
        // large title duplicating the header; the header
        // already carries cover + name + count.
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            // Synced platform playlists are read-only in Kite: view,
            // play, or copy into a local playlist — no delete entry.
            // Beta18: NetEase-style ellipsis menu; the old import
            // button moved inside it, search is the first item.
            if !tracks.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            withAnimation(AppAnimation.standard) {
                                showSearch = true
                            }
                            searchFocused = true
                        } label: {
                            Label("在歌单内查找",
                                  systemImage: "magnifyingglass")
                                .foregroundStyle(.primary)
                        }
                        Button {
                            importToLocalPlaylist()
                        } label: {
                            Label("导入到本地歌单",
                                  systemImage: "square.and.arrow.down")
                                .foregroundStyle(.primary)
                        }
                    } label: {
                        Label("更多", systemImage: "ellipsis")
                            .foregroundStyle(.primary)
                    }
                    .tint(.primary)
                }
            }
        }
        .task { await load() }
    }

    private var showsTrackCoverFlow: Bool {
        #if os(iOS)
        // Searching from the landscape Cover Flow drops back to
        // the list so the search field and results are visible,
        // same as NetEase's playlist page.
        settings.coverFlowEnabled && verticalSizeClass == .compact
            && !showSearch
        #else
        false
        #endif
    }

    /// Search field pinned above the list (not scrolled away with
    /// the header), mirroring NetEase's field + 取消 row.
    private var playlistSearchBar: some View {
        HStack(spacing: 4) {
            #if os(iOS)
            PlaylistSearchField(text: $filter, isFocused: $searchFocused)
            #else
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("搜索歌单内歌曲", text: $filter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.primary.opacity(0.05), in: Capsule())
            #endif
            Button("取消") {
                filter = ""
                searchFocused = false
                withAnimation(AppAnimation.standard) { showSearch = false }
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)
        }
        .frame(height: 52)
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .transition(.opacity)
    }

    // Kept out of the if/else chain above: Swift does not allow
    // #if to split a chain, and TrackCoverFlowView is iOS-only.
    @ViewBuilder
    private var trackCoverFlow: some View {
        #if os(iOS)
        TrackCoverFlowView(
            tracks: tracks.map { Track(platformRef: $0) }
        ) { index in
            play(tracks[index])
        }
        #else
        EmptyView()
        #endif
    }

    /// NetEase playlist header mirrored for every platform
    /// playlist (QQ/汽水/插件): cover, title + 首数·平台,
    /// play-all capsule, download + collect buttons.
    private var playlistHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                if let cover = loadedCoverURL ?? playlist.coverURL ?? tracks.first?.coverURL {
                    CachedAsyncImage(url: cover.resizedImageURL(384))
                        .frame(width: 120, height: 120)
                        .clipShape(RoundedRectangle(
                            cornerRadius: Theme.Radius.standard,
                            style: .continuous))
                        .shadow(color: .black.opacity(0.2),
                                radius: 10, y: 4)
                } else {
                    ZStack {
                        RoundedRectangle(
                            cornerRadius: Theme.Radius.standard,
                            style: .continuous)
                            .fill(Theme.favoriteRed.opacity(0.15))
                        Image(systemName: isLikedList
                              ? "heart.fill" : "music.note.list")
                            .font(.system(size: 44))
                            .foregroundStyle(isLikedList
                                             ? Theme.favoriteRed
                                             : Theme.accent)
                    }
                    .frame(width: 120, height: 120)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(isLikedList
                         ? AppLanguageBundle.localizedString("我喜欢的音乐")
                         : (title.isEmpty
                            ? AggregatePlatformService.displayName(
                                for: playlist.platformID)
                            : title))
                        .font(.system(size: 16, weight: .bold))
                        .lineLimit(3)
                    Text("\(tracks.count) 首 · \(AggregatePlatformService.displayName(for: playlist.platformID))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Button {
                    playAll()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                        Text("播放全部 (\(tracks.count))")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(Theme.accentGradient, in: Capsule())
                    .shadow(color: Theme.accent.opacity(0.3),
                            radius: 6, y: 2)
                }
                .buttonStyle(.pressable)
                .disabled(tracks.isEmpty)

                DownloadCollectionButton(
                    tracks: tracks.map { Track(platformRef: $0) },
                    owner: "platform-playlist:\(playlist.id)",
                    name: isLikedList
                        ? AppLanguageBundle.localizedString("我喜欢的音乐")
                        : title,
                    compact: true)

                Button {
                    importToLocalPlaylist()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                        .background(.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("收藏")
            }
        }
    }

    private func playAll() {
        player.play(tracks: tracks.map { Track(platformRef: $0) }, source: .none,
                    preserveTrackSources: true)
    }

    private func importToLocalPlaylist() {
        let source = AggregatePlatformService
            .displayName(for: playlist.platformID)
        let result = LocalAggregatePlaylistStore.shared.importAsLocalPlaylist(
            name: title.isEmpty ? source : title,
            intro: String(localized: "从\(source)同步导入"),
            tracks: tracks.map { Track(platformRef: $0) })
        ToastCenter.shared.show(String(localized:
            "已导入到本地歌单「\(result.playlist.name)」（\(result.addedCount) 首）"))
    }

    private func play(_ ref: PlatformTrackRef) {
        player.play(tracks: tracks.map { Track(platformRef: $0) }, source: .none,
                    startAt: Track(platformRef: ref),
                    preserveTrackSources: true)
    }

    private func load() async {
        guard tracks.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result = try await AggregatePlatformService.playlistDetail(ref: playlist)
            tracks = result.tracks
            if let loadedTitle = result.playlist?.title, !loadedTitle.isEmpty {
                title = loadedTitle
            }
            if let cover = result.playlist?.coverURL, !cover.isEmpty {
                loadedCoverURL = cover
            }
        } catch {
            errorMessage = error.localizedDescription
            RunLogStore.shared.log(
                "平台歌单加载失败（\(playlist.platformID)）：\(error.localizedDescription)",
                level: .warning, category: "platforms")
        }
    }
}

// MARK: - Cross-platform favorites

struct CrossPlatformFavoritesView: View {
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var store = CrossPlatformFavoritesStore.shared

    var body: some View {
        Group {
            if store.favorites.isEmpty {
                VStack(spacing: 12) {
                    EmptyStateView(
                        icon: "heart.circle",
                        title: "还没有跨平台收藏",
                        subtitle: "在聚合搜索或平台歌单里点爱心收藏 QQ音乐与插件平台的歌曲")
                        .frame(minHeight: 240)
                    PlayerClearanceSpacer()
                }
            } else {
                List {
                    Section {
                        Button {
                            player.play(
                                tracks: store.favorites.map { Track(platformRef: $0) },
                                source: .none)
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                                .foregroundStyle(Theme.updateBlue)
                        }
                    }
                    Section {
                        ForEach(store.favorites) { ref in
                            Button {
                                player.play(
                                    tracks: store.favorites.map { Track(platformRef: $0) },
                                    source: .none,
                                    startAt: Track(platformRef: ref))
                            } label: {
                                PlatformTrackRow(
                                    ref: ref, showsBadge: false,
                                    likedHeart: true)
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(
                                top: 2, leading: 16,
                                bottom: 2, trailing: 16))
                            .listRowSeparator(.hidden)
                            .swipeActions {
                                Button(role: .destructive) {
                                    store.remove(ref)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    Section {
                        PlayerClearanceSpacer()
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("跨平台收藏")
    }
}

// MARK: - Platform artist

/// Beta17: QQ/汽水 singer page from categorized search. Header
/// mirrors the platform playlist header; tracks come from
/// `AggregatePlatformService.artistTracks` (name search filtered
/// to the artist — no unsigned singer-song-list endpoint).
struct PlatformArtistView: View {
    let artist: PlatformArtistRef

    @EnvironmentObject private var player: PlayerService
    @State private var tracks: [PlatformTrackRef] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if isLoading && tracks.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, tracks.isEmpty {
                VStack(spacing: 12) {
                    EmptyStateView(icon: "wifi.exclamationmark",
                                   title: "歌手加载失败",
                                   subtitle: LocalizedStringKey(errorMessage))
                        .frame(minHeight: 200)
                    Button("重试") { Task { await load() } }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.updateBlue)
                }
            } else {
                List {
                    Section {
                        header
                            .listRowInsets(EdgeInsets(
                                top: 12, leading: 16,
                                bottom: 8, trailing: 16))
                            .listRowSeparator(.hidden)
                    }
                    Section {
                        ForEach(tracks) { ref in
                            Button { play(ref) } label: {
                                PlatformTrackRow(ref: ref)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Section {
                        PlayerClearanceSpacer()
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(artist.name)
        .task { await load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                CachedAsyncImage(
                    url: artist.avatarURL?.resizedImageURL(384))
                    .frame(width: 120, height: 120)
                    .clipShape(Circle())
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(artist.name)
                        .font(.system(size: 16, weight: .bold))
                        .lineLimit(3)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                player.play(tracks: tracks.map { Track(platformRef: $0) },
                            source: .none, preserveTrackSources: true)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                    Text("播放全部 (\(tracks.count))")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Theme.accentGradient, in: Capsule())
                .shadow(color: Theme.accent.opacity(0.3), radius: 6, y: 2)
            }
            .buttonStyle(.pressable)
            .disabled(tracks.isEmpty)
        }
    }

    private var subtitle: String {
        var parts = [AggregatePlatformService.displayName(
            for: artist.platformID)]
        if let count = artist.trackCount {
            parts.append(String(localized: "\(count) 首"))
        }
        if let count = artist.albumCount {
            parts.append(String(localized: "\(count) 张专辑"))
        }
        return parts.joined(separator: " · ")
    }

    private func play(_ ref: PlatformTrackRef) {
        player.play(tracks: tracks.map { Track(platformRef: $0) },
                    source: .none, startAt: Track(platformRef: ref),
                    preserveTrackSources: true)
    }

    private func load() async {
        guard tracks.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            tracks = try await AggregatePlatformService.artistTracks(artist)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
