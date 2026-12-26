package dev.yuxinqiao.kumone.data.netease

import android.content.Context
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.Track
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Direct weapi/eapi transport for the NetEase endpoints the Rust UniFFI core
 * does not expose yet (personal FM, comments, play records, daily-dislike,
 * weblog scrobble). Wire shape mirrors iOS `NeteaseClient.swift` exactly:
 * same hosts, headers, cookie extras, csrf handling and eapi header block.
 *
 * Cookies are shared with the Rust core: [SharedPrefsNeteaseCookieStore]
 * reads/writes the same `netease-session` SharedPreferences map that
 * `NeteaseRepository`'s private SessionStore uses, so QR login done through
 * Rust is visible here and Set-Cookie absorbed here is visible to Rust.
 * Coordinator may inject a different [NeteaseCookieStore] once account
 * slots own per-account cookie jars.
 */

class NeteaseApiException(
    val code: Int,
    message: String?,
) : Exception(message ?: "网易云接口错误 ($code)") {
    val needLogin: Boolean get() = code == 301
}

interface NeteaseCookieStore {
    fun snapshot(): Map<String, String>
    fun replace(values: Map<String, String>)
}

/** Same prefs file / key shape as NeteaseRepository.SessionStore. */
class SharedPrefsNeteaseCookieStore(context: Context) : NeteaseCookieStore {
    private val preferences = context.applicationContext
        .getSharedPreferences("netease-session", Context.MODE_PRIVATE)

    override fun snapshot(): Map<String, String> = preferences.all.mapNotNull { (key, value) ->
        (value as? String)?.let { key to it }
    }.toMap()

    override fun replace(values: Map<String, String>) {
        preferences.edit().clear().apply {
            values.forEach { (key, value) -> putString(key, value) }
        }.apply()
    }
}

