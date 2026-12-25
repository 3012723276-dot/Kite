import Combine
import Foundation

/// 漫游 (roaming / personal FM) source + mode state (0.1.7-Beta10).
///
/// Roaming has exactly two sources — NetEase Cloud Music and Soda
/// Music — each with its own native modes, named the way the
/// platform itself names them:
///
/// - NetEase 私人漫游: 默认模式 / 熟悉模式 / 探索模式, sent as the
///   `mode` parameter (`DEFAULT` / `FAMILIAR` / `EXPLORE`) of the
///   `/v1/radio/get` request. (NetEase also has 场景模式 / 拼图模式,
///   which need scene identifiers / puzzle UI this client does not
///   have, so they are not offered rather than faked.)
/// - Soda Music 推荐流: the three preference modes （默认模式 /
///   熟悉模式 / 新鲜模式） plus every scene mode the user asked for
///   (DJ / 深夜 EMO / 驾车 / 抖音漫游 / Chill / 助眠 / 怀旧 /
///   失恋 / 打游戏 / 快乐 / 洗澡 / 通勤 / 健身 / 电音 / 好运 /
///   图书馆 / 粤语 / 躺平）, sent as `feed_preference` of the Luna
///   feed request in `SodaMusicClient.roamingTracks(mode:)`.
///   Scene ids / sub-queue types are the ones Luna itself returns
///   from `pc/feed/mode` (verified live 2026-12-25, anonymous).
///
/// The selected source and each platform's mode persist separately,
/// so switching source shows that source's own remembered mode.
enum RoamingSource: String, CaseIterable {
    case netease
    case soda

    /// Platform name as shown on the roaming page switch button.
    var titleKey: String {
        switch self {
        case .netease: return "网易云音乐"
        case .soda: return "汽水音乐"
        }
    }

    var toggled: RoamingSource {
        self == .netease ? .soda : .netease
    }
}

enum NeteaseRoamingMode: String, CaseIterable {
    case `default` = "DEFAULT"
    case familiar = "FAMILIAR"
    case explore = "EXPLORE"

    var titleKey: String {
        switch self {
        case .default: return "默认模式"
        case .familiar: return "熟悉模式"
        case .explore: return "探索模式"
        }
    }
}

enum SodaRoamingMode: String, CaseIterable {
    // Preference modes: raw value is Luna's `preference_mode`.
    case `default` = "default"
    case familiar = "familiar"
    case fresh = "fresh"
    // Scene modes: raw value is Luna's `sub_queue_type` for the
    // scene (stable across releases and self-describing in
    // persisted preferences); `sceneModeID` is what the feed
    // request actually sends.
    case dj = "scene_mode_dj"
    case emo = "scene_mode_emo"
    case car = "scene_mode_car_mode"
    case douyinRoam = "scene_mode_douyin_roam"
    case chill = "scene_mode_chill"
    case bedtime = "scene_mode_bedtime"
    case nostalgic = "scene_mode_nostalgic"
    case breakup = "scene_mode_breakup"
    case game = "scene_mode_game"
    case happy = "scene_mode_happy"
    case bath = "scene_mode_bath"
    case commute = "scene_mode_commute"
    case sport = "scene_mode_sport"
    case electronic = "scene_mode_electronic"
    case lucky = "scene_mode_lucky"
    case library = "scene_mode_library"
    case cantonese = "scene_mode_cantonese"
    case lyingFlat = "scene_mode_lying_flat"

    /// Luna's own mode names, as returned by `pc/feed/mode`.
    var titleKey: String {
        switch self {
        case .default: return "默认模式"
        case .familiar: return "熟悉模式"
        case .fresh: return "新鲜模式"
        case .dj: return "DJ模式"
        case .emo: return "深夜 EMO"
        case .car: return "驾车"
        case .douyinRoam: return "抖音漫游"
        case .chill: return "Chill 放松"
        case .bedtime: return "助眠模式"
        case .nostalgic: return "怀旧老歌"
        case .breakup: return "失恋必听"
        case .game: return "打游戏"
        case .happy: return "快乐时光"
        case .bath: return "洗澡"
        case .commute: return "通勤必听"
        case .sport: return "动感健身"
        case .electronic: return "电音"
        case .lucky: return "好运"
        case .library: return "图书馆"
        case .cantonese: return "粤语"
        case .lyingFlat: return "躺平"
        }
    }

