import Foundation
import Testing
@testable import KiteCore

@Suite("Beta15: QQ VIP vkey, created playlists, Soda session")
struct Beta15Tests {
    @Test func qqCreatedPlaylistsFromMydiss() throws {
        // User-created playlists sit in mydiss.list marked by
        // creator uin == own; collected ones have another creator.
        let json = """
        {"code":0,"data":{
          "mymusic":[{"dissid":"1","dissname":"我喜欢","songnum":366}],
          "mydiss":{"list":[
            {"dissid":"2","dissname":"Kite","songnum":10,"uin":12345},
            {"dissid":"3","dissname":"凛江剑起雪","songnum":5,
             "creator":{"uin":"12345"}},
            {"dissid":"4","dissname":"别人的","songnum":3,"uin":999}
          ]}}}
        """
        let result = try QQMusicClient.parseUserPlaylists(
            Data(json.utf8), ownUin: "12345")
        #expect(result.created.map(\.title) == ["我喜欢", "Kite", "凛江剑起雪"])
        #expect(result.subscribed.map(\.title) == ["别人的"])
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
        #expect(files == ["C400M1.m4a"])
    }
}
