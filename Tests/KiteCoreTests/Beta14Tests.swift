import Foundation
import Testing
@testable import KiteCore

@Suite("Beta14: listening sync, Soda playlists, report write")
struct Beta14Tests {
    @Test func qqRankParser() {
        // ListenReport GetRank: rank[] of {track, listenCnt}.
        let json = """
        {"req_1":{"code":0,"data":{"rank":[
          {"track":{"mid":"r1","name":"R1","singer":[{"name":"甲"}],
           "interval":210},"listenCnt":12},
          {"track":{"mid":"r2","name":"R2","singer":[{"name":"乙"}],
           "interval":190},"listenCnt":0}
        ]}}}
        """
        let rows = QQMusicClient.parseRecentPlayCounts(Data(json.utf8))
        #expect(rows.count == 1)
        #expect(rows.first?.plays == 12)
        #expect(rows.first?.ref.durationMS == 210_000)
    }

    @Test func sodaStatusCode() {
        let json = #"{"status_code":1000016,"status_info":{}}"#
        #expect(SodaMusicClient.statusCode(Data(json.utf8)) == 1000016)
        #expect(SodaMusicClient.statusCode(Data("{}".utf8)) == nil)
    }

    @Test func sodaUserPlaylistsShape() throws {
        // Published my-playlists shape: playlists[] with title /
        // count_tracks / type (1 = 我喜欢的音乐).
        let json = """
        {"status_code":0,"playlists":[
          {"id":"111","title":"我喜欢的音乐","count_tracks":42,"type":1},
          {"id":"222","title":"自建单","count_tracks":3,"type":2}
        ],"total_num":2}
        """
        let playlists = try SodaMusicClient.parseUserPlaylists(
            Data(json.utf8))
        #expect(playlists.count == 2)
        #expect(SodaMusicClient.likedPlaylist(in: playlists)?
            .playlistID == "111")
    }

    @Test func sodaRecentWithoutCountsStaysEmpty() {
        // Real recently-played rows dedupe to latest play and
        // carry no count: parser must not invent plays.
        let json = """
        {"status_code":0,"tracks":[
          {"id":"s1","name":"S1","artists":[{"name":"甲"}],
           "duration":200000}
        ],"total_num":1}
        """
        #expect(SodaMusicClient.parseRecentPlayCounts(
            Data(json.utf8)).isEmpty)
    }
}
