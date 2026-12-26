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
/// Soda sign-in. Beta31: 汽水扫码 is the PC client QR done
/// inside an isolated WKWebView running the official
/// security SDK (ttwid + bdms), because manual HTTP
/// polling answered error_code=7 after every scan
/// (Beta27-30). The QR encodes scan_login with the
/// qrcode_index_url token; polling inside the page uses
/// the response token. 网页登录 stays as fallback.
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
    @State private var qrSessionID = UUID()
    @State private var pcDevice: SodaMusicClient.PCDevice?
    @State private var qrStatus = ""
    /// Beta18: risk-block / polling-failure status renders
    /// red and semibold — a plain secondary caption was how
    ///「扫了没反应」stayed invisible.
    @State private var qrStatusIsError = false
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
                    qrImage = nil
                    pcDevice = nil
                    checkCookies()
                } else {
                    Task { await startPCLogin() }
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
                // Isolated SDK web view driving the PC QR
                // flow; native UI renders the QR it posts.
                if let pcDevice {
                    SodaPCLoginWebView(
                        device: pcDevice,
                        onQR: { url in
                            qrImage = Self.qrImage(for: url)
                            qrStatus = ""
                            qrStatusIsError = false
                            RunLogStore.shared.log(
                                "汽水PC客户端二维码已生成（官方安全SDK会话）",
                                category: "qishui")
                        },
                        onStatus: { text, isError in
                            qrStatus = text
                            qrStatusIsError = isError
                        },
                        onConfirmed: { header in
                            guard !finished else { return }
                            finished = true
                            qrStatus = String(localized:
                                "已确认，正在保存登录态…")
                            RunLogStore.shared.log(
                                "汽水PC客户端扫码已确认，登录态已保存",
                                category: "qishui")
                            do {
                                try saveMerged(header)
                                dismiss()
                            } catch {
                                finished = false
                                saveError = String(localized:
                                    "扫码成功但保存登录态失败，请改用网页端登录")
                            }
                        },
                        onError: { message in
                            qrStatusIsError = true
                            qrStatus = message
                            RunLogStore.shared.log(
                                message, level: .warning,
                                category: "qishui")
                        })
                    .id(qrSessionID)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                }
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
                Text("汽水扫码：请自备两台设备，用另一台设备的汽水音乐 App 扫码（PC客户端登录，播放和歌单同步都靠它）。")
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
                Button("刷新二维码") { Task { await startPCLogin() } }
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
            if mode != .web { await startPCLogin() }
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

    private func startPCLogin() async {
        qrStatus = ""
        qrStatusIsError = false
        saveError = nil
        finished = false
        qrImage = nil
        pcDevice = nil
        qrSessionID = UUID()
        do {
            pcDevice = try await SodaMusicClient.pcDevice()
        } catch {
            qrStatusIsError = true
            qrStatus = String(localized:
                "二维码获取失败，点刷新重试或改用网页端登录")
            RunLogStore.shared.log(
                "汽水PC客户端设备注册失败："
                + error.localizedDescription,
                level: .warning, category: "qishui")
        }
    }

    /// Renders the scan_login URL the SDK page posts.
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

/// Beta31: isolated WKWebView running the official Soda
/// security SDK (sdk-glue + ttwid + bdms) and completing
/// the PC passport QR flow from inside the browser
/// session — manual HTTP polling answered error_code=7
/// after every scan because it lacked that session.
/// Protocol facts checked against the MIT
/// xTreeRoot/mygo-music-soda 0.4.x login page and the
/// official SodaMusic 3.7.0 login component; this page
/// is an independent implementation. The QR URL and
/// status come back over a message handler; on
/// confirmation the session cookies are harvested from
/// this web view's own non-persistent store.
private struct SodaPCLoginWebView: UIViewRepresentable {
    var device: SodaMusicClient.PCDevice
    var onQR: (URL) -> Void
    var onStatus: (String, Bool) -> Void
    var onConfirmed: (String) -> Void
    var onError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onQR: onQR, onStatus: onStatus,
                    onConfirmed: onConfirmed, onError: onError)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(
            context.coordinator, name: "pinelySodaLogin")
        let webView = WKWebView(frame: .zero,
                                configuration: configuration)
        webView.customUserAgent = SodaMusicClient.pcUserAgent
        webView.loadHTMLString(
            Self.html(device: device),
            baseURL: URL(string: "https://api.qishui.com/passport/"))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onQR = onQR
        context.coordinator.onStatus = onStatus
        context.coordinator.onConfirmed = onConfirmed
        context.coordinator.onError = onError
    }

    static func dismantleUIView(
        _ webView: WKWebView, coordinator: Coordinator
    ) {
        webView.stopLoading()
        webView.configuration.userContentController
            .removeScriptMessageHandler(
                forName: "pinelySodaLogin")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var onQR: (URL) -> Void
        var onStatus: (String, Bool) -> Void
        var onConfirmed: (String) -> Void
        var onError: (String) -> Void
        private var confirmed = false

        init(onQR: @escaping (URL) -> Void,
             onStatus: @escaping (String, Bool) -> Void,
             onConfirmed: @escaping (String) -> Void,
             onError: @escaping (String) -> Void) {
            self.onQR = onQR
            self.onStatus = onStatus
            self.onConfirmed = onConfirmed
            self.onError = onError
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String
            else { return }
            switch type {
            case "qr":
                if let raw = body["url"] as? String,
                   let url = URL(string: raw) {
                    onQR(url)
                }
            case "status":
                onStatus(body["text"] as? String ?? "",
                         body["isError"] as? Bool ?? false)
            case "confirmed":
                guard !confirmed else { return }
                confirmed = true
                harvestCookies(
                    from: message.webView, attempt: 0)
            case "error":
                onError(body["text"] as? String
                    ?? String(localized: "汽水扫码登录失败，请刷新二维码重试"))
            default:
                break
            }
        }

        /// Confirmation sets sessionid in this store; give
        /// the cookie write a few retries to land.
        private func harvestCookies(
            from webView: WKWebView?, attempt: Int
        ) {
            guard let store = webView?.configuration
                .websiteDataStore.httpCookieStore else {
                onError(String(localized:
                    "扫码已确认但没拿到登录态，请刷新二维码重试"))
                return
            }
            store.getAllCookies { [weak self] cookies in
                let header = PlatformAccountStore
                    .qishuiCookieHeader(from: cookies.map {
                        (name: $0.name, value: $0.value,
                         domain: $0.domain)
                    })
                let fields = PlatformAccountStore
                    .cookieFields(header)
                DispatchQueue.main.async {
                    guard let self else { return }
                    if fields["sessionid"] != nil
                        || fields["sessionid_ss"] != nil {
                        self.onConfirmed(header)
                    } else if attempt < 5 {
                        DispatchQueue.main.asyncAfter(
                            deadline: .now() + 0.5
                        ) {
                            self.harvestCookies(
                                from: webView,
                                attempt: attempt + 1)
                        }
                    } else {
                        RunLogStore.shared.log(
                            "汽水PC客户端扫码已确认但没拿到 sessionid，cookie名="
                            + cookies.map(\.name).sorted()
                                .joined(separator: ","),
                            level: .warning, category: "qishui")
                        self.onError(String(localized:
                            "扫码已确认但没拿到登录态，请刷新二维码重试"))
                    }
                }
            }
        }
    }

    private static func html(
        device: SodaMusicClient.PCDevice
    ) -> String {
        pageTemplate
            .replacingOccurrences(
                of: "__DEVICE_ID__", with: device.id)
            .replacingOccurrences(
                of: "__INSTALL_ID__", with: device.install)
    }

    private static let pageTemplate = #"""
    <!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>登录汽水音乐</title></head><body><script>
    (function () {
      var api = 'https://api.qishui.com';
      var device = { id: '__DEVICE_ID__', install: '__INSTALL_ID__' };
      var post = function (msg) {
        window.webkit.messageHandlers.pinelySodaLogin.postMessage(msg);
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
      var portrait = crypto.randomUUID() + '.login';
      document.cookie = 'biz_trace_id=' + trace + ';path=/;Secure;SameSite=Lax';
      var sourceInfo = '';
      function request(path, fields, body, json) {
        var url = new URL(path, api);
        if (fields) Object.keys(fields).forEach(function (k) {
          url.searchParams.set(k, fields[k]);
        });
        var headers = { Accept: 'application/json, text/javascript' };
        if (path.indexOf('/passport/') === 0) {
          url.searchParams.set('p_zt', window.$SECURE_VERSION || '0');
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
          throw new Error('汽水PC客户端' + stage + '失败（错误码：' +
            (code === null ? '未提供' : code) + '）');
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
        var message = /^汽水/.test(error.message || '')
          ? error.message
          : '汽水登录连接中断，请检查网络后刷新二维码重试';
        post({ type: 'error', text: message });
      });
    })();
    </script></body></html>
    """#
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
