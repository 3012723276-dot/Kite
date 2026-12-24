import SwiftUI
#if os(iOS)
import WebKit
#endif

/// 登录音乐账号 — one entry for every platform account (iOS).
/// NetEase reuses the existing `LoginSheet` (QR + SMS), QQ Music uses
/// the ptlogin QR flow, and 汽水音乐 signs in through its web page
/// (Douyin account) since it has no public QR API.
struct LoginCenterView: View {
    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var platformAccounts = PlatformAccountStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        LoginSheet()
                    } label: {
                        row(icon: "music.note",
                            title: "网易云音乐",
                            subtitle: neteaseSubtitle)
                    }
                    NavigationLink {
                        QQQRLoginView()
                    } label: {
                        row(icon: "q.circle.fill",
                            title: "QQ音乐",
                            subtitle: qqSubtitle)
                    }
                    #if os(iOS)
                    NavigationLink {
                        QishuiLoginView()
                    } label: {
                        row(icon: "drop.fill",
                            title: "汽水音乐",
                            subtitle: qishuiSubtitle)
                    }
                    #endif
                } footer: {
                    Text("登录态只保存在本机钥匙串，不会上传，也不会提供给插件")
                }
            }
            .navigationTitle("登录音乐账号")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private var neteaseSubtitle: LocalizedStringKey {
        if account.isLoggedIn, let profile = account.profile {
            return "已登录 · \(profile.nickname)"
        }
        return "扫码或手机验证码登录"
    }

    private var qqSubtitle: LocalizedStringKey {
        if platformAccounts.hasQQCookie {
            if let uin = platformAccounts.qqUin {
                return "已登录 · QQ号 \(uin)"
            }
            return "已登录"
        }
        return "使用 QQ 扫码登录"
    }

    private var qishuiSubtitle: LocalizedStringKey {
        platformAccounts.hasQishuiCookie
            ? "已登录" : "使用抖音账号扫码或验证码登录"
    }

    private func row(icon: String, title: LocalizedStringKey,
                     subtitle: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundStyle(Theme.updateBlue)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - QQ Music QR login

struct QQQRLoginView: View {
    private enum Phase: Equatable {
        case loading
        case waiting
        case scanned(String?)
        case expired
        case exchanging
        case success
        case failed(String)
    }

    @ObservedObject private var platformAccounts = PlatformAccountStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .loading
    @State private var qrImage: PlatformImage?
    @State private var pollTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 20) {
            Text("使用 QQ 扫码登录 QQ音乐")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.white)
                    .frame(width: 208, height: 208)
                    .shadow(color: .black.opacity(0.12), radius: 12, y: 4)

                if let qrImage {
                    Image(platformImage: qrImage)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: 180, height: 180)
                        .blur(radius: overlayVisible ? 3 : 0)
                } else {
                    ProgressView()
                }

                if overlayVisible {
                    VStack(spacing: 10) {
                        switch phase {
                        case .expired:
                            Image(systemName: "arrow.clockwise.circle.fill")
                                .font(.system(size: 34))
                                .foregroundStyle(Theme.updateBlue)
                            Text("二维码已失效")
                                .font(.system(size: 12, weight: .medium))
                            Button("刷新") { start() }
                                .buttonStyle(.borderedProminent)
                                .tint(Theme.updateBlue)
                                .controlSize(.small)
                        case .scanned(let nickname):
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 34))
                                .foregroundStyle(.green)
                            Text("已扫码")
                                .font(.system(size: 13, weight: .semibold))
                            if let nickname {
                                Text("\(nickname)，请在 QQ 上确认")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("请在 QQ 上确认")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        default:
                            EmptyView()
                        }
                    }
                    .padding(12)
                    .background(.regularMaterial,
                                in: RoundedRectangle(cornerRadius: 10,
                                                     style: .continuous))
                }
            }

            Group {
                switch phase {
                case .loading:
                    Text("正在获取二维码…")
                case .waiting:
                    Text("打开 QQ，扫一扫登录")
                case .scanned:
                    Text("等待 QQ 确认…")
                case .expired:
                    Text("二维码已失效，请刷新")
                case .exchanging:
                    Text("正在完成登录…")
                case .success:
                    Text("登录成功！")
                case .failed(let message):
                    VStack(spacing: 10) {
                        Text(message).foregroundStyle(.red)
                        Button("重试") { start() }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.specifiedBlue)
                            .controlSize(.small)
                    }
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)

            #if os(iOS)
            Text("只有一台设备？截图二维码，到 QQ 的扫一扫里选择相册识别，然后回到这里即可")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            #endif

            Spacer()
        }
        .padding(.top, 24)
        .navigationTitle("QQ音乐扫码登录")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear { start() }
        .onDisappear { pollTask?.cancel() }
    }

    private var overlayVisible: Bool {
        switch phase {
        case .expired, .scanned: return true
        default: return false
        }
    }

    private func start() {
        pollTask?.cancel()
        phase = .loading
        qrImage = nil
        pollTask = Task {
            let client = QQQRLoginClient()
            do {
                let (data, qrsig) = try await client.fetchQRCode()
                guard !Task.isCancelled else { return }
                qrImage = PlatformImage(data: data)
                phase = .waiting

                var consecutiveErrors = 0
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(2))
                    let status: QQQRLoginClient.PollStatus
                    do {
                        status = try await client.poll(qrsig: qrsig)
                        consecutiveErrors = 0
                    } catch {
                        consecutiveErrors += 1
                        if consecutiveErrors >= 10 { throw error }
                        continue
                    }
                    switch status {
                    case .waiting:
                        if case .waiting = phase {} else { phase = .waiting }
                    case .scanned(let nickname):
                        phase = .scanned(nickname)
                    case .expired:
                        phase = .expired
                        return
                    case .failed(let message):
                        phase = .failed(message)
                        return
                    case .success(let jumpURL, _):
                        phase = .exchanging
                        let cookie = try await client.exchangeCookie(
                            jumpURL: jumpURL)
                        try platformAccounts.saveQQCookie(cookie)
                        phase = .success
                        try? await Task.sleep(for: .seconds(0.8))
                        dismiss()
                        return
                    }
                }
            } catch {
                if !Task.isCancelled {
                    phase = .failed(error.localizedDescription)
                }
            }
        }
    }
}

