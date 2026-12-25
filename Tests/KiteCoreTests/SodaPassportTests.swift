import Foundation
import Testing
@testable import KiteCore

/// Beta21: 抖音扫码 passport mode deleted.
/// Car channel parsers: /me/info/ exact data.my_info.id
/// (Beta19 hunted any nested my_info), car device id
/// shape, car search id. Plus web/car login separation:
/// web login only loads playlists and never joins the
/// playback source — the car ticket (`luna_*`) and the
/// web session are split by prefix and a save of one
/// half never touches the other.
@Suite("Beta21: Soda car channel + login separation")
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


    @Test func carAndWebFieldsSplitByPrefix() {
        let cookie = "sessionid=web; uid_tt=42; "
            + "luna_ticket=t; luna_user_id=7"
        #expect(PlatformAccountStore.qishuiCarFields(cookie)
            == ["luna_ticket": "t", "luna_user_id": "7"])
        #expect(PlatformAccountStore.qishuiWebFields(cookie)
            == ["sessionid": "web", "uid_tt": "42"])
    }

    @Test func webSaveKeepsCarTicket() {
        let existing = "sessionid=old; uid_tt=1; "
            + "luna_ticket=t; luna_user_id=7"
        let merged = PlatformAccountStore.mergedQishuiLogin(
            existing: existing,
            newHeader: "sessionid=new; uid_tt=2")
        let fields = PlatformAccountStore.cookieFields(merged)
        #expect(fields["sessionid"] == "new")
        #expect(fields["uid_tt"] == "2")
        #expect(fields["luna_ticket"] == "t")
        #expect(fields["luna_user_id"] == "7")
    }

    @Test func carSaveKeepsWebSession() {
        let existing = "sessionid=web; uid_tt=42; "
            + "luna_ticket=old; luna_user_id=1"
        let merged = PlatformAccountStore.mergedQishuiLogin(
            existing: existing,
            newHeader: "luna_ticket=new; luna_user_id=7; "
                + "luna_access_code=a")
        let fields = PlatformAccountStore.cookieFields(merged)
        #expect(fields["sessionid"] == "web")
        #expect(fields["uid_tt"] == "42")
        #expect(fields["luna_ticket"] == "new")
        #expect(fields["luna_user_id"] == "7")
        #expect(fields["luna_access_code"] == "a")
    }
}