    var isScene: Bool { sceneModeID != nil }

    /// `scene_mode_id` for scene modes (from `pc/feed/mode`,
    /// verified live 2026-12-25); nil for preference modes.
    var sceneModeID: Int? {
        switch self {
        case .default, .familiar, .fresh: return nil
        case .dj: return 7
        case .emo: return 4
        case .car: return 33
        case .douyinRoam: return 9
        case .chill: return 3
        case .bedtime: return 8
        case .nostalgic: return 16
        case .breakup: return 13
        case .game: return 37
        case .happy: return 5
        case .bath: return 41
        case .commute: return 1
        case .sport: return 2
        case .electronic: return 11
        case .lucky: return 45
        case .library: return 48
        case .cantonese: return 10
        case .lyingFlat: return 44
        }
    }

    static var preferenceModes: [SodaRoamingMode] {
        [.default, .familiar, .fresh]
    }

    static var sceneModes: [SodaRoamingMode] {
        allCases.filter(\.isScene)
    }
}

/// Pure, testable roaming preference state.
struct RoamingPreferences: Equatable {
    var source: RoamingSource = .netease
    var neteaseMode: NeteaseRoamingMode = .default
    var sodaMode: SodaRoamingMode = .default

    /// Title key of the current source's remembered mode.
    var currentModeTitleKey: String {
        switch source {
        case .netease: return neteaseMode.titleKey
        case .soda: return sodaMode.titleKey
        }
    }

    mutating func toggleSource() {
        source = source.toggled
    }

    /// Set the mode for one platform without touching the other
    /// platform's remembered mode or the selected source.
    mutating func setNeteaseMode(_ mode: NeteaseRoamingMode) {
        neteaseMode = mode
    }

    mutating func setSodaMode(_ mode: SodaRoamingMode) {
        sodaMode = mode
    }

    // MARK: - Persistence

    static let sourceKey = "roaming.source"
    static let neteaseModeKey = "roaming.neteaseMode"
    static let sodaModeKey = "roaming.sodaMode"

    static func load(from defaults: UserDefaults = .standard)
        -> RoamingPreferences {
        var prefs = RoamingPreferences()
        if let raw = defaults.string(forKey: sourceKey),
           let source = RoamingSource(rawValue: raw) {
            prefs.source = source
        }
        if let raw = defaults.string(forKey: neteaseModeKey),
           let mode = NeteaseRoamingMode(rawValue: raw) {
            prefs.neteaseMode = mode
        }
        if let raw = defaults.string(forKey: sodaModeKey),
           let mode = SodaRoamingMode(rawValue: raw) {
            prefs.sodaMode = mode
        }
        return prefs
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(source.rawValue, forKey: Self.sourceKey)
        defaults.set(neteaseMode.rawValue, forKey: Self.neteaseModeKey)
        defaults.set(sodaMode.rawValue, forKey: Self.sodaModeKey)
    }
}

/// Observable wrapper the roaming page binds to; every change is
/// persisted immediately. The player reads `RoamingPreferences.load()`
/// directly when (re)starting roaming, so no shared instance has to
/// cross into the playback layer.
@MainActor
final class RoamingStore: ObservableObject {
    static let shared = RoamingStore()

    @Published private(set) var preferences: RoamingPreferences

    private init() {
        preferences = RoamingPreferences.load()
    }

    func toggleSource() {
        preferences.toggleSource()
        preferences.save()
    }

    func setNeteaseMode(_ mode: NeteaseRoamingMode) {
        preferences.setNeteaseMode(mode)
        preferences.save()
    }

    func setSodaMode(_ mode: SodaRoamingMode) {
        preferences.setSodaMode(mode)
        preferences.save()
    }
}
