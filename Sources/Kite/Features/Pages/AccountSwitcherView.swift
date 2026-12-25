import SwiftUI
#if os(iOS)
import PhotosUI

/// Beta8: membership badge drawn to echo each platform's own VIP
/// mark — NetEase's black-and-gold vinyl pill, QQ Music's green
/// diamond, Soda's pink pill — re-drawn with SwiftUI shapes and
/// text only; no platform artwork is bundled or copied.
struct MembershipBadgeView: View {
    let info: MembershipBadgeInfo

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbolName)
                .font(.system(size: 8, weight: .bold))
            Text(info.label)
                .font(.system(size: 10, weight: .bold))
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(gradient, in: Capsule())
        .overlay(
            Capsule().strokeBorder(border.opacity(0.65), lineWidth: 0.7))
        .fixedSize()
        .accessibilityLabel(info.label)
    }

    private var symbolName: String {
        switch info.kind {
        case .neteaseVinyl, .neteaseSVIP: return "opticaldisc.fill"
        case .qqGreenDiamond, .qqLuxuryGreenDiamond, .qqSVIP:
            return "diamond.fill"
        case .sodaVIP: return "drop.fill"
        case .genericVIP: return "crown.fill"
        }
    }

    private var foreground: Color {
        switch info.kind {
        case .neteaseVinyl, .neteaseSVIP:
            return Color(red: 0.98, green: 0.85, blue: 0.55)
        case .qqGreenDiamond, .qqLuxuryGreenDiamond, .qqSVIP, .sodaVIP,
             .genericVIP:
            return .white
        }
    }

    private var border: Color {
        switch info.kind {
        case .neteaseVinyl, .neteaseSVIP:
            return Color(red: 0.85, green: 0.68, blue: 0.35)
        case .qqGreenDiamond, .qqLuxuryGreenDiamond:
            return Color(red: 0.35, green: 0.95, blue: 0.55)
        case .qqSVIP:
            return Color(red: 0.98, green: 0.85, blue: 0.55)
        case .sodaVIP:
            return Color(red: 1.0, green: 0.55, blue: 0.7)
        case .genericVIP:
            return Theme.accent
        }
    }

    private var gradient: LinearGradient {
        let colors: [Color]
        switch info.kind {
        case .neteaseVinyl:
            colors = [Color(red: 0.16, green: 0.14, blue: 0.12),
                      Color(red: 0.05, green: 0.04, blue: 0.04)]
        case .neteaseSVIP:
            colors = [Color(red: 0.35, green: 0.26, blue: 0.12),
                      Color(red: 0.12, green: 0.09, blue: 0.05)]
        case .qqGreenDiamond:
            colors = [Color(red: 0.1, green: 0.85, blue: 0.45),
                      Color(red: 0.0, green: 0.62, blue: 0.3)]
        case .qqLuxuryGreenDiamond:
            colors = [Color(red: 0.05, green: 0.75, blue: 0.55),
                      Color(red: 0.0, green: 0.5, blue: 0.38)]
        case .qqSVIP:
            colors = [Color(red: 0.85, green: 0.65, blue: 0.25),
                      Color(red: 0.62, green: 0.42, blue: 0.12)]
        case .sodaVIP:
            colors = [Color(red: 1.0, green: 0.35, blue: 0.55),
                      Color(red: 0.9, green: 0.15, blue: 0.4)]
        case .genericVIP:
            colors = [Theme.accent, Theme.accent.opacity(0.75)]
        }
        return LinearGradient(colors: colors,
                              startPoint: .topLeading,
                              endPoint: .bottomTrailing)
    }
}

