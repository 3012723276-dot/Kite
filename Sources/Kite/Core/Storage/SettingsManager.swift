import ObjectiveC
import SwiftUI

enum AudioQuality: String, CaseIterable, Identifiable {
    // Declaration order is the shared ladder order (selectedTier,
    // offline-cache ranking). The QQ-only tiers sit at their QQ
    // rank: NAC between 标准 and HQ, 臻品音质 / 臻品全景声 above
    // Hi-Res. They are only offered for QQ音乐 (see
    // PlaybackSourceID.qualityTiers); other platforms map them
    // down via `neteaseLevel`.
    case standard
    case nac
    case higher
    case exhigh
    case lossless
    case hires
    case zhenpin
    case atmos

    /// NetEase `level` parameter for this tier: QQ-only tiers map
    /// to the nearest NetEase rung instead of sending a level
    /// NetEase does not know.
    var neteaseLevel: String {
        switch self {
        case .nac: return AudioQuality.standard.rawValue
        case .zhenpin, .atmos: return AudioQuality.hires.rawValue
        default: return rawValue
        }
    }

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return AppLanguageBundle.localizedString("标准")
        case .nac: return "NAC"
        case .higher: return AppLanguageBundle.localizedString("较高")
        case .exhigh: return AppLanguageBundle.localizedString("极高")
        case .lossless: return AppLanguageBundle.localizedString("无损")
        case .hires: return "Hi-Res"
        case .zhenpin: return AppLanguageBundle.localizedString("臻品音质")
        case .atmos: return AppLanguageBundle.localizedString("臻品全景声")
        }
    }

    var badge: String {
        switch self {
        case .standard: return AppLanguageBundle.localizedString("标准")
        case .nac: return "NAC"
        case .higher: return AppLanguageBundle.localizedString("较高")
        case .exhigh: return AppLanguageBundle.localizedString("极高")
        case .lossless: return AppLanguageBundle.localizedString("无损")
        case .hires: return AppLanguageBundle.localizedString("高解析")
        case .zhenpin: return AppLanguageBundle.localizedString("臻品音质")
        case .atmos: return AppLanguageBundle.localizedString("臻品全景声")
        }
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case auto, light, dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return AppLanguageBundle.localizedString("跟随系统")
        case .light: return AppLanguageBundle.localizedString("浅色")
        case .dark: return AppLanguageBundle.localizedString("深色")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// In-app language (beta2). Each option is always shown in its own script —
/// never translated — so 简体中文 stays 简体中文, 繁體中文 stays 繁體中文,
/// and English stays English, whichever UI language is active.
enum AppLanguage: String, CaseIterable, Identifiable {
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case english = "en"
    case japanese = "ja"
    case korean = "ko"

    var id: String { rawValue }

    var nativeName: String {
        switch self {
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .english: return "English"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    /// The language the app bundle itself would pick for the system language.
    static var systemDefault: AppLanguage {
        let first = Bundle.main.preferredLocalizations.first ?? ""
        if first.hasPrefix("zh-Hant") { return .traditionalChinese }
        if first.hasPrefix("zh") { return .simplifiedChinese }
        if first.hasPrefix("ja") { return .japanese }
        if first.hasPrefix("ko") { return .korean }
        return .english
    }
}

/// What to show above Japanese lyrics.
enum LyricsAnnotation: String, CaseIterable, Identifiable {
    case off
    case romaji
    case furigana

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return AppLanguageBundle.localizedString("关闭")
        case .romaji: return AppLanguageBundle.localizedString("罗马音")
        case .furigana: return AppLanguageBundle.localizedString("汉字读音")
        }
    }
}

public enum NowPlayingMode: String, CaseIterable, Identifiable {
    case vinyl
    case classic
    case immersive
    case minimal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vinyl: return AppLanguageBundle.localizedString("黑胶模式")
        case .classic: return AppLanguageBundle.localizedString("经典模式")
        case .immersive: return AppLanguageBundle.localizedString("沉浸模式")
        case .minimal: return AppLanguageBundle.localizedString("简洁模式")
        }
    }
}

@MainActor
final class SettingsManager: ObservableObject {
    static let shared = SettingsManager()

