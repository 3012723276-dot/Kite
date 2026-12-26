import SwiftUI

/// 关于 — version, test channel, project links and licence. Entry is
/// iOS-only (Settings); the view itself compiles on macOS so the shared
/// `Destination` registration stays platform-neutral.
struct AboutView: View {
    /// Test-build channel label for the current beta round. The bundle
    /// version itself is injected by the packaging flow and shown as-is;
    /// this label only marks which test channel the build belongs to.
    static let testChannel = "0.1.7-Beta32"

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
                    Image(systemName: "tree.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(Theme.updateBlue)
                    Text("Pinely")
                        .font(.title2.weight(.semibold))
                    Text("松下听歌 · 网易云音乐 / QQ音乐 / 汽水音乐第三方客户端")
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
                Text("Pinely 以 LGPL-3.0-only 协议开源，随附 GPL-3.0 文本；音乐数据与版权归网易云音乐、QQ音乐、汽水音乐及各音源平台所有")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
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

