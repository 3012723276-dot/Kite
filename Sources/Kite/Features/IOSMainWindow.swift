import SwiftUI

#if os(iOS)
public struct IOSMainWindow: View {
    @StateObject private var player = PlayerService.shared
    @StateObject private var account = AccountStore.shared
    @StateObject private var settings = SettingsManager.shared
    @StateObject private var toasts = ToastCenter.shared
    @StateObject private var updater = IOSUpdater.shared
    @StateObject private var artworkStore = NowPlayingArtworkStore()
    @Namespace private var nowPlayingTransition
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// The app's intended scheme, read on this ancestor so the search-active
    /// tab environment can't invert it (#31).
    private var resolvedColorScheme: ColorScheme {
        settings.appearance.colorScheme ?? systemColorScheme
    }

    @State private var selectedTab: IOSTab = .home

    /// Returning from the lock screen every few minutes must not rescan

    /// every download and playlist each time.

    @State private var lastForegroundRefresh: Date?
    @State private var showLogin = false
    @State private var showOnboarding = false
    @State private var homePath: [Destination] = []
    @State private var explorePath: [Destination] = []
    @State private var fmPath: [Destination] = []
    @State private var searchPath: [Destination] = []
    @State private var libraryPath: [Destination] = []
    @State private var iPadPath: [Destination] = []

    public init() {}