    /// Internal rather than private: `AudioCache` reads its own limit straight
    /// from `UserDefaults` before any settings object exists, and must spell
    /// the key the same way.
    enum Keys {
        static let quality = "settings.audioQuality"
        static let appearance = "settings.appearance"
        static let nowPlayingMode = "settings.nowPlayingMode"
        static let openAlbumOnArtworkClick = "settings.openAlbumOnArtworkClick"
        static let lockScreenLyrics = "settings.lockScreenLyrics"
        static let showTranslation = "settings.showLyricsTranslation"
        static let showRomaji = "settings.showLyricsRomaji"  // migrated to `annotation`
        static let annotation = "settings.lyricsAnnotation"
        static let verbatimLyrics = "settings.verbatimLyrics"
        static let volume = "settings.volume"
        static let fmMode = "settings.fmMode"
        static let unblock = "settings.enableUnblock"
        static let unblockSources = "settings.enabledUnblockSources"
        static let autoCheckUpdates = "settings.autoCheckUpdates"
        static let desktopLyrics = "settings.showDesktopLyrics"
        #if os(macOS)
        static let automix = "settings.automixEnabled"
        static let automixTransitions = "settings.automixTransitions"
        static let automixOrder = "settings.automixOrder"
        static let automixStems = "settings.automixStems"
        static let loudnessCompensation = "settings.loudnessCompensation"
        static let audioCacheLimit = "settings.audioCacheLimit"
        static let outputDevice = "settings.outputDeviceUID"
        #endif
        static let desktopLyricsCentered = "settings.desktopLyricsCentered"
        static let language = "settings.appLanguage"
        static let mainWindowAmbientBackground = "settings.showMainWindowAmbientBackground"
        static let mainWindowAmbientBackgroundIntensity = "settings.mainWindowAmbientBackgroundIntensity"
        static let hasSeenOnboarding = "settings.hasSeenOnboarding"
        static let fluidNowPlayingBackground = "settings.fluidNowPlayingBackground"
        static let coverFlowEnabled = "settings.coverFlowEnabled"
        static let showMembershipBadge = "settings.showMembershipBadge"
        static let playbackSourceOrder = "settings.playbackSourceOrder"
        static let commonMusicPlatform = "settings.commonMusicPlatform"
        static let preferredPlaybackSource = "settings.preferredPlaybackSource"
        static let enableAudioCache = "settings.enableAudioCache"
        static let enablePluginAudioSources = "settings.enablePluginAudioSources"
        static let pluginSourcePriority = "settings.pluginSourcePriority"
        static let audioSourceOrder = "settings.audioSourceOrder"
        static let audioCacheSizeMB = "settings.audioCacheSizeMB"
        static let audioCacheAutomatic = "settings.audioCacheAutomatic"
    }

    @Published var audioQuality: AudioQuality {
        didSet { UserDefaults.standard.set(audioQuality.rawValue, forKey: Keys.quality) }
    }

    static let audioCacheSizeRangeMB = 100...10_000
    static let audioCacheSizeStepMB = 100

    /// Use locally stored audio files before resolving a remote source and
    /// retain completed remote playback for future requests.
    @Published var enableAudioCache: Bool {
        didSet { UserDefaults.standard.set(enableAudioCache, forKey: Keys.enableAudioCache) }
    }

    /// Size the song cache from the device's free space instead of
    /// `audioCacheSizeMB`; see `AutomaticCacheLimit`.
    @Published var audioCacheAutomatic: Bool {
        didSet { UserDefaults.standard.set(audioCacheAutomatic, forKey: Keys.audioCacheAutomatic) }
    }

    static func normalizedAudioCacheSizeMB(_ value: Int) -> Int {
        let boundedValue = min(
            max(value, audioCacheSizeRangeMB.lowerBound),
            audioCacheSizeRangeMB.upperBound
        )
        let distanceFromLowerBound = boundedValue - audioCacheSizeRangeMB.lowerBound
        return audioCacheSizeRangeMB.lowerBound
            + Int((Double(distanceFromLowerBound) / Double(audioCacheSizeStepMB)).rounded())
                * audioCacheSizeStepMB
    }

