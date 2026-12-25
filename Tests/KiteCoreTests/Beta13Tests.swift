import Foundation
import Testing
@testable import KiteCore

@Suite("Beta13: QQ exchange, encrypted search, Soda car channel")
struct Beta13Tests {
    @Test func qqCredentialParse() {
        let json = #"{"code":0,"req":{"code":0,"data":{"musickey":"KEY","musicid":12345,"openid":"oid","unionid":"uid","refresh_key":"rk","refresh_token":"rt","access_token":"at","loginType":2}}}"#
        let fields = QQQRLoginClient.parseCredential(Data(json.utf8))
        #expect(fields?["qm_keyst"] == "KEY")
        #expect(fields?["qqmusic_key"] == "KEY")
        #expect(fields?["qqmusic_uin"] == "12345")
        #expect(fields?["qm_refresh_key"] == "rk")
        #expect(fields?["psrf_qqrefresh_token"] == "rt")
        #expect(fields?["tmeLoginType"] == "2")
    }

    @Test func ag1SignShape() {
        let sign = QQMusicClient.ag1Sign(Data("{}".utf8))
        #expect(sign.hasPrefix("zzc"))
        #expect(sign == sign.lowercased())
    }

    @Test func ag1DecryptRoundTrip() {
        let plain = Data("{\"code\":0}".utf8)
        let key: [UInt8] = [122, 63, 140, 29, 94, 155, 47, 10, 108,
                            77, 126, 139, 31, 58, 92, 157, 14, 43,
                            111, 74, 129]
        let cipher = Data(plain.enumerated().map {
            $0.element ^ key[$0.offset % key.count]
        })
        #expect(QQMusicClient.ag1Decrypt(cipher) == plain)
    }

    @Test func sodaCarQRParse() {
        let png = Data([0x89, 0x50]).base64EncodedString()
        let json = "{\"data\":{\"error_code\":0,\"token\":\"tok\",\"qrcode\":\"\(png)\"}}"
        let qr = SodaMusicClient.parseCarQRCode(Data(json.utf8))
        #expect(qr?.token == "tok")
        #expect(qr?.imageData.count == 2)
    }

    @Test func sodaCarPlayableSkipsEncrypted() {
        let json = #"{"data":{"media_list":[{"track_entity":{"player_info":{"preview":{"video_list":[{"main_url":"https://x/preview.m4a"}]},"full":{"video_list":[{"main_url":"https://x/full.m4a","encrypt_info":{"encrypt":true}},{"main_url":"https://x/full2.m4a"}]}}}}]}}"#
        #expect(SodaMusicClient.parseCarPlayableURL(Data(json.utf8))?
            .absoluteString == "https://x/full2.m4a")
    }

    @Test func sodaCarPlayableVideoModelString() {
        // Beta19: real payload nests video_list inside a
        // JSON-string video_model; empty encrypt_info is not
        // encryption.
        let model = #"{\"video_list\":[{\"main_url\":\"https://x/enc.m4a\",\"encrypt_info\":{\"encrypt\":true}},{\"main_url\":\"https://x/plain.m4a\",\"encrypt_info\":{}}]}"#
        let json = "{\"data\":{\"media_list\":[{\"track_entity\":{\"player_info\":{\"full\":{\"video_model_info\":{\"video_model\":\"\(model)\"}}}}}]}}"
        #expect(SodaMusicClient.parseCarPlayableURL(Data(json.utf8))?
            .absoluteString == "https://x/plain.m4a")
    }

    @Test func sodaCarPlayableBase64MainURL() {
        // Beta20: Douyin play-info main_url is base64; the
        // Beta19 parser dropped it for having no scheme.
        let model = #"{\"video_list\":[{\"main_url\":\"aHR0cHM6Ly94L3BsYWluLm00YQ==\",\"bitrate\":128000}]}"#
        let json = "{\"data\":{\"media_list\":[{\"track_entity\":{\"player_info\":{\"full\":{\"video_model_info\":{\"video_model\":\"\(model)\"}}}}}]}}"
        #expect(SodaMusicClient.parseCarPlayableURL(Data(json.utf8))?
            .absoluteString == "https://x/plain.m4a")
    }

    @Test func sodaCarPlayableBackupAndNumericEncrypt() {
        let json = #"{"player_info":{"full":{"video_list":[{"main_url":"https://x/enc.m4a","encrypt_info":{"encrypt":1}},{"backup_url_1":"https://x/backup.m4a"}]}}}"#
        #expect(SodaMusicClient.parseCarPlayableURL(Data(json.utf8))?
            .absoluteString == "https://x/backup.m4a")
    }

    @Test func sodaCarPlayerInfoURLInsideVideoModelString() {
        let model = #"{\"url_player_info\":\"https://vod.example.com/?Action=GetPlayInfo\"}"#
        let json = "{\"player_info\":{\"full\":{\"video_model\":\"\(model)\"}}}"
        #expect(SodaMusicClient.parseCarPlayerInfoURL(Data(json.utf8))?
            .absoluteString
            == "https://vod.example.com/?Action=GetPlayInfo")
    }

    @Test func sodaCarMgetDiagnosticsShape() {
        let json = #"{"err_no":0,"data":{"media_list":[{"track_entity":{"base_info":{},"risk_info":{}}}]}}"#
        let summary = SodaMusicClient.carMgetDiagnostics(Data(json.utf8))
        #expect(summary.contains("err_no=0"))
        #expect(summary.contains("player_info=false"))
        #expect(summary.contains("base_info,risk_info"))
    }

    @Test func lockedAudioSources() {
        #expect(AudioSourceID.locked.contains(.qqmusic))
        #expect(AudioSourceID.locked.contains(.qishui))
        #expect(AudioSourceID.locked.contains(.pyncmd))
    }
}
