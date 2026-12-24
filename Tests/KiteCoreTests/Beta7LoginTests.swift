import Foundation
import Testing
@testable import KiteCore

@Suite("Beta7: QQ QR login + 汽水 sign-in")
struct Beta7LoginTests {
    // MARK: - ptqrtoken (hash33)

    @Test func ptqrTokenMatchesHash33() {
        #expect(QQQRLoginClient.ptqrToken(qrsig: "") == 0)
        #expect(QQQRLoginClient.ptqrToken(qrsig: "a") == 97)
        #expect(QQQRLoginClient.ptqrToken(qrsig: "test-qrsig")
                == 1_041_100_915)
        // Always a positive 31-bit value.
        let token = QQQRLoginClient.ptqrToken(
            qrsig: "hJ8sK2mNqW9xYzAbCdEfGhIjKlMnOpQrStUvWxYz0123456789")
        #expect(token >= 0)
    }

    // MARK: - ptqrlogin response parsing

    @Test func pollResponseWaitingScannedExpired() {
        #expect(QQQRLoginClient.parsePollResponse(
            "ptuiCB('66','0','','0','二维码未失效。(123)','')") == .waiting)
        #expect(QQQRLoginClient.parsePollResponse(
            "ptuiCB('67','0','','0','二维码认证中。(123)','小明')")
            == .scanned(nickname: "小明"))
        #expect(QQQRLoginClient.parsePollResponse(
            "ptuiCB('65','0','','0','二维码已失效。(123)','')") == .expired)
    }

    @Test func pollResponseSuccessCarriesJumpURL() {
        let status = QQQRLoginClient.parsePollResponse(
            "ptuiCB('0','0','https://ssl.ptlogin2.qq.com/check_sig"
            + "?pttype=1&uin=123456&service=ptqrlogin&nodirect=0"
            + "&ptsigx=ABC&s_url=https%3A%2F%2Fgraph.qq.com%2Foauth2.0"
            + "%2Flogin_jump&ptlang=2052&ptredirect=100','0','登录成功！','小明')")
        guard case .success(let url, let nickname) = status else {
            Issue.record("expected success, got \(status)")
            return
        }
        #expect(url.host == "ssl.ptlogin2.qq.com")
        #expect(nickname == "小明")
    }

    @Test func pollResponseFailureAndGarbage() {
        guard case .failed(let message) = QQQRLoginClient.parsePollResponse(
            "ptuiCB('68','0','','0','本次登录已被拒绝。','')") else {
            Issue.record("expected failure")
            return
        }
        #expect(message == "本次登录已被拒绝。")
        guard case .failed = QQQRLoginClient.parsePollResponse("garbage")
        else {
            Issue.record("expected failure for garbage")
            return
        }
        // Non-HTTPS jump URLs are rejected.
        guard case .failed = QQQRLoginClient.parsePollResponse(
            "ptuiCB('0','0','http://example.com/','0','ok','')") else {
            Issue.record("expected failure for http jump")
            return
        }
    }

    @Test func quotedFieldsHonorEscapes() {
        #expect(QQQRLoginClient.quotedFields(
            in: "ptuiCB('67','0','','0','it\\'s ok','')")
            == ["67", "0", "", "0", "it's ok", ""])
    }

    // MARK: - QQ cookie assembly

    @Test func qqCookieFieldsPreferNarrowDomain() {
        let fields = QQQRLoginClient.qqCookieFields(from: [
            (name: "uin", value: "o123456", domain: ".qq.com"),
            (name: "p_skey", value: "broad", domain: ".qq.com"),
            (name: "p_skey", value: "narrow", domain: ".y.qq.com"),
            (name: "qm_keyst", value: "keyst", domain: ".y.qq.com"),
            (name: "unrelated", value: "x", domain: ".y.qq.com"),
            (name: "skey", value: "evil", domain: ".example.com"),
            (name: "qqmusic_key", value: "", domain: ".y.qq.com"),
        ])
        #expect(fields["uin"] == "o123456")
        #expect(fields["p_skey"] == "narrow")
        #expect(fields["qm_keyst"] == "keyst")
        #expect(fields["unrelated"] == nil)
        #expect(fields["skey"] == nil)
        #expect(fields["qqmusic_key"] == nil)

        let header = QQQRLoginClient.cookieHeader(from: fields)
        #expect(PlatformAccountStore.isPlausibleQQCookie(header))
        #expect(PlatformAccountStore.parseUin(header) == "123456")
    }

    // MARK: - 汽水 cookie filtering

    @Test func qishuiCookieHeaderFiltersDomains() {
        let header = PlatformAccountStore.qishuiCookieHeader(from: [
            (name: "sessionid", value: "abc", domain: ".douyin.com"),
            (name: "uid_tt", value: "u1", domain: ".douyin.com"),
            (name: "sessionid", value: "narrow",
             domain: "qishui.douyin.com"),
            (name: "tracker", value: "x", domain: ".example.com"),
            (name: "empty", value: "", domain: ".douyin.com"),
        ])
        let fields = PlatformAccountStore.cookieFields(header)
        #expect(fields["sessionid"] == "narrow")
        #expect(fields["uid_tt"] == "u1")
        #expect(fields["tracker"] == nil)
        #expect(fields["empty"] == nil)
        #expect(PlatformAccountStore.isPlausibleQishuiCookie(header))
    }

    @Test func qishuiPlausibilityNeedsSession() {
        #expect(PlatformAccountStore.isPlausibleQishuiCookie(
            "sid_tt=abc; uid_tt=u1"))
        #expect(PlatformAccountStore.isPlausibleQishuiCookie(
            "sessionid_ss=abc"))
        #expect(!PlatformAccountStore.isPlausibleQishuiCookie(
            "uid_tt=u1; ttwid=xyz"))
        #expect(!PlatformAccountStore.isPlausibleQishuiCookie(""))
    }
}

