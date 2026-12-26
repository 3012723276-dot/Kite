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
        {"err_no": 0, "data": {"result_groups": [{"id": "tracks", "data": [{"entity": {"track": {"base_info": {"id": "222", "name": "花海"}, "related_info": {"artist_links": [{"name": "周杰伦"}]}, "player_info": {"full": {"video_model_info": {"video_model": "{\"video_list\": [{\"main_url\": \"https://example.com/enc.m4a\", \"encrypt_info\": {\"encrypt\": true, \"spade_a\": \"x\"}}]}"}}, "preview": {"video_model_info": {"url_player_info": "https://example.com/preview"}}}}}}]}]}}
        """
        let hit = SodaMusicClient.parseCarSearchTrack(
            Data(json.utf8), title: "花海", artist: "周杰伦")
        #expect(hit?.url == nil)
        #expect(hit?.playerInfoURL == nil)
        #expect(hit?.previewPlayerInfoURL?.absoluteString
                == "https://example.com/preview")
    }

    @Test func previewDurationDetection() {
        // 193s track, 60s stream = preview; full-length and
        // unknown/short tracks never rejected.
        #expect(SodaMusicClient.isPreviewDuration(
            60, expectedDurationMS: 193_000))
        #expect(!SodaMusicClient.isPreviewDuration(
            193, expectedDurationMS: 193_000))
        #expect(!SodaMusicClient.isPreviewDuration(
            60, expectedDurationMS: 0))
        #expect(!SodaMusicClient.isPreviewDuration(
            45, expectedDurationMS: 50_000))
        let info = """
        {"Result":{"Data":{"Duration":60.0,"PlayInfoList":[
          {"MainPlayUrl":"https://example.com/a.m4a",
           "Duration":60.0,"EncryptionMethod":""}]}}}
        """
        #expect(SodaMusicClient.playInfoDurationSeconds(
            Data(info.utf8)) == 60)
    }

    @Test func meInfoVipSummaryAndMgetFlags() {
        // Beta25: log tells non-VIP preview-only apart from
        // a signing refusal.
        let me = """
        {"err_no":0,"data":{"my_info":{"id":"x","is_vip":0,
         "vip_stage":"not_vip"}}}
        """
        #expect(SodaMusicClient.carMeVipSummary(Data(me.utf8))
                == "is_vip=0 vip_stage=not_vip")
        let mget = """
        {"err_no":0,"data":{"media_list":[{"track_entity":{
         "base_info":{"id":"1"},
         "media_state":{"can_play":0},
         "commerce_info":{"is_vip_track":1}}}]}}
        """
        let diag = SodaMusicClient.carMgetDiagnostics(
            Data(mget.utf8))
        #expect(diag.contains("media_state.can_play=0"))
        #expect(diag.contains("commerce_info.is_vip_track=1"))
    }

    @Test func pcClientShapes() {
        // Beta27: PC device register + passport QR shapes
        // (verified live anonymously 2026-12-25).
        let device = SodaMusicClient.parsePCDevice(Data(
            #"{"device_id_str":"1404501175877371","install_id_str":"1404501175111435"}"#.utf8))
        #expect(device?.id == "1404501175877371")
        #expect(device?.install == "1404501175111435")
        #expect(SodaMusicClient.parsePCDevice(
            Data(#"{"device_id_str":"abc"}"#.utf8)) == nil)
        let qr = SodaMusicClient.parsePCQRCode(Data(
            #"{"data":{"error_code":0,"token":"tok123","qrcode_index_url":"https://bff-pc.qishui.com/ucenter_web/app/sdk-next?token=scan456"}}"#.utf8))
        #expect(qr?.token == "tok123")
        // Beta31: QR encodes scan_login with the token
        // from qrcode_index_url (scan456), while polling
        // keeps the response token (tok123). Beta27 mixed
        // them, Beta28/30 showed the generic SDK URL —
        // both scanned to error_code=7.
        #expect(qr?.scanURL.absoluteString ==
            "https://bff-pc.qishui.com/light/invoke/"
            + "scan_login?token=scan456&os=Windows"
            + "&computer_name=Pinely")
        #expect(SodaMusicClient.pcScanURL(
            qrcodeIndexURL: "https://evil.example/?token=x")
            == nil)
        let status = SodaMusicClient.parsePCQRStatus(Data(
            #"{"data":{"error_code":0,"status":"new"}}"#.utf8))
        #expect(status.status == "new")
        #expect(status.errorCode == 0)
        let items = SodaMusicClient.pcPassportQueryItems(
            device: SodaMusicClient.PCDevice(
                id: "111", install: "222"))
        // Beta31: PC client identity again (user request),
        // with the official security SDK session in the
        // login page fixing the error_code=7 polling.
        #expect(items.contains {
            $0.name == "device_platform" && $0.value == "PC"
        })
        #expect(items.contains {
            $0.name == "version_code" && $0.value == "3.7.0"
        })
        // Beta31 audio-source order normalization.
        let order = SettingsManager.normalizedAudioSourceOrder(
            ["plugin:unknown", "builtin:pyncmd",
             "builtin:qqmusic", "builtin:qqmusic"])
        #expect(order.first == "builtin:pyncmd")
        #expect(order[1] == "builtin:qqmusic")
        #expect(order.last == "builtin:kugouKuwo")
        #expect(Set(order).count == order.count)
        #expect(order.count
            == SettingsManager.defaultAudioSourceOrder.count)
        // Beta32: imported plugin sources sync into
        // 查看音源 — a newly imported one lands before
        // 酷狗/酷我， keeps a user-sorted place once it
        // has one, and drops out when deleted (absent
        // from the installed list at sync time).
        let bundled = BundledAudioSources.all.map(\.id)
        let synced = SettingsManager.normalizedAudioSourceOrder(
            SettingsManager.defaultAudioSourceOrder,
            pluginIDs: bundled + ["my-imported-source"])
        #expect(synced.contains("plugin:my-imported-source"))
        #expect(synced.firstIndex(of: "plugin:my-imported-source")
            == synced.firstIndex(of: "builtin:kugouKuwo")! - 1)
        var resorted = synced
        resorted.removeAll { $0 == "plugin:my-imported-source" }
        resorted.insert("plugin:my-imported-source", at: 0)
        let kept = SettingsManager.normalizedAudioSourceOrder(
            resorted, pluginIDs: bundled + ["my-imported-source"])
        #expect(kept.first == "plugin:my-imported-source")
        let afterDelete = SettingsManager
            .normalizedAudioSourceOrder(kept, pluginIDs: bundled)
        #expect(!afterDelete.contains("plugin:my-imported-source"))
        // Before PluginManager exists, Settings init
        // preserves the imported token's sorted place.
        let early = SettingsManager.normalizedAudioSourceOrder(
            resorted, preserveUnknownPluginTokens: true)
        #expect(early.first == "plugin:my-imported-source")
    }
}
