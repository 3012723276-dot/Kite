import Foundation
import Testing
@testable import KiteCore

@Suite("Stage 5: multi-platform")
struct Stage5PlatformTests {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KiteStage5Tests-\(UUID().uuidString)",
                                    isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        return directory
    }

    // MARK: - Track platform mapping

    @Test func platformTrackIDsAreDisjointFromLocalAndNetease() {
        let ref = PlatformTrackRef(platformID: "qqmusic", trackID: "003abc",
                                   title: "歌", artist: "歌手")
        let track = Track(platformRef: ref)
        #expect(track.isPlatform)
        #expect(!track.isLocal)
        #expect(track.id < -(1 << 62))
        #expect(track.name == "歌")
        #expect(track.artistNames == "歌手")

        let local = Track(localFileName: "a.mp3", name: "本地", artist: "",
                          album: "", durationMS: 0)
        #expect(local.id >= -(1 << 62))
        #expect(local.id < 0)
        #expect(track.id != local.id)

        // Stable across constructions (queue persistence).
        #expect(Track.platformTrackID(platformID: "qqmusic", trackID: "003abc")
                == track.id)
        #expect(Track.platformTrackID(platformID: "other", trackID: "003abc")
                != track.id)
    }

    @Test func platformTrackCodableRoundTrip() throws {
        let ref = PlatformTrackRef(
            platformID: "qqmusic", trackID: "mid1", title: "标题",
            artist: "歌手", album: "专辑", durationMS: 200_000,
            coverURL: "https://example.com/c.jpg",
            extra: ["songID": "123", "mediaMid": "media1"])
        let track = Track(platformRef: ref)
        let data = try JSONEncoder().encode(track)
        let decoded = try JSONDecoder().decode(Track.self, from: data)
        #expect(decoded == track)
        #expect(decoded.platformRef?.extra?["songID"] == "123")
    }

    @Test func platformRefDecodingIsTolerant() throws {
        let json = #"{"trackID": 42, "title": "只有标题"}"#
        let ref = try JSONDecoder().decode(
            PlatformTrackRef.self, from: Data(json.utf8))
        #expect(ref.trackID == "42")
        #expect(ref.platformID.isEmpty)
        #expect(ref.artist.isEmpty)
    }

    // MARK: - QQ parsers

    @Test func parsesQQSearchSongs() throws {
        let json = """
        {"code":0,"data":{"song":{"totalnum":2,"list":[
          {"mid":"m1","id":101,"name":"晴天","singer":[{"name":"周杰伦"}],
           "album":{"name":"叶惠美","mid":"alb1"},"interval":269,
           "file":{"media_mid":"media1"}},
          {"songmid":"m2","songid":102,"songname":"稻香",
           "singer":[{"name":"周杰伦"},{"name":"合唱"}],
           "albumname":"魔杰座","albummid":"alb2","interval":223,
           "strMediaMid":"media2"}
        ]}}}
        """
        let result = try QQMusicClient.parseSearchSongs(Data(json.utf8))
        #expect(result.tracks.count == 2)
        #expect(result.tracks[0].platformID == QQMusicClient.platformID)
        #expect(result.tracks[0].extra?["songID"] == "101")
        #expect(result.tracks[0].extra?["mediaMid"] == "media1")
        #expect(result.tracks[0].durationMS == 269_000)
        #expect(result.tracks[0].coverURL?.contains("alb1") == true)
        #expect(result.tracks[1].title == "稻香")
        #expect(result.tracks[1].artist == "周杰伦 / 合唱")
        #expect(!result.hasMore)
    }

    @Test func parsesQQPlaylistAndToplist() throws {
        let playlistJSON = """
        {"cdlist":[{"dissname":"我的歌单","logo":"https://example.com/l.jpg",
          "songnum":1,"songlist":[
            {"mid":"m1","name":"歌","singer":[{"name":"歌手"}],"interval":100}]}]}
        """
        let playlist = try QQMusicClient.parsePlaylistDetail(
            Data(playlistJSON.utf8), playlistID: "777")
        #expect(playlist.playlist?.title == "我的歌单")
        #expect(playlist.tracks.count == 1)

        let toplistJSON = """
        {"data":{"topList":[{"id":26,"topTitle":"热歌榜","picUrl":"https://e.com/p.jpg",
          "songList":[{"songname":"歌一","singername":"歌手一"}]}]}}
        """
        let toplists = try QQMusicClient.parseToplists(Data(toplistJSON.utf8))
        #expect(toplists.first?.id == "26")
        #expect(toplists.first?.preview == ["歌一 - 歌手一"])

        let detailJSON = """
        {"topinfo":{"ListName":"热歌榜"},"songlist":[
          {"data":{"songmid":"m9","songname":"榜单歌","singer":[{"name":"歌手"}],
                   "albumname":"专辑","albummid":"a9","interval":180}}]}
        """
        let detail = try QQMusicClient.parseToplistDetail(
            Data(detailJSON.utf8), toplistID: "26")
        #expect(detail.playlist?.playlistID == "top:26")
        #expect(detail.tracks.first?.trackID == "m9")
    }

    @Test func parsesQQVkeyLyricsComments() throws {
        let vkeyJSON = """
        {"req_1":{"data":{"sip":["http://ws.stream.qqmusic.qq.com/"],
          "midurlinfo":[{"purl":"M500media.mp3?vkey=abc"}]}}}
        """
        let url = try QQMusicClient.parseVkey(Data(vkeyJSON.utf8))
        #expect(url.scheme == "https")
        #expect(url.absoluteString.contains("M500media.mp3"))

        let emptyVkey = #"{"req_1":{"data":{"sip":["https://e.com/"],"midurlinfo":[{"purl":""}]}}}"#
        #expect(throws: QQMusicClient.ClientError.self) {
            try QQMusicClient.parseVkey(Data(emptyVkey.utf8))
        }

        let lyricJSON = #"{"lyric":"[00:01.00]第一句","trans":"[00:01.00]first"}"#
        let lyrics = try QQMusicClient.parseLyrics(Data(lyricJSON.utf8))
        #expect(lyrics.lyric.contains("第一句"))
        #expect(lyrics.translation?.contains("first") == true)

        let base64 = Data("[00:02.00]第二句".utf8).base64EncodedString()
        let encodedJSON = "{\"lyric\":\"\(base64)\"}"
        #expect(try QQMusicClient.parseLyrics(Data(encodedJSON.utf8))
            .lyric.contains("第二句"))

        let commentsJSON = """
        {"comment":{"commenttotal":1,"commentlist":[
          {"rootcommentid":"c1","nick":"听众","avatarurl":"https://e.com/a.jpg",
           "rootcommentcontent":"好听","praisenum":9,"time":1700000000}]}}
        """
        let comments = try QQMusicClient.parseComments(
            Data(commentsJSON.utf8), pageSize: 20)
        #expect(comments.total == 1)
        #expect(comments.comments.first?.author == "听众")
        #expect(comments.comments.first?.timeMS == 1_700_000_000_000)
        #expect(!comments.hasMore)
    }

    @Test func qqVkeyQualityLadder() {
        #expect(QQMusicClient.vkeyFilenames(mediaMid: "m", quality: "standard")
                == ["M500m.mp3", "C400m.m4a"])
        #expect(QQMusicClient.vkeyFilenames(mediaMid: "m", quality: "exhigh")
                == ["M800m.mp3", "M500m.mp3", "C400m.m4a"])
        #expect(QQMusicClient.vkeyFilenames(mediaMid: "m", quality: "lossless")
                .first == "F000m.flac")
    }

    // MARK: - Aggregate grouping

    @Test func normalizedGroupStampsAndDedupes() {
        let result = PlatformSearchResult(tracks: [
            PlatformTrackRef(platformID: "", trackID: "1", title: "一", artist: ""),
            PlatformTrackRef(platformID: "plug", trackID: "1", title: "一", artist: ""),
            PlatformTrackRef(platformID: "", trackID: "2", title: "二", artist: ""),
        ])
        let group = AggregatePlatformService.normalizedGroup(
            platformID: "plug", displayName: "插件", result: result)
        #expect(group.tracks.count == 2)
        #expect(group.tracks.allSatisfy { $0.platformID == "plug" })
    }

    // MARK: - Favorites

    @Test @MainActor func favoritesToggleDedupePersist() throws {
        let directory = try temporaryDirectory()
        let store = CrossPlatformFavoritesStore(directory: directory)
        let qq = PlatformTrackRef(platformID: "qqmusic", trackID: "m1",
                                  title: "歌", artist: "歌手")
        let plugin = PlatformTrackRef(platformID: "plug", trackID: "m1",
                                      title: "同名", artist: "")
        #expect(store.toggle(qq))
        #expect(store.toggle(plugin))
        #expect(store.favorites.count == 2)
        #expect(!store.toggle(qq))
        #expect(store.favorites == [plugin])

        let reloaded = CrossPlatformFavoritesStore(directory: directory)
        #expect(reloaded.favorites == [plugin])
        #expect(reloaded.contains(plugin))

        #expect(CrossPlatformFavoritesStore.deduplicated([qq, qq, plugin])
                == [qq, plugin])
    }

    // MARK: - QQ cookie

    @Test func qqCookieValidationAndUin() {
        #expect(PlatformAccountStore.isPlausibleQQCookie(
            "uin=o123456; qm_keyst=abc; qqmusic_key=def"))
        #expect(PlatformAccountStore.isPlausibleQQCookie(
            "uin=123456; p_skey=abc"))
        #expect(!PlatformAccountStore.isPlausibleQQCookie("uin=o123456"))
        #expect(!PlatformAccountStore.isPlausibleQQCookie("qm_keyst=abc"))
        #expect(PlatformAccountStore.parseUin("uin=o00123456; qm_keyst=x")
                == "00123456")
        #expect(PlatformAccountStore.parseUin("qm_keyst=x") == nil)
    }

    // MARK: - Lyrics preference plumbing

    @Test func parsedLyricsFromPlatformResult() {
        let parsed = AggregatePlatformService.parsedLyrics(from:
            PlatformLyricsResult(lyric: "[00:01.00]第一句\n[00:05.00]第二句",
                                 translation: "[00:01.00]first"))
        #expect(parsed?.lines.count == 2)
        #expect(parsed?.lines.first?.translation == "first")
        #expect(AggregatePlatformService.parsedLyrics(
            from: PlatformLyricsResult(lyric: "  ")) == nil)
    }

    // Beta36: 汽水音乐 lyrics from its own PC track detail,
    // never a QQ音乐 title search.
    @Test func parsesSodaWordTimedLyrics() throws {
        let json = #"""
        {"status_code":0,"track":{"id":"123"},
         "lyric":{"content":"[1000,2000]<0,500,0>第<500,500,0>一<1000,1000,0>句\n[3500,1500]<0,1500,0>第二句",
                  "lang":"zh",
                  "lang_translations":{
                    "en":{"content":"[1000,2000]first line","lang":"en"},
                    "zh":{"content":"[1000,2000]第一句译","lang":"zh"}}}}
        """#
        let result = try #require(
            SodaMusicClient.parseLyrics(Data(json.utf8)))
        #expect(result.lyric.contains("[00:01.00]第一句"))
        #expect(result.lyric.contains("[00:03.50]第二句"))
        #expect(result.translation?.contains("第一句译") == true)
        let verbatim = try #require(result.verbatim)
        #expect(verbatim.contains("[1000,2000](1000,500,0)第"))
        #expect(verbatim.contains("(2000,1000,0)句"))
        let parsed = try #require(
            AggregatePlatformService.parsedLyrics(from: result))
        #expect(parsed.lines.count == 2)
        #expect(parsed.lines.first?.text == "第一句")
        #expect(parsed.lines.first?.words?.count == 3)
        #expect(parsed.lines.first?.translation == "第一句译")
    }

    @Test func parsesSodaPlainLRCLyricsAndRejectsEmpty() {
        let json = #"{"lyric":{"content":"[00:02.00]汽水原词"}}"#
        let result = SodaMusicClient.parseLyrics(Data(json.utf8))
        #expect(result?.lyric == "[00:02.00]汽水原词")
        #expect(result?.verbatim == nil)
        #expect(SodaMusicClient.parseLyrics(
            Data(#"{"status_code":0,"track":{}}"#.utf8)) == nil)
        #expect(SodaMusicClient.parseLyrics(
            Data(#"{"lyric":{"content":"  "}}"#.utf8)) == nil)
    }
}