/// Beta8:「我的」header account switcher.
///
/// The header shows the current display account (avatar + nickname,
/// membership badge when 设置 → 显示会员标识 is on — off by
/// default) with a chevron.down switch mark after the nickname.
/// Tapping expands every signed-in platform account (avatar,
/// nickname, badge, platform caption at the right edge), an
/// 添加账号 row into the login center, swipe-right to delete an
/// account (with a final confirmation), and tap-to-switch, which
/// persists. The header itself never shows the platform name.
/// Signed out everywhere, it keeps the 登录音乐账号 entry.
struct AccountSwitcherHeader: View {
    @Binding var showLogin: Bool

    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager
    @ObservedObject private var platformAccounts = PlatformAccountStore.shared
    @ObservedObject private var profileStore = PlatformAccountProfileStore.shared

    @State private var expanded = false
    @State private var pendingDeletion: PlatformAccountInfo?
    @State private var showSodaAvatarPicker = false
    @State private var sodaPhotoItem: PhotosPickerItem?

    private var accounts: [PlatformAccountInfo] {
        profileStore.accounts()
    }

    private var current: PlatformAccountInfo? {
        AccountSwitcherLogic.resolvedCurrent(
            selectedPlatformID: profileStore.selectedPlatformID,
            accounts: accounts)
    }

