import CryptoKit
import Foundation
import JavaScriptCore

/// Stage 4: sandboxed JavaScript runtime for plugins and lx-music style
/// custom-source scripts.
///
/// Security boundary (plugins are untrusted input):
/// - Each plugin gets its own `JSVirtualMachine` + `JSContext`, confined to
///   a dedicated serial queue. No file-system, keychain, cookie or account
///   objects are exposed; the only host surface is `kite.*` / `lx.*` below.
/// - Network access is a single host fetch: HTTPS only, 10 s timeout,
///   2 MB response cap, `Cookie`/`Authorization` request headers stripped.
/// - Every call has a watchdog timeout. A script that never answers (or
///   loops forever) is abandoned — its context is dropped and the next
///   call starts a fresh one — so a bad plugin cannot hang playback.
/// - Script exceptions and failures are logged to the run log and surface
///   as a nil/throw to the caller, which falls back to the next source.
///
/// Host API for native Kite plugins (callback style, Promise also accepted):
/// ```js
/// kite.register({
///   resolveAudioSource(track, quality, callback) {
///     kite.fetch("https://example.com/url?id=" + track.id, null, (err, res) => {
///       if (err) return callback(err);
///       callback(null, { url: JSON.parse(res.body).url });
///     });
///   },
///   search(request, callback) { /* stage 5 */ },
/// });
/// ```
/// lx-music scripts use the familiar `lx.on('request', …)` /
/// `lx.send('inited', …)` / `lx.request(url, options, callback)` surface,
/// reimplemented here from the public convention.
final class PluginRuntime: @unchecked Sendable {
    static let shared = PluginRuntime()

    enum RuntimeError: LocalizedError {
        case scriptUnavailable
        case noHandler(String)
        case timedOut
        case scriptError(String)
        case invalidResult

        var errorDescription: String? {
            switch self {
            case .scriptUnavailable: return "Plugin script unavailable"
            case .noHandler(let name): return "Plugin has no \(name) handler"
            case .timedOut: return "Plugin timed out"
            case .scriptError(let message): return message
            case .invalidResult: return "Plugin returned an invalid result"
            }
        }
    }

    /// One declared lx source (`wy`, `tx`, …) from `lx.send('inited', …)`.
    struct LXSourceDeclaration: Equatable {
        var actions: [String] = []
        var qualitys: [String] = []
    }

    private final class Session: @unchecked Sendable {
        let plugin: InstalledPlugin
        let queue = DispatchQueue(label: "kite.plugin.session")
        var context: JSContext?
        var nativeHandlers: [String: JSValue] = [:]
        var lxRequestHandler: JSValue?
        var lxSources: [String: LXSourceDeclaration] = [:]
        var loadError: String?
        var loaded = false
        var isLoading = false

        init(plugin: InstalledPlugin) { self.plugin = plugin }
    }

    private let lock = NSLock()
    private var sessions: [String: Session] = [:]
    private let callTimeout: TimeInterval = 15
    private let fetchTimeout: TimeInterval = 10
    private let maximumFetchBytes = 2 * 1024 * 1024

    private init() {}

    /// Drops a plugin's context (install/update/disable/delete/timeout).
    func invalidate(pluginID: String) {
        lock.lock()
        sessions[pluginID] = nil
        lock.unlock()
    }

    // MARK: - Public entry points

    /// Resolves a playable URL for `track` through one plugin, or nil when
    /// the plugin cannot serve it. Never throws: failures are logged and
    /// the caller falls through to the next source.
    func resolveAudioSource(plugin: InstalledPlugin, track: Track,
                            quality: AudioQuality) async -> PluginResolvedSource? {
        await resolveAudioSource(plugin: plugin, track: track, quality: quality, script: nil)
    }

