import SwiftUI
#if os(iOS)
import PhotosUI
#endif

/// Platform accounts — every signed-in account per platform
/// (Beta29), swipe-left to delete with a final confirmation
/// (no more bottom logout buttons), QQ avatar/nickname with
/// QQ号/微信号 underneath, 汽水 with 抖音号 underneath.
/// Beta32: every account (all three platforms) supports
/// long-press local profile editing (avatar + nickname, this
/// device only, synced to the「我的」header). Plugin platforms
/// never receive credentials.
struct PlatformAccountsView: View {
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openLogin) private var openLogin
    @ObservedObject private var platformAccounts = PlatformAccountStore.shared
    @ObservedObject private var profileStore = PlatformAccountProfileStore.shared
    @ObservedObject private var pluginManager = PluginManager.shared

    @State private var showsQQLogin = false
    @State private var showsQishuiLogin = false
    @State private var pendingDeletion: PlatformAccountInfo?
    @State private var editingProfile: PlatformAccountInfo?

    private func accounts(_ platformID: String) -> [PlatformAccountInfo] {
        profileStore.accounts().filter { $0.platformID == platformID }
    }

    var body: some View {
        List {
            // Beta34: hint sits directly under the title,
            // above 网易云音乐 (was at the very bottom).
            Section {
                Text("长按任意账号可以编辑资料（头像和昵称），只在本机生效，不会上传到平台；「我的」里的账号同步显示。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(
                        top: 0, leading: 4, bottom: 0,
                        trailing: 4))
            }

            Section("网易云音乐") {
                ForEach(accounts("netease")) { info in
                    accountRow(info)
                }
                Button {
                    openLogin()
                } label: {
                    Label {
                        Text(accounts("netease").isEmpty ? LocalizedStringKey("登录音乐账号") : LocalizedStringKey("添加账号"))
                    } icon: {
                        Image(systemName: "person.crop.circle.badge.plus")
                    }
                }
            }

            Section {
                ForEach(accounts(QQMusicClient.platformID)) { info in
                    accountRow(info)
                }
                Button {
                    showsQQLogin = true
                } label: {
                    Label {
                        Text(accounts(QQMusicClient.platformID).isEmpty ? LocalizedStringKey("QQ音乐扫码登录") : LocalizedStringKey("添加账号"))
                    } icon: {
                        Image(systemName: "qrcode")
                    }
                }
                if accounts(QQMusicClient.platformID).isEmpty {
                    Text("使用 QQ 扫码登录，用于解析会员歌曲；登录态只保存在本机钥匙串，不会上传，也不会提供给插件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("QQ音乐")
            }

            Section {
                ForEach(accounts(SodaMusicClient.platformID)) { info in
                    accountRow(info)
                }
                Button {
                    showsQishuiLogin = true
                } label: {
                    Label {
                        Text(accounts(SodaMusicClient.platformID).isEmpty ? LocalizedStringKey("汽水音乐登录") : LocalizedStringKey("添加账号"))
                    } icon: {
                        Image(systemName: "drop.fill")
                    }
                }
                if accounts(SodaMusicClient.platformID).isEmpty {
                    Text("汽水扫码登录")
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
        .task { await profileStore.refresh() }
        .sheet(isPresented: $showsQQLogin) {
            NavigationStack { QQQRLoginView() }
        }
        #if os(iOS)
        .sheet(isPresented: $showsQishuiLogin) {
            NavigationStack { QishuiLoginView() }
        }
        #endif
        .sheet(item: $editingProfile) { info in
            AccountProfileEditorSheet(info: info)
        }
        .confirmationDialog(
            deletionTitle,
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除账号", role: .destructive) {
                if let info = pendingDeletion {
                    pendingDeletion = nil
                    delete(info)
                }
            }
            Button("取消", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text("删除后将退出该平台账号，需要重新登录才能恢复；本地歌单和下载不受影响。")
        }
    }

    private var deletionTitle: LocalizedStringKey {
        guard let info = pendingDeletion else { return "删除账号" }
        return "删除\(info.platformDisplayName)账号「\(info.nickname)」？"
    }

    // MARK: Rows

    private func accountRow(_ info: PlatformAccountInfo) -> some View {
        HStack(spacing: 12) {
            avatar(info)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.nickname)
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle(info))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if isActive(info) {
                Text("当前")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { select(info) }
        // Beta29: 左滑删除（图二样式），点删除后还有最终确认。
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                pendingDeletion = info
            } label: {
                Label("删除", systemImage: "trash")
            }
            .tint(.red)
        }
        // Beta32: 长按编辑资料，三平台都行，只在本机生效。
        .contextMenu {
            Button {
                editingProfile = info
            } label: {
                Label("编辑资料", systemImage: "pencil")
            }
        }
    }

    private func subtitle(_ info: PlatformAccountInfo) -> String {
        if let handle = info.accountHandle, !handle.isEmpty {
            return handle
        }
        switch info.platformID {
        case QQMusicClient.platformID:
            return PlatformAccountProfileStore.qqHandle(info.accountID)
                ?? String(localized: "已登录")
        case "netease":
            return account.vipType > 0
                && account.profile.map({ String($0.userId) }) == info.accountID
                ? String(localized: "已登录 · VIP")
                : String(localized: "已登录")
        default:
            return String(localized: "已登录")
        }
    }

    private func isActive(_ info: PlatformAccountInfo) -> Bool {
        switch info.platformID {
        case QQMusicClient.platformID:
            return PlatformAccountStore.activeQQAccountID == info.accountID
        case SodaMusicClient.platformID:
            return PlatformAccountStore.activeQishuiAccountID == info.accountID
        case "netease":
            return account.profile.map({ String($0.userId) }) == info.accountID
        default:
            return false
        }
    }

    @ViewBuilder
    private func avatar(_ info: PlatformAccountInfo) -> some View {
        #if os(iOS)
        if let data = profileStore.customAvatarData(for: info),
           let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 44, height: 44)
                .clipShape(Circle())
        } else {
            remoteAvatar(info)
        }
        #else
        remoteAvatar(info)
        #endif
    }

    private func remoteAvatar(_ info: PlatformAccountInfo) -> some View {
        CachedAsyncImage(url: avatarURL(info), animated: false) {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .foregroundStyle(.secondary)
        }
        .frame(width: 44, height: 44)
        .clipShape(Circle())
    }

    private func avatarURL(_ info: PlatformAccountInfo) -> URL? {
        guard let raw = info.avatarURL else { return nil }
        if raw.contains("music.126.net") {
            return raw.resizedImageURL(96)
        }
        return URL(string: raw)
    }

    private func select(_ info: PlatformAccountInfo) {
        profileStore.select(info: info)
        if info.platformID == "netease",
           account.profile.map({ String($0.userId) }) != info.accountID,
           let userID = Int(info.accountID),
           let cookies = platformAccounts.neteaseCookies(userID: userID) {
            Task {
                do {
                    try NeteaseClient.shared.replaceAuthentication(with: cookies)
                    await account.bootstrap()
                    await profileStore.refresh()
                } catch {
                    ToastCenter.shared.show(error.localizedDescription)
                }
            }
        } else {
            Task { await profileStore.refresh() }
        }
    }

    private func delete(_ info: PlatformAccountInfo) {
        Task {
            switch info.platformID {
            case "netease":
                if let userID = Int(info.accountID) {
                    platformAccounts.removeNeteaseAccount(userID: userID)
                }
                if account.profile.map({ String($0.userId) }) == info.accountID {
                    do {
                        try await account.logout()
                    } catch {
                        ToastCenter.shared.show(error.localizedDescription)
                        return
                    }
                    if let nextID = platformAccounts.neteaseAccountIDs.first,
                       let next = Int(nextID),
                       let cookies = platformAccounts.neteaseCookies(userID: next) {
                        try? NeteaseClient.shared.replaceAuthentication(with: cookies)
                        await account.bootstrap()
                    }
                }
            case QQMusicClient.platformID:
                platformAccounts.removeQQAccount(id: info.accountID)
            case SodaMusicClient.platformID:
                platformAccounts.removeQishuiAccount(id: info.accountID)
            default:
                break
            }
            profileStore.remove(
                platformID: info.id,
                remaining: profileStore.accounts())
            ToastCenter.shared.show(
                String(localized: "已删除\(info.platformDisplayName)账号"))
        }
    }
}

