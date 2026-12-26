package dev.yuxinqiao.kumone.data.soda

import android.annotation.SuppressLint
import android.os.Handler
import android.os.Looper
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.UserAgentMetadata
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewFeature
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.userFacingMessage
import java.util.concurrent.atomic.AtomicInteger
import org.json.JSONObject

/**
 * PC scan-login helper (data layer only; the Compose UI owns the WebView).
 *
 * The passport QR flow is bound to the official security SDK session
 * (sdk-glue + ttwid + bdms inside a browser): manual HTTP polling of
 * check_qrconnect answers error_code=7 after every scan, so — exactly
 * like iOS Beta31 — get_qrcode / check_qrconnect run from inside an
 * isolated WebView page that loads the official sdk-glue. Do NOT add a
 * native HTTP polling path; it is a proven dead end.
 *
 * Isolation on Android: CookieManager/WebStorage are process-global, so
 * before loading we clear all cookies, web storage and cache (the iOS
 * non-persistent data store analogue), and wipe again on detach so a
 * harvested session never lingers in the shared jar. A previous
 * account's session can therefore never be harvested as this login's
 * result. On confirmation the session cookies are harvested from
 * CookieManager and MUST contain sessionid/sessionid_ss, otherwise it
 * is an error, not a login.
 *
 * Fingerprint consistency (the Android-only 2046 suspect): the UA
 * string alone is NOT enough. A stock Android WebView still reports
 * `navigator.userAgentData` / Sec-CH-UA client hints as Android +
 * mobile, flatly contradicting the Windows Chrome UA — exactly the
 * kind of spoof tell bdms/passport risk scoring punishes, and a tell
 * iOS WKWebView (no UA-CH at all) never had. We therefore override the
 * UA metadata to Windows/desktop/x86 to match [SodaHttp.PC_USER_AGENT]
 * whenever the installed WebView supports it. Remaining tells we
 * cannot erase from inside a WebView (navigator.platform, touch,
 * WebGL renderer, screen) are why 2046 can still occur.
 *
 * error_code 2046 (extra security verification) is recognised in-page
 * and reported via [SodaLoginCallback.onChallenge2046] with the stage
 * that raised it; there is no challenge page implementation (iOS has
 * none either) — the UI offers verify-in-app + a clean-isolation
 * retry that also rotates the persisted PC device.
 */
interface SodaLoginCallback {
    /** QR content URL to render for the Soda app to scan. */
    fun onQr(url: String)

    /** Human status line, e.g. 已扫码，请在手机上确认. */
    fun onStatus(text: String, isError: Boolean)

    /** Harvested Cookie header containing sessionid/sessionid_ss. */
    fun onConfirmed(cookieHeader: String)

    fun onError(message: String)

    /**
     * error_code 2046 at [stage] （取码/扫码轮询）: passport wants extra
     * verification for this account/device/IP. The QR is dead; verify
     * in the Soda app if it prompts, then retry from a clean isolation
     * (the UI's retry also rotates the PC device).
     */
    fun onChallenge2046(
        stage: String,
        description: String?,
        verifyUrl: String?,
        shape: String?,
    ) {
        onError(SodaPcLoginHelper.challenge2046Message(stage))
    }
}

class SodaPcLoginHelper(private val http: SodaHttp) {

    private val mainHandler = Handler(Looper.getMainLooper())
    private var bridge: Bridge? = null

    /**
     * Login-session generation. The UI recreates the WebView on every
     * refresh, and the old view's dispose can land AFTER the new view
     * has already started (Compose key swap) — the previous code let
     * that stale detach cancel the NEW bridge, and let a slow device
     * registration configure a destroyed view. Every start bumps the
     * generation; stale completions and stale detaches are no-ops.
     */
    private val generation = AtomicInteger(0)

    /** WebView owning the current generation, for detach identity. */
    @Volatile private var activeWebView: WebView? = null