    /// Script-injecting variant used by tests; production passes nil and
    /// the script is read from `PluginManager`.
    func resolveAudioSource(plugin: InstalledPlugin, track: Track,
                            quality: AudioQuality,
                            script scriptOverride: String?) async -> PluginResolvedSource? {
        do {
            let session = try await loadedSession(for: plugin, scriptOverride: scriptOverride)
            let urlString: String
            if plugin.origin == .lxCustomSource {
                urlString = try await lxMusicURL(session: session, track: track, quality: quality)
            } else {
                let payload: [String: Any] = [
                    "track": Self.trackPayload(track),
                    "quality": quality.rawValue,
                ]
                let data = try await callNativeHandler(
                    session: session, name: "resolveAudioSource", payload: payload)
                guard let result = try? JSONDecoder().decode(
                    PlatformPlaybackURLResult.self, from: data) else {
                    throw RuntimeError.invalidResult
                }
                urlString = result.url
            }
            guard let url = URL(string: urlString),
                  url.scheme?.lowercased() == "https" else {
                throw RuntimeError.invalidResult
            }
            return PluginResolvedSource(
                pluginID: plugin.id, displayName: plugin.manifest.name, url: url)
        } catch {
            await log("插件音源失败（\(plugin.manifest.name)）：\(error.localizedDescription)",
                      level: .warning)
            return nil
        }
    }

    /// Stage 5 adapter: calls a native plugin's platform handler and
    /// returns its JSON result for the caller to decode into the
    /// `Platform*Result` models.
    func platformRequest(plugin: InstalledPlugin, capability: PluginCapability,
                         payload: [String: Any]) async throws -> Data {
        let session = try await loadedSession(for: plugin)
        return try await callNativeHandler(
            session: session, name: capability.rawValue, payload: payload)
    }

    /// Declared lx sources for a custom-source script, after loading it.
    /// Used by the plugins UI to show what a script claims to support.
    func lxDeclarations(plugin: InstalledPlugin) async -> [String: LXSourceDeclaration] {
        guard let session = try? await loadedSession(for: plugin) else { return [:] }
        return await withCheckedContinuation { continuation in
            session.queue.async { continuation.resume(returning: session.lxSources) }
        }
    }

    // MARK: - Session loading

    private func loadedSession(for plugin: InstalledPlugin,
                               scriptOverride: String? = nil) async throws -> Session {
        lock.lock()
        let session = sessions[plugin.id] ?? Session(plugin: plugin)
        sessions[plugin.id] = session
        lock.unlock()

        let script: String?
        if let scriptOverride {
            script = scriptOverride
        } else {
            script = await MainActor.run { PluginManager.shared.scriptSource(for: plugin) }
        }
        guard let script else { throw RuntimeError.scriptUnavailable }

        return try await withCheckedThrowingContinuation { continuation in
            session.queue.async {
                if !session.loaded {
                    self.load(session: session, script: script)
                }
                if let loadError = session.loadError {
                    continuation.resume(throwing: RuntimeError.scriptError(loadError))
                } else {
                    continuation.resume(returning: session)
                }
            }
        }
    }

    /// Runs on the session queue.
    private func load(session: Session, script: String) {
        session.loaded = true
        session.isLoading = true
        defer { session.isLoading = false }
        guard let context = JSContext(virtualMachine: JSVirtualMachine()) else {
            session.loadError = "JavaScriptCore unavailable"
            return
        }
        session.context = context
        let pluginName = session.plugin.manifest.name
        context.exceptionHandler = { [weak self, weak session] _, exception in
            let message = exception?.toString() ?? "unknown script error"
            if session?.isLoading == true {
                session?.loadError = session?.loadError ?? message
            }
            Task { await self?.log("插件脚本异常（\(pluginName)）：\(message)", level: .error) }
        }
        installHostAPI(session: session, context: context)
        context.evaluateScript(Self.prelude, withSourceURL: URL(string: "kite://plugin-prelude.js"))
        context.evaluateScript(
            script,
            withSourceURL: URL(string: "kite://plugins/\(session.plugin.id).js"))
        if session.nativeHandlers.isEmpty, session.lxRequestHandler == nil,
           session.loadError == nil {
            session.loadError = "脚本未注册任何处理器（kite.register 或 lx.on）"
        }
    }