// MARK: - 汽水音乐 web sign-in (iOS)

#if os(iOS)
/// 汽水 has no public QR API, so sign-in happens on its web page
/// (Douyin account QR / SMS). On save, the session cookie is read
/// from the web view's data store into the Keychain. This preserves
/// the login state only — scene playlists still come from the
/// existing NetEase/QQ shelves, not a 汽水 catalog API.
struct QishuiLoginView: View {
    @ObservedObject private var platformAccounts = PlatformAccountStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var detectedLogin = false
    @State private var saveError: String?
    @State private var saving = false
    @State private var loginTab: QishuiLoginTab = .sms

    var body: some View {
        VStack(spacing: 0) {
            Text(detectedLogin ? "已检测到抖音登录态，点右上角「保存登录态」完成汽水音乐登录。" : "已改用抖音主站登录页（不是抖音精选）。用手机号验证码登录，验证码后按提示输入密码验证即可，不用扫码，一台手机能走完。登录后点右上角「保存登录态」。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let saveError {
                Text(saveError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Picker("登录方式", selection: $loginTab) {
                Text("密码登录").tag(QishuiLoginTab.password)
                Text("验证码登录").tag(QishuiLoginTab.sms)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            QishuiWebView(tab: loginTab,
                          onNavigationFinished: checkCookies,
                          onLoadFailed: { saveError = $0 })
        }
        .navigationTitle("汽水音乐登录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "保存中…" : "保存登录态") {
                    save()
                }
                .disabled(saving)
                .tint(Theme.specifiedBlue)
            }
        }
        .onAppear { checkCookies() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                checkCookies()
            }
        }
    }

    private func checkCookies() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let header = PlatformAccountStore.qishuiCookieHeader(
                from: cookies.map {
                    (name: $0.name, value: $0.value, domain: $0.domain)
                })
            DispatchQueue.main.async {
                detectedLogin =
                    PlatformAccountStore.isPlausibleQishuiCookie(header)
            }
        }
    }

    private func save() {
        saving = true
        saveError = nil
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let header = PlatformAccountStore.qishuiCookieHeader(
                from: cookies.map {
                    (name: $0.name, value: $0.value, domain: $0.domain)
                })
            DispatchQueue.main.async {
                saving = false
                do {
                    try platformAccounts.saveQishuiCookie(header)
                    dismiss()
                } catch {
                    saveError = String(
                        localized: "还没检测到登录态，请先在网页里完成登录再保存")
                }
            }
        }
    }
}

/// Which tab of the Douyin passport login page to open. SMS
/// first: on the main-site login page the step after the SMS
/// code is password verification, not a QR scan, so a single
/// device can finish (user-confirmed; the 精选 feed's login
/// demanded an unscannable QR second verification instead).
private enum QishuiLoginTab: Equatable {
    case password
    case sms

    var label: String {
        switch self {
        case .password: return "密码登录"
        case .sms: return "验证码登录"
        }
    }
}

