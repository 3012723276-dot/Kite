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

    @Test("QQ report body carries songmid, uin and actual seconds")
    func qqBody() throws {
        let body = QQMusicClient.playReportBody(
            songMid: "mid123", songID: "456", uin: "789",
            seconds: 95, finished: true)
        let data = try JSONSerialization.data(withJSONObject: body)
        let json = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        let req = try #require(json["req_1"] as? [String: Any])
        let param = try #require(req["param"] as? [String: Any])
        #expect(param["songmid"] as? String == "mid123")
        #expect(param["songid"] as? Int == 456)
        #expect(param["uin"] as? String == "789")
        #expect(param["play_time"] as? Int == 95)
        #expect(param["event"] as? String == "play_finish")
    }

    @Test("Soda report bodies carry track id and actual seconds")
    func sodaBodies() {
        let recent = SodaMusicClient.recentlyPlayedBody(trackID: "t1")
        #expect(recent["track_ids"] as? [String] == ["t1"])
        let finish = SodaMusicClient.playFinishBody(trackID: "t1",
                                                    seconds: 61)
        #expect(finish["track_id"] as? String == "t1")
        #expect(finish["play_duration"] as? Int == 61)
    }
}
