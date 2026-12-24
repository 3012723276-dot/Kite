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
/// - Soda Music 推荐流: 默认模式 / 熟悉模式 / 新鲜模式, sent as the
///   `mode` parameter (`default` / `familiar` / `fresh`) of the Luna
///   feed candidates in `SodaMusicClient.roamingTracks(mode:)`.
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
    case `default` = "default"
    case familiar = "familiar"
    case fresh = "fresh"

    var titleKey: String {
        switch self {
        case .default: return "默认模式"
        case .familiar: return "熟悉模式"
        case .fresh: return "新鲜模式"
        }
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
