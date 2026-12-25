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

    /// QQ number parsed from the cookie (`uin=o123456`), for vkey calls
    /// and display. Not a secret by itself; computed from the Keychain so
    /// non-isolated callers (QQMusicClient) can read it.
    nonisolated var qqUin: String? {
        qqCookie.flatMap(Self.parseUin)
    }

    private nonisolated static let service = "im.missuo.Kite.platform-accounts"
    private nonisolated static let qqCookieAccount = "qqmusic-cookie"
    private nonisolated static let qishuiCookieAccount = "qishui-cookie"

    private init() {
        hasQQCookie = Self.keychainRead(account: Self.qqCookieAccount) != nil
        hasQishuiCookie =
            Self.keychainRead(account: Self.qishuiCookieAccount) != nil
    }

    /// The raw cookie for `QQMusicClient` only. Read fresh from the
    /// Keychain so it is never kept in a published property.
    nonisolated var qqCookie: String? {
        Self.storedQQCookie
    }

    /// Static Keychain read for non-isolated callers (QQMusicClient),
    /// which cannot touch the MainActor-isolated `shared`.
    nonisolated static var storedQQCookie: String? {
        keychainRead(account: qqCookieAccount)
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
        guard Self.keychainWrite(cookie, account: Self.qqCookieAccount) else {
            throw AccountError.keychainFailed
        }
        hasQQCookie = true
        RunLogStore.shared.log("QQ音乐账号已扫码登录", category: "qqmusic")
    }

    func clearQQCookie() {
        Self.keychainDelete(account: Self.qqCookieAccount)
        hasQQCookie = false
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
        keychainRead(account: qishuiCookieAccount)
    }

    /// Saves the session cookie captured from the 汽水 web sign-in.
    /// For now this only preserves the login state; scene playlists
    /// still come from the existing NetEase/QQ shelves.
    func saveQishuiCookie(_ raw: String) throws {
        let cookie = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isPlausibleQishuiCookie(cookie) else {
            throw AccountError.invalidCookie
        }
        guard Self.keychainWrite(cookie,
                                 account: Self.qishuiCookieAccount) else {
            throw AccountError.keychainFailed
        }
        hasQishuiCookie = true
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
        guard isPlausibleQishuiCookie(merged) else { return }
        keychainWrite(merged, account: qishuiCookieAccount)
    }

    func clearQishuiCookie() {
        Self.keychainDelete(account: Self.qishuiCookieAccount)
        hasQishuiCookie = false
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
