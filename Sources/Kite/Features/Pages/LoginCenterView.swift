import SwiftUI
#if os(iOS)
import CoreImage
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
        return "使用 QQ 或微信扫码登录"
    }

    private var qishuiSubtitle: LocalizedStringKey {
        guard platformAccounts.hasQishuiCookie else {
            return "汽水扫码或网页登录"
        }
        // Car-OAuth-only login (luna_* without sessionid) cannot
        // sync 我喜欢/歌单 — pc/me answers 1000016 — so say so
        // instead of a plain 已登录. Beta27 PC scan replaces it.
        let fields = PlatformAccountStore.cookieFields(
            PlatformAccountStore.storedQishuiCookie ?? "")
        if fields["sessionid"] == nil, fields["sessionid_ss"] == nil {
            return "已登录（旧车机登录，请用汽水扫码重新登录）"
        }
        return "已登录"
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
    @State private var channel: Channel = .qq

    private enum Channel: String, CaseIterable {
        case qq, wechat
        var title: LocalizedStringKey {
            self == .qq ? "QQ扫码" : "微信扫码"
        }
        var appName: String { self == .qq ? "QQ" : "微信" }
    }

    var body: some View {
        VStack(spacing: 20) {
            Picker("登录方式", selection: $channel) {
                ForEach(Channel.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 24)
            .onChange(of: channel) { _ in start() }

            Text(channel == .qq
                 ? "使用 QQ 扫码登录 QQ音乐"
                 : "使用微信扫码登录 QQ音乐")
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
                                Text("\(nickname)，请在 \(channel.appName) 上确认")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("请在 \(channel.appName) 上确认")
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
                    Text("打开 \(channel.appName)，扫一扫登录")
                case .scanned:
                    Text("等待 \(channel.appName) 确认…")
                case .expired:
                    Text("二维码已失效，请刷新")
                case .exchanging:
                    Text("正在完成登录…")
                case .success:
                    Text("登录成功！")
                case .failed(let message):
                    VStack(spacing: 10) {
                        Text(message).foregroundStyle(.red)
                        Button { start() } label: {
                            Text("重试")
                                .foregroundStyle(Theme.accent)
                        }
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
            Text("只有一台设备？截图二维码，到 \(channel.appName) 的扫一扫里选择相册识别，然后回到这里即可")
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
                if channel == .wechat {
                    try await runWeChat(client)
                    return
                }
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

    private func runWeChat(_ client: QQQRLoginClient) async throws {
        let (data, uuid) = try await client.fetchWeChatQRCode()
        guard !Task.isCancelled else { return }
        qrImage = PlatformImage(data: data)
        phase = .waiting
        var consecutiveErrors = 0
        while !Task.isCancelled {
            try await Task.sleep(for: .seconds(2))
            let status: QQQRLoginClient.WeChatPollStatus
            do {
                status = try await client.pollWeChat(uuid: uuid)
                consecutiveErrors = 0
            } catch {
                consecutiveErrors += 1
                if consecutiveErrors >= 10 { throw error }
                continue
            }
            switch status {
            case .waiting:
                if case .waiting = phase {} else { phase = .waiting }
            case .scanned:
                phase = .scanned(nil)
            case .expired, .refused:
                phase = .expired
                return
            case .confirmed(let code):
                phase = .exchanging
                let cookie = try await client.exchangeWeChatCode(code)
                try platformAccounts.saveQQCookie(cookie)
                phase = .success
                try? await Task.sleep(for: .seconds(0.8))
                dismiss()
                return
            }
        }
    }
}

// MARK: - 汽水音乐 sign-in (iOS)

#if os(iOS)
/// Soda sign-in. Beta27: 汽水扫码 is the PC client QR
/// (scan_login deep link, scanned with the Soda Music app,
/// yields a real PC session) replacing the car OAuth QR —
/// the car ticket never got full tracks (risk-gated mget,
/// preview-only search). 网页登录 stays as the web page
/// fallback. Both merge over the stored fields.
struct QishuiLoginView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case pc = "汽水扫码"
        case web = "网页登录"

        var id: String { rawValue }
    }

    @ObservedObject private var platformAccounts = PlatformAccountStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var detectedLogin = false
    @State private var saveError: String?
    @State private var saving = false
    @State private var mode: Mode = .pc
    @State private var qrImage: UIImage?
    @State private var qrToken: String?
    @State private var qrStatus = ""
    /// Beta18: risk-block / polling-failure status renders
    /// red and semibold — a plain secondary caption was how
    ///「扫了没反应」stayed invisible.
    @State private var qrStatusIsError = false
    /// Consecutive polling throws; surfaced after 3 instead
    /// of the old `try? … else { continue }` silence.
    @State private var consecutivePollFailures = 0
    @State private var finished = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $mode) {
                ForEach(Mode.allCases) { mode in
                    Text(LocalizedStringKey(mode.rawValue)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
            .padding(.top, 16)
            .padding(.bottom, 8)
            .onChange(of: mode) { newMode in
                saveError = nil
                finished = false
                if newMode == .web {
                    // Stop QR polling; the web view takes over.
                    qrToken = nil
                    qrImage = nil
                    checkCookies()
                } else {
                    Task { await loadQR() }
                }
            }
            if mode == .web {
                Text(detectedLogin ? "已检测到汽水登录态，点右上角「保存登录态」。保存后同步歌单，网页登录态也会参与播放取链。" : "网页端登录：在网页里完成登录后，点右上角「保存登录态」。保存后同步歌单，网页登录态也会参与播放取链。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                QishuiWebView(onNavigationFinished: checkCookies,
                              onLoadFailed: { saveError = $0 })
            } else {
                Spacer()
                if let qrImage {
                    Image(uiImage: qrImage)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: 220, height: 220)
                        .padding(12)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                } else {
                    ProgressView()
                        .frame(width: 220, height: 220)
                }
                Text("汽水扫码：请自备两台设备，用另一台设备的汽水音乐 App 扫码（PC 客户端登录，播放和歌单同步都靠它）。")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .padding(.top, 16)
                    .padding(.horizontal, 32)
                if !qrStatus.isEmpty {
                    Text(qrStatus)
                        .font(qrStatusIsError
                              ? .subheadline.weight(.semibold)
                              : .caption)
                        .foregroundStyle(qrStatusIsError
                                         ? Color.red : Color.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                        .padding(.horizontal, 32)
                }
                Button("刷新二维码") { Task { await loadQR() } }
                    .padding(.top, 16)
                Spacer()
            }
            if let saveError {
                Text(saveError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .navigationTitle("汽水音乐登录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if mode == .web {
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存登录态") {
                        save()
                    }
                    .disabled(saving)
                    .tint(Theme.specifiedBlue)
                }
            }
        }
        .task {
            if mode != .web { await loadQR() }
        }
        .task(id: qrToken) {
            guard qrToken != nil, mode != .web, !finished else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let token = qrToken else { continue }
                let status: SodaMusicClient.PCQRStatus
                do {
                    status = try await SodaMusicClient
                        .pcQRStatus(token: token)
                    consecutivePollFailures = 0
                } catch {
                    notePollFailure(error, channel: "汽水扫码")
                    continue
                }
                switch status {
                case .waiting: break
                case .scanned:
                    qrStatusIsError = false
                    qrStatus = String(localized: "已扫码，请在手机上确认")
                case .expired:
                    qrStatusIsError = false
                    qrStatus = String(localized: "二维码已失效，正在刷新…")
                    Task { await loadQR() }
                    return
                case .failed(let message):
                    qrStatusIsError = true
                    qrStatus = message
                    return
                case .confirmed(let header):
                    finished = true
                    qrStatus = String(localized: "已确认，正在保存登录态…")
                    do {
                        try saveMerged(header)
                        dismiss()
                    } catch {
                        finished = false
                        saveError = String(localized:
                            "扫码成功但保存登录态失败，请改用网页端登录")
                    }
                    return
                }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if mode == .web { checkCookies() }
            }
        }
    }

    /// Saves a fresh login header merged over the stored one,
    /// so a web session keeps the old luna_* car fields
    /// (and a car re-login keeps an existing sessionid).
    private func saveMerged(_ header: String) throws {
        // Beta18 multi-account: merging a NEW account's login
        // over the previous account's cookie mixed identities
        // (old uid_tt survived). Only carry luna_* car fields
        // across accounts; same account merges as before.
        let existing = PlatformAccountStore.storedQishuiCookie ?? ""
        let newFields = PlatformAccountStore.cookieFields(header)
        let sameAccount = !existing.isEmpty
            && PlatformAccountStore.qishuiAccountID(existing)
                == PlatformAccountStore.qishuiAccountID(header)
        let base: String
        if sameAccount {
            base = existing
        } else {
            let carFields = PlatformAccountStore
                .cookieFields(existing)
                .filter { $0.key.hasPrefix("luna_") }
            base = carFields.keys.sorted()
                .map { "\($0)=\(carFields[$0] ?? "")" }
                .joined(separator: "; ")
        }
        let merged = PlatformAccountStore.mergedQishuiCookie(
            existing: base, refreshed: newFields)
        try platformAccounts.saveQishuiCookie(merged)
    }

    /// Beta18: one polling throw — logged every time, shown
    /// in red from the 3rd consecutive failure on. Polling
    /// continues (a transient network drop recovers), but it
    /// is never silent again.
    private func notePollFailure(_ error: Error, channel: String) {
        consecutivePollFailures += 1
        RunLogStore.shared.log(
            "\(channel)轮询失败（连续第\(consecutivePollFailures)次）："
            + error.localizedDescription,
            level: .warning, category: "qishui")
        if consecutivePollFailures >= 3 {
            qrStatusIsError = true
            qrStatus = String(
                format: String(localized:
                    "扫码状态查询连续失败 %lld 次（%@），还在重试；如一直失败请点刷新二维码或改用网页端登录"),
                Int64(consecutivePollFailures),
                error.localizedDescription)
        }
    }

    @discardableResult
    private func loadQR() async -> Bool {
        qrStatus = ""
        qrStatusIsError = false
        consecutivePollFailures = 0
        saveError = nil
        finished = false
        qrImage = nil
        do {
            let qr = try await SodaMusicClient.pcQRCode()
            qrImage = Self.qrImage(for: qr.scanURL)
            qrToken = qr.token
            return qrImage != nil
        } catch {
            qrStatusIsError = true
            qrStatus = String(localized: "二维码获取失败，点刷新重试或改用网页端登录")
            return false
        }
    }

    /// Renders the PC scan_login deep link locally — the
    /// passport response image points at the generic SDK
    /// flow, not the Soda app scan entry.
    private static func qrImage(for url: URL) -> UIImage? {
        let filter = CIFilter(name: "CIQRCodeGenerator")
        filter?.setValue(Data(url.absoluteString.utf8),
                         forKey: "inputMessage")
        filter?.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter?.outputImage else { return nil }
        let scaled = output.transformed(
            by: CGAffineTransform(scaleX: 12, y: 12))
        guard let cg = CIContext().createCGImage(
            scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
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
                    try saveMerged(header)
                    dismiss()
                } catch {
                    saveError = String(
                        localized: "还没检测到登录态，请先在网页里完成登录再保存")
                }
            }
        }
    }
}

private struct QishuiWebView: UIViewRepresentable {
    var onNavigationFinished: () -> Void
    var onLoadFailed: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onNavigationFinished: onNavigationFinished,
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
        // Official Luna web client; tap 登录 there for the Soda
        // desktop QR, scanned with the Soda Music app on a
        // second device.
        webView.customUserAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
            + "AppleWebKit/537.36 (KHTML, like Gecko) "
            + "Chrome/120.0 Safari/537.36"
        if let url = URL(string: "https://sso.douyin.com/?aid=386088&service=https%3A%2F%2Fwww.qishui.com") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onNavigationFinished = onNavigationFinished
        context.coordinator.onLoadFailed = onLoadFailed
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onNavigationFinished: () -> Void
        var onLoadFailed: (String) -> Void

        init(onNavigationFinished: @escaping () -> Void,
             onLoadFailed: @escaping (String) -> Void) {
            self.onNavigationFinished = onNavigationFinished
            self.onLoadFailed = onLoadFailed
        }

        func webView(_ webView: WKWebView,
                     didFinish navigation: WKNavigation!) {
            onNavigationFinished()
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
