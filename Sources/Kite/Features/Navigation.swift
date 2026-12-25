import SwiftUI

extension Notification.Name {
    static let showDownloadedMusic = Notification.Name("Kite.showDownloadedMusic")
}

private struct OpenLoginKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct OpenDestinationKey: EnvironmentKey {
    static let defaultValue: (Destination) -> Void = { _ in }
}

extension EnvironmentValues {
    var openLogin: () -> Void {
        get { self[OpenLoginKey.self] }
        set { self[OpenLoginKey.self] = newValue }
    }

    var openDestination: (Destination) -> Void {
        get { self[OpenDestinationKey.self] }
        set { self[OpenDestinationKey.self] = newValue }
    }
}

struct PlayerChromeModifier: ViewModifier {
    @EnvironmentObject private var player: PlayerService
    let geometry: MainColumnGeometry

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                MainColumnPlayerBar(geometry: geometry)
            }
            .overlay(alignment: .trailing) {
                rightPanel
            }
            .animation(AppAnimation.standard, value: player.activePanel)
    }

    @ViewBuilder
    private var rightPanel: some View {
        if let panel = player.activePanel {
            Group {
                switch panel {
                case .lyrics:
                    LyricsPanel()
                case .queue:
                    QueuePanel()
                #if os(iOS)
                case .comments:
                    SongCommentsColumn(isPanel: true)
                #endif
                }
            }
            .padding(.top, 12)
            .padding(.bottom, Theme.Layout.playerChromeClearance + 10)
            .padding(.trailing, 16)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }
}

private struct MainColumnPlayerBar: View {
    @ObservedObject var geometry: MainColumnGeometry

    var body: some View {
        PlayerBar().frame(width: geometry.layout.width)
    }
}

enum SidebarItem: Hashable {
    case downloaded
    case home
    case explore
    case fm
    case search
    case likedSongs
    case daily
    case recents
    case collections
    case cloud
    case playlist(Int)
}

enum Destination: Hashable {
    case downloaded, downloadTasks
    case playlist(Int)
    case radarPlaylist(Int)
    case album(Int)
    case artist(Int)
    case daily
    case toplists
    case recents
    case collections
    case cloud
    case search(String)
    // Stage 1 (Coda parity, iOS entries): standalone library / liked songs
    // and the about and run-log pages.
    case library
    case likedSongs
    case about
    case runLog
    // Stage 2 (Coda parity, iOS entries): listening report and the
    // imported local-music library.
    case listeningReport
    case localMusic
    // Stage 4 (Coda parity, iOS entry): plugins and custom sources.
    case plugins
    // Stage 5 (Coda parity, iOS entries): multi-platform accounts,
    // QQ browse, 汽水 scenes, platform playlists, cross-platform
    // favorites.
    case platformAccounts
    case qqBrowse
    case qishuiScenes
    case qishuiScene(String)
    case platformPlaylist(PlatformPlaylistRef)
    case platformArtist(PlatformArtistRef)
    case crossPlatformFavorites
    // Beta7 (iOS entries): device-only aggregate playlists + detail.
    case localPlaylists
    case localPlaylist(UUID)
}

extension Array where Element == Destination {
    mutating func appendIfNotCurrent(_ destination: Destination) {
        guard last != destination else { return }
        append(destination)
    }
}

/// Registers all shared navigation destinations on a stack.
struct DestinationsModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationDestination(for: Destination.self) { destination in
            Group {
                switch destination {
                case .downloaded:
                    DownloadedMusicView()
                case .downloadTasks:
                    DownloadTasksView()
                case .playlist(let id):
                    PlaylistDetailView(playlistID: id)
                case .radarPlaylist(let id):
                    PlaylistDetailView(playlistID: id, recommendationContext: .radar)
                case .album(let id):
                    AlbumDetailView(albumID: id)
                case .artist(let id):
                    ArtistDetailView(artistID: id)
                case .daily:
                    DailySongsView()
                case .toplists:
                    ToplistsView()
                case .recents:
                    RecentsView()
                case .collections:
                    CollectionsView()
                case .cloud:
                    CloudView()
                case .search(let query):
                    SearchView(query: query)
                case .library:
                    LibraryView()
                case .likedSongs:
                    LikedSongsView()
                case .about:
                    AboutView()
                case .runLog:
                    RunLogView()
                case .listeningReport:
                    ListeningReportView()
                case .localMusic:
                    LocalMusicView()
                case .plugins:
                    PluginsView()
                case .platformAccounts:
                    PlatformAccountsView()
                case .qqBrowse:
                    QQMusicBrowseView()
                case .qishuiScenes:
                    QishuiScenesView()
                case .qishuiScene(let id):
                    if let scene = QishuiScene.all.first(where: { $0.id == id }) {
                        QishuiSceneDetailView(scene: scene)
                    } else {
                        QishuiScenesView()
                    }
                case .platformPlaylist(let playlist):
                    PlatformPlaylistView(playlist: playlist)
                case .platformArtist(let artist):
                    PlatformArtistView(artist: artist)
                case .crossPlatformFavorites:
                    CrossPlatformFavoritesView()
                case .localPlaylists:
                    LocalPlaylistsView()
                case .localPlaylist(let id):
                    LocalPlaylistDetailView(playlistID: id)
                }
            }
            .playerContentInset()
        }
    }
}

extension View {
    func playerChrome(geometry: MainColumnGeometry) -> some View {
        modifier(PlayerChromeModifier(geometry: geometry))
    }

    /// Pages clear the floating player bar with an explicit trailing
    /// `PlayerClearanceSpacer` in their scroll content; safeAreaPadding
    /// proved unreliable inside navigation stacks (#12).
    func playerContentInset() -> some View {
        self
    }

    func appDestinations() -> some View {
        modifier(DestinationsModifier())
    }
}

/// Trailing spacer for scrollable pages so the last row clears the
/// floating player bar.
struct PlayerClearanceSpacer: View {
    @EnvironmentObject private var player: PlayerService

    var body: some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            // On iOS 26+, the native TabView bottom accessory automatically
            // expands the content safe area insets; keep only the breathing margin.
            Color.clear.frame(height: Theme.Layout.scrollBreathingMargin)
        } else {
            // On iOS < 26, customTabInterface floats above content and requires
            // explicit bottom clearance.
            Color.clear.frame(
                height: player.hasCurrentTrack
                    ? Theme.Layout.FloatingChrome.fullChromeClearance
                    : Theme.Layout.FloatingChrome.tabBarClearance
            )
        }
        #else
        Color.clear.frame(
            height: Theme.Layout.playerChromeClearance + Theme.Layout.scrollBreathingMargin
        )
        #endif
    }
}