    /**
     * Registers/reuses the PC device on a background thread, then
     * configures + loads [webView] on the main thread. Safe to call
     * from any thread. [resetPcDevice] is the explicit 2046 retry:
     * register a fresh PC device instead of reusing the persisted one
     * a challenge may be bound to.
     */
    fun start(
        webView: WebView,
        callback: SodaLoginCallback,
        resetPcDevice: Boolean = false,
    ) {
        val gen = generation.incrementAndGet()
        activeWebView = webView
        Thread {
            val device = try {
                http.pcDevice(forceNew = resetPcDevice)
            } catch (e: Exception) {
                mainHandler.post {
                    if (generation.get() == gen) {
                        callback.onError(
                            userFacingMessage(e, "汽水PC客户端设备注册失败，请重试"),
                        )
                    }
                }
                return@Thread
            }
            mainHandler.post {
                if (generation.get() == gen) {
                    configureAndLoad(webView, device, callback, gen)
                }
            }
        }.apply { isDaemon = true }.start()
    }

    /**
     * Configures [webView] (Windows Chrome UA + matching UA client
     * hints, JS + DOM storage, third-party cookies for the SDK
     * session, no file/content access), wipes cookies/cache/storage,
     * then loads the SDK login page. Must be called on the main
     * thread. The page itself is invisible plumbing; the UI renders
     * the QR from [SodaLoginCallback.onQr] and may keep it hidden.
     */
    @SuppressLint("SetJavaScriptEnabled")
    fun configureAndLoad(
        webView: WebView,
        device: SodaSessionStore.PcDevice,
        callback: SodaLoginCallback,
    ) {
        val gen = generation.incrementAndGet()
        activeWebView = webView
        configureAndLoad(webView, device, callback, gen)
    }

    @SuppressLint("SetJavaScriptEnabled", "Deprecated")
    private fun configureAndLoad(
        webView: WebView,
        device: SodaSessionStore.PcDevice,
        callback: SodaLoginCallback,
        gen: Int,
    ) {
        // A new session supersedes any previous bridge, whichever
        // WebView it was attached to.
        bridge?.cancelled = true
        val newBridge = Bridge(webView, callback)
        bridge = newBridge
        with(webView.settings) {
            javaScriptEnabled = true
            domStorageEnabled = true
            // IndexedDB/WebSQL for the SDK, like desktop Chrome and
            // WKWebView; wiped with the rest of the isolation below.
            databaseEnabled = true
            userAgentString = SodaHttp.PC_USER_AGENT
            loadsImagesAutomatically = false
            mediaPlaybackRequiresUserGesture = true
            // The page only talks https to qishui/douyin hosts; deny
            // every local-file/content path outright.
            allowFileAccess = false
            allowContentAccess = false
            allowFileAccessFromFileURLs = false
            allowUniversalAccessFromFileURLs = false
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            // No HTTP cache across (or within) logins: sdk-glue/bdms
            // are fetched fresh into the wiped isolation every time,
            // the closest analogue of iOS's non-persistent store.
            cacheMode = WebSettings.LOAD_NO_CACHE
        }
        applyWindowsUserAgentMetadata(webView)
        webView.webViewClient = WebViewClient()
        webView.addJavascriptInterface(newBridge, JS_INTERFACE_NAME)
        val cookieManager = CookieManager.getInstance()
        cookieManager.setAcceptCookie(true)
        cookieManager.setAcceptThirdPartyCookies(webView, true)
        // Fresh jar per QR so a previous account's session can never
        // be harvested as this login's result. Load only after the
        // cookie wipe lands, and only if this session is still the
        // current one (a refresh may have superseded it meanwhile).
        wipeIsolation(webView) {
            if (generation.get() == gen && !newBridge.cancelled) {
                webView.loadDataWithBaseURL(
                    BASE_URL,
                    loginPageHtml(device),
                    "text/html",
                    "UTF-8",
                    null,
                )
            }
        }
    }

