import Foundation
import Testing
@testable import KiteCore

@Suite("Beta9: three-platform listening report")
struct ListeningReportAggregationTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private var now: Date {
        calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 24, hour: 12))!
    }

    private func event(trackID: Int, name: String, seconds: Int,
                       platform: String?,
                       ref: PlatformTrackRef? = nil) -> ListeningStatsStore.Event {
        ListeningStatsStore.Event(
            date: now, trackID: trackID, trackName: name,
            artistNames: "甲", albumName: "", artworkURL: nil,
            seconds: seconds, platform: platform, platformRef: ref,
            durationMS: 200_000)
    }

    @Test func platformSplitAndLegacyInference() {
        let qqRef = PlatformTrackRef(
            platformID: "qqmusic", trackID: "mid1", title: "Q",
            artist: "甲", durationMS: 200_000)
        let events = [
            event(trackID: 1, name: "A", seconds: 200, platform: "netease"),
            event(trackID: 1, name: "A", seconds: 100, platform: "netease"),
            event(trackID: Track.platformTrackID(platformID: "qqmusic",
                                                 trackID: "mid1"),
                  name: "Q", seconds: 180, platform: "qqmusic", ref: qqRef),
            // Legacy events without a platform field.
            event(trackID: 2, name: "B", seconds: 60, platform: nil),
            event(trackID: -42, name: "L", seconds: 30, platform: nil),
            event(trackID: Track.platformTrackID(platformID: "qqmusic",
                                                 trackID: "old"),
                  name: "Old", seconds: 10, platform: nil),
        ]
        let reports = ListeningStatsStore.aggregateByPlatform(
            events: events, period: .all, now: now, calendar: calendar)
        #expect(reports.map(\.platform)
                == ["netease", "qqmusic", "plugin", "local"])
        #expect(reports[0].report.totalSeconds == 360)
        #expect(reports[0].report.playCount == 3)
        #expect(reports[1].report.totalSeconds == 180)
        #expect(reports[1].report.topTracks.first?.platform == "qqmusic")
        // Platform rows keep a replayable track.
        #expect(reports[1].report.topTracks.first?.track?.platformRef
                == qqRef)
        #expect(reports[0].report.topTracks.first?.track?.id == 1)
    }

    @Test func recordTagsPlatformFromTrack() {
        let qq = Track(platformRef: PlatformTrackRef(
            platformID: "qqmusic", trackID: "m", title: "Q",
            artist: "甲"))
        let soda = Track(platformRef: PlatformTrackRef(
            platformID: "qishui", trackID: "s", title: "S",
            artist: "甲"))
        let plugin = Track(platformRef: PlatformTrackRef(
            platformID: "some-plugin", trackID: "p", title: "P",
            artist: "甲"))
        let local = Track(localFileName: "a.mp3", name: "L",
                          artist: "甲", album: "", durationMS: 1)
        #expect(ListeningStatsStore.platformKey(for: qq) == "qqmusic")
        #expect(ListeningStatsStore.platformKey(for: soda) == "qishui")
        #expect(ListeningStatsStore.platformKey(for: plugin) == "plugin")
        #expect(ListeningStatsStore.platformKey(for: local) == "local")
    }

    @Test func combineAddsLocalOnTopOfSyncedAndKeepsSignedOutRows() {
        // QQ音乐: synced (5 plays, est. 900 s) + local (1 play,
        // 200 s) add up, labelled as both, breakdown kept.
        let local = ListeningStatsStore.aggregateByPlatform(
            events: [event(trackID: 1, name: "A", seconds: 200,
                           platform: "qqmusic")],
            period: .all, now: now, calendar: calendar)
        let synced = ListeningReportSync.syncedReport(
            rows: [(Track(restoredID: 9, name: "S", artistNames: "乙",
                          albumName: "", artworkURL: nil,
                          durationMS: 180_000), 5)],
            platform: "qqmusic")
        let combined = ListeningReportSync.combine(
            local: local, synced: ["qqmusic": synced],
            signedIn: ["qqmusic"])
        #expect(combined.map(\.platform)
                == ["netease", "qqmusic", "qishui"])
        #expect(combined[1].source == .syncedPlusLocal)
        #expect(combined[1].report.playCount == 6)
        #expect(combined[1].report.totalSeconds == 1100)
        #expect(combined[1].syncedReport?.playCount == 5)
        #expect(combined[1].localReport?.playCount == 1)
        #expect(combined[1].report.distinctTracks == 2)
        #expect(combined[0].isSignedIn == false)
        #expect(combined[0].report.playCount == 0)

        let total = ListeningReportSync.total(combined)
        #expect(total.playCount == 6)
        #expect(total.totalSeconds == 1100)
        #expect(total.topTracks.first?.trackID == 9)
        #expect(total.topArtists.first?.name == "乙")
    }

    @Test func combineNeteaseSyncedStandsAloneWithoutLocal() {
        // Kite playback already increments NetEase count/duration
        // (verified on device), so synced NetEase must not add
        // local statistics on top. Without sync it falls back to
        // local (month/year periods NetEase cannot answer).
        let local = ListeningStatsStore.aggregateByPlatform(
            events: [event(trackID: 1, name: "A", seconds: 200,
                           platform: "netease")],
            period: .all, now: now, calendar: calendar)
        let synced = ListeningReportSync.syncedReport(
            rows: [(Track(restoredID: 9, name: "S", artistNames: "乙",
                          albumName: "", artworkURL: nil,
                          durationMS: 180_000), 5)],
            platform: "netease")
        let combined = ListeningReportSync.combine(
            local: local, synced: ["netease": synced],
            signedIn: ["netease"])
        #expect(combined[0].source == .synced)
        #expect(combined[0].report.playCount == 5)
        #expect(combined[0].report.totalSeconds == 900)
        #expect(combined[0].localReport == nil)

        let localOnly = ListeningReportSync.combine(
            local: local, synced: [:], signedIn: ["netease"])
        #expect(localOnly[0].source == .local)
        #expect(localOnly[0].report.playCount == 1)
    }

    @Test func combineMergesSameTrackAndSyncedOnlyStaysSynced() {
        // Same track on both sides (QQ音乐): plays/seconds sum in
        // the ranked list, distinct count does not double it.
        let local = ListeningStatsStore.aggregateByPlatform(
            events: [event(trackID: 9, name: "S", seconds: 180,
                           platform: "qqmusic"),
                     event(trackID: 9, name: "S", seconds: 180,
                           platform: "qqmusic")],
            period: .all, now: now, calendar: calendar)
        let synced = ListeningReportSync.syncedReport(
            rows: [(Track(restoredID: 9, name: "S", artistNames: "乙",
                          albumName: "", artworkURL: nil,
                          durationMS: 180_000), 5)],
            platform: "qqmusic")
        let combined = ListeningReportSync.combine(
            local: local, synced: ["qqmusic": synced],
            signedIn: ["qqmusic"])
        #expect(combined[1].report.playCount == 7)
        #expect(combined[1].report.totalSeconds == 900 + 360)
        #expect(combined[1].report.distinctTracks == 1)
        #expect(combined[1].report.topTracks.first?.plays == 7)
        #expect(combined[1].report.topTracks.first?.seconds == 1260)

        // No local plays: plain synced, no breakdown faked.
        let syncedOnly = ListeningReportSync.combine(
            local: [], synced: ["qqmusic": synced],
            signedIn: ["qqmusic"])
        #expect(syncedOnly[1].source == .synced)
        #expect(syncedOnly[1].localReport == nil)
        #expect(syncedOnly[1].report.playCount == 5)
    }

    @Test func qqRecentPlayParserRequiresCounts() {
        // PlayRecentlyRead songList + ListenReport rank shapes:
        // {track, listenCnt}; rows without listenCnt are skipped.
        let json = """
        {"req_1":{"data":{"code":0,"data":{"songList":[
          {"track":{"mid":"m1","name":"Q1","singer":[{"name":"甲"}],
           "album":{"name":"Al","mid":"am"},"interval":200},
           "listenCnt":7,"lastTime":1700000000},
          {"track":{"mid":"m2","name":"Q2","singer":[{"name":"乙"}],
           "interval":180},"lastTime":1700000001}
        ]}}}}
        """
        let rows = QQMusicClient.parseRecentPlayCounts(Data(json.utf8))
        #expect(rows.count == 1)
        #expect(rows.first?.ref.trackID == "m1")
        #expect(rows.first?.plays == 7)
    }

    @Test func sodaRecentPlayParserRequiresCounts() {
        let json = """
        {"data":{"tracks":[
          {"id":"s1","name":"S1","artists":[{"name":"甲"}],
           "duration":200000,"play_count":3},
          {"id":"s2","name":"S2","artists":[{"name":"乙"}],
           "duration":180000}
        ]}}
        """
        let rows = SodaMusicClient.parseRecentPlayCounts(Data(json.utf8))
        #expect(rows.count == 1)
        #expect(rows.first?.ref.trackID == "s1")
        #expect(rows.first?.plays == 3)
    }
}
