package dev.yuxinqiao.kumone.data.plugins

import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.binding.asyncFunction
import com.dokar.quickjs.binding.function
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.Track
import java.util.concurrent.Executors
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject

/**
 * Sandboxed JavaScript runtime for plugins and lx-music style
 * custom-source scripts, ported from iOS `PluginRuntime.swift`.
 *
 * Engine choice: QuickJS via `io.github.dokar3:quickjs-kt` (see the
 * coordinator report). Rhino was rejected: even Rhino 1.9 has no
 * async/await syntax, and all six bundled scripts use it. QuickJS runs
 * full ES2023, ships as a Maven Central AAR with prebuilt `.so` per ABI
 * (no NDK/CMake needed in CI), and its coroutine integration gives us
 * async host functions plus interrupt-on-cancel for the watchdog.
 *
 * Security boundary (plugins are untrusted input), same as iOS:
 * - Each plugin gets its own QuickJS runtime/context on a dedicated
 *   single thread, serialised by a [Mutex] so calls never re-enter.
 * - No file-system, keychain, cookie or account objects are exposed; the
 *   only host surface is the `lx.*` / `kite.*` prelude (see
 *   [PluginPrelude]) over [PluginHostFetch] / [PluginHostCrypto].
 * - Network access is a single host fetch: HTTPS only, 10 s timeout,
 *   2 MB response cap, `Cookie`/`Authorization` headers stripped.
 * - Every call has a watchdog timeout. A script that never answers (or
 *   loops forever) is abandoned — its context is closed and dropped, the
 *   next call starts a fresh one — so a bad plugin cannot hang playback.
 * - Memory is capped per runtime so a script cannot OOM the app.
 */