class NeteaseWebClient(
    private val cookies: NeteaseCookieStore,
) {
    constructor(context: Context) : this(SharedPrefsNeteaseCookieStore(context))

    val isLoggedIn: Boolean get() = !cookies.snapshot()["MUSIC_U"].isNullOrBlank()

    /**
     * POST to `https://music.163.com/weapi<path>` with weapi encryption.
     * [payload] values must be JSON-representable (String/Number/Boolean/
     * JSONObject/JSONArray). Returns the decoded body; throws
     * [NeteaseApiException] on a non-200 business code (301 = 需要登录),
     * mirroring iOS `NeteaseClient.decoded`.
     */
    suspend fun weapi(
        path: String,
        payload: Map<String, Any?> = emptyMap(),
        cookieOverrides: Map<String, String> = emptyMap(),
    ): JSONObject = withContext(Dispatchers.IO) {
        val jar = cookies.snapshot()
        val csrf = cookieOverrides["__csrf"] ?: jar["__csrf"]
        val body = JSONObject()
        payload.forEach { (key, value) -> body.put(key, value ?: JSONObject.NULL) }
        body.put("csrf_token", csrf ?: "")
        val form = NeteaseCrypto.weapi(body.toString().toByteArray(Charsets.UTF_8))

        var fullPath = path
        if (!csrf.isNullOrEmpty()) {
            fullPath += (if (fullPath.contains("?")) "&" else "?") +
                "csrf_token=" + URLEncoder.encode(csrf, "UTF-8")
        }
        val text = post(
            url = "https://music.163.com/weapi$fullPath",
            form = form,
            cookieHeader = cookieHeader(jar, cookieOverrides),
        )
        decodeChecked(text)
    }

    /**
     * POST to `https://interface.music.163.com/eapi<path>` with eapi
     * encryption. The digest is computed over the corresponding `/api<path>`.
     */
    suspend fun eapi(
        path: String,
        payload: Map<String, Any?> = emptyMap(),
        cookieOverrides: Map<String, String> = emptyMap(),
    ): JSONObject = withContext(Dispatchers.IO) {
        val jar = cookies.snapshot()
        val header = JSONObject()
            .put("os", "pc")
            .put("appver", "3.1.17")
            .put("osver", "Version 14.0 (Build 23A344)")
            .put("deviceId", "Kite")
            .put("requestId", (20_000_000..30_000_000).random().toString())
            .put("clientSign", "")
            .put("versioncode", "140")
            .put("buildver", (System.currentTimeMillis() / 1000L).toString())
            .put("resolution", "1920x1080")
            .put("channel", "")
        jar["MUSIC_U"]?.let { header.put("MUSIC_U", it) }
        jar["__csrf"]?.let { header.put("__csrf", it) }

        val body = JSONObject()
        payload.forEach { (key, value) -> body.put(key, value ?: JSONObject.NULL) }
        body.put("header", header)
        val form = NeteaseCrypto.eapi(
            apiPath = "/api$path",
            payload = body.toString().toByteArray(Charsets.UTF_8),
        )
        val text = post(
            url = "https://interface.music.163.com/eapi$path",
            form = form,
            cookieHeader = cookieHeader(jar, cookieOverrides),
        )
        decodeChecked(text)
    }

    private fun cookieHeader(
        jar: Map<String, String>,
        overrides: Map<String, String>,
    ): String {
        val all = LinkedHashMap<String, String>()
        all.putAll(jar)
        // iOS sends os/appver as cookie extras on every request; explicit
        // overrides (e.g. os=osx for weblog) win over both.
        if ("os" !in overrides) all["os"] = "pc"
        if ("appver" !in overrides) all["appver"] = "3.1.17"
        all.putAll(overrides)
        return all.entries.joinToString("; ") { (key, value) -> "$key=$value" }
    }

    private fun post(url: String, form: Map<String, String>, cookieHeader: String): String {
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 15_000
            readTimeout = 20_000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", USER_AGENT)
            setRequestProperty("Referer", "https://music.163.com")
            setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
            setRequestProperty("Cookie", cookieHeader)
            doOutput = true
        }
        return try {
            val encoded = form.entries.joinToString("&") { (key, value) ->
                "$key=" + URLEncoder.encode(value, "UTF-8")
            }
            connection.outputStream.use { it.write(encoded.toByteArray(Charsets.UTF_8)) }
            val status = connection.responseCode
            absorbCookies(connection)
            val stream = if (status in 200..399) connection.inputStream else connection.errorStream
            val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (status !in 200..399) {
                throw NeteaseApiException(status, "网络错误 ($status)")
            }
            text
        } finally {
            connection.disconnect()
        }
    }

    /** Merge Set-Cookie pairs back into the shared jar (first `name=value`
     *  segment of each header; attributes are not stored, same as iOS). */
    private fun absorbCookies(connection: HttpURLConnection) {
        val raw = connection.headerFields
            .filterKeys { key -> key?.equals("Set-Cookie", ignoreCase = true) == true }
            .values.flatten().filter { it.isNotBlank() }
        if (raw.isEmpty()) return
        val jar = cookies.snapshot().toMutableMap()
        var changed = false
        raw.forEach { header ->
            val pair = header.substringBefore(";").trim()
            val eq = pair.indexOf('=')
            if (eq > 0) {
                val name = pair.substring(0, eq).trim()
                val value = pair.substring(eq + 1).trim()
                if (name.isNotEmpty() && jar[name] != value) {
                    jar[name] = value
                    changed = true
                }
            }
        }
        if (changed) cookies.replace(jar)
    }

    private fun decodeChecked(text: String): JSONObject {
        val obj = runCatching { JSONObject(text) }.getOrElse {
            throw NeteaseApiException(-1, "数据加载失败，请稍后重试")
        }
        val code = obj.optInt("code", 200)
        if (code != 200) {
            val message = obj.optString("message").takeIf { it.isNotBlank() }
                ?: obj.optString("msg").takeIf { it.isNotBlank() }
                ?: if (code == 301) "需要登录" else null
            throw NeteaseApiException(code, message)
        }
        return obj
    }

    private companion object {
        const val USER_AGENT =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36"
    }
}