    public var body: some View {
        presentationRoot
            .modifier(OfflinePlaybackAlert(player: player, onDownloads: { openDestination(.downloaded) }, enabled: !player.showNowPlaying))
            .modifier(MeteredDownloadAlert(enabled: !player.showNowPlaying))
            .environmentObject(player)
            .environmentObject(account)
            .environmentObject(settings)
            .environmentObject(toasts)
            .environmentObject(artworkStore)
            .tint(Theme.accent)
            // In-app language (beta2): drives SwiftUI localized-string
            // lookup and date/number formatting; the Bundle redirect in
            // SettingsManager covers String(localized:) code paths.
            .environment(\.locale, Locale(identifier: settings.effectiveAppLanguage.rawValue))
            .preferredColorScheme(settings.appearance.colorScheme)
            .environment(\.openLogin, { showLogin = true })
            .environment(\.openDestination, openDestination)
            .modifier(PlaybackLifecycle())
            .task {
                RunLogStore.shared.log(
                    String(localized: "应用启动（\(AboutView.testChannel) 测试版）"),
                    category: "app"
                )
                if !settings.hasSeenOnboarding {
                    showOnboarding = true
                }
                await DownloadManager.shared.start()
                await account.bootstrap()
                // Don't stack the update sheet over first-launch onboarding.
                if settings.autoCheckUpdates, !showOnboarding {
                    IOSUpdater.shared.check(interactive: false)
                }
            }
            .onChange(of: scenePhase) { phase in
                guard phase == .active else { return }
                if let last = lastForegroundRefresh, Date().timeIntervalSince(last) < 300 { return }
                lastForegroundRefresh = Date()
                Task {
                    await DownloadManager.shared.refreshLibrary()
                    if DownloadManager.shared.network.connected { await account.refreshLibrary() }
                }
            }
            .task(id: settings.showMainWindowAmbientBackground) {
                artworkStore.setArtworkNeeded(settings.showMainWindowAmbientBackground)
            }
            .sheet(isPresented: $updater.showSheet) {
                IOSUpdaterSheet()
            }
            .sheet(isPresented: $showLogin) {
                LoginCenterView()
                    .environmentObject(account)
                    .environmentObject(toasts)
            }
            .fullScreenCover(isPresented: $showOnboarding) {
                OnboardingView()
                    .environmentObject(settings)
            }
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    if let toast = toasts.current {
                        ToastView(toast: toast)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if !player.hasCurrentTrack {
                        PlaybackHandoffBanner()
                    }
                }
                .padding(.top, 8)
            }
            .animation(.spring(duration: 0.3), value: toasts.current)
            .animation(.spring(duration: 0.35), value: player.hasCurrentTrack)
    }

    @ViewBuilder
    private var presentationRoot: some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            if #available(iOS 18.0, *) {
                zoomNowPlayingRoot
            } else {
                legacyPresentationRoot
            }
        } else {
            systemNowPlayingRoot
        }
    }

    private var systemNowPlayingRoot: some View {
        appContent
            .fullScreenCover(isPresented: $player.showNowPlaying) {
                systemNowPlayingPresentation
            }
    }

    @available(iOS 18.0, *)
    private var zoomNowPlayingRoot: some View {
        appContent
            .fullScreenCover(isPresented: $player.showNowPlaying) {
                systemNowPlayingPresentation
                    .navigationTransition(
                        .zoom(
                            sourceID: NowPlayingTransitionID.surface,
                            in: nowPlayingTransition
                        )
                    )
            }
    }

    @ViewBuilder
    private var systemNowPlayingPresentation: some View {
        if #available(iOS 16.4, *) {
            nowPlayingPresentation(
                usesSystemInteractiveDismissal: true,
                dismissAnimation: nil
            )
            .presentationBackground(.clear)
        } else {
            nowPlayingPresentation(
                usesSystemInteractiveDismissal: true,
                dismissAnimation: nil
            )
        }
    }

    private var legacyPresentationRoot: some View {
        ZStack {
            appContent

            if player.showNowPlaying {
                // Present full-screen with a bottom slide-up. A previous version
                // used `matchedGeometryEffect(.frame, isSource: false)` here to
                // zoom out of the mini player, but that copies the *source*
                // (mini-bar) frame onto this view — shrinking the whole
                // now-playing page to bar size, so on iOS 16/17 nothing
                // full-screen appeared (#28). The slide-up matches the
                // pull-down-to-dismiss gesture; iOS 18+ still gets the zoom.
                nowPlayingPresentation(
                    usesSystemInteractiveDismissal: false,
                    dismissAnimation: NowPlayingPresentationMetrics.presentationAnimation
                )
                .transition(.move(edge: .bottom))
                .zIndex(1)
            }
        }
        .animation(NowPlayingPresentationMetrics.presentationAnimation, value: player.showNowPlaying)
    }

    @ViewBuilder
    private var appContent: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            MainWindow(path: $iPadPath)
        } else {
            tabInterface
                .overlay {
                    if settings.showMainWindowAmbientBackground {
                        MainWindowAmbientBackground(
                            colors: artworkStore.colors,
                            intensity: settings.mainWindowAmbientBackgroundIntensity
                        )
                        .ignoresSafeArea()
                    }
                }
        }
    }

    private func nowPlayingPresentation(
        usesSystemInteractiveDismissal: Bool,
        dismissAnimation: Animation?
    ) -> some View {
        IOSNowPlayingPresentation(
            isPresented: $player.showNowPlaying,
            mode: settings.nowPlayingMode,
            usesSystemInteractiveDismissal: usesSystemInteractiveDismissal,
            dismissAnimation: dismissAnimation
        ) {
            NowPlayingView(onOpenDestination: openDestination)
                .environmentObject(player)
                .environmentObject(account)
                .environmentObject(settings)
        }
        .modifier(NowPlayingLoginPresenter())
    }

    /// Beta17: in iPhone landscape Cover Flow (the「我的」playlist
    /// wall and playlist-track flow) the whole bottom tab row —
    /// 推荐/精选/漫游/我的 plus search — is removed and only the
    /// mini player stays, pinned to the very bottom. Rotating back
    /// to portrait restores the tab bar. Other landscape pages keep
    /// the tab bar; this only applies where Cover Flow is showing.
    private var hidesTabBarForLandscapeCoverFlow: Bool {
        guard settings.coverFlowEnabled, verticalSizeClass == .compact else {
            return false
        }
        if selectedTab == .library, libraryPath.isEmpty {
            // Same gate as IOSLibraryView.showsCoverFlow: the wall
            // only replaces the list when an account is signed in.
            return account.hasAuthCookie
                || PlatformAccountStore.storedQQUin != nil
                || PlatformAccountStore.storedQishuiCookie != nil
        }
        switch binding(for: selectedTab).wrappedValue.last {
        case .playlist(_), .radarPlaylist(_), .platformPlaylist(_):
            return true
        default:
            return false
        }
    }

    @ViewBuilder
    private var tabInterface: some View {
        if hidesTabBarForLandscapeCoverFlow {
            landscapeCoverFlowInterface
        } else if #available(iOS 26.0, *) {
            iOS26TabInterface
        } else {
            customTabInterface
        }
    }

    /// Landscape Cover Flow chrome: the selected tab's stack with
    /// no tab bar at all, and the mini player alone at the bottom
    /// (material overlay form, same as the pre-iOS 26 interface).
    private var landscapeCoverFlowInterface: some View {
        ZStack(alignment: .bottom) {
            selectedTabStack

            if player.hasCurrentTrack {
                IOSMiniPlayerBar(presentation: .legacyOverlay)
                    .nowPlayingTransitionSource(in: nowPlayingTransition)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(AppAnimation.standard, value: player.hasCurrentTrack)
    }

    @ViewBuilder
    private var selectedTabStack: some View {
        switch selectedTab {
        case .home: tabStack(.home) { HomeView() }
        case .explore: tabStack(.explore) { ExploreView() }
        case .fm: tabStack(.fm) { FMView() }
        case .search: tabStack(.search) { SearchView(query: "") }
        case .library: tabStack(.library) { IOSLibraryView(showLogin: $showLogin) }
        }
    }

    /// Attach the bottom mini-player accessory only when something is playing.
    /// Leaving the modifier on with empty content still renders an empty,
    /// translucent accessory platter above the tab bar when idle (#35), so we
    /// apply it conditionally.
    @available(iOS 26.0, *)
    private var iOS26TabInterface: some View {
        iOS26TabView
            .tabBarMinimizeBehavior(.onScrollDown)
            // Apply the accessory through a ViewModifier so the TabView keeps a
            // single identity across the hasCurrentTrack toggle. An if/else here
            // churns the TabView identity, which detaches the accessory's
            // matchedTransitionSource and makes the now-playing zoom anchor at
            // the screen centre (#57); not applying it when idle keeps the empty
            // accessory platter gone (#35).
            .modifier(MiniPlayerAccessoryModifier(
                isActive: player.hasCurrentTrack,
                transitionNamespace: nowPlayingTransition,
                colorScheme: resolvedColorScheme
            ))
            .animation(AppAnimation.standard, value: player.hasCurrentTrack)
    }

    @available(iOS 26.0, *)
    private var iOS26TabView: some View {
        TabView(selection: $selectedTab) {
            Tab("推荐", systemImage: "house", value: .home) {
                tabStack(.home) { HomeView() }
            }

            Tab("精选", systemImage: "square.grid.2x2", value: .explore) {
                tabStack(.explore) { ExploreView() }
            }

            Tab("漫游", systemImage: "wave.3.right.circle", value: .fm) {
                tabStack(.fm) { FMView() }
            }

            Tab("我的", systemImage: "person.crop.circle", value: .library) {
                tabStack(.library) { IOSLibraryView(showLogin: $showLogin) }
            }

            Tab(value: .search, role: .search) {
                tabStack(.search) { SearchView(query: "") }
            } label: {
                Label("搜索", systemImage: "magnifyingglass")
            }
        }
        // Selected tab is blue (specified exception); each tab's
        // content re-applies the monochrome accent in `tabStack`
        // so controls inside pages do not turn blue with the bar.
        .tint(Theme.specifiedBlue)
    }

    private var customTabInterface: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                page(.home) { tabStack(.home) { HomeView() } }
                page(.explore) { tabStack(.explore) { ExploreView() } }
                page(.fm) { tabStack(.fm) { FMView() } }
                page(.search) { tabStack(.search) { SearchView(query: "") } }
                page(.library) { tabStack(.library) { IOSLibraryView(showLogin: $showLogin) } }
            }

            VStack(spacing: 8) {
                if player.hasCurrentTrack {
                    IOSMiniPlayerBar(presentation: .legacyOverlay)
                        .nowPlayingTransitionSource(in: nowPlayingTransition)
                        .padding(.horizontal, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                GlassTabBar(items: Self.tabItems, selection: $selectedTab) { tab in
                    popToRoot(tab)
                }
            }
            .padding(.bottom, 6)
        }
        .animation(AppAnimation.standard, value: player.hasCurrentTrack)
    }

    private func popToRoot(_ tab: IOSTab) {
        switch tab {
        case .home: homePath = []
        case .explore: explorePath = []
        case .fm: fmPath = []
        case .search: searchPath = []
        case .library: libraryPath = []
        }
    }

    private func openDestination(_ destination: Destination) {
        player.showNowPlaying = false
        if UIDevice.current.userInterfaceIdiom == .pad {
            iPadPath.appendIfNotCurrent(destination)
            return
        }

        let path = binding(for: selectedTab)
        var destinations = path.wrappedValue
        destinations.appendIfNotCurrent(destination)
        path.wrappedValue = destinations
    }

    @ViewBuilder
    private func tabStack<Content: View>(
        _ tab: IOSTab,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        NavigationStack(path: binding(for: tab)) {
            content().appDestinations()
        }
        .tint(Theme.accent)
    }

    @ViewBuilder
    private func page<Content: View>(
        _ tab: IOSTab,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        content()
            .opacity(selectedTab == tab ? 1 : 0)
            .allowsHitTesting(selectedTab == tab)
            .zIndex(selectedTab == tab ? 1 : 0)
    }

    private func binding(for tab: IOSTab) -> Binding<[Destination]> {
        switch tab {
        case .home: return $homePath
        case .explore: return $explorePath
        case .fm: return $fmPath
        case .search: return $searchPath
        case .library: return $libraryPath
        }
    }
}