    private func installHostAPI(session: Session, context: JSContext) {
        let pluginName = session.plugin.manifest.name

        let logBlock: @convention(block) (String, String) -> Void = { [weak self] level, message in
            let runLevel: RunLogStore.Level = level == "error" ? .error
                : level == "warning" ? .warning : .info
            Task {
                await self?.log("插件（\(pluginName)）：\(message)", level: runLevel)
            }
        }
        let registerBlock: @convention(block) (JSValue) -> Void = { [weak session] handlers in
            guard let session, handlers.isObject else { return }
            for name in ["resolveAudioSource", "search", "playlist", "comments", "lyrics"] {
                if let handler = handlers.objectForKeyedSubscript(name),
                   !handler.isUndefined, !handler.isNull {
                    session.nativeHandlers[name] = handler
                }
            }
        }
        let fetchBlock: @convention(block) (String, JSValue, JSValue) -> Void =
            { [weak self, weak session] url, options, callback in
                guard let self, let session else { return }
                self.performFetch(session: session, urlString: url,
                                  options: options, callback: callback, lxStyle: false)
            }
        let lxRequestBlock: @convention(block) (String, JSValue, JSValue) -> Void =
            { [weak self, weak session] url, options, callback in
                guard let self, let session else { return }
                self.performFetch(session: session, urlString: url,
                                  options: options, callback: callback, lxStyle: true)
            }
        let lxOnBlock: @convention(block) (String, JSValue) -> Void =
            { [weak session] event, handler in
                guard let session, event == "request" else { return }
                session.lxRequestHandler = handler
            }
        let lxSendBlock: @convention(block) (String, JSValue) -> Void =
            { [weak session] event, payload in
                guard let session, event == "inited",
                      let object = payload.toObject() as? [String: Any],
                      let sources = object["sources"] as? [String: Any] else { return }
                for (key, value) in sources {
                    guard let declaration = value as? [String: Any] else { continue }
                    session.lxSources[key] = LXSourceDeclaration(
                        actions: declaration["actions"] as? [String] ?? [],
                        qualitys: declaration["qualitys"] as? [String] ?? [])
                }
            }
        let md5Block: @convention(block) (String) -> String = { input in
            Insecure.MD5.hash(data: Data(input.utf8))
                .map { String(format: "%02x", $0) }.joined()
        }

        let kite = JSValue(newObjectIn: context)!
        kite.setObject(logBlock, forKeyedSubscript: "log" as NSString)
        kite.setObject(registerBlock, forKeyedSubscript: "register" as NSString)
        kite.setObject(fetchBlock, forKeyedSubscript: "fetch" as NSString)
        context.setObject(kite, forKeyedSubscript: "kite" as NSString)

        let lx = JSValue(newObjectIn: context)!
        lx.setObject(lxOnBlock, forKeyedSubscript: "on" as NSString)
        lx.setObject(lxSendBlock, forKeyedSubscript: "send" as NSString)
        lx.setObject(lxRequestBlock, forKeyedSubscript: "request" as NSString)
        lx.setObject(md5Block, forKeyedSubscript: "__md5" as NSString)
        context.setObject(lx, forKeyedSubscript: "lx" as NSString)
    }

