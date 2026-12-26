package dev.yuxinqiao.kumone.data.plugins

import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.spec.X509EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

/**
 * The only network/crypto surface a plugin script can reach, mirroring the
 * iOS `PluginRuntime` sandbox rules:
 *
 * - HTTPS only (initial URL and every redirect hop; plain `http://`
 *   endpoints embedded in some lx scripts are refused, same as iOS).
 * - `Cookie` / `Authorization` request headers are stripped, and no cookie
 *   jar is kept: scripts can never see or send account credentials.
 * - 10 s timeouts, 2 MB response cap.
 * - No file, keychain, or account objects exist on the JS side at all.
 *
 * Everything crosses the JS boundary as JSON strings, so the QuickJS
 * binding only ever maps `String` values.
 */
internal object PluginHostFetch {

    private const val FETCH_TIMEOUT_MS = 10_000
    private const val MAX_FETCH_BYTES = 2 * 1024 * 1024
    private const val MAX_REDIRECTS = 5

    /**
     * Runs one host fetch. [optionsJson] is the lx/kite options object
     * (`{method, headers, body, form}`) serialised by the JS prelude.
     *
     * Returns a JSON string: `{statusCode, headers, body}` on success
     * (body is the raw text; the prelude JSON-parses it for lx callers,
     * matching iOS), or `{error: "…"}` on failure. Never throws except on
     * coroutine cancellation, so the JS side does not depend on how the
     * binding maps Kotlin exceptions to promise rejections.
     */
    suspend fun fetch(urlString: String, optionsJson: String): String {
        return try {
            withContext(Dispatchers.IO) { fetchBlocking(urlString, optionsJson) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            errorJson(e.message ?: "fetch failed")
        }
    }

    private fun fetchBlocking(urlString: String, optionsJson: String): String {
        var url = parseHttpsUrl(urlString)
            ?: return errorJson("Only https URLs are allowed")
        val options = runCatching { JSONObject(optionsJson) }.getOrDefault(JSONObject())
        val method = options.optString("method").uppercase().ifEmpty { "GET" }
        val headers = options.optJSONObject("headers")
        val bodyText: String? = when {
            options.has("body") && !options.isNull("body") -> options.optString("body")
            options.optJSONObject("form") != null -> formEncoded(options.optJSONObject("form")!!)
            else -> null
        }

        var redirectCount = 0
        while (true) {
            val connection = (url.openConnection() as HttpURLConnection).apply {
                connectTimeout = FETCH_TIMEOUT_MS
                readTimeout = FETCH_TIMEOUT_MS
                instanceFollowRedirects = false
                requestMethod = if (redirectCount == 0) method else "GET"
                useCaches = false
            }
            try {
                if (headers != null) {
                    val keys = headers.keys()
                    while (keys.hasNext()) {
                        val key = keys.next()
                        val lower = key.lowercase()
                        // Never forward credential-shaped headers from a script.
                        if (lower == "cookie" || lower == "authorization") continue
                        connection.setRequestProperty(key, headers.optString(key))
                    }
                }
                if (bodyText != null && redirectCount == 0 &&
                    method != "GET" && method != "HEAD"
                ) {
                    if (options.optJSONObject("form") != null &&
                        connection.getRequestProperty("Content-Type") == null
                    ) {
                        connection.setRequestProperty(
                            "Content-Type", "application/x-www-form-urlencoded",
                        )
                    }
                    val bytes = bodyText.toByteArray(Charsets.UTF_8)
                    connection.doOutput = true
                    connection.setFixedLengthStreamingMode(bytes.size)
                    connection.outputStream.use { it.write(bytes) }
                }

                val status = connection.responseCode
                if (status in 300..399) {
                    val location = connection.getHeaderField("Location")
                    if (location.isNullOrEmpty() || redirectCount >= MAX_REDIRECTS) {
                        return errorJson("Too many redirects")
                    }
                    // Redirect hops must stay on https, like iOS URLSession
                    // would enforce through the final-response scheme check.
                    url = parseHttpsUrl(URL(url, location).toString())
                        ?: return errorJson("Only https URLs are allowed")
                    redirectCount++
                    continue
                }

                val stream = if (status >= 400) connection.errorStream
                else connection.inputStream
                val bodyBytes = stream?.use { input ->
                    val buffer = ByteArrayOutputStream()
                    val chunk = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(chunk)
                        if (read < 0) break
                        buffer.write(chunk, 0, read)
                        if (buffer.size() > MAX_FETCH_BYTES) {
                            return errorJson("Response too large")
                        }
                    }
                    buffer.toByteArray()
                } ?: ByteArray(0)

                val responseHeaders = JSONObject()
                for ((key, values) in connection.headerFields) {
                    if (key == null) continue
                    responseHeaders.put(key, values.joinToString(", "))
                }
                return JSONObject()
                    .put("statusCode", status)
                    .put("headers", responseHeaders)
                    .put("body", String(bodyBytes, Charsets.UTF_8))
                    .toString()
            } finally {
                connection.disconnect()
            }
        }
    }