enum IOSTab: Hashable {
    case home, explore, fm, search, library
}

extension IOSMainWindow {
    static let tabItems: [GlassTabBar.Item] = [
        .init(tab: .home, title: "推荐", icon: "house"),
        .init(tab: .explore, title: "精选", icon: "square.grid.2x2"),
        .init(tab: .fm, title: "漫游", icon: "dot.radiowaves.left.and.right"),
        .init(tab: .search, title: "搜索", icon: "magnifyingglass"),
        .init(tab: .library, title: "我的", icon: "person.crop.circle"),
    ]
}

private enum NowPlayingTransitionID {
    static let surface = "now-playing-surface"
}

/// Login requested from the player must be presented by the player itself:
/// the main window is already presenting its full-screen cover on iOS 18+.
/// Keeping this state here also makes cancellation return to the same player.
private struct NowPlayingLoginPresenter: ViewModifier {
    @EnvironmentObject private var account: AccountStore
    @State private var showLogin = false

    func body(content: Content) -> some View {
        content
            .environment(\.openLogin, { showLogin = true })
            .sheet(isPresented: $showLogin) {
                LoginCenterView()
                    .environmentObject(account)
            }
    }
}

// MARK: - Mini player bar for iOS

@available(iOS 26.0, *)
private struct MiniPlayerAccessoryModifier: ViewModifier {
    let isActive: Bool
    let transitionNamespace: Namespace.ID
    let colorScheme: ColorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if isActive {
            content.tabViewBottomAccessory {
                IOSMiniPlayerAccessory(transitionNamespace: transitionNamespace)
                    // Pin the scheme so the search-active tab environment
                    // doesn't flip the bar's text to white (#31).
                    .environment(\.colorScheme, colorScheme)
            }
        } else {
            content
        }
    }
}

