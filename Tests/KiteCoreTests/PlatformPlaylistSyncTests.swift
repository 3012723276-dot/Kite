import Foundation
import Testing
@testable import KiteCore

@Suite("Beta7: synced platform playlists in My Playlists")
@MainActor
struct PlatformPlaylistSyncTests {

    @Test("QQ profile homepage: mymusic + mydiss are created playlists")
    func qqUserPlaylists() throws {
        let json = """
        {"code":0,"data":{
          "mymusic":[
            {"title":"我喜欢","id":111,"picurl":"https://example.com/a.jpg","num0":42},
            {"dissname":"我的歌单","dissid":222,"songnum":7},
            {"title":"无 id 的行"}
          ],
          "mydiss":{"list":[
            {"dissid":"333","dissname":"收藏的歌单","picurl":"https://example.com/b.jpg","songnum":9},
            {"dissid":222,"dissname":"与自建重复"}
          ]}
        }}
        """
        let result = try QQMusicClient.parseUserPlaylists(Data(json.utf8))
        #expect(result.created.first?.title == "我喜欢")
        #expect(result.created.first?.trackCount == 42)
        #expect(result.created.allSatisfy { $0.platformID == "qqmusic" })
        // mydiss.list is the created list (collected playlists are
        // a different endpoint), so 333 is created too; a playlist
        // also in mymusic (222) is not repeated.
        #expect(result.created.map(\.playlistID) == ["111", "222", "333"])
        #expect(result.subscribed.isEmpty)
    }

    @Test("QQ payload without data is an error, not an empty library")
    func qqUserPlaylistsBadPayload() {
        #expect(throws: QQMusicClient.ClientError.self) {
            try QQMusicClient.parseUserPlaylists(Data(#"{"code":-1}"#.utf8))
        }
    }

    @Test("Soda parser collects playlist-shaped dicts, not tracks")
    func sodaUserPlaylists() throws {
        let json = """
        {"data":{"playlists":[
          {"playlist_id":"p1","title":"汽水歌单","track_count":12,
           "cover":{"urls":["https://example.com/s.jpg"]}},
          {"id":"t1","name":"一首歌","artists":[{"name":"歌手"}],
           "duration":200000}
        ]}}
        """
        let playlists = try SodaMusicClient.parseUserPlaylists(Data(json.utf8))
        #expect(playlists.map(\.playlistID) == ["p1"])
        #expect(playlists.first?.platformID == "qishui")
        #expect(playlists.first?.trackCount == 12)
    }

    @Test("Soda playlist detail reuses track collection")
    func sodaPlaylistDetail() throws {
        let json = """
        {"data":{"tracks":[
          {"id":"s1","name":"歌一","artists":[{"name":"歌手"}],
           "album":{"name":"专辑"},"duration":180000}
        ]}}
        """
        let result = try SodaMusicClient.parsePlaylistDetail(
            Data(json.utf8), playlistID: "p1")
        #expect(result.tracks.map(\.trackID) == ["s1"])
        #expect(result.playlist?.playlistID == "p1")
    }

    @Test("Liked playlist is found by title, never guessed")
    func likedPlaylistByTitle() {
        let qq = QQMusicClient.UserPlaylists(created: [
            PlatformPlaylistRef(platformID: "qqmusic", playlistID: "1",
                                title: "我的歌单", coverURL: nil, trackCount: 3),
            PlatformPlaylistRef(platformID: "qqmusic", playlistID: "2",
                                title: "我喜欢", coverURL: nil, trackCount: 42),
        ])
        #expect(QQMusicClient.likedPlaylist(in: qq)?.playlistID == "2")
        #expect(QQMusicClient.likedPlaylist(
            in: .init(created: [qq.created[0]])) == nil)
        let soda = [
            PlatformPlaylistRef(platformID: "qishui", playlistID: "a",
                                title: "通勤", coverURL: nil, trackCount: 5),
            PlatformPlaylistRef(platformID: "qishui", playlistID: "b",
                                title: "我喜欢的音乐", coverURL: nil, trackCount: 9),
        ]
        #expect(SodaMusicClient.likedPlaylist(in: soda)?.playlistID == "b")
        #expect(SodaMusicClient.likedPlaylist(in: [soda[0]]) == nil)
    }

    @Test("Importing a platform playlist copies, dedupes and renames")
    func importAsLocalPlaylist() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kite-sync-tests-\(UUID().uuidString)",
                                    isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalAggregatePlaylistStore(directory: directory)
        store.create(name: "同步歌单")
        let qq = Track(platformRef: PlatformTrackRef(
            platformID: "qqmusic", trackID: "m1", title: "歌",
            artist: "歌手"))
        let result = store.importAsLocalPlaylist(
            name: "同步歌单", intro: "从QQ音乐同步导入",
            tracks: [qq, qq])
        #expect(result.addedCount == 1)
        #expect(result.playlist.name != "同步歌单")
        #expect(result.playlist.entries.first?.track.platformRef?.trackID == "m1")
        #expect(store.playlists.count == 2)
    }
}