    private fun parseHttpsUrl(raw: String): URL? {
        val url = runCatching { URL(raw) }.getOrNull() ?: return null
        if (!url.protocol.equals("https", ignoreCase = true)) return null
        if (url.host.isNullOrEmpty()) return null
        return url
    }

    private fun formEncoded(fields: JSONObject): String {
        val parts = mutableListOf<String>()
        val keys = fields.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            parts += URLEncoder.encode(key, "UTF-8") + "=" +
                URLEncoder.encode(fields.optString(key), "UTF-8")
        }
        return parts.joinToString("&")
    }

    private fun errorJson(message: String): String =
        JSONObject().put("error", message).toString()
}

/**
 * `lx.utils.crypto` host side. iOS implements `md5` and throws for
 * `aesEncrypt` / `rsaEncrypt`; Android implements all three because
 * bundled scripts (星澜) call `aesEncrypt` — lx-music's own convention is
 * AES-128 ECB/CBC with PKCS padding and RSA PKCS#1 v1.5 public-key
 * encryption, both available in `javax.crypto` with no new dependency.
 *
 * The JS prelude passes byte arrays as JSON number arrays and expects the
 * same back, or `{error: "…"}`.
 */
internal object PluginHostCrypto {

    fun md5(text: String): String =
        MessageDigest.getInstance("MD5")
            .digest(text.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }

    /**
     * @param payloadJson `{data:[bytes], mode:"ecb"|"cbc", key:[bytes], iv:[bytes]?}`
     * @return JSON `{data:[bytes]}` or `{error:"…"}`
     */
    fun aesEncrypt(payloadJson: String): String = runCatching {
        val payload = JSONObject(payloadJson)
        val data = payload.optJSONArray("data").toByteArray()
        val key = payload.optJSONArray("key").toByteArray()
        val mode = payload.optString("mode").lowercase().ifEmpty { "ecb" }
        val transformation = when (mode) {
            "cbc" -> "AES/CBC/PKCS5Padding"
            else -> "AES/ECB/PKCS5Padding"
        }
        val cipher = Cipher.getInstance(transformation)
        val keySpec = SecretKeySpec(key, "AES")
        if (mode == "cbc") {
            val iv = payload.optJSONArray("iv").toByteArray()
            cipher.init(Cipher.ENCRYPT_MODE, keySpec, IvParameterSpec(iv))
        } else {
            cipher.init(Cipher.ENCRYPT_MODE, keySpec)
        }
        bytesJson(cipher.doFinal(data))
    }.getOrElse { errorJson(it.message ?: "aesEncrypt failed") }

    /**
     * @param payloadJson `{data:[bytes], key:"<base64 DER or PEM public key>"}`
     * @return JSON `{data:[bytes]}` or `{error:"…"}`
     */
    fun rsaEncrypt(payloadJson: String): String = runCatching {
        val payload = JSONObject(payloadJson)
        val data = payload.optJSONArray("data").toByteArray()
        val keyText = payload.optString("key")
            .replace("-----BEGIN PUBLIC KEY-----", "")
            .replace("-----END PUBLIC KEY-----", "")
            .replace("\\s".toRegex(), "")
        val keyBytes = android.util.Base64.decode(keyText, android.util.Base64.DEFAULT)
        val publicKey = KeyFactory.getInstance("RSA")
            .generatePublic(X509EncodedKeySpec(keyBytes))
        val cipher = Cipher.getInstance("RSA/ECB/PKCS1Padding")
        cipher.init(Cipher.ENCRYPT_MODE, publicKey)
        bytesJson(cipher.doFinal(data))
    }.getOrElse { errorJson(it.message ?: "rsaEncrypt failed") }

    private fun org.json.JSONArray?.toByteArray(): ByteArray {
        if (this == null) return ByteArray(0)
        return ByteArray(length()) { i -> (optInt(i) and 0xff).toByte() }
    }

    private fun bytesJson(bytes: ByteArray): String {
        val array = org.json.JSONArray()
        for (byte in bytes) array.put(byte.toInt() and 0xff)
        return JSONObject().put("data", array).toString()
    }

    private fun errorJson(message: String): String =
        JSONObject().put("error", message).toString()
}