@available(iOS 26.0, *)
private struct IOSMiniPlayerAccessory: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let transitionNamespace: Namespace.ID

    var body: some View {
        IOSMiniPlayerBar(presentation: presentation)
            // Match the complete system accessory, never only its artwork.
            .nowPlayingTransitionSource(in: transitionNamespace)
    }

    private var presentation: IOSMiniPlayerBar.Presentation {
        let placementIsInline = placement.map { $0 == .inline }
        return NowPlayingPresentationMetrics.shouldUseInlineMiniPlayerLayout(
            placementIsInline: placementIsInline
        ) ? .inlineAccessory : .bottomAccessory
    }
}

private extension View {
    @ViewBuilder
    func nowPlayingTransitionSource(in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            matchedTransitionSource(
                id: NowPlayingTransitionID.surface,
                in: namespace
            )
        } else {
            // Pre-18 presents full-screen with a slide transition (see
            // legacyPresentationRoot); no matched-geometry pairing needed.
            self
        }
    }
}

/// Renders mini-player content inside either a system-owned tab accessory or
/// the material-backed compatibility overlay used before iOS 26.
///
/// Do not add a background for `bottomAccessory` or `inlineAccessory`: the
/// tab view owns their Liquid Glass surface and adding another material creates
/// a visibly nested card.
struct IOSMiniPlayerBar: View {
    enum Presentation {
        case bottomAccessory
        case inlineAccessory
        case legacyOverlay

