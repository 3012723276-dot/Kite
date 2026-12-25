import Foundation
import Testing
@testable import KiteCore

/// Beta21: 抖音扫码 passport mode deleted. Car channel
/// parsers: /me/info/ exact data.my_info.id (Beta19 hunted
/// any nested my_info), car device id shape, car search id.
@Suite("Beta21: Soda car channel")
struct SodaPassportTests {
    @Test func meInfoExactIDOnly() {
        let json = """
        {"err_no":0,"data":{"my_info":{"id":"1234567890123456789"},
         "related":{"my_info":{"id":"999"}}}}
        """
        #expect(SodaMusicClient.parseCarMeUserID(Data(json.utf8))
                == "1234567890123456789")
        #expect(SodaMusicClient.parseCarMeUserID(
            Data(#"{"err_no":28001003,"data":{}}"#.utf8)) == nil)
        #expect(SodaMusicClient.parseCarMeUserID(
            Data(#"{"err_no":0,"data":{"other":{"my_info":{"id":"1"}}}}"#.utf8))
                == nil)
    }

    @Test func carDeviceIDShape() {
        #expect(SodaMusicClient.isValidCarDeviceID("1234567890123456789"))
        #expect(!SodaMusicClient.isValidCarDeviceID("0123456789012345678"))
        #expect(!SodaMusicClient.isValidCarDeviceID("12345"))
        #expect(SodaMusicClient.isValidCarDeviceID(
            SodaMusicClient.carDeviceID))
    }

    @Test func meInfoCandidatesNumericFirst() {
        // Beta22: 36 位 UUID 形状 id + 纯数字 uid 并存时，
        // 纯数字候选排前面，UUID 也保留逐个试。
        let json = """
        {"err_no":0,"data":{"my_info":{
          "id":"123e4567-e89b-12d3-a456-426614174000",
          "uid":"1234567890123456789"}}}
        """
        #expect(SodaMusicClient.parseCarMeUserIDs(Data(json.utf8))
                == ["1234567890123456789",
                    "123e4567-e89b-12d3-a456-426614174000"])
    }

    @Test func carSearchDirectPlayableURL() {
        // Beta22: 搜索响应匹配曲目自带 player_info 明文地址。
        let json = """
        {"err_no":0,"data":{"result_groups":[{"id":"tracks","data":[
          {"entity":{"track":{"track_entity":{
            "base_info":{"id":"222","name":"花海"},
            "display_info":{"artist_name":"周杰伦"},
            "player_info":{"full":{"video_model_info":{
              "video_model":"{\"video_list\":[{\"main_url\":\"https://example.com/a.m4a\",\"encrypt_info\":{}}]}"}}}}}}}}
        ]}]}}
        """
        let hit = SodaMusicClient.parseCarSearchTrack(
            Data(json.utf8), title: "花海", artist: "周杰伦")
        #expect(hit?.id == "222")
        #expect(hit?.url?.absoluteString == "https://example.com/a.m4a")
    }

    @Test func carSearchTrackIDMatch() {
        let json = """
        {"err_no":0,"data":{"result_groups":[{"id":"tracks","data":[
          {"entity":{"track":{"track_entity":{
            "base_info":{"id":"111","name":"花海"},
            "display_info":{"artist_name":"别人"}}}}},
          {"entity":{"track":{"track_entity":{
            "base_info":{"id":"222","name":"花海"},
            "display_info":{"artist_name":"周杰伦"}}}}}
        ]}]}}
        """
        #expect(SodaMusicClient.parseCarSearchTrack(
            Data(json.utf8), title: "花海", artist: "周杰伦")?.id == "222")
    }

    @Test func carSearchPlayerInfoURLAndArtistLinks() {
        // Beta23: video_model main_url is encrypted; the
        // plaintext lives behind url_player_info. Artist is
        // in related_info.artist_links, not artist_name.
        let json = """
        {"err_no":0,"data":{"result_groups":[{"id":"tracks","data":[
          {"entity":{"track":{
            "base_info":{"id":"111","name":"花海"},
            "related_info":{"artist_links":[{"name":"别人"}]},
            "player_info":{"full":{"video_model_info":{
              "url_player_info":"https://example.com/wrong"}}}}}},
          {"entity":{"track":{
            "base_info":{"id":"222","name":"花海"},
            "related_info":{"artist_links":[{"name":"周杰伦"}]},
            "player_info":{"full":{"video_model_info":{
              "url_player_info":"https://example.com/right",
              "video_model":"{\"video_list\":[{\"main_url\":\"https://example.com/enc.m4a\",\"encrypt_info\":{\"encrypt\":true,\"spade_a\":\"x\"}}]}"}}}}}}
        ]}]}}
        """
        let hit = SodaMusicClient.parseCarSearchTrack(
            Data(json.utf8), title: "花海", artist: "周杰伦")
        #expect(hit?.id == "222")
        #expect(hit?.url == nil)
        #expect(hit?.playerInfoURL?.absoluteString
                == "https://example.com/right")
        // Same id as the playlist track wins outright.
        #expect(SodaMusicClient.parseCarSearchTrack(
            Data(json.utf8), title: "花海", artist: "周杰伦",
            preferredID: "111")?.id == "111")
    }
}
