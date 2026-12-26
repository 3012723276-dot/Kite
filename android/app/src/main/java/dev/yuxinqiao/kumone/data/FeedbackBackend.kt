package dev.yuxinqiao.kumone.data

import android.content.Context
import android.net.Uri
import android.os.Build
import android.util.Base64
import java.io.IOException
import java.net.ConnectException
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.UnknownHostException
import javax.net.ssl.SSLException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * 自建反馈 / 赞赏后端客户端（替代原来的 FormSubmit 中继，见仓库
 * `backend/feedback-worker/`，Cloudflare Worker + Resend 转发邮件）。
 *
 * 接口地址可配置，优先级：
 *   1. SharedPreferences（文件 `pinely-feedback`，key `feedback.backendUrl`）
 *      —— 将来远程配置下发地址时写这里即可，不用发版；
 *   2. [DEFAULT_BASE_URL] 代码常量 —— 部署后把占位地址改成真实 workers.dev
 *      域名（或自定义域名）再发版。
 * 设置页不提供改地址的 UI 入口，避免用户误改。
 *
 * 后端还没部署 / 邮件没配好时，所有方法都返回人话失败，调用方据此
 * 展示 mailto 兜底按钮（[mailtoUrl]，收件人同后端 MAIL_TO）。
 */
object FeedbackBackend {

    /** 部署后改成真实地址；占位域名会被识别并直接走失败兜底，不发无谓请求。 */
    const val DEFAULT_BASE_URL = "https://pinely-feedback.pages.dev"

    /** 反馈 / 口令上报的收件人，与后端 MAIL_TO 默认值一致（mailto 兜底也发这里）。 */
    const val MAILBOX = "zzh3012723276@gmail.com"

    private const val PREFS_NAME = "pinely-feedback"
    private const val KEY_BACKEND_URL = "feedback.backendUrl"

    // 与后端限额保持一致，客户端先预检，省一次注定失败的上传。
    private const val MAX_ATTACHMENTS = 6
    private const val MAX_ATTACHMENT_BYTES = 2 * 1024 * 1024
    private const val MAX_ATTACHMENTS_TOTAL_BYTES = 5 * 1024 * 1024

    private const val CONNECT_TIMEOUT_MS = 10_000
    private const val READ_TIMEOUT_MS = 20_000
    private const val READ_TIMEOUT_UPLOAD_MS = 30_000

    /** 人话错误；[code] 是后端错误码（或客户端本地错误码），供调用方区分场景。 */
    class FeedbackException(val code: String, message: String) : Exception(message)

    class Attachment(val filename: String, val mimeType: String, val data: ByteArray)

    /** 后端下发的当前支付宝口令文案。 */
    data class AlipayCodeInfo(val code: String, val note: String, val updatedAt: String?)

    /**
     * 自动识别的设备信息，用户不用手填：厂商 + 型号、安卓版本 + SDK、App 版本。
     * 表单里只读展示，提交时结构化上报，后端邮件正文带上这些字段。
     */
    data class DeviceInfo(
        val manufacturer: String,
        val model: String,
        val androidRelease: String,
        val sdkInt: Int,
        val appVersion: String,
    ) {
        /** 如 "Xiaomi 23113RKC6C"；厂商与型号重复时只显示一次。 */
        val deviceLabel: String
            get() = listOf(manufacturer, model)
                .filter { it.isNotBlank() }
                .distinctBy { it.lowercase() }
                .joinToString(" ")
                .ifBlank { "Android" }

        /** 如 "Android 15（SDK 35）"。 */
        val systemLabel: String
            get() = "Android $androidRelease（SDK $sdkInt）".trim()

        fun toJson(): JSONObject = JSONObject()
            .put("manufacturer", manufacturer)
            .put("model", model)
            .put("androidRelease", androidRelease)
            .put("sdkInt", sdkInt)
            .put("appVersion", appVersion)
    }

    fun currentDeviceInfo(appVersion: String): DeviceInfo = DeviceInfo(
        manufacturer = Build.MANUFACTURER?.trim().orEmpty(),
        model = Build.MODEL?.trim().orEmpty(),
        androidRelease = Build.VERSION.RELEASE?.trim().orEmpty(),
        sdkInt = Build.VERSION.SDK_INT,
        appVersion = appVersion,
    )

