package dev.yuxinqiao.kumone.data.soda

import android.annotation.SuppressLint
import android.os.Handler
import android.os.Looper
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import dev.yuxinqiao.kumone.data.userFacingMessage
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
 * non-persistent data store analogue). A previous account's session can
 * therefore never be harvested as this login's result. On confirmation
 * the session cookies are harvested from CookieManager and MUST contain
 * sessionid/sessionid_ss, otherwise it is an error, not a login.
 *
 * error_code 2046 (extra security verification) is recognised in-page
 * and reported via [SodaLoginCallback.onChallenge2046]; there is no
 * challenge page implementation — the user verifies in the Soda app.
 */
interface SodaLoginCallback {
    /** QR content URL to render for the Soda app to scan. */
    fun onQr(url: String)

    /** Human status line, e.g. 已扫码，请在手机上确认. */
    fun onStatus(text: String, isError: Boolean)

    /** Harvested Cookie header containing sessionid/sessionid_ss. */
    fun onConfirmed(cookieHeader: String)

    fun onError(message: String)

    /** error_code 2046: verify inside the Soda app first, then retry. */
    fun onChallenge2046() {
        onError("汽水要求额外安全验证，请先在汽水音乐 App 里完成验证后重试")
    }
}

class SodaPcLoginHelper(private val http: SodaHttp) {

    private val mainHandler = Handler(Looper.getMainLooper())
    private var bridge: Bridge? = null

    /**
     * Registers/reuses the PC device on a background thread, then
     * configures + loads [webView] on the main thread. Safe to call
     * from any thread.
     */
    fun start(webView: WebView, callback: SodaLoginCallback) {
        Thread {
            val device = try {
                http.pcDevice()
            } catch (e: Exception) {
                mainHandler.post {
                    callback.onError(
                        userFacingMessage(e, "汽水PC客户端设备注册失败，请重试"),
                    )
                }
                return@Thread
            }
            mainHandler.post { configureAndLoad(webView, device, callback) }
        }.apply { isDaemon = true }.start()
    }

    /**
     * Configures [webView] (Windows Chrome UA, JS + DOM storage, third-
     * party cookies for the SDK session), wipes cookies/cache/storage,
     * then loads the SDK login page. Must be called on the main thread.
     * The page itself is invisible plumbing; the UI renders the QR from
     * [SodaLoginCallback.onQr] and may keep the WebView hidden.
     */
    @SuppressLint("SetJavaScriptEnabled")
    fun configureAndLoad(
        webView: WebView,
        device: SodaSessionStore.PcDevice,
        callback: SodaLoginCallback,
    ) {
        detach(webView)
        val newBridge = Bridge(webView, callback)
        bridge = newBridge
        with(webView.settings) {
            javaScriptEnabled = true
            domStorageEnabled = true
            userAgentString = SodaHttp.PC_USER_AGENT
            loadsImagesAutomatically = false
            mediaPlaybackRequiresUserGesture = true
        }
        webView.webViewClient = WebViewClient()
        webView.addJavascriptInterface(newBridge, JS_INTERFACE_NAME)
        webView.clearCache(true)
        webView.clearHistory()
        webView.clearFormData()
        try {
            WebStorage.getInstance().deleteAllData()
        } catch (_: Exception) {
            // Best-effort isolation; cookie wipe below is the critical part.
        }
        val cookieManager = CookieManager.getInstance()
        cookieManager.setAcceptCookie(true)
        cookieManager.setAcceptThirdPartyCookies(webView, true)
        // Fresh jar per QR so a previous account's session can never be
        // harvested as this login's result.
        cookieManager.removeAllCookies {
            cookieManager.flush()
            webView.loadDataWithBaseURL(
                BASE_URL,
                loginPageHtml(device),
                "text/html",
                "UTF-8",
                null,
            )
        }
    }

    /** Stops the page and removes the JS bridge. Call when leaving login UI. */
    fun detach(webView: WebView) {
        bridge?.cancelled = true
        bridge = null
        try {
            webView.stopLoading()
            webView.removeJavascriptInterface(JS_INTERFACE_NAME)
        } catch (_: Exception) {
            // WebView may already be destroyed by the UI layer.
        }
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
                "challenge2046" -> mainHandler.post {
                    if (!cancelled) callback.onChallenge2046()
                }
                "error" -> {
                    val text = message.optString("text")
                        .ifEmpty { "汽水扫码登录失败，请刷新二维码重试" }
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
                SodaSessionStore.hasSession(header) -> callback.onConfirmed(header)
                attempt < 5 -> mainHandler.postDelayed({ harvestCookies(attempt + 1) }, 500)
                else -> callback.onError("扫码已确认但没拿到登录态，请刷新二维码重试")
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

        /** User-facing message for a passport error_code, or null for 0. */
        fun messageForErrorCode(code: Int, stage: String): String? = when (code) {
            0 -> null
            2046 -> "汽水要求额外安全验证，请先在汽水音乐 App 里完成验证后重试"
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
                    err = new Error('汽水要求额外安全验证，请先在汽水音乐 App 里完成验证后重试');
                    err.sodaCode = 2046;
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
                      }, function (error) {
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
                  post({ type: 'challenge2046' });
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
