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
