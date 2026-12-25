#if os(iOS)
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Free backend (FormSubmit -> author's mailbox)
//
// No server of our own: submissions POST to FormSubmit's free relay,
// which forwards them as email to the author's Gmail. The very first
// submission triggers a one-time activation email to that mailbox;
// until the author clicks it, FormSubmit holds the messages. That is
// the price of free — the UI therefore never promises delivery, it
// only reports whether the relay accepted the POST.
enum SupportBackend {
    static let mailbox = "zzh3012723276@gmail.com"
    static let usdtAddress = "TXdSsrdn1dSqbfXipB8wwKUUtyJkyivbf3"
    // FormSubmit rejects requests without a Referer header, so both
    // submissions identify the project page as their origin.
    private static let referer = "https://github.com/3012723276-dot/Pinely"

    enum BackendError: LocalizedError {
        case rejected(Int)
        case rejectedMessage(String)
        var errorDescription: String? {
            switch self {
            case .rejected(let code):
                return String(localized: "提交失败（\(code)），请稍后再试，或通过 Telegram / Email 联系作者")
            case .rejectedMessage(let message):
                return String(localized: "提交失败：\(message)，请稍后再试，或通过 Telegram / Email 联系作者")
            }
        }
    }

    /// FormSubmit answers HTTP 200 even when it refuses a submission
    /// (missing Referer, captcha challenge, unactivated mailbox, …),
    /// so the status code alone proves nothing. Only a JSON body with
    /// `success == "true"` counts as accepted; anything else surfaces
    /// the relay's own `message` instead of a false success.
    private static func validate(data: Data, response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if (200..<300).contains(status), object?["success"] as? String == "true" {
            return
        }
        if let message = object?["message"] as? String,
           !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw BackendError.rejectedMessage(message)
        }
        throw BackendError.rejected(status)
    }

    /// Alipay red-packet code + optional note, as JSON via the ajax relay.
    static func submitAlipayCode(_ code: String, note: String) async throws {
        let url = URL(string: "https://formsubmit.co/ajax/\(mailbox)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        let payload: [String: String] = [
            "_subject": "Pinely 支付宝红包口令赞赏",
            "_template": "table",
            "_captcha": "false",
            "支付宝红包口令": code,
            "备注": note.isEmpty ? "（无）" : note,
            "设备": DeviceInfo.modelIdentifier,
            "系统": DeviceInfo.systemVersion,
            "Pinely版本": DeviceInfo.appVersion,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(data: data, response: response)
    }

    struct Attachment {
        var filename: String
        var mimeType: String
        var data: Data
    }

    /// Bug report with optional screenshots / files, multipart so the
    /// relay can attach them to the forwarded email. Goes through the
    /// ajax endpoint like the Alipay code: the plain endpoint answers
    /// with an HTML captcha / thank-you page instead of JSON, which
    /// both drops the submission and hides the failure.
    static func submitBugReport(fields: [(String, String)],
                                attachments: [Attachment]) async throws {
        let url = URL(string: "https://formsubmit.co/ajax/\(mailbox)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        let boundary = "PinelyBoundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)",
                         forHTTPHeaderField: "Content-Type")
        var body = Data()
        func append(_ string: String) { body.append(Data(string.utf8)) }
        for (name, value) in [("_captcha", "false")] + fields {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            append("\(value)\r\n")
        }
        for (index, file) in attachments.enumerated() {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"attachment\(index + 1)\"; filename=\"\(file.filename)\"\r\n")
            append("Content-Type: \(file.mimeType)\r\n\r\n")
            body.append(file.data)
            append("\r\n")
        }
        append("--\(boundary)--\r\n")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(data: data, response: response)
    }
}

enum DeviceInfo {
    /// Hardware identifier of the device the user is actually holding,
    /// e.g. "iPhone14,5". Auto-detected, never editable in the form.
    static var modelIdentifier: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let identifier = mirror.children.reduce(into: "") { result, element in
            if let value = element.value as? Int8, value != 0 {
                result.append(Character(UnicodeScalar(UInt8(value))))
            }
        }
        return identifier.isEmpty ? UIDevice.current.model : identifier
    }

    static var systemVersion: String {
        "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
    }

    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }
}