    fun baseUrl(context: Context): String {
        val configured = context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_BACKEND_URL, null)
            ?.trim()
            ?.trimEnd('/')
        return configured?.takeIf { it.startsWith("https://") || it.startsWith("http://") }
            ?: DEFAULT_BASE_URL
    }

    /** 供将来远程配置写入后端地址；传 null / 空清除，回到 [DEFAULT_BASE_URL]。 */
    fun setBackendUrl(context: Context, url: String?) {
        val prefs = context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (url.isNullOrBlank()) {
            prefs.edit().remove(KEY_BACKEND_URL).apply()
        } else {
            prefs.edit().putString(KEY_BACKEND_URL, url.trim().trimEnd('/')).apply()
        }
    }

    private fun isPlaceholder(url: String): Boolean =
        url.contains(".example.") || url.contains("example.workers.dev")

    /** mailto 兜底链接：预填标题正文，用户用自己的邮箱 App 发到 [MAILBOX]。 */
    fun mailtoUrl(subject: String, body: String): String =
        "mailto:$MAILBOX?subject=${Uri.encode(subject)}&body=${Uri.encode(body)}"

    // -----------------------------------------------------------------------
    // 接口
    // -----------------------------------------------------------------------

    suspend fun submitFeedback(
        context: Context,
        title: String,
        content: String,
        version: String,
        device: String,
        deviceInfo: DeviceInfo? = null,
        contact: String? = null,
        log: String? = null,
        attachments: List<Attachment> = emptyList(),
    ): Result<Unit> = runCatchingBackend("反馈提交") {
        if (attachments.size > MAX_ATTACHMENTS) {
            throw FeedbackException(
                "too_many_attachments",
                "附件最多 $MAX_ATTACHMENTS 个，请删掉一些再提交",
            )
        }
        var total = 0
        for (file in attachments) {
            if (file.data.size > MAX_ATTACHMENT_BYTES) {
                throw FeedbackException(
                    "attachment_too_large",
                    "「${file.filename}」超过 2MB，请压缩后再提交",
                )
            }
            total += file.data.size
        }
        if (total > MAX_ATTACHMENTS_TOTAL_BYTES) {
            throw FeedbackException(
                "attachments_too_large",
                "附件总大小超过 5MB，请删掉一些再提交",
            )
        }
        val payload = JSONObject()
            .put("title", title)
            .put("content", content)
            .put("version", version)
            .put("device", device)
            .put("website", "") // 蜜罐字段，正常客户端永远为空
        deviceInfo?.let { payload.put("deviceInfo", it.toJson()) }
        contact?.takeIf { it.isNotBlank() }?.let { payload.put("contact", it) }
        log?.takeIf { it.isNotBlank() }?.let { payload.put("log", it) }
        if (attachments.isNotEmpty()) {
            val array = JSONArray()
            for (file in attachments) {
                array.put(
                    JSONObject()
                        .put("filename", file.filename)
                        .put("contentType", file.mimeType)
                        .put("dataBase64", Base64.encodeToString(file.data, Base64.NO_WRAP)),
                )
            }
            payload.put("attachments", array)
        }
        request(context, "POST", "/feedback", payload, upload = attachments.isNotEmpty())
        Unit
    }

    suspend fun fetchAlipayCode(context: Context): Result<AlipayCodeInfo> =
        runCatchingBackend("支付宝口令获取") {
            val json = request(context, "GET", "/alipay-code", null)
            val code = json.optString("code").trim()
            if (code.isEmpty()) {
                throw FeedbackException(
                    "alipay_code_not_configured",
                    "作者还没设置当前口令",
                )
            }
            AlipayCodeInfo(
                code = code,
                note = json.optString("note").trim(),
                updatedAt = json.optString("updatedAt").takeIf { it.isNotBlank() },
            )
        }

    suspend fun reportAlipayCode(
        context: Context,
        code: String,
        note: String,
        version: String,
        device: String,
        deviceInfo: DeviceInfo? = null,
    ): Result<Unit> = runCatchingBackend("支付宝口令上报") {
        val payload = JSONObject()
            .put("code", code)
            .put("note", note)
            .put("version", version)
            .put("device", device)
            .put("website", "") // 蜜罐字段
        deviceInfo?.let { payload.put("deviceInfo", it.toJson()) }
        request(context, "POST", "/alipay-code/report", payload)
        Unit
    }

    // -----------------------------------------------------------------------
    // HTTP + 错误映射
    // -----------------------------------------------------------------------

    /**
     * Every outcome lands in RunLog with its reason: the placeholder
     * address (backend not deployed yet) is an ERROR naming that fact,
     * server/network/validation failures are WARN with the error code.
     * Without this the user only saw 提交失败 and the log they attach
     * to the next attempt could not explain the previous one.
     */
    private suspend fun <T> runCatchingBackend(
        operation: String,
        block: () -> T,
    ): Result<T> = withContext(Dispatchers.IO) {
        try {
            val value = block()
            RunLog.info("feedback", "$operation 成功")
            Result.success(value)
        } catch (error: FeedbackException) {
            if (error.code == "backend_not_deployed") {
                RunLog.error(
                    "feedback",
                    "$operation 失败：反馈后端未部署（占位地址未替换），" +
                        "本次内容没有发出去，请走邮件/分享日志文件兜底",
                )
            } else {
                RunLog.warn(
                    "feedback",
                    "$operation 失败（${error.code}）：${error.message}",
                )
            }
            Result.failure(error)
        } catch (error: SocketTimeoutException) {
            backendFailure(operation, "timeout",
                "连接超时了，请检查网络后重试，或用邮件直接发送", error)
        } catch (error: UnknownHostException) {
            backendFailure(operation, "network",
                "连不上反馈服务，请检查网络后重试，或用邮件直接发送", error)
        } catch (error: ConnectException) {
            backendFailure(operation, "network",
                "连不上反馈服务，请检查网络后重试，或用邮件直接发送", error)
        } catch (error: SSLException) {
            backendFailure(operation, "network",
                "安全连接失败，请稍后再试，或用邮件直接发送", error)
        } catch (error: IOException) {
            backendFailure(operation, "network",
                "网络出错了，请稍后再试，或用邮件直接发送", error)
        }
    }

    private fun <T> backendFailure(
        operation: String,
        code: String,
        message: String,
        error: Throwable,
    ): Result<T> {
        RunLog.warn("feedback", "$operation 失败（$code）", error)
        return Result.failure(FeedbackException(code, message))
    }

    /** 同步请求（调用方已在 IO 线程）；成功返回响应 JSON，失败抛 [FeedbackException]。 */
    private fun request(
        context: Context,
        method: String,
        path: String,
        payload: JSONObject?,
        upload: Boolean = false,
    ): JSONObject {
        val base = baseUrl(context)
        if (isPlaceholder(base)) {
            throw FeedbackException(
                "backend_not_deployed",
                "提交失败，请稍后再试",
            )
        }
        val connection = URL(base + path).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = method
            connection.connectTimeout = CONNECT_TIMEOUT_MS
            connection.readTimeout = if (upload) READ_TIMEOUT_UPLOAD_MS else READ_TIMEOUT_MS
            connection.setRequestProperty("Accept", "application/json")
            if (payload != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                connection.outputStream.use {
                    it.write(payload.toString().toByteArray(Charsets.UTF_8))
                }
            }
            val status = connection.responseCode
            val stream = if (status in 200 until 300) {
                connection.inputStream
            } else {
                connection.errorStream
            }
            val body = stream?.bufferedReader(Charsets.UTF_8)?.readText() ?: ""
            val json = runCatching { JSONObject(body) }.getOrNull()
            if (status in 200 until 300 && json?.optBoolean("ok") == true) {
                return json
            }
            throw mapServerError(status, json)
        } finally {
            connection.disconnect()
        }
    }

    private fun mapServerError(status: Int, json: JSONObject?): FeedbackException {
        val code = json?.optString("error")?.takeIf { it.isNotBlank() } ?: "http_$status"
        val serverMessage = json?.optString("message")?.takeIf { it.isNotBlank() }
        val message = when (code) {
            "mail_not_configured" -> "反馈服务还没配置好（邮件未接通），请先用邮件直接发送"
            "rate_limited" -> "提交太频繁了，过一会儿再试"
            "payload_too_large", "attachments_too_large" -> "附件太大了，请删掉一些再提交"
            "attachment_too_large" -> "有附件超过 2MB，请压缩后再提交"
            "too_many_attachments" -> "附件最多 $MAX_ATTACHMENTS 个，请删掉一些再提交"
            "alipay_code_not_configured" -> "作者还没设置当前口令"
            "invalid_feedback", "invalid_code", "invalid_json",
            "invalid_attachments", "attachment_type_not_allowed" ->
                serverMessage ?: "提交内容有问题，请检查后再试"
            else -> serverMessage ?: "提交失败（$status），请稍后再试，或用邮件直接发送"
        }
        return FeedbackException(code, message)
    }
}