private struct QishuiWebView: UIViewRepresentable {
    var tab: QishuiLoginTab
    var onNavigationFinished: () -> Void
    var onLoadFailed: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(tab: tab,
                    onNavigationFinished: onNavigationFinished,
                    onLoadFailed: onLoadFailed)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        // Desktop UA must pair with desktop content mode, or the
        // Douyin web shell renders a blank page at phone width
        // (Beta9: white page, no login entry).
        configuration.defaultWebpagePreferences
            .preferredContentMode = .desktop
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        // Douyin's own passport login page (sso.douyin.com), not
        // the www front page: www client-side redirects to the
        // 精选 (jingxuan) feed, whose login risk control then
        // demands a QR second verification after SMS sign-in —
        // unscannable on a single device. The passport page is
        // the main-site login entry (扫码 / 验证码 / 密码 tabs)
        // and sets the same session cookies SodaMusicClient
        // attaches. qishui.douyin.com only serves a download
        // landing page, so it is not an entry either.
        webView.customUserAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
            + "AppleWebKit/537.36 (KHTML, like Gecko) "
            + "Chrome/120.0 Safari/537.36"
        if let url = URL(string: "https://sso.douyin.com/") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onNavigationFinished = onNavigationFinished
        context.coordinator.onLoadFailed = onLoadFailed
        if context.coordinator.tab != tab {
            context.coordinator.tab = tab
            context.coordinator.openLoginTab(in: webView)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var tab: QishuiLoginTab
        var onNavigationFinished: () -> Void
        var onLoadFailed: (String) -> Void

        init(tab: QishuiLoginTab,
             onNavigationFinished: @escaping () -> Void,
             onLoadFailed: @escaping (String) -> Void) {
            self.tab = tab
            self.onNavigationFinished = onNavigationFinished
            self.onLoadFailed = onLoadFailed
        }

        func webView(_ webView: WKWebView,
                     didFinish navigation: WKNavigation!) {
            onNavigationFinished()
            openLoginTab(in: webView)
        }

        /// Best effort: switch the passport login page to the
        /// chosen tab (SMS by default — on the main-site page
        /// the follow-up verification is a password prompt, so
        /// one device can finish; the login QR cannot be
        /// recognised from a screenshot either). There is no documented URL
        /// parameter for the tab, so poll the DOM briefly and
        /// click by visible label; if the page shape changes
        /// this silently does nothing and the user can tap the
        /// tab on the page itself.
        func openLoginTab(in webView: WKWebView) {
            guard webView.url?.host?.hasSuffix("douyin.com") == true
            else { return }
            let script = """
            (function () {
              window.__kiteLoginTab = '\(tab.label)';
              var tries = 0;
              var timer = setInterval(function () {
                tries += 1;
                if (tries > 30) { clearInterval(timer); return; }
                var els = Array.prototype.slice.call(
                  document.querySelectorAll('button, a, div, span, li'));
                function visible(el) {
                  var r = el.getBoundingClientRect();
                  return r.width > 0 && r.height > 0;
                }
                function exact(text) {
                  return els.filter(function (el) {
                    return visible(el) &&
                      (el.textContent || '').trim() === text;
                  });
                }
                var target = exact(window.__kiteLoginTab);
                if (target.length) { target[0].click(); }
                var phone = document.querySelector(
                  'input[placeholder*="手机号"], input[type="tel"], input[type="password"]');
                if (phone && visible(phone) && target.length) {
                  clearInterval(timer); return;
                }
                var login = exact('登录').filter(function (el) {
                  var r = el.getBoundingClientRect();
                  return r.top < 160 && r.left > window.innerWidth / 2;
                });
                if (login.length) login[0].click();
              }, 500);
            })();
            """
            webView.evaluateJavaScript(script, completionHandler: nil)
        }

        func webView(_ webView: WKWebView,
                     didFail navigation: WKNavigation!,
                     withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            report(error)
        }

        private func report(_ error: Error) {
            // Our own policy cancellations surface as -999; ignore.
            guard (error as NSError).code != NSURLErrorCancelled
            else { return }
            onLoadFailed(String(
                format: String(localized: "抖音网页加载失败（%@），请检查网络后重试"),
                error.localizedDescription))
        }

        /// Keep the sign-in inside the web view: app-download and
        /// App Store jumps are dead ends here.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            let url = navigationAction.request.url
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            if isMainFrame,
               navigationAction.navigationType == .linkActivated,
               let host = url?.host,
               host == "apps.apple.com"
                || (url?.path.contains("/download") ?? false) {
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}
#endif
