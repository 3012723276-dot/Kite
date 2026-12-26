import Foundation
import Testing
@testable import KiteCore

@Suite("Beta7: QQ/Soda play reporting")
struct PlaybackReportTests {
    private func neteaseTrack(id: Int) -> Track {
        let json = """
        {"id":\(id),"name":"歌","ar":[{"id":1,"name":"歌手"}],
         "al":{"id":2,"name":"专辑"},"dt":200000,"fee":0}
        """
        return try! JSONDecoder().decode(Track.self, from: Data(json.utf8))
    }

    private func platformTrack(_ platformID: String) -> Track {
        Track(platformRef: PlatformTrackRef(
            platformID: platformID, trackID: "mid123", title: "歌",
            artist: "歌手", durationMS: 180_000))
    }

    @Test("Report target routes by owning platform")
    func routing() {
        #expect(PlaybackReporter.target(for: neteaseTrack(id: 42))
                == .netease)
        if case .qq(let ref) = PlaybackReporter.target(
            for: platformTrack("qqmusic")) {
            #expect(ref.trackID == "mid123")
        } else { Issue.record("QQ track must route to QQ") }
        if case .soda(let ref) = PlaybackReporter.target(
            for: platformTrack("qishui")) {
            #expect(ref.trackID == "mid123")
        } else { Issue.record("Soda track must route to Soda") }
        // Plugin platforms and local files report nowhere.
        #expect(PlaybackReporter.target(for: platformTrack("some-plugin"))
                == .none)
        let local = Track(localFileName: "a.mp3", name: "歌",
                          artist: "歌手", album: "", durationMS: 1000)
        #expect(PlaybackReporter.target(for: local) == .none)
    }

    @Test("Reported seconds are actual, clamped to the track")
    func seconds() {
        #expect(PlaybackReporter.reportSeconds(
            progress: 30, duration: 200, completed: false) == 30)
        #expect(PlaybackReporter.reportSeconds(
            progress: 200, duration: 200, completed: true) == 200)
        // Seeking past the end never inflates listening time.
        #expect(PlaybackReporter.reportSeconds(
            progress: 999, duration: 200, completed: false) == 200)
        #expect(PlaybackReporter.reportSeconds(
            progress: -5, duration: 200, completed: false) == 0)
    }

    @Test("QQ report body is ReportPlayRecentlyInfo param shape")
    func qqBody() throws {
        let body = QQMusicClient.playReportBody(
            songMid: "mid123", songID: "456", listenCnt: 8,
            lastTime: 1_700_000_000)
        let data = try JSONSerialization.data(withJSONObject: body)
        let json = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try #require(json["data"] as? [[String: Any]])
        let row = try #require(rows.first)
        #expect(row["id"] as? String == "456")
        #expect(row["type"] as? Int == 2)
        #expect(row["listenCnt"] as? Int == 8)
        #expect(row["auxillaryID"] as? String == "mid123")
        #expect(row["lastTime"] as? Int == 1_700_000_000)
    }

    @Test("QQ outbox merges pending plays and tracks stages")
    func qqOutboxMerge() {
        let a = QQMusicClient.PlayReportEntry(
            uin: "1", songMid: "m1", songID: "10", seconds: 100,
            lastTime: 1000)
        let b = QQMusicClient.PlayReportEntry(
            uin: "1", songMid: "m1", songID: nil, seconds: 50,
            lastTime: 2000, countDone: true)
        let c = QQMusicClient.PlayReportEntry(
            uin: "1", songMid: "m2", songID: "20", seconds: 30,
            lastTime: 1500)
        let merged = QQMusicClient.mergePlayReports([a, b, c])
        #expect(merged.count == 2)
        // m1: two plays total, but one count already uploaded —
        // only one more count and both durations still owe.
        #expect(merged[0].plays == 1)
        #expect(merged[0].seconds == 150)
        #expect(merged[0].lastTime == 2000)
        #expect(merged[0].countPending)
        #expect(merged[0].durationPending)
        #expect(merged[0].entryIDs.count == 2)
        #expect(merged[1].plays == 1)
        #expect(merged[1].seconds == 30)
    }

    @Test("QQ outbox persists across save/load")
    func qqOutboxPersistence() {
        let suite = "qq-outbox-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let entry = QQMusicClient.PlayReportEntry(
            uin: "42", songMid: "m1", songID: nil, seconds: 61,
            lastTime: 1234)
        QQMusicClient.savePlayReportOutbox([entry],
                                           defaults: defaults)
        #expect(QQMusicClient.loadPlayReportOutbox(
            defaults: defaults) == [entry])
        QQMusicClient.savePlayReportOutbox([], defaults: defaults)
        #expect(QQMusicClient.loadPlayReportOutbox(
            defaults: defaults).isEmpty)
    }

    @Test("QQ musicu module code gates upload success")
    func qqMusicuCode() {
        #expect(QQMusicClient.musicuCode(
            Data(#"{"code":0,"req_1":{"code":0}}"#.utf8)) == 0)
        // Anonymous/refused writes answer req_1.code 1000
        // (verified live 2026-12-25) and must not count as done.
        #expect(QQMusicClient.musicuCode(
            Data(#"{"code":0,"req_1":{"code":1000}}"#.utf8)) == 1000)
        #expect(QQMusicClient.musicuCode(Data("nope".utf8)) == nil)
    }

    @Test("Soda report body is exactly track_ids")
    func sodaBodies() {
        // Beta32: measured AppendRecentPlayedTracks shape is
        // {track_ids:[id]} only; invented duration fields
        // made the write land nowhere on device.
        let recent = SodaMusicClient.recentlyPlayedBody(
            trackID: "t1", seconds: 61)
        #expect(recent.count == 1)
        #expect(recent["track_ids"] as? [String] == ["t1"])
        // status_code gate: 1000016 = session invalid (probed
        // anonymous 2026-12-25), must not count as reported.
        #expect(SodaMusicClient.statusCode(
            Data(#"{"status_code":1000016}"#.utf8)) == 1000016)
    }
}
