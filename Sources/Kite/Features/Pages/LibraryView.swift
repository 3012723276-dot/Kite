import SwiftUI

/// 资料库 — standalone aggregate page for the user's library: liked songs,
/// daily recs, recents, collections, cloud disk, downloads and playlists.
///
/// Kite already surfaces these entries inside the iPhone「我的」tab
/// (`IOSLibraryView`) and the iPad/Mac sidebar; this page fills the gap of a
/// single pushable `Destination.library` so other pages (and later stages)
/// can link to the whole library without duplicating the rows' targets.
struct LibraryView: View {
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.openLogin) private var openLogin
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #if os(iOS)
    /// QQ音乐/汽水音乐 created playlists synced for the
    /// 创建的歌单 section (Beta14). Empty until loaded, and stays
    /// empty when a platform is signed out or sync fails — the
    /// section never invents rows.
    @State private var qqCreatedPlaylists: [PlatformPlaylistRef] = []
    @State private var sodaPlaylists: [PlatformPlaylistRef] = []
    @ObservedObject private var localPlaylists =
        LocalAggregatePlaylistStore.shared
    #endif

    /// Stage 3: iPhone landscape turns the library into a Cover Flow.
    /// Portrait (and iPad/Mac, whose vertical size class is regular)
    /// keeps the list exactly as before.
    private var showsCoverFlow: Bool {
        #if os(iOS)
        settings.coverFlowEnabled
            && verticalSizeClass == .compact
            && (account.hasAuthCookie
                || PlatformAccountStore.storedQQUin != nil
                || PlatformAccountStore.storedQishuiCookie != nil)
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            #if os(iOS)
            if showsCoverFlow {
                PlaylistCoverFlowPage()
            } else {
                list
            }
            #else
            list
            #endif
        }
        .navigationTitle("资料库")
        .task {
            if account.hasAuthCookie, account.userPlaylists.isEmpty {
                await account.refreshLibrary()
            }
        }
        #if os(iOS)
        .task { await loadPlatformCreatedPlaylists() }
        #endif
    }

    #if os(iOS)
    /// QQ: only the created bucket (collected playlists stay out
    /// of 创建的歌单); the counts/titles and any failure are
    /// logged — a silent empty created bucket is how Beta15 hid
    /// the misclassification. Soda's account endpoint returns the user's
    /// own playlists without a created/collected split, so they
    /// are shown as returned; failure leaves the rows absent.
    private func loadPlatformCreatedPlaylists() async {
        async let qq: [PlatformPlaylistRef] = {
            guard PlatformAccountStore.storedQQUin != nil else { return [] }
            do {
                let playlists = try await QQMusicClient.userPlaylists()
                await MainActor.run {
                    RunLogStore.shared.log(
                        "资料库创建区 QQ歌单：创建\(playlists.created.count)个"
                        + "（\(playlists.created.map(\.title).joined(separator: "、"))），"
                        + "收藏\(playlists.subscribed.count)个不进创建区",
                        category: "qqmusic")
                }
                return playlists.created
            } catch {
                await MainActor.run {
                    RunLogStore.shared.log(
                        "资料库创建区 QQ歌单同步失败：\(error.localizedDescription)",
                        level: .warning, category: "qqmusic")
                }
                return []
            }
        }()
        async let soda: [PlatformPlaylistRef] = {
            guard PlatformAccountStore.storedQishuiCookie != nil,
                  let playlists = try? await SodaMusicClient.userPlaylists()
            else { return [] }
            return playlists
        }()
        qqCreatedPlaylists = await qq
        sodaPlaylists = await soda
    }
    #endif


    /// Row-icon color: monochrome black/white following the color
    /// scheme on iPhone/iPad (Beta9), NetEase red on Mac. The
    /// 我喜欢的音乐 heart + title are the one red exception.
    private var rowIconColor: Color {
        #if os(iOS)
        .primary
        #else
        Theme.accent
        #endif
    }

    private var list: some View {
        List {
            if account.hasAuthCookie {
                Section("我的音乐") {
                    NavigationLink(value: Destination.likedSongs) {
                        Label {
                            Text("我喜欢的音乐")
                                .foregroundStyle(Theme.favoriteRed)
                        } icon: {
                            Image(systemName: "heart.fill")
                                .foregroundStyle(Theme.favoriteRed)
                        }
                    }
                    #if os(iOS)
                    NavigationLink(value: Destination.localPlaylists) {
                        Label {
                            Text("我的歌单")
                        } icon: {
                            WovenKnotIcon(size: 20)
                                .foregroundStyle(rowIconColor)
                        }
                    }
                    #endif
                    NavigationLink(value: Destination.daily) {
                        Label {
                            Text("每日推荐")
                        } icon: {
                            Image(systemName: "calendar")
                                .foregroundStyle(rowIconColor)
                        }
                    }
                    NavigationLink(value: Destination.recents) {
                        Label {
                            Text("最近播放")
                        } icon: {
                            Image(systemName: "clock.fill")
                                .foregroundStyle(rowIconColor)
                        }
                    }
                    NavigationLink(value: Destination.collections) {
                        Label {
                            Text("我的收藏")
                        } icon: {
                            Image(systemName: "star.fill")
                                .foregroundStyle(rowIconColor)
                        }
                    }
                    NavigationLink(value: Destination.cloud) {
                        Label {
                            Text("音乐云盘")
                        } icon: {
                            Image(systemName: "icloud.fill")
                                .foregroundStyle(rowIconColor)
                        }
                    }
                }

            } else {
                Section {
                    Button {
                        openLogin()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.system(size: 32))
                                .foregroundStyle(rowIconColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("登录音乐账号")
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text("网易云 / QQ音乐 / 汽水音乐扫码登录")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }

            // 创建的歌单 aggregates every signed-in platform
            // (Beta14): NetEase + QQ音乐 created + 汽水音乐 own
            // playlists, each row badged with its platform.
            // Collected playlists never enter this section.
            if hasCreatedPlaylists {
                Section("创建的歌单") {
                    #if os(iOS)
                    ForEach(localPlaylists.playlists) { playlist in
                        localPlaylistRow(playlist)
                    }
                    #endif
                    ForEach(account.createdPlaylists) { playlist in
                        playlistRow(playlist, showsBadge: true)
                    }
                    #if os(iOS)
                    ForEach(qqCreatedPlaylists) { ref in
                        platformPlaylistRow(ref)
                    }
                    ForEach(sodaPlaylists) { ref in
                        platformPlaylistRow(ref)
                    }
                    #endif
                }
            }

            if !account.subscribedPlaylists.isEmpty {
                Section("收藏的歌单") {
                    ForEach(account.subscribedPlaylists) { playlist in
                        playlistRow(playlist)
                    }
                }
            }

            #if os(iOS)
            Section {
                NavigationLink(value: Destination.listeningReport) {
                    Label {
                            Text("听歌报告")
                        } icon: {
                            Image(systemName: "chart.bar.fill")
                                .foregroundStyle(rowIconColor)
                        }
                }
                NavigationLink(value: Destination.localMusic) {
                    Label {
                            Text("本地音乐")
                        } icon: {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(rowIconColor)
                        }
                }
                NavigationLink(value: Destination.crossPlatformFavorites) {
                    Label {
                            Text("跨平台收藏")
                        } icon: {
                            Image(systemName: "heart.circle.fill")
                                .foregroundStyle(rowIconColor)
                        }
                }
                // Logged-out users still reach their device-only
                // playlists here; logged-in users get the「我的歌单」
                // row in 我的音乐 above instead of a duplicate.
                if !account.hasAuthCookie {
                    NavigationLink(value: Destination.localPlaylists) {
                        Label {
                            Text("我的歌单")
                        } icon: {
                            WovenKnotIcon(size: 20)
                                .foregroundStyle(rowIconColor)
                        }
                    }
                }
                NavigationLink(value: Destination.platformAccounts) {
                    Label {
                            Text("平台账号")
                        } icon: {
                            Image(systemName: "person.2.fill")
                                .foregroundStyle(rowIconColor)
                        }
                }
            }
            #endif

            Section {
                NavigationLink(value: Destination.downloaded) {
                    Label {
                            Text("已下载")
                        } icon: {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(rowIconColor)
                        }
                }
                NavigationLink(value: Destination.downloadTasks) {
                    Label {
                            Text("下载任务")
                        } icon: {
                            Image(systemName: "arrow.down.to.line")
                                .foregroundStyle(rowIconColor)
                        }
                }
            }

            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
            }
        }
    }

    private var hasCreatedPlaylists: Bool {
        #if os(iOS)
        !account.createdPlaylists.isEmpty
            || !localPlaylists.playlists.isEmpty
            || !qqCreatedPlaylists.isEmpty
            || !sodaPlaylists.isEmpty
        #else
        !account.createdPlaylists.isEmpty
        #endif
    }

    private func playlistRow(_ playlist: PlaylistSummary,
                             showsBadge: Bool = false) -> some View {
        NavigationLink(value: Destination.playlist(playlist.id)) {
            HStack(spacing: 10) {
                CachedAsyncImage(url: playlist.coverURL?.resizedImageURL(80), animated: false)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name)
                        .font(.system(size: 14))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if showsBadge {
                            PlatformBadge(platformID: "netease")
                        }
                        Text("\(playlist.trackCount) 首")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    #if os(iOS)
    private func localPlaylistRow(
        _ playlist: LocalAggregatePlaylist
    ) -> some View {
        NavigationLink(value: Destination.localPlaylist(playlist.id)) {
            HStack(spacing: 10) {
                LocalPlaylistCoverView(playlist: playlist, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name)
                        .font(.system(size: 14))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text("本地歌单")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.updateBlue.opacity(0.12),
                                        in: Capsule())
                            .foregroundStyle(Theme.updateBlue)
                        Text("\(playlist.entries.count) 首")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func platformPlaylistRow(
        _ ref: PlatformPlaylistRef
    ) -> some View {
        NavigationLink(value: Destination.platformPlaylist(ref)) {
            HStack(spacing: 10) {
                CachedAsyncImage(url: ref.coverURL?.resizedImageURL(80),
                                 animated: false)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 6,
                                                style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(ref.title)
                        .font(.system(size: 14))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        PlatformBadge(platformID: ref.platformID)
                        if let trackCount = ref.trackCount {
                            Text("\(trackCount) 首")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
    #endif
}

/// 我喜欢的音乐 — Beta11: platform switcher on iPhone/iPad
/// (网易云音乐 / QQ音乐 / 汽水音乐) over each platform's liked
/// playlist. Mac keeps the NetEase-only page.
struct LikedSongsView: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openLogin) private var openLogin
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// Beta18: iPhone landscape (Cover Flow) moves the
    /// 网易云音乐/QQ音乐/汽水音乐 switcher to the very top
    /// (navigation bar centre) where it stays tappable instead
    /// of sitting under the covers; portrait keeps it in-body.
    private var isLandscape: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    #if os(iOS)
    private enum LikedPlatform: String, CaseIterable, Identifiable {
        case netease, qq, qishui
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .netease: return "网易云音乐"
            case .qq: return "QQ音乐"
            case .qishui: return "汽水音乐"
            }
        }
    }

    /// Default tab follows the head of Settings → 播放源顺序
    /// (插件 first → first of the three music platforms).
    @State private var platform: LikedPlatform = {
        switch PlaybackSourceID.firstMusicPlatform(
            in: SettingsManager.shared.playbackSourceOrder) {
        case .qqmusic: return .qq
        case .qishui: return .qishui
        default: return .netease
        }
    }()
    @State private var platformRef: PlatformPlaylistRef?
    @State private var isLoadingPlatform = false
    @State private var platformError: String?
    #endif

    var body: some View {
        #if os(iOS)
        VStack(spacing: 0) {
            if !isLandscape {
                platformPicker
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }

            Group {
                switch platform {
                case .netease:
                    neteaseLiked
                case .qq, .qishui:
                    platformLiked
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("我喜欢的音乐")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isLandscape {
                ToolbarItem(placement: .principal) {
                    platformPicker
                        .frame(width: 380)
                }
            }
        }
        .task(id: platform) { await loadPlatformLiked() }
        .task {
            if account.hasAuthCookie, account.likedSongsPlaylist == nil {
                await account.refreshLibrary()
            }
        }
        #else
        neteaseLiked
            .task {
                if account.hasAuthCookie, account.likedSongsPlaylist == nil {
                    await account.refreshLibrary()
                }
            }
        #endif
    }

    @ViewBuilder
    private var neteaseLiked: some View {
        if let playlist = account.likedSongsPlaylist, account.hasAuthCookie {
            PlaylistDetailView(playlistID: playlist.id, isLikedList: true)
                .id(playlist.id)
        } else {
            signedOut(title: "登录后查看你喜欢的音乐")
        }
    }

    #if os(iOS)
    private var platformPicker: some View {
        Picker("我喜欢的音乐", selection: $platform) {
            ForEach(LikedPlatform.allCases) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private var platformLiked: some View {
        if !isSignedInToPlatform {
            signedOut(title: platform == .qq
                ? "登录后查看QQ音乐我喜欢的音乐"
                : "登录后查看汽水音乐我喜欢的音乐")
        } else if isLoadingPlatform && platformRef == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let platformRef {
            PlatformPlaylistView(playlist: platformRef, isLikedList: true)
                .id(platformRef.playlistID)
        } else {
            VStack(spacing: 12) {
                EmptyStateView(
                    icon: "heart.circle",
                    title: platform == .qq
                        ? "未找到QQ音乐「我喜欢」歌单"
                        : "未找到汽水音乐「我喜欢」歌单",
                    subtitle: platformError.map { LocalizedStringKey($0) })
                    .frame(minHeight: 240)
                Button("重试") { Task { await loadPlatformLiked(force: true) } }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.updateBlue)
                PlayerClearanceSpacer()
            }
        }
    }

    private var isSignedInToPlatform: Bool {
        switch platform {
        case .netease: return account.hasAuthCookie
        case .qq: return PlatformAccountStore.storedQQUin != nil
        case .qishui: return PlatformAccountStore.storedQishuiCookie != nil
        }
    }

    private func loadPlatformLiked(force: Bool = false) async {
        guard platform != .netease, isSignedInToPlatform else { return }
        if !force, platformRef?.platformID
            == (platform == .qq ? QQMusicClient.platformID
                                : SodaMusicClient.platformID) {
            return
        }
        isLoadingPlatform = true
        platformError = nil
        defer { isLoadingPlatform = false }
        do {
            switch platform {
            case .qq:
                let playlists = try await QQMusicClient.userPlaylists()
                platformRef = QQMusicClient.likedPlaylist(in: playlists)
            case .qishui:
                let playlists = try await SodaMusicClient.userPlaylists()
                platformRef = SodaMusicClient.likedPlaylist(in: playlists)
            case .netease:
                break
            }
        } catch is CancellationError {
            return
        } catch {
            platformRef = nil
            platformError = error.localizedDescription
        }
    }
    #endif

    private func signedOut(title: LocalizedStringKey) -> some View {
        VStack(spacing: 16) {
            EmptyStateView(icon: "heart.circle", title: title)
                .frame(minHeight: 240)
            Button("登录") { openLogin() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.updateBlue)
            PlayerClearanceSpacer()
        }
    }
}
