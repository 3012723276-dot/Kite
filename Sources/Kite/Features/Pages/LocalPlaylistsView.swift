import SwiftUI
#if os(iOS)
import PhotosUI
import UniformTypeIdentifiers
#endif

/// Beta7 (iOS entries): local aggregate playlists — device-only
/// playlists mixing NetEase / QQ / 汽水 / plugin tracks, with custom
/// name, cover and intro, drag-to-reorder, and `.kiteplaylist` backup
/// export/import. Mac gets no entry points (views compile but are
/// unreachable there, mirroring the other stage pages).

#if os(iOS)

// MARK: - Woven knot icon

/// Six interlaced rounded bars rotated around a center — a hand-drawn
/// woven-knot mark for「我的歌单」(original geometry, no third-party
/// logo assets). Color comes from the caller's foreground style.
struct WovenKnotIcon: View {
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            ForEach(0..<6, id: \.self) { index in
                RoundedRectangle(cornerRadius: size * 0.17, style: .continuous)
                    .stroke(lineWidth: size * 0.095)
                    .frame(width: size * 0.64, height: size * 0.34)
                    .offset(x: size * 0.17)
                    .rotationEffect(.degrees(Double(index) * 60))
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Cover

struct LocalPlaylistCoverView: View {
    let playlist: LocalAggregatePlaylist
    var size: CGFloat = 48

    var body: some View {
        Group {
            if let data = playlist.coverData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let first = playlist.entries.first,
                      let url = first.track.album.picUrl?.resizedImageURL(192) {
                CachedAsyncImage(url: url, animated: false)
            } else {
                ZStack {
                    Theme.accentGradient
                    Image(systemName: "music.note.list")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(Theme.onAccent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.standard,
                                    style: .continuous))
    }
}

// MARK: - Playlist list

struct LocalPlaylistsView: View {
    @ObservedObject private var store = LocalAggregatePlaylistStore.shared
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var platformAccounts = PlatformAccountStore.shared
    @ObservedObject private var settings = SettingsManager.shared
    @State private var showEditor = false
    @State private var showImporter = false
    @State private var errorMessage: String?
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var showDeleteConfirmation = false
    @State private var pendingDelete: LocalAggregatePlaylist?
    @State private var qqPlaylists: QQMusicClient.UserPlaylists?
    @State private var qqError: String?
    @State private var qqLoading = false
    @State private var sodaPlaylists: [PlatformPlaylistRef]?
    @State private var sodaError: String?
    @State private var sodaLoading = false
    @State private var importingID: String?
    @State private var showSodaShareImport = false
    @State private var sodaShareText = ""
    @State private var sodaShareImporting = false

    var body: some View {
        List {
            // Beta33: 常用音乐软件's platform section comes
            // first, then 本地歌单， then the other platforms.
            // Display only — playback order is 查看音源's.
            if !isSelecting {
                platformSection(settings.commonMusicPlatform)
            }
            localSection
            if !isSelecting {
                ForEach([PlaybackSourceID.netease, .qqmusic,
                         .qishui].filter {
                             $0 != settings.commonMusicPlatform
                         }) { platform in
                    platformSection(platform)
                }
            }
            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
                    // Only the spacer's own bottom separator goes:
                    // without this the page ends in two stacked
                    // lines (last row's + spacer's). The line above
                    // the spacer stays, like every inter-row line.
                    .listRowSeparator(.hidden, edges: .bottom)
            }
        }
        .listStyle(.plain)
        .navigationTitle("我的歌单")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isSelecting {
                    Button("完成") { exitSelection() }
                } else if !store.playlists.isEmpty {
                    Button("多选") { isSelecting = true }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                HStack {
                    Text("已选 \(selection.count) 个歌单")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) {
                        showDeleteConfirmation = true
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    // The app-wide monochrome tint would otherwise
                    // paint this black; delete stays red.
                    .tint(.red)
                    .disabled(selection.isEmpty)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.bar)
            }
        }
        .confirmationDialog(
            "删除选中的 \(selection.count) 个歌单？",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) { deleteSelected() } label: {
                Text("删除歌单").foregroundStyle(.red)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后不可恢复，已导出的备份文件不受影响")
        }
        .confirmationDialog(
            "确认删除歌单？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { playlist in
            Button(role: .destructive) {
                store.delete(id: playlist.id)
                pendingDelete = nil
            } label: {
                Text("删除歌单").foregroundStyle(.red)
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { playlist in
            Text("确定要删除「\(playlist.name)」吗？删除后不可恢复，已导出的备份文件不受影响")
        }
        .sheet(isPresented: $showEditor) {
            LocalPlaylistEditorSheet(existing: nil)
        }
        .sheet(isPresented: $showSodaShareImport) {
            sodaShareImportSheet
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: Self.backupContentTypes,
                      allowsMultipleSelection: true) { result in
            importBackup(result)
        }
        .alert("导入失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .task { await syncPlatformPlaylists() }
        .refreshable { await refreshAll() }
    }

    @ViewBuilder
    private func platformSection(
        _ platform: PlaybackSourceID) -> some View {
        switch platform {
        case .qqmusic: qqSection
        case .qishui: sodaSection
        default: neteaseSection
        }
    }

    // MARK: Local playlists (the only deletable ones)

    @ViewBuilder
    private var localSection: some View {
        Section("本地歌单") {
            if !isSelecting {
                Button {
                    showEditor = true
                } label: {
                    Label("创建歌单", systemImage: "plus.circle.fill")
                        .foregroundStyle(Theme.accent)
                }
                Button {
                    showImporter = true
                } label: {
                    Label("导入歌单", systemImage: "square.and.arrow.down")
                        .foregroundStyle(Theme.accent)
                }
            }
            if store.playlists.isEmpty {
                Text("还没有本地聚合歌单，把网易云、QQ音乐、汽水音乐的歌放进同一个歌单，只存在这台手机上，还能导出备份")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(store.playlists) { playlist in
                playlistRow(playlist)
            }
        }
    }

    // MARK: Synced platform playlists (read-only: view / play / import
    // to local; never deletable from Kite, never in multi-select)

    @ViewBuilder
    private var neteaseSection: some View {
        Section {
            if account.isLoggedIn {
                if account.createdPlaylists.isEmpty
                    && account.subscribedPlaylists.isEmpty {
                    syncHint("暂无同步到的歌单，下拉刷新试试")
                }
                ForEach(account.createdPlaylists) { playlist in
                    neteaseRow(playlist, kind: "创建的歌单")
                }
                ForEach(account.subscribedPlaylists) { playlist in
                    neteaseRow(playlist, kind: "收藏的歌单")
                }
            } else {
                syncHint("未登录，登录后同步你在网易云创建和收藏的歌单")
            }
        } header: {
            platformHeader(platformID: "netease", name: "网易云音乐")
        }
    }

    @ViewBuilder
    private var qqSection: some View {
        Section {
            if !platformAccounts.hasQQCookie {
                syncHint("未登录，登录后同步你在QQ音乐创建和收藏的歌单")
            } else if qqLoading && qqPlaylists == nil {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在同步QQ音乐歌单…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else if let qqError, qqPlaylists == nil {
                syncErrorRow(qqError) { Task { await loadQQPlaylists() } }
            } else if let qqPlaylists {
                if qqPlaylists.isEmpty {
                    syncHint("暂无同步到的歌单，下拉刷新试试")
                }
                ForEach(qqPlaylists.created) { ref in
                    platformRow(ref, kind: "创建的歌单")
                }
                ForEach(qqPlaylists.subscribed) { ref in
                    platformRow(ref, kind: "收藏的歌单")
                }
            }
        } header: {
            platformHeader(platformID: QQMusicClient.platformID,
                           name: "QQ音乐")
        }
    }

    @ViewBuilder
    private var sodaSection: some View {
        Section {
            if !platformAccounts.hasQishuiCookie {
                syncHint("未登录，登录后同步你在汽水音乐创建和收藏的歌单")
            } else if sodaLoading && sodaPlaylists == nil {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在同步汽水音乐歌单…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else if let sodaError, sodaPlaylists == nil {
                syncErrorRow(sodaError) { Task { await loadSodaPlaylists() } }
            } else if let sodaPlaylists {
                if sodaPlaylists.isEmpty {
                    syncHint("暂无同步到的歌单，下拉刷新试试")
                }
                ForEach(sodaPlaylists) { ref in
                    platformRow(ref, kind: nil)
                }
            }
            Button {
                showSodaShareImport = true
            } label: {
                Label("粘贴汽水歌单分享链接导入",
                      systemImage: "link.badge.plus")
                    .foregroundStyle(Theme.accent)
            }
        } header: {
            platformHeader(platformID: SodaMusicClient.platformID,
                           name: "汽水音乐")
        }
    }


    private var sodaShareImportSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("粘贴汽水歌单分享链接", text: $sodaShareText,
                              axis: .vertical)
                        .lineLimit(3...6)
                        .autocorrectionDisabled()
                } footer: {
                    Text("在汽水音乐里分享歌单、复制链接粘贴到这里，不用登录就能导入到本地歌单。")
                }
            }
            .navigationTitle("导入汽水歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showSodaShareImport = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") { Task { await importSodaShare() } }
                        .disabled(sodaShareText.isEmpty || sodaShareImporting)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func importSodaShare() async {
        sodaShareImporting = true
        defer { sodaShareImporting = false }
        do {
            let result = try await SodaMusicClient
                .sharedPlaylist(shareText: sodaShareText)
            let title = result.playlist?.title.isEmpty == false
                ? result.playlist!.title
                : String(localized: "汽水音乐歌单")
            showSodaShareImport = false
            sodaShareText = ""
            finishImport(name: title,
                         platformID: SodaMusicClient.platformID,
                         tracks: result.tracks.map { Track(platformRef: $0) })
        } catch {
            ToastCenter.shared.show(String(localized:
                "导入失败：链接里没找到歌单，或汽水接口未返回数据"))
        }
    }

    private func platformHeader(platformID: String,
                                name: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            Text(name)
            PlatformBadge(platformID: platformID)
        }
    }

    private func syncHint(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    private func syncErrorRow(_ message: String,
                              retry: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("重试", action: retry)
                .foregroundStyle(Theme.accent)
        }
    }

    private func neteaseRow(_ playlist: PlaylistSummary,
                            kind: LocalizedStringKey) -> some View {
        NavigationLink(value: Destination.playlist(playlist.id)) {
            HStack(spacing: 12) {
                CachedAsyncImage(url: playlist.coverURL?.resizedImageURL(192),
                                 animated: false)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(
                        cornerRadius: Theme.Radius.standard,
                        style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name)
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        PlatformBadge(platformID: "netease")
                        Text("\(playlist.trackCount) 首 ·")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(kind)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if importingID == "netease:\(playlist.id)" {
                    ProgressView()
                }
            }
            .padding(.vertical, 2)
        }
        .contextMenu {
            Button {
                Task { await importNeteasePlaylist(playlist) }
            } label: {
                Label("导入到本地歌单", systemImage: "square.and.arrow.down")
            }
            .disabled(importingID != nil)
        }
    }

    private func platformRow(_ ref: PlatformPlaylistRef,
                             kind: LocalizedStringKey?) -> some View {
        NavigationLink(value: Destination.platformPlaylist(ref)) {
            HStack(spacing: 12) {
                CachedAsyncImage(url: ref.coverURL?.resizedImageURL(192),
                                 animated: false)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(
                        cornerRadius: Theme.Radius.standard,
                        style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(ref.title)
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        PlatformBadge(platformID: ref.platformID)
                        if let trackCount = ref.trackCount {
                            Text("\(trackCount) 首")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let kind {
                            Text(kind)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
                if importingID == ref.id {
                    ProgressView()
                }
            }
            .padding(.vertical, 2)
        }
        .contextMenu {
            Button {
                Task { await importPlatformPlaylist(ref) }
            } label: {
                Label("导入到本地歌单", systemImage: "square.and.arrow.down")
            }
            .disabled(importingID != nil)
        }
    }

    // MARK: Sync / import actions

    private func syncPlatformPlaylists() async {
        async let qq: Void = loadQQPlaylists()
        async let soda: Void = loadSodaPlaylists()
        _ = await (qq, soda)
    }

    private func refreshAll() async {
        async let netease: Void = account.refreshLibrary()
        async let platforms: Void = syncPlatformPlaylists()
        _ = await (netease, platforms)
    }

    private func loadQQPlaylists() async {
        guard platformAccounts.hasQQCookie, !qqLoading else { return }
        qqLoading = true
        defer { qqLoading = false }
        do {
            qqPlaylists = try await QQMusicClient.userPlaylists()
            qqError = nil
        } catch {
            qqError = error.localizedDescription
            RunLogStore.shared.log(
                "QQ音乐歌单同步失败：\(error.localizedDescription)",
                level: .warning, category: "qqmusic")
        }
    }

    private func loadSodaPlaylists() async {
        guard platformAccounts.hasQishuiCookie, !sodaLoading else { return }
        sodaLoading = true
        defer { sodaLoading = false }
        do {
            sodaPlaylists = try await SodaMusicClient.userPlaylists()
            sodaError = nil
        } catch {
            sodaError = error.localizedDescription
        }
    }

    private func importNeteasePlaylist(_ playlist: PlaylistSummary) async {
        importingID = "netease:\(playlist.id)"
        defer { importingID = nil }
        let content = PlaylistContent(playlistID: playlist.id)
        await content.load(summary: playlist)
        finishImport(name: playlist.name, platformID: "netease",
                     tracks: content.tracks)
    }

    private func importPlatformPlaylist(_ ref: PlatformPlaylistRef) async {
        importingID = ref.id
        defer { importingID = nil }
        do {
            let result = try await AggregatePlatformService
                .playlistDetail(ref: ref)
            let title = result.playlist?.title.isEmpty == false
                ? result.playlist!.title : ref.title
            finishImport(name: title, platformID: ref.platformID,
                         tracks: result.tracks.map { Track(platformRef: $0) })
        } catch {
            ToastCenter.shared.show(error.localizedDescription)
        }
    }

    private func finishImport(name: String, platformID: String,
                              tracks: [Track]) {
        guard !tracks.isEmpty else {
            ToastCenter.shared.show(String(localized: "歌单里没有可导入的歌曲"))
            return
        }
        let source = AggregatePlatformService.displayName(for: platformID)
        let result = store.importAsLocalPlaylist(
            name: name,
            intro: String(localized: "从\(source)同步导入"),
            tracks: tracks)
        ToastCenter.shared.show(String(localized:
            "已导入到本地歌单「\(result.playlist.name)」（\(result.addedCount) 首）"))
    }

    @ViewBuilder
    private func playlistRow(_ playlist: LocalAggregatePlaylist) -> some View {
        if isSelecting {
            Button {
                toggleSelection(playlist.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: selection.contains(playlist.id)
                          ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(selection.contains(playlist.id)
                                         ? Theme.accent : .secondary)
                    rowContent(playlist)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: Destination.localPlaylist(playlist.id)) {
                rowContent(playlist)
            }
            // Never delete straight from the swipe: it only arms
            // the final confirmation (and full swipe is off, so a
            // long swipe can't trigger it by accident). Red tint
            // overrides the app-wide monochrome accent.
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    pendingDelete = playlist
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .tint(.red)
            }
        }
    }

    private func rowContent(_ playlist: LocalAggregatePlaylist) -> some View {
        HStack(spacing: 12) {
            LocalPlaylistCoverView(playlist: playlist)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
                Text("\(playlist.entries.count) 首 · 本地歌单")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private func toggleSelection(_ id: UUID) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    private func exitSelection() {
        isSelecting = false
        selection = []
    }

    private func deleteSelected() {
        store.delete(ids: selection)
        exitSelection()
    }

    static var backupContentTypes: [UTType] {
        var types: [UTType] = [.json]
        if let custom = UTType(filenameExtension: LocalPlaylistBackup.fileExtension) {
            types.insert(custom, at: 0)
        }
        return types
    }

    private func importBackup(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let playlist = try store.importBackup(data)
                ToastCenter.shared.show(
                    String(localized: "已恢复歌单「\(playlist.name)」"))
            } catch {
                errorMessage = error.localizedDescription
            }
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Playlist detail

struct LocalPlaylistDetailView: View {
    let playlistID: UUID

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ObservedObject private var store = LocalAggregatePlaylistStore.shared
    @ObservedObject private var favorites = CrossPlatformFavoritesStore.shared
    @ObservedObject private var account = AccountStore.shared
    @State private var showEditor = false
    @State private var showAddSongs = false
    @State private var exportURL: URL?

    private var playlist: LocalAggregatePlaylist? { store.playlist(id: playlistID) }

    /// Beta21: landscape local playlist tracks use the same
    /// Cover Flow as 我喜欢/平台歌单 (was still a list).
    private var showsTrackCoverFlow: Bool {
        settings.coverFlowEnabled && verticalSizeClass == .compact
    }

    var body: some View {
        Group {
            if let playlist {
                Group {
                    if showsTrackCoverFlow, !playlist.entries.isEmpty {
                        TrackCoverFlowView(tracks: playlist.tracks) { index in
                            player.play(tracks: playlist.tracks,
                                        source: .none,
                                        startAt: playlist.tracks[index],
                                        preserveTrackSources: true)
                        }
                    } else {
                        trackList(playlist)
                    }
                }
                .navigationTitle(playlist.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if !showsTrackCoverFlow {
                        ToolbarItem(placement: .topBarTrailing) {
                            EditButton()
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                showEditor = true
                            } label: {
                                Label("编辑歌单", systemImage: "pencil")
                            }
                            if let exportURL {
                                ShareLink(item: exportURL) {
                                    Label("导出备份文件", systemImage: "square.and.arrow.up")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("更多操作")
                    }
                }
                .sheet(isPresented: $showEditor) {
                    LocalPlaylistEditorSheet(existing: playlist)
                }
                .sheet(isPresented: $showAddSongs) {
                    AddSongsToLocalPlaylistSheet(playlistID: playlistID)
                }
                .task(id: playlist.updatedAt) {
                    prepareExport(playlist)
                }
            } else {
                EmptyStateView(icon: "music.note.list", title: "歌单已删除")
            }
        }
    }

    private func trackList(_ playlist: LocalAggregatePlaylist) -> some View {
                List {
                    Section {
                        header(playlist)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    Section {
                        if playlist.entries.isEmpty {
                            Text("歌单里还没有歌曲，去搜索或歌单里长按歌曲添加到这里")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(playlist.entries) { entry in
                            Button {
                                player.play(tracks: playlist.tracks, source: .none,
                                            startAt: entry.track,
                                            preserveTrackSources: true)
                            } label: {
                                entryRow(entry)
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(
                                top: 2, leading: 16,
                                bottom: 2, trailing: 16))
                            .listRowSeparator(.hidden)
                        }
                        .onMove { offsets, destination in
                            store.moveEntries(in: playlistID,
                                              fromOffsets: offsets,
                                              toOffset: destination)
                        }
                        .onDelete { offsets in
                            for offset in offsets {
                                store.removeEntry(playlist.entries[offset].id,
                                                  from: playlistID)
                            }
                        }
                    }
                    Section {
                        PlayerClearanceSpacer()
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
    }

    private func header(_ playlist: LocalAggregatePlaylist) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                LocalPlaylistCoverView(playlist: playlist, size: 120)
                VStack(alignment: .leading, spacing: 6) {
                    Text(playlist.name)
                        .font(.system(size: 16, weight: .bold))
                        .lineLimit(3)
                    if !playlist.intro.isEmpty {
                        Text(playlist.intro)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    Text("\(playlist.entries.count) 首 · 仅保存在本机")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            // 与网易云歌单头图区同尺寸的胶囊按钮（字号 13、上下 9），
            // 不再用系统 borderedProminent 的大号按钮。
            HStack(spacing: 10) {
                Button {
                    player.play(tracks: playlist.tracks, source: .none,
                                                preserveTrackSources: true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                        Text("播放全部 (\(playlist.entries.count))")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 9)
                    .background(Theme.accentGradient, in: Capsule())
                    .shadow(color: Theme.accent.opacity(0.3),
                            radius: 6, y: 2)
                }
                .buttonStyle(.pressable)
                .disabled(playlist.entries.isEmpty)
                Button {
                    showAddSongs = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                        Text("添加歌曲")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.vertical, 9)
                    .padding(.horizontal, 14)
                    .background(.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.vertical, 6)
    }

    /// Beta24: same row as NetEase's playlist page (图2) —
    /// 48pt cover, callout title, footnote artist, heart
    /// before fixed-width duration. Beta26: source badge
    /// after the artist (本地歌单要标注音源).
    private func entryRow(_ entry: LocalPlaylistEntry) -> some View {
        HStack(spacing: 12) {
            CachedAsyncImage(url: entry.track.album.picUrl?.resizedImageURL(160),
                             animated: false)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small,
                                            style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.track.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(entry.track.artistNames)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    PlatformBadge(
                        platformID: entry.track.platformRef?.platformID
                            ?? "netease")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
            heartButton(entry)
            if entry.track.durationMS > 0 {
                Text(Formatters.duration(entry.track.duration))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 36, alignment: .trailing)
            }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func heartButton(_ entry: LocalPlaylistEntry) -> some View {
        if let ref = entry.track.platformRef {
            let liked = favorites.contains(ref)
            Button {
                favorites.toggle(ref)
            } label: {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.system(size: 12))
                    .foregroundStyle(liked
                                     ? Theme.favoriteRed : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(liked ? "取消收藏" : "收藏")
        } else if entry.track.id > 0 {
            let liked = account.isLiked(entry.track.id)
            Button {
                Task { await account.toggleLike(trackID: entry.track.id) }
            } label: {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.system(size: 12))
                    .foregroundStyle(liked
                                     ? Theme.favoriteRed : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(liked ? "取消收藏" : "收藏")
        }
    }

    /// Writes the backup to a temp file so ShareLink can hand it to
    /// Files / AirDrop / chat apps. Refreshed whenever the playlist
    /// changes (name, cover, order…).
    private func prepareExport(_ playlist: LocalAggregatePlaylist) {
        guard let data = try? LocalPlaylistBackup.encode(playlist) else { return }
        let safeName = playlist.name
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
            .joined(separator: "-")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(safeName.isEmpty ? "Kite歌单" : safeName)
            .appendingPathExtension(LocalPlaylistBackup.fileExtension)
        do {
            try data.write(to: url, options: .atomic)
            exportURL = url
        } catch {
            exportURL = nil
            RunLogStore.shared.log(
                "本地歌单备份导出准备失败：\(error.localizedDescription)",
                level: .warning, category: "local-playlists")
        }
    }
}


private extension Track {
    var identityKeyForAddSongs: String {
        LocalPlaylistEntry.identityKey(for: self)
    }
}

// MARK: - Add songs to a local playlist

/// Beta11: QQ-style add page in Kite's own styling — search across
/// NetEase / QQ / Soda at the top, or pick from liked songs and
/// existing playlists below. Each row adds with the plus button;
/// tracks already in the playlist show 已添加.
struct AddSongsToLocalPlaylistSheet: View {
    let playlistID: UUID

    @ObservedObject private var store = LocalAggregatePlaylistStore.shared
    @ObservedObject private var account = AccountStore.shared
    @EnvironmentObject private var player: PlayerService
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var tracks: [Track] = []
    @State private var sourceTitle: LocalizedStringKey?
    /// Beta14: when the tracks below come from a liked/playlist
    /// source (not the global search), offer an in-playlist filter.
    @State private var isPlaylistSource = false
    @State private var playlistFilter = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    /// Beta14: QQ音乐/汽水音乐 playlists for 已有歌单, loaded on
    /// appear; empty when signed out or sync fails.
    @State private var qqPlaylists: [PlatformPlaylistRef] = []
    @State private var sodaPlaylists: [PlatformPlaylistRef] = []

    private var existingKeys: Set<String> {
        Set(store.playlist(id: playlistID)?.entries.map(\.identityKey) ?? [])
    }

    private var filteredTracks: [Track] {
        let keyword = playlistFilter
            .trimmingCharacters(in: .whitespaces)
        guard isPlaylistSource, !keyword.isEmpty else { return tracks }
        return tracks.filter {
            $0.name.localizedCaseInsensitiveContains(keyword)
                || $0.artistNames
                    .localizedCaseInsensitiveContains(keyword)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section("我喜欢的音乐") {
                        sourceRow("网易云音乐", icon: "heart.fill") {
                            await loadNeteaseLiked()
                        }
                        sourceRow("QQ音乐", icon: "heart.fill") {
                            await loadPlatformLiked(qq: true)
                        }
                        sourceRow("汽水音乐", icon: "heart.fill") {
                            await loadPlatformLiked(qq: false)
                        }
                    }
                    Section("已有歌单") {
                        // The target playlist itself is never offered
                        // as a source (Beta14 request).
                        ForEach(store.playlists.filter { $0.id != playlistID }) { playlist in
                            sourceRow(LocalizedStringKey(playlist.name),
                                      icon: "music.note.list",
                                      badge: "本地歌单",
                                      localPlaylist: playlist) {
                                show(playlist.entries.map(\.track),
                                     title: LocalizedStringKey(playlist.name))
                            }
                        }
                        ForEach(account.createdPlaylists
                                + account.subscribedPlaylists) { playlist in
                            sourceRow(LocalizedStringKey(playlist.name),
                                      icon: "music.note.list",
                                      badge: "网易云",
                                      coverURL: playlist.coverURL?
                                        .resizedImageURL(192),
                                      showsPlaylistCover: true) {
                                await loadNeteasePlaylist(playlist)
                            }
                        }
                        ForEach(qqPlaylists + sodaPlaylists) { ref in
                            sourceRow(LocalizedStringKey(ref.title),
                                      icon: "music.note.list",
                                      platformID: ref.platformID,
                                      coverURL: ref.coverURL?
                                        .resizedImageURL(192),
                                      showsPlaylistCover: true) {
                                await loadPlatformPlaylist(ref)
                            }
                        }
                    }
                }
                if isLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载…").foregroundStyle(.secondary)
                    }
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !tracks.isEmpty {
                    Section {
                        if isPlaylistSource {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(.secondary)
                                TextField("搜索歌单内歌曲",
                                          text: $playlistFilter)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                if !playlistFilter.isEmpty {
                                    Button {
                                        playlistFilter = ""
                                    } label: {
                                        Image(systemName:
                                                "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        if filteredTracks.isEmpty {
                            Text("没有找到相关结果")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(filteredTracks,
                                id: \.identityKeyForAddSongs) { track in
                            trackRow(track)
                        }
                    } header: {
                        if let sourceTitle { Text(sourceTitle) }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("添加歌曲")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索歌曲、歌手")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task(id: query) { await search() }
            .task { await loadPlatformPlaylists() }
        }
    }

    /// `showsPlaylistCover` rows (已有歌单) lead with the playlist's
    /// real cover at the same 40pt size AddToLocalPlaylistSheet
    /// uses; the icon is only the no-cover fallback, sized into
    /// the same slot so rows stay aligned. Local playlists go
    /// through LocalPlaylistCoverView (custom cover, else first
    /// track's album art, else its gradient icon). Liked-music
    /// rows keep the plain heart icon.
    private func sourceRow(_ title: LocalizedStringKey, icon: String,
                           badge: LocalizedStringKey? = nil,
                           platformID: String? = nil,
                           coverURL: URL? = nil,
                           localPlaylist: LocalAggregatePlaylist? = nil,
                           showsPlaylistCover: Bool = false,
                           action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            HStack(spacing: 12) {
                if let localPlaylist {
                    LocalPlaylistCoverView(playlist: localPlaylist,
                                           size: 40)
                } else if showsPlaylistCover {
                    if let coverURL {
                        CachedAsyncImage(url: coverURL, animated: false)
                            .frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(
                                cornerRadius: Theme.Radius.standard,
                                style: .continuous))
                    } else {
                        ZStack {
                            Theme.accentGradient
                            Image(systemName: icon)
                                .font(.system(size: 17,
                                              weight: .semibold))
                                .foregroundStyle(Theme.onAccent)
                        }
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(
                            cornerRadius: Theme.Radius.standard,
                            style: .continuous))
                    }
                } else {
                    Image(systemName: icon)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 28)
                }
                Text(title).foregroundStyle(.primary).lineLimit(1)
                if let platformID {
                    PlatformBadge(platformID: platformID)
                } else if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.updateBlue.opacity(0.12),
                                    in: Capsule())
                        .foregroundStyle(Theme.updateBlue)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func trackRow(_ track: Track) -> some View {
        HStack(spacing: 10) {
            // Tapping the row plays it (keeping its own platform);
            // the plus on the right still adds to the target playlist.
            Button {
                player.play(tracks: filteredTracks, source: .none,
                            startAt: track,
                            preserveTrackSources: true)
            } label: {
                HStack(spacing: 10) {
                    CachedAsyncImage(
                        url: track.album.picUrl?.resizedImageURL(96),
                        animated: false)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(
                            cornerRadius: Theme.Radius.small,
                            style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.name)
                            .font(.system(size: 14))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if let ref = track.platformRef {
                                PlatformBadge(platformID: ref.platformID)
                            }
                            Text(track.artistNames)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if existingKeys.contains(
                LocalPlaylistEntry.identityKey(for: track)) {
                Text("已添加")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    store.add(track, to: playlistID)
                } label: {
                    Image(systemName: "plus.square")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加歌曲")
            }
        }
        .padding(.vertical, 4)
    }

    private func show(_ newTracks: [Track], title: LocalizedStringKey,
                      isPlaylist: Bool = true) {
        var seen = Set<String>()
        tracks = newTracks.filter {
            seen.insert(LocalPlaylistEntry.identityKey(for: $0)).inserted
        }
        sourceTitle = title
        isPlaylistSource = isPlaylist
        playlistFilter = ""
        errorMessage = tracks.isEmpty
            ? String(localized: "这里还没有歌曲") : nil
    }

    private func beginLoading() {
        isLoading = true
        errorMessage = nil
    }

    private func search() async {
        let keyword = query.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return }
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard !Task.isCancelled else { return }
        beginLoading()
        defer { isLoading = false }
        async let netease = try? NeteaseAPI.search(keyword, type: .songs,
                                                  limit: 30)
        async let groups = AggregatePlatformService.search(
            keyword: keyword, includeQQ: true, includeSoda: true,
            includePlugins: false)
        var results = await netease?.songs ?? []
        for group in await groups {
            results += group.tracks.map { Track(platformRef: $0) }
        }
        guard !Task.isCancelled else { return }
        show(results, title: "搜索结果", isPlaylist: false)
    }

    private func loadNeteaseLiked() async {
        guard let playlist = account.likedSongsPlaylist else {
            errorMessage = String(localized: "未登录网易云音乐")
            return
        }
        await loadNeteasePlaylist(playlist, title: "我喜欢的音乐")
    }

    private func loadNeteasePlaylist(_ playlist: PlaylistSummary,
                                     title: LocalizedStringKey? = nil) async {
        beginLoading()
        defer { isLoading = false }
        let content = PlaylistContent(playlistID: playlist.id)
        await content.load(summary: playlist)
        show(content.tracks,
             title: title ?? LocalizedStringKey(playlist.name))
    }

    /// QQ created + subscribed and Soda account playlists for
    /// 已有歌单; failures just leave those rows out.
    private func loadPlatformPlaylists() async {
        async let qq: [PlatformPlaylistRef] = {
            guard PlatformAccountStore.storedQQUin != nil,
                  let playlists = try? await QQMusicClient.userPlaylists()
            else { return [] }
            var seen = Set<String>()
            return (playlists.created + playlists.subscribed)
                .filter { seen.insert($0.id).inserted }
        }()
        async let soda: [PlatformPlaylistRef] = {
            guard PlatformAccountStore.storedQishuiCookie != nil,
                  let playlists = try? await SodaMusicClient.userPlaylists()
            else { return [] }
            return playlists
        }()
        qqPlaylists = await qq
        sodaPlaylists = await soda
    }

    private func loadPlatformPlaylist(_ ref: PlatformPlaylistRef) async {
        beginLoading()
        defer { isLoading = false }
        do {
            let result = try await AggregatePlatformService
                .playlistDetail(ref: ref)
            show(result.tracks.map { Track(platformRef: $0) },
                 title: LocalizedStringKey(ref.title))
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
            tracks = []
        }
    }

    private func loadPlatformLiked(qq: Bool) async {
        beginLoading()
        defer { isLoading = false }
        do {
            let ref: PlatformPlaylistRef?
            if qq {
                ref = QQMusicClient.likedPlaylist(
                    in: try await QQMusicClient.userPlaylists())
            } else {
                ref = SodaMusicClient.likedPlaylist(
                    in: try await SodaMusicClient.userPlaylists())
            }
            guard let ref else {
                errorMessage = String(localized: "未找到我喜欢的音乐歌单")
                tracks = []
                return
            }
            let result = try await AggregatePlatformService
                .playlistDetail(ref: ref)
            show(result.tracks.map { Track(platformRef: $0) },
                 title: "我喜欢的音乐")
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
            tracks = []
        }
    }
}

// MARK: - Create / edit

struct LocalPlaylistEditorSheet: View {
    let existing: LocalAggregatePlaylist?

    @ObservedObject private var store = LocalAggregatePlaylistStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var intro: String
    @State private var coverData: Data?
    @State private var photoItem: PhotosPickerItem?

    init(existing: LocalAggregatePlaylist?) {
        self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
        _intro = State(initialValue: existing?.intro ?? "")
        _coverData = State(initialValue: existing?.coverData)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        coverPreview
                        VStack(alignment: .leading, spacing: 8) {
                            PhotosPicker(selection: $photoItem, matching: .images) {
                                Label("选择封面", systemImage: "photo")
                            }
                            if coverData != nil {
                                Button("移除封面", role: .destructive) {
                                    coverData = nil
                                    photoItem = nil
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("歌单名称") {
                    TextField("给歌单起个名字", text: $name)
                }
                Section("简介") {
                    TextField("写点什么介绍这个歌单（可选）",
                              text: $intro, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle(existing == nil ? "新建本地歌单" : "编辑歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(trimmedName.isEmpty)
                }
            }
            .onChange(of: photoItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        coverData = Self.downscaledJPEG(data) ?? data
                    }
                }
            }
        }
    }

    private var coverPreview: some View {
        Group {
            if let coverData, let image = UIImage(data: coverData) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Theme.accentGradient
                    Image(systemName: "music.note.list")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: 72, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.standard,
                                    style: .continuous))
    }

    private func save() {
        if let existing {
            store.update(id: existing.id, name: trimmedName,
                         intro: intro, coverData: coverData)
        } else {
            store.create(name: trimmedName, intro: intro, coverData: coverData)
        }
        dismiss()
    }

    /// Keeps the inline cover (and therefore every backup file) small.
    static func downscaledJPEG(_ data: Data, maxDimension: CGFloat = 800) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        guard longest > maxDimension else {
            return image.jpegData(compressionQuality: 0.85)
        }
        let scale = maxDimension / longest
        let size = CGSize(width: image.size.width * scale,
                          height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.85)
    }
}

// MARK: - Add to local playlist

struct AddToLocalPlaylistSheet: View {
    let track: Track

    @ObservedObject private var store = LocalAggregatePlaylistStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                if store.playlists.isEmpty {
                    Section {
                        Text("还没有本地歌单，在下面新建一个")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("添加到本地歌单") {
                        ForEach(store.playlists) { playlist in
                            Button {
                                add(to: playlist)
                            } label: {
                                HStack(spacing: 12) {
                                    LocalPlaylistCoverView(playlist: playlist, size: 40)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(playlist.name)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text("\(playlist.entries.count) 首")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if playlist.entries.contains(where: {
                                        $0.identityKey
                                            == LocalPlaylistEntry.identityKey(for: track)
                                    }) {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Theme.accent)
                                    }
                                }
                            }
                        }
                    }
                }
                Section {
                    HStack {
                        TextField("新建歌单", text: $newName)
                        Button("创建并添加") { createAndAdd() }
                            .disabled(newName.trimmingCharacters(
                                in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .navigationTitle("添加到本地歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func add(to playlist: LocalAggregatePlaylist) {
        if store.add(track, to: playlist.id) {
            ToastCenter.shared.show(
                String(localized: "已添加到「\(playlist.name)」"))
        } else {
            ToastCenter.shared.show(
                String(localized: "这首歌已经在「\(playlist.name)」里了"))
        }
        dismiss()
    }

    private func createAndAdd() {
        let playlist = store.create(name: newName)
        store.add(track, to: playlist.id)
        ToastCenter.shared.show(
            String(localized: "已添加到「\(playlist.name)」"))
        dismiss()
    }
}

#else

struct LocalPlaylistsView: View {
    var body: some View {
        EmptyStateView(icon: "music.note.list", title: "本地聚合歌单")
    }
}

struct LocalPlaylistDetailView: View {
    let playlistID: UUID

    var body: some View {
        EmptyStateView(icon: "music.note.list", title: "本地聚合歌单")
    }
}

#endif
