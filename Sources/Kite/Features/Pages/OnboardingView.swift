import SwiftUI

#if os(iOS)
/// 新手引导 — first-launch walkthrough for iPhone/iPad. Shown once from
/// `IOSMainWindow` until `SettingsManager.hasSeenOnboarding` is set, and
/// re-openable from Settings. Pages describe existing Kite features only.
struct OnboardingView: View {
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private struct Page: Identifiable {
        let id: Int
        let icon: String
        let title: LocalizedStringKey
        let message: LocalizedStringKey
    }

    private let pages: [Page] = [
        Page(
            id: 0,
            icon: "tree.fill",
            title: "欢迎使用 Pinely",
            message: "松下听歌。原生 SwiftUI 多平台音乐客户端，网易云音乐、QQ音乐、汽水音乐的歌单与喜欢的音乐都在这里。"
        ),
        Page(
            id: 1,
            icon: "square.stack.3d.up.fill",
            title: "资料库与离线下载",
            message: "在「我的」里找到喜欢的音乐、最近播放、收藏与音乐云盘；下载的歌曲可离线播放，边播边缓存。"
        ),
        Page(
            id: 2,
            icon: "text.quote",
            title: "逐字歌词与播放页",
            message: "支持逐字卡拉OK歌词、翻译与日文读音标注；播放页可在黑胶、经典、沉浸与简洁模式间切换。"
        ),
        Page(
            id: 3,
            icon: "icloud.fill",
            title: "iCloud 同步",
            message: "账号、偏好与播放进度可通过你自己的 iCloud Drive 在设备间同步接力，无需额外服务器。"
        ),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("跳过") { finish() }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, 16)
            }

            TabView(selection: $page) {
                ForEach(pages) { page in
                    pageView(page)
                        .tag(page.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                if page < pages.count - 1 {
                    withAnimation(AppAnimation.standard) { page += 1 }
                } else {
                    finish()
                }
            } label: {
                Text(page < pages.count - 1 ? "继续" : "开始使用")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.updateBlueGradient, in: Capsule())
            }
            .buttonStyle(.pressable)
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.bottom, 32)
        }
    }

    private func pageView(_ page: Page) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: page.icon)
                .font(.system(size: 64))
                .foregroundStyle(.white)
            Text(page.title)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(page.message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    private func finish() {
        settings.hasSeenOnboarding = true
        RunLogStore.shared.log(String(localized: "新手引导已完成"), category: "onboarding")
        dismiss()
    }
}
#endif