/**
 * Tolerant NetEase track decoding, mirroring iOS `Track.init(from:)`:
 * accepts both the v3 shape (`ar`/`al`/`dt`) and the legacy shape
 * (`artists`/`album`/`duration`). Grey flag: fee==1 (VIP) or an embedded
 * privilege with pl==0 marks the track grey so the player walks the
 * audio-source order instead of playing a preview (iOS rule).
 */
object NeteaseTrackJson {
    fun parse(obj: JSONObject): Track? {
        val id = obj.optLong("id", 0L)
        if (id <= 0L) return null
        val artistsArray = obj.optJSONArray("ar") ?: obj.optJSONArray("artists")
        val artists = buildList {
            if (artistsArray != null) {
                for (i in 0 until artistsArray.length()) {
                    val name = artistsArray.optJSONObject(i)?.optString("name").orEmpty()
                    if (name.isNotBlank()) add(name)
                }
            }
        }
        val albumObj = obj.optJSONObject("al") ?: obj.optJSONObject("album")
        val alias = obj.optJSONArray("alia") ?: obj.optJSONArray("alias")
        val trans = obj.optJSONArray("tns")
        val subtitle = trans?.optString(0)?.takeIf { it.isNotBlank() }
            ?: alias?.optString(0)?.takeIf { it.isNotBlank() }
        val fee = obj.optInt("fee", 0)
        val privilege = obj.optJSONObject("privilege")
        val pl = privilege?.optInt("pl", -1) ?: -1
        val grey = (privilege != null && pl == 0) || fee == 1 || fee == 4 ||
            obj.has("noCopyrightRcmd") && !obj.isNull("noCopyrightRcmd")
        return Track(
            id = id.toString(),
            platform = MusicPlatform.NETEASE,
            title = obj.optString("name"),
            artists = artists.joinToString(" / "),
            album = albumObj?.optString("name").orEmpty(),
            coverUrl = albumObj?.optString("picUrl")?.takeIf { it.isNotBlank() },
            durationMs = when {
                obj.has("dt") -> obj.optLong("dt")
                else -> obj.optLong("duration")
            },
            subtitle = subtitle,
            grey = grey,
            vip = fee == 1,
        )
    }

    fun parseArray(array: JSONArray?): List<Track> {
        if (array == null) return emptyList()
        return buildList {
            for (i in 0 until array.length()) {
                array.optJSONObject(i)?.let { parse(it) }?.let(::add)
            }
        }
    }
}

/** Simple Android-side Track <-> JSON codec shared by the local stores in
 *  this package (same field names as LocalStore's private codec). */
internal object TrackJson {
    fun encode(track: Track): JSONObject = JSONObject()
        .put("id", track.id)
        .put("platform", track.platform.name)
        .put("title", track.title)
        .put("artists", track.artists)
        .put("album", track.album)
        .put("coverUrl", track.coverUrl ?: "")
        .put("durationMs", track.durationMs)
        .put("subtitle", track.subtitle ?: "")
        .put("grey", track.grey)
        .put("vip", track.vip)

    fun decode(obj: JSONObject): Track? = runCatching {
        Track(
            id = obj.getString("id"),
            platform = MusicPlatform.valueOf(obj.getString("platform")),
            title = obj.optString("title"),
            artists = obj.optString("artists"),
            album = obj.optString("album"),
            coverUrl = obj.optString("coverUrl").takeIf { it.isNotBlank() },
            durationMs = obj.optLong("durationMs"),
            subtitle = obj.optString("subtitle").takeIf { it.isNotBlank() },
            grey = obj.optBoolean("grey"),
            vip = obj.optBoolean("vip"),
        )
    }.getOrNull()

    fun encodeList(tracks: List<Track>): JSONArray =
        JSONArray().also { array -> tracks.forEach { array.put(encode(it)) } }

    fun decodeList(array: JSONArray?): List<Track> {
        if (array == null) return emptyList()
        return buildList {
            for (i in 0 until array.length()) {
                array.optJSONObject(i)?.let { decode(it) }?.let(::add)
            }
        }
    }
}
