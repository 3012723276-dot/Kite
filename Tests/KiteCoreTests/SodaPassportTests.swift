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
        #expect(SodaMusicClient.parseCarSearchTrackID(
            Data(json.utf8), title: "花海", artist: "周杰伦") == "222")
    }
}