    /**
     * Overrides UA client hints to match the Windows Chrome UA string.
     * Without this the WebView still advertises Android/mobile via
     * Sec-CH-UA and navigator.userAgentData — a spoof tell iOS never
     * had. Best-effort: old WebViews without the feature keep the
     * stock hints (logged, so a 2046 report shows whether it applied).
     */
    private fun applyWindowsUserAgentMetadata(webView: WebView) {
        if (!WebViewFeature.isFeatureSupported(
                WebViewFeature.USER_AGENT_METADATA,
            )
        ) {
            RunLog.warn(
                "qishui",
                "汽水登录 WebView 不支持 UA 元数据覆盖，client hints 仍为安卓身份",
            )
            return
        }
        try {
            fun brand(name: String, major: String, full: String) =
                UserAgentMetadata.BrandVersion.Builder()
                    .setBrand(name)
                    .setMajorVersion(major)
                    .setFullVersion(full)
                    .build()
            val metadata = UserAgentMetadata.Builder()
                .setBrandVersionList(
                    listOf(
                        // Chrome 120's GREASE brand/version pair.
                        brand("Not_A Brand", "8", "8.0.0.0"),
                        brand("Chromium", "120", "120.0.0.0"),
                        brand("Google Chrome", "120", "120.0.0.0"),
                    ),
                )
                .setFullVersion("120.0.0.0")
                .setPlatform("Windows")
                .setPlatformVersion("10.0.0")
                .setArchitecture("x86")
                .setBitness(64)
                .setModel("")
                .setMobile(false)
                .setWow64(false)
                .build()
            WebSettingsCompat.setUserAgentMetadata(webView.settings, metadata)
        } catch (e: Exception) {
            RunLog.warn("qishui", "汽水登录 UA 元数据覆盖失败", e)
        }
    }

    /**
     * Wipes the process-global WebView state (cookies, web storage,
     * cache, history, form data, SSL preferences), then runs
     * [onWiped] on the main thread once the cookie jar is empty.
     * Service-worker registrations/cache storage have no public
     * clear API; nothing in this flow registers one, and LOAD_NO_CACHE
     * plus the storage wipe cover the stores sdk-glue actually uses.
     */
    private fun wipeIsolation(webView: WebView, onWiped: () -> Unit) {
        try {
            webView.clearCache(true)
            webView.clearHistory()
            webView.clearFormData()
            webView.clearSslPreferences()
        } catch (_: Exception) {
            // WebView may already be destroyed by the UI layer.
        }
        try {
            WebStorage.getInstance().deleteAllData()
        } catch (_: Exception) {
            // Best-effort isolation; cookie wipe below is critical.
        }
        val cookieManager = CookieManager.getInstance()
        cookieManager.removeSessionCookies(null)
        cookieManager.removeAllCookies {
            cookieManager.flush()
            onWiped()
        }
    }

    /**
     * Stops the page, removes the JS bridge and wipes the isolation
     * so the harvested session does not linger in the shared cookie
     * jar. Call when leaving login UI. A detach for a superseded
     * WebView (refresh race) is a no-op and must not cancel or wipe
     * the current session.
     */
    fun detach(webView: WebView) {
        if (activeWebView !== webView) return
        activeWebView = null
        generation.incrementAndGet()
        bridge?.cancelled = true
        bridge = null
        try {
            webView.stopLoading()
            webView.removeJavascriptInterface(JS_INTERFACE_NAME)
        } catch (_: Exception) {
            // WebView may already be destroyed by the UI layer.
        }
        wipeIsolation(webView) {}
    }