    /// JS prelude: console forwarding, lx constants and the small
    /// `lx.utils.buffer` surface custom-source scripts commonly use.
    private static let prelude = """
    globalThis.console = {
      log: (...a) => kite.log('info', a.map(String).join(' ')),
      warn: (...a) => kite.log('warning', a.map(String).join(' ')),
      error: (...a) => kite.log('error', a.map(String).join(' ')),
    };
    lx.EVENT_NAMES = { request: 'request', inited: 'inited', updateAlert: 'updateAlert' };
    lx.version = '2.0.0';
    lx.env = 'mobile';
    (() => {
      const b64chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
      function bytesToBase64(bytes) {
        let out = '';
        for (let i = 0; i < bytes.length; i += 3) {
          const a = bytes[i], b = bytes[i + 1], c = bytes[i + 2];
          out += b64chars[a >> 2];
          out += b64chars[((a & 3) << 4) | ((b ?? 0) >> 4)];
          out += b === undefined ? '=' : b64chars[((b & 15) << 2) | ((c ?? 0) >> 6)];
          out += c === undefined ? '=' : b64chars[c & 63];
        }
        return out;
      }
      function base64ToBytes(text) {
        const clean = String(text).replace(/[^A-Za-z0-9+/=]/g, '');
        const bytes = [];
        for (let i = 0; i < clean.length; i += 4) {
          const a = b64chars.indexOf(clean[i]), b = b64chars.indexOf(clean[i + 1]);
          const c = b64chars.indexOf(clean[i + 2]), d = b64chars.indexOf(clean[i + 3]);
          bytes.push((a << 2) | (b >> 4));
          if (clean[i + 2] !== '=') bytes.push(((b & 15) << 4) | (c >> 2));
          if (clean[i + 3] !== '=') bytes.push(((c & 3) << 6) | d);
        }
        return bytes;
      }
      function utf8Bytes(text) {
        const encoded = unescape(encodeURIComponent(String(text)));
        return Array.from(encoded, ch => ch.charCodeAt(0));
      }
      function bytesToUtf8(bytes) {
        return decodeURIComponent(escape(String.fromCharCode(...bytes)));
      }
      function makeBuffer(bytes) {
        return {
          toString(encoding) {
            if (encoding === 'base64') return bytesToBase64(bytes);
            if (encoding === 'hex') return bytes.map(b => b.toString(16).padStart(2, '0')).join('');
            return bytesToUtf8(bytes);
          },
        };
      }
      lx.utils = {
        buffer: {
          from(input, encoding) {
            if (Array.isArray(input)) return makeBuffer(input);
            if (encoding === 'base64') return makeBuffer(base64ToBytes(input));
            if (encoding === 'hex') {
              const bytes = [];
              const text = String(input);
              for (let i = 0; i + 1 < text.length; i += 2) bytes.push(parseInt(text.substr(i, 2), 16));
              return makeBuffer(bytes);
            }
            return makeBuffer(utf8Bytes(input));
          },
          bufToString(buf, encoding) { return buf.toString(encoding); },
        },
        crypto: {
          md5(text) { return lx.__md5(String(text)); },
          aesEncrypt() { throw new Error('aesEncrypt is not supported by Kite plugins'); },
          rsaEncrypt() { throw new Error('rsaEncrypt is not supported by Kite plugins'); },
        },
      };
    })();
    """

    // MARK: - Host fetch

    /// Runs the HTTPS-only fetch; the JS callback fires back on the
    /// session queue. `lxStyle` answers in the lx shape
    /// `{statusCode, headers, body}` with JSON bodies pre-parsed.
    private func performFetch(session: Session, urlString: String,
                              options: JSValue, callback: JSValue, lxStyle: Bool) {
        func fail(_ message: String) {
            session.queue.async {
                _ = callback.call(withArguments: [message, NSNull()])
            }
        }
        guard let url = URL(string: urlString),
              url.scheme?.lowercased() == "https", url.host != nil else {
            fail("Only https URLs are allowed")
            return
        }
        let optionsObject = options.isObject ? options.toObject() as? [String: Any] : nil
        var request = URLRequest(url: url, timeoutInterval: fetchTimeout)
        request.httpMethod = (optionsObject?["method"] as? String)?.uppercased() ?? "GET"
        if let headers = optionsObject?["headers"] as? [String: Any] {
            for (key, value) in headers {
                let lower = key.lowercased()
                // Never forward credential-shaped headers from a script.
                guard lower != "cookie", lower != "authorization" else { continue }
                request.setValue(String(describing: value), forHTTPHeaderField: key)
            }
        }
        if let body = optionsObject?["body"] as? String {
            request.httpBody = Data(body.utf8)
        } else if let body = optionsObject?["form"] as? [String: Any] {
            request.httpBody = Data(Self.formEncoded(body).utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/x-www-form-urlencoded",
                                 forHTTPHeaderField: "Content-Type")
            }
        }

