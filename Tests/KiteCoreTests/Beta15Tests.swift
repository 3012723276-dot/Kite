import Foundation
import Testing
@testable import KiteCore

@Suite("Beta15: QQ VIP vkey, created playlists, Soda session")
struct Beta15Tests {
    @Test func qqCreatedPlaylistsFromMydiss() throws {
        // Real profile-homepage shape: mydiss.list IS the created
        // list. Beta17: creator fields never demote a mydiss
        // row — QQ sends them encrypted, and Beta16 extracted
        // digits from the encrypted string and compared them
        // with the account uin, demoting every created playlist
        // again (Library showed only 我喜欢 on Beta16).
        let json = """
        {"code":0,"data":{
          "creator":{"encrypt_uin":"a1b2c3d4e5","hostuin":"x9y8z7"},
          "mymusic":[{"dissid":"1","dissname":"我喜欢","songnum":366}],
          "mydiss":{"list":[
            {"dissid":"2","dissname":"Kite","songnum":10,
             "picurl":"https://example.com/k.jpg","listennum":3},
            {"dissid":"3","dissname":"凛江剑起雪","songnum":5},
            {"dissid":"4","dissname":"凛江劍起雪","songnum":3,"uin":"o12345"}
          ]}}}
        """
        let result = try QQMusicClient.parseUserPlaylists(
            Data(json.utf8), ownUin: "12345")
        #expect(result.created.map(\.title)
                == ["我喜欢", "Kite", "凛江剑起雪", "凛江劍起雪"])
        #expect(result.subscribed.isEmpty)
        // Summary line + one basis line per playlist for the log.
        #expect(result.classificationBasis.count == 5)
        #expect(result.classificationBasis.first?
            .contains("mydiss 3条") == true)
        #expect(result.classificationBasis.contains {
            $0.contains("Kite") && $0.contains("mydiss.list自建列表")
        })
    }

    @Test func qqCreatedByUinMergeCoversPrivateAndLiked() throws {
        // GetPlaylistByUin is the authoritative own-created list:
        // it confirms homepage rows, adds private ones the
        // homepage omits, promotes a demoted row, and its
        // dirId 201 我喜欢 merges instead of duplicating.
        let byUinJSON = """
        {"req_1":{"code":0,"data":{"v_playlist":[
          {"dirId":201,"dirName":"我喜欢","tid":9001,"songNum":366},
          {"dirId":7,"dirName":"Kite","tid":2,"songNum":10},
          {"dirId":8,"dirName":"私密歌单","tid":5,"songNum":1},
          {"dirId":9,"dirName":"别人的","tid":4,"songNum":3}
        ]}}}
        """
        let entries = try QQMusicClient.parseCreatedByUin(
            Data(byUinJSON.utf8))
        #expect(entries.map(\.ref.title)
                == ["我喜欢", "Kite", "私密歌单", "别人的"])
        #expect(entries.first?.dirID == 201)

        let profile = QQMusicClient.UserPlaylists(
            created: [
                PlatformPlaylistRef(platformID: "qqmusic",
                                    playlistID: "1", title: "我喜欢",
                                    coverURL: nil, trackCount: 366),
                PlatformPlaylistRef(platformID: "qqmusic",
                                    playlistID: "2", title: "Kite",
                                    coverURL: nil, trackCount: 10),
            ],
            subscribed: [
                PlatformPlaylistRef(platformID: "qqmusic",
                                    playlistID: "4", title: "别人的",
                                    coverURL: nil, trackCount: 3),
            ])
        let merged = QQMusicClient.mergeUserPlaylists(
            profile: profile, byUin: entries)
        #expect(merged.created.map(\.title)
                == ["我喜欢", "Kite", "私密歌单", "别人的"])
        #expect(merged.subscribed.isEmpty)
        #expect(merged.classificationBasis.contains {
            $0.contains("私密歌单") && $0.contains("仅GetPlaylistByUin")
        })

        // Homepage failed entirely: byUin alone still yields created.
        let alone = QQMusicClient.mergeUserPlaylists(
            profile: nil, byUin: entries)
        #expect(alone.created.count == 4)
    }

    @Test func qqVkeyEmptyPurlSurfacesResult() {
        let json = """
        {"req_1":{"code":0,"data":{"sip":["https://x/"],
         "midurlinfo":[{"purl":"","result":104003}]}}}
        """
        #expect(throws: QQMusicClient.ClientError.self) {
            _ = try QQMusicClient.parseVkey(Data(json.utf8))
        }
    }

    @Test func qqVipMembershipFromVipLoginBase() {
        // Real vip_login_base shape: req_1.data.svip +
        // identity.{vip,HugeVip,level}. Priority SVIP >
        // 豪华绿钻 > 绿钻； all-zero means no badge.
        let svip = """
        {"code":0,"req_1":{"code":0,"data":{"svip":1,"star":0,
         "identity":{"vip":1,"HugeVip":1,"level":7}}}}
        """
        let svipBadge = QQMusicClient.parseQQVipMembership(
            Data(svip.utf8))
        #expect(svipBadge?.kind == .qqSVIP)
        #expect(svipBadge?.level == 7)

        let huge = """
        {"req_1":{"code":0,"data":{"svip":0,
         "identity":{"vip":1,"HugeVip":1,"level":6}}}}
        """
        let hugeBadge = QQMusicClient.parseQQVipMembership(
            Data(huge.utf8))
        #expect(hugeBadge?.kind == .qqLuxuryGreenDiamond)
        #expect(hugeBadge?.level == 6)

        let green = """
        {"req_1":{"code":0,"data":{"svip":0,
         "identity":{"vip":1,"HugeVip":0,"level":5}}}}
        """
        let greenBadge = QQMusicClient.parseQQVipMembership(
            Data(green.utf8))
        #expect(greenBadge?.kind == .qqGreenDiamond)
        #expect(greenBadge?.level == 5)

        let none = """
        {"req_1":{"code":0,"data":{"svip":0,
         "identity":{"vip":0,"HugeVip":0,"level":0}}}}
        """
        #expect(QQMusicClient.parseQQVipMembership(
            Data(none.utf8)) == nil)
        #expect(QQMusicClient.parseQQVipMembership(
            Data("{}".utf8)) == nil)
        // Diagnostics distinguish a real 0 from a missing field.
        #expect(QQMusicClient.qqVipDiagnostics(Data(svip.utf8))
            .contains("svip=1"))
        #expect(QQMusicClient.qqVipDiagnostics(Data("{}".utf8))
            .contains("svip=-1"))
    }

    @Test func qqListeningTimeAndroidXML() throws {
        // Android imusic_tj shape: comm elements + cid 228 +
        // cmd=1 item with time/play_duration_mi/audiotime/
        // timekey/string27 and the GetSession uid/sid.
        let device = QQMusicClient.QQAndroidDevice(
            openUDID: "oudid", openUDID2: "oudid2",
            androidID: "aid123")
        let xml = QQMusicClient.listeningTimeXML(
            uin: "10001", authst: "k&\"", loginType: "2",
            songID: "97773", seconds: 60,
            audioDurationMS: 269_000, vkey: "vkey-fixture",
            singerID: "4558", coSinger: "周杰伦",
            optime: 1_700_000_000,
            session: .init(uid: "session-uid", sid: "session-sid"),
            device: device)
        #expect(xml.contains("<qq>10001</qq>"))
        #expect(xml.contains("<uid>session-uid</uid>"))
        #expect(xml.contains("<sid>session-sid</sid>"))
        #expect(xml.contains("<cid>228</cid>"))
        #expect(xml.contains("<item cmd=\"1\""))
        #expect(xml.contains("songid=\"97773\""))
        #expect(xml.contains("time=\"60\""))
        #expect(xml.contains("play_duration_mi=\"60000\""))
        #expect(xml.contains("audiotime=\"269000\""))
        #expect(xml.contains("vkey=\"vkey-fixture\""))
        #expect(xml.contains("singerid=\"4558\""))
        #expect(xml.contains("co_singer=\"周杰伦\""))
        #expect(xml.contains("uid=\"session-uid\""))
        // MD5("1700000000"+"60"+"10001"+salt) uppercase.
        #expect(xml.contains(
            "timekey=\"764718DCB914BD30359CD4FAA3ADAB03\""))
        #expect(QQMusicClient.qqTimekey(
            optime: 1_700_000_000, seconds: 60, uin: "10001")
            == "764718DCB914BD30359CD4FAA3ADAB03")
        // string27 = base64 scene JSON.
        #expect(xml.contains(
            "string27=\"eyJzY3JlZW5fb24iOjEsImFwcF9pbiI6MSwiYXBw"
            + "X3RpbWUiOjYwLCJwbGF5cGFnZV90aW1lIjoyNH0=\""))
        // authst is XML-escaped in the comm element.
        #expect(xml.contains("<authst>k&amp;\"</authst>"))

        let gz = try #require(QQMusicClient.gzip(Data(xml.utf8)))
        #expect(Array(gz.prefix(3)) == [0x1f, 0x8b, 8])
        #expect(QQMusicClient.crc32(Data("123456789".utf8))
                == 0xCBF4_3926)
    }

    @Test func qqImusicTjResponseDecoding() throws {
        // 5 zero bytes + zlib JSON; only code==0 is success.
        let ok = try #require(Data(base64Encoded:
            "AAAAAAB4nKtWSs5PSVWyMtBRyi1OV7JSys9WqgUARkYGUQ=="))
        #expect(QQMusicClient.parseImusicTjResponse(ok)
                == QQMusicClient.ImusicTjResponse(code: 0, msg: "ok"))
        let busy = try #require(Data(base64Encoded:
            "AAAAAAB4nKtWSs5PSVWyMjTXUUotKsotTleyUkoqLa5UqgUAdqUIuw=="))
        #expect(QQMusicClient.parseImusicTjResponse(busy)
                == QQMusicClient.ImusicTjResponse(code: 17, msg: "busy"))
        // Plain JSON tolerated; anything else is not success.
        #expect(QQMusicClient.parseImusicTjResponse(
            Data(#"{"code":0}"#.utf8))?.code == 0)
        #expect(QQMusicClient.parseImusicTjResponse(
            Data("plain text".utf8)) == nil)
        #expect(QQMusicClient.parseImusicTjResponse(Data()) == nil)
    }

    @Test func qqAndroidSessionAndVkeyCache() throws {
        let sessionJSON = """
        {"code":0,"req_0":{"code":0,"data":
         {"session":{"uid":"u1","sid":"s1"}}}}
        """
        #expect(QQMusicClient.parseQQAndroidSession(
            Data(sessionJSON.utf8))
            == QQMusicClient.QQAndroidSession(uid: "u1", sid: "s1"))
        #expect(QQMusicClient.parseQQAndroidSession(
            Data("{}".utf8)) == nil)

        let url = try #require(URL(string:
            "https://x.example/M500M1.mp3?guid=1&vkey=ABC123&uin=9"))
        #expect(QQMusicClient.extractVkey(from: url) == "ABC123")
        let bare = try #require(URL(string: "https://x.example/a.mp3"))
        #expect(QQMusicClient.extractVkey(from: bare) == nil)

        let suite = "qq-vkey-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        QQMusicClient.cacheVkey("ABC123", songMid: "M1",
                                defaults: defaults)
        #expect(QQMusicClient.cachedVkey(
            songMid: "M1", defaults: defaults) == "ABC123")
        // Device identity persists across calls.
        let first = QQMusicClient.qqAndroidDevice(defaults: defaults)
        let second = QQMusicClient.qqAndroidDevice(defaults: defaults)
        #expect(first == second)
        #expect(!first.openUDID.isEmpty)
    }

    @Test func qqOutboxOldJSONDecodesAndMergesNewFields() throws {
        // Outbox JSON from older builds lacks the Android item
        // fields; optional fields must still decode.
        let old = """
        [{"id":"\(UUID().uuidString)","uin":"1","songMid":"m1",
          "songID":"10","seconds":60,"lastTime":1000,
          "countDone":false,"durationDone":false}]
        """
        let decoded = try JSONDecoder().decode(
            [QQMusicClient.PlayReportEntry].self,
            from: Data(old.utf8))
        #expect(decoded.count == 1)
        #expect(decoded.first?.vkey == nil)
        #expect(decoded.first?.audioDurationMS == nil)

        let entry = QQMusicClient.PlayReportEntry(
            uin: "1", songMid: "m1", songID: "10", seconds: 60,
            lastTime: 1000, audioDurationMS: 269_000,
            vkey: "vk", singerID: "4558", coSinger: "周杰伦")
        let merged = QQMusicClient.mergePlayReports([entry])
        #expect(merged.first?.audioDurationMS == 269_000)
        #expect(merged.first?.vkey == "vk")
        #expect(merged.first?.singerID == "4558")
        #expect(merged.first?.coSinger == "周杰伦")
    }

    @Test func qqVkeyFilenamesIncludeM4a() {
        let files = QQMusicClient.vkeyFilenames(
            mediaMid: "M1", quality: "standard")
        #expect(files == ["M500M1.mp3", "C400M1.m4a"])
    }
}