    private inner class Bridge(
        private val webView: WebView,
        private val callback: SodaLoginCallback,
    ) {
        @Volatile var cancelled = false
        @Volatile private var confirmed = false

        @JavascriptInterface
        fun postMessage(json: String) {
            if (cancelled) return
            val message = try {
                JSONObject(json)
            } catch (_: Exception) {
                return
            }
            when (message.optString("type")) {
                "qr" -> {
                    val url = message.optString("url")
                    if (url.startsWith("https://")) {
                        // Never log the URL: it carries the scan token.
                        RunLog.info("qishui", "汽水PC客户端二维码已生成（官方安全SDK会话）")
                        mainHandler.post { if (!cancelled) callback.onQr(url) }
                    }
                }
                "status" -> {
                    val text = message.optString("text")
                    val isError = message.optBoolean("isError", false)
                    mainHandler.post { if (!cancelled) callback.onStatus(text, isError) }
                }
                "confirmed" -> {
                    if (confirmed) return
                    confirmed = true
                    mainHandler.post { harvestCookies(attempt = 0) }
                }
                "challenge2046" -> {
                    val stage = message.optString("stage").ifEmpty { "扫码轮询" }
                    val description = message.optString("description")
                        .takeIf { it.isNotEmpty() }
                    val verifyUrl = message.optString("verifyUrl")
                        .takeIf { SodaPcLoginHelper.isAllowedVerifyUrl(it) }
                    // Response SHAPE only (key paths + types + verify
                    // ways, values stripped in-page): this is the
                    // evidence needed to pin the challenge contract
                    // next round if no verify URL was offered.
                    val shape = message.optString("shape")
                        .takeIf { it.isNotEmpty() }?.take(600)
                    // Stage + server description are the only evidence
                    // distinguishing 取码风控 from 扫码后账号风控 in a
                    // user-exported log; RunLog redacts token-shaped
                    // values before storing.
                    RunLog.warn(
                        "qishui",
                        "汽水PC客户端登录被要求额外安全验证（2046，阶段=$stage" +
                            (description?.let { "，服务端描述=$it" } ?: "") +
                            (verifyUrl?.let {
                                "，验证页=" + SodaPcLoginHelper.verifyUrlForLog(it)
                            } ?: "，响应无验证链接") +
                            (shape?.let { "，响应形状=$it" } ?: "") + "）",
                    )
                    mainHandler.post {
                        if (!cancelled) {
                            callback.onChallenge2046(
                                stage, description, verifyUrl, shape,
                            )
                        }
                    }
                }
                "error" -> {
                    val text = message.optString("text")
                        .ifEmpty { "汽水扫码登录失败，请刷新二维码重试" }
                    RunLog.warn("qishui", text)
                    mainHandler.post { if (!cancelled) callback.onError(text) }
                }
            }
        }

        /** Confirmation sets sessionid; give the cookie write retries to land. */
        private fun harvestCookies(attempt: Int) {
            if (cancelled) return
            val cookieManager = CookieManager.getInstance()
            cookieManager.flush()
            val harvested = mutableListOf<Triple<String, String, String>>()
            for (host in HARVEST_HOSTS) {
                val header = cookieManager.getCookie("https://$host/") ?: continue
                for ((name, value) in SodaSessionStore.cookieFields(header)) {
                    harvested += Triple(name, value, host)
                }
            }
            val header = SodaSessionStore.cookieHeaderFromHarvest(harvested)
            when {
                SodaSessionStore.hasSession(header) -> {
                    RunLog.info("qishui", "汽水PC客户端扫码已确认，登录态已保存")
                    callback.onConfirmed(header)
                }
                attempt < 5 -> mainHandler.postDelayed({ harvestCookies(attempt + 1) }, 500)
                else -> {
                    // Cookie NAMES only, never values (iOS parity).
                    RunLog.warn(
                        "qishui",
                        "汽水PC客户端扫码已确认但没拿到 sessionid，cookie名=" +
                            harvested.map { it.first }.distinct().sorted()
                                .joinToString(","),
                    )
                    callback.onError("扫码已确认但没拿到登录态，请刷新二维码重试")
                }
            }
        }
    }