        var isInline: Bool { self == .inlineAccessory }
        var drawsBackground: Bool { self == .legacyOverlay }
    }

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var settings: SettingsManager
    let presentation: Presentation

    /// Beta17: the system only minimises the tab bar (and moves this
    /// accessory inline) on scroll — there is no API to trigger it —
    /// so after the configured idle time with no tap on this bar we
    /// collapse the bar's own layout to the same small inline form
    /// (no prev/next, smaller artwork/text). Any tap on the bar
    /// expands it again and restarts the idle timer.
    @State private var idleCollapsed = false
    @State private var interactionToken = 0

    private var isInline: Bool { presentation.isInline || idleCollapsed }

    var body: some View {
        playerBarSurface
            .simultaneousGesture(expandGesture)
            .animation(AppAnimation.standard, value: idleCollapsed)
            .task(id: idleTimerKey) { await collapseWhenIdle() }
            .onChange(of: presentation.isInline) { systemInline in
                // Scrolling back up re-expands the system bar; show
                // the full bar and restart the idle countdown.
                if !systemInline { registerInteraction() }
            }
            .onChange(of: player.currentTrack?.id) { _ in
                registerInteraction()
            }
            .onChange(of: settings.miniPlayerAutoCollapseDelay) { _ in
                // Changing the delay (incl. 关闭） expands first,
                // then the new countdown runs from zero.
                registerInteraction()
            }
    }

    private var idleTimerKey: String {
        "\(interactionToken)-\(settings.miniPlayerAutoCollapseDelay)-\(presentation.isInline)"
    }

    private func collapseWhenIdle() async {
        let delay = settings.miniPlayerAutoCollapseDelay
        guard delay > 0, !presentation.isInline, !idleCollapsed else { return }
        try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
        guard !Task.isCancelled else { return }
        idleCollapsed = true
    }

    private func registerInteraction() {
        idleCollapsed = false
        interactionToken += 1
    }