    @Published var audioCacheSizeMB: Int {
        didSet {
            let normalizedValue = Self.normalizedAudioCacheSizeMB(audioCacheSizeMB)
            guard normalizedValue == audioCacheSizeMB else {
                audioCacheSizeMB = normalizedValue
                return
            }
            UserDefaults.standard.set(audioCacheSizeMB, forKey: Keys.audioCacheSizeMB)
        }
    }

    @Published var appearance: AppAppearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    /// Explicit in-app language choice, or nil to follow the system language.
    /// The picker only offers the three languages; there is no "follow system"
    /// row — once a language is picked it stays picked.
    @Published var appLanguage: AppLanguage? {
        didSet {
            if let appLanguage {
                UserDefaults.standard.set(appLanguage.rawValue, forKey: Keys.language)
            } else {
                UserDefaults.standard.removeObject(forKey: Keys.language)
            }
            AppLanguageBundle.install()
        }
    }

    /// The language actually in use: the explicit choice, or the system one.
    var effectiveAppLanguage: AppLanguage { appLanguage ?? .systemDefault }

    /// Picker order: the current language first, then the other two in
    /// canonical order (Simplified, Traditional, English).
    var orderedAppLanguages: [AppLanguage] {
        [effectiveAppLanguage] + AppLanguage.allCases.filter { $0 != effectiveAppLanguage }
    }

    @Published var nowPlayingMode: NowPlayingMode {
        didSet { UserDefaults.standard.set(nowPlayingMode.rawValue, forKey: Keys.nowPlayingMode) }
    }

    @Published var openAlbumOnArtworkClick: Bool {
        didSet { UserDefaults.standard.set(openAlbumOnArtworkClick, forKey: Keys.openAlbumOnArtworkClick) }
    }

    /// Provide lyrics to the system player (lock screen / Control Center)
    /// via MPMediaItemPropertyLyrics (0.1.7). Stored on both platforms;
    /// only surfaced by iOS's player UI.
    @Published var lockScreenLyrics: Bool {
        didSet { UserDefaults.standard.set(lockScreenLyrics, forKey: Keys.lockScreenLyrics) }
    }

    @Published var showLyricsTranslation: Bool {
        didSet { UserDefaults.standard.set(showLyricsTranslation, forKey: Keys.showTranslation) }
    }