    companion object {
        const val JS_INTERFACE_NAME = "PinelySodaLogin"
        const val BASE_URL = "https://api.qishui.com/passport/"
        private val HARVEST_HOSTS = listOf(
            "api.qishui.com",
            "www.qishui.com",
            "qishui.douyin.com",
            "bff-pc.qishui.com",
            "douyin.com",
            "iesdouyin.com",
            "snssdk.com",
        )

        /**
         * Accurate 2046 copy: the challenge is raised by passport for
         * this account/device/IP, the QR is already dead, and there
         * is no in-app challenge page to complete (iOS has none
         * either) — so say what actually helps instead of implying
         * the Soda app is necessarily showing a verification prompt.
         */
        /**
         * A 2046 verify URL is only ever opened in the challenge
         * WebView when it is https on a ByteDance passport host —
         * the response is server-controlled, never trust it blindly.
         */
        fun isAllowedVerifyUrl(url: String): Boolean {
            val uri = runCatching { java.net.URI(url) }.getOrNull()
                ?: return false
            if (uri.scheme != "https") return false
            val host = uri.host?.lowercase() ?: return false
            return VERIFY_HOST_SUFFIXES.any {
                host == it || host.endsWith(".$it")
            }
        }

        /** Host+path only for logs; query carries the ticket. */
        fun verifyUrlForLog(url: String): String {
            val uri = runCatching { java.net.URI(url) }.getOrNull()
                ?: return "(无法解析)"
            return "https://${uri.host}${uri.path}"
        }

        private val VERIFY_HOST_SUFFIXES = listOf(
            "douyin.com", "qishui.com", "iesdouyin.com",
            "snssdk.com", "bytedance.com", "byteoversea.com",
            "zijieapi.com",
        )

        fun challenge2046Message(stage: String): String =
            "汽水在${stage}环节要求额外安全验证（2046），这张二维码已失效。" +
                "先打开汽水音乐 App 看有没有安全验证提示，有就完成它；" +
                "然后点「清隔离并换新PC设备重试」重新扫码。" +
                "反复出现多半是账号或当前网络被风控，换个网络或稍后再试。"

        /** User-facing message for a passport error_code, or null for 0. */
        fun messageForErrorCode(code: Int, stage: String): String? = when (code) {
            0 -> null
            2046 -> challenge2046Message(stage)
            2, 7 -> "汽水二维码已失效，请刷新二维码重试"
            else -> "汽水PC客户端${stage}失败（错误码：$code）"
        }

        /**
         * The in-page login script (official sdk-glue session + QR
         * get/poll), adapted from the iOS SodaPCLoginWebView page:
         * same protocol facts, bridge swapped to the Android
         * JavascriptInterface, plus explicit 2046 recognition.
         * The QR encodes scan_login with the token from
         * qrcode_index_url; polling uses the response token. The two
         * tickets must not be mixed up.
         */
        fun loginPageHtml(device: SodaSessionStore.PcDevice): String =
            PAGE_TEMPLATE
                .replace("__DEVICE_ID__", device.id)
                .replace("__INSTALL_ID__", device.install)

        private val PAGE_TEMPLATE = """
            <!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <title>登录汽水音乐</title></head><body><script>
            (function () {
              var api = 'https://api.qishui.com';
              var device = { id: '__DEVICE_ID__', install: '__INSTALL_ID__' };
              var post = function (msg) {
                window.PinelySodaLogin.postMessage(JSON.stringify(msg));
              };
              var delay = function (ms) {
                return new Promise(function (r) { setTimeout(r, ms); });
              };
              var cookie = function (name) {
                var parts = document.cookie.split(';');
                for (var i = 0; i < parts.length; i++) {
                  var p = parts[i].trim();
                  if (p.indexOf(name + '=') === 0) return p.slice(name.length + 1);
                }
                return '';
              };
              var traceBytes = new Uint8Array(4);
              crypto.getRandomValues(traceBytes);
              var trace = Array.from(traceBytes, function (v) {
                return v.toString(16).padStart(2, '0');
              }).join('');
              var portrait = (crypto.randomUUID ? crypto.randomUUID()
                : String(Date.now()) + Math.random()) + '.login';
              document.cookie = 'biz_trace_id=' + trace + ';path=/;Secure;SameSite=Lax';
              var sourceInfo = '';
              function request(path, fields, body, json) {
                var url = new URL(path, api);
                if (fields) Object.keys(fields).forEach(function (k) {
                  url.searchParams.set(k, fields[k]);
                });
                var headers = { Accept: 'application/json, text/javascript' };
                if (path.indexOf('/passport/') === 0) {
                  url.searchParams.set('p_zt', window['${'$'}SECURE_VERSION'] || '0');
                  url.searchParams.set('p_bd',
                    (window._sdkGlueVersionMap || {}).bdmsVersion || '0');
                  url.searchParams.set('request_host',
                    encodeURIComponent(location.origin));
                  url.searchParams.set('account_sdk_source_info', sourceInfo);
                  headers['x-tt-passport-csrf-token'] =
                    cookie('passport_csrf_token') ||
                    cookie('passport_csrf_token_default');
                  headers['x-tt-passport-verify-portrait'] = portrait;
                  headers['x-tt-passport-trace-id'] = trace;
                }
                if (body != null) {
                  headers['Content-Type'] = json
                    ? 'application/json'
                    : 'application/x-www-form-urlencoded';
                }
                var controller = new AbortController();
                var timer = setTimeout(function () { controller.abort(); }, 15000);
                return fetch(url.href, {
                  method: body == null ? 'GET' : 'POST',
                  credentials: 'include', redirect: 'error',
                  headers: headers, body: body, signal: controller.signal
                }).then(function (response) {
                  if (!response.ok) {
                    throw new Error('汽水登录接口暂时不可用（HTTP ' +
                      response.status + '）');
                  }
                  return response.text();
                }).then(function (text) {
                  if (text.length > 2 * 1024 * 1024) {
                    throw new Error('汽水登录响应过大');
                  }
                  return JSON.parse(text);
                }).finally(function () { clearTimeout(timer); });
              }
              // 2046 challenge extraction: passport's identity-
              // verification step may carry a verify URL / ways /
              // auth ticket in the response (official dialog turns
              // into 身份验证 and polls verify_auth_ticket until
              // check_qrconnect confirms). We surface any https URL
              // on a passport-ish field for the native challenge
              // WebView, plus a value-free SHAPE (key paths + types)
              // for the run log so the contract can be pinned from a
              // user log when no URL is offered.
              function challengeInfo(value) {
                var urlFields = ['verify_url', 'verification_url',
                  'verifyUrl', 'redirect_url', 'jump_url', 'auth_url',
                  'captcha_url', 'url'];
                var found = '', ways = '', hasTicket = false;
                var shape = [];
                function walk(node, path, depth) {
                  if (!node || typeof node !== 'object' || depth > 4) return;
                  Object.keys(node).slice(0, 40).forEach(function (k) {
                    var v = node[k];
                    var p = path ? path + '.' + k : k;
                    shape.push(p + ':' + (Array.isArray(v) ? 'array'
                      : typeof v));
                    if (!found && urlFields.indexOf(k) >= 0 &&
                        typeof v === 'string' &&
                        v.indexOf('https://') === 0) found = v;
                    if ((k === 'verify_way_name_list' ||
                         k === 'verify_ways' || k === 'verify_way') &&
                        typeof v === 'string') ways = v.slice(0, 120);
                    if (k.indexOf('auth_ticket') >= 0 && v) hasTicket = true;
                    walk(v, p, depth + 1);
                  });
                }
                walk(value, '', 0);
                return { url: found,
                  shape: shape.slice(0, 60).join(',') +
                    (ways ? ' ways=' + ways : '') +
                    ' authTicket=' + hasTicket };
              }
              function checked(value, stage) {
                var codes = [value && value.data && value.data.error_code,
                  value && value.error_code, value && value.status_code];
                var code = null;
                for (var i = 0; i < codes.length; i++) {
                  var n = Number(codes[i]);
                  if (Number.isFinite(n) && n !== 0) { code = n; break; }
                }
                if (code !== null || !value || value.message !== 'success') {
                  var err;
                  if (code === 2046) {
                    err = new Error('汽水要求额外安全验证（2046）');
                    err.sodaCode = 2046;
                    err.sodaStage = stage;
                    var desc = (value && value.data &&
                        value.data.description) ||
                      (value && value.description) || '';
                    err.sodaDescription = String(desc).slice(0, 200);
                    var info = challengeInfo(value);
                    err.sodaVerifyUrl = info.url;
                    err.sodaShape = info.shape;
                  } else if (code === 2 || code === 7) {
                    err = new Error('汽水二维码已失效，请刷新二维码重试');
                    err.sodaCode = code;
                  } else {
                    err = new Error('汽水PC客户端' + stage + '失败（错误码：' +
                      (code === null ? '未提供' : code) + '）');
                    err.sodaCode = code;
                  }
                  throw err;
                }
                return value.data;
              }
              function loadSDK() {
                return new Promise(function (resolve, reject) {
                  var script = document.createElement('script');
                  script.charset = 'utf-8';
                  script.src = 'https://lf-headquarters-speed.yhgfb-cn-static.com/obj/rc-client-security/web/glue/1.0.0.36/sdk-glue.js';
                  var timer = setTimeout(function () {
                    reject(new Error('汽水官方登录组件加载超时'));
                  }, 20000);
                  script.onload = function () { clearTimeout(timer); resolve(); };
                  script.onerror = function () {
                    clearTimeout(timer);
                    reject(new Error('汽水官方登录组件无法加载'));
                  };
                  document.head.appendChild(script);
                }).then(function () {
                  window._SdkGlueInit({
                    self: { aid: 386088, pageId: 24554 },
                    bdms: { aid: 386088, paths: ['/passport'] }
                  });
                  var deadline = Date.now() + 20000;
                  function wait() {
                    if (typeof (window.bdms || {}).init === 'function' &&
                        !(window._SdkGlueLoadingMap || {}).bdms) {
                      return Promise.resolve();
                    }
                    if (Date.now() > deadline) {
                      return Promise.reject(
                        new Error('汽水官方登录组件初始化超时'));
                    }
                    return delay(100).then(wait);
                  }
                  return wait();
                }).then(function () {
                  var info = {
                    hardwareConcurrency: navigator.hardwareConcurrency,
                    webdriver: navigator.webdriver === true,
                    plugins: (navigator.plugins || []).length,
                    innerHeight: innerHeight, innerWidth: innerWidth,
                    outerHeight: outerHeight, outerWidth: outerWidth,
                    notificationPermission:
                      (window.Notification || {}).permission || 'none',
                    request_host: location.host,
                    request_pathname: location.pathname,
                    browser: { t: String(Date.now()).split('').reverse().join('') }
                  };
                  sourceInfo = Array.from(
                    new TextEncoder().encode(JSON.stringify(info)),
                    function (v) { return (v ^ 5).toString(16); }).join('');
                  var options = {
                    aid: 386088, service: 'api.qishui.com', host: api,
                    unionHost: '', union: false, needFid: false, fid: '',
                    migrate_priority: 0
                  };
                  return request('/ttwid/check/', null,
                    JSON.stringify(options), true).then(function (state) {
                    if (!Number.isFinite(Number(state.status_code))) {
                      throw new Error('汽水浏览器会话初始化失败');
                    }
                    if (Number(state.status_code) > 1001) {
                      var next = Object.assign({}, options,
                        { migrate_info: state.migrate_info });
                      return request('/ttwid/register/', null,
                        JSON.stringify(next), true).then(function (reg) {
                        if (Number(reg.status_code) !== 0) {
                          throw new Error('汽水浏览器会话注册失败');
                        }
                      });
                    }
                  });
                });
              }
              function login() {
                return loadSDK().then(function () {
                  var common = {
                    aid: '386088', passport_jssdk_version: '2.4.13',
                    passport_jssdk_type: 'normal', is_from_ttaccountsdk: '1',
                    account_sdk_source: 'web', language: 'zh',
                    is_new_login: '1', is_from_iesaccountsaas: '1',
                    device_platform: 'PC', version_code: '3.7.0',
                    device_id: device.id, did: device.id,
                    install_id: device.install, iid: device.install,
                    biz_trace_id: trace, p_js_v: '2.4.13', p_js_t: 'pro',
                    p_ver: '1.0.29'
                  };
                  var extra = {
                    next: api, need_logo: 'false',
                    need_short_url: 'false', is_new_login: '1'
                  };
                  return request('/passport/web/get_qrcode/',
                    Object.assign({}, common, extra), undefined)
                  .then(function (value) {
                    var data = checked(value, '取码');
                    var original = new URL(data.qrcode_index_url);
                    var scanToken = original.searchParams.get('token');
                    if (original.origin !== 'https://bff-pc.qishui.com' ||
                        !scanToken || typeof data.token !== 'string') {
                      throw new Error('汽水返回的二维码无效');
                    }
                    var scan = new URL(
                      'https://bff-pc.qishui.com/light/invoke/scan_login');
                    scan.search = String(new URLSearchParams({
                      token: scanToken, os: 'Windows',
                      computer_name: 'Pinely'
                    })).replace(/\+/g, '%20');
                    post({ type: 'qr', url: scan.href });
                    var body = String(new URLSearchParams(
                      Object.assign({}, extra,
                        { is_frontier: 'true', token: data.token })));
                    var deadline = Date.now() + 210000;
                    var disconnects = 0;
                    var challengePosted = false;
                    function poll() {
                      if (Date.now() >= deadline) {
                        throw new Error('汽水二维码已过期，请刷新二维码重试');
                      }
                      return delay(2000).then(function () {
                        return request('/passport/web/check_qrconnect/',
                          common, body);
                      }).then(function (value) {
                        disconnects = 0;
                        var result = checked(value, '扫码轮询');
                        var state = String(result && result.status);
                        if (state === 'confirmed' || state === '3') {
                          post({ type: 'confirmed' });
                          return;
                        }
                        if (state === 'scanned' || state === '2') {
                          post({ type: 'status',
                            text: '已扫码，请在手机上确认', isError: false });
                          return poll();
                        }
                        if (state === 'new' || state === '1') return poll();
                        throw new Error('汽水二维码已失效，请刷新二维码重试');
                      }).catch(function (error) {
                        if (error && error.sodaCode === 2046) {
                          // Identity verification pending: surface
                          // the challenge once, then KEEP polling —
                          // once the user verifies (challenge page
                          // or Soda app), check_qrconnect flips to
                          // confirmed on this same token.
                          if (!challengePosted) {
                            challengePosted = true;
                            post({ type: 'challenge2046',
                              stage: error.sodaStage || '扫码轮询',
                              description: error.sodaDescription || '',
                              verifyUrl: error.sodaVerifyUrl || '',
                              shape: error.sodaShape || '' });
                          }
                          return delay(3000).then(poll);
                        }
                        if ((error instanceof TypeError ||
                             error.name === 'AbortError') &&
                            ++disconnects <= 2) {
                          return poll();
                        }
                        throw error;
                      });
                    }
                    return poll();
                  });
                });
              }
              login().catch(function (error) {
                if (error && error.sodaCode === 2046) {
                  post({ type: 'challenge2046',
                    stage: error.sodaStage || '',
                    description: error.sodaDescription || '',
                    verifyUrl: error.sodaVerifyUrl || '',
                    shape: error.sodaShape || '' });
                  return;
                }
                var message = /^汽水/.test(error.message || '')
                  ? error.message
                  : '汽水登录连接中断，请检查网络后刷新二维码重试';
                post({ type: 'error', text: message });
              });
            })();
            </script></body></html>
        """.trimIndent()
    }
}