    @ViewBuilder
    private var playerBarSurface: some View {
        if presentation.drawsBackground {
            content
                .background(.regularMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 4) {
            Button(action: showNowPlaying) {
                trackSummary
            }
            .buttonStyle(.plain)
            .accessibilityLabel(nowPlayingAccessibilityLabel)
            .accessibilityHint("打开正在播放")

            if !isInline {
                Button(action: { registerInteraction(); player.previous() }) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .disabled(player.isFMMode)
                .opacity(player.isFMMode ? 0.35 : 1)
                .accessibilityLabel("上一首")
            }

            Button(action: { registerInteraction(); player.togglePlayPause() }) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: isInline ? 36 : 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

            if !isInline {
                Button(action: { registerInteraction(); player.next() }) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("下一首")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        // Idle-collapsed (but not system-inline): cap the width so
        // the bar itself reads as the small bar, centred in the
        // accessory/overlay instead of stretching full width.
        .frame(maxWidth: idleCollapsed && !presentation.isInline ? 300 : .infinity)
    }

    private var trackSummary: some View {
        HStack(alignment: .top, spacing: 8) {
            CachedAsyncImage(url: player.currentTrack?.album.picUrl?.resizedImageURL(128))
                .frame(
                    width: artworkSize,
                    height: artworkSize
                )
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 4, y: 1)

            VStack(alignment: .leading, spacing: metadataSpacing) {
                Text(player.currentTrack?.name ?? "")
                    .font(titleFont)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(player.currentTrack?.artistNames ?? "")
                    .font(artistFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .contentShape(Rectangle())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var artworkSize: CGFloat {
        isInline ? 28 : 32
    }

    private var titleFont: Font {
        .system(size: isInline ? 10 : 13, weight: .semibold)
    }

    private var artistFont: Font {
        .system(size: isInline ? 8 : 10)
    }

    private var metadataSpacing: CGFloat {
        isInline ? 2 : 3
    }

    private var nowPlayingAccessibilityLabel: String {
        let title = player.currentTrack?.name ?? AppLanguageBundle.localizedString("正在播放")
        guard let artist = player.currentTrack?.artistNames, !artist.isEmpty else {
            return title
        }
        return "\(title)，\(artist)"
    }

    private var expandGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onEnded { value in
                guard NowPlayingPresentationMetrics.shouldExpandFromMiniPlayer(
                    translation: value.translation.height,
                    predictedTranslation: value.predictedEndTranslation.height
                ) else { return }
                showNowPlaying()
            }
    }

    private func showNowPlaying() {
        // First tap on the idle-collapsed bar only expands it;
        // tapping the expanded bar opens the player as before.
        if idleCollapsed {
            registerInteraction()
            return
        }
        registerInteraction()
        if #available(iOS 18.0, *) {
            player.showNowPlaying = true
        } else {
            withAnimation(NowPlayingPresentationMetrics.presentationAnimation) {
                player.showNowPlaying = true
            }
        }
    }
}

// MARK: - iOS Library View

struct IOSLibraryView: View {
    @EnvironmentObject private var settings: SettingsManager
    @Binding var showLogin: Bool
    @EnvironmentObject private var account: AccountStore
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showSettings = false

    /// Stage 3: iPhone landscape turns「我的」into a Cover Flow of the
    /// user's playlists; portrait keeps the list.
    private var showsCoverFlow: Bool {
        settings.coverFlowEnabled
            && verticalSizeClass == .compact
            && (account.hasAuthCookie
                || PlatformAccountStore.storedQQUin != nil
                || PlatformAccountStore.storedQishuiCookie != nil)
    }

    var body: some View {
        Group {
            if showsCoverFlow {
                PlaylistCoverFlowPage()
            } else {
                list
            }
        }
        .navigationTitle(AppLanguageBundle.localizedString("我的"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .tint(.primary)
                .accessibilityLabel("设置")
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
                    .navigationTitle(AppLanguageBundle.localizedString("设置"))
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") {
                                showSettings = false
                            }
                        }
                    }
            }
            // Settings sheet only (beta2): values, the Done button and
            // row icons use the primary color — white in dark mode —
            // instead of the app-wide red accent. Toggles keep their own
            // green tint and the slider its primary tint inside Settings.
            .tint(.primary)
        }
    }

    private var list: some View {
        List {
            // Profile / Login header — Beta8 account switcher:
            // current display account + chevron.down, expanding to
            // every signed-in platform account (see
            // AccountSwitcherView). Signed out everywhere it keeps
            // the 登录音乐账号 entry.
            Section {
                SyncedLoginButtons()
                AccountSwitcherHeader(showLogin: $showLogin)
            }

            Section {
                NavigationLink(value: Destination.library) {
                    Label {
                        Text("资料库")
                    } icon: {
                        Image(systemName: "square.stack.3d.up.fill")
                            .foregroundStyle(Theme.specifiedBlue)
                    }
                }
                NavigationLink(value: Destination.downloaded) {
                    Label {
                        Text("已下载")
                    } icon: {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(Theme.specifiedBlue)
                    }
                }
            }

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
                if account.hasAuthCookie {
                    NavigationLink(value: Destination.localPlaylists) {
                        Label {
                            Text("我的歌单")
                        } icon: {
                            WovenKnotIcon(size: 20)
                                .foregroundStyle(.primary)
                        }
                    }
                    NavigationLink(value: Destination.daily) {
                        Label {
                            Text("每日推荐")
                        } icon: {
                            Image(systemName: "calendar")
                                .foregroundStyle(.primary)
                        }
                    }
                    NavigationLink(value: Destination.recents) {
                        Label {
                            Text("最近播放")
                        } icon: {
                            Image(systemName: "clock.fill")
                                .foregroundStyle(.primary)
                        }
                    }
                    NavigationLink(value: Destination.collections) {
                        Label {
                            Text("我的收藏")
                        } icon: {
                            Image(systemName: "star.fill")
                                .foregroundStyle(.primary)
                        }
                    }
                    NavigationLink(value: Destination.cloud) {
                        Label {
                            Text("音乐云盘")
                        } icon: {
                            Image(systemName: "icloud.fill")
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }

            if account.hasAuthCookie {
                if !account.subscribedPlaylists.isEmpty {
                    Section("收藏的歌单") {
                        ForEach(account.subscribedPlaylists) { playlist in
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
                }
            }

            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
            }
        }
    }
}
#endif
