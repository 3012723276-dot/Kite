import Foundation
import Testing
@testable import KiteCore

@Suite("Beta7: local aggregate playlists")
@MainActor
struct LocalAggregatePlaylistTests {
    private func neteaseTrack(id: Int, name: String = "网易云歌曲") -> Track {
        let json = """
        {"id":\(id),"name":"\(name)","ar":[{"id":1,"name":"歌手"}],
         "al":{"id":2,"name":"专辑","picUrl":"https://example.com/c.jpg"},
         "dt":200000,"fee":0}
        """
        return try! JSONDecoder().decode(Track.self, from: Data(json.utf8))
    }

    private func platformTrack(platformID: String = "qqmusic",
                               trackID: String = "abc",
                               title: String = "平台歌曲") -> Track {
        Track(platformRef: PlatformTrackRef(
            platformID: platformID, trackID: trackID, title: title,
            artist: "歌手", album: "专辑", durationMS: 180_000,
            coverURL: "https://example.com/p.jpg"))
    }

    private func makeStore() -> (LocalAggregatePlaylistStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kite-local-playlist-tests-\(UUID().uuidString)",
                                    isDirectory: true)
        return (LocalAggregatePlaylistStore(directory: directory), directory)
    }

    // MARK: - Backup round trip

    @Test func backupRoundTripKeepsOrderCoverAndPlatforms() throws {
        let playlist = LocalAggregatePlaylist(
            name: "我的聚合", intro: "简介", coverData: Data([0xFF, 0xD8, 0xFF]),
            entries: [
                LocalPlaylistEntry(track: platformTrack(trackID: "q1")),
                LocalPlaylistEntry(track: neteaseTrack(id: 42)),
                LocalPlaylistEntry(track: platformTrack(
                    platformID: "qishui", trackID: "s1", title: "汽水歌")),
            ])
        let data = try LocalPlaylistBackup.encode(playlist)
        // Cover travels as base64 inside the JSON.
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"format\" : \"kite.local-playlist\""))
        #expect(text.contains(Data([0xFF, 0xD8, 0xFF]).base64EncodedString()))

        let restored = try LocalPlaylistBackup.decode(data)
        #expect(restored.id != playlist.id)
        #expect(restored.name == "我的聚合")
        #expect(restored.intro == "简介")
        #expect(restored.coverData == Data([0xFF, 0xD8, 0xFF]))
        #expect(restored.entries.map(\.identityKey) == [
            "platform:qqmusic:q1", "netease:42", "platform:qishui:s1",
        ])
        // Restored tracks rebuild the same queue identities.
        #expect(restored.tracks.map(\.id) == playlist.tracks.map(\.id))
        #expect(restored.tracks[1].album.picUrl == "https://example.com/c.jpg")
    }

    @Test func backupDecodeRejectsGarbageAndFutureVersions() throws {
        #expect(throws: LocalPlaylistBackup.BackupError.self) {
            try LocalPlaylistBackup.decode(Data("not json".utf8))
        }
        #expect(throws: LocalPlaylistBackup.BackupError.self) {
            try LocalPlaylistBackup.decode(Data(
                #"{"format":"other","version":1,"exportedAt":"2026-12-24T00:00:00Z","playlist":{"name":"x","entries":[]}}"#.utf8))
        }
        let playlist = LocalAggregatePlaylist(
            name: "x", entries: [LocalPlaylistEntry(track: neteaseTrack(id: 1))])
        var backup = LocalPlaylistBackup(
            format: LocalPlaylistBackup.formatIdentifier,
            version: LocalPlaylistBackup.currentVersion + 1,
            exportedAt: Date(), playlist: playlist)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        #expect(throws: LocalPlaylistBackup.BackupError.self) {
            try LocalPlaylistBackup.decode(encoder.encode(backup))
        }
        backup.version = LocalPlaylistBackup.currentVersion
        backup.playlist.name = "   "
        #expect(throws: LocalPlaylistBackup.BackupError.self) {
            try LocalPlaylistBackup.decode(encoder.encode(backup))
        }
    }

    @Test func backupDecodeDropsDuplicatesAndUnrestorable() throws {
        let local = Track(localFileName: "a.mp3", name: "本地", artist: "",
                          album: "", durationMS: 1000)
        let playlist = LocalAggregatePlaylist(name: "混合", entries: [
            LocalPlaylistEntry(track: neteaseTrack(id: 7)),
            LocalPlaylistEntry(track: neteaseTrack(id: 7)),
            LocalPlaylistEntry(track: local),
            LocalPlaylistEntry(track: platformTrack(trackID: "")),
            LocalPlaylistEntry(track: platformTrack(trackID: "ok")),
        ])
        let restored = try LocalPlaylistBackup.decode(
            LocalPlaylistBackup.encode(playlist))
        #expect(restored.entries.map(\.identityKey)
                == ["netease:7", "platform:qqmusic:ok"])
    }

    // MARK: - Reorder

    @Test func movedMatchesListOnMoveSemantics() {
        let base = ["a", "b", "c", "d"]
        #expect(LocalAggregatePlaylistStore.moved(
            base, fromOffsets: [0], toOffset: 3) == ["b", "c", "a", "d"])
        #expect(LocalAggregatePlaylistStore.moved(
            base, fromOffsets: [3], toOffset: 0) == ["d", "a", "b", "c"])
        #expect(LocalAggregatePlaylistStore.moved(
            base, fromOffsets: [1, 2], toOffset: 4) == ["a", "d", "b", "c"])
        #expect(LocalAggregatePlaylistStore.moved(
            base, fromOffsets: [2], toOffset: 2) == base)
    }

    // MARK: - Store

    @Test func storeCRUDDedupeReorderAndPersistence() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let playlist = store.create(name: "  聚合  ", intro: "hi")
        #expect(playlist.name == "聚合")
        #expect(store.add(neteaseTrack(id: 1), to: playlist.id))
        #expect(store.add(platformTrack(), to: playlist.id))
        // Same song again, and a local file, are both refused.
        #expect(!store.add(neteaseTrack(id: 1), to: playlist.id))
        #expect(!store.add(Track(localFileName: "x.mp3", name: "x",
                                  artist: "", album: "", durationMS: 1),
                            to: playlist.id))

        store.moveEntries(in: playlist.id, fromOffsets: [1], toOffset: 0)
        #expect(store.playlist(id: playlist.id)?.entries.map(\.identityKey)
                == ["platform:qqmusic:abc", "netease:1"])

        // A fresh store over the same directory sees the same order.
        let reloaded = LocalAggregatePlaylistStore(directory: directory)
        #expect(reloaded.playlist(id: playlist.id)?.entries.map(\.identityKey)
                == ["platform:qqmusic:abc", "netease:1"])

        let entryID = try #require(
            reloaded.playlist(id: playlist.id)?.entries.first?.id)
        reloaded.removeEntry(entryID, from: playlist.id)
        #expect(reloaded.playlist(id: playlist.id)?.entries.count == 1)
        reloaded.delete(id: playlist.id)
        #expect(reloaded.playlists.isEmpty)
    }

    @Test func importRenamesOnNameClash() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let original = store.create(name: "聚合")
        store.add(neteaseTrack(id: 9), to: original.id)
        let data = try #require(store.exportData(for: original.id))

        // The rename suffix is localized, so assert shape, not wording.
        let first = try store.importBackup(data)
        #expect(first.name != "聚合")
        #expect(first.name.hasPrefix("聚合"))
        #expect(first.entries.count == 1)
        let second = try store.importBackup(data)
        #expect(second.name != first.name)
        #expect(second.name.hasPrefix("聚合"))
        #expect(store.playlists.count == 3)
        // The original is untouched.
        #expect(store.playlist(id: original.id)?.name == "聚合")
    }
}
