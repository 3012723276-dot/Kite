import Foundation
#if os(iOS)
import WebKit

/// Hidden-WKWebView JS channel for Soda endpoints that answer the
/// native client with an empty body (`track_v2` playback,
/// `pc/me` → `pc/user/playlist` sync).
///
/// Feasibility notes (probed 2026-12-24, unauthenticated):
/// - The official qishui.douyin.com page is a download landing
///   page; its bundle loads no BDMS/a_bogus signing component and
///   makes no api.qishui.com calls, so there is no official JS
///   signer to borrow.
/// - api.qishui.com sends no Access-Control-Allow-Origin for the
///   qishui.douyin.com origin (preflight 403), so cross-origin
///   fetch from the official page is CORS-blocked.
/// - What remains possible: a same-origin page on
///   api.qishui.com itself (loadHTMLString with that base URL),
///   stored login cookies injected into the web view's cookie
///   store, and fetch(credentials:"include"). That reproduces a
///   browser TLS/cookie environment but still produces no
///   a_bogus signature — if the empty body is purely signature
///   gating, this channel will also come back empty and callers
///   fall back to the native request and explicit errors.
@MainActor
enum SodaWebBridge {
    enum BridgeError: Error {
        case empty
        case timeout
        case script(String)
    }

    private static var webView: WKWebView?
    private static var loaded = false

    /// GET `url` through the hidden web view; returns body data.
    /// Throws on empty body / timeout / JS failure so callers can
    /// degrade to the native request.
    static func fetch(_ url: URL) async throws -> Data {
        let view = try await readyWebView()
        // Re-inject on every call: the cached web view outlives
        // re-sign-ins, and stale cookies made playlist sync keep
        // failing with the old session (Beta14).
        if let cookie = PlatformAccountStore.storedQishuiWebCookie {
            await injectCookies(cookie,
                                into: view.configuration.websiteDataStore)
        }
        let script = """
        const response = await fetch(url, {credentials: "include", \
        headers: {"Accept": "application/json"}});
        const text = await response.text();
        return JSON.stringify({status: response.status, body: text});
        """
        let result: Any?
        do {
            result = try await withThrowingTaskGroup(of: Any?.self) { group in
                group.addTask { @MainActor in
                    try await view.callAsyncJavaScript(
                        script, arguments: ["url": url.absoluteString],
                        in: nil, contentWorld: .page)
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(12))
                    throw BridgeError.timeout
                }
                defer { group.cancelAll() }
                return try await group.next() ?? nil
            }
        } catch let error as BridgeError {
            throw error
        } catch {
            throw BridgeError.script(error.localizedDescription)
        }
        guard let json = result as? String,
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let body = object["body"] as? String, !body.isEmpty,
              let bodyData = body.data(using: .utf8) else {
            throw BridgeError.empty
        }
        return bodyData
    }

    private static func readyWebView() async throws -> WKWebView {
        if let webView, loaded { return webView }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1),
                             configuration: configuration)
        view.customUserAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
            + "AppleWebKit/537.36 (KHTML, like Gecko) "
            + "Chrome/120.0 Safari/537.36"
        if let cookie = PlatformAccountStore.storedQishuiWebCookie {
            await injectCookies(cookie, into: configuration.websiteDataStore)
        }
        // Same-origin blank page on the API host: fetch then needs
        // no CORS grant and carries the injected cookies.
        view.loadHTMLString("<!doctype html><html><body></body></html>",
                            baseURL: URL(string: "https://api.qishui.com/"))
        // Give the blank page a moment to commit; callAsyncJavaScript
        // against an uncommitted page throws and callers degrade.
        try? await Task.sleep(for: .milliseconds(600))
        webView = view
        loaded = true
        return view
    }

    private static func injectCookies(_ header: String,
                                      into store: WKWebsiteDataStore) async {
        for pair in header.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.hasPrefix("luna_") else { continue }
            for domain in [".qishui.com", ".douyin.com"] {
                if let cookie = HTTPCookie(properties: [
                    .name: name, .value: value, .domain: domain,
                    .path: "/", .secure: "TRUE",
                ]) {
                    await store.httpCookieStore.setCookie(cookie)
                }
            }
        }
    }
}
#endif
