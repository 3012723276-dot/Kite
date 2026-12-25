import Combine
import Foundation

/// Beta7: local aggregate playlists — user-built playlists that live
/// only on this device (never uploaded) and can mix NetEase, QQ Music,
/// 汽水音乐 and plugin-platform tracks in one queue. Each entry stores
/// the unified `Track` value, which already round-trips through Codable
/// for both NetEase tracks (positive id) and platform tracks
/// (`platformRef`), so playback reuses the existing queue paths.
///
/// A playlist can be exported to a `.kiteplaylist` backup file (JSON:
/// name, intro, cover as base64, entries in order) and imported back
/// after reinstalling the app. Local-file tracks are not accepted:
/// their files would not survive a reinstall.
struct LocalPlaylistEntry: Codable, Hashable, Identifiable {
    var id: UUID
    var track: Track
    var addedAt: Date

    init(id: UUID = UUID(), track: Track, addedAt: Date = Date()) {
        self.id = id
        self.track = track
        self.addedAt = addedAt
    }

    private enum CodingKeys: String, CodingKey { case id, track, addedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        track = try c.decode(Track.self, forKey: .track)
        addedAt = (try? c.decode(Date.self, forKey: .addedAt)) ?? Date()
    }

    /// Stable identity of the underlying song across platforms, used to
    /// refuse duplicates inside one playlist.
    var identityKey: String { Self.identityKey(for: track) }

    static func identityKey(for track: Track) -> String {
        if let ref = track.platformRef { return "platform:\(ref.id)" }
        return "netease:\(track.id)"
    }

    /// Whether this entry can be rebuilt and played after a restore:
    /// a NetEase track with a positive id, or a platform track with a
    /// non-empty platform/track id. Local files never qualify.
    var isRestorable: Bool {
        if track.isLocal { return false }
        if let ref = track.platformRef {
            return !ref.platformID.isEmpty && !ref.trackID.isEmpty
        }
        return track.id > 0
    }
}

struct LocalAggregatePlaylist: Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var intro: String
    /// JPEG cover picked from the photo library, stored inline so the
    /// backup file is self-contained.
    var coverData: Data?
    var entries: [LocalPlaylistEntry]
    var createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), name: String, intro: String = "",
         coverData: Data? = nil, entries: [LocalPlaylistEntry] = [],
         createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.intro = intro
        self.coverData = coverData
        self.entries = entries
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, intro, coverData, entries, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        intro = (try? c.decode(String.self, forKey: .intro)) ?? ""
        coverData = try? c.decode(Data.self, forKey: .coverData)
        entries = (try? c.decode([LocalPlaylistEntry].self, forKey: .entries)) ?? []
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? createdAt
    }

    var tracks: [Track] { entries.map(\.track) }
}

/// On-disk backup envelope (`.kiteplaylist`, JSON).
struct LocalPlaylistBackup: Codable {
    static let formatIdentifier = "kite.local-playlist"
    static let currentVersion = 1
    static let fileExtension = "kiteplaylist"
    /// Sanity caps so a hostile/corrupt file cannot bloat the library.
    static let maxEntries = 5000
    static let maxCoverBytes = 8 * 1024 * 1024

    var format: String
    var version: Int
    var exportedAt: Date
    var playlist: LocalAggregatePlaylist

    enum BackupError: LocalizedError {
        case notABackup
        case unsupportedVersion(Int)
        case emptyName
        case noRestorableTracks

        var errorDescription: String? {
            switch self {
            case .notABackup:
                return String(localized: "这不是 Pinely 本地歌单备份文件")
            case .unsupportedVersion(let version):
                return String(localized: "备份文件版本 \(version) 不受支持，请更新 Pinely 后再导入")
            case .emptyName:
                return String(localized: "备份文件里的歌单没有名称")
            case .noRestorableTracks:
                return String(localized: "备份文件里没有可恢复的歌曲")
            }
        }
    }

    static func encode(_ playlist: LocalAggregatePlaylist) throws -> Data {
        let backup = LocalPlaylistBackup(
            format: formatIdentifier, version: currentVersion,
            exportedAt: Date(), playlist: playlist)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(backup)
    }

    /// Parses and validates a backup file, returning a cleaned playlist:
    /// trimmed name, unrestorable/duplicate entries dropped (order kept),
    /// oversized cover dropped. The returned playlist gets a fresh id so
    /// importing never overwrites an existing playlist.
    static func decode(_ data: Data) throws -> LocalAggregatePlaylist {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup: LocalPlaylistBackup
        do {
            backup = try decoder.decode(LocalPlaylistBackup.self, from: data)
        } catch {
            throw BackupError.notABackup
        }
        guard backup.format == formatIdentifier else {
            throw BackupError.notABackup
        }
        guard backup.version <= currentVersion else {
            throw BackupError.unsupportedVersion(backup.version)
        }
        var playlist = backup.playlist
        playlist.name = playlist.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !playlist.name.isEmpty else { throw BackupError.emptyName }
        if let cover = playlist.coverData, cover.count > maxCoverBytes {
            playlist.coverData = nil
        }
        var seen = Set<String>()
        playlist.entries = Array(playlist.entries
            .filter { $0.isRestorable && seen.insert($0.identityKey).inserted }
            .prefix(maxEntries))
        guard !playlist.entries.isEmpty else {
            throw BackupError.noRestorableTracks
        }
        playlist.id = UUID()
        playlist.updatedAt = Date()
        return playlist
    }
}

/// Device-global store (deliberately not account-scoped: these playlists
/// belong to the phone, not to any music account) under Application
/// Support. Directory injectable for tests, mirroring
/// `CrossPlatformFavoritesStore`.
@MainActor
final class LocalAggregatePlaylistStore: ObservableObject {
    static let shared = LocalAggregatePlaylistStore()

