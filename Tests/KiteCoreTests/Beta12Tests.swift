import Foundation
import Testing
@testable import KiteCore

@Suite("Beta12: QQ musicu search, Soda cover/session")
struct Beta12Tests {
    @Test func musicuSearchParse() throws {
        let json = #"{"code":0,"req_1":{"code":0,"data":{"body":{"song":{"list":[{"mid":"abc","name":"花海","singer":[{"name":"周杰伦"}],"album":{"mid":"alb","name":"魔杰座"},"interval":227,"file":{"media_mid":"mm"}}]},"songlist":{"list":[{"dissid":"123","dissname":"歌单","imgurl":"https://x/y.jpg","song_count":5}]}},"meta":{"sum":10,"is_filter":0}}}}"#
        let result = try QQMusicClient.parseMusicuSearch(Data(json.utf8))
        #expect(result.tracks.first?.trackID == "abc")
        #expect(result.tracks.first?.artist == "周杰伦")
        #expect(result.playlists.first?.playlistID == "123")
        #expect(result.hasMore)
    }

    @Test func smartboxParse() throws {
        let json = #"{"code":0,"data":{"song":{"itemlist":[{"id":"449198","mid":"003cI52o","name":"花海","singer":"周杰伦"}]}}}"#
        let result = try QQMusicClient.parseSmartboxSearch(Data(json.utf8))
        #expect(result.tracks.first?.title == "花海")
        #expect(result.tracks.first?.extra?["songID"] == "449198")
    }

    @Test func sodaCoverAssembly() throws {
        // Shape verified live from search/all (2026-12-24).
        let json = #"{"result_groups":[{"data":[{"entity":{"track":{"id":"1","name":"花海","artists":[{"name":"雨雨"}],"album":{"name":"花海","url_cover":{"uri":"tos-cn-v-2774c002/abc","urls":["https://p3-luna.douyinpic.com/img/"],"template_prefix":"tplv-b829550vbb"}}}}}]}]}"#
        let result = try SodaMusicClient.parseSearch(Data(json.utf8))
        #expect(result.tracks.first?.coverURL ==
            "https://p3-luna.douyinpic.com/img/tos-cn-v-2774c002/abc~tplv-b829550vbb-crop-center:300:300.jpeg")
    }

    @Test func qishuiCookieMergeKeepsRefreshCookies() {
        let merged = PlatformAccountStore.mergedQishuiCookie(
            existing: "sessionid=old; sid_guard=g1",
            refreshed: ["sessionid": "new", "uid_tt": "u1"])
        let fields = PlatformAccountStore.cookieFields(merged)
        #expect(fields["sessionid"] == "new")
        #expect(fields["sid_guard"] == "g1")
        #expect(fields["uid_tt"] == "u1")
    }

    @Test func codeInTextSkipsShortErrorCodes() {
        #expect(QQQRLoginClient.codeInText(
            "code=1001&x=1 code=ABCDEFGHIJKLMNOP1234")
            == "ABCDEFGHIJKLMNOP1234")
    }
}
