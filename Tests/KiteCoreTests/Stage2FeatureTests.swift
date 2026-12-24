import Foundation
import Testing
@testable import KiteCore

@Suite("Stage 2: comments, listening report, local music")
struct Stage2FeatureTests {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KiteStage2Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    // MARK: - Song comments decoding

    @Test func decodesCommentsPageTolerantly() throws {
        let json = """
        {
          "code": 200,
          "total": 3,
          "more": true,
          "hotComments": [
            {"commentId": 9007199254740993,
             "user": {"userId": 1, "nickname": "甲", "avatarUrl": "https://example.com/a.jpg"},
             "content": "热门", "time": 1766534400000, "likedCount": 42,
             "beReplied": [{"user": {"userId": 2, "nickname": "乙"}, "content": "原评论"}]}
          ],
          "comments": [
            {"commentId": "123", "content": "最新"},
            {"content": "缺字段也不崩"}
          ]
        }
        """
        let page = try JSONDecoder().decode(SongCommentsPage.self, from: Data(json.utf8))
        #expect(page.total == 3)
        #expect(page.more)
        #expect(page.hotComments.count == 1)
        #expect(page.hotComments[0].commentId == 9_007_199_254_740_993)
        #expect(page.hotComments[0].likedCount == 42)
        #expect(page.hotComments[0].beReplied.first?.content == "原评论")
        #expect(page.comments.count == 2)
        #expect(page.comments[0].commentId == 123)
        #expect(page.comments[1].user == nil)
        #expect(page.comments[1].likedCount == 0)
    }

    @Test func decodesEmptyCommentsPage() throws {
        let page = try JSONDecoder().decode(
            SongCommentsPage.self, from: Data(#"{"code":200}"#.utf8))
        #expect(page.hotComments.isEmpty)
        #expect(page.comments.isEmpty)
        #expect(!page.more)
    }

    // MARK: - Listening stats aggregation

    private func event(daysAgo: Int, trackID: Int, name: String,
                       artists: String, seconds: Int, now: Date) -> ListeningStatsStore.Event {
        ListeningStatsStore.Event(
            date: now.addingTimeInterval(TimeInterval(-daysAgo * 86_400)),
            trackID: trackID, trackName: name, artistNames: artists,
            albumName: "", artworkURL: nil, seconds: seconds)
    }

    @Test func aggregatesReportByPeriod() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // Wednesday 2026-12-24 12:00 UTC.
        let now = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 24, hour: 12))!
        let events = [
            event(daysAgo: 0, trackID: 1, name: "A", artists: "甲 / 乙", seconds: 200, now: now),
            event(daysAgo: 1, trackID: 1, name: "A", artists: "甲 / 乙", seconds: 180, now: now),
            event(daysAgo: 2, trackID: 2, name: "B", artists: "甲", seconds: 100, now: now),
            event(daysAgo: 40, trackID: 3, name: "C", artists: "丙", seconds: 300, now: now),
        ]

        let month = ListeningStatsStore.aggregate(
            events: events, period: .month, now: now, calendar: calendar)
        #expect(month.playCount == 3)
        #expect(month.totalSeconds == 480)
        #expect(month.distinctTracks == 2)
        #expect(month.topTracks.first?.trackID == 1)
        #expect(month.topTracks.first?.plays == 2)
        // Collaboration credits count for each artist.
        #expect(month.topArtists.first?.name == "甲")
        #expect(month.topArtists.first?.plays == 3)
        #expect(month.topArtists.contains { $0.name == "乙" && $0.plays == 2 })

        let all = ListeningStatsStore.aggregate(
            events: events, period: .all, now: now, calendar: calendar)
        #expect(all.playCount == 4)
        #expect(all.totalSeconds == 780)

        let empty = ListeningStatsStore.aggregate(
            events: [], period: .week, now: now, calendar: calendar)
        #expect(empty == .empty)
    }

    @MainActor
    @Test func statsStoreIsolatesScopesAndPersists() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let track = Track(localFileName: "a.mp3", name: "A", artist: "甲",
                          album: "", durationMS: 200_000)
        let store = ListeningStatsStore(directory: directory, scope: "netease:1")
        store.record(track: track, seconds: 120)
        store.record(track: track, seconds: 0) // ignored
        #expect(store.events.count == 1)

        store.activate(scope: "netease:2")
        #expect(store.events.isEmpty)
        store.record(track: track, seconds: 60)
        #expect(store.events.count == 1)

        store.activate(scope: "netease:1")
        #expect(store.events.count == 1)
        #expect(store.events[0].seconds == 120)

        let reloaded = ListeningStatsStore(directory: directory, scope: "netease:2")
        #expect(reloaded.events.count == 1)
        #expect(reloaded.events[0].seconds == 60)

        #expect(ListeningStatsStore.fileName(forScope: "netease:42")
            == "listening-stats-netease_42.json")
    }

    // MARK: - Local music

    @Test func localTrackIdentityIsStableNegativeAndCodable() throws {
        let track = Track(localFileName: "song.mp3", name: "Song",
                          artist: "甲", album: "专辑", durationMS: 123_000)
        #expect(track.id < 0)
        #expect(track.isLocal)
        let again = Track(localFileName: "song.mp3", name: "Song",
                          artist: "甲", album: "专辑", durationMS: 123_000)
        #expect(track.id == again.id)
        #expect(track.playability(privilege: nil, isLoggedIn: false, vipType: 0) == .playable)

        let decoded = try JSONDecoder().decode(
            Track.self, from: JSONEncoder().encode(track))
        #expect(decoded == track)
        #expect(decoded.localFileName == "song.mp3")
    }

    @Test func uniqueLocalFileNamesNeverCollide() {
        #expect(LocalMusicStore.uniqueFileName(for: "a.mp3", existing: []) == "a.mp3")
        #expect(LocalMusicStore.uniqueFileName(for: "a.mp3", existing: ["a.mp3"]) == "a-2.mp3")
        #expect(LocalMusicStore.uniqueFileName(
            for: "a.mp3", existing: ["a.mp3", "a-2.mp3"]) == "a-3.mp3")
        #expect(LocalMusicStore.uniqueFileName(for: "x/y:z.flac", existing: []) == "x-y-z.flac")
    }

    @MainActor
    @Test func localMusicImportIndexAndDelete() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceDirectory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDirectory) }

        let source = sourceDirectory.appendingPathComponent("demo.mp3")
        try Data([0x49, 0x44, 0x33]).write(to: source)

        let store = LocalMusicStore(directory: directory)
        let added = try await store.importFiles([source, source])
        #expect(added.count == 2)
        #expect(store.items.count == 2)
        #expect(Set(store.items.map(\.fileName)).count == 2)
        #expect(store.items.allSatisfy { FileManager.default.fileExists(atPath: store.fileURL(for: $0).path) })
        #expect(store.fileURL(forTrack: store.items[0].track) != nil)

        // Index survives a fresh instance over the same directory.
        let reloaded = LocalMusicStore(directory: directory)
        #expect(reloaded.items.count == 2)

        store.delete(store.items[0])
        #expect(store.items.count == 1)
        #expect(LocalMusicStore(directory: directory).items.count == 1)
    }
}