        let maximumBytes = maximumFetchBytes
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                fail(error.localizedDescription)
                return
            }
            guard let http = response as? HTTPURLResponse,
                  http.url?.scheme?.lowercased() == "https" else {
                fail("Invalid response")
                return
            }
            let bodyData = data ?? Data()
            guard bodyData.count <= maximumBytes else {
                fail("Response too large")
                return
            }
            let bodyText = String(data: bodyData, encoding: .utf8) ?? ""
            session.queue.async {
                if lxStyle {
                    var body: Any = bodyText
                    if let parsed = try? JSONSerialization.jsonObject(with: bodyData) {
                        body = parsed
                    }
                    let result: [String: Any] = [
                        "statusCode": http.statusCode,
                        "headers": http.allHeaderFields.reduce(into: [String: Any]()) {
                            $0[String(describing: $1.key)] = String(describing: $1.value)
                        },
                        "body": body,
                    ]
                    _ = callback.call(withArguments: [NSNull(), result])
                } else {
                    let result: [String: Any] = [
                        "status": http.statusCode,
                        "body": bodyText,
                    ]
                    _ = callback.call(withArguments: [NSNull(), result])
                }
            }
        }.resume()
    }

    private static func formEncoded(_ fields: [String: Any]) -> String {
        fields.map { key, value in
            let encodedKey = key.addingPercentEncoding(
                withAllowedCharacters: .alphanumerics) ?? key
            let encodedValue = String(describing: value).addingPercentEncoding(
                withAllowedCharacters: .alphanumerics) ?? ""
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")
    }

    // MARK: - Handler invocation

    /// One-shot continuation guard so timeout and callback cannot both win.
    private final class ResumeOnce {
        private let lock = NSLock()
        private var resumed = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if resumed { return false }
            resumed = true
            return true
        }
    }

    private func callNativeHandler(session: Session, name: String,
                                   payload: [String: Any]) async throws -> Data {
        let once = ResumeOnce()
        return try await withCheckedThrowingContinuation { continuation in
            scheduleTimeout(session: session, once: once) {
                continuation.resume(throwing: RuntimeError.timedOut)
            }
            session.queue.async {
                guard let handler = session.nativeHandlers[name] else {
                    if once.claim() {
                        continuation.resume(throwing: RuntimeError.noHandler(name))
                    }
                    return
                }
                let callback: @convention(block) (JSValue, JSValue) -> Void = { error, result in
                    guard once.claim() else { return }
                    if !error.isNull, !error.isUndefined {
                        continuation.resume(
                            throwing: RuntimeError.scriptError(error.toString() ?? "plugin error"))
                    } else if let data = Self.jsonData(from: result) {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(throwing: RuntimeError.invalidResult)
                    }
                }
                // Handlers receive one request object (track/quality merged
                // in for resolveAudioSource) plus the callback.
                var request = payload
                if name == "resolveAudioSource",
                   let track = payload["track"] as? [String: Any] {
                    request = track
                    request["quality"] = payload["quality"]
                }
                let returned = handler.call(withArguments: [request, callback])
                self.settle(returned: returned, once: once, continuation: continuation)
            }
        }
    }

    /// Handles handlers that return a value or a Promise instead of (or in
    /// addition to) using the callback. Runs on the session queue.
    private func settle(returned: JSValue?, once: ResumeOnce,
                        continuation: CheckedContinuation<Data, Error>) {
        guard let returned, !returned.isUndefined, !returned.isNull else { return }
        if let then = returned.objectForKeyedSubscript("then"), then.isObject || !then.isUndefined,
           returned.isObject {
            let onFulfilled: @convention(block) (JSValue) -> Void = { value in
                guard once.claim() else { return }
                if let data = Self.jsonData(from: value) {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: RuntimeError.invalidResult)
                }
            }
            let onRejected: @convention(block) (JSValue) -> Void = { error in
                guard once.claim() else { return }
                continuation.resume(
                    throwing: RuntimeError.scriptError(error.toString() ?? "plugin error"))
            }
            _ = returned.invokeMethod("then", withArguments: [onFulfilled, onRejected])
        } else if let data = Self.jsonData(from: returned), once.claim() {
            continuation.resume(returning: data)
        }
    }

    private func lxMusicURL(session: Session, track: Track,
                            quality: AudioQuality) async throws -> String {
        let once = ResumeOnce()
        return try await withCheckedThrowingContinuation { continuation in
            scheduleTimeout(session: session, once: once) {
                continuation.resume(throwing: RuntimeError.timedOut)
            }
            session.queue.async {
                guard let handler = session.lxRequestHandler else {
                    if once.claim() {
                        continuation.resume(throwing: RuntimeError.noHandler("lx request"))
                    }
                    return
                }
                // Prefer the NetEase source key when declared; otherwise
                // use the first source that offers musicUrl.
                let declared = session.lxSources
                let sourceKey = declared["wy"] != nil ? "wy"
                    : declared.first(where: { $0.value.actions.contains("musicUrl") })?.key
                    ?? "wy"
                let declaredQualitys = declared[sourceKey]?.qualitys ?? []
                let lxQuality = LXQuality.bestMatch(for: quality, declared: declaredQualitys)
                let request: [String: Any] = [
                    "action": "musicUrl",
                    "source": sourceKey,
                    "info": [
                        "type": lxQuality,
                        "musicInfo": Self.lxMusicInfo(track, source: sourceKey),
                    ],
                ]
                let returned = handler.call(withArguments: [request])
                guard let returned, !returned.isUndefined, !returned.isNull else {
                    if once.claim() {
                        continuation.resume(throwing: RuntimeError.invalidResult)
                    }
                    return
                }
                if returned.isString {
                    if once.claim() { continuation.resume(returning: returned.toString()) }
                    return
                }
                let onFulfilled: @convention(block) (JSValue) -> Void = { value in
                    guard once.claim() else { return }
                    if value.isString, let url = value.toString() {
                        continuation.resume(returning: url)
                    } else if let object = value.toObject() as? [String: Any],
                              let url = object["url"] as? String {
                        continuation.resume(returning: url)
                    } else {
                        continuation.resume(throwing: RuntimeError.invalidResult)
                    }
                }
                let onRejected: @convention(block) (JSValue) -> Void = { error in
                    guard once.claim() else { return }
                    let message = error.isObject
                        ? (error.objectForKeyedSubscript("message")?.toString() ?? "lx source error")
                        : (error.toString() ?? "lx source error")
                    continuation.resume(throwing: RuntimeError.scriptError(message))
                }
                _ = returned.invokeMethod("then", withArguments: [onFulfilled, onRejected])
            }
        }
    }

    private func scheduleTimeout(session: Session, once: ResumeOnce,
                                 onTimeout: @escaping () -> Void) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + callTimeout) {
            [weak self] in
            guard once.claim() else { return }
            // Abandon the context: a wedged script never runs again.
            self?.invalidate(pluginID: session.plugin.id)
            onTimeout()
        }
    }

    private static func jsonData(from value: JSValue) -> Data? {
        if value.isString, let string = value.toString() {
            // A bare string is treated as a playback URL for convenience.
            return try? JSONSerialization.data(withJSONObject: ["url": string])
        }
        guard let object = value.toObject(),
              JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object)
    }

    private static func trackPayload(_ track: Track) -> [String: Any] {
        [
            "id": track.id,
            "name": track.name,
            "artist": track.artistNames,
            "artists": track.artists.map(\.name),
            "album": track.album.name,
            "durationMS": track.durationMS,
        ]
    }

    private static func lxMusicInfo(_ track: Track, source: String) -> [String: Any] {
        [
            "songmid": String(track.id),
            "name": track.name,
            "singer": track.artistNames,
            "albumName": track.album.name,
            "interval": track.durationMS / 1000,
            "source": source,
        ]
    }

    private func log(_ message: String, level: RunLogStore.Level) async {
        await MainActor.run {
            RunLogStore.shared.log(message, level: level, category: "plugin")
        }
    }
}