    var body: some View {
        Group {
            if let current {
                headerRow(current)
                if expanded {
                    ForEach(accounts) { info in
                        accountRow(info, isCurrent: info.id == current.id)
                    }
                    addAccountRow
                }
            } else {
                loginRow
            }
        }
        .photosPicker(isPresented: $showSodaAvatarPicker,
                      selection: $sodaPhotoItem, matching: .images)
        .onChange(of: sodaPhotoItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(
                    type: Data.self),
                   let jpeg = LocalPlaylistEditorSheet
                    .downscaledJPEG(data, maxDimension: 512) {
                    profileStore.setCustomSodaAvatar(jpeg)
                    ToastCenter.shared.show(
                        String(localized: "汽水头像已更换"))
                } else {
                    ToastCenter.shared.show(
                        String(localized: "这张图片读不了，换一张试试"))
                }
                sodaPhotoItem = nil
            }
        }
        .task {
            await profileStore.refresh()
        }
        .onChange(of: platformAccounts.hasQQCookie) { _ in
            Task { await profileStore.refresh() }
        }
        .onChange(of: platformAccounts.hasQishuiCookie) { _ in
            Task { await profileStore.refresh() }
        }
        .onChange(of: platformAccounts.qqAccountIDs) { _ in
            Task { await profileStore.refresh() }
        }
        .onChange(of: platformAccounts.qishuiAccountIDs) { _ in
            Task { await profileStore.refresh() }
        }
        .onChange(of: account.profile?.userId) { _ in
            Task { await profileStore.refresh() }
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

    private func headerRow(_ current: PlatformAccountInfo) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) { expanded.toggle() }
            if expanded {
                Task { await profileStore.refresh() }
            }
        } label: {
            HStack(spacing: 14) {
                avatar(current, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(current.nickname)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if settings.showMembershipBadge,
                           let membership = current.membership {
                            MembershipBadgeView(info: membership)
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    if let sig = current.signature, !sig.isEmpty {
                        Text(sig)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("切换账号")
    }

    private func accountRow(
        _ info: PlatformAccountInfo, isCurrent: Bool
    ) -> some View {
        Button {
            select(info)
            withAnimation(.easeInOut(duration: 0.25)) { expanded = false }
        } label: {
            HStack(spacing: 12) {
                avatar(info, size: 40)
                Text(info.nickname)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if settings.showMembershipBadge,
                   let membership = info.membership {
                    MembershipBadgeView(info: membership)
                }
                Spacer()
                if isActiveSlot(info) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                Text(info.platformDisplayName)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button(role: .destructive) {
                pendingDeletion = info
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
        .contextMenu {
            if info.platformID == SodaMusicClient.platformID {
                Button {
                    showSodaAvatarPicker = true
                } label: {
                    Label("更换汽水头像", systemImage: "photo")
                }
                if profileStore.customSodaAvatarData != nil {
                    Button {
                        profileStore.setCustomSodaAvatar(nil)
                    } label: {
                        Label("恢复默认头像",
                              systemImage: "arrow.counterclockwise")
                    }
                }
            }
        }
    }

    private var addAccountRow: some View {
        Button {
            showLogin = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.specifiedBlue)
                    .frame(width: 40)
                Text("添加账号")
                    .font(.body)
                    .foregroundStyle(Theme.specifiedBlue)
                Spacer()
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var loginRow: some View {
        Button {
            showLogin = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.system(size: 32))
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("登录音乐账号")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("网易云 / QQ音乐 / 汽水音乐扫码登录")
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
            }
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func avatar(
        _ info: PlatformAccountInfo, size: CGFloat
    ) -> some View {
        if info.platformID == SodaMusicClient.platformID,
           let data = profileStore.customSodaAvatarData,
           let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            CachedAsyncImage(url: avatarURL(info))
                .frame(width: size, height: size)
                .clipShape(Circle())
        }
    }

    /// NetEase CDN URLs take the `param` resize convention; other
    /// platforms' avatar URLs are used as-is.
    private func avatarURL(_ info: PlatformAccountInfo) -> URL? {
        guard let raw = info.avatarURL else { return nil }
        if raw.contains("music.126.net") {
            return raw.resizedImageURL(128)
        }
        return URL(string: raw)
    }

    private func isActiveSlot(_ info: PlatformAccountInfo) -> Bool {
        switch info.platformID {
        case "netease":
            return account.profile.map { String($0.userId) }
                == info.accountID
        case QQMusicClient.platformID:
            return PlatformAccountStore.activeQQAccountID
                == info.accountID
        case SodaMusicClient.platformID:
            return PlatformAccountStore.activeQishuiAccountID
                == info.accountID
        default:
            return false
        }
    }

    /// Beta18: tapping any saved account makes it that
    /// platform's active login; other accounts stay signed in.
    private func select(_ info: PlatformAccountInfo) {
        profileStore.select(info: info)
        if info.platformID == "netease",
           account.profile.map({ String($0.userId) })
               != info.accountID,
           let userID = Int(info.accountID),
           let cookies = platformAccounts.neteaseCookies(
               userID: userID) {
            Task {
                do {
                    try NeteaseClient.shared.replaceAuthentication(
                        with: cookies)
                    await account.bootstrap()
                    await profileStore.refresh()
                } catch {
                    ToastCenter.shared.show(
                        error.localizedDescription)
                }
            }
        } else {
            Task { await profileStore.refresh() }
        }
    }

    // MARK: Delete

    private func delete(_ info: PlatformAccountInfo) {
        Task {
            switch info.platformID {
            case "netease":
                if let userID = Int(info.accountID) {
                    platformAccounts.removeNeteaseAccount(
                        userID: userID)
                }
                if account.profile.map({ String($0.userId) })
                    == info.accountID {
                    do {
                        try await account.logout()
                    } catch {
                        ToastCenter.shared.show(
                            error.localizedDescription)
                        return
                    }
                    // Fall through to another saved NetEase
                    // account instead of signed-out.
                    if let nextID = platformAccounts
                        .neteaseAccountIDs.first,
                       let next = Int(nextID),
                       let cookies = platformAccounts
                           .neteaseCookies(userID: next) {
                        try? NeteaseClient.shared
                            .replaceAuthentication(with: cookies)
                        await account.bootstrap()
                    }
                }
            case QQMusicClient.platformID:
                platformAccounts.removeQQAccount(id: info.accountID)
            case SodaMusicClient.platformID:
                platformAccounts.removeQishuiAccount(
                    id: info.accountID)
            default:
                break
            }
            profileStore.remove(
                platformID: info.id,
                remaining: profileStore.accounts())
            if profileStore.accounts().isEmpty {
                expanded = false
            }
            ToastCenter.shared.show(
                String(localized: "已删除\(info.platformDisplayName)账号"))
        }
    }
}

#endif
