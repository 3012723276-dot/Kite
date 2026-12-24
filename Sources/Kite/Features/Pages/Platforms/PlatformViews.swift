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

    @ObservedObject private var favorites = CrossPlatformFavoritesStore.shared
    @State private var showAddToLocalPlaylist = false

    var body: some View {
        HStack(spacing: 10) {
            CachedAsyncImage(url: ref.coverURL?.resizedImageURL(96), animated: false)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small,
                                            style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(ref.title)
                    .font(.system(size: 14))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if showsBadge { PlatformBadge(platformID: ref.platformID) }
                    Text(ref.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let durationMS = ref.durationMS, durationMS > 0 {
                Text(Self.durationText(durationMS))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Button {
                favorites.toggle(ref)
            } label: {
                Image(systemName: favorites.contains(ref) ? "heart.fill" : "heart")
                    .foregroundStyle(favorites.contains(ref) ? Theme.favoriteRed : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorites.contains(ref) ? "取消收藏" : "收藏")
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        #if os(iOS)
        .contextMenu {
            Button("添加到本地歌单…") {
                showAddToLocalPlaylist = true
            }
        }
        .sheet(isPresented: $showAddToLocalPlaylist) {
            AddToLocalPlaylistSheet(track: Track(platformRef: ref))
        }
        #endif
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

    private var cacheKey: String {
        "\(query)|\(includeNetease)|\(includeQQ)|\(includeSoda)|\(includePlugins)"
    }

    private var hasSearchPlugins: Bool {
        !AggregatePlatformService.enabledPlugins(capability: .search).isEmpty
    }

    var body: some View {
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
        .task(id: cacheKey) {
            await load()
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
                    .tint(Theme.updateBlue)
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
            HStack(spacing: 8) {
                Text(group.displayName)
                    .font(.headline)
                PlatformBadge(platformID: group.platformID)
                Spacer()
            }
            .padding(.horizontal, Theme.Layout.contentInset)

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
                        PlatformTrackRow(ref: ref)
                    }
                    .buttonStyle(.plain)
                    Divider().opacity(0.25).padding(.leading, 54)
                }
            }
            .padding(.horizontal, Theme.Layout.contentInset)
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

    @EnvironmentObject private var player: PlayerService
    @State private var tracks: [PlatformTrackRef] = []
    @State private var title: String
    @State private var isLoading = false
    @State private var errorMessage: String?

    init(playlist: PlatformPlaylistRef) {
        self.playlist = playlist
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
            } else {
                List {
                    Section {
                        Button {
                            playAll()
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                                .foregroundStyle(Theme.updateBlue)
                        }
                    }
                    Section {
                        ForEach(tracks) { ref in
                            Button {
                                play(ref)
                            } label: {
                                PlatformTrackRow(ref: ref)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Section {
                        PlayerClearanceSpacer()
                            .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(title.isEmpty
            ? AggregatePlatformService.displayName(for: playlist.platformID)
            : title)
        .toolbar {
            // Synced platform playlists are read-only in Kite: view,
            // play, or copy into a local playlist — no delete entry.
            if !tracks.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        importToLocalPlaylist()
                    } label: {
                        Label("导入到本地歌单",
                              systemImage: "square.and.arrow.down")
                    }
                }
            }
        }
        .task { await load() }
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
                                PlatformTrackRow(ref: ref)
                            }
                            .buttonStyle(.plain)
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
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("跨平台收藏")
    }
}