/// Kite quality → lx-music quality keys, and picking the best declared
/// quality that does not exceed what the user asked for.
enum LXQuality {
    static let ordered = ["128k", "192k", "320k", "flac", "flac24bit"]

    static func lxQuality(for quality: AudioQuality) -> String {
        switch quality {
        case .standard, .nac: return "128k"
        case .higher: return "192k"
        case .exhigh: return "320k"
        case .lossless: return "flac"
        case .hires, .zhenpin, .atmos: return "flac24bit"
        }
    }

    static func bestMatch(for quality: AudioQuality, declared: [String]) -> String {
        let wanted = lxQuality(for: quality)
        guard !declared.isEmpty else { return wanted }
        let wantedRank = ordered.firstIndex(of: wanted) ?? ordered.count - 1
        let candidates = declared.filter { ordered.contains($0) }
        guard !candidates.isEmpty else { return declared[0] }
        let atOrBelow = candidates.filter {
            (ordered.firstIndex(of: $0) ?? 0) <= wantedRank
        }
        if let best = atOrBelow.max(by: {
            (ordered.firstIndex(of: $0) ?? 0) < (ordered.firstIndex(of: $1) ?? 0)
        }) {
            return best
        }
        return candidates.min(by: {
            (ordered.firstIndex(of: $0) ?? 0) < (ordered.firstIndex(of: $1) ?? 0)
        }) ?? wanted
    }
}
