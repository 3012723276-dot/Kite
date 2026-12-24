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

    private var list: some View {
        List {
            if account.hasAuthCookie {
                Section("我的音乐") {
                    NavigationLink(value: Destination.likedSongs) {
                        Label {
                            Text("我喜欢的音乐")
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
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    #endif
                    NavigationLink(value: Destination.daily) {
                        Label("每日推荐", systemImage: "calendar")
                    }
                    NavigationLink(value: Destination.recents) {
                        Label("最近播放", systemImage: "clock.fill")
                    }
                    NavigationLink(value: Destination.collections) {
                        Label("我的收藏", systemImage: "star.fill")
                    }
                    NavigationLink(value: Destination.cloud) {
                        Label("音乐云盘", systemImage: "icloud.fill")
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
                                .foregroundStyle(Theme.updateBlue)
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
                    Label("听歌报告", systemImage: "chart.bar.fill")
                }
                NavigationLink(value: Destination.localMusic) {
                    Label("本地音乐", systemImage: "folder.fill")
                }
                NavigationLink(value: Destination.crossPlatformFavorites) {
                    Label("跨平台收藏", systemImage: "heart.circle.fill")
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
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
                NavigationLink(value: Destination.platformAccounts) {
                    Label("平台账号", systemImage: "person.2.fill")
                }
            }
            #endif

            Section {
                NavigationLink(value: Destination.downloaded) {
                    Label("已下载", systemImage: "arrow.down.circle.fill")
                }
                NavigationLink(value: Destination.downloadTasks) {
                    Label("下载任务", systemImage: "arrow.down.to.line")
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