class PluginRuntime(
    /** Reads the stored script text for a plugin (PluginManager). */
    private val scriptProvider: (InstalledPlugin) -> String?,
    /** Run-log sink; defaults to silent. Never receives credentials. */
    private val logger: (String) -> Unit = {},
) {
    class RuntimeException(message: String) : Exception(message)

    private class Session(val plugin: InstalledPlugin) {
        val mutex = Mutex()
        val executor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "pinely-plugin-${plugin.id}").apply { isDaemon = true }
        }
        val dispatcher: CoroutineDispatcher = executor.asCoroutineDispatcher()
        var quickJs: QuickJs? = null
        var loaded = false
        var loadError: String? = null
        var lxSources: Map<String, LXSourceDeclaration> = emptyMap()
        var hasLxHandler = false
        var nativeHandlers: Set<String> = emptySet()

        /** Token of the call currently inside [mutex], so a watchdog
         *  timeout on a queued call does not kill a healthy running one. */
        @Volatile var activeCall: Any? = null

        fun close() {
            // Close on the session thread, behind any in-flight evaluate:
            // closing a QuickJS context from another thread while JS is
            // running is not documented as safe. A wedged script is
            // interrupted by watchdog cancellation first, then this runs.
            val toClose = quickJs
            quickJs = null
            runCatching {
                executor.execute {
                    runCatching { toClose?.close() }
                    executor.shutdown()
                }
            }.onFailure {
                runCatching { toClose?.close() }
                executor.shutdown()
            }
        }
    }

    private val sessionsLock = Any()
    private val sessions = mutableMapOf<String, Session>()

    /** Drops a plugin's context (install/update/disable/delete/timeout). */
    fun invalidate(pluginID: String) {
        val session = synchronized(sessionsLock) { sessions.remove(pluginID) }
        session?.close()
    }

    fun shutdown() {
        val all = synchronized(sessionsLock) {
            sessions.values.toList().also { sessions.clear() }
        }
        all.forEach { it.close() }
    }

    // MARK: - Public entry points

    /**
     * Resolves a playable full-track URL for [track] through one plugin,
     * or null when the plugin cannot serve it. Never throws (except
     * cancellation): failures are logged and the caller falls through to
     * the next audio source. Preview/trial URLs are rejected here, never
     * handed to the player (user rule: grey tracks must not play previews
     * from any source).
     */
    suspend fun resolveAudioSource(
        plugin: InstalledPlugin,
        track: Track,
        quality: PluginQuality = PluginQuality.EXHIGH,
    ): PluginResolvedSource? {
        return try {
            val urlString = callWithWatchdog(plugin) { session ->
                if (plugin.origin == PluginOrigin.LX_CUSTOM_SOURCE) {
                    lxMusicURL(session, track, quality)
                } else {
                    val payload = trackPayload(track).put("quality", quality.key)
                    val resultJson = callNative(session, "resolveAudioSource", payload)
                    JSONObject(resultJson).optString("url")
                }
            }
            if (!urlString.startsWith("https://", ignoreCase = true)) {
                throw RuntimeException("插件返回了非 HTTPS 链接")
            }
            if (PreviewDetector.isPreviewUrl(urlString)) {
                throw RuntimeException("插件返回了试听链接")
            }
            PluginResolvedSource(
                pluginID = plugin.id,
                displayName = plugin.manifest.name,
                url = urlString,
            )
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            logger("插件音源失败（${plugin.manifest.name}）：${e.message}")
            null
        }
    }

    /**
     * Calls a native plugin's platform handler (`search` / `playlist` /
     * `comments` / `lyrics`) and returns its JSON result. Throws
     * [RuntimeException] on timeout, script error, or missing handler.
     */
    suspend fun platformRequest(
        plugin: InstalledPlugin,
        capability: PluginCapability,
        payload: JSONObject,
    ): String = callWithWatchdog(plugin) { session ->
        callNative(session, capability.key, payload)
    }

    suspend fun search(
        plugin: InstalledPlugin,
        request: PlatformSearchRequest,
    ): PlatformSearchResult = PlatformSearchResult.fromJson(
        JSONObject(platformRequest(plugin, PluginCapability.SEARCH, request.toJson())),
    )

    suspend fun playlist(
        plugin: InstalledPlugin,
        request: PlatformPlaylistRequest,
    ): PlatformPlaylistResult = PlatformPlaylistResult.fromJson(
        JSONObject(platformRequest(plugin, PluginCapability.PLAYLIST, request.toJson())),
    )

    suspend fun comments(
        plugin: InstalledPlugin,
        request: PlatformCommentsRequest,
    ): PlatformCommentsResult = PlatformCommentsResult.fromJson(
        JSONObject(platformRequest(plugin, PluginCapability.COMMENTS, request.toJson())),
    )

    suspend fun lyrics(
        plugin: InstalledPlugin,
        request: PlatformLyricsRequest,
    ): PlatformLyricsResult {
        if (plugin.origin == PluginOrigin.LX_CUSTOM_SOURCE) {
            return lxLyrics(plugin, request)
        }
        return PlatformLyricsResult.fromJson(
            JSONObject(platformRequest(plugin, PluginCapability.LYRICS, request.toJson())),
        )
    }

    /** Declared lx sources for a custom-source script, after loading it.
     *  Used by the plugins UI to show what a script claims to support. */
    suspend fun lxDeclarations(
        plugin: InstalledPlugin,
    ): Map<String, LXSourceDeclaration> = try {
        callWithWatchdog(plugin) { session -> session.lxSources }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        logger("插件加载失败（${plugin.manifest.name}）：${e.message}")
        emptyMap()
    }

    /** Loads the script (if needed) and reports whether it registered a
     *  handler, for the plugins UI health indicator. */
    suspend fun probe(plugin: InstalledPlugin): String? = try {
        callWithWatchdog(plugin) { "ok" }
        null
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        e.message ?: "插件加载失败"
    }

    // MARK: - Session lifecycle

    /**
     * Serialises [block] on the plugin's session, loading the script on
     * first use, under the watchdog. On timeout the session is dropped
     * (context closed) so the next call starts fresh, mirroring iOS.
     */
    private suspend fun <T> callWithWatchdog(
        plugin: InstalledPlugin,
        block: suspend (Session) -> T,
    ): T {
        val session = synchronized(sessionsLock) {
            sessions.getOrPut(plugin.id) { Session(plugin) }
        }
        val token = Any()
        val result = try {
            withTimeoutOrNull(CALL_TIMEOUT_MS) {
                session.mutex.withLock {
                    session.activeCall = token
                    try {
                        ensureLoaded(session)
                        block(session)
                    } finally {
                        if (session.activeCall === token) session.activeCall = null
                    }
                }
            }
        } catch (e: CancellationException) {
            // Caller cancelled (e.g. user skipped the track) while this
            // call was running: the context was interrupted mid-flight,
            // so drop it rather than reuse a half-settled session. A
            // call cancelled while merely queued leaves the session be.
            if (session.activeCall === token) invalidate(plugin.id)
            throw e
        }
        if (result == null) {
            // Abandon the context: a wedged script never runs again.
            // Cancelling the evaluate coroutine interrupts the JS loop
            // (quickjs-kt guarantee), so close() is safe here. A call
            // that merely queued behind a healthy one must not kill it.
            if (session.activeCall === token || session.activeCall == null) {
                invalidate(plugin.id)
            }
            throw RuntimeException("插件响应超时")
        }
        return result
    }

    private suspend fun ensureLoaded(session: Session) {
        if (session.loaded) {
            session.loadError?.let { throw RuntimeException(it) }
            return
        }
        session.loaded = true
        val script = scriptProvider(session.plugin)
            ?: throw RuntimeException("插件脚本不可用").also {
                session.loadError = it.message
            }
        try {
            withContext(session.dispatcher) {
                val quickJs = QuickJs.create(session.dispatcher)
                session.quickJs = quickJs
                quickJs.memoryLimit = MEMORY_LIMIT_BYTES
                quickJs.maxStackSize = MAX_STACK_BYTES
                installHostPrimitives(session, quickJs)
                quickJs.evaluate<Any?>(
                    PluginPrelude.script,
                    filename = "pinely-plugin-prelude.js",
                )
                val scriptInfo = JSONObject()
                    .put("name", session.plugin.manifest.name)
                    .put("version", session.plugin.manifest.version)
                    .put("author", session.plugin.manifest.author)
                    .put("description", session.plugin.manifest.description ?: "")
                    .put("homepage", session.plugin.manifest.homepage ?: "")
                    // lx scripts parse their own header (e.g. 星澜 reads
                    // @tx_cookie); the host fetch still strips Cookie
                    // headers, so those cookies never leave the device.
                    .put("rawScript", script)
                quickJs.evaluate<Any?>(
                    "__pinely.setScriptInfo(" + JSONObject.quote(scriptInfo.toString()) + ")",
                    filename = "pinely-plugin-info.js",
                )
                quickJs.evaluate<Any?>(
                    script,
                    filename = "pinely-plugins/${session.plugin.id}.js",
                )
                val info = JSONObject(
                    quickJs.evaluate<String>(
                        "__pinely.handlerInfoJson()",
                        filename = "pinely-plugin-info.js",
                    ),
                )
                session.hasLxHandler = info.optBoolean("lx")
                val native = info.optJSONArray("native")
                session.nativeHandlers = buildSet {
                    if (native != null) {
                        for (i in 0 until native.length()) add(native.optString(i))
                    }
                }
                session.lxSources = parseDeclarations(
                    quickJs.evaluate<String>(
                        "__pinely.declarationsJson()",
                        filename = "pinely-plugin-info.js",
                    ),
                )
            }
            if (!session.hasLxHandler && session.nativeHandlers.isEmpty()) {
                throw RuntimeException("脚本未注册任何处理器（kite.register 或 lx.on）")
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            val message = e.message ?: "插件加载失败"
            session.loadError = message
            logger("插件脚本异常（${session.plugin.manifest.name}）：$message")
            throw RuntimeException(message)
        }
    }

    private fun installHostPrimitives(session: Session, quickJs: QuickJs) {
        val pluginName = session.plugin.manifest.name
        quickJs.function<Any?>("__pinelyHostLog") { args ->
            val level = args.getOrNull(0) as? String ?: "info"
            val message = args.getOrNull(1) as? String ?: ""
            logger("插件（$pluginName）[$level]：$message")
            null
        }
        quickJs.asyncFunction<String>("__pinelyHostFetch") { args ->
            val url = args.getOrNull(0) as? String ?: ""
            val options = args.getOrNull(1) as? String ?: "{}"
            PluginHostFetch.fetch(url, options)
        }
        quickJs.asyncFunction<Any?>("__pinelyHostDelay") { args ->
            val ms = (args.getOrNull(0) as? Number)?.toLong() ?: 0L
            delay(ms.coerceIn(0, MAX_TIMER_MS))
            null
        }
        quickJs.function<String>("__pinelyHostMd5") { args ->
            PluginHostCrypto.md5(args.getOrNull(0) as? String ?: "")
        }
        quickJs.function<String>("__pinelyHostAes") { args ->
            PluginHostCrypto.aesEncrypt(args.getOrNull(0) as? String ?: "{}")
        }
        quickJs.function<String>("__pinelyHostRsa") { args ->
            PluginHostCrypto.rsaEncrypt(args.getOrNull(0) as? String ?: "{}")
        }
    }

    // MARK: - Handler invocation (runs on the session thread)

    private suspend fun callNative(
        session: Session,
        name: String,
        payload: JSONObject,
    ): String {
        if (name !in session.nativeHandlers) {
            throw RuntimeException("插件不支持此操作")
        }
        val quickJs = session.quickJs ?: throw RuntimeException("插件未加载")
        return withContext(session.dispatcher) {
            quickJs.evaluate<String>(
                "await __pinely.callNative(" +
                    JSONObject.quote(name) + ", " +
                    JSONObject.quote(payload.toString()) + ")",
                filename = "pinely-plugin-call.js",
            )
        }
    }

    private suspend fun callLx(session: Session, request: JSONObject): Any? {
        if (!session.hasLxHandler) {
            throw RuntimeException("插件不支持此操作")
        }
        val quickJs = session.quickJs ?: throw RuntimeException("插件未加载")
        val envelope = withContext(session.dispatcher) {
            quickJs.evaluate<String>(
                "await __pinely.callLx(" + JSONObject.quote(request.toString()) + ")",
                filename = "pinely-plugin-call.js",
            )
        }
        val value = JSONObject(envelope).opt("value")
        return if (value == JSONObject.NULL) null else value
    }

    /** Some scripts send `inited` from an async tail after load; pick
     *  the declarations up lazily if they were not there at load time. */
    private suspend fun refreshDeclarations(session: Session) {
        if (session.lxSources.isNotEmpty()) return
        val quickJs = session.quickJs ?: return
        val json = withContext(session.dispatcher) {
            quickJs.evaluate<String>(
                "__pinely.declarationsJson()",
                filename = "pinely-plugin-info.js",
            )
        }
        session.lxSources = parseDeclarations(json)
    }

    private suspend fun lxMusicURL(
        session: Session,
        track: Track,
        quality: PluginQuality,
    ): String {
        refreshDeclarations(session)
        val declared = session.lxSources
        // Prefer the track's own platform key (wy = NetEase, tx = QQ);
        // 汽水 has no lx key, so fall back like iOS: wy if declared,
        // else the first source offering musicUrl.
        val preferred = when (track.platform) {
            MusicPlatform.NETEASE -> "wy"
            MusicPlatform.QQ -> "tx"
            MusicPlatform.SODA -> "wy"
        }
        val sourceKey = when {
            declared.containsKey(preferred) -> preferred
            declared.containsKey("wy") -> "wy"
            else -> declared.entries
                .firstOrNull { "musicUrl" in it.value.actions }?.key ?: "wy"
        }
        val lxQuality = LXQuality.bestMatch(
            quality,
            declared[sourceKey]?.qualitys ?: emptyList(),
        )
        val request = JSONObject()
            .put("action", "musicUrl")
            .put("source", sourceKey)
            .put(
                "info",
                JSONObject()
                    .put("type", lxQuality)
                    .put("musicInfo", lxMusicInfo(track, sourceKey)),
            )
        return when (val value = callLx(session, request)) {
            is String -> value
            is JSONObject -> value.optString("url")
            else -> throw RuntimeException("插件返回了无效结果")
        }
    }

    private suspend fun lxLyrics(
        plugin: InstalledPlugin,
        request: PlatformLyricsRequest,
    ): PlatformLyricsResult {
        val value = callWithWatchdog(plugin) { session ->
            refreshDeclarations(session)
            val declared = session.lxSources
            val sourceKey = when {
                declared.containsKey("wy") -> "wy"
                else -> declared.entries
                    .firstOrNull { "lyric" in it.value.actions }?.key
                    ?: throw RuntimeException("插件不支持歌词")
            }
            callLx(
                session,
                JSONObject()
                    .put("action", "lyric")
                    .put("source", sourceKey)
                    .put(
                        "info",
                        JSONObject().put(
                            "musicInfo",
                            JSONObject()
                                .put("songmid", request.trackID)
                                .put("name", request.title)
                                .put("singer", request.artist)
                                .put("source", sourceKey),
                        ),
                    ),
            )
        }
        return when (value) {
            is String -> PlatformLyricsResult(lyric = value)
            is JSONObject -> PlatformLyricsResult(
                lyric = value.optString("lyric"),
                translation = value.optStringOrNull("tlyric"),
                verbatim = value.optStringOrNull("lxlyric"),
            )
            else -> throw RuntimeException("插件返回了无效结果")
        }
    }

    private fun parseDeclarations(json: String): Map<String, LXSourceDeclaration> {
        val obj = runCatching { JSONObject(json) }.getOrDefault(JSONObject())
        val result = mutableMapOf<String, LXSourceDeclaration>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            val declaration = obj.optJSONObject(key) ?: continue
            result[key] = LXSourceDeclaration(
                actions = declaration.optStringList("actions"),
                qualitys = declaration.optStringList("qualitys"),
            )
        }
        return result
    }

    private fun JSONObject.optStringList(key: String): List<String> {
        val array = optJSONArray(key) ?: return emptyList()
        return buildList {
            for (i in 0 until array.length()) add(array.optString(i))
        }
    }

    private fun trackPayload(track: Track): JSONObject = JSONObject()
        .put("id", track.id)
        .put("name", track.title)
        .put("artist", track.artists)
        .put("artists", track.artists.split(" / ", "、", ",").map { it.trim() })
        .put("album", track.album)
        .put("durationMS", track.durationMs)

    private fun lxMusicInfo(track: Track, source: String): JSONObject = JSONObject()
        .put("songmid", track.id)
        .put("name", track.title)
        .put("singer", track.artists)
        .put("albumName", track.album)
        .put("interval", track.durationMs / 1000)
        .put("source", source)

    private companion object {
        /** Watchdog per call, same 15 s as iOS. */
        const val CALL_TIMEOUT_MS = 15_000L
        const val MEMORY_LIMIT_BYTES = 64L * 1024 * 1024
        const val MAX_STACK_BYTES = 1024L * 1024
        const val MAX_TIMER_MS = 5_000L
    }
}

/**
 * Recognises preview/trial stream URLs so grey-track resolution can skip
 * a source instead of playing 30 seconds (user rule). Two layers:
 *
 * 1. URL markers that platforms and aggregator APIs put on trial links.
 * 2. An optional duration probe supplied by the coordinator (e.g. a
 *    ranged metadata read): a stream far shorter than the track is a
 *    preview whatever its URL looks like. See [AudioSourceScheduler].
 */
object PreviewDetector {

    private val markers = listOf(
        "preview", "trial", "audition", "free_trial", "freetrial",
        "30s.", "_30s", "tryout", "sample.",
    )

    fun isPreviewUrl(url: String): Boolean {
        val lower = url.lowercase()
        return markers.any { it in lower }
    }

    /** True when a probed stream duration is implausibly short for the
     *  track. Unknown durations (0) never reject. */
    fun isPreviewDuration(trackDurationMs: Long, streamDurationMs: Long?): Boolean {
        if (streamDurationMs == null || streamDurationMs <= 0) return false
        if (trackDurationMs < 60_000) return false
        return streamDurationMs < trackDurationMs * 3 / 5
    }
}
