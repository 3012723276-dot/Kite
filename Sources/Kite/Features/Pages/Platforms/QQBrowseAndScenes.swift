import SwiftUI

/// Stage 5 (iOS entries): QQ Music browse (toplists + playlist search)
/// and the 汽水-style scene page. Scenes map onto real data Kite can
/// already fetch — NetEase category playlists and QQ playlist search —
/// presented as scene cards; when a source is unavailable the section
/// shows its empty/error state instead of pretending.

struct QQMusicBrowseView: View {
    @State private var toplists: [QQMusicClient.Toplist] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchText = ""
    @State private var searchResults: [PlatformPlaylistRef] = []
    @State private var isSearching = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                searchSection
                toplistSection
                PlayerClearanceSpacer()
            }
            .padding(.top, 12)
        }
        .navigationTitle("QQ音乐")
        .task { await loadToplists() }
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索QQ音乐歌单", text: $searchText)
                    .noAutocapitalization()
                    .autocorrectionDisabled()
                    .onSubmit { Task { await search() } }
                if isSearching { ProgressView().controlSize(.small) }
            }
            .padding(10)
            .background(.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.standard,
                                             style: .continuous))
            .padding(.horizontal, Theme.Layout.contentInset)

            if !searchResults.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(searchResults) { playlist in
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
        }
    }

    @ViewBuilder
    private var toplistSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("QQ音乐排行榜")
                .font(.headline)
                .padding(.horizontal, Theme.Layout.contentInset)
            if isLoading && toplists.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else if let errorMessage, toplists.isEmpty {
                VStack(spacing: 12) {
                    EmptyStateView(icon: "wifi.exclamationmark",
                                   title: "排行榜加载失败",
                                   subtitle: LocalizedStringKey(errorMessage))
                        .frame(minHeight: 180)
                    Button("重试") { Task { await loadToplists(force: true) } }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.updateBlue)
                }
            } else if toplists.isEmpty {
                EmptyStateView(icon: "chart.bar", title: "暂无排行榜数据")
                    .frame(minHeight: 180)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: 16)],
                    alignment: .leading, spacing: 16
                ) {
                    ForEach(toplists) { toplist in
                        NavigationLink(value: Destination.platformPlaylist(
                            PlatformPlaylistRef(
                                platformID: QQMusicClient.platformID,
                                playlistID: "top:\(toplist.id)",
                                title: toplist.title,
                                coverURL: toplist.coverURL))) {
                            HStack(spacing: 14) {
                                CachedAsyncImage(
                                    url: toplist.coverURL?.resizedImageURL(256),
                                    animated: false)
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(
                                        cornerRadius: Theme.Radius.standard,
                                        style: .continuous))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(toplist.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    ForEach(Array(toplist.preview.enumerated()),
                                            id: \.offset) { index, line in
                                        Text("\(index + 1). \(line)")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .background(.primary.opacity(0.04),
                                        in: RoundedRectangle(
                                            cornerRadius: Theme.Radius.large,
                                            style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            }
        }
    }

    private func loadToplists(force: Bool = false) async {
        guard force || toplists.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            toplists = try await QQMusicClient.toplists()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func search() async {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }
        searchResults = (try? await QQMusicClient.searchPlaylists(
            keyword: keyword)) ?? []
    }
}

// MARK: - 汽水场景

/// One listening scene. `neteaseCategory` feeds the existing explore
/// category endpoint; `qqKeyword` feeds QQ playlist search.
struct QishuiScene: Identifiable, Hashable {
    var id: String
    var title: String
    var subtitle: String
    var systemImage: String
    var neteaseCategory: String
    var qqKeyword: String

    static let all: [QishuiScene] = [
        .init(id: "focus", title: "专注", subtitle: "写代码、读书时的背景声",
              systemImage: "brain.head.profile",
              neteaseCategory: "学习", qqKeyword: "专注 轻音乐"),
        .init(id: "workout", title: "运动", subtitle: "跑步健身的节奏",
              systemImage: "figure.run",
              neteaseCategory: "运动", qqKeyword: "运动 跑步"),
        .init(id: "sleep", title: "睡眠", subtitle: "睡前慢慢安静下来",
              systemImage: "moon.zzz.fill",
              neteaseCategory: "夜晚", qqKeyword: "睡眠 助眠"),
        .init(id: "relax", title: "放松", subtitle: "放空一会儿",
              systemImage: "leaf.fill",
              neteaseCategory: "放松", qqKeyword: "放松 治愈"),
        .init(id: "drive", title: "驾车", subtitle: "路上听的歌",
              systemImage: "car.fill",
              neteaseCategory: "驾车", qqKeyword: "驾车 公路"),
        .init(id: "work", title: "工作", subtitle: "不打扰的陪伴",
              systemImage: "briefcase.fill",
              neteaseCategory: "工作", qqKeyword: "工作 背景音乐"),
        .init(id: "heal", title: "治愈", subtitle: "心情低落时",
              systemImage: "heart.fill",
              neteaseCategory: "治愈", qqKeyword: "治愈 温暖"),
        .init(id: "happy", title: "快乐", subtitle: "把音量开大",
              systemImage: "sun.max.fill",
              neteaseCategory: "快乐", qqKeyword: "快乐 派对"),
    ]
}

struct QishuiScenesView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("按场景听歌")
                    .font(.headline)
                    .padding(.horizontal, Theme.Layout.contentInset)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)],
                    alignment: .leading, spacing: 14
                ) {
                    ForEach(QishuiScene.all) { scene in
                        NavigationLink(value: Destination.qishuiScene(scene.id)) {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: scene.systemImage)
                                    .font(.system(size: 26))
                                    .foregroundStyle(Theme.updateBlue)
                                Text(scene.title)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text(scene.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(.primary.opacity(0.04),
                                        in: RoundedRectangle(
                                            cornerRadius: Theme.Radius.large,
                                            style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                PlayerClearanceSpacer()
            }
            .padding(.top, 12)
        }
        .navigationTitle("汽水场景")
    }
}

struct QishuiSceneDetailView: View {
    let scene: QishuiScene

    @State private var neteasePlaylists: [PlaylistSummary] = []
    @State private var qqPlaylists: [PlatformPlaylistRef] = []
    @State private var isLoading = false
    @State private var loadFailed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isLoading && neteasePlaylists.isEmpty && qqPlaylists.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                } else if neteasePlaylists.isEmpty && qqPlaylists.isEmpty {
                    VStack(spacing: 12) {
                        EmptyStateView(
                            icon: "music.note.list",
                            title: loadFailed ? "场景歌单加载失败" : "这个场景暂时没有歌单",
                            subtitle: "可以稍后重试，或去探索页看看其他分类")
                            .frame(minHeight: 220)
                        Button("重试") { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.updateBlue)
                    }
                } else {
                    if !neteasePlaylists.isEmpty {
                        playlistShelf(title: "网易云音乐") {
                            ForEach(neteasePlaylists) { playlist in
                                NavigationLink(value: Destination.playlist(playlist.id)) {
                                    CoverCardBody(
                                        coverURL: playlist.coverURL?.resizedImageURL(384),
                                        title: playlist.name,
                                        playCount: playlist.playCount)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !qqPlaylists.isEmpty {
                        playlistShelf(title: "QQ音乐") {
                            ForEach(qqPlaylists) { playlist in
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
                    }
                }
                PlayerClearanceSpacer()
            }
            .padding(.top, 12)
        }
        .navigationTitle(scene.title)
        .task { await load() }
    }

    private func playlistShelf<Content: View>(
        title: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, Theme.Layout.contentInset)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) { content() }
                    .padding(.horizontal, Theme.Layout.contentInset)
            }
        }
    }

    private func load() async {
        isLoading = true
        loadFailed = false
        defer { isLoading = false }
        async let netease = try? NeteaseAPI.topPlaylists(
            category: scene.neteaseCategory, offset: 0)
        async let qq = try? QQMusicClient.searchPlaylists(keyword: scene.qqKeyword)
        neteasePlaylists = (await netease)?.playlists ?? []
        qqPlaylists = await qq ?? []
        loadFailed = neteasePlaylists.isEmpty && qqPlaylists.isEmpty
    }
}
