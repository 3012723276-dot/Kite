import Foundation
import Testing
@testable import KiteCore

/// Beta16: passport QR sign-in — the flow that ends holding a
/// real sessionid, unlike car OAuth (luna_access_code only,
/// pc/me -> 1000016). Parsers are pure; shapes are the public
/// get_qrcode / check_qrconnect envelopes.
@Suite("Beta16: Soda passport QR session")
struct SodaPassportTests {
    @Test func getQRCodeBase64Image() throws {
        // 1x1 PNG, base64 as passport returns it.
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII="
        let json = """
        {"data":{"error_code":0,"token":"tok1","qrcode":"\(png)",
                 "expire_time":60},"message":"success"}
        """
        let payload = try #require(
            SodaMusicClient.parsePassportQRCode(Data(json.utf8)))
        #expect(payload.token == "tok1")
        #expect(payload.errorCode == 0)
        #expect(payload.expireSeconds == 60)
        #expect(payload.imageData != nil)
        #expect(payload.content == nil)
    }

    @Test func getQRCodeDataURLAndContentShapes() throws {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII="
        let dataURL = """
        {"data":{"token":"t","qrcode":"data:image/png;base64,\(png)"}}
        """
        #expect(SodaMusicClient.parsePassportQRCode(
            Data(dataURL.utf8))?.imageData != nil)

        // Content-URL shape: rendered locally by the login view.
        let content = """
        {"data":{"token":"t","qrcode_index_url":"https://example.com/qr"}}
        """
        let parsed = try #require(
            SodaMusicClient.parsePassportQRCode(Data(content.utf8)))
        #expect(parsed.content == "https://example.com/qr")
        #expect(parsed.imageData == nil)

        // Refused (risk gate): error code surfaces, no token.
        let refused = #"{"data":{"error_code":4031}}"#
        let denied = try #require(
            SodaMusicClient.parsePassportQRCode(Data(refused.utf8)))
        #expect(denied.errorCode == 4031)
        #expect(denied.token == nil)
        #expect(SodaMusicClient.parsePassportQRCode(
            Data("nope".utf8)) == nil)
    }

    @Test func checkQRConnectStatuses() {
        func status(_ json: String)
            -> SodaMusicClient.PassportQRStatusPayload {
            SodaMusicClient.parsePassportQRStatus(Data(json.utf8))
        }
        #expect(status(#"{"data":{"status":"new"}}"#).status == "new")
        #expect(status(#"{"data":{"status":"scanned"}}"#).status
                == "scanned")
        let confirmed = status("""
            {"data":{"status":"confirmed",
                     "redirect_url":"https://www.qishui.com/"}}
            """)
        #expect(confirmed.status == "confirmed")
        #expect(confirmed.redirectURL == "https://www.qishui.com/")
        // Identity-check gate after scanning.
        #expect(status(#"{"data":{"error_code":2046}}"#).errorCode
                == 2046)
        #expect(status("nope").status == nil)
    }

    @Test func cookieHeaderRequiresRealSession() {
        // The 1000016 bug shape: car fields alone are no session.
        #expect(SodaMusicClient.passportCookieHeader(from: [
            "luna_access_code": "a", "luna_open_id": "o",
        ]) == nil)
        let header = SodaMusicClient.passportCookieHeader(from: [
            "sessionid": "s", "sid_guard": "g", "uid_tt": "u",
            "luna_access_code": "a", "unknown_cookie": "x",
            "ttwid": "t",
        ])
        #expect(header
                == "sessionid=s; sid_guard=g; ttwid=t; uid_tt=u")
        #expect(SodaMusicClient.passportCookieHeader(from: [
            "sessionid_ss": "s2",
        ]) == "sessionid_ss=s2")
    }

    @Test func fingerprintShape() {
        let fp = SodaMusicClient.makePassportFP()
        let parts = fp.split(separator: "_")
        #expect(parts.map(\.count) == [8, 8, 4, 4, 4, 12])
        #expect(fp.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" })
    }
}