    /// Check for updates on launch. When off, no update sheet appears
    /// automatically; the user can still check manually (#42).
    @Published var autoCheckUpdates: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckUpdates, forKey: Keys.autoCheckUpdates)
            #if os(macOS)
            UpdaterManager.shared.setAutomaticChecks(autoCheckUpdates)
            #endif
        }
    }

    /// Reading shown for Japanese lyrics: a romaji line above, furigana over
    /// the kanji, or nothing.
    @Published var lyricsAnnotation: LyricsAnnotation {
        didSet { UserDefaults.standard.set(lyricsAnnotation.rawValue, forKey: Keys.annotation) }
    }

    /// Karaoke-style word-by-word highlighting: NetEase's own timing when the
    /// song has verbatim (yrc) lyrics, else the line's time spread across its
    /// characters.
    @Published var verbatimLyrics: Bool {
        didSet { UserDefaults.standard.set(verbatimLyrics, forKey: Keys.verbatimLyrics) }
    }

    /// Resolve gray tracks from third-party sources (UnblockNeteaseMusic-style).
    @Published var enableUnblock: Bool {
        didSet { UserDefaults.standard.set(enableUnblock, forKey: Keys.unblock) }
    }

    /// Built-in third-party sources eligible for gray-track resolution.
    @Published var enabledAudioSourceIDs: Set<AudioSourceID> {
        didSet {
            // Locked sources can never be switched off.
            if !AudioSourceID.locked.isSubset(of: enabledAudioSourceIDs) {
                enabledAudioSourceIDs.formUnion(AudioSourceID.locked)
                return
            }
            UserDefaults.standard.set(
                enabledAudioSourceIDs.map(\.rawValue).sorted(),
                forKey: Keys.unblockSources
            )
        }
    }

    var canResolveUnblockedTracks: Bool {
        enableUnblock && (!enabledAudioSourceIDs.isEmpty
            || (enablePluginAudioSources
                && !PluginManager.shared.enabledAudioSourcePlugins.isEmpty))
    }

    /// Stage 4 (iOS): allow enabled plugins / custom-source scripts to
    /// join gray-track resolution. Default off — third-party code only
    /// runs when the user opts in here and enables a plugin.
    @Published var enablePluginAudioSources: Bool {
        didSet {
            UserDefaults.standard.set(
                enablePluginAudioSources, forKey: Keys.enablePluginAudioSources)
        }
    }

    /// Where plugin sources sit after the official URL: after the
    /// built-in unblock sources (default) or before them.
    @Published var pluginSourcePriority: PluginSourcePriority {
        didSet {
            UserDefaults.standard.set(
                pluginSourcePriority.rawValue, forKey: Keys.pluginSourcePriority)
        }
    }

    /// Beta31: unified audio-source order for 查看音源 —
    /// locked built-ins, plugin sources (bundled and
    /// user-imported alike) and the combined 酷狗/酷我
    /// row in one reorderable list. Gray tracks try
    /// enabled sources in exactly this order. Tokens:
    /// "builtin:<id>", "plugin:<id>", "builtin:kugouKuwo".
    /// Beta32: importing a plugin source syncs it into
    /// this list (see `syncAudioSourceOrder(pluginIDs:)`)
    /// so it can be switched and sorted here too.
    @Published var audioSourceOrder: [String] {
        didSet {
            UserDefaults.standard.set(
                audioSourceOrder, forKey: Keys.audioSourceOrder)
        }
    }

    static var defaultAudioSourceOrder: [String] {
        defaultAudioSourceOrder(
            pluginIDs: BundledAudioSources.all.map(\.id))
    }

    /// Default order for a given set of installed plugin
    /// sources (bundled first, then user-imported, in
    /// install order): locked built-ins, plugins, and
    /// 酷狗/酷我 last.
    static func defaultAudioSourceOrder(
        pluginIDs: [String]
    ) -> [String] {
        var seen = Set<String>()
        let pluginTokens = pluginIDs
            .filter { seen.insert($0).inserted }
            .map { "plugin:\($0)" }
        return ["builtin:qqmusic", "builtin:qishui",
                "builtin:pyncmd"]
            + pluginTokens
            + ["builtin:kugouKuwo"]
    }

    /// Beta32: reconcile the saved order with the plugin
    /// sources actually installed. A newly imported
    /// plugin source appears in 查看音源 (before
    /// 酷狗/酷我） ready to switch and sort; a deleted
    /// plugin's token drops out; the user's existing
    /// order for everything else is untouched.
    /// `PluginManager` calls this on install/remove and
    /// once at launch (for plugins imported before this
    /// sync existed), passing its own plugin list so
    /// nothing here reaches back into `PluginManager`
    /// while it is still initializing.
    func syncAudioSourceOrder(pluginIDs: [String]) {
        let synced = Self.normalizedAudioSourceOrder(
            audioSourceOrder, pluginIDs: pluginIDs)
        if synced != audioSourceOrder {
            audioSourceOrder = synced
        }
    }

    /// Keeps the saved order, drops unknown tokens, and
    /// slots any missing source back at its default place
    /// (new plugin sources land before 酷狗/酷我）.
    /// `pluginIDs` is every installed audio-source
    /// plugin; it defaults to just the bundled ones for
    /// callers that run before `PluginManager` exists.
    /// Those early callers pass
    /// `preserveUnknownPluginTokens` so a user-imported
    /// plugin keeps its sorted place until
    /// `PluginManager` launches and syncs for real
    /// (that sync is what drops deleted plugins).
    static func normalizedAudioSourceOrder(
        _ raw: [String],
        pluginIDs: [String] = BundledAudioSources.all.map(\.id),
        preserveUnknownPluginTokens: Bool = false
    ) -> [String] {
        let defaults = defaultAudioSourceOrder(
            pluginIDs: pluginIDs)
        let known = Set(defaults)
        var order: [String] = []
        for token in raw
        where (known.contains(token)
               || (preserveUnknownPluginTokens
                   && token.hasPrefix("plugin:")))
            && !order.contains(token) {
            order.append(token)
        }
        for token in defaults where !order.contains(token) {
            if token == "builtin:kugouKuwo" {
                order.append(token)
            } else if let index = order.firstIndex(
                of: "builtin:kugouKuwo") {
                order.insert(token, at: index)
            } else {
                order.append(token)
            }
        }
        return order
    }

    /// Floating desktop lyrics window (LyricsX-style).
    @Published var showDesktopLyrics: Bool {
        didSet { UserDefaults.standard.set(showDesktopLyrics, forKey: Keys.desktopLyrics) }
    }
    #if os(macOS)

    /// The AutoMix master switch. Off means no per-track analysis at all, and
    /// every sub-setting below is inert. Opt-in: AutoMix costs CPU (analysis),
    /// sometimes network (the order's candidates) and sometimes GPU (stems),
    /// so it does not turn itself on. macOS-only for now (spec §7).
    @Published var automixEnabled: Bool {
        didSet { UserDefaults.standard.set(automixEnabled, forKey: Keys.automix) }
    }

    /// Beat-matched / crossfaded hand-overs between queue tracks. Off still
    /// gives gapless playback, and off is *only* a statement about the seam:
    /// analysis still runs when another sub-setting below wants it.
    @Published var automixTransitionsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(automixTransitionsEnabled,
                                      forKey: Keys.automixTransitions)
        }
    }

    /// The `.autoMix` queue order — reorder the queue by how well the seams
    /// come out. It scores candidates, which means downloading tracks the
    /// listener has not asked for yet, so it is off by default even under an
    /// AutoMix that is on.
    @Published var automixOrderEnabled: Bool {
        didSet { UserDefaults.standard.set(automixOrderEnabled, forKey: Keys.automixOrder) }
    }

    /// Let a hand-over separate stems on the GPU. Real money in heat and
    /// battery, and it needs a model on disk, so it is opt-in on top of
    /// opt-in; without it every gesture plays its whole-mix form.
    @Published var automixStemsEnabled: Bool {
        didSet { UserDefaults.standard.set(automixStemsEnabled, forKey: Keys.automixStems) }
    }

    /// Even out mastering loudness differences between songs, so the next
    /// track does not arrive several dB louder. Needs AutoMix's per-track
    /// analysis, so it is inert while AutoMix is off.
    @Published var loudnessCompensationEnabled: Bool {
        didSet {
            UserDefaults.standard.set(loudnessCompensationEnabled,
                                      forKey: Keys.loudnessCompensation)
        }
    }

    /// Audio cache LRU limit in bytes; 0 = unlimited. AudioCache reads the
    /// same defaults key at startup and receives changes from here.
    @Published var audioCacheLimit: Int64 {
        didSet {
            UserDefaults.standard.set(audioCacheLimit, forKey: Keys.audioCacheLimit)
            Task { await EngineAudioCache.shared.setLimitBytes(audioCacheLimit) }
        }
    }

    /// CoreAudio UID of the chosen output device; "" follows the system
    /// default. UID rather than the numeric AudioDeviceID, which is not
    /// stable across launches. Written by `AudioOutputController`.
    @Published var outputDeviceUID: String {
        didSet { UserDefaults.standard.set(outputDeviceUID, forKey: Keys.outputDevice) }
    }
    #endif

    /// Lock the desktop-lyrics capsule to the horizontal centre of the screen
    /// instead of the free-drag position (#48).
    @Published var desktopLyricsCentered: Bool {
        didSet { UserDefaults.standard.set(desktopLyricsCentered, forKey: Keys.desktopLyricsCentered) }
    }

    static let mainWindowAmbientBackgroundIntensityRange = 0.5...1.5

    #if os(macOS)
    /// Default song-cache ceiling, shared with `AudioCache` so the two cannot
    /// disagree about what "unset" means.
    nonisolated static let defaultAudioCacheLimit: Int64 = 2_147_483_648  // 2 GB
    #endif

    /// Artwork-tinted overlay on the main app interface.
    @Published var showMainWindowAmbientBackground: Bool {
        didSet {
            UserDefaults.standard.set(
                showMainWindowAmbientBackground,
                forKey: Keys.mainWindowAmbientBackground
            )
        }
    }

    /// Multiplier applied to the main interface's artwork tint.
    @Published var mainWindowAmbientBackgroundIntensity: Double {
        didSet {
            UserDefaults.standard.set(
                mainWindowAmbientBackgroundIntensity,
                forKey: Keys.mainWindowAmbientBackgroundIntensity
            )
        }
    }
    /// Whether the iOS first-launch onboarding has been completed or
    /// skipped. Re-openable from Settings regardless of this flag.
    @Published var hasSeenOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasSeenOnboarding, forKey: Keys.hasSeenOnboarding) }
    }

    /// Stage 3 (iOS): slowly flowing artwork-tinted layer over the
    /// now-playing backdrop. Still pauses itself for Reduce Motion and
    /// Low Power Mode; this switch turns it off entirely.
    @Published var fluidNowPlayingBackground: Bool {
        didSet {
            UserDefaults.standard.set(
                fluidNowPlayingBackground, forKey: Keys.fluidNowPlayingBackground)
        }
    }

    /// Stage 3 (iOS): iPhone landscape shows the library playlists as a
    /// Cover Flow instead of the list. Portrait always keeps the list.
    @Published var coverFlowEnabled: Bool {
        didSet { UserDefaults.standard.set(coverFlowEnabled, forKey: Keys.coverFlowEnabled) }
    }

    /// Beta8: show the membership badge （黑胶/绿钻/SVIP level) next
    /// to the account nickname in「我的」and in the account
    /// switcher list. Off by default; the user turns it on manually
    /// in Settings → 外观， between 语言 and 点击封面打开专辑.
    @Published var showMembershipBadge: Bool {
        didSet {
            UserDefaults.standard.set(
                showMembershipBadge, forKey: Keys.showMembershipBadge)
        }
    }

    /// Beta33: 常用音乐软件 — display only. It decides which
    /// platform 我喜欢的音乐 opens on and which platform's
    /// section 我的歌单 shows first. It must never influence
    /// playback/source order: gray tracks and cross-platform
    /// fallback follow 设置 → 查看音源 (`audioSourceOrder`).
    /// One of 网易云音乐 / QQ音乐 / 汽水音乐 (never 插件）.
    @Published var commonMusicPlatform: PlaybackSourceID {
        didSet {
            UserDefaults.standard.set(
                commonMusicPlatform.rawValue,
                forKey: Keys.commonMusicPlatform)
        }
    }

    /// Cross-platform playback order, derived from the
    /// 查看音源 list the user sorts (Beta33 replaced the
    /// deleted 播放源顺序 page with this derivation).
    var playbackSourceOrder: [PlaybackSourceID] {
        PlaybackSourceID.fromAudioSourceOrder(audioSourceOrder)
    }

    /// Beta8: source pinned by a manual switch in the player menu.
    /// Sits ahead of the 查看音源-derived order and persists until
    /// the next manual switch.
    @Published var preferredPlaybackSource: PlaybackSourceID? {
        didSet {
            if let preferredPlaybackSource {
                UserDefaults.standard.set(
                    preferredPlaybackSource.rawValue,
                    forKey: Keys.preferredPlaybackSource)
            } else {
                UserDefaults.standard.removeObject(
                    forKey: Keys.preferredPlaybackSource)
            }
        }
    }

    /// The source playback currently aims at: the manual pin when
    /// set, otherwise the head of the order.
    var effectivePlaybackSource: PlaybackSourceID {
        preferredPlaybackSource ?? playbackSourceOrder.first ?? .netease
    }

    private init() {
        let defaults = UserDefaults.standard
        hasSeenOnboarding = defaults.object(forKey: Keys.hasSeenOnboarding) as? Bool ?? false
        fluidNowPlayingBackground = defaults.object(
            forKey: Keys.fluidNowPlayingBackground) as? Bool ?? true
        coverFlowEnabled = defaults.object(forKey: Keys.coverFlowEnabled) as? Bool ?? true
        showMembershipBadge = defaults.object(
            forKey: Keys.showMembershipBadge) as? Bool ?? false
        // Beta33 migration: 常用音乐软件 starts from the head
        // music platform of the deleted 播放源顺序， so the
        // 我喜欢 default tab does not jump on upgrade.
        commonMusicPlatform = defaults.string(
            forKey: Keys.commonMusicPlatform)
            .flatMap(PlaybackSourceID.init(rawValue:))
            .flatMap { $0 == .plugin ? nil : $0 }
            ?? PlaybackSourceID.firstMusicPlatform(
                in: PlaybackSourceID.normalizedOrder(
                    defaults.stringArray(
                        forKey: Keys.playbackSourceOrder) ?? []))
        preferredPlaybackSource = defaults.string(
            forKey: Keys.preferredPlaybackSource)
            .flatMap(PlaybackSourceID.init(rawValue:))
        audioQuality = defaults.string(forKey: Keys.quality).flatMap(AudioQuality.init) ?? .exhigh
        enableAudioCache = defaults.object(forKey: Keys.enableAudioCache) as? Bool ?? true
        // A size somebody chose stays chosen; the untouched default becomes automatic.
        audioCacheAutomatic = defaults.object(forKey: Keys.audioCacheAutomatic) as? Bool
            ?? (defaults.object(forKey: Keys.audioCacheSizeMB) as? Int).map { $0 == AudioCache.defaultMaximumSizeMB } ?? true
        let storedAudioCacheSizeMB = defaults.object(forKey: Keys.audioCacheSizeMB) as? Int
            ?? AudioCache.defaultMaximumSizeMB
        let normalizedAudioCacheSizeMB = Self.normalizedAudioCacheSizeMB(storedAudioCacheSizeMB)
        audioCacheSizeMB = normalizedAudioCacheSizeMB
        defaults.set(normalizedAudioCacheSizeMB, forKey: Keys.audioCacheSizeMB)
        appearance = defaults.string(forKey: Keys.appearance).flatMap(AppAppearance.init) ?? .auto
        appLanguage = defaults.string(forKey: Keys.language).flatMap(AppLanguage.init)
        AppLanguageBundle.install()
        nowPlayingMode = defaults.string(forKey: Keys.nowPlayingMode).flatMap(NowPlayingMode.init) ?? .immersive
        openAlbumOnArtworkClick = defaults.object(forKey: Keys.openAlbumOnArtworkClick) as? Bool ?? true
        lockScreenLyrics = defaults.object(forKey: Keys.lockScreenLyrics) as? Bool ?? true
        showLyricsTranslation = defaults.object(forKey: Keys.showTranslation) as? Bool ?? true
        // Carry over the old on/off romaji toggle for anyone who had it on.
        lyricsAnnotation = defaults.string(forKey: Keys.annotation).flatMap(LyricsAnnotation.init)
            ?? (defaults.bool(forKey: Keys.showRomaji) ? .romaji : .off)
        verbatimLyrics = defaults.object(forKey: Keys.verbatimLyrics) as? Bool ?? true
        enableUnblock = defaults.object(forKey: Keys.unblock) as? Bool ?? true
        pluginSourcePriority = defaults.string(forKey: Keys.pluginSourcePriority)
            .flatMap(PluginSourcePriority.init) ?? .afterBuiltin
        // Preserve imported-plugin tokens (and their
        // sorted places) until PluginManager syncs.
        audioSourceOrder = Self.normalizedAudioSourceOrder(
            defaults.stringArray(forKey: Keys.audioSourceOrder) ?? [],
            preserveUnknownPluginTokens: true)
        // Beta29 fix: compute into locals and assign once. Beta28
        // assigned, then mutated enablePluginAudioSources /
        // enabledAudioSourceIDs before the remaining stored
        // properties were initialized — self access during partial
        // initialization, which Swift rejects (build error ~571).
        var pluginSourcesOn = defaults.object(
            forKey: Keys.enablePluginAudioSources) as? Bool ?? false
        var sourceIDs: Set<AudioSourceID>
        if let rawSourceIDs = defaults.stringArray(forKey: Keys.unblockSources) {
            sourceIDs = Set(rawSourceIDs.compactMap(AudioSourceID.init))
                .union(AudioSourceID.locked)
        } else {
            sourceIDs = Set(AudioSourceID.allCases)
        }
        // Beta28 (user request): plugin sources and 酷狗/酷我音乐
        // default ON, manual off afterwards. One-time flip so
        // existing installs turn on once; later toggles stick.
        if !defaults.bool(
            forKey: "settings.audioSourcesDefaultOnBeta28") {
            pluginSourcesOn = true
            sourceIDs.formUnion([.kugou, .kuwo])
            defaults.set(true,
                         forKey: "settings.audioSourcesDefaultOnBeta28")
        }
        enablePluginAudioSources = pluginSourcesOn
        enabledAudioSourceIDs = sourceIDs
        autoCheckUpdates = defaults.object(forKey: Keys.autoCheckUpdates) as? Bool ?? true
        showDesktopLyrics = defaults.object(forKey: Keys.desktopLyrics) as? Bool ?? false
        #if os(macOS)
        automixEnabled = defaults.object(forKey: Keys.automix) as? Bool ?? false
        automixTransitionsEnabled =
            defaults.object(forKey: Keys.automixTransitions) as? Bool ?? true
        automixOrderEnabled = defaults.object(forKey: Keys.automixOrder) as? Bool ?? false
        automixStemsEnabled = defaults.object(forKey: Keys.automixStems) as? Bool ?? false
        loudnessCompensationEnabled =
            defaults.object(forKey: Keys.loudnessCompensation) as? Bool ?? true
        audioCacheLimit = (defaults.object(forKey: Keys.audioCacheLimit) as? Int64)
            ?? Self.defaultAudioCacheLimit
        outputDeviceUID = defaults.string(forKey: Keys.outputDevice) ?? ""
        #endif
        desktopLyricsCentered = defaults.object(forKey: Keys.desktopLyricsCentered) as? Bool ?? false
        showMainWindowAmbientBackground = defaults.object(
            forKey: Keys.mainWindowAmbientBackground
        ) as? Bool ?? true
        let storedAmbientBackgroundIntensity = defaults.object(
            forKey: Keys.mainWindowAmbientBackgroundIntensity
        ) as? Double ?? 1
        mainWindowAmbientBackgroundIntensity = min(
            max(storedAmbientBackgroundIntensity, Self.mainWindowAmbientBackgroundIntensityRange.lowerBound),
            Self.mainWindowAmbientBackgroundIntensityRange.upperBound
        )
    }
}

