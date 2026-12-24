import SwiftUI

/// 关于 — version, test channel, project links and licence. Entry is
/// iOS-only (Settings); the view itself compiles on macOS so the shared
/// `Destination` registration stays platform-neutral.
struct AboutView: View {
    /// Test-build channel label for the current beta round. The bundle
    /// version itself is injected by the packaging flow and shown as-is;
    /// this label only marks which test channel the build belongs to.
    static let testChannel = "0.1.7-Beta6"

    private var bundleVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    private var bundleBuild: String? {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(Theme.accent)
                    Text("Kite")
                        .font(.title2.weight(.semibold))
                    Text("网易云音乐第三方客户端 · 数据来自网易云音乐")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section("版本") {
                LabeledContent("版本号", value: bundleVersion)
                if let bundleBuild {
                    LabeledContent("构建号", value: bundleBuild)
                }
                LabeledContent("测试版渠道", value: Self.testChannel)
                Text("测试版功能可能不稳定，欢迎反馈问题；正式版版本号以应用内显示为准")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("项目") {
                if let repositoryURL = URL(string: "https://github.com/3012723276-dot/Kite") {
                    Link(destination: repositoryURL) {
                        Label("项目仓库", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
                LabeledContent("开源许可证", value: "LGPL-3.0-only")
                Text("本项目以 LGPL-3.0-only 协议开源，随附 GPL-3.0 文本；音乐数据与版权归网易云音乐及各音源平台所有")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                NavigationLink {
                    DisclaimerView()
                } label: {
                    Label("免责声明", systemImage: "doc.text")
                }
                NavigationLink {
                    RunLogView()
                } label: {
                    Label("运行日志", systemImage: "list.bullet.rectangle")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("关于")
    }
}

/// 免责声明 — third-party client notice. Original wording for Kite.
struct DisclaimerView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                disclaimerSection(
                    title: "第三方客户端",
                    body: "Kite 是独立开发的第三方音乐客户端，与网易云音乐及其运营方不存在隶属、合作或背书关系。应用内展示的歌曲、歌单、歌词与封面等数据均来自网易云音乐及各音源平台，相关权利归原权利方所有。"
                )
                disclaimerSection(
                    title: "账号与使用",
                    body: "登录即表示你使用自己的账号访问上述服务，并自行承担账号使用产生的后果。请遵守各平台的服务条款与所在地区的法律法规；因使用本应用导致的账号限制、数据丢失或其他损失，开发者不承担责任。"
                )
                disclaimerSection(
                    title: "灰色歌曲与音源",
                    body: "灰色歌曲解锁会从第三方音源匹配可播放的音频，匹配结果的可用性、音质与版权状态由对应音源决定，Kite 不存储、不分发任何音乐文件。"
                )
                disclaimerSection(
                    title: "无担保",
                    body: "本软件按「现状」提供，不附带任何明示或默示的担保，包括但不限于适销性、特定用途适用性与不侵权担保。测试版功能可能随时变更或移除。"
                )
                disclaimerSection(
                    title: "本地数据",
                    body: "登录凭据、设置、缓存与运行日志保存在你的设备上；启用 iCloud 同步后，同步数据保存在你自己的 iCloud Drive 文件夹中。运行日志不包含密码或 Cookie，可在「运行日志」页面随时查看、复制与清空。"
                )
                PlayerClearanceSpacer()
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.top, 16)
        }
        .navigationTitle("免责声明")
    }

    private func disclaimerSection(title: LocalizedStringKey, body: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            Text(body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
