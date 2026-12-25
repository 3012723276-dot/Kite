import SwiftUI

/// Platform accounts — NetEase login state, QQ Music QR login, 汽水
/// web sign-in (both Keychain-backed), and plugin platforms with
/// their enablement. Plugin platforms never receive credentials; a
/// plugin that needs an account must handle it inside its own script.
struct PlatformAccountsView: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openLogin) private var openLogin
    @ObservedObject private var platformAccounts = PlatformAccountStore.shared
    @ObservedObject private var pluginManager = PluginManager.shared

    @State private var showsQQLogin = false
    @State private var showsQishuiLogin = false
    @State private var showsNeteaseLogoutConfirm = false
    @State private var showsQQLogoutConfirm = false
    @State private var showsQishuiLogoutConfirm = false

    var body: some View {
        List {
            Section("网易云音乐") {
                if account.isLoggedIn, let profile = account.profile {
                    HStack(spacing: 12) {
                        CachedAsyncImage(
                            url: profile.avatarUrl?.resizedImageURL(96),
                            animated: false)
                            .frame(width: 44, height: 44)
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.nickname)
                                .font(.headline)
                            Text(account.vipType > 0 ? "已登录 · VIP" : "已登录")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button(role: .destructive) {
                        showsNeteaseLogoutConfirm = true
                    } label: {
                        Label("退出网易云音乐账号",
                              systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } else {
                    Button {
                        openLogin()
                    } label: {
                        Label("登录音乐账号", systemImage: "person.crop.circle.badge.plus")
                    }
                }
            }

            Section {
                if platformAccounts.hasQQCookie {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.updateBlue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("已登录 QQ音乐账号")
                                .font(.headline)
                            Text(platformAccounts.qqUin.map { "QQ号 \($0)" }
                                 ?? String(localized: "登录态已保存到钥匙串"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button(role: .destructive) {
                        showsQQLogoutConfirm = true
                    } label: {
                        Label("退出 QQ音乐账号", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } else {
                    Button {
                        showsQQLogin = true
                    } label: {
                        Label("QQ音乐扫码登录", systemImage: "qrcode")
                    }
                    Text("使用 QQ 扫码登录，用于解析会员歌曲；登录态只保存在本机钥匙串，不会上传，也不会提供给插件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("QQ音乐")
            }

            Section {
                if platformAccounts.hasQishuiCookie {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.updateBlue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("已登录汽水音乐账号")
                                .font(.headline)
                            Text("登录态已保存到钥匙串")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button(role: .destructive) {
                        showsQishuiLogoutConfirm = true
                    } label: {
                        Label("退出汽水音乐账号",
                              systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } else {
                    Button {
                        showsQishuiLogin = true
                    } label: {
                        Label("汽水音乐登录", systemImage: "drop.fill")
                    }
                    Text("汽水扫码或网页登录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("汽水音乐")
            }

            Section {
                if pluginManager.plugins.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("还没有插件平台")
                            .foregroundStyle(.secondary)
                        NavigationLink(value: Destination.plugins) {
                            Label("去插件页安装", systemImage: "puzzlepiece.extension")
                                .foregroundStyle(Theme.updateBlue)
                        }
                    }
                } else {
                    ForEach(pluginManager.plugins) { plugin in
                        HStack(spacing: 10) {
                            Image(systemName: "puzzlepiece.extension")
                                .foregroundStyle(plugin.isEnabled
                                    ? Theme.updateBlue : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(plugin.manifest.name)
                                Text(plugin.isEnabled ? "已启用" : "未启用")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(plugin.manifest.capabilities
                                .map(\.displayName).joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    NavigationLink(value: Destination.plugins) {
                        Label("管理插件", systemImage: "slider.horizontal.3")
                    }
                }
            } header: {
                Text("插件平台")
            }

            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("平台账号")
        .sheet(isPresented: $showsQQLogin) {
            NavigationStack { QQQRLoginView() }
        }
        #if os(iOS)
        .sheet(isPresented: $showsQishuiLogin) {
            NavigationStack { QishuiLoginView() }
        }
        #endif
        .confirmationDialog("退出网易云音乐账号？",
                            isPresented: $showsNeteaseLogoutConfirm,
                            titleVisibility: .visible) {
            Button("退出并删除登录态", role: .destructive) {
                Task { try? await account.logout() }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("退出 QQ音乐账号？",
                            isPresented: $showsQQLogoutConfirm,
                            titleVisibility: .visible) {
            Button("退出并删除登录态", role: .destructive) {
                platformAccounts.clearQQCookie()
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("退出汽水音乐账号？",
                            isPresented: $showsQishuiLogoutConfirm,
                            titleVisibility: .visible) {
            Button("退出并删除登录态", role: .destructive) {
                platformAccounts.clearQishuiCookie()
            }
            Button("取消", role: .cancel) {}
        }
    }
}
