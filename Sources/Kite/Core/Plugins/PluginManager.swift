import Combine
import Foundation

/// Stage 4: installed-plugin registry.
///
/// Scripts live as `<id>.js` under `KitePaths.applicationSupport/Plugins`
/// with an `index.json` describing them. The directory is injectable so
/// tests can use a temporary folder, mirroring `RunLogStore` /
/// `LocalMusicStore`. Plugins are account-independent (they are code the
/// user chose to install, not account data) and start disabled.
@MainActor
final class PluginManager: ObservableObject {
    static let shared = PluginManager()

    /// Hard cap on script size; anything bigger is not a music plugin.
    nonisolated static let maximumScriptBytes = 2 * 1024 * 1024

    enum PluginError: LocalizedError {
        case scriptTooLarge
        case unreadableScript
        case missingManifest
        case unknownPlugin

        var errorDescription: String? {
            switch self {
            case .scriptTooLarge:
                return String(localized: "脚本文件过大，无法导入")
            case .unreadableScript:
                return String(localized: "无法读取脚本文件")
            case .missingManifest:
                return String(localized: "脚本缺少插件声明（kite-plugin 清单或 @name 头）")
            case .unknownPlugin:
                return String(localized: "插件不存在")
            }
        }
    }

    @Published private(set) var plugins: [InstalledPlugin] = []

    private let directory: URL
    /// Tests inject a temp directory; only the real
    /// registry syncs 查看音源 order into Settings.
    private let isDefaultDirectory: Bool
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    init(directory: URL? = nil) {
        let isDefaultDirectory = directory == nil
        let directory = directory
            ?? KitePaths.applicationSupport.appendingPathComponent("Plugins", isDirectory: true)
        self.directory = directory
        self.isDefaultDirectory = isDefaultDirectory
        self.plugins = Self.loadIndex(
            from: directory.appendingPathComponent("index.json"))
            .filter { FileManager.default.fileExists(
                atPath: directory.appendingPathComponent($0.fileName).path) }
        // Beta26: seed the bundled lx sources once (default
        // directory only, so tests with a temp directory stay clean).
        if isDefaultDirectory {
            removeRetiredBundledAudioSources()
            seedBundledAudioSourcesIfNeeded()
            enableBundledAudioSourcesOnce()
            // Beta32: plugins imported before the
            // 查看音源 sync existed join the list now.
            syncAudioSourceOrder()
        }
    }

    /// Beta32 (user request): every installed plugin
    /// source — bundled or user-imported — shows up in
    /// 设置 → 查看音源 with its own switch and a place
    /// in the sort order. Called after install/remove
    /// and once at launch; passes this manager's own
    /// list so Settings never reaches back into a
    /// half-initialized `PluginManager.shared`.
    private func syncAudioSourceOrder() {
        guard isDefaultDirectory else { return }
        SettingsManager.shared.syncAudioSourceOrder(
            pluginIDs: plugins
                .filter {
                    $0.manifest.capabilities
                        .contains(.audioSource)
                }
                .map(\.id))
    }

    /// Beta32 (user request): 洛雪独家音源 / 独家音源V5 threw
    /// TypeError on load, so they are deleted, not just unseeded.
    /// Existing installs already have them on disk and enabled;
    /// purge those copies (script file + index entry) on launch.
    /// Their audio-source-order tokens are unknown to
    /// SettingsManager's normalization now and drop out there.
    private func removeRetiredBundledAudioSources() {
        for id in ["bundled-luoxue-dujia", "bundled-dujia-v5"] {
            remove(pluginID: id)
        }
    }

