package dev.yuxinqiao.kumone.data.qq

import dev.yuxinqiao.kumone.data.AccountSlot
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.userFacingMessage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.util.UUID

/**
 * QQ Music QR login — Kotlin reimplementation of iOS QQQRLoginClient:
 * 1. ptqrshow returns the QR image + qrsig cookie.
 * 2. ptqrlogin is polled with ptqrtoken = hash33(qrsig); ptuiCB(...)
 *    reports waiting / scanned / expired / success (check_sig jump URL).
 * 3. check_sig plants uin/p_skey, QQ Connect authorize (g_tk-signed
 *    form POST) redirects back with a one-time code, musicu
 *    QQConnectLogin trades it for qm_keyst. If the trade fails but
 *    uin+p_skey are present, that cookie is kept as fallback (iOS).
 * WeChat channel: qrconnect page uuid → lp poll → music.login Login.
 *
 * A successful login upserts into [QQSessionStore] (never evicting
 * other accounts) and emits the saved [AccountSlot]. Cookie values
 * never enter logs. 未真机验证 on Android.
 */
class QQQRLogin(
    private val store: QQSessionStore,
    /** Enrich nickname/avatar/membership after the cookie lands. */
    private val profileFetcher: (suspend () -> QQAccountProfile?)? = null,
) {

    enum class Channel { QQ, WECHAT }

    sealed interface State {
        /** QR image ready to display; [imageUrl] when the image is URL-addressable. */
        data class QrReady(
            val imageBytes: ByteArray,
            val imageUrl: String?,
            val channel: Channel,
        ) : State {
            override fun equals(other: Any?): Boolean =
                other is QrReady && channel == other.channel &&
                    imageUrl == other.imageUrl && imageBytes.contentEquals(other.imageBytes)
            override fun hashCode(): Int =
                31 * channel.hashCode() + imageBytes.contentHashCode()
        }

        data object Waiting : State
        data class Scanned(val nickname: String? = null) : State
        data class Success(val slot: AccountSlot) : State
        data object Expired : State
        data class Failed(val message: String) : State
    }

    class LoginException(message: String) : Exception(message)

    /**
     * Full login flow as a cold Flow: QrReady → Waiting/Scanned →
     * Success(slot) / Expired / Failed. Polls every ~2s until a
     * terminal state; cancelling the collector stops polling.
     */
    fun loginFlow(channel: Channel = Channel.QQ): Flow<State> = flow {
        try {
            when (channel) {
                Channel.QQ -> qqLogin { emit(it) }
                Channel.WECHAT -> weChatLogin { emit(it) }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            emit(State.Failed(userFacingMessage(e, "QQ登录失败，请重试")))
        }
    }

    // ---- QQ channel ----

    internal sealed interface PollResult {
        data object Waiting : PollResult
        data class Scanned(val nickname: String?) : PollResult
        data object Expired : PollResult
        data class Success(val jumpUrl: String, val nickname: String?) : PollResult
        data class Failed(val message: String) : PollResult
    }

    private suspend fun qqLogin(emit: suspend (State) -> Unit) {
        val jar = mutableMapOf<String, String>()
        var loginSig = ""
        // xlogin page seeds pt_login_sig, echoed as login_sig (best-effort).
        withContext(Dispatchers.IO) {
            runCatching {
                val page = QQHttp.queryUrl(
                    "https://xui.ptlogin2.qq.com/cgi-bin/xlogin",
                    listOf(
                        "appid" to APP_ID, "daid" to DAID, "style" to "33",
                        "login_text" to "授权并登录", "hide_title_bar" to "1",
                        "hide_border" to "1", "target" to "self",
                        "s_url" to "https://graph.qq.com/oauth2.0/login_jump",
                        "pt_3rd_aid" to THIRD_PARTY_APP_ID,
                    ),
                )
                QQHttp.request(
                    "GET", page,
                    headers = mapOf("Referer" to PTLOGIN_REFERER, "User-Agent" to QQHttp.DESKTOP_UA),
                    cookieJar = jar,
                )
                loginSig = jar["pt_login_sig"] ?: ""
            }
        }

        val qrUrl = QQHttp.queryUrl(
            "https://ssl.ptlogin2.qq.com/ptqrshow",
            listOf(
                "appid" to APP_ID, "e" to "2", "l" to "M", "s" to "3",
                "d" to "72", "v" to "4", "t" to Math.random().toString(),
                "daid" to DAID, "pt_3rd_aid" to THIRD_PARTY_APP_ID,
                "u1" to "https://graph.qq.com/oauth2.0/login_jump",
            ),
        )
        val qrResp = withContext(Dispatchers.IO) {
            QQHttp.request(
                "GET", qrUrl,
                headers = mapOf("Referer" to PTLOGIN_REFERER, "User-Agent" to QQHttp.DESKTOP_UA),
                cookieJar = jar,
                timeoutMs = 15_000,
            )
        }
        if (qrResp.status !in 200..299) {
            throw LoginException("获取二维码失败：接口返回 HTTP ${qrResp.status}，请重试")
        }
        val qrsig = qrResp.cookies["qrsig"] ?: jar["qrsig"]
            ?: throw LoginException("获取二维码失败：接口未返回 qrsig，请重试")
        if (!QQHttp.isImageData(qrResp.body)) {
            throw LoginException("获取二维码失败：返回的不是二维码图片，请重试")
        }
        // ptqrshow image is cookie-bound, not URL-addressable for the UI;
        // imageBytes is the display source (imageUrl kept for shape parity).
        emit(State.QrReady(qrResp.body, imageUrl = null, channel = Channel.QQ))
        emit(State.Waiting)

        var scannedEmitted = false
        while (true) {
            delay(POLL_INTERVAL_MS)
            when (val result = pollQQ(qrsig, loginSig, jar)) {
                PollResult.Waiting -> Unit
                is PollResult.Scanned -> if (!scannedEmitted) {
                    scannedEmitted = true
                    emit(State.Scanned(result.nickname))
                }
                PollResult.Expired -> {
                    emit(State.Expired)
                    return
                }
                is PollResult.Failed -> {
                    emit(State.Failed(result.message))
                    return
                }
                is PollResult.Success -> {
                    val cookie = exchangeQQCookie(result.jumpUrl, jar)
                    emit(State.Success(completeLogin(cookie, result.nickname)))
                    return
                }
            }
        }
    }

    private suspend fun pollQQ(
        qrsig: String,
        loginSig: String,
        jar: MutableMap<String, String>,
    ): PollResult {
        val url = QQHttp.queryUrl(
            "https://ssl.ptlogin2.qq.com/ptqrlogin",
            listOf(
                "u1" to "https://graph.qq.com/oauth2.0/login_jump",
                "ptqrtoken" to QQHttp.ptqrToken(qrsig).toString(),
                "ptredirect" to "0", "h" to "1", "t" to "1", "g" to "1",
                "from_ui" to "1", "ptlang" to "2052",
                "action" to "0-0-${System.currentTimeMillis()}",
                "js_ver" to "20102616", "js_type" to "1",
                "login_sig" to loginSig, "pt_uistyle" to "40",
                "aid" to APP_ID, "daid" to DAID,
                "pt_3rd_aid" to THIRD_PARTY_APP_ID,
            ),
        )
        val resp = withContext(Dispatchers.IO) {
            QQHttp.request(
                "GET", url,
                headers = mapOf("Referer" to PTLOGIN_REFERER, "User-Agent" to QQHttp.DESKTOP_UA),
                cookieJar = jar,
                timeoutMs = 15_000,
            )
        }
        return parsePollResponse(resp.text)
    }

    /** Parses ptuiCB('code','0','jumpURL','0','message','nickname'). */
    internal fun parsePollResponse(text: String): PollResult {
        val fields = quotedFields(text)
        val code = fields.firstOrNull()
            ?: return PollResult.Failed("QQ登录接口返回异常，请重试")
        val message = fields.getOrNull(4) ?: ""
        val nickname = fields.getOrNull(5)?.ifEmpty { null }
        return when (code) {
            "0" -> {
                val jump = fields.getOrNull(2)
                if (jump != null && jump.startsWith("https://")) {
                    PollResult.Success(jump, nickname)
                } else {
                    PollResult.Failed("QQ登录接口返回异常，请重试")
                }
            }
            "65" -> PollResult.Expired
            "66" -> PollResult.Waiting
            "67" -> PollResult.Scanned(nickname)
            else -> PollResult.Failed(message.ifEmpty { "QQ登录失败，请重试" })
        }
    }

    /** Single-quoted fields of a ptuiCB payload, honoring \' and \\. */
    internal fun quotedFields(text: String): List<String> {
        val fields = mutableListOf<String>()
        var current: StringBuilder? = null
        var escaped = false
        for (c in text) {
            when {
                escaped -> {
                    current?.append(c)
                    escaped = false
                }
                c == '\\' && current != null -> escaped = true
                c == '\'' -> {
                    val field = current
                    if (field != null) {
                        fields.add(field.toString())
                        current = null
                    } else {
                        current = StringBuilder()
                    }
                }
                else -> current?.append(c)
            }
        }
        return fields
    }

    /**
     * check_sig → authorize code → QQConnectLogin trade. Stops at
     * check_sig's 302 (following into login_jump can overwrite the
     * cookies being harvested); follows once only if p_skey missing.
     */
    private suspend fun exchangeQQCookie(
        jumpUrl: String,
        jar: MutableMap<String, String>,
    ): String = withContext(Dispatchers.IO) {
        val check = runCatching {
            QQHttp.request(
                "GET", jumpUrl,
                headers = mapOf("Referer" to PTLOGIN_REFERER, "User-Agent" to QQHttp.DESKTOP_UA),
                cookieJar = jar,
                followRedirects = false,
                timeoutMs = 15_000,
            )
        }.getOrElse { throw LoginException("扫码成功但登录未完成（卡在 check_sig: network），请重试") }

        var fields = wantedFields(jar)
        if (fields["p_skey"] == null && check.location != null) {
            val location = java.net.URL(java.net.URL(jumpUrl), check.location).toString()
            if (location != jumpUrl) {
                runCatching {
                    QQHttp.request(
                        "GET", location,
                        headers = mapOf(
                            "Referer" to PTLOGIN_REFERER,
                            "User-Agent" to QQHttp.DESKTOP_UA,
                        ),
                        cookieJar = jar,
                        timeoutMs = 15_000,
                    )
                }
                fields = wantedFields(jar)
            }
        }
        if (fields["uin"] == null) {
            resolvedUin(fields, jumpUrl)?.let { fields = fields + ("uin" to it) }
        }
        val pSkey = fields["p_skey"]
            ?: throw LoginException(
                "扫码成功但登录未完成（卡在 check_sig: no p_skey (HTTP ${check.status})），请重试",
            )
        if (fields["uin"] == null) {
            throw LoginException("扫码成功但登录未完成（卡在 check_sig: no uin），请重试")
        }

        val credentialResult = runCatching {
            val code = authorizeCode(pSkey, jar)
            exchangeCode(code, jar)
        }
        val credential = credentialResult.getOrNull()
        if (credential != null) {
            fields = fields + credential
            RunLog.info("qqmusic", "QQ扫码登录：已换取音乐凭证")
        } else {
            // Fall back to the uin+p_skey cookie (iOS behavior), but
            // say so loudly: QQ's playlist endpoints reject that
            // session with code 1000, so "logged in but no playlists"
            // must be diagnosable from the log alone.
            RunLog.warn(
                "qqmusic",
                "QQ扫码登录：authorize/换证未成功，回退弱登录态" +
                    "（歌单接口可能拒绝，需重新扫码）",
                credentialResult.exceptionOrNull(),
            )
        }

        runCatching {
            QQHttp.request("GET", "https://y.qq.com/", cookieJar = jar, timeoutMs = 15_000)
        }
        val merged = wantedFields(jar).toMutableMap()
        for ((k, v) in fields) merged[k] = v
        // Names only, never values (iOS parity).
        RunLog.info(
            "qqmusic",
            "QQ扫码登录字段名：[${merged.keys.sorted().joinToString(",")}]",
        )
        val header = QQHttp.cookieHeader(merged)
        if (!QQHttp.isPlausibleQQCookie(header)) {
            throw LoginException("扫码成功但登录未完成（卡在 cookie），请重试")
        }
        header
    }

    private fun wantedFields(jar: Map<String, String>): Map<String, String> =
        jar.filterKeys { it in WANTED_COOKIE_NAMES }

    private fun resolvedUin(fields: Map<String, String>, jumpUrl: String): String? {
        val candidates = listOf(
            fields["p_uin"], fields["pt2gguin"],
            QQHttp.queryValue(jumpUrl, "uin"),
            QQHttp.queryValue(jumpUrl, "from_uin"),
        )
        for (candidate in candidates) {
            if (candidate.isNullOrEmpty()) continue
            val digits = candidate.filter { it.isDigit() }
            if (digits.isNotEmpty()) return "o$digits"
        }
        return null
    }

    /** QQ Connect authorize form POST signed with g_tk from p_skey. */
    private fun authorizeCode(pSkey: String, jar: MutableMap<String, String>): String {
        val form = listOf(
            "response_type" to "code",
            "client_id" to THIRD_PARTY_APP_ID,
            "redirect_uri" to
                "https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https://y.qq.com/",
            "scope" to "get_user_info,get_app_friends",
            "state" to "state",
            "switch" to "",
            "from_ptlogin" to "1",
            "src" to "1",
            "update_auth" to "1",
            "openapi" to "1010_1030",
            "g_tk" to QQHttp.gTK(pSkey).toString(),
            "auth_time" to System.currentTimeMillis().toString(),
            "ui" to UUID.randomUUID().toString(),
        )
        val body = form.joinToString("&") { (k, v) -> "$k=${QQHttp.formEncode(v)}" }
        val resp = QQHttp.request(
            "POST", "https://graph.qq.com/oauth2.0/authorize",
            headers = mapOf(
                "Content-Type" to "application/x-www-form-urlencoded",
                "Referer" to PTLOGIN_REFERER,
                "User-Agent" to QQHttp.DESKTOP_UA,
                // Harvested cookies may be ptlogin-scoped; send explicitly.
                "Cookie" to QQHttp.cookieHeader(wantedFields(jar)),
            ),
            body = body.toByteArray(Charsets.UTF_8),
            cookieJar = jar,
            followRedirects = false,
            timeoutMs = 15_000,
        )
        resp.location?.let { location ->
            val absolute = java.net.URL(
                java.net.URL("https://graph.qq.com/oauth2.0/authorize"), location,
            ).toString()
            QQHttp.queryValue(absolute, "code")?.let { return it }
        }
        QQHttp.queryValue(resp.finalUrl, "code")?.let { return it }
        codeInText(resp.text)?.let { return it }

        // Second attempt: GET authorize following redirects.
        val getUrl = QQHttp.queryUrl(
            "https://graph.qq.com/oauth2.0/authorize",
            listOf(
                "response_type" to "code",
                "client_id" to THIRD_PARTY_APP_ID,
                "redirect_uri" to
                    "https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https://y.qq.com/",
                "scope" to "get_user_info,get_app_friends",
                "state" to "state",
            ),
        )
        val page = QQHttp.request(
            "GET", getUrl,
            headers = mapOf(
                "Referer" to "https://graph.qq.com/",
                "User-Agent" to QQHttp.DESKTOP_UA,
            ),
            cookieJar = jar,
            timeoutMs = 15_000,
        )
        QQHttp.queryValue(page.finalUrl, "code")?.let { return it }
        codeInText(page.text)?.let { return it }
        throw LoginException("扫码成功但登录未完成（卡在 authorize），请重试")
    }

    /** OAuth codes are long; short code= values are error codes. */
    internal fun codeInText(text: String): String? {
        var searchFrom = 0
        while (true) {
            val idx = text.indexOf("code=", searchFrom)
            if (idx < 0) return null
            val code = text.substring(idx + 5)
                .takeWhile { it.isLetterOrDigit() || it == '_' || it == '-' }
            if (code.length >= 16) return code
            searchFrom = idx + 5
        }
    }

    /** Trades the authorize code via QQConnectLogin.LoginServer/QQLogin. */
    private fun exchangeCode(code: String, jar: MutableMap<String, String>): Map<String, String> {
        val body = JSONObject()
            .put(
                "comm",
                JSONObject().put("g_tk", 5381).put("platform", "yqq")
                    .put("ct", 24).put("cv", 0).put("tmeLoginType", 2),
            )
            .put(
                "req",
                JSONObject().put("module", "QQConnectLogin.LoginServer")
                    .put("method", "QQLogin")
                    .put("param", JSONObject().put("code", code)),
            )
        val resp = QQHttp.request(
            "POST", "https://u.y.qq.com/cgi-bin/musicu.fcg",
            headers = mapOf("Content-Type" to "application/json"),
            body = body.toString().toByteArray(Charsets.UTF_8),
            cookieJar = jar,
            timeoutMs = 15_000,
        )
        return parseCredential(resp.body)
            ?: throw LoginException("扫码成功但登录未完成（卡在 exchange），请重试")
    }

    // ---- WeChat channel ----

    internal sealed interface WeChatPoll {
        data object Waiting : WeChatPoll
        data object Scanned : WeChatPoll
        data object Expired : WeChatPoll
        data object Refused : WeChatPoll
        data class Confirmed(val code: String) : WeChatPoll
    }

    private suspend fun weChatLogin(emit: suspend (State) -> Unit) {
        val jar = mutableMapOf<String, String>()
        val pageUrl = QQHttp.queryUrl(
            "https://open.weixin.qq.com/connect/qrconnect",
            listOf(
                "appid" to WECHAT_APP_ID,
                "scope" to "snsapi_login",
                "redirect_uri" to "https://y.qq.com/wkframe/client/login_success.html",
                "state" to "state",
                "login_type" to "jssdk",
                "self_redirect" to "false",
            ),
        )
        val page = withContext(Dispatchers.IO) {
            QQHttp.request(
                "GET", pageUrl,
                headers = mapOf("User-Agent" to QQHttp.DESKTOP_UA),
                cookieJar = jar,
                timeoutMs = 15_000,
            )
        }
        val uuid = weChatUuid(page.text)
            ?: throw LoginException("扫码成功但登录未完成（卡在 wechat: no uuid），请重试")
        val imageUrl = "https://open.weixin.qq.com/connect/qrcode/$uuid"
        val image = withContext(Dispatchers.IO) {
            QQHttp.request(
                "GET", imageUrl,
                headers = mapOf(
                    "Referer" to "https://open.weixin.qq.com/",
                    "User-Agent" to QQHttp.DESKTOP_UA,
                ),
                cookieJar = jar,
                timeoutMs = 15_000,
            )
        }
        if (!QQHttp.isImageData(image.body)) {
            throw LoginException("获取二维码失败：返回的不是二维码图片，请重试")
        }
        emit(State.QrReady(image.body, imageUrl = imageUrl, channel = Channel.WECHAT))
        emit(State.Waiting)

        var scannedEmitted = false
        while (true) {
            // lp.open.weixin.qq.com long-polls server-side; short delay.
            delay(1_000)
            val pollUrl = QQHttp.queryUrl(
                "https://lp.open.weixin.qq.com/connect/l/qrconnect",
                listOf("uuid" to uuid),
            )
            val resp = withContext(Dispatchers.IO) {
                QQHttp.request(
                    "GET", pollUrl,
                    headers = mapOf(
                        "Referer" to "https://open.weixin.qq.com/",
                        "User-Agent" to QQHttp.DESKTOP_UA,
                    ),
                    cookieJar = jar,
                    timeoutMs = 30_000,
                )
            }
            when (val result = parseWeChatPoll(resp.text)) {
                WeChatPoll.Waiting -> Unit
                WeChatPoll.Scanned -> if (!scannedEmitted) {
                    scannedEmitted = true
                    emit(State.Scanned())
                }
                WeChatPoll.Expired -> {
                    emit(State.Expired)
                    return
                }
                WeChatPoll.Refused -> {
                    emit(State.Failed("已在微信端取消登录"))
                    return
                }
                is WeChatPoll.Confirmed -> {
                    val cookie = withContext(Dispatchers.IO) {
                        exchangeWeChatCode(result.code, jar)
                    }
                    emit(State.Success(completeLogin(cookie, nickname = null)))
                    return
                }
            }
        }
    }

    internal fun weChatUuid(text: String): String? {
        for (marker in listOf("/connect/qrcode/", "uuid")) {
            var searchFrom = 0
            while (true) {
                val idx = text.indexOf(marker, searchFrom)
                if (idx < 0) break
                val tail = text.substring(idx + marker.length)
                    .dropWhile { !it.isLetterOrDigit() }
                val uuid = tail.takeWhile { it.isLetterOrDigit() }
                if (uuid.length >= 16) return uuid
                searchFrom = idx + marker.length
            }
        }
        return null
    }

    /** window.wx_errcode=405;window.wx_code='...'; (408/404/403/402). */
    internal fun parseWeChatPoll(text: String): WeChatPoll {
        fun value(name: String): String? {
            val idx = text.indexOf(name)
            if (idx < 0) return null
            val tail = text.substring(idx + name.length)
                .dropWhile { it == '=' || it == ' ' }
            return if (tail.firstOrNull() == '\'' || tail.firstOrNull() == '"') {
                tail.drop(1).takeWhile { it != '\'' && it != '"' }
            } else {
                tail.takeWhile { it.isDigit() || it == '-' }
            }
        }
        return when (value("wx_errcode")) {
            "405" -> value("wx_code")?.takeIf { it.isNotEmpty() }
                ?.let { WeChatPoll.Confirmed(it) } ?: WeChatPoll.Expired
            "404" -> WeChatPoll.Scanned
            "403" -> WeChatPoll.Refused
            "402", "500" -> WeChatPoll.Expired
            else -> WeChatPoll.Waiting
        }
    }

    /** Trades the WeChat code via music.login.LoginServer/Login. */
    private fun exchangeWeChatCode(
        code: String,
        jar: MutableMap<String, String>,
    ): String {
        val body = JSONObject()
            .put(
                "comm",
                JSONObject().put("g_tk", 5381).put("platform", "yqq")
                    .put("ct", 24).put("cv", 0).put("tmeLoginType", 1),
            )
            .put(
                "req",
                JSONObject().put("module", "music.login.LoginServer")
                    .put("method", "Login")
                    .put(
                        "param",
                        JSONObject().put("code", code).put("strAppid", WECHAT_APP_ID),
                    ),
            )
        val resp = QQHttp.request(
            "POST", "https://u.y.qq.com/cgi-bin/musicu.fcg",
            headers = mapOf("Content-Type" to "application/json"),
            body = body.toString().toByteArray(Charsets.UTF_8),
            cookieJar = jar,
            timeoutMs = 15_000,
        )
        val fields = parseCredential(resp.body, loginType = "2", tmeLoginType = "1")
            ?: throw LoginException("扫码成功但登录未完成（卡在 wechat exchange），请重试")
        RunLog.info(
            "qqmusic",
            "QQ微信扫码登录字段名：[${fields.keys.sorted().joinToString(",")}]",
        )
        val header = QQHttp.cookieHeader(fields)
        if (!QQHttp.isPlausibleQQCookie(header)) {
            throw LoginException("扫码成功但登录未完成（卡在 wechat cookie），请重试")
        }
        return header
    }

    // ---- Shared credential parsing / completion ----

    /**
     * Extracts the QQ Music credential from a login reply, tolerantly:
     * any nesting, musickey/qm_keyst + musicid/uin (iOS parseCredential).
     */
    internal fun parseCredential(
        data: ByteArray,
        loginType: String = "1",
        tmeLoginType: String = "2",
    ): Map<String, String>? {
        val root = runCatching { JSONObject(String(data, Charsets.UTF_8)) }
            .getOrNull() ?: return null
        val found = mutableMapOf<String, String>()
        fun walk(node: Any?) {
            when (node) {
                is JSONObject -> {
                    for (key in node.keys()) {
                        val value = node.opt(key)
                        val text = when (value) {
                            is String -> value
                            is Number -> value.toString().removeSuffix(".0")
                            else -> null
                        }
                        if (!text.isNullOrEmpty()) {
                            when (key.lowercase()) {
                                "musickey", "qm_keyst", "qqmusic_key", "keyst", "music_key" ->
                                    if ("qm_keyst" !in found) found["qm_keyst"] = text
                                "musicid", "uin", "qqmusic_uin" ->
                                    if ("uin" !in found) {
                                        found["uin"] =
                                            if (text.startsWith("o")) text else "o$text"
                                    }
                                "refresh_key" -> found["qm_refresh_key"] = text
                                "refresh_token" -> found["psrf_qqrefresh_token"] = text
                                "access_token" -> found["psrf_qqaccess_token"] = text
                                "openid" -> {
                                    found["psrf_qqopenid"] = text
                                    found["wxopenid"] = text
                                }
                                "unionid" -> {
                                    found["psrf_qqunionid"] = text
                                    found["wxunionid"] = text
                                }
                                "encryptuin", "euin" -> found["euin"] = text
                                "expired_at", "expiredat" ->
                                    found["psrf_access_token_expiresAt"] = text
                                "musickeycreatetime" ->
                                    found["psrf_musickey_createtime"] = text
                                "str_musicid" -> found["qm_str_musicid"] = text
                            }
                        }
                        walk(value)
                    }
                }
                is org.json.JSONArray ->
                    for (i in 0 until node.length()) walk(node.opt(i))
            }
        }
        walk(root)
        val key = found["qm_keyst"] ?: return null
        found["qqmusic_key"] = key
        found["login_type"] = loginType
        found["tmeLoginType"] = tmeLoginType
        found["uin"]?.let { uin ->
            val digits = uin.removePrefix("o")
            found["qqmusic_uin"] = digits
            if ("qm_str_musicid" !in found) found["qm_str_musicid"] = digits
        }
        return found
    }

    /** Upsert the slot (active), enrich profile best-effort, return slot. */
    private suspend fun completeLogin(cookie: String, nickname: String?): AccountSlot {
        val stored = store.upsertLogin(
            cookie = cookie,
            nickname = nickname ?: "QQ音乐账号",
        )
        val fields = QQHttp.cookieFields(cookie)
        RunLog.info(
            "qqmusic",
            "QQ登录态已保存：音乐凭证有=" +
                "${fields["qm_keyst"] != null || fields["qqmusic_key"] != null}",
        )
        // Profile enrichment must not fail a completed login.
        tryOrNull { profileFetcher?.invoke() }
        val refreshed = store.slots().firstOrNull { it.id == stored.id } ?: stored
        return refreshed.toAccountSlot(active = true)
    }

    companion object {
        // QQ Music web app identifiers (public, shipped in y.qq.com pages).
        private const val APP_ID = "716027609"
        private const val DAID = "383"
        private const val THIRD_PARTY_APP_ID = "100497308"
        private const val WECHAT_APP_ID = "wx48db31d50e334801"
        private const val PTLOGIN_REFERER = "https://xui.ptlogin2.qq.com/"
        private const val POLL_INTERVAL_MS = 2_000L

        private val WANTED_COOKIE_NAMES = setOf(
            "uin", "p_uin", "skey", "p_skey", "p_lskey", "pt2gguin",
            "qm_keyst", "qqmusic_key", "qqmusic_uin", "login_type",
            "tmeLoginType", "pt_oauth_token", "psrf_qqopenid", "psrf_qqunionid",
            "psrf_qqaccess_token", "psrf_qqrefresh_token",
            "wxopenid", "wxunionid", "wxskey", "euin",
            "qm_str_musicid", "qm_refresh_key",
            "psrf_access_token_expiresAt", "psrf_musickey_createtime",
        )
    }
}