// MARK: - 支持 / 赞赏

struct SupportAuthorView: View {
    private enum Channel: String, CaseIterable, Identifiable {
        case wechat, alipay, usdt
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .wechat: return "微信"
            case .alipay: return "支付宝"
            case .usdt: return "USDT"
            }
        }
    }

    @State private var channel: Channel = .wechat
    @State private var alipayCode = ""
    @State private var alipayNote = ""
    @State private var isSubmitting = false
    @State private var resultMessage: String?

    var body: some View {
        Form {
            Section {
                Picker("赞赏方式", selection: $channel) {
                    ForEach(Channel.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } header: {
                Text("支持 / 赞赏")
            } footer: {
                Text("Pinely 开源免费。如果它对你有帮助，欢迎自愿赞赏，支持后续开发。")
            }

            switch channel {
            case .wechat:
                qrSection(imageName: "SupportWeChat",
                          caption: "微信扫一扫赞赏，长按图片可保存到相册")
            case .usdt:
                qrSection(imageName: "SupportUSDT",
                          caption: "USDT (TRON) 扫一扫，长按图片可保存到相册")
                Section("收款地址") {
                    Text(verbatim: SupportBackend.usdtAddress)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                    Button("复制地址") {
                        Platform.copyToPasteboard(string: SupportBackend.usdtAddress)
                        resultMessage = String(localized: "地址已复制")
                    }
                    Text("仅支持接收 TRON 资产")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .alipay:
                Section {
                    TextField("输入支付宝红包口令", text: $alipayCode)
                        .autocorrectionDisabled()
                    TextField("备注（可选）", text: $alipayNote)
                    Button {
                        submitAlipay()
                    } label: {
                        HStack {
                            Spacer()
                            if isSubmitting { ProgressView() }
                            Text("提交支付宝口令")
                            Spacer()
                        }
                    }
                    .disabled(isSubmitting
                              || alipayCode.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text("口令会通过免费后端转发到作者邮箱，作者收到后自行领取。")
                }
            }
        }
        .navigationTitle("支持 / 赞赏")
        .navigationBarTitleDisplayMode(.inline)
        .alert("提示", isPresented: Binding(
            get: { resultMessage != nil },
            set: { if !$0 { resultMessage = nil } }
        )) {
            Button("好", role: .cancel) { resultMessage = nil }
        } message: {
            Text(resultMessage ?? "")
        }
    }

    private func qrSection(imageName: String, caption: LocalizedStringKey) -> some View {
        Section {
            HStack {
                Spacer()
                Image(imageName)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .contextMenu {
                        Button("保存到相册", systemImage: "square.and.arrow.down") {
                            saveToPhotos(imageName: imageName)
                        }
                        if let image = UIImage(named: imageName) {
                            ShareLink(item: Image(uiImage: image),
                                      preview: SharePreview("Pinely")) {
                                Label("分享", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                Spacer()
            }
            .listRowBackground(Color.clear)
            Button {
                saveToPhotos(imageName: imageName)
            } label: {
                Label("保存到相册", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
        } footer: {
            Text(caption)
        }
    }

    private func saveToPhotos(imageName: String) {
        guard let image = UIImage(named: imageName) else { return }
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        resultMessage = String(localized: "已保存到相册")
    }

    private func submitAlipay() {
        isSubmitting = true
        let code = alipayCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = alipayNote.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                try await SupportBackend.submitAlipayCode(code, note: note)
                resultMessage = String(localized: "已提交，感谢支持！")
                alipayCode = ""
                alipayNote = ""
            } catch {
                resultMessage = error.localizedDescription
            }
            isSubmitting = false
        }
    }
}

// MARK: - 反馈 Bug

struct BugReportView: View {
    @State private var contact = ""
    @State private var detail = ""
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var attachments: [SupportBackend.Attachment] = []
    @State private var showFileImporter = false
    @State private var isSubmitting = false
    @State private var resultMessage: String?

    private var canSubmit: Bool {
        !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !attachments.isEmpty
            && !isSubmitting
    }

    var body: some View {
        Form {
            Section("手机型号") {
                // Auto-detected from the user's own device; read-only.
                Text(verbatim: DeviceInfo.modelIdentifier)
                    .foregroundStyle(.secondary)
            }
            Section("手机系统版本") {
                Text(verbatim: DeviceInfo.systemVersion)
                    .foregroundStyle(.secondary)
            }
            Section("联系方式（选填）") {
                TextField("QQ / 微信 / TG，方便联系复现", text: $contact)
                    .autocorrectionDisabled()
            }
            Section("Bug 详细描述（必填）") {
                TextField("请描述具体异常现象与操作步骤（例如：在哪个页面、开启了什么功能后出现）",
                          text: $detail, axis: .vertical)
                    .lineLimit(5...10)
            }
            Section {
                PhotosPicker(selection: $photoItems, maxSelectionCount: 6,
                             matching: .images) {
                    Label("添加图片 / 视频", systemImage: "photo.on.rectangle.angled")
                }
                Button {
                    showFileImporter = true
                } label: {
                    Label("添加文件 / 调试包", systemImage: "doc.badge.plus")
                }
                ForEach(Array(attachments.enumerated()), id: \.offset) { index, file in
                    HStack {
                        Text(verbatim: file.filename)
                            .lineLimit(1)
                        Spacer()
                        Button(role: .destructive) {
                            attachments.remove(at: index)
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                }
            } header: {
                Text("上传截图 / 录屏 / 文件（必传至少 1 张截图，最多 6 个）")
            } footer: {
                Text("如果遇到闪退，请打开手机「设置」搜索「分析日志」，找到最新日期的 .ips 文件，通过上方「添加文件 / 调试包」提交。提交时将自动附带手机型号、系统版本与 Pinely 版本号（绝不包含密码、令牌或聊天隐私），用于快速定位修复。")
            }
            Section {
                Button {
                    submit()
                } label: {
                    HStack {
                        Spacer()
                        if isSubmitting { ProgressView() }
                        Text("提交反馈")
                        Spacer()
                    }
                }
                .disabled(!canSubmit)
            }
        }
        .navigationTitle("反馈 Bug")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: photoItems) { items in
            Task { await loadPhotos(items) }
        }
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: [.item],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                loadFiles(urls)
            }
        }
        .alert("提示", isPresented: Binding(
            get: { resultMessage != nil },
            set: { if !$0 { resultMessage = nil } }
        )) {
            Button("好", role: .cancel) { resultMessage = nil }
        } message: {
            Text(resultMessage ?? "")
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        var loaded: [SupportBackend.Attachment] = []
        for (index, item) in items.enumerated() {
            if let data = try? await item.loadTransferable(type: Data.self) {
                loaded.append(.init(filename: "screenshot-\(index + 1).jpg",
                                    mimeType: "image/jpeg", data: data))
            }
        }
        attachments = Array((loaded + attachments.filter {
            !$0.filename.hasPrefix("screenshot-")
        }).prefix(6))
    }

    private func loadFiles(_ urls: [URL]) {
        for url in urls.prefix(6 - attachments.count) {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                let mime = UTType(filenameExtension: url.pathExtension)?
                    .preferredMIMEType ?? "application/octet-stream"
                attachments.append(.init(filename: url.lastPathComponent,
                                         mimeType: mime, data: data))
            }
        }
    }

    private func submit() {
        isSubmitting = true
        let fields: [(String, String)] = [
            ("_subject", "Pinely Bug 反馈"),
            ("_template", "table"),
            ("手机型号", DeviceInfo.modelIdentifier),
            ("手机系统版本", DeviceInfo.systemVersion),
            ("Pinely版本", DeviceInfo.appVersion),
            ("联系方式", contact.isEmpty ? "（未填）" : contact),
            ("Bug详细描述", detail),
        ]
        let files = attachments
        Task {
            do {
                try await SupportBackend.submitBugReport(fields: fields,
                                                         attachments: files)
                resultMessage = String(localized: "反馈已提交，感谢！")
                detail = ""
                attachments = []
                photoItems = []
            } catch {
                resultMessage = error.localizedDescription
            }
            isSubmitting = false
        }
    }
}
#endif
