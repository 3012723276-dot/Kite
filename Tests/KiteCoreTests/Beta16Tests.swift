import Foundation
import Testing
@testable import KiteCore

/// Beta16/17: QQ取链音质自动降档 — sequential downgrade through
/// QQ音乐's own tiers: 臻品全景声 → 臻品音质 → SQ无损 → HQ →
/// (NAC only when picked) → 标准 → 默认.
/// One rung at a time, next rung only after the previous one
/// fails, throw only when every rung (incl. 默认) has failed.
@Suite("Beta16: QQ vkey sequential quality downgrade")
struct Beta16Tests {

    // MARK: - Ladder shape

    @Test func qqDowngradeLadderFromHires() {
        let attempts = QQMusicClient.vkeyAttempts(
            mediaMid: "M1", quality: "hires")
        // Legacy hires starts at RS01 inside the 臻品音质 rung.
        #expect(attempts.map(\.quality) == [
            "zhenpin", "lossless", "exhigh",
            "standard", "standard", "默认",
        ])
        #expect(attempts.map(\.filename) == [
            "RS01M1.flac", "F000M1.flac", "M800M1.mp3",
            "M500M1.mp3", "C400M1.m4a", nil,
        ])
    }

    @Test func qqDowngradeLadderStartsAtRequestedQuality() {
        // Never asks above the quality the user picked.
        #expect(QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "atmos")
                .map(\.filename)
                == ["Q001M1.flac", "Q000M1.flac", "AI00M1.flac",
                    "RS01M1.flac", "F000M1.flac", "M800M1.mp3",
                    "M500M1.mp3", "C400M1.m4a", nil])
        #expect(QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "zhenpin")
                .map(\.filename)
                == ["AI00M1.flac", "RS01M1.flac", "F000M1.flac",
                    "M800M1.mp3", "M500M1.mp3", "C400M1.m4a", nil])
        #expect(QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "lossless")
                .map(\.quality)
                == ["lossless", "exhigh", "standard", "standard", "默认"])
        // HQ downgrade skips NAC (undecodable .nac) to 标准.
        #expect(QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "exhigh")
                .map(\.filename)
                == ["M800M1.mp3", "M500M1.mp3", "C400M1.m4a", nil])
        // NAC is really requested when NAC itself is picked.
        #expect(QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "nac")
                .map(\.filename)
                == ["TL01M1.nac", "M500M1.mp3", "C400M1.m4a", nil])
        #expect(QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "standard")
                .map(\.quality) == ["standard", "standard", "默认"])
        // Unknown quality keeps the old fallback: standard → 默认.
        #expect(QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "bogus")
                .map(\.quality) == ["standard", "standard", "默认"])
    }

    // MARK: - Sequential behaviour

    @Test func qqDowngradesOneRungAtATimeUntilSuccess() async throws {
        let recorder = VkeyFetchRecorder()
        let resolution = try await QQMusicClient
            .resolveVkeySequentially(
                attempts: QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "hires")
            ) { filename in
                try await recorder.fetch(
                    filename,
                    failing: ["RS01M1.flac", "F000M1.flac"])
            }
        // hires + lossless failed, exhigh served: lower rungs
        // (higher/standard/默认) were never requested.
        let calls = await recorder.calls
        #expect(calls == ["RS01M1.flac", "F000M1.flac", "M800M1.mp3"])
        #expect(resolution.quality == "exhigh")
        #expect(resolution.filename == "M800M1.mp3")
        #expect(resolution.failedQualities == ["hires", "lossless"])
        // Strictly one request in flight — no concurrent fan-out.
        let maxInFlight = await recorder.maxInFlight
        #expect(maxInFlight == 1)
    }

    @Test func qqRequestedQualitySuccessSkipsDowngrade() async throws {
        let recorder = VkeyFetchRecorder()
        let resolution = try await QQMusicClient
            .resolveVkeySequentially(
                attempts: QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "hires")
            ) { filename in
                try await recorder.fetch(filename, failing: [])
            }
        let calls = await recorder.calls
        #expect(calls == ["RS01M1.flac"])
        #expect(resolution.quality == "hires")
        #expect(resolution.failedQualities.isEmpty)
    }

    @Test func qqStandardFailureDowngradesToDefault() async throws {
        let recorder = VkeyFetchRecorder()
        let resolution = try await QQMusicClient
            .resolveVkeySequentially(
                attempts: QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "standard")
            ) { filename in
                try await recorder.fetch(
                    filename, failing: ["C400M1.m4a"])
            }
        let calls = await recorder.calls
        #expect(calls == ["C400M1.m4a", nil])
        #expect(resolution.quality == "默认")
        #expect(resolution.filename == nil)
        #expect(resolution.failedQualities == ["standard"])
    }

    @Test func qqThrowsOnlyAfterEveryRungFails() async {
        let recorder = VkeyFetchRecorder()
        let attempts = QQMusicClient.vkeyAttempts(
            mediaMid: "M1", quality: "hires")
        do {
            _ = try await QQMusicClient.resolveVkeySequentially(
                attempts: attempts
            ) { filename in
                try await recorder.fetch(
                    filename,
                    failing: Set(attempts.map(\.filename)))
            }
            Issue.record("all rungs failing must throw")
        } catch let failure as QQMusicClient.VkeyDowngradeFailure {
            // Every rung was tried, 默认 (nil filename) last, and
            // each failure is kept for the 取链失败 log.
            let calls = await recorder.calls
            #expect(calls == attempts.map(\.filename))
            #expect(failure.reasons.count == attempts.count)
            #expect(failure.reasons.first?.hasPrefix("zhenpin") == true)
            #expect(failure.reasons.last?.hasPrefix("默认") == true)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func qqCancellationAbortsDowngrade() async {
        // Track switch / stale prefetch: do not walk the rest of
        // the ladder after cancellation.
        let recorder = VkeyFetchRecorder()
        do {
            _ = try await QQMusicClient.resolveVkeySequentially(
                attempts: QQMusicClient.vkeyAttempts(
                    mediaMid: "M1", quality: "hires")
            ) { filename in
                await recorder.record(filename)
                throw CancellationError()
            }
            Issue.record("cancellation must throw")
        } catch is CancellationError {
            let calls = await recorder.calls
        #expect(calls == ["RS01M1.flac"])
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}

/// Records vkey fetch order / concurrency for the downgrade tests.
private actor VkeyFetchRecorder {
    private(set) var calls: [String?] = []
    private(set) var maxInFlight = 0
    private var inFlight = 0

    func record(_ filename: String?) {
        calls.append(filename)
    }

    func fetch(_ filename: String?,
               failing: Set<String?>) async throws -> URL {
        calls.append(filename)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        // Hold the request briefly so a concurrent fan-out would
        // show up as maxInFlight > 1.
        try? await Task.sleep(for: .milliseconds(10))
        inFlight -= 1
        if failing.contains(filename) {
            throw QQMusicClient.ClientError.noPlayableURL
        }
        return URL(string: "https://example.invalid/"
                   + (filename ?? "default"))!
    }
}


@Suite("Beta16: QQ Music WeChat QR login")
struct Beta16WeChatLoginTests {
    @Test func weChatUUIDFromQRConnectPage() {
        let page = #"<img src="/connect/qrcode/021AbCdEfGhIjKlMnOpQrStUvWx">"# 
        #expect(QQQRLoginClient.weChatUUID(in: page)
                == "021AbCdEfGhIjKlMnOpQrStUvWx")
        #expect(QQQRLoginClient.weChatUUID(in: "no code here") == nil)
    }

    @Test func weChatPollStates() {
        #expect(QQQRLoginClient.parseWeChatPoll(
            "window.wx_errcode=408;window.wx_code='';") == .waiting)
        #expect(QQQRLoginClient.parseWeChatPoll(
            "window.wx_errcode=404;window.wx_code='';") == .scanned)
        #expect(QQQRLoginClient.parseWeChatPoll(
            "window.wx_errcode=402;window.wx_code='';") == .expired)
        #expect(QQQRLoginClient.parseWeChatPoll(
            "window.wx_errcode=405;window.wx_code='0a1B2c3D';")
                == .confirmed(code: "0a1B2c3D"))
    }

    @Test func weChatCredentialShape() {
        let json = #"{"req":{"data":{"musicid":123456789,"musickey":"KEY","openid":"OID","unionid":"UID"}}}"#
        let fields = QQQRLoginClient.parseCredential(
            Data(json.utf8), loginType: "2", tmeLoginType: "1")
        #expect(fields?["qm_keyst"] == "KEY")
        #expect(fields?["uin"] == "o123456789")
        #expect(fields?["login_type"] == "2")
        #expect(fields?["tmeLoginType"] == "1")
        #expect(fields?["wxopenid"] == "OID")
    }

    // MARK: - Soda h5 playback / playlist pagination

    @Test func sodaNextCursor() {
        let more = #"{"has_more":true,"next_cursor":"285"}"#
        #expect(SodaMusicClient.nextCursor(Data(more.utf8)) == "285")
        let done = #"{"has_more":false,"next_cursor":"285"}"#
        #expect(SodaMusicClient.nextCursor(Data(done.utf8)) == nil)
        let empty = #"{"has_more":true,"next_cursor":""}"#
        #expect(SodaMusicClient.nextCursor(Data(empty.utf8)) == nil)
    }

    @Test func sodaSeoTrackPlayerInfo() {
        // h5/seo_track shape (probed 2026-12-24): signed
        // url_player_info under track_player.
        let json = #"{"track_player":{"url_player_info":"https://vod-luna.douyin.com/?Action=GetPlayInfo&x=1"}}"#
        #expect(SodaMusicClient.parsePlayerInfoURL(Data(json.utf8))?
                .host == "vod-luna.douyin.com")
    }

    @Test func sodaH5GetPlayInfoIsNotAStream() {
        // Beta26: h5 track_player.url_player_info carries
        // stream_type=eaudio; parsePlayableURL must not
        // return that JSON endpoint as the audio stream.
        let json = #"{"track_player":{"url_player_info":"https://vod-luna.douyin.com/?Action=GetPlayInfo&stream_type=eaudio&x=1","video_model_type":2},"preview":{"vid":"42"},"track_player_media_id":"42"}"#
        #expect(SodaMusicClient.parsePlayableURL(Data(json.utf8)) == nil)
        #expect(SodaMusicClient.h5PreviewMarker(Data(json.utf8)))
        let full = #"{"track_player":{"url_player_info":"https://vod-luna.douyin.com/?Action=GetPlayInfo&x=1","video_model_type":1,"media_id":"7"},"preview":{"vid":"42"}}"#
        #expect(!SodaMusicClient.h5PreviewMarker(Data(full.utf8)))
    }
}
