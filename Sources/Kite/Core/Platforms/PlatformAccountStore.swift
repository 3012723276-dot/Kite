import Combine
import Foundation
import Security

/// Stage 5: credentials for built-in platforms other than NetEase.
///
/// QQ Music has no third-party OAuth; the practical login is importing
/// the cookie from a signed-in y.qq.com web session (扫码登录 would need
/// QQ's private QR protocol, out of scope for a test build). The cookie
/// lives only in the Keychain, is attached only to QQ requests by
/// `QQMusicClient`, and never reaches logs or the plugin sandbox.
@MainActor
final class PlatformAccountStore: ObservableObject {
    static let shared = PlatformAccountStore()

    @Published private(set) var hasQQCookie: Bool

    /// QQ number parsed from the cookie (`uin=o123456`), for vkey calls
    /// and display. Not a secret by itself; computed from the Keychain so
    /// non-isolated callers (QQMusicClient) can read it.
    nonisolated var qqUin: String? {
        qqCookie.flatMap(Self.parseUin)
    }

    private nonisolated static let service = "im.missuo.Kite.platform-accounts"
    private nonisolated static let qqCookieAccount = "qqmusic-cookie"

    private init() {
        let cookie = Self.keychainRead(account: Self.qqCookieAccount)
        hasQQCookie = cookie != nil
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
                return String(localized: "Cookie 格式不正确：需要包含 uin 与 qm_keyst（或 qqmusic_key）")
            case .keychainFailed:
                return String(localized: "无法保存到钥匙串")
            }
        }
    }

    func importQQCookie(_ raw: String) throws {
        let cookie = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isPlausibleQQCookie(cookie) else {
            throw AccountError.invalidCookie
        }
        guard Self.keychainWrite(cookie, account: Self.qqCookieAccount) else {
            throw AccountError.keychainFailed
        }
        hasQQCookie = true
        RunLogStore.shared.log("QQ音乐账号已导入（Cookie）", category: "qqmusic")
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
