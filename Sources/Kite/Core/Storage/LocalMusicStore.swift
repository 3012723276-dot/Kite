import AVFoundation
import Combine
import Foundation

/// Imported local audio files (stage 2). Deliberately separate from
/// `OfflineStore`/`DownloadManager`: those manage NetEase downloads keyed
/// by account + track + quality, while local files are the user's own,
/// account-independent device library. Files are copied into
/// `Application Support/Kite/LocalMusic/Files` and indexed in
/// `index.json` beside them; deleting an item removes both.
@MainActor
final class LocalMusicStore: ObservableObject {
    static let shared = LocalMusicStore()

    struct Item: Codable, Identifiable, Equatable {
        let id: UUID
        /// Stored file name inside the Files directory (unique per import).
        let fileName: String
        var title: String
        var artist: String
        var album: String
        var durationMS: Int
        let byteCount: Int64
        let importedAt: Date

        var track: Track {
            Track(localFileName: fileName, name: title, artist: artist,
                  album: album, durationMS: durationMS)
        }
    }

    enum ImportError: LocalizedError {
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let name):
                return String(localized: "无法读取文件：\(name)")
            }
        }
    }

    @Published private(set) var items: [Item] = []

    private let directory: URL

    var filesDirectory: URL {
        directory.appendingPathComponent("Files", isDirectory: true)
    }

    private var indexURL: URL {
        directory.appendingPathComponent("index.json")
    }

    /// - Parameter directory: storage directory; defaults to
    ///   `KitePaths.applicationSupport/LocalMusic`. Tests inject a
    ///   temporary directory.
    init(directory: URL? = nil) {
        self.directory = directory
            ?? KitePaths.applicationSupport.appendingPathComponent("LocalMusic", isDirectory: true)
        self.items = Self.loadIndex(from: indexURL)
    }

    func fileURL(for item: Item) -> URL {
        filesDirectory.appendingPathComponent(item.fileName)
    }

    /// Resolves a local track back to its file, or nil when the file is
    /// gone (deleted outside the app, index restored without files…).
    func fileURL(forTrack track: Track) -> URL? {
        guard let fileName = track.localFileName else { return nil }
        let url = filesDirectory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var tracks: [Track] { items.map(\.track) }

    /// Copies the picked files into the library and indexes them. Returns
    /// the items that were added; unreadable files throw after any earlier
    /// files in the batch have been kept.
    @discardableResult
    func importFiles(_ urls: [URL]) async throws -> [Item] {
        var added: [Item] = []
        for url in urls {
            added.append(try await importFile(url))
        }
        return added
    }

    func delete(_ item: Item) {
        items.removeAll { $0.id == item.id }
        try? FileManager.default.removeItem(at: fileURL(for: item))
        persistIndex()
    }

    func delete(atOffsets offsets: IndexSet) {
        for item in offsets.map({ items[$0] }) {
            delete(item)
        }
    }

    // MARK: - Import

    private func importFile(_ source: URL) async throws -> Item {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: filesDirectory,
                                            withIntermediateDirectories: true)
        } catch {
            throw ImportError.unreadable(source.lastPathComponent)
        }

        let storedName = Self.uniqueFileName(
            for: source.lastPathComponent,
            existing: Set(items.map(\.fileName))
        )
        let destination = filesDirectory.appendingPathComponent(storedName)
        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            throw ImportError.unreadable(source.lastPathComponent)
        }

        let attributes = try? fileManager.attributesOfItem(atPath: destination.path)
        let byteCount = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let metadata = await Self.readMetadata(from: destination)

        let fallbackTitle = source.deletingPathExtension().lastPathComponent
        let item = Item(
            id: UUID(),
            fileName: storedName,
            title: metadata.title ?? fallbackTitle,
            artist: metadata.artist ?? "",
            album: metadata.album ?? "",
            durationMS: metadata.durationMS,
            byteCount: byteCount,
            importedAt: Date()
        )
        items.append(item)
        items.sort { $0.importedAt < $1.importedAt }
        persistIndex()
        return item
    }

    /// Best-effort tag/duration read; any failure leaves filename-derived
    /// fields and a zero duration (the player learns the real duration
    /// from the asset when it loads).
    private static func readMetadata(from url: URL) async
        -> (title: String?, artist: String?, album: String?, durationMS: Int) {
        let asset = AVURLAsset(url: url)
        var durationMS = 0
        if let duration = try? await asset.load(.duration), duration.isNumeric {
            durationMS = Int(duration.seconds * 1000)
        }
        var title: String?
        var artist: String?
        var album: String?
        if let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata {
                guard let loaded = try? await item.load(.stringValue),
                      let value = loaded, !value.isEmpty else { continue }
                switch item.commonKey {
                case .commonKeyTitle: title = value
                case .commonKeyArtist: artist = value
                case .commonKeyAlbumName: album = value
                default: break
                }
            }
        }
        return (title, artist, album, durationMS)
    }

    /// `song.mp3`, `song-2.mp3`, … — never overwrites an earlier import.
    nonisolated static func uniqueFileName(for proposed: String,
                                           existing: Set<String>) -> String {
        let sanitized = proposed
            .components(separatedBy: CharacterSet(charactersIn: "/:"))
            .joined(separator: "-")
        let name = sanitized.isEmpty ? "audio" : sanitized
        guard existing.contains(name) else { return name }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var counter = 2
        while true {
            let candidate = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
            if !existing.contains(candidate) { return candidate }
            counter += 1
        }
    }

    // MARK: - Index persistence

    private static func loadIndex(from url: URL) -> [Item] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([Item].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.importedAt < $1.importedAt }
    }

    private func persistIndex() {
        do {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(items)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            // The files are already copied; a failed index write is
            // surfaced by the items simply not surviving a relaunch.
            RunLogStore.shared.log("本地音乐索引写入失败：\(error.localizedDescription)",
                                   level: .warning, category: "local-music")
        }
    }
}
