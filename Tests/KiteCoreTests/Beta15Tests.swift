import Foundation
import Testing
@testable import KiteCore

@Suite("Beta15: QQ VIP vkey, created playlists, Soda session")
struct Beta15Tests {
    @Test func qqCreatedPlaylistsFromMydiss() throws {
        // Real profile-homepage shape: mydiss.list IS the created
        // list. Beta17: creator fields never demote a mydiss
        // row — QQ sends them encrypted, and Beta16 extracted
        // digits from the encrypted string and compared them
        // with the account uin, demoting every created playlist
        // again (Library showed only 我喜欢 on Beta16).
        let json = """
        {"code":0,"data":{
          "creator":{"encrypt_uin":"a1b2c3d4e5","hostuin":"x9y8z7"},
          "mymusic":[{"dissid":"1","dissname":"我喜欢","songnum":366}],
          "mydiss":{"list":[
            {"dissid":"2","dissname":"Kite","songnum":10,
             "picurl":"https://example.com/k.jpg","listennum":3},
            {"dissid":"3","dissname":"凛江剑起雪","songnum":5},
            {"dissid":"4","dissname":"凛江劍起雪","songnum":3,"uin":"o12345"}
          ]}}}
        """
        let result = try QQMusicClient.parseUserPlaylists(
            Data(json.utf8), ownUin: "12345")
        #expect(result.created.map(\.title)
                == ["我喜欢", "Kite", "凛江剑起雪", "凛江劍起雪"])
        #expect(result.subscribed.isEmpty)
        // Summary line + one basis line per playlist for the log.
        #expect(result.classificationBasis.count == 5)
        #expect(result.classificationBasis.first?
            .contains("mydiss 3条") == true)
        #expect(result.classificationBasis.contains {
            $0.contains("Kite") && $0.contains("mydiss.list自建列表")
        })
    }

    @Test func qqCreatedByUinMergeCoversPrivateAndLiked() throws {
        // GetPlaylistByUin is the authoritative own-created list:
        // it confirms homepage rows, adds private ones the
        // homepage omits, promotes a demoted row, and its
        // dirId 201 我喜欢 merges instead of duplicating.
        let byUinJSON = """
        {"req_1":{"code":0,"data":{"v_playlist":[
          {"dirId":201,"dirName":"我喜欢","tid":9001,"songNum":366},
          {"dirId":7,"dirName":"Kite","tid":2,"songNum":10},
          {"dirId":8,"dirName":"私密歌单","tid":5,"songNum":1},
          {"dirId":9,"dirName":"别人的","tid":4,"songNum":3}
        ]}}}
        """
        let entries = try QQMusicClient.parseCreatedByUin(
            Data(byUinJSON.utf8))
        #expect(entries.map(\.ref.title)
                == ["我喜欢", "Kite", "私密歌单", "别人的"])
        #expect(entries.first?.dirID == 201)

        let profile = QQMusicClient.UserPlaylists(
            created: [
                PlatformPlaylistRef(platformID: "qqmusic",
                                    playlistID: "1", title: "我喜欢",
                                    coverURL: nil, trackCount: 366),
                PlatformPlaylistRef(platformID: "qqmusic",
                                    playlistID: "2", title: "Kite",
                                    coverURL: nil, trackCount: 10),
            ],
            subscribed: [
                PlatformPlaylistRef(platformID: "qqmusic",
                                    playlistID: "4", title: "别人的",
                                    coverURL: nil, trackCount: 3),
            ])
        let merged = QQMusicClient.mergeUserPlaylists(
            profile: profile, byUin: entries)
        #expect(merged.created.map(\.title)
                == ["我喜欢", "Kite", "私密歌单", "别人的"])
        #expect(merged.subscribed.isEmpty)
        #expect(merged.classificationBasis.contains {
            $0.contains("私密歌单") && $0.contains("仅GetPlaylistByUin")
        })

        // Homepage failed entirely: byUin alone still yields created.
        let alone = QQMusicClient.mergeUserPlaylists(
            profile: nil, byUin: entries)
        #expect(alone.created.count == 4)
    }

    @Test func qqVkeyEmptyPurlSurfacesResult() {
        let json = """
        {"req_1":{"code":0,"data":{"sip":["https://x/"],
         "midurlinfo":[{"purl":"","result":104003}]}}}
        """
        #expect(throws: QQMusicClient.ClientError.self) {
            _ = try QQMusicClient.parseVkey(Data(json.utf8))
        }
    }

    @Test func qqListeningTimeXMLAndGzip() throws {
        let xml = QQMusicClient.listeningTimeXML(
            uin: "123", authst: "k&\"", songID: "9",
            songMid: "M1", seconds: 200, optime: 42)
        #expect(xml.contains("<qq>123</qq>"))
        #expect(xml.contains("playtime=\"200\""))
        #expect(xml.contains("k&amp;&quot;"))
        let gz = try #require(QQMusicClient.gzip(Data(xml.utf8)))
        #expect(Array(gz.prefix(3)) == [0x1f, 0x8b, 8])
        #expect(QQMusicClient.crc32(Data("123456789".utf8))
                == 0xCBF4_3926)
    }

    @Test func qqVkeyFilenamesIncludeM4a() {
        let files = QQMusicClient.vkeyFilenames(
            mediaMid: "M1", quality: "standard")
        #expect(files == ["M500M1.mp3", "C400M1.m4a"])
    }
}