@Suite("Beta7: 汽水 search parsing")
struct Beta7SodaSearchTests {
    @Test func parseSearchResultGroupsEnvelope() throws {
        let json = """
        {"status_code":0,"result_groups":[{"id":"tracks","data":[
          {"entity":{"track":{"id":"7312345678901234567","name":"晴天",
            "artists":[{"name":"周杰伦"}],
            "album":{"name":"叶惠美","url_cover":{"urls":["https://p.example.com/cover.jpg"]}},
            "duration":269000}}},
          {"entity":{"track":{"id":12345,"name":"稻香",
            "artists":[{"name":"周杰伦"},{"name":"合唱"}],
            "duration":223}}}
        ]}]}
        """
        let result = try SodaMusicClient.parseSearch(Data(json.utf8))
        #expect(result.tracks.count == 2)
        #expect(result.tracks[0].platformID == "qishui")
        #expect(result.tracks[0].trackID == "7312345678901234567")
        #expect(result.tracks[0].title == "晴天")
        #expect(result.tracks[0].artist == "周杰伦")
        #expect(result.tracks[0].album == "叶惠美")
        #expect(result.tracks[0].coverURL == "https://p.example.com/cover.jpg")
        #expect(result.tracks[0].durationMS == 269000)
        #expect(result.tracks[1].trackID == "12345")
        #expect(result.tracks[1].artist == "周杰伦 / 合唱")
        #expect(result.tracks[1].durationMS == 223000)
    }

    @Test func parseSearchDedupesAndSkipsNonTracks() throws {
        let json = """
        {"data":{"tracks":[
          {"id":"1","name":"A","artists":[{"name":"X"}]},
          {"id":"1","name":"A","artists":[{"name":"X"}]},
          {"id":"2","name":"NoArtist"},
          {"name":"NoID","artists":[{"name":"Y"}]}
        ]}}
        """
        let result = try SodaMusicClient.parseSearch(Data(json.utf8))
        #expect(result.tracks.map(\.trackID) == ["1"])
    }

    @Test func parsePlayerInfoAndPlayableURLs() {
        let detail = Data("""
        {"track":{"id":"1","url_player_info":"https://api.qishui.com/player?x=1"}}
        """.utf8)
        #expect(SodaMusicClient.parsePlayerInfoURL(detail)?.host
                == "api.qishui.com")

        let plain = Data("""
        {"data":{"video_list":[{"main_url":"https://v.example.com/a.m4a"}]}}
        """.utf8)
        #expect(SodaMusicClient.parsePlayableURL(plain)?.absoluteString
                == "https://v.example.com/a.m4a")

        let encoded = Data("https://v.example.com/b.mp3".utf8)
            .base64EncodedString()
        let base64 = Data(
            "{\"main_url\":\"\(encoded)\"}".utf8)
        #expect(SodaMusicClient.parsePlayableURL(base64)?.absoluteString
                == "https://v.example.com/b.mp3")

        #expect(SodaMusicClient.parsePlayableURL(
            Data("{\"cover\":\"https://p.example.com/c.jpg\"}".utf8)) == nil)
    }
}