/// Beta29 汽水本机资料编辑，Beta32 扩到三平台 — 头像 +
/// 昵称只在本机保存，保存后「我的」账号栏同步更新，
/// 不上传任何平台服务器。
struct AccountProfileEditorSheet: View {
    let info: PlatformAccountInfo
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var profileStore = PlatformAccountProfileStore.shared
    @State private var nickname: String = ""
    #if os(iOS)
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    #if os(iOS)
                    Button {
                        showPhotoPicker = true
                    } label: {
                        HStack(spacing: 12) {
                            sodaAvatar
                            Text("更换头像")
                        }
                    }
                    if profileStore.customAvatarData(for: info) != nil {
                        Button("恢复默认头像", role: .destructive) {
                            profileStore.setCustomAvatar(nil, for: info)
                        }
                    }
                    #endif
                    TextField("昵称", text: $nickname)
                } footer: {
                    Text("只在本机保存和显示，不会上传到平台；「我的」里的账号同步更新。")
                }
            }
            .navigationTitle("编辑资料")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        profileStore.setCustomNickname(
                            nickname, for: info)
                        dismiss()
                    }
                }
            }
            .onAppear {
                nickname = profileStore.customNickname(for: info)
                    ?? info.nickname
            }
            #if os(iOS)
            .photosPicker(isPresented: $showPhotoPicker,
                          selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let jpeg = LocalPlaylistEditorSheet
                        .downscaledJPEG(data, maxDimension: 512) {
                        profileStore.setCustomAvatar(jpeg, for: info)
                    } else {
                        ToastCenter.shared.show(
                            String(localized: "这张图片读不了，换一张试试"))
                    }
                    photoItem = nil
                }
            }
            #endif
        }
    }

    #if os(iOS)
    @ViewBuilder
    private var sodaAvatar: some View {
        if let data = profileStore.customAvatarData(for: info),
           let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 44, height: 44)
                .clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
        }
    }
    #endif
}
