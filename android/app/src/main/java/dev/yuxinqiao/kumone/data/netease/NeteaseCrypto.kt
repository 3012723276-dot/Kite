package dev.yuxinqiao.kumone.data.netease

import android.util.Base64
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * NetEase Cloud Music request encryption (weapi / eapi), ported 1:1 from
 * iOS `Sources/Kite/Core/API/NeteaseCrypto.swift` using javax.crypto.
 *
 * The Rust UniFFI core has no request builders for personal FM, comments,
 * play records or weblog scrobble, so those endpoints are called directly
 * from Kotlin with the exact same wire shape iOS uses:
 *
 * - weapi: two rounds of AES-128-CBC over the JSON payload — first with a
 *   preset key, then with a fixed client-chosen secret key whose raw-RSA
 *   ciphertext ([WEAPI_ENC_SEC_KEY]) is precomputed, avoiding BigInt RSA.
 * - eapi: AES-128-ECB over "apiPath + payload + md5 digest", hex output.
 */
object NeteaseCrypto {
    private const val WEAPI_PRESET_KEY = "0CoJUm6Qyw8W8jud"
    private const val WEAPI_IV = "0102030405060708"

    // DO NOT CHANGE LENGTH OR KEY WITHOUT RECOMPUTING encSecKey: this key
    // must stay exactly 16 bytes for AES-128, and WEAPI_ENC_SEC_KEY below is
    // the raw-RSA encryption (reverse the key, pow with exponent 65537 and
    // the NetEase modulus) of this exact key. Same constant pair as iOS.
    private const val WEAPI_SECRET_KEY = "Kite200901272026"
    private const val WEAPI_ENC_SEC_KEY =
        "5fea198f30ecdd9e142c8c8a8cd4363b9e5fc21a56145b1514ec03df16af22fb" +
            "951f691d65d225c9ea6502fd8c0352956aa9d99bda184424096c74991448b981" +
            "0ced9d16a27d9f14fb799a3c03326dad50ad7f6644beb932e23dcfb16ceb5821" +
            "05487a24ab4869336d090685cd27660e208bbeb31a197a37561f40e7adc332ca"
    private const val EAPI_KEY = "e82ckenh8dichen8"

    /** Encrypts a JSON payload for a `/weapi/...` endpoint.
     *  Returns the form body fields (`params`, `encSecKey`). */
    fun weapi(payload: ByteArray): Map<String, String> {
        val first = aes128(payload, WEAPI_PRESET_KEY, WEAPI_IV)
        val firstBase64 = Base64.encode(first, Base64.NO_WRAP)
        val second = aes128(firstBase64, WEAPI_SECRET_KEY, WEAPI_IV)
        return mapOf(
            "params" to Base64.encodeToString(second, Base64.NO_WRAP),
            "encSecKey" to WEAPI_ENC_SEC_KEY,
        )
    }

    /** Encrypts a JSON payload for an `/eapi/...` endpoint.
     *  @param apiPath the internal API path, e.g. "/api/feedback/weblog" */
    fun eapi(apiPath: String, payload: ByteArray): Map<String, String> {
        val text = String(payload, Charsets.UTF_8)
        val message = "nobody${apiPath}use${text}md5forencrypt"
        val digest = MessageDigest.getInstance("MD5")
            .digest(message.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        val data = "$apiPath-36cd479b6b5-$text-36cd479b6b5-$digest"
        val encrypted = aes128(data.toByteArray(Charsets.UTF_8), EAPI_KEY, null)
        return mapOf("params" to encrypted.joinToString("") { "%02X".format(it) })
    }

    /** AES-128 with PKCS5/PKCS7 padding. CBC when [cbcIv] is given, ECB otherwise. */
    private fun aes128(data: ByteArray, key: String, cbcIv: String?): ByteArray {
        val keySpec = SecretKeySpec(key.toByteArray(Charsets.UTF_8), "AES")
        val cipher = if (cbcIv != null) {
            Cipher.getInstance("AES/CBC/PKCS5Padding").apply {
                init(Cipher.ENCRYPT_MODE, keySpec, IvParameterSpec(cbcIv.toByteArray(Charsets.UTF_8)))
            }
        } else {
            Cipher.getInstance("AES/ECB/PKCS5Padding").apply {
                init(Cipher.ENCRYPT_MODE, keySpec)
            }
        }
        return cipher.doFinal(data)
    }
}
