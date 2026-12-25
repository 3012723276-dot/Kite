import Combine
import Foundation
import Security

/// Stage 5: credentials for built-in platforms other than NetEase.
///
/// QQ Music login is the ptlogin QR flow (`QQQRLoginClient`); 汽水音乐
/// has no public QR API, so its login is an in-app web sign-in whose
/// session cookie is captured from the web view. Both cookies live only
/// in the Keychain, are attached only to their own platform's requests,
/// and never reach logs or the plugin sandbox.
@MainActor
final class PlatformAccountStore: ObservableObject {
    static let shared = PlatformAccountStore()

    @Published private(set) var hasQQCookie: Bool
    @Published private(set) var hasQishuiCookie: Bool
    /// Beta18: every signed-in account id per platform — logging
    /// in another account adds a slot instead of kicking the old
    /// one out. The active id is the one requests use.
    @Published private(set) var qqAccountIDs: [String]
    @Published private(set) var qishuiAccountIDs: [String]
    @Published private(set) var neteaseAccountIDs: [String]

    /// QQ number parsed from the cookie (`uin=o123456`), for vkey calls
    /// and display. Not a secret by itself; computed from the Keychain so
    /// non-isolated callers (QQMusicClient) can read it.
    nonisolated var qqUin: String? {
        qqCookie.flatMap(Self.parseUin)
    }

    private nonisolated static let service = "im.missuo.Kite.platform-accounts"
    private nonisolated static let qqCookieAccount = "qqmusic-cookie"
    private nonisolated static let qishuiCookieAccount = "qishui-cookie"
    private nonisolated static let qqAccountsAccount = "qqmusic-accounts"
    private nonisolated static let qishuiAccountsAccount = "qishui-accounts"
    private nonisolated static let neteaseAccountsAccount = "netease-accounts"

    /// One saved login slot. Cookie stays in the Keychain only.
    struct SavedAccount: Codable, Equatable {
        var id: String
        var cookie: String
    }

    private init() {
        // Derive locally first: reading qqAccountIDs/qishuiAccountIDs
        // before every stored property is set is self access during
        // partial initialization, which Swift rejects.
        let qqIDs = Self.qqAccounts().map(\.id)
        let qishuiIDs = Self.qishuiAccounts().map(\.id)
        let neteaseIDs = Self.neteaseAccounts().map(\.id)

        qqAccountIDs = qqIDs
        qishuiAccountIDs = qishuiIDs
        neteaseAccountIDs = neteaseIDs
        hasQQCookie = !qqIDs.isEmpty
        hasQishuiCookie = !qishuiIDs.isEmpty
    }

    private func syncPublished() {
        qqAccountIDs = Self.qqAccounts().map(\.id)
        qishuiAccountIDs = Self.qishuiAccounts().map(\.id)
        neteaseAccountIDs = Self.neteaseAccounts().map(\.id)
        hasQQCookie = !qqAccountIDs.isEmpty
        hasQishuiCookie = !qishuiAccountIDs.isEmpty
    }

    // MARK: - Multi-account slots (Beta18)

    private nonisolated static func loadAccounts(
        key: String, legacyKey: String,
        identify: (String) -> String
    ) -> [SavedAccount] {
        if let raw = keychainRead(account: key),
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(
               [SavedAccount].self, from: data) {
            return decoded
        }
        // Migrate the pre-Beta18 single slot.
        if let legacy = keychainRead(account: legacyKey) {
            let migrated = [SavedAccount(id: identify(legacy),
                                         cookie: legacy)]
            saveAccounts(migrated, key: key)
            return migrated
        }
        return []
    }

    private nonisolated static func saveAccounts(
        _ accounts: [SavedAccount], key: String
    ) -> Bool {
        guard let data = try? JSONEncoder().encode(accounts),
              let raw = String(data: data, encoding: .utf8)
        else { return false }
        return keychainWrite(raw, account: key)
    }

    nonisolated static func qqAccounts() -> [SavedAccount] {
        loadAccounts(key: qqAccountsAccount,
                     legacyKey: qqCookieAccount) {
            parseUin($0) ?? stableID($0)
        }
    }

    nonisolated static func qishuiAccounts() -> [SavedAccount] {
        loadAccounts(key: qishuiAccountsAccount,
                     legacyKey: qishuiCookieAccount) {
            qishuiAccountID($0)
        }
    }