    private func seedBundledAudioSourcesIfNeeded() {
        let key = "settings.bundledAudioSourcesSeeded"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        for entry in BundledAudioSources.all
        where plugin(id: entry.id) == nil {
            guard let script = entry.script else { continue }
            _ = try? install(script: script, idOverride: entry.id,
                             nameOverride: entry.name)
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Beta28 (user request): bundled plugin sources default
    /// ON, manual off afterwards. One-time migration so an
    /// existing install (seeded disabled in Beta26/27) flips
    /// on once and later manual toggles stick.
    private func enableBundledAudioSourcesOnce() {
        let key = "settings.bundledAudioSourcesDefaultOnBeta28"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        for entry in BundledAudioSources.all {
            setEnabled(true, pluginID: entry.id)
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    var enabledPlugins: [InstalledPlugin] {
        plugins.filter(\.isEnabled)
    }

    /// Enabled plugins that declare the audio-source capability, in
    /// install order. This is the plugin leg of the resolution chain.
    var enabledAudioSourcePlugins: [InstalledPlugin] {
        enabledPlugins.filter { $0.manifest.capabilities.contains(.audioSource) }
    }

    func plugin(id: String) -> InstalledPlugin? {
        plugins.first { $0.id == id }
    }

    /// Installs (or replaces) a plugin from script text. The manifest is
    /// parsed from the script header; the script itself is stored verbatim
    /// and only ever executed inside `PluginRuntime`'s sandbox.
    /// Reinstalling keeps the previous enabled state.
    @discardableResult
    func install(script: String, idOverride: String? = nil,
                 nameOverride: String? = nil) throws -> InstalledPlugin {
        guard script.utf8.count <= Self.maximumScriptBytes else {
            throw PluginError.scriptTooLarge
        }
        guard let (parsed, origin) = PluginManifest.parse(script: script) else {
            throw PluginError.missingManifest
        }
        var manifest = parsed
        if let idOverride { manifest.id = idOverride }
        if let nameOverride { manifest.name = nameOverride }
        let fileName = "\(manifest.id).js"
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try Data(script.utf8).write(
                to: directory.appendingPathComponent(fileName), options: .atomic)
        } catch {
            throw PluginError.unreadableScript
        }
        let previous = plugin(id: manifest.id)
        let installed = InstalledPlugin(
            manifest: manifest,
            origin: origin,
            fileName: fileName,
            isEnabled: previous?.isEnabled ?? false,
            installedAt: previous?.installedAt ?? Date()
        )
        if let index = plugins.firstIndex(where: { $0.id == manifest.id }) {
            plugins[index] = installed
        } else {
            plugins.append(installed)
        }
        persistIndex()
        syncAudioSourceOrder()
        PluginRuntime.shared.invalidate(pluginID: manifest.id)
        RunLogStore.shared.log(
            "插件已安装：\(manifest.name) \(manifest.version)（\(origin.displayName)）",
            category: "plugin")
        return installed
    }

    /// Installs from a user-picked file URL (security-scoped when needed).
    @discardableResult
    func install(fileAt url: URL) throws -> InstalledPlugin {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw PluginError.unreadableScript
        }
        guard data.count <= Self.maximumScriptBytes else {
            throw PluginError.scriptTooLarge
        }
        guard let script = String(data: data, encoding: .utf8) else {
            throw PluginError.unreadableScript
        }
        return try install(script: script)
    }

    func setEnabled(_ enabled: Bool, pluginID: String) {
        guard let index = plugins.firstIndex(where: { $0.id == pluginID }) else { return }
        plugins[index].isEnabled = enabled
        persistIndex()
        if !enabled {
            PluginRuntime.shared.invalidate(pluginID: pluginID)
        }
        RunLogStore.shared.log(
            "插件\(enabled ? "已启用" : "已停用")：\(plugins[index].manifest.name)",
            category: "plugin")
    }

    func remove(pluginID: String) {
        guard let plugin = plugin(id: pluginID) else { return }
        plugins.removeAll { $0.id == pluginID }
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent(plugin.fileName))
        persistIndex()
        syncAudioSourceOrder()
        PluginRuntime.shared.invalidate(pluginID: pluginID)
        RunLogStore.shared.log("插件已删除：\(plugin.manifest.name)", category: "plugin")
    }

    func remove(atOffsets offsets: IndexSet) {
        let ids = offsets.map { plugins[$0].id }
        ids.forEach { remove(pluginID: $0) }
    }

    /// The stored script text, or nil when the file vanished.
    func scriptSource(for plugin: InstalledPlugin) -> String? {
        let url = directory.appendingPathComponent(plugin.fileName)
        guard let data = try? Data(contentsOf: url),
              data.count <= Self.maximumScriptBytes else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func loadIndex(from url: URL) -> [InstalledPlugin] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([InstalledPlugin].self, from: data)
        else { return [] }
        return decoded
    }

    private func persistIndex() {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(plugins)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            RunLogStore.shared.log(
                "插件索引保存失败：\(error.localizedDescription)",
                level: .warning, category: "plugin")
        }
    }
}
