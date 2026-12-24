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
                        .foregroundStyle(.white)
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
    @State private var showEditor = false
    @State private var showImporter = false
    @State private var errorMessage: String?
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var showDeleteConfirmation = false

    var body: some View {
        Group {
            if store.playlists.isEmpty {
                VStack(spacing: 16) {
                    EmptyStateView(
                        icon: "music.note.list",
                        title: "还没有本地聚合歌单",
                        subtitle: "把网易云、QQ音乐、汽水音乐的歌放进同一个歌单，只存在这台手机上，还能导出备份")
                        .frame(minHeight: 220)
                    Button("创建歌单") { showEditor = true }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                    Button("导入歌单") { showImporter = true }
                    PlayerClearanceSpacer()
                }
                .padding(.horizontal, 24)
            } else {
                List {
                    if !isSelecting {
                        Section {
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
                    }
                    Section {
                        ForEach(store.playlists) { playlist in
                            playlistRow(playlist)
                        }
                    }
                    Section {
                        PlayerClearanceSpacer()
                            .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
            }
        }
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
            Button("删除歌单", role: .destructive) { deleteSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后不可恢复，已导出的备份文件不受影响")
        }
        .sheet(isPresented: $showEditor) {
            LocalPlaylistEditorSheet(existing: nil)
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: Self.backupContentTypes) { result in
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
            .swipeActions {
                Button(role: .destructive) {
                    store.delete(id: playlist.id)
                } label: {
                    Label("删除", systemImage: "trash")
                }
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
    @ObservedObject private var store = LocalAggregatePlaylistStore.shared
    @State private var showEditor = false
    @State private var exportURL: URL?

    private var playlist: LocalAggregatePlaylist? { store.playlist(id: playlistID) }

    var body: some View {
        Group {
            if let playlist {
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
                                            startAt: entry.track)
                            } label: {
                                entryRow(entry)
                            }
                            .buttonStyle(.plain)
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
                    }
                }
                .listStyle(.plain)
                .navigationTitle(playlist.name)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        EditButton()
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
                .task(id: playlist.updatedAt) {
                    prepareExport(playlist)
                }
            } else {
                EmptyStateView(icon: "music.note.list", title: "歌单已删除")
            }
        }
    }

    private func header(_ playlist: LocalAggregatePlaylist) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                LocalPlaylistCoverView(playlist: playlist, size: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Text(playlist.name)
                        .font(.title3.weight(.bold))
                        .lineLimit(2)
                    if !playlist.intro.isEmpty {
                        Text(playlist.intro)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    Text("\(playlist.entries.count) 首 · 仅保存在本机")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            Button {
                player.play(tracks: playlist.tracks, source: .none)
            } label: {
                Label("播放全部", systemImage: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(playlist.entries.isEmpty)
        }
        .padding(.vertical, 6)
    }

    private func entryRow(_ entry: LocalPlaylistEntry) -> some View {
        HStack(spacing: 10) {
            CachedAsyncImage(url: entry.track.album.picUrl?.resizedImageURL(96),
                             animated: false)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small,
                                            style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.track.name)
                    .font(.system(size: 14))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let ref = entry.track.platformRef {
                        PlatformBadge(platformID: ref.platformID)
                    } else {
                        Text("网易云")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.accent.opacity(0.12), in: Capsule())
                            .foregroundStyle(Theme.accent)
                    }
                    Text(entry.track.artistNames)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if entry.track.durationMS > 0 {
                Text(Formatters.duration(entry.track.duration))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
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
