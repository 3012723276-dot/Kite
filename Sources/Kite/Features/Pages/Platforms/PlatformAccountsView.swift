import SwiftUI

/// Stage 5 (iOS entry): platform accounts — NetEase login state, QQ
/// Music cookie import (Keychain-backed), and plugin platforms with
/// their enablement. Plugin platforms never receive credentials; a
/// plugin that needs an account must handle it inside its own script.
struct PlatformAccountsView: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openLogin) private var openLogin
    @ObservedObject private var platformAccounts = PlatformAccountStore.shared
    @ObservedObject private var pluginManager = PluginManager.shared

    @State private var showsQQImport = false
    @State private var qqCookieDraft = ""
    @State private var importError: String?
    @State private var showsQQLogoutConfirm = false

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
                } else {
                    Button {
                        openLogin()
                    } label: {
                        Label("登录网易云音乐", systemImage: "person.crop.circle.badge.plus")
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
                            Text("已导入 QQ音乐账号")
                                .font(.headline)
                            Text(platformAccounts.qqUin.map { "QQ号 \($0)" }
                                 ?? String(localized: "Cookie 已保存到钥匙串"))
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
                        showsQQImport = true
                    } label: {
                        Label("导入 QQ音乐 Cookie", systemImage: "key.fill")
                    }
                    Text("在浏览器登录 y.qq.com 后复制 Cookie 粘贴导入，用于解析会员歌曲；Cookie 只保存在本机钥匙串，不会上传，也不会提供给插件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("QQ音乐")
            }

            Section {
                if pluginManager.plugins.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("还没有插件平台")
                            .foregroundStyle(.secondary)
                        NavigationLink(value: Destination.plugins) {
                            Label("去插件页安装", systemImage: "puzzlepiece.extension")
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
        .sheet(isPresented: $showsQQImport) {
            qqImportSheet
        }
        .confirmationDialog("退出 QQ音乐账号？",
                            isPresented: $showsQQLogoutConfirm,
                            titleVisibility: .visible) {
            Button("退出并删除 Cookie", role: .destructive) {
                platformAccounts.clearQQCookie()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var qqImportSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $qqCookieDraft)
                        .frame(minHeight: 140)
                        .font(.system(size: 12, design: .monospaced))
                        .autocorrectionDisabled()
                        .noAutocapitalization()
                } header: {
                    Text("粘贴 QQ音乐 Cookie")
                } footer: {
                    Text("需要包含 uin 与 qm_keyst（或 qqmusic_key）。只保存在本机钥匙串。")
                }
                if let importError {
                    Section {
                        Text(importError)
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                }
            }
            .navigationTitle("导入 QQ音乐账号")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showsQQImport = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        do {
                            try platformAccounts.importQQCookie(qqCookieDraft)
                            qqCookieDraft = ""
                            importError = nil
                            showsQQImport = false
                        } catch {
                            importError = error.localizedDescription
                        }
                    }
                    .disabled(qqCookieDraft
                        .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
