package dev.yuxinqiao.kumone.data.soda

import dev.yuxinqiao.kumone.data.RunLog
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.UUID

/**
 * Soda transport over HttpURLConnection (no extra dependencies).
 * All functions block; callers run them on an IO dispatcher.
 *
 * Identity rules carried over from iOS:
 * - the stored session cookie rides along, minus luna_* fields (those
 *   are car-ticket material, never a Cookie header);
 * - anonymous fetches send no cookie at all (escapes a poisoned session);
 * - PC-identity requests present the LunaPC user agent.
 */
class SodaHttp(private val store: SodaSessionStore) {

    companion object {
        const val PC_CLIENT_VERSION = "3.7.0"
        const val PC_USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) " +
                "AppleWebKit/537.36 (KHTML, like Gecko) " +
                "Chrome/120.0 Safari/537.36"
        const val LUNA_PC_USER_AGENT = "LunaPC/$PC_CLIENT_VERSION(452316191)"
        const val WEB_USER_AGENT =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
                "AppleWebKit/537.36 (KHTML, like Gecko) " +
                "Chrome/120.0 Safari/537.36"
        const val REFERER = "https://qishui.douyin.com/"
        private const val API_BASE = "https://api.qishui.com"
        private const val TIMEOUT_MS = 10_000

        /** Web-player query identity (iOS baseQueryItems). */
        fun baseQuery(): List<Pair<String, String>> = listOf(
            "aid" to "386088",
            "app_name" to "luna_pc",
            "device_platform" to "web",
            "channel" to "pc_web",
            "version_name" to "",
            "version_code" to "",
            "region" to "",
            "geo_region" to "",
            "os_region" to "",
            "sim_region" to "",
            "device_id" to "",
            "cdid" to "",
            "iid" to "",
            "network_carrier" to "",
            "ac" to "",
            "tz_name" to "",
            "resolution" to "",
            "device_type" to "",
            "os_version" to "",
            "fp" to "",
        )

