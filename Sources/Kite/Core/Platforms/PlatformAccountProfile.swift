import Combine
import Foundation

/// Beta8: signed-in platform accounts for the「我的」account switcher.
///
/// One `PlatformAccountInfo` per platform the user is signed in to
/// (NetEase / QQ Music / Soda Music; plugin platforms expose no
/// account capability yet). Profiles are fetched from each platform
/// with its own login state, cached on device, and refreshed when
/// the switcher is expanded. Membership data is only ever what the
/// platform reports — a platform that returns nothing usable gets
/// no badge, never a fabricated level.
enum MembershipKind: String, Codable, Equatable {
    /// 网易云黑胶 VIP.
    case neteaseVinyl
    /// 网易云黑胶 SVIP.
    case neteaseSVIP
    /// QQ音乐绿钻.
    case qqGreenDiamond
    /// QQ音乐豪华绿钻.
    case qqLuxuryGreenDiamond
    /// QQ音乐 SVIP（超级会员）.
    case qqSVIP
    /// 汽水音乐会员.
    case sodaVIP
    /// Plugin-platform membership, if one ever reports it.
    case genericVIP
}

struct MembershipBadgeInfo: Codable, Equatable {
    var kind: MembershipKind
    /// Reported level (e.g. 黑胶 Lv7, 绿钻 Lv6); nil when the
    /// platform confirms membership but reports no level.
    var level: Int?

    /// Badge text, e.g. "黑胶SVIP Lv7". Pure so tests can pin it.
    var label: String {
        let base: String
        switch kind {
        case .neteaseVinyl: base = String(localized: "黑胶VIP")
        case .neteaseSVIP: base = String(localized: "黑胶SVIP")
        case .qqGreenDiamond: base = String(localized: "绿钻")
        case .qqLuxuryGreenDiamond: base = String(localized: "豪华绿钻")
        case .qqSVIP: base = "SVIP"
        case .sodaVIP: base = String(localized: "汽水会员")
        case .genericVIP: base = "VIP"
        }
        guard let level, level > 0 else { return base }
        return "\(base) Lv\(level)"
    }

    /// NetEase membership from the profile's `vipType` alone
    /// (110 and friends are 黑胶 SVIP; any other positive value is
    /// 黑胶 VIP). No level is known from `vipType`, so none is shown.
    static func netease(vipType: Int) -> MembershipBadgeInfo? {
        guard vipType > 0 else { return nil }
        return MembershipBadgeInfo(
            kind: vipType >= 100 ? .neteaseSVIP : .neteaseVinyl,
            level: nil)
    }
}

struct PlatformAccountInfo: Codable, Identifiable, Equatable {
    var platformID: String
    var nickname: String
    var avatarURL: String?
    var membership: MembershipBadgeInfo?
    var signature: String?

    var id: String { platformID }

    /// Right-edge platform caption in the switcher list. MainActor
    /// because the plugin-name fallback reads `PluginManager.shared`
    /// via `AggregatePlatformService.displayName(for:)`.
    @MainActor
    var platformDisplayName: String {
        switch platformID {
        case "netease": return String(localized: "网易云音乐")
        case QQMusicClient.platformID: return QQMusicClient.displayName
        case SodaMusicClient.platformID: return SodaMusicClient.displayName
        default: return AggregatePlatformService.displayName(for: platformID)
        }
    }
}

/// Pure selection rules for the switcher (testable).
enum AccountSwitcherLogic {
    /// The account shown in the「我的」header: the persisted choice
    /// while it is still signed in, otherwise the first signed-in
    /// account, otherwise nil (signed-out entry).
    static func resolvedCurrent(
        selectedPlatformID: String?,
        accounts: [PlatformAccountInfo]
    ) -> PlatformAccountInfo? {
        if let selectedPlatformID,
           let match = accounts.first(where: {
               $0.platformID == selectedPlatformID
           }) {
            return match
        }
        return accounts.first
    }

    /// Selection after deleting an account: deleting the displayed
    /// account falls back to the first remaining signed-in account;
    /// deleting any other account keeps the current choice.
    static func selectionAfterDeleting(
        deletedPlatformID: String,
        selectedPlatformID: String?,
        remaining: [PlatformAccountInfo]
    ) -> String? {
        guard deletedPlatformID == selectedPlatformID else {
            return selectedPlatformID
        }
        return remaining.first?.platformID
    }
}

