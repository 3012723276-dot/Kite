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
    /// Beta18 multi-account: which saved slot this is
    /// (QQ uin / 汽水 uid / 网易云 userId). Empty for legacy.
    var accountID: String = ""
    var nickname: String
    var avatarURL: String?
    var membership: MembershipBadgeInfo?
    var signature: String?
    /// Beta29: account handle shown under the nickname on the
    /// platform-accounts page (QQ号/微信号, 抖音号). Only ever
    /// what the platform/cookie actually reports.
    var accountHandle: String? = nil

    var id: String {
        accountID.isEmpty ? platformID : "\(platformID):\(accountID)"
    }

    init(platformID: String, accountID: String = "",
         nickname: String, avatarURL: String?,
         membership: MembershipBadgeInfo?, signature: String?,
         accountHandle: String? = nil) {
        self.platformID = platformID
        self.accountID = accountID
        self.nickname = nickname
        self.avatarURL = avatarURL
        self.membership = membership
        self.signature = signature
        self.accountHandle = accountHandle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platformID = try c.decode(String.self, forKey: .platformID)
        accountID = try c.decodeIfPresent(
            String.self, forKey: .accountID) ?? ""
        nickname = try c.decode(String.self, forKey: .nickname)
        avatarURL = try c.decodeIfPresent(
            String.self, forKey: .avatarURL)
        membership = try c.decodeIfPresent(
            MembershipBadgeInfo.self, forKey: .membership)
        signature = try c.decodeIfPresent(
            String.self, forKey: .signature)
        accountHandle = try c.decodeIfPresent(
            String.self, forKey: .accountHandle)
    }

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
    ///
    /// Beta18: the persisted choice is the tapped account's full
    /// `id` ("qqmusic:<uin>"), so match that first — matching only
    /// the bare `platformID` never hits a multi-account slot and
    /// the header fell back to the first account (NetEase). A bare
    /// platform ID persisted before Beta18 still resolves to that
    /// platform's first signed-in account.
    static func resolvedCurrent(
        selectedPlatformID: String?,
        accounts: [PlatformAccountInfo]
    ) -> PlatformAccountInfo? {
        if let selectedPlatformID {
            if let match = accounts.first(where: {
                $0.id == selectedPlatformID
            }) {
                return match
            }
            if let match = accounts.first(where: {
                $0.platformID == selectedPlatformID
            }) {
                return match
            }
        }
        return accounts.first
    }

    /// Selection after deleting an account: deleting the displayed
    /// account falls back to the first remaining signed-in account;
    /// deleting any other account keeps the current choice. Both
    /// IDs here are full account `id`s; a legacy bare-platform
    /// choice survives while that platform still has an account.
    static func selectionAfterDeleting(
        deletedPlatformID: String,
        selectedPlatformID: String?,
        remaining: [PlatformAccountInfo]
    ) -> String? {
        guard let selectedPlatformID else { return nil }
        if deletedPlatformID == selectedPlatformID {
            return remaining.first?.id
        }
        if !selectedPlatformID.contains(":"),
           deletedPlatformID.hasPrefix(selectedPlatformID + ":"),
           !remaining.contains(where: {
               $0.platformID == selectedPlatformID
           }) {
            return remaining.first?.id
        }
        return selectedPlatformID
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
    /// Header display choice, persisted across launches. Despite
    /// the name it holds the tapped account's full `id`
    /// ("<platformID>:<accountID>") since Beta18; values saved
    /// before that are bare platform IDs (see `resolvedCurrent`).
    @Published private(set) var selectedPlatformID: String?
    @Published private(set) var isRefreshing = false
    /// 汽水自定义头像（名字不自定义）；与服务器资料分开存，
    /// refresh 不会冲掉。nil = 用服务器头像。
    @Published private(set) var customSodaAvatarData: Data?
    private static var customSodaAvatarURL: URL {
        KitePaths.applicationSupport
            .appendingPathComponent("AccountAvatars", isDirectory: true)
            .appendingPathComponent("qishui-avatar.jpg")
    }
    /// Beta29: 汽水自定义昵称（本机编辑，只在本机显示，
    /// 同步到「我的」账号栏；refresh 不冲掉）。nil = 服务器昵称。
    /// Beta32 起三平台都可长按编辑，见下方按账号存的
    /// customNicknames/customAvatars；这两个旧字段只作
    /// 汽水旧数据的兜底。
    @Published private(set) var customSodaNickname: String?
    /// Beta32: per-account local profile overrides, keyed by
    /// account `id` ("<platformID>:<accountID>"). This device
    /// only — never uploaded; refresh never overwrites them.
    @Published private(set) var customNicknames: [String: String]
    @Published private(set) var customAvatars: [String: Data]
    private static let customNicknamesKey =
        "accountSwitcher.customNicknames"
    private static let customAvatarIndexKey =
        "accountSwitcher.customAvatarIndex"
    private static var customAvatarDirectory: URL {
        KitePaths.applicationSupport
            .appendingPathComponent("AccountAvatars", isDirectory: true)
    }

    func customNickname(for info: PlatformAccountInfo) -> String? {
        if let name = customNicknames[info.id] { return name }
        return info.platformID == SodaMusicClient.platformID
            ? customSodaNickname : nil
    }

    func customAvatarData(for info: PlatformAccountInfo) -> Data? {
        if let data = customAvatars[info.id] { return data }
        return info.platformID == SodaMusicClient.platformID
            ? customSodaAvatarData : nil
    }

    func setCustomNickname(_ nickname: String?,
                           for info: PlatformAccountInfo) {
        let trimmed = nickname?.trimmingCharacters(
            in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            customNicknames[info.id] = trimmed
        } else {
            customNicknames[info.id] = nil
            if info.platformID == SodaMusicClient.platformID {
                setCustomSodaNickname(nil)
            }
        }
        UserDefaults.standard.set(
            customNicknames, forKey: Self.customNicknamesKey)
    }

    func setCustomAvatar(_ data: Data?,
                         for info: PlatformAccountInfo) {
        let fileName = Self.customAvatarFileName(info.id)
        let url = Self.customAvatarDirectory
            .appendingPathComponent(fileName)
        var index = UserDefaults.standard.dictionary(
            forKey: Self.customAvatarIndexKey) as? [String: String]
            ?? [:]
        if let data {
            customAvatars[info.id] = data
            index[info.id] = fileName
            try? FileManager.default.createDirectory(
                at: Self.customAvatarDirectory,
                withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        } else {
            customAvatars[info.id] = nil
            index[info.id] = nil
            try? FileManager.default.removeItem(at: url)
            if info.platformID == SodaMusicClient.platformID {
                setCustomSodaAvatar(nil)
            }
        }
        UserDefaults.standard.set(
            index, forKey: Self.customAvatarIndexKey)
    }

    private static func customAvatarFileName(_ key: String) -> String {
        key.map { $0.isLetter || $0.isNumber ? $0 : Character("_") }
            .reduce(into: "") { $0.append($1) } + ".jpg"
    }
    func setCustomSodaNickname(_ nickname: String?) {
        let trimmed = nickname?.trimmingCharacters(
            in: .whitespacesAndNewlines)
        customSodaNickname = (trimmed?.isEmpty == false) ? trimmed : nil
        if let customSodaNickname {
            UserDefaults.standard.set(
                customSodaNickname,
                forKey: "accountSwitcher.customSodaNickname")
        } else {
            UserDefaults.standard.removeObject(
                forKey: "accountSwitcher.customSodaNickname")
        }
    }

    func setCustomSodaAvatar(_ data: Data?) {
        customSodaAvatarData = data
        let url = Self.customSodaAvatarURL
        if let data {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }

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
        customSodaAvatarData = try? Data(
            contentsOf: Self.customSodaAvatarURL)
        customSodaNickname = UserDefaults.standard.string(
            forKey: "accountSwitcher.customSodaNickname")
        customNicknames = UserDefaults.standard.dictionary(
            forKey: Self.customNicknamesKey) as? [String: String]
            ?? [:]
        var avatars: [String: Data] = [:]
        let index = UserDefaults.standard.dictionary(
            forKey: Self.customAvatarIndexKey) as? [String: String]
            ?? [:]
        for (key, fileName) in index {
            if let data = try? Data(contentsOf:
                Self.customAvatarDirectory
                    .appendingPathComponent(fileName)) {
                avatars[key] = data
            }
        }
        customAvatars = avatars
    }

    func select(platformID: String) {
        selectedPlatformID = platformID
        UserDefaults.standard.set(platformID, forKey: Self.selectedKey)
    }

    /// Selects one saved account: makes its slot the platform's
    /// active login (requests switch to it) and the header face.
    /// NetEase swapping is handled by the switcher view, which
    /// owns AccountStore.
    func select(info: PlatformAccountInfo) {
        switch info.platformID {
        case QQMusicClient.platformID:
            PlatformAccountStore.shared.activateQQAccount(
                id: info.accountID)
        case SodaMusicClient.platformID:
            PlatformAccountStore.shared.activateQishuiAccount(
                id: info.accountID)
        default:
            break
        }
        select(platformID: info.id)
    }

    /// Drops a platform's cached profile (after sign-out/delete) and
    /// repairs the header selection against what remains signed in.
    func remove(platformID: String,
                remaining: [PlatformAccountInfo]) {
        if platformID.hasPrefix(SodaMusicClient.platformID) {
            setCustomSodaAvatar(nil)
            setCustomSodaNickname(nil)
        }
        // Beta32: drop this account's local profile overrides.
        if customNicknames[platformID] != nil {
            customNicknames[platformID] = nil
            UserDefaults.standard.set(
                customNicknames, forKey: Self.customNicknamesKey)
        }
        if customAvatars[platformID] != nil {
            customAvatars[platformID] = nil
            var index = UserDefaults.standard.dictionary(
                forKey: Self.customAvatarIndexKey)
                as? [String: String] ?? [:]
            if let fileName = index[platformID] {
                try? FileManager.default.removeItem(at:
                    Self.customAvatarDirectory
                        .appendingPathComponent(fileName))
            }
            index[platformID] = nil
            UserDefaults.standard.set(
                index, forKey: Self.customAvatarIndexKey)
        }
        profiles[platformID] = nil
        // Beta18: platformID may carry the full account key.
        profiles = profiles.filter { $0.key != platformID }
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

    /// QQ slot id is the uin for QQ扫码; a non-numeric id
    /// (微信扫码 shapes) is labelled 微信号 only when it is not
    /// a bare hash — otherwise no handle is fabricated.
    nonisolated static func qqHandle(_ id: String) -> String? {
        if !id.isEmpty, id.allSatisfy(\.isNumber) {
            return String(localized: "QQ号 \(id)")
        }
        return nil
    }

    /// Beta18: ALL signed-in accounts in switcher order — every
    /// saved slot per platform, not just the active one. Cached
    /// profiles fill nickname/avatar/badge; placeholders until a
    /// slot has been active and refreshed once.
    func accounts() -> [PlatformAccountInfo] {
        var result: [PlatformAccountInfo] = []
        let currentNeteaseID = AccountStore.shared.profile
            .map { String($0.userId) }
        var neteaseIDs = PlatformAccountStore.shared.neteaseAccountIDs
        if let currentNeteaseID, !neteaseIDs.contains(currentNeteaseID) {
            neteaseIDs.append(currentNeteaseID)
        }
        for id in neteaseIDs {
            if id == currentNeteaseID,
               let profile = AccountStore.shared.profile {
                result.append(profiles["netease:\(id)"]
                    ?? profiles["netease"] ?? PlatformAccountInfo(
                        platformID: "netease", accountID: id,
                        nickname: profile.nickname,
                        avatarURL: profile.avatarUrl,
                        membership: MembershipBadgeInfo.netease(
                            vipType: profile.vipType),
                        signature: profile.signature))
            } else if let cached = profiles["netease:\(id)"] {
                result.append(cached)
            } else {
                result.append(PlatformAccountInfo(
                    platformID: "netease", accountID: id,
                    nickname: String(localized: "网易云账号"),
                    avatarURL: nil, membership: nil, signature: nil))
            }
        }
        for id in PlatformAccountStore.shared.qqAccountIDs {
            let key = "\(QQMusicClient.platformID):\(id)"
            result.append(profiles[key]
                ?? profiles[QQMusicClient.platformID].map {
                    var info = $0; info.accountID = id; return info
                } ?? PlatformAccountInfo(
                    platformID: QQMusicClient.platformID,
                    accountID: id,
                    nickname: String(localized: "QQ音乐账号"),
                    avatarURL:
                        "https://q.qlogo.cn/headimg_dl?dst_uin=\(id)&spec=100",
                    membership: nil, signature: nil,
                    accountHandle: Self.qqHandle(id)))
        }
        for id in PlatformAccountStore.shared.qishuiAccountIDs {
            let key = "\(SodaMusicClient.platformID):\(id)"
            var info = profiles[key]
                ?? profiles[SodaMusicClient.platformID].map {
                    var info = $0; info.accountID = id; return info
                } ?? PlatformAccountInfo(
                    platformID: SodaMusicClient.platformID,
                    accountID: id,
                    nickname: String(localized: "汽水音乐账号"),
                    avatarURL: nil, membership: nil, signature: nil)
            result.append(info)
        }
        // Beta32: local-only custom nickname (any platform,
        // long-press 编辑资料） wins everywhere — platform
        // page +「我的」header — until cleared.
        return result.map { info in
            var info = info
            if let name = customNickname(for: info) {
                info.nickname = name
            }
            return info
        }
    }

    /// Refreshes the ACTIVE account of each platform (the only
    /// one requests can speak for); other slots keep their
    /// cached profile. Also snapshots the current NetEase login
    /// into its slot so a later login never kicks it out.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        if let profile = AccountStore.shared.profile {
            PlatformAccountStore.shared.saveNeteaseAccount(
                userID: profile.userId,
                cookies: NeteaseClient.shared
                    .authenticationCookies())
            var info = PlatformAccountInfo(
                platformID: "netease",
                accountID: String(profile.userId),
                nickname: profile.nickname,
                avatarURL: profile.avatarUrl,
                membership: MembershipBadgeInfo.netease(
                    vipType: profile.vipType),
                signature: profile.signature)
            if let vip = await NeteaseAPI.vipMembership() {
                info.membership = vip
            }
            profiles[info.id] = info
        }

        if let active = PlatformAccountStore.activeQQAccountID {
            if var info = try? await QQMusicClient.accountProfile() {
                info.accountID = active
                profiles[info.id] = info
            }
        }

        if let active = PlatformAccountStore.activeQishuiAccountID {
            if var info = try? await SodaMusicClient.accountProfile() {
                info.accountID = active
                profiles[info.id] = info
            }
        }

        saveProfiles()
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: Self.profilesKey)
        }
    }
}