    @Published private(set) var playlists: [LocalAggregatePlaylist] = []

    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("playlists.json") }

    init(directory: URL? = nil) {
        self.directory = directory
            ?? KitePaths.applicationSupport
                .appendingPathComponent("LocalPlaylists", isDirectory: true)
        playlists = Self.load(from: self.directory
            .appendingPathComponent("playlists.json"))
    }

    func playlist(id: UUID) -> LocalAggregatePlaylist? {
        playlists.first { $0.id == id }
    }

    @discardableResult
    func create(name: String, intro: String = "", coverData: Data? = nil)
        -> LocalAggregatePlaylist {
        let playlist = LocalAggregatePlaylist(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            intro: intro, coverData: coverData)
        playlists.insert(playlist, at: 0)
        persist()
        return playlist
    }

    func update(id: UUID, name: String, intro: String, coverData: Data?) {
        mutate(id) {
            $0.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.intro = intro
            $0.coverData = coverData
        }
    }

    func delete(id: UUID) {
        playlists.removeAll { $0.id == id }
        persist()
    }

    /// Batch delete from the multi-select mode; persists once.
    func delete(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        playlists.removeAll { ids.contains($0.id) }
        persist()
    }

    /// Appends a track unless the same song is already in the playlist.
    /// Returns whether it was added.
    @discardableResult
    func add(_ track: Track, to playlistID: UUID) -> Bool {
        guard !track.isLocal,
              let index = playlists.firstIndex(where: { $0.id == playlistID })
        else { return false }
        let key = LocalPlaylistEntry.identityKey(for: track)
        guard !playlists[index].entries.contains(where: { $0.identityKey == key })
        else { return false }
        playlists[index].entries.append(LocalPlaylistEntry(track: track))
        playlists[index].updatedAt = Date()
        persist()
        return true
    }

    /// Copies a synced platform playlist into a new local aggregate
    /// playlist (for backup/export). Duplicates and non-restorable
    /// tracks are dropped, order is preserved, and a name clash is
    /// renamed with the「导入」suffix instead of overwriting. The
    /// platform playlist itself is never touched.
    @discardableResult
    func importAsLocalPlaylist(name: String, intro: String = "",
                               tracks: [Track])
        -> (playlist: LocalAggregatePlaylist, addedCount: Int) {
        var seen = Set<String>()
        let entries = tracks.compactMap { track -> LocalPlaylistEntry? in
            let entry = LocalPlaylistEntry(track: track)
            guard entry.isRestorable,
                  seen.insert(entry.identityKey).inserted else { return nil }
            return entry
        }
        let playlist = LocalAggregatePlaylist(
            name: Self.uniqueName(
                name.trimmingCharacters(in: .whitespacesAndNewlines),
                existing: playlists.map(\.name)),
            intro: intro, entries: entries)
        playlists.insert(playlist, at: 0)
        persist()
        return (playlist, entries.count)
    }

    func removeEntry(_ entryID: UUID, from playlistID: UUID) {
        mutate(playlistID) { $0.entries.removeAll { $0.id == entryID } }
    }

    /// Drag-to-reorder (List `onMove` offsets). The new order is what
    /// gets persisted and exported.
    func moveEntries(in playlistID: UUID, fromOffsets: IndexSet, toOffset: Int) {
        mutate(playlistID) {
            $0.entries = Self.moved($0.entries, fromOffsets: fromOffsets,
                                    toOffset: toOffset)
        }
    }

    /// Pure reorder matching SwiftUI's `move(fromOffsets:toOffset:)`
    /// semantics, kept here so it is unit-testable without SwiftUI.
    static func moved<T>(_ array: [T], fromOffsets: IndexSet, toOffset: Int) -> [T] {
        let moving = fromOffsets.sorted().compactMap {
            array.indices.contains($0) ? array[$0] : nil
        }
        var rest = array.enumerated()
            .filter { !fromOffsets.contains($0.offset) }
            .map(\.element)
        let removedBefore = fromOffsets.filter { $0 < toOffset }.count
        let destination = min(max(toOffset - removedBefore, 0), rest.count)
        rest.insert(contentsOf: moving, at: destination)
        return rest
    }

    func exportData(for playlistID: UUID) throws -> Data? {
        guard let playlist = playlist(id: playlistID) else { return nil }
        return try LocalPlaylistBackup.encode(playlist)
    }

    /// Imports a backup file. A name clash never overwrites: the copy is
    /// renamed with an「导入」suffix (numbered if needed).
    @discardableResult
    func importBackup(_ data: Data) throws -> LocalAggregatePlaylist {
        var playlist = try LocalPlaylistBackup.decode(data)
        playlist.name = Self.uniqueName(
            playlist.name, existing: playlists.map(\.name))
        playlists.insert(playlist, at: 0)
        persist()
        return playlist
    }

    static func uniqueName(_ name: String, existing: [String]) -> String {
        guard existing.contains(name) else { return name }
        let imported = String(localized: "\(name)（导入）")
        guard existing.contains(imported) else { return imported }
        var number = 2
        while existing.contains(String(localized: "\(name)（导入 \(number)）")) {
            number += 1
        }
        return String(localized: "\(name)（导入 \(number)）")
    }

    private func mutate(_ id: UUID, _ change: (inout LocalAggregatePlaylist) -> Void) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        change(&playlists[index])
        playlists[index].updatedAt = Date()
        persist()
    }

    private static func load(from url: URL) -> [LocalAggregatePlaylist] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([LocalAggregatePlaylist].self, from: data)) ?? []
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(playlists)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            RunLogStore.shared.log(
                "本地聚合歌单保存失败：\(error.localizedDescription)",
                level: .warning, category: "local-playlists")
        }
    }
}
