import Combine
import Foundation

/// Stage 5: cross-platform favorites — one local list holding tracks
/// from QQ Music and plugin platforms (NetEase tracks keep using 我喜欢
/// 的音乐). Stored as platform refs under Application Support, deduped
/// by `platformID:trackID`, newest first. Directory injectable for tests,
/// mirroring `LocalMusicStore` / `PluginManager`.
@MainActor
final class CrossPlatformFavoritesStore: ObservableObject {
    static let shared = CrossPlatformFavoritesStore()

    @Published private(set) var favorites: [PlatformTrackRef] = []

    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("favorites.json") }

    init(directory: URL? = nil) {
        self.directory = directory
            ?? KitePaths.applicationSupport
                .appendingPathComponent("Platforms", isDirectory: true)
        favorites = Self.load(from: self.directory
            .appendingPathComponent("favorites.json"))
    }

    func contains(_ ref: PlatformTrackRef) -> Bool {
        favorites.contains { $0.id == ref.id }
    }

    /// Returns the new favorite state.
    @discardableResult
    func toggle(_ ref: PlatformTrackRef) -> Bool {
        if contains(ref) {
            favorites.removeAll { $0.id == ref.id }
            persist()
            return false
        }
        favorites.insert(ref, at: 0)
        persist()
        return true
    }

    func remove(_ ref: PlatformTrackRef) {
        favorites.removeAll { $0.id == ref.id }
        persist()
    }

    /// Pure dedupe used on load and covered by tests: first occurrence
    /// (newest) wins, order preserved.
    static func deduplicated(_ refs: [PlatformTrackRef]) -> [PlatformTrackRef] {
        var seen = Set<String>()
        return refs.filter { seen.insert($0.id).inserted }
    }

    private static func load(from url: URL) -> [PlatformTrackRef] {
        guard let data = try? Data(contentsOf: url),
              let refs = try? JSONDecoder().decode([PlatformTrackRef].self, from: data)
        else { return [] }
        return deduplicated(refs)
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(favorites)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            RunLogStore.shared.log(
                "跨平台收藏保存失败：\(error.localizedDescription)",
                level: .warning, category: "platforms")
        }
    }
}