/// In-app language override (beta2): redirect Bundle.main string lookups to
/// the chosen language's .lproj so picking a language re-localizes the UI
/// immediately, without restarting the app. When no language is chosen, the
/// stored key is absent and lookups behave exactly as before (system
/// language). The choice is read straight from UserDefaults here so the
/// redirect is safe from any thread; the swizzle itself installs once.
enum AppLanguageBundle {
    /// Installs the redirect exactly once: touching `token` runs its lazy
    /// initializer a single time, thread-safely, and later calls are no-ops.
    static func install() {
        _ = token
    }

    /// Looks a key up in the language the user picked in Settings, not the
    /// system language. This is what the option names (quality, theme,
    /// player mode, lyrics reading, audio source) must use: plain
    /// `String(localized:)` resolves against the system language and ignores
    /// the in-app choice, which is why those values stayed Chinese in the
    /// English UI. When no language is picked, falls back to the system
    /// lookup (which the swizzle above also redirects, if installed).
    static func localizedString(_ key: String) -> String {
        if let code = UserDefaults.standard.string(forKey: "settings.appLanguage"),
           let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: key, value: key, table: "Localizable")
        }
        return NSLocalizedString(key, tableName: "Localizable", bundle: .main, value: key, comment: "")
    }

    private static let token: Void = {
        guard
            let original = class_getInstanceMethod(
                Bundle.self, #selector(Bundle.localizedString(forKey:value:table:))),
            let swizzled = class_getInstanceMethod(
                Bundle.self, #selector(Bundle.kite_localizedString(forKey:value:table:)))
        else { return }
        method_exchangeImplementations(original, swizzled)
    }()
}

extension Bundle {
    @objc func kite_localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        // After the exchange, calling kite_localizedString invokes the
        // original implementation — both in the redirect below (the language
        // bundle is not .main) and in the fallthrough.
        if self === Bundle.main,
           // Same key as SettingsManager.Keys.language, spelled out here so
           // this nonisolated method never depends on the @MainActor type.
           let code = UserDefaults.standard.string(forKey: "settings.appLanguage"),
           let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let languageBundle = Bundle(path: path) {
            return languageBundle.kite_localizedString(forKey: key, value: value, table: tableName)
        }
        return self.kite_localizedString(forKey: key, value: value, table: tableName)
    }
}
