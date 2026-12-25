import Foundation
import Testing
@testable import KiteCore

@Suite("Beta8: account switcher + membership badge")
struct AccountSwitcherTests {
    private func account(_ platformID: String) -> PlatformAccountInfo {
        PlatformAccountInfo(platformID: platformID, nickname: platformID,
                            avatarURL: nil, membership: nil,
                            signature: nil)
    }

    @Test("Badge labels carry kind and reported level only")
    func badgeLabels() {
        #expect(MembershipBadgeInfo(kind: .neteaseSVIP, level: 7).label
                .hasSuffix("Lv7"))
        #expect(MembershipBadgeInfo(kind: .qqGreenDiamond, level: 6).label
                .hasSuffix("Lv6"))
        // No reported level -> no level shown, never fabricated.
        #expect(!MembershipBadgeInfo(kind: .neteaseVinyl, level: nil).label
                .contains("Lv"))
        #expect(!MembershipBadgeInfo(kind: .sodaVIP, level: 0).label
                .contains("Lv"))
    }

    @Test("NetEase vipType maps to vinyl/SVIP without a level")
    func neteaseVipType() {
        #expect(MembershipBadgeInfo.netease(vipType: 0) == nil)
        #expect(MembershipBadgeInfo.netease(vipType: 11)?.kind
                == .neteaseVinyl)
        #expect(MembershipBadgeInfo.netease(vipType: 110)?.kind
                == .neteaseSVIP)
        #expect(MembershipBadgeInfo.netease(vipType: 110)?.level == nil)
    }

    @Test("Current account: persisted choice, else first signed in")
    func resolvedCurrent() {
        let accounts = [account("netease"), account("qqmusic"),
                        account("qishui")]
        #expect(AccountSwitcherLogic.resolvedCurrent(
            selectedPlatformID: "qqmusic", accounts: accounts)?.platformID
            == "qqmusic")
        // Stale choice (signed out since) falls back to first.
        #expect(AccountSwitcherLogic.resolvedCurrent(
            selectedPlatformID: "gone", accounts: accounts)?.platformID
            == "netease")
        #expect(AccountSwitcherLogic.resolvedCurrent(
            selectedPlatformID: nil, accounts: []) == nil)

        // Beta18: tapping a QQ音乐 account persists its full id;
        // the header must show that account, not fall back to the
        // first (NetEase) account in the list.
        let slots = [
            PlatformAccountInfo(
                platformID: "netease", accountID: "111",
                nickname: "网易云用户", avatarURL: nil,
                membership: nil, signature: nil),
            PlatformAccountInfo(
                platformID: "qqmusic", accountID: "222",
                nickname: "QQ用户", avatarURL: nil,
                membership: nil, signature: nil),
        ]
        #expect(AccountSwitcherLogic.resolvedCurrent(
            selectedPlatformID: "qqmusic:222",
            accounts: slots)?.nickname == "QQ用户")
        // A bare platform ID persisted before Beta18 still works.
        #expect(AccountSwitcherLogic.resolvedCurrent(
            selectedPlatformID: "qqmusic",
            accounts: slots)?.nickname == "QQ用户")
    }

    @Test("Deleting the displayed account falls back; others keep choice")
    func selectionAfterDeleting() {
        let remaining = [account("qqmusic"), account("qishui")]
        #expect(AccountSwitcherLogic.selectionAfterDeleting(
            deletedPlatformID: "netease",
            selectedPlatformID: "netease",
            remaining: remaining) == "qqmusic")
        #expect(AccountSwitcherLogic.selectionAfterDeleting(
            deletedPlatformID: "qishui",
            selectedPlatformID: "netease",
            remaining: remaining) == "netease")
        #expect(AccountSwitcherLogic.selectionAfterDeleting(
            deletedPlatformID: "netease",
            selectedPlatformID: "netease",
            remaining: []) == nil)
        // Beta18 full account ids: deleting the displayed slot
        // falls back; deleting another slot keeps the choice.
        #expect(AccountSwitcherLogic.selectionAfterDeleting(
            deletedPlatformID: "qqmusic:222",
            selectedPlatformID: "qqmusic:222",
            remaining: remaining) == "qqmusic")
        #expect(AccountSwitcherLogic.selectionAfterDeleting(
            deletedPlatformID: "qqmusic:333",
            selectedPlatformID: "qqmusic:222",
            remaining: remaining) == "qqmusic:222")
    }

    @Test("NetEase membership payload: SVIP level, vinyl, expired")
    func neteaseMembershipParsing() {
        let future = Int(Date().timeIntervalSince1970 * 1000) + 86_400_000
        let svip = """
        {"code":200,"data":{"associator":{"vipCode":100,"expireTime":\(future)},
         "redVipLevel":7}}
        """
        let parsed = NeteaseAPI.parseVipMembership(Data(svip.utf8))
        #expect(parsed?.kind == .neteaseSVIP)
        #expect(parsed?.level == 7)

        let vinyl = """
        {"code":200,"data":{"associator":{"vipCode":100,"vipLevel":5,
         "expireTime":\(future)}}}
        """
        let parsedVinyl = NeteaseAPI.parseVipMembership(Data(vinyl.utf8))
        #expect(parsedVinyl?.kind == .neteaseVinyl)
        #expect(parsedVinyl?.level == 5)

        let expired = """
        {"code":200,"data":{"associator":{"vipCode":100,"expireTime":1}}}
        """
        #expect(NeteaseAPI.parseVipMembership(Data(expired.utf8)) == nil)
        #expect(NeteaseAPI.parseVipMembership(Data("{}".utf8)) == nil)
    }

    @Test("QQ profile payload: nickname and avatar; membership comes from vip_login_base")
    func qqProfileParsing() {
        let payload = """
        {"code":0,"data":{"creator":{"nick":"小明",
         "headpic":"https://example.com/a.jpg"},
         "vip":{"is_vip":1,"vip_level":6}}}
        """
        let info = QQMusicClient.parseAccountProfile(
            Data(payload.utf8), uin: "12345")
        #expect(info?.nickname == "小明")
        #expect(info?.avatarURL == "https://example.com/a.jpg")
        // Guessed vip spellings in the profile payload are not
        // read anymore; accountProfile merges the badge from
        // vip_login_base (see Beta15Tests).
        #expect(info?.membership == nil)

        // A generic user level is not a green-diamond level.
        let plain = """
        {"code":0,"data":{"creator":{"nick":"小红","level":30}}}
        """
        let plainInfo = QQMusicClient.parseAccountProfile(
            Data(plain.utf8), uin: "999")
        #expect(plainInfo?.membership == nil)
        #expect(plainInfo?.avatarURL?.contains("dst_uin=999") == true)
    }

    @Test("Soda profile payload: nickname and membership, else nil")
    func sodaProfileParsing() {
        let payload = """
        {"data":{"user":{"nickname":"汽水用户",
         "avatar_url":"https://example.com/s.jpg",
         "is_vip":1,"vip_level":3}}}
        """
        let info = SodaMusicClient.parseAccountProfile(Data(payload.utf8))
        #expect(info?.nickname == "汽水用户")
        #expect(info?.membership?.kind == .sodaVIP)
        #expect(info?.membership?.level == 3)

        #expect(SodaMusicClient.parseAccountProfile(
            Data(#"{"data":{}}"#.utf8)) == nil)
    }

    @Test("Beta18 multi-account: same platform, distinct slots")
    func multiAccountSlots() {
        let a = PlatformAccountInfo(
            platformID: "qishui", accountID: "111",
            nickname: "A", avatarURL: nil, membership: nil,
            signature: nil)
        let b = PlatformAccountInfo(
            platformID: "qishui", accountID: "222",
            nickname: "B", avatarURL: nil, membership: nil,
            signature: nil)
        #expect(a.id != b.id)
        #expect(AccountSwitcherLogic.resolvedCurrent(
            selectedPlatformID: b.id,
            accounts: [a, b])?.nickname == "B")
        // 汽水 identity comes from uid_tt, stable across sessions.
        #expect(PlatformAccountStore.qishuiAccountID(
            "sessionid=x; uid_tt=111") == "111")
        #expect(PlatformAccountStore.qishuiAccountID(
            "sessionid=y; uid_tt=222") == "222")
    }

    @Test("Beta29 handles: QQ号 from uin, 抖音号 from profile, no fabrication")
    func accountHandles() {
        #expect(PlatformAccountProfileStore.qqHandle("3012723276")
            .map { $0.contains("3012723276") } == true)
        #expect(PlatformAccountProfileStore.qqHandle("a1b2c3") == nil)
        let payload = """
        {"data":{"user":{"nickname":"汽水用户","unique_id":"kite_01"}}}
        """
        let info = SodaMusicClient.parseAccountProfile(Data(payload.utf8))
        #expect(info?.accountHandle?.contains("kite_01") == true)
        // Old cached profiles without accountHandle still decode.
        let legacy = #"{"platformID":"qqmusic","nickname":"A"}"#
        let decoded = try? JSONDecoder().decode(
            PlatformAccountInfo.self, from: Data(legacy.utf8))
        #expect(decoded?.accountHandle == nil)
    }
}
