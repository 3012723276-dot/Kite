package dev.yuxinqiao.kumone.data.qq

import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Transport + protocol helpers for the QQ data layer. JDK/Android
 * standard library only (HttpURLConnection / org.json / javax.crypto),
 * mirroring the iOS QQMusicClient / QQQRLoginClient wire shapes.
 *
 * Redirects are followed manually so Set-Cookie headers from every
 * hop are harvested (check_sig plants uin/p_skey mid-chain, invisible
 * in the final response — same reason iOS has CookieHarvester).
 * Cookie values never enter logs.
 */
internal object QQHttp {

    const val WEB_UA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"
    const val DESKTOP_UA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/120.0 Safari/537.36"
    const val REFERER = "https://y.qq.com/"

    class Response(
        val status: Int,
        val body: ByteArray,
        val finalUrl: String,
        /** Set-Cookie fields harvested across all redirect hops (name → value). */
        val cookies: Map<String, String>,
        val location: String?,
    ) {
        val text: String get() = String(body, Charsets.UTF_8)
    }

    /**
     * One request. [cookieJar] is read for the Cookie header and
     * updated in place with harvested Set-Cookie values (non-empty
     * wins). [followRedirects] false stops at the first 3xx (the
     * check_sig / authorize steps read cookies + Location there).
     */
    fun request(
        method: String,
        url: String,
        headers: Map<String, String> = emptyMap(),
        body: ByteArray? = null,
        cookieJar: MutableMap<String, String>? = null,
        explicitCookie: String? = null,
        followRedirects: Boolean = true,
        timeoutMs: Int = 10_000,
    ): Response {
        var currentUrl = url
        var currentMethod = method
        var currentBody = body
        val harvested = LinkedHashMap<String, String>()
        var hops = 0
        while (true) {
            val conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                requestMethod = currentMethod
                instanceFollowRedirects = false
                connectTimeout = timeoutMs
                readTimeout = timeoutMs
                setRequestProperty("User-Agent", WEB_UA)
                setRequestProperty("Referer", REFERER)
                for ((k, v) in headers) setRequestProperty(k, v)
                val hasExplicitHeader =
                    headers.keys.any { it.equals("Cookie", ignoreCase = true) }
                val cookieHeader = explicitCookie ?: if (hasExplicitHeader) {
                    null
                } else {
                    cookieJar?.takeIf { it.isNotEmpty() }
                        ?.entries?.joinToString("; ") { "${it.key}=${it.value}" }
                }
                if (!cookieHeader.isNullOrEmpty()) {
                    setRequestProperty("Cookie", cookieHeader)
                }
                if (currentBody != null) {
                    doOutput = true
                    setRequestProperty("Content-Length", currentBody.size.toString())
                }
            }
            try {
                if (currentBody != null) {
                    conn.outputStream.use { it.write(currentBody) }
                }
                val status = conn.responseCode
                // Harvest Set-Cookie from this hop (headerFields keeps
                // them as separate list entries, unlike iOS merging).
                for ((name, values) in conn.headerFields) {
                    if (name == null || !name.equals("Set-Cookie", ignoreCase = true)) continue
                    for (raw in values) {
                        val pair = raw.substringBefore(';').trim()
                        val eq = pair.indexOf('=')
                        if (eq <= 0) continue
                        val cName = pair.substring(0, eq).trim()
                        val cValue = pair.substring(eq + 1).trim()
                        if (cName.isNotEmpty() && cValue.isNotEmpty()) {
                            harvested[cName] = cValue
                            cookieJar?.put(cName, cValue)
                        }
                    }
                }
                val location = conn.getHeaderField("Location")
                val isRedirect = status in 301..308 && location != null
                if (isRedirect && followRedirects && hops < 10) {
                    val next = URL(URL(currentUrl), location).toString()
                    // 303 always becomes GET; 301/302 POST→GET in practice.
                    if (status == 303 || ((status == 301 || status == 302) && currentMethod == "POST")) {
                        currentMethod = "GET"
                        currentBody = null
                    }
                    currentUrl = next
                    hops++
                    continue
                }
                val stream = if (status in 200..399) conn.inputStream else conn.errorStream
                val bytes = stream?.use { input ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(16 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                    }
                    out.toByteArray()
                } ?: ByteArray(0)
                return Response(status, bytes, currentUrl, harvested, location)
            } finally {
                conn.disconnect()
            }
        }
    }

    /** GET expecting 2xx, QQ cookie attached by caller via [explicitCookie]. */
    fun getBytes(url: String, explicitCookie: String? = null): ByteArray {
        val resp = request("GET", url, explicitCookie = explicitCookie)
        if (resp.status !in 200..299) throw QQException.HttpStatus(resp.status)
        return resp.body
    }

    fun postJson(url: String, json: JSONObject, explicitCookie: String? = null): ByteArray {
        val resp = request(
            "POST", url,
            headers = mapOf("Content-Type" to "application/json"),
            body = json.toString().toByteArray(Charsets.UTF_8),
            explicitCookie = explicitCookie,
        )
        if (resp.status !in 200..299) throw QQException.HttpStatus(resp.status)
        return resp.body
    }

    // ---- URL / form encoding ----

    fun queryUrl(base: String, params: List<Pair<String, String>>): String {
        if (params.isEmpty()) return base
        val qs = params.joinToString("&") { (k, v) -> "${encode(k)}=${encode(v)}" }
        return if (base.contains('?')) "$base&$qs" else "$base?$qs"
    }

    fun encode(value: String): String =
        URLEncoder.encode(value, "UTF-8").replace("+", "%20")

    fun formEncode(value: String): String {
        // iOS formEncode: alphanumerics + -._~ unescaped.
        val sb = StringBuilder()
        for (b in value.toByteArray(Charsets.UTF_8)) {
            val c = b.toInt().toChar()
            if (c.isLetterOrDigit() || c in "-._~") sb.append(c)
            else sb.append(String.format("%%%02X", b.toInt() and 0xFF))
        }
        return sb.toString()
    }

    fun queryValue(url: String, name: String): String? {
        val query = url.substringAfter('?', "").substringBefore('#')
        for (part in query.split('&')) {
            val eq = part.indexOf('=')
            if (eq > 0 && part.substring(0, eq) == name) {
                val v = java.net.URLDecoder.decode(part.substring(eq + 1), "UTF-8")
                return v.ifEmpty { null }
            }
        }
        return null
    }

    // ---- Cookie header helpers ----

    fun cookieFields(header: String?): Map<String, String> {
        if (header.isNullOrEmpty()) return emptyMap()
        val fields = LinkedHashMap<String, String>()
        for (part in header.split(';')) {
            val eq = part.indexOf('=')
            if (eq <= 0) continue
            val name = part.substring(0, eq).trim()
            val value = part.substring(eq + 1).trim()
            if (name.isNotEmpty() && value.isNotEmpty()) fields[name] = value
        }
        return fields
    }

    fun cookieHeader(fields: Map<String, String>): String =
        fields.keys.sorted().joinToString("; ") { "$it=${fields[it]}" }

    /** iOS PlatformAccountStore.isPlausibleQQCookie. */
    fun isPlausibleQQCookie(header: String): Boolean {
        val fields = cookieFields(header)
        if (fields["uin"] == null) return false
        return fields["qm_keyst"] != null || fields["qqmusic_key"] != null ||
            fields["p_skey"] != null
    }

    /** Digits-only uin from a cookie header ("o12345" → "12345"), or null. */
    fun parseUin(header: String?): String? {
        val fields = cookieFields(header)
        for (key in listOf("uin", "qqmusic_uin", "p_uin", "pt2gguin")) {
            val raw = fields[key] ?: continue
            val digits = raw.filter { it.isDigit() }
            if (digits.isNotEmpty() && digits.trimStart('0').isNotEmpty()) {
                return digits.trimStart('0')
            }
        }
        return null
    }

    // ---- QQ hashes (ptlogin hash33 / g_tk, 32-bit wrapping) ----

    fun ptqrToken(qrsig: String): Int {
        var hash = 0
        for (b in qrsig.toByteArray(Charsets.UTF_8)) {
            hash += (hash shl 5) + (b.toInt() and 0xFF)
        }
        return hash and 0x7FFF_FFFF
    }

    fun gTK(key: String): Int {
        var hash = 5381
        for (b in key.toByteArray(Charsets.UTF_8)) {
            hash += (hash shl 5) + (b.toInt() and 0xFF)
        }
        return hash and 0x7FFF_FFFF
    }

    // ---- ag-1 encrypted search channel (musics.fcg) ----
    // Constants are the public web player's, same shapes as iOS
    // QQMusicClient.ag1Sign / ag1Encrypt / ag1Decrypt.

    fun ag1Sign(plain: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-1").digest(plain)
        val hex = digest.joinToString("") { String.format("%02X", it) }
        fun pick(indices: IntArray): String =
            indices.filter { it < hex.length }.map { hex[it] }.joinToString("")
        val part1 = pick(intArrayOf(23, 14, 6, 36, 16, 40, 7, 19))
        val part2 = pick(intArrayOf(16, 1, 32, 12, 19, 27, 8, 5))
        val mask = intArrayOf(
            89, 39, 179, 150, 218, 82, 58, 252, 177,
            52, 186, 123, 120, 64, 242, 133, 143,
            161, 121, 179,
        )
        val xored = ByteArray(digest.size) { i ->
            (digest[i].toInt() xor mask[i % mask.size]).toByte()
        }
        val b64 = Base64.getEncoder().encodeToString(xored)
            .filter { it != '/' && it != '+' && it != '=' }
        return ("zzc" + part1 + b64 + part2).lowercase()
    }

    fun ag1Encrypt(plain: ByteArray): ByteArray {
        val key = byteArrayOf(
            0xbd.toByte(), 0x30, 0x5f, 0x10, 0xd0.toByte(), 0xff.toByte(), 0x74, 0xb6.toByte(),
            0xef.toByte(), 0x54, 0xda.toByte(), 0xb8.toByte(), 0x35, 0xb5.toByte(), 0xe1.toByte(), 0xcf.toByte(),
        )
        val nonce = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.ENCRYPT_MODE,
            SecretKeySpec(key, "AES"),
            GCMParameterSpec(128, nonce),
        )
        // CryptoKit combined = nonce + ciphertext + tag; Java appends tag.
        val combined = nonce + cipher.doFinal(plain)
        return Base64.getEncoder().encodeToString(combined).toByteArray(Charsets.UTF_8)
    }

    fun ag1Decrypt(data: ByteArray): ByteArray {
        val key = intArrayOf(
            122, 63, 140, 29, 94, 155, 47, 10, 108,
            77, 126, 139, 31, 58, 92, 157, 14, 43,
            111, 74, 129,
        )
        return ByteArray(data.size) { i ->
            (data[i].toInt() xor key[i % key.size]).toByte()
        }
    }

    fun isImageData(data: ByteArray): Boolean {
        val png = data.size >= 4 &&
            data[0] == 0x89.toByte() && data[1] == 0x50.toByte() &&
            data[2] == 0x4E.toByte() && data[3] == 0x47.toByte()
        val jpeg = data.size >= 2 && data[0] == 0xFF.toByte() && data[1] == 0xD8.toByte()
        return png || jpeg
    }
}

