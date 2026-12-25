import SwiftUI

/// 私人漫游 — immersive personal FM page.
struct FMView: View {
    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openLogin) private var openLogin
    #if os(iOS)
    @StateObject private var roaming = RoamingStore.shared
    @StateObject private var platformAccounts = PlatformAccountStore.shared
    #endif
    @Environment(\.colorScheme) private var colorScheme

    private var isPhone: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .phone
        #else
        return false
        #endif
    }

    /// Whether the selected roaming source is signed in. macOS
    /// keeps the NetEase-only behaviour.
    private var canRoam: Bool {
        #if os(iOS)
        switch roaming.preferences.source {
        case .netease: return account.hasAuthCookie
        case .soda: return platformAccounts.hasQishuiCookie
        }
        #else
        return account.hasAuthCookie
        #endif
    }

    var body: some View {
        ZStack {
            backdrop
            if canRoam {
                content
            } else {
                loginPrompt
            }
        }
        .navigationTitle(AppLanguageBundle.localizedString("漫游"))
        .compatHiddenToolbarBackground()
        #if os(iOS)
        .toolbar {
            // Mode switch beside the source switch; the source
            // switch sits at the far right of the 漫游 title bar.
            ToolbarItemGroup(placement: .topBarTrailing) {
                modeMenu
                sourceButton
            }
        }
        #endif
    }

    #if os(iOS)
    /// Current source name + switch mark; tapping toggles between
    /// NetEase Cloud Music and Soda Music (roaming's only sources).
    private var sourceButton: some View {
        Button {
            roaming.toggleSource()
            player.applyRoamingPreferences()
        } label: {
            HStack(spacing: 4) {
                Text(AppLanguageBundle.localizedString(
                    roaming.preferences.source.titleKey))
                    .font(.system(size: 14, weight: .semibold))
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 12, weight: .semibold))
            }
        }
        .accessibilityLabel("切换播放源")
    }

    /// The current source's own native roaming modes; each
    /// platform remembers its mode separately.
    private var modeMenu: some View {
        Menu {
            if roaming.preferences.source == .netease {
                ForEach(NeteaseRoamingMode.allCases, id: \.self) { mode in
                    Button {
                        roaming.setNeteaseMode(mode)
                        player.applyRoamingPreferences()
                    } label: {
                        if roaming.preferences.neteaseMode == mode {
                            Label(AppLanguageBundle.localizedString(mode.titleKey),
                                  systemImage: "checkmark")
                        } else {
                            Text(AppLanguageBundle.localizedString(mode.titleKey))
                        }
                    }
                }
            } else {
                // 汽水音乐：偏好模式 + 全部场景模式，分组列出。
                Section(AppLanguageBundle.localizedString("偏好模式")) {
                    ForEach(SodaRoamingMode.preferenceModes,
                            id: \.self) { mode in
                        sodaModeButton(mode)
                    }
                }
                Section(AppLanguageBundle.localizedString("场景模式")) {
                    ForEach(SodaRoamingMode.sceneModes,
                            id: \.self) { mode in
                        sodaModeButton(mode)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(AppLanguageBundle.localizedString(
                    roaming.preferences.currentModeTitleKey))
                    .font(.system(size: 14, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
            }
        }
        .accessibilityLabel("切换模式")
    }

    private func sodaModeButton(_ mode: SodaRoamingMode) -> some View {
        Button {
            roaming.setSodaMode(mode)
            player.applyRoamingPreferences()
        } label: {
            if roaming.preferences.sodaMode == mode {
                Label(AppLanguageBundle.localizedString(mode.titleKey),
                      systemImage: "checkmark")
            } else {
                Text(AppLanguageBundle.localizedString(mode.titleKey))
            }
        }
    }
    #endif

    private var track: Track? {
        player.isFMMode ? player.currentTrack : nil
    }

    // MARK: - Backdrop

    private var backdrop: some View {
        ZStack {
            Platform.windowBackgroundColor
            if let cover = track?.album.picUrl?.resizedImageURL(384) {
                CachedAsyncImage(url: cover)
                    .scaledToFill()
                    .blur(radius: 80)
                    .opacity(colorScheme == .dark ? 0.45 : 0.3)
                    .saturation(1.4)
            }
            LinearGradient(
                colors: [.clear, Platform.windowBackgroundColor.opacity(0.6)],
                startPoint: .top, endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .animation(AppAnimation.smooth, value: track?.id)
    }

    // MARK: - Content

    private var content: some View {
        GeometryReader { geo in
            let maxDim: CGFloat = isPhone ? 240 : 300
            let coverDimension = max(110, min(maxDim, min(geo.size.width - 48, geo.size.height * 0.38)))
            let spacing: CGFloat = isPhone ? (geo.size.height < 520 ? 12 : 20) : 28

            VStack(spacing: spacing) {
                Spacer()

                ZStack {
                    if let cover = track?.album.picUrl?.resizedImageURL(768) {
                        CachedAsyncImage(url: cover)
                            .frame(width: coverDimension, height: coverDimension)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .shadow(color: .black.opacity(0.35), radius: 28, y: 14)
                    } else {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(.quaternary.opacity(0.4))
                            .frame(width: coverDimension, height: coverDimension)
                            .overlay(
                                Image(systemName: "wave.3.right.circle")
                                    .font(
                                        .system(
                                            size: max(32, coverDimension * 0.25),
                                            weight: .light
                                        )
                                    )
                                    .foregroundStyle(.tertiary)
                            )
                    }
                }
                .scaleEffect(player.isPlaying && player.isFMMode ? 1 : 0.94)
                .animation(AppAnimation.bouncy, value: player.isPlaying && player.isFMMode)

                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        Text(track?.name ?? AppLanguageBundle.localizedString("私人漫游"))
                            .font(
                                .system(
                                    size: isPhone && geo.size.height < 520 ? 18 : 22,
                                    weight: .bold
                                )
                            )
                            .lineLimit(1)
                        if track?.fee == 1 {
                            VIPBadge()
                        }
                    }
                    Text(track?.artistNames ?? AppLanguageBundle.localizedString("根据你的口味漫游好音乐"))
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: 420)

                if player.isFMMode {
                    controls
                } else {
                    Button {
                        player.startFM()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "wave.3.right")
                                .foregroundStyle(.white)
                            Text("开始漫游")
                                .foregroundStyle(.white)
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 28)
                            .padding(.vertical, 12)
                            .background(Theme.specifiedBlue, in: Capsule())
                            .shadow(color: Theme.specifiedBlue.opacity(0.35), radius: 10, y: 3)
                    }
                    .buttonStyle(.pressable)
                }

                Spacer()
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 40)
        }
    }

    private var controls: some View {
        HStack(spacing: 26) {
            Button {
                player.fmTrash()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 48, height: 48)
                    .background(.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.pressable)
            .help("不喜欢，换一首")

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Theme.specifiedBlueGradient)
                        .frame(width: 64, height: 64)
                        .shadow(color: Theme.specifiedBlue.opacity(0.4), radius: 12, y: 4)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.white)
                        .contentTransition(.opacity)
                }
            }
            .buttonStyle(.pressable)

            Button {
                player.fmNext()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 48, height: 48)
                    .background(.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.pressable)
            .help("下一首")

            if let track, track.platformRef == nil {
                LikeButton(trackID: track.id, size: 16)
                    .frame(width: 48, height: 48)
                    .background(.primary.opacity(0.06), in: Circle())
            }
        }
    }

    private var loginPromptSubtitle: LocalizedStringKey {
        #if os(iOS)
        return roaming.preferences.source == .soda
            ? "汽水音乐会根据你的听歌口味推荐音乐"
            : "网易云会根据你的听歌口味推荐音乐"
        #else
        return "网易云会根据你的听歌口味推荐音乐"
        #endif
    }

    private var loginPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: "wave.3.right.circle")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(.tertiary)
            Text("登录后开启私人漫游")
                .font(.headline)
            Text(loginPromptSubtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("登录") { openLogin() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.updateBlue)
        }
    }
}
