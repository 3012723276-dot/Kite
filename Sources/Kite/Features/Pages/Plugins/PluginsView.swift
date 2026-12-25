import SwiftUI
import UniformTypeIdentifiers

/// Stage 4 (iOS): 设置 → 插件.
///
/// Lists installed plugins / custom-source scripts with per-plugin
/// enablement, capability and origin, and imports new single-file `.js`
/// scripts. Kite ships no unzip dependency and iOS has no public zip
/// reader, so the import format is one script file with an embedded
/// manifest header (native `kite-plugin` JSON or lx `@name` header)
/// rather than a `.kiteplugin` archive.
struct PluginsView: View {
    @ObservedObject private var manager = PluginManager.shared
    @EnvironmentObject private var settings: SettingsManager

    @State private var showImporter = false
    @State private var isImporting = false
    @State private var errorMessage: String?
    @State private var pluginPendingDeletion: InstalledPlugin?

    var body: some View {
        List {
            Section {
                Toggle("启用插件音源", isOn: $settings.enablePluginAudioSources)
                    .tint(.green)
                Picker("音源优先级", selection: $settings.pluginSourcePriority) {
                    ForEach(PluginSourcePriority.allCases) { priority in
                        Text(priority.displayName).tag(priority)
                    }
                }
                .tint(.secondary)
                Text("官方音源始终优先；灰色歌曲再按此顺序尝试内置音源与已启用的插件音源。插件脚本在沙箱中运行，只能通过受限的 HTTPS 请求联网，无法访问账号凭据与本地文件。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("插件音源")
            }

            if manager.plugins.isEmpty {
                Section {
                    VStack(spacing: 16) {
                        EmptyStateView(
                            icon: "puzzlepiece.extension",
                            title: "还没有插件",
                            subtitle: "导入 .js 插件或自定义音源脚本后，在这里启用")
                            .frame(minHeight: 220)
                        importButton
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                Section("已安装插件") {
                    ForEach(manager.plugins) { plugin in
                        pluginRow(plugin)
                    }
                    .onDelete { offsets in
                        manager.remove(atOffsets: offsets)
                    }
                }

                Section {
                    importButton
                }
            }

            CustomSourcesSection()

            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("插件")
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showImporter = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("导入插件")
                .disabled(isImporting)
            }
        }
        #endif
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: Self.scriptContentTypes,
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                importFiles(urls)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .alert("导入失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog(
            "删除插件？",
            isPresented: Binding(
                get: { pluginPendingDeletion != nil },
                set: { if !$0 { pluginPendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let pluginPendingDeletion {
                    manager.remove(pluginID: pluginPendingDeletion.id)
                }
                pluginPendingDeletion = nil
            }
            Button("取消", role: .cancel) { pluginPendingDeletion = nil }
        } message: {
            Text(pluginPendingDeletion.map {
                String(localized: "将删除「\($0.manifest.name)」及其脚本文件")
            } ?? "")
        }
    }

    private static var scriptContentTypes: [UTType] {
        var types: [UTType] = [.plainText]
        if let javaScript = UTType(filenameExtension: "js") {
            types.insert(javaScript, at: 0)
        }
        return types
    }

    private var importButton: some View {
        Button {
            showImporter = true
        } label: {
            HStack(spacing: 8) {
                if isImporting {
                    ProgressView().controlSize(.small)
                }
                Label(isImporting ? "导入中…" : "导入插件脚本（.js）",
                      systemImage: "square.and.arrow.down")
            }
            .foregroundStyle(Theme.updateBlue)
        }
        .disabled(isImporting)
    }

    private func pluginRow(_ plugin: InstalledPlugin) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plugin.manifest.name)
                        .font(.body.weight(.medium))
                    Text(plugin.manifest.version)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(subtitle(for: plugin))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    chip(plugin.origin.displayName)
                    ForEach(plugin.manifest.capabilities, id: \.self) { capability in
                        chip(capability.displayName)
                    }
                }
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { plugin.isEnabled },
                set: { manager.setEnabled($0, pluginID: plugin.id) }
            ))
            .labelsHidden()
            .tint(.green)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                pluginPendingDeletion = plugin
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func subtitle(for plugin: InstalledPlugin) -> String {
        var parts: [String] = []
        if !plugin.manifest.author.isEmpty {
            parts.append(plugin.manifest.author)
        }
        if let description = plugin.manifest.description, !description.isEmpty {
            parts.append(description)
        }
        return parts.joined(separator: " · ")
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.updateBlue.opacity(0.12), in: Capsule())
            .foregroundStyle(Theme.updateBlue)
    }

    private func importFiles(_ urls: [URL]) {
        isImporting = true
        defer { isImporting = false }
        for url in urls {
            do {
                _ = try manager.install(fileAt: url)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Custom-source (lx-music style) scripts among the installed plugins,
/// with the declaration each script reported at load time. Importing uses
/// the same `.js` importer above; scripts are recognised by their `@name`
/// header and `lx.on('request', …)` handler.
struct CustomSourcesSection: View {
    @ObservedObject private var manager = PluginManager.shared
    @State private var declarations: [String: [String: PluginRuntime.LXSourceDeclaration]] = [:]

    private var customSources: [InstalledPlugin] {
        manager.plugins.filter { $0.origin == .lxCustomSource }
    }

    var body: some View {
        Section {
            if customSources.isEmpty {
                Text("兼容 lx-music 风格的自定义音源脚本（.js）：导入后在此查看其声明的音源与音质，启用后参与灰色歌曲解析。脚本声明的音质会按当前播放音质向下匹配。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(customSources) { plugin in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(plugin.manifest.name)
                            .font(.body.weight(.medium))
                        Text(declarationText(for: plugin))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("自定义音源")
        }
        .task(id: customSources.map(\.id)) {
            for plugin in customSources where plugin.isEnabled {
                declarations[plugin.id] = await PluginRuntime.shared.lxDeclarations(plugin: plugin)
            }
        }
    }

    private func declarationText(for plugin: InstalledPlugin) -> String {
        guard plugin.isEnabled else {
            return String(localized: "未启用")
        }
        guard let sources = declarations[plugin.id], !sources.isEmpty else {
            return String(localized: "正在读取脚本声明…")
        }
        return sources.keys.sorted().map { key in
            let qualitys = sources[key]?.qualitys.joined(separator: "/") ?? ""
            return qualitys.isEmpty ? key : "\(key)（\(qualitys)）"
        }.joined(separator: " · ")
    }
}
