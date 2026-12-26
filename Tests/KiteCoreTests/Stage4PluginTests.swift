import Foundation
import Testing
@testable import KiteCore

@Suite("Stage 4: plugins and custom sources")
struct Stage4PluginTests {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KiteStage4Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    // MARK: - Manifest parsing

    @Test func parsesNativeManifestComment() throws {
        let script = """
        /* kite-plugin {
          "id": "Example.Source",
          "name": "示例音源",
          "version": "1.2",
          "author": "某人",
          "capabilities": ["audioSource", "search", "bogus"]
        } */
        kite.register({ resolveAudioSource(track, quality, cb) { cb(null, {url: "https://example.com/a.mp3"}); } });
        """
        let parsed = try #require(PluginManifest.parse(script: script))
        #expect(parsed.origin == .kitePlugin)
        #expect(parsed.manifest.id == "example.source")
        #expect(parsed.manifest.name == "示例音源")
        #expect(parsed.manifest.version == "1.2")
        // Unknown capabilities are dropped, known ones kept in order.
        #expect(parsed.manifest.capabilities == [.audioSource, .search])
    }

    @Test func parsesLXHeader() throws {
        let script = """
        /*!
         * @name 我的音源
         * @description 一个自定义音源
         * @version 0.3
         * @author 作者甲
         */
        lx.on('request', async () => 'https://example.com/a.mp3');
        lx.send('inited', { sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] } } });
        """
        let parsed = try #require(PluginManifest.parse(script: script))
        #expect(parsed.origin == .lxCustomSource)
        #expect(parsed.manifest.name == "我的音源")
        #expect(parsed.manifest.version == "0.3")
        #expect(parsed.manifest.author == "作者甲")
        #expect(parsed.manifest.capabilities == [.audioSource])
        // CJK-only name still yields a file-system-safe id.
        #expect(!parsed.manifest.id.isEmpty)
        #expect(parsed.manifest.id.allSatisfy { $0.isASCII })
        #expect(PluginManifest.looksLikeLXScript(script))
    }

    @Test func rejectsScriptWithoutManifest() {
        #expect(PluginManifest.parse(script: "console.log('hi')") == nil)
    }