/// Cached platform profiles + the persisted header-account choice.
/// Profiles (nickname/avatar/membership only — no credentials) are
/// cached in UserDefaults so the header renders instantly and
/// survives relaunch; credentials stay in the Keychain as before.
@MainActor
final class PlatformAccountProfileStore: ObservableObject {
    static let shared = PlatformAccountProfileStore()

    @Published private(set) var profiles: [String: PlatformAccountInfo]
    @Published private(set) var selectedPlatformID: String?
    @Published private(set) var isRefreshing = false

    private static let profilesKey = "accountSwitcher.profiles"
    private static let selectedKey = "accountSwitcher.selectedPlatformID"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.profilesKey),
           let decoded = try? JSONDecoder().decode(
               [String: PlatformAccountInfo].self, from: data) {
            profiles = decoded
        } else {
            profiles = [:]
        }
        selectedPlatformID = UserDefaults.standard.string(
            forKey: Self.selectedKey)
    }

    func select(platformID: String) {
        selectedPlatformID = platformID
        UserDefaults.standard.set(platformID, forKey: Self.selectedKey)
    }

    /// Drops a platform's cached profile (after sign-out/delete) and
    /// repairs the header selection against what remains signed in.
    func remove(platformID: String,
                remaining: [PlatformAccountInfo]) {
        profiles[platformID] = nil
        saveProfiles()
        let next = AccountSwitcherLogic.selectionAfterDeleting(
            deletedPlatformID: platformID,
            selectedPlatformID: selectedPlatformID,
            remaining: remaining)
        selectedPlatformID = next
        if let next {
            UserDefaults.standard.set(next, forKey: Self.selectedKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.selectedKey)
        }
    }

    /// Signed-in accounts in switcher order, built from live login
    /// state plus cached profiles (placeholders until the first
    /// refresh lands). NetEase comes from `AccountStore`; QQ/汽水
    /// from their Keychain login states.
    func accounts() -> [PlatformAccountInfo] {
        var result: [PlatformAccountInfo] = []
        if let profile = AccountStore.shared.profile {
            result.append(profiles["netease"] ?? PlatformAccountInfo(
                platformID: "netease",
                nickname: profile.nickname,
                avatarURL: profile.avatarUrl,
                membership: MembershipBadgeInfo.netease(
                    vipType: profile.vipType),
                signature: profile.signature))
        }
        if PlatformAccountStore.shared.hasQQCookie {
            result.append(profiles[QQMusicClient.platformID]
                ?? PlatformAccountInfo(
                    platformID: QQMusicClient.platformID,
                    nickname: String(localized: "QQ音乐账号"),
                    avatarURL: PlatformAccountStore.shared.qqUin.map {
                        "https://q.qlogo.cn/headimg_dl?dst_uin=\($0)&spec=100"
                    },
                    membership: nil,
                    signature: nil))
        }
        if PlatformAccountStore.shared.hasQishuiCookie {
            result.append(profiles[SodaMusicClient.platformID]
                ?? PlatformAccountInfo(
                    platformID: SodaMusicClient.platformID,
                    nickname: String(localized: "汽水音乐账号"),
                    avatarURL: nil,
                    membership: nil,
                    signature: nil))
        }
        return result
    }

    /// Refreshes every signed-in platform's profile. Each platform
    /// fails independently and silently — a failed refresh keeps
    /// the cached profile rather than blanking the header.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        if let profile = AccountStore.shared.profile {
            var info = PlatformAccountInfo(
                platformID: "netease",
                nickname: profile.nickname,
                avatarURL: profile.avatarUrl,
                membership: MembershipBadgeInfo.netease(
                    vipType: profile.vipType),
                signature: profile.signature)
            if let vip = await NeteaseAPI.vipMembership() {
                info.membership = vip
            }
            profiles["netease"] = info
        } else {
            profiles["netease"] = nil
        }

        if PlatformAccountStore.shared.hasQQCookie {
            if let info = try? await QQMusicClient.accountProfile() {
                profiles[QQMusicClient.platformID] = info
            }
        } else {
            profiles[QQMusicClient.platformID] = nil
        }

        if PlatformAccountStore.shared.hasQishuiCookie {
            if let info = try? await SodaMusicClient.accountProfile() {
                profiles[SodaMusicClient.platformID] = info
            }
        } else {
            profiles[SodaMusicClient.platformID] = nil
        }

        saveProfiles()
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: Self.profilesKey)
        }
    }
}
