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

    /// Stage 3: iPhone landscape turns the library into a Cover Flow.
    /// Portrait (and iPad/Mac, whose vertical size class is regular)
    /// keeps the list exactly as before.
    private var showsCoverFlow: Bool {
        #if os(iOS)
        settings.coverFlowEnabled
            && verticalSizeClass == .compact
            && account.hasAuthCookie
            && !(account.createdPlaylists.isEmpty
                 && account.subscribedPlaylists.isEmpty
                 && account.likedSongsPlaylist == nil)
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
    }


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

                if !account.createdPlaylists.isEmpty {
                    Section("创建的歌单") {
                        ForEach(account.createdPlaylists) { playlist in
                            playlistRow(playlist)
                        }
                    }
                }

                if !account.subscribedPlaylists.isEmpty {
                    Section("收藏的歌单") {
                        ForEach(account.subscribedPlaylists) { playlist in
                            playlistRow(playlist)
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

    private func playlistRow(_ playlist: PlaylistSummary) -> some View {
        NavigationLink(value: Destination.playlist(playlist.id)) {
            HStack(spacing: 10) {
                CachedAsyncImage(url: playlist.coverURL?.resizedImageURL(80), animated: false)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name)
                        .font(.system(size: 14))
                        .lineLimit(1)
                    Text("\(playlist.trackCount) 首")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// 我喜欢的音乐 — pushable wrapper around the existing liked-songs playlist
/// detail. The sidebar/tab entries already open `PlaylistDetailView`
/// directly; this fills the missing `Destination.likedSongs` so links do not
/// need to know the playlist ID up front.
struct LikedSongsView: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openLogin) private var openLogin

    var body: some View {
        Group {
            if let playlist = account.likedSongsPlaylist, account.hasAuthCookie {
                PlaylistDetailView(playlistID: playlist.id, isLikedList: true)
                    .id(playlist.id)
            } else {
                VStack(spacing: 16) {
                    EmptyStateView(
                        icon: "heart.circle",
                        title: "登录后查看你喜欢的音乐"
                    )
                    .frame(minHeight: 240)
                    Button("登录") { openLogin() }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.updateBlue)
                    PlayerClearanceSpacer()
                }
            }
        }
        .task {
            if account.hasAuthCookie, account.likedSongsPlaylist == nil {
                await account.refreshLibrary()
            }
        }
    }
}