    @Test func manifestDecodingIsTolerant() throws {
        let json = #"{"name":"只有名字","version":2,"capabilities":"nope"}"#
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(json.utf8))
        #expect(manifest.name == "只有名字")
        #expect(manifest.version == "2.0")
        #expect(manifest.capabilities == [.audioSource])
        #expect(manifest.apiVersion == 1)
    }

    @Test func sanitizesIDs() {
        #expect(PluginManifest.sanitizedID("  My Plugin!! v2 ") == "my-plugin-v2")
        #expect(PluginManifest.sanitizedID("../../etc/passwd") == "etc-passwd")
        #expect(PluginManifest.sanitizedID("", fallbackName: "音源") .hasPrefix("plugin-"))
    }

    // MARK: - Manager

    @Test @MainActor func installToggleRemoveRoundTrip() throws {
        let directory = try temporaryDirectory()
        let manager = PluginManager(directory: directory)
        let script = """
        /* kite-plugin {"id":"demo","name":"Demo","version":"1.0"} */
        kite.register({ resolveAudioSource(t, q, cb) { cb(null, {url: "https://example.com/x.mp3"}); } });
        """
        let installed = try manager.install(script: script)
        #expect(installed.isEnabled == false) // opt-in by default
        #expect(manager.plugins.count == 1)
        #expect(manager.scriptSource(for: installed) == script)
        #expect(manager.enabledAudioSourcePlugins.isEmpty)

        manager.setEnabled(true, pluginID: "demo")
        #expect(manager.enabledAudioSourcePlugins.map(\.id) == ["demo"])

        // A fresh manager over the same directory sees the persisted index.
        let reloaded = PluginManager(directory: directory)
        #expect(reloaded.plugins.map(\.id) == ["demo"])
        #expect(reloaded.plugins.first?.isEnabled == true)

        // Reinstall keeps the enabled state.
        _ = try reloaded.install(script: script)
        #expect(reloaded.plugins.first?.isEnabled == true)

        reloaded.remove(pluginID: "demo")
        #expect(reloaded.plugins.isEmpty)
        #expect(PluginManager(directory: directory).plugins.isEmpty)
    }

    @Test @MainActor func installRejectsMissingManifest() throws {
        let manager = try PluginManager(directory: temporaryDirectory())
        #expect(throws: PluginManager.PluginError.self) {
            _ = try manager.install(script: "alert(1)")
        }
    }

    // MARK: - Priority and quality mapping

    @Test func attemptOrderRespectsPriority() {
        #expect(PluginSourcePriority.attemptOrder(
            priority: .afterBuiltin, builtinAvailable: true, pluginAvailable: true)
            == [.builtin, .plugin])
        #expect(PluginSourcePriority.attemptOrder(
            priority: .beforeBuiltin, builtinAvailable: true, pluginAvailable: true)
            == [.plugin, .builtin])
        #expect(PluginSourcePriority.attemptOrder(
            priority: .afterBuiltin, builtinAvailable: false, pluginAvailable: true)
            == [.plugin])
        #expect(PluginSourcePriority.attemptOrder(
            priority: .beforeBuiltin, builtinAvailable: true, pluginAvailable: false)
            == [.builtin])
        #expect(PluginSourcePriority.attemptOrder(
            priority: .afterBuiltin, builtinAvailable: false, pluginAvailable: false)
            .isEmpty)
    }

    @Test func lxQualityMapping() {
        #expect(LXQuality.lxQuality(for: .standard) == "128k")
        #expect(LXQuality.lxQuality(for: .exhigh) == "320k")
        #expect(LXQuality.lxQuality(for: .lossless) == "flac")
        #expect(LXQuality.lxQuality(for: .hires) == "flac24bit")
        // Best declared quality at or below the request.
        #expect(LXQuality.bestMatch(for: .exhigh, declared: ["128k", "320k", "flac"]) == "320k")
        #expect(LXQuality.bestMatch(for: .lossless, declared: ["128k", "320k"]) == "320k")
        // Nothing at or below: take the lowest declared.
        #expect(LXQuality.bestMatch(for: .standard, declared: ["320k", "flac"]) == "320k")
        // No declaration: pass the mapped quality through.
        #expect(LXQuality.bestMatch(for: .higher, declared: []) == "192k")
    }

    // MARK: - Runtime (sandboxed JS)

    private func demoTrack() -> Track {
        Track(localFileName: "x.mp3", name: "歌", artist: "歌手",
              album: "", durationMS: 1000)
    }

    @Test func runtimeResolvesThroughNativePlugin() async throws {
        let script = """
        /* kite-plugin {"id":"runtime-demo","name":"Runtime Demo"} */
        kite.register({
          resolveAudioSource(track, quality, callback) {
            callback(null, { url: 'https://example.com/' + track.id + '-' + quality + '.mp3' });
          }
        });
        """
        let plugin = InstalledPlugin(
            manifest: PluginManifest(id: "runtime-demo", name: "Runtime Demo"),
            origin: .kitePlugin, fileName: "runtime-demo.js",
            isEnabled: true, installedAt: Date())
        let resolved = await PluginRuntime.shared.resolveAudioSource(
            plugin: plugin, track: demoTrack(), quality: .exhigh, script: script)
        #expect(resolved?.pluginID == "runtime-demo")
        #expect(resolved?.url.scheme == "https")
        #expect(resolved?.url.absoluteString.contains("exhigh") == true)
        PluginRuntime.shared.invalidate(pluginID: plugin.id)
    }

    @Test func runtimeResolvesThroughLXScript() async throws {
        let script = """
        /*!
         * @name LX Demo
         * @version 1.0
         */
        lx.on('request', async ({action, source, info}) => {
          if (action !== 'musicUrl') throw new Error('unsupported');
          return 'https://example.com/' + source + '/' + info.type + '/' + info.musicInfo.songmid + '.mp3';
        });
        lx.send('inited', { sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] } } });
        """
        let plugin = InstalledPlugin(
            manifest: PluginManifest(id: "lx-demo", name: "LX Demo"),
            origin: .lxCustomSource, fileName: "lx-demo.js",
            isEnabled: true, installedAt: Date())
        let resolved = await PluginRuntime.shared.resolveAudioSource(
            plugin: plugin, track: demoTrack(), quality: .lossless, script: script)
        // Declared qualitys cap at 320k even though lossless was requested.
        #expect(resolved?.url.absoluteString.contains("/wy/320k/") == true)
        PluginRuntime.shared.invalidate(pluginID: plugin.id)
    }

    @Test func runtimeRejectsNonHTTPSPluginURLs() async throws {
        let script = """
        /* kite-plugin {"id":"http-demo","name":"HTTP Demo"} */
        kite.register({
          resolveAudioSource(track, quality, callback) {
            callback(null, { url: 'http://example.com/x.mp3' });
          }
        });
        """
        let plugin = InstalledPlugin(
            manifest: PluginManifest(id: "http-demo", name: "HTTP Demo"),
            origin: .kitePlugin, fileName: "http-demo.js",
            isEnabled: true, installedAt: Date())
        let resolved = await PluginRuntime.shared.resolveAudioSource(
            plugin: plugin, track: demoTrack(), quality: .standard, script: script)
        #expect(resolved == nil)
        PluginRuntime.shared.invalidate(pluginID: plugin.id)
    }

    @Test func bundledAudioSourcesDecodeAndParse() {
        // Beta32: 洛雪独家音源 / 独家音源V5 deleted (TypeError
        // on load); six bundled sources remain.
        #expect(BundledAudioSources.all.count == 6)
        #expect(Set(BundledAudioSources.all.map(\.id)).count == 6)
        #expect(!BundledAudioSources.all.contains {
            $0.id == "bundled-luoxue-dujia" || $0.id == "bundled-dujia-v5"
        })
        for entry in BundledAudioSources.all {
            let script = entry.script
            #expect(script != nil)
            #expect(PluginManifest.parse(script: script ?? "")?.origin
                    == .lxCustomSource)
        }
    }
}