        fun buildUrl(base: String, query: List<Pair<String, String>>): String {
            if (query.isEmpty()) return base
            // URLEncoder is form encoding (space -> "+"); Luna's web
            // player sends %20 (iOS URLComponents shape). A literal
            // "+" in a keyword already encoded to %2B above, so
            // rewriting the remaining "+" is safe.
            val encoded = query.joinToString("&") { (key, value) ->
                "${URLEncoder.encode(key, "UTF-8")}=${URLEncoder.encode(value, "UTF-8")}"
            }.replace("+", "%20")
            return "$base?$encoded"
        }
    }

    /** PC client query identity for luna/pc endpoints (iOS pcClientQueryItems). */
    fun pcClientQuery(): List<Pair<String, String>> {
        val items = mutableListOf(
            "aid" to "386088",
            "app_name" to "luna_pc",
            "region" to "cn",
            "geo_region" to "cn",
            "os_region" to "cn",
            "sim_region" to "",
            "cdid" to "",
            "version_name" to PC_CLIENT_VERSION,
            "version_code" to "30070000",
            "channel" to "official",
            "build_mode" to "master",
            "network_carrier" to "",
            "ac" to "wifi",
            "tz_name" to "Asia/Shanghai",
            "resolution" to "",
            "device_platform" to "windows",
            "device_type" to "Windows",
            "os_version" to "Windows 10",
        )
        store.storedPcDevice()?.let { device ->
            items += "device_id" to device.id
            items += "iid" to device.install
            items += "fp" to device.id
        }
        return items
    }

    fun apiUrl(path: String, query: List<Pair<String, String>>): String =
        buildUrl("$API_BASE/luna/$path", query)

    /** Session Cookie header for the active account, luna_* stripped. */
    fun sessionCookieHeader(): String? {
        val cookie = store.activeCookie() ?: return null
        val session = SodaSessionStore.cookieFields(cookie)
            .filterKeys { !it.startsWith("luna_") }
        if (session.isEmpty()) return null
        return session.entries.sortedBy { it.key }
            .joinToString("; ") { "${it.key}=${it.value}" }
    }

    /**
     * GET with the stored session attached. Throws SodaException on
     * non-2xx or empty body (empty body = signing gate on Luna).
     */
    fun get(url: String, userAgent: String? = null): ByteArray =
        request(url, method = "GET", body = null, contentType = null,
            userAgent = userAgent ?: WEB_USER_AGENT, attachCookie = true)

    /** Cookie-free GET for the h5 playback leg. */
    fun getAnonymous(url: String): ByteArray =
        request(url, method = "GET", body = null, contentType = null,
            userAgent = WEB_USER_AGENT, attachCookie = false)

    /** POST JSON with PC identity (reporting / roaming feed). */
    fun postJsonPc(path: String, body: JSONObject): ByteArray {
        val url = apiUrl(path, pcClientQuery())
        return request(
            url, method = "POST",
            body = body.toString().toByteArray(Charsets.UTF_8),
            contentType = "application/json",
            userAgent = LUNA_PC_USER_AGENT, attachCookie = true,
        )
    }

    /** POST JSON to an absolute URL with the web query identity. */
    fun postJson(url: String, body: JSONObject, userAgent: String? = null): ByteArray =
        request(
            url, method = "POST",
            body = body.toString().toByteArray(Charsets.UTF_8),
            contentType = "application/json",
            userAgent = userAgent ?: WEB_USER_AGENT, attachCookie = true,
        )

    /** Raw request escape hatch (applog envelope, session refresh). */
    fun request(
        url: String,
        method: String,
        body: ByteArray?,
        contentType: String?,
        userAgent: String?,
        attachCookie: Boolean,
        extraHeaders: Map<String, String> = emptyMap(),
        timeoutMs: Int = TIMEOUT_MS,
        followRedirects: Boolean = true,
    ): ByteArray {
        val connection = open(url, timeoutMs)
        try {
            connection.requestMethod = method
            connection.instanceFollowRedirects = followRedirects
            connection.setRequestProperty("Referer", REFERER)
            if (userAgent != null) connection.setRequestProperty("User-Agent", userAgent)
            if (attachCookie) {
                sessionCookieHeader()?.let { connection.setRequestProperty("Cookie", it) }
            }
            for ((key, value) in extraHeaders) connection.setRequestProperty(key, value)
            if (body != null) {
                connection.doOutput = true
                if (contentType != null) connection.setRequestProperty("Content-Type", contentType)
                connection.setFixedLengthStreamingMode(body.size)
                connection.outputStream.use { it.write(body) }
            }
            val code = connection.responseCode
            if (code !in 200..299) {
                // Path only in the log: the query can carry ids, and
                // the cookie must never reach it.
                RunLog.warn(
                    "qishui",
                    "汽水请求返回 HTTP $code（${url.substringBefore('?')}）",
                )
                throw SodaException("汽水音乐接口返回异常（HTTP $code），请稍后重试")
            }
            val data = connection.inputStream.use { it.readBytes() }
            if (data.isEmpty()) {
                // Empty body is Luna's signing/login gate (iOS
                // emptyResponse), on search and elsewhere alike.
                RunLog.warn(
                    "qishui",
                    "汽水请求返回空数据（${url.substringBefore('?')}，" +
                        "带登录态=$attachCookie）",
                )
                throw SodaException(
                    "汽水音乐接口未返回数据，可能需要签名或登录态已失效，" +
                        "请重新扫码登录汽水音乐后重试",
                )
            }
            return data
        } catch (e: IOException) {
            RunLog.warn(
                "qishui",
                "汽水请求失败（${url.substringBefore('?')}）",
                e,
            )
            throw SodaException("汽水音乐请求失败，请检查网络后重试")
        } finally {
            connection.disconnect()
        }
    }

    /** Downloads binary content (encrypted audio); longer timeout, no cookie. */
    fun download(url: String, userAgent: String?): ByteArray {
        val connection = open(url, 60_000)
        try {
            connection.requestMethod = "GET"
            connection.setRequestProperty("Referer", REFERER)
            connection.setRequestProperty("User-Agent", userAgent ?: WEB_USER_AGENT)
            val code = connection.responseCode
            if (code !in 200..299) throw SodaException("汽水音乐接口返回异常（HTTP $code）")
            return connection.inputStream.use { it.readBytes() }
        } catch (e: IOException) {
            throw SodaException("汽水音乐请求失败，请检查网络后重试")
        } finally {
            connection.disconnect()
        }
    }

    private fun open(url: String, timeoutMs: Int): HttpURLConnection {
        val connection = URL(url).openConnection() as HttpURLConnection
        connection.connectTimeout = timeoutMs
        connection.readTimeout = timeoutMs
        connection.useCaches = false
        return connection
    }

    /**
     * Registered PC device identity (desktop device_register), persisted
     * across logins. Needed before the QR login page and for PC-identity
     * query params. Blocking; call off the main thread.
     */
    fun pcDevice(forceNew: Boolean = false): SodaSessionStore.PcDevice {
        if (forceNew) {
            // Explicit 2046 retry only: drop the persisted identity
            // first so a failed re-register cannot resurrect a
            // challenge-bound device_id on the next attempt.
            store.clearPcDevice()
        } else {
            store.storedPcDevice()?.let { return it }
        }
        val query = listOf(
            "aid" to "386088",
            "channel" to "official",
            "os" to "Windows",
            "os_version" to "Windows 10: 10.0",
            "device_platform" to "PC",
            "app_version" to PC_CLIENT_VERSION,
        )
        val header = JSONObject()
            .put("aid", 386088)
            .put("channel", "official")
            .put("os", "Windows")
            .put("os_version", "Windows 10: 10.0")
            .put("device_platform", "PC")
            .put("app_version", PC_CLIENT_VERSION)
            .put("device_id", "")
            .put("install_id", "")
            .put("sdk_version", "1.0")
            .put("sdk_version_code", 1)
            .put("mc", "00:00:00:00:00:00")
            .put("package", "com.soda.music")
            .put("language", "zh-CN")
            .put("device_model", "no detected")
            .put("time_zone", "Asia/Shanghai")
            .put("tz_name", "Asia/Shanghai")
            .put("tz_offset", 0)
            .put("resolution", "no detected")
            .put("app_region", "cn")
            .put("app_language", "zh-CN")
            .put("display_name", "汽水音乐")
            .put("pc_uuid", UUID.randomUUID().toString())
            .put("pc_serial", "")
        val payload = JSONObject()
            .put("header", header)
            .put("gen_time", System.currentTimeMillis())
            .put("magic_tag", "ss_app_log")
        val url = buildUrl("$API_BASE/service/2/desktop/device_register/", query)
        val data = request(
            url, method = "POST",
            body = payload.toString().toByteArray(Charsets.UTF_8),
            contentType = "application/json",
            userAgent = "LunaPC/$PC_CLIENT_VERSION(official)",
            attachCookie = false, timeoutMs = 15_000,
        )
        val device = parsePcDevice(data) ?: throw SodaException("汽水音乐接口返回异常")
        store.savePcDevice(device)
        return device
    }

    private fun parsePcDevice(data: ByteArray): SodaSessionStore.PcDevice? {
        val root = try {
            JSONObject(String(data, Charsets.UTF_8))
        } catch (_: Exception) {
            return null
        }
        fun text(key: String): String? {
            val value = root.opt(key) ?: return null
            val text = value.toString()
            return text.ifEmpty { null }
        }
        val id = text("device_id_str") ?: text("device_id") ?: return null
        val install = text("install_id_str") ?: text("install_id") ?: return null
        if (!id.all { it.isDigit() } || !install.all { it.isDigit() }) return null
        return SodaSessionStore.PcDevice(id, install)
    }

    /**
     * Rotates the stored session against the Luna web client and merges
     * refreshed cookies back into the active slot. Best-effort, silent.
     */
    fun refreshSession() {
        val cookie = store.activeCookie() ?: return
        val connection = try {
            open("https://www.qishui.com/", TIMEOUT_MS)
        } catch (_: Exception) {
            return
        }
        try {
            connection.requestMethod = "GET"
            connection.setRequestProperty("Cookie", cookie)
            connection.setRequestProperty("User-Agent", WEB_USER_AGENT)
            connection.responseCode // triggers the request
            val refreshed = LinkedHashMap<String, String>()
            for ((key, values) in connection.headerFields) {
                if (key == null || !key.equals("Set-Cookie", ignoreCase = true)) continue
                for (value in values) {
                    val first = value.substringBefore(';')
                    val eq = first.indexOf('=')
                    if (eq <= 0) continue
                    val name = first.substring(0, eq).trim()
                    val fieldValue = first.substring(eq + 1).trim()
                    if (name.isNotEmpty() && fieldValue.isNotEmpty()) {
                        refreshed[name] = fieldValue
                    }
                }
            }
            if (refreshed.isNotEmpty()) store.mergeRefreshedCookieFields(refreshed)
        } catch (_: Exception) {
            // Refresh is best-effort; the stored session may still work.
        } finally {
            connection.disconnect()
        }
    }
}