/** runCatching cannot wrap suspend calls; these are the suspend-safe forms. */
internal suspend inline fun <T> tryOrNull(block: suspend () -> T): T? =
    try {
        block()
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (e: Exception) {
        null
    }

internal suspend inline fun <T> tryResult(block: suspend () -> T): Result<T> =
    try {
        Result.success(block())
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (e: Exception) {
        Result.failure(e)
    }

// ---- Tolerant org.json accessors (iOS dict/array/string/int helpers) ----

/** Some QQ endpoints wrap JSON in a callback despite format=json. */
internal fun parseJsonObject(data: ByteArray): JSONObject {
    var text = String(data, Charsets.UTF_8)
    val open = text.indexOf('{')
    val close = text.lastIndexOf('}')
    if (open >= 0 && close > open) text = text.substring(open, close + 1)
    return try {
        JSONObject(text)
    } catch (e: Exception) {
        throw QQException.BadResponse()
    }
}

internal fun JSONObject?.obj(key: String): JSONObject? =
    this?.optJSONObject(key)

internal fun JSONObject?.arr(key: String): List<JSONObject> {
    val array: JSONArray = this?.optJSONArray(key) ?: return emptyList()
    val out = ArrayList<JSONObject>(array.length())
    for (i in 0 until array.length()) {
        array.optJSONObject(i)?.let { out.add(it) }
    }
    return out
}

internal fun JSONObject?.str(vararg keys: String): String? {
    if (this == null) return null
    for (key in keys) {
        if (!has(key) || isNull(key)) continue
        val value = opt(key)
        when (value) {
            is String -> if (value.isNotEmpty()) return value
            is Number -> return value.toString().removeSuffix(".0")
        }
    }
    return null
}

internal fun JSONObject?.intOrNull(vararg keys: String): Int? {
    if (this == null) return null
    for (key in keys) {
        if (!has(key) || isNull(key)) continue
        when (val value = opt(key)) {
            is Number -> return value.toInt()
            is String -> value.toIntOrNull()?.let { return it }
        }
    }
    return null
}
