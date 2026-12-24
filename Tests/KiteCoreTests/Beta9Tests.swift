import Foundation
import Testing
@testable import KiteCore

@Suite("Beta9: QQ exchange, aggregated comments")
struct Beta9Tests {
    // MARK: - QQ authorize / credential exchange

    @Test func gTKMatchesHash5381() {
        #expect(QQQRLoginClient.gTK("") == 5381)
        // 5381*33 + 97, masked positive.
        #expect(QQQRLoginClient.gTK("a") == 177_670)
        #expect(QQQRLoginClient.gTK("some-p-skey-value") >= 0)
    }

    @Test func codeExtraction() {
        let url = URL(string:
            "https://y.qq.com/portal/wx_redirect.html?login_type=1&code=ABC12345xyz")!
        #expect(QQQRLoginClient.queryValue("code", in: url) == "ABC12345xyz")
        #expect(QQQRLoginClient.codeInText(
            "location.href='https://y.qq.com/?code=XYZ_987654321&state=state'")
            == "XYZ_987654321")
        #expect(QQQRLoginClient.codeInText("no code here") == nil)
    }

    @Test func credentialParsing() {
        let json = """
        {"req":{"code":0,"data":{"musicid":123456,
        "musickey":"Q_H_L_abcdef","refresh_key":"rk"}}}
        """
        let fields = QQQRLoginClient.parseCredential(Data(json.utf8))
        #expect(fields?["qm_keyst"] == "Q_H_L_abcdef")
        #expect(fields?["qqmusic_key"] == "Q_H_L_abcdef")
        #expect(fields?["uin"] == "o123456")
        #expect(QQQRLoginClient.parseCredential(Data("{}".utf8)) == nil)
    }

    @Test func qrsigFromSetCookieHeader() {
        let fields = QQQRLoginClient.setCookieFields(
            from: ["Set-Cookie":
                "qrsig=abc123; Domain=.qq.com; Path=/; Secure"],
            url: URL(string: "https://ssl.ptlogin2.qq.com/ptqrshow")!)
        #expect(fields.first { $0.name == "qrsig" }?.value == "abc123")
        #expect(QQQRLoginClient.setCookieFields(
            from: [:],
            url: URL(string: "https://ssl.ptlogin2.qq.com/")!).isEmpty)
        #expect(QQQRLoginClient.isImageData(
            Data([0x89, 0x50, 0x4E, 0x47, 0x0D])))
        #expect(!QQQRLoginClient.isImageData(Data("<html>".utf8)))
    }

    @Test func combinedSetCookieHeaderParsesAllCookies() {
        // URLSession comma-joins Set-Cookie headers; Expires dates
        // contain commas and must not split or drop cookies.
        let header = "uin=o123; Domain=.qq.com; Path=/; "
            + "Expires=Thu, 24 Dec 2026 13:00:00 GMT, "
            + "p_skey=abc=def; Domain=.qq.com; Path=/; "
            + "Expires=Fri, 25 Dec 2026 13:00:00 GMT, "
            + "pt_oauth_token=tok; Domain=graph.qq.com; Path=/"
        let fields = QQQRLoginClient.setCookieFields(
            from: ["Set-Cookie": header],
            url: URL(string: "https://ssl.ptlogin2.qq.com/check_sig")!)
        #expect(fields.map(\.name) == ["uin", "p_skey", "pt_oauth_token"])
        #expect(fields.first { $0.name == "p_skey" }?.value == "abc=def")
        #expect(fields.first { $0.name == "p_skey" }?.domain == ".qq.com")
    }

    @Test func resolvedUinFallbacks() {
        let jump = URL(string:
            "https://ssl.ptlogin2.qq.com/check_sig?uin=123456&ptsigx=x")!
        #expect(QQQRLoginClient.resolvedUin(fields: [:], jumpURL: jump)
                == "o123456")
        #expect(QQQRLoginClient.resolvedUin(
            fields: ["p_uin": "o789"], jumpURL: jump) == "o789")
        #expect(QQQRLoginClient.resolvedUin(
            fields: [:],
            jumpURL: URL(string: "https://ssl.ptlogin2.qq.com/check_sig")!)
                == nil)
    }

    @Test func sodaSearchAllPlaylistsAndUserID() throws {
        let json = """
        {"result_groups":[
          {"id":"tracks","data":[{"entity":{"track":{"id":"t1",
            "name":"歌","artists":[{"name":"歌手"}]}}}]},
          {"id":"playlists","data":[{"entity":{"playlist":{
            "id":"p1","title":"汽水歌单","count_tracks":12,
            "url_cover":{"urls":["https://example.com/s.jpg"]}}}}]},
          {"id":"artists","data":[{"entity":{"artist":{
            "id":"a1","name":"歌手","count_tracks":99}}}]}
        ]}
        """
        let result = try SodaMusicClient.parseSearch(Data(json.utf8))
        #expect(result.tracks.map(\.trackID) == ["t1"])
        #expect(result.playlists.map(\.playlistID) == ["p1"])
        #expect(result.playlists.first?.trackCount == 12)
        let me = Data(#"{"user":{"id":"4001","nickname":"我"}}"#.utf8)
        #expect(SodaMusicClient.parseUserID(me) == "4001")
        #expect(SodaMusicClient.parseUserID(Data("{}".utf8)) == nil)
    }

    // MARK: - Aggregated comments

    private func comment(_ id: Int64, source: String,
                         likes: Int, time: Int64) -> SongComment {
        SongComment(commentId: id, nickname: "n", avatarUrl: nil,
                    content: "c", time: time, likedCount: likes,
                    source: source)
    }

    @Test func hotSortsByLikesLatestByTime() {
        let comments = [
            comment(1, source: "netease", likes: 10, time: 300),
            comment(2, source: "qqmusic", likes: 99, time: 100),
            comment(3, source: "qishui", likes: 10, time: 200),
        ]
        #expect(CommentSortMode.sorted(comments, by: .hot)
            .map(\.commentId) == [2, 1, 3])
        #expect(CommentSortMode.sorted(comments, by: .latest)
            .map(\.commentId) == [1, 3, 2])
    }

    @Test func mergeDedupesPerSource() {
        let existing = [comment(1, source: "netease", likes: 1, time: 1)]
        let merged = CommentSortMode.merged(existing, adding: [
            comment(1, source: "netease", likes: 1, time: 1),
            comment(1, source: "qqmusic", likes: 1, time: 1),
        ])
        #expect(merged.count == 2)
        #expect(Set(merged.map(\.id)).count == 2)
    }

    @Test func sodaCommentParsing() {
        let json = """
        {"data":{"comments":[{"comment_id":"c1","content":"好听",
        "digg_count":42,"create_time":1700000000,
        "user":{"nickname":"汽水用户","avatar_url":"https://x/y.jpg"}}]}}
        """
        let result = SodaMusicClient.parseComments(
            Data(json.utf8), pageSize: 20)
        #expect(result?.comments.count == 1)
        #expect(result?.comments.first?.author == "汽水用户")
        #expect(result?.comments.first?.likedCount == 42)
        #expect(result?.comments.first?.timeMS == 1_700_000_000_000)
        #expect(SodaMusicClient.parseComments(
            Data("{}".utf8), pageSize: 20) == nil)
    }
}