    nonisolated static func neteaseAccounts() -> [SavedAccount] {
        loadAccounts(key: neteaseAccountsAccount,
                     legacyKey: "netease-cookie-unused") {
            stableID($0)
        }
    }

    /// Stable per-account id for 汽水 from uid_tt when present.
    nonisolated static func qishuiAccountID(_ cookie: String) -> String {
        let fields = cookieFields(cookie)
        if let uid = fields["uid_tt"] ?? fields["uid_tt_ss"],
           !uid.isEmpty {
            return uid
        }
        return stableID(fields["sessionid"] ?? cookie)
    }

    nonisolated static func stableID(_ value: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(hash, radix: 16)
    }

    private nonisolated static func activeID(platform: String) -> String? {
        UserDefaults.standard.string(
            forKey: "platformAccounts.active.\(platform)")
    }

    private nonisolated static func setActiveID(
        _ id: String?, platform: String
    ) {
        let key = "platformAccounts.active.\(platform)"
        if let id {
            UserDefaults.standard.set(id, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private nonisolated static func activeAccount(
        _ accounts: [SavedAccount], platform: String
    ) -> SavedAccount? {
        if let id = activeID(platform: platform),
           let match = accounts.first(where: { $0.id == id }) {
            return match
        }
        return accounts.first
    }

    nonisolated static var activeQQAccountID: String? {
        activeAccount(qqAccounts(), platform: "qqmusic")?.id
    }

    nonisolated static var activeQishuiAccountID: String? {
        activeAccount(qishuiAccounts(), platform: "qishui")?.id
    }

    /// Upserts a slot and makes it active; other accounts stay.
    private nonisolated static func upsert(
        id: String, cookie: String, key: String,
        accounts: [SavedAccount], platform: String
    ) -> Bool {
        var list = accounts
        if let index = list.firstIndex(where: { $0.id == id }) {
            list[index].cookie = cookie
        } else {
            list.append(SavedAccount(id: id, cookie: cookie))
        }
        guard saveAccounts(list, key: key) else { return false }
        setActiveID(id, platform: platform)
        return true
    }

    func activateQQAccount(id: String) {
        guard Self.qqAccounts().contains(where: { $0.id == id })
        else { return }
        Self.setActiveID(id, platform: "qqmusic")
        syncPublished()
    }

    func activateQishuiAccount(id: String) {
        guard Self.qishuiAccounts().contains(where: { $0.id == id })
        else { return }
        Self.setActiveID(id, platform: "qishui")
        syncPublished()
    }

    func removeQQAccount(id: String) {
        var list = Self.qqAccounts()
        list.removeAll { $0.id == id }
        _ = Self.saveAccounts(list, key: Self.qqAccountsAccount)
        if Self.activeID(platform: "qqmusic") == id {
            Self.setActiveID(list.first?.id, platform: "qqmusic")
        }
        if list.isEmpty {
            Self.keychainDelete(account: Self.qqCookieAccount)
        }
        syncPublished()
    }

    func removeQishuiAccount(id: String) {
        var list = Self.qishuiAccounts()
        list.removeAll { $0.id == id }
        _ = Self.saveAccounts(list, key: Self.qishuiAccountsAccount)
        if Self.activeID(platform: "qishui") == id {
            Self.setActiveID(list.first?.id, platform: "qishui")
        }
        if list.isEmpty {
            Self.keychainDelete(account: Self.qishuiCookieAccount)
        }
        syncPublished()
    }

    /// NetEase saved slots: cookie is the JSON auth-cookie dict.
    func saveNeteaseAccount(userID: Int, cookies: [String: String]) {
        guard userID > 0,
              let data = try? JSONEncoder().encode(cookies),
              let raw = String(data: data, encoding: .utf8)
        else { return }
        _ = Self.upsert(id: String(userID), cookie: raw,
                        key: Self.neteaseAccountsAccount,
                        accounts: Self.neteaseAccounts(),
                        platform: "netease")
        syncPublished()
    }

    func neteaseCookies(userID: Int) -> [String: String]? {
        guard let slot = Self.neteaseAccounts().first(
            where: { $0.id == String(userID) }),
              let data = slot.cookie.data(using: .utf8)
        else { return nil }
        return try? JSONDecoder().decode(
            [String: String].self, from: data)
    }

    func removeNeteaseAccount(userID: Int) {
        var list = Self.neteaseAccounts()
        list.removeAll { $0.id == String(userID) }
        _ = Self.saveAccounts(list, key: Self.neteaseAccountsAccount)
        syncPublished()
    }

    /// The raw cookie for `QQMusicClient` only. Read fresh from the
    /// Keychain so it is never kept in a published property.
    nonisolated var qqCookie: String? {
        Self.storedQQCookie
    }

    /// Static Keychain read for non-isolated callers (QQMusicClient),
    /// which cannot touch the MainActor-isolated `shared`.
    nonisolated static var storedQQCookie: String? {
        activeAccount(qqAccounts(), platform: "qqmusic")?.cookie
    }

    nonisolated static var storedQQUin: String? {
        storedQQCookie.flatMap(parseUin)
    }

    enum AccountError: LocalizedError {
        case invalidCookie
        case keychainFailed

        var errorDescription: String? {
            switch self {
            case .invalidCookie:
                return String(localized: "登录态不完整，请重新扫码登录")
            case .keychainFailed:
                return String(localized: "无法保存到钥匙串")
            }
        }
    }

    /// Saves the cookie assembled by the QQ QR login flow.
    func saveQQCookie(_ raw: String) throws {
        let cookie = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isPlausibleQQCookie(cookie) else {
            throw AccountError.invalidCookie
        }
        guard Self.upsert(
            id: Self.parseUin(cookie) ?? Self.stableID(cookie),
            cookie: cookie, key: Self.qqAccountsAccount,
            accounts: Self.qqAccounts(), platform: "qqmusic")
        else { throw AccountError.keychainFailed }
        syncPublished()
        RunLogStore.shared.log("QQ音乐账号已扫码登录", category: "qqmusic")
    }

    func clearQQCookie() {
        if let id = Self.activeQQAccountID {
            removeQQAccount(id: id)
        }
        RunLogStore.shared.log("QQ音乐账号已退出", category: "qqmusic")
    }

    /// A usable QQ web cookie carries the account id plus a session key.
    nonisolated static func isPlausibleQQCookie(_ cookie: String) -> Bool {
        let fields = cookieFields(cookie)
        guard fields["uin"] != nil else { return false }
        return fields["qm_keyst"] != nil || fields["qqmusic_key"] != nil
            || fields["p_skey"] != nil
    }

    nonisolated static func parseUin(_ cookie: String) -> String? {
        guard var uin = cookieFields(cookie)["uin"] else { return nil }
        if uin.hasPrefix("o") { uin.removeFirst() }
        let digits = uin.filter(\.isNumber)
        return digits.isEmpty ? nil : digits
    }

    nonisolated static func cookieFields(_ cookie: String) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in cookie.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !value.isEmpty { fields[key] = value }
        }
        return fields
    }


    // MARK: - 汽水音乐 (web sign-in session)

    nonisolated static var storedQishuiCookie: String? {
        activeAccount(qishuiAccounts(), platform: "qishui")?.cookie
    }

    /// Beta21 (真机确认): 汽水扫码单独登录能放歌，叠加网页
    /// 登录「保存登录态」后就放不了。两份登录态从此分工：
    /// `luna_*` 车机票据只管播放，网页 session 只管加载
    /// 歌单/账号资料，绝不进播放源。字段按前缀拆分是唯一
    /// 的分界，播放链只准读 car 字段，歌单链只准读 web。
    nonisolated static func qishuiCarFields(
        _ cookie: String
    ) -> [String: String] {
        cookieFields(cookie).filter { $0.key.hasPrefix("luna_") }
    }

    nonisolated static func qishuiWebFields(
        _ cookie: String
    ) -> [String: String] {
        cookieFields(cookie).filter { !$0.key.hasPrefix("luna_") }
    }

    nonisolated static var storedQishuiCarFields: [String: String] {
        qishuiCarFields(storedQishuiCookie ?? "")
    }

    /// Web session as a Cookie header (playlist/account only);
    /// nil when only the car credential is stored.
    nonisolated static var storedQishuiWebCookie: String? {
        let fields = qishuiWebFields(storedQishuiCookie ?? "")
        guard !fields.isEmpty else { return nil }
        return fields.keys.sorted()
            .map { "\($0)=\(fields[$0] ?? "")" }
            .joined(separator: "; ")
    }

    /// Merges a fresh login header over the stored one keeping
    /// the two halves apart: a web save replaces every web
    /// field and keeps the car ticket untouched; a car save
    /// replaces every `luna_*` field and keeps the web session
    /// (playlist sync) untouched. Same-kind fields from the
    /// old login never survive, so a stale uid_tt/sessionid
    /// cannot mix into the new login.
    nonisolated static func mergedQishuiLogin(
        existing: String, newHeader: String
    ) -> String {
        let newFields = cookieFields(newHeader)
        let newIsCar = newFields.keys.contains {
            $0.hasPrefix("luna_")
        } && newFields["sessionid"] == nil
            && newFields["sessionid_ss"] == nil
        var fields = newIsCar
            ? qishuiWebFields(existing)
            : qishuiCarFields(existing)
        for (key, value) in newFields where !value.isEmpty {
            fields[key] = value
        }
        return fields.keys.sorted()
            .map { "\($0)=\(fields[$0] ?? "")" }
            .joined(separator: "; ")
    }

    /// Saves the session cookie captured from the 汽水 web sign-in.
    /// For now this only preserves the login state; scene playlists
    /// still come from the existing NetEase/QQ shelves.
    func saveQishuiCookie(_ raw: String) throws {
        let cookie = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isPlausibleQishuiCookie(cookie) else {
            throw AccountError.invalidCookie
        }
        guard Self.upsert(
            id: Self.qishuiAccountID(cookie),
            cookie: cookie, key: Self.qishuiAccountsAccount,
            accounts: Self.qishuiAccounts(), platform: "qishui")
        else { throw AccountError.keychainFailed }
        syncPublished()
        RunLogStore.shared.log("汽水音乐账号已登录", category: "qishui")
    }

    /// Merges refreshed Set-Cookie fields into the stored session
    /// (names only are ever logged). Keeps the long-lived refresh
    /// cookies (sid_guard / sessionid_ss / uid_tt ...) the Luna
    /// web client rotates, instead of freezing the login-day set.
    nonisolated static func mergedQishuiCookie(
        existing: String, refreshed: [String: String]
    ) -> String {
        var fields = cookieFields(existing)
        for (key, value) in refreshed where !value.isEmpty {
            fields[key] = value
        }
        return fields.keys.sorted()
            .map { "\($0)=\(fields[$0] ?? "")" }
            .joined(separator: "; ")
    }

    nonisolated static func updateQishuiCookie(
        refreshed: [String: String]
    ) {
        guard let existing = storedQishuiCookie, !refreshed.isEmpty
        else { return }
        let merged = mergedQishuiCookie(existing: existing,
                                        refreshed: refreshed)
        guard isPlausibleQishuiCookie(merged),
              let active = activeAccount(qishuiAccounts(),
                                         platform: "qishui")
        else { return }
        _ = upsert(id: active.id, cookie: merged,
                   key: qishuiAccountsAccount,
                   accounts: qishuiAccounts(), platform: "qishui")
    }

    func clearQishuiCookie() {
        if let id = Self.activeQishuiAccountID {
            removeQishuiAccount(id: id)
        }
        RunLogStore.shared.log("汽水音乐账号已退出", category: "qishui")
    }

    /// A signed-in Douyin/汽水 web session carries a session id cookie.
    nonisolated static func isPlausibleQishuiCookie(
        _ cookie: String
    ) -> Bool {
        let fields = cookieFields(cookie)
        return fields["sessionid"] != nil || fields["sessionid_ss"] != nil
            || fields["sid_tt"] != nil
            || fields["luna_access_code"] != nil
    }

    /// Filters web-view cookies down to the Douyin/汽水 session set and
    /// assembles a Cookie header. Pure so tests can pin the domains.
    nonisolated static func qishuiCookieHeader(
        from cookies: [(name: String, value: String, domain: String)]
    ) -> String {
        let domains = ["douyin.com", "iesdouyin.com", "snssdk.com", "qishui.com"]
        var fields: [String: String] = [:]
        for cookie in cookies.sorted(by: { $0.domain.count < $1.domain.count })
        where !cookie.value.isEmpty
            && domains.contains(where: { cookie.domain.hasSuffix($0) }) {
            fields[cookie.name] = cookie.value
        }
        return fields.keys.sorted()
            .map { "\($0)=\(fields[$0] ?? "")" }
            .joined(separator: "; ")
    }

    // MARK: - Keychain (generic password, this-device only)

    private nonisolated static func keychainRead(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private nonisolated static func keychainWrite(_ value: String,
                                                  account: String) -> Bool {
        keychainDelete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(value.utf8),
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    private nonisolated static func keychainDelete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
