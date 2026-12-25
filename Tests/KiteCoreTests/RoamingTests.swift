import Foundation
import Testing
@testable import KiteCore

@Suite("Beta10: roaming source/mode state")
struct RoamingTests {
    @Test func defaultsAreNeteaseDefaultMode() {
        let prefs = RoamingPreferences()
        #expect(prefs.source == .netease)
        #expect(prefs.neteaseMode == .default)
        #expect(prefs.sodaMode == .default)
        #expect(prefs.currentModeTitleKey == "默认模式")
    }

    @Test func toggleSourceOnlySwitchesBetweenTheTwoSources() {
        var prefs = RoamingPreferences()
        prefs.toggleSource()
        #expect(prefs.source == .soda)
        prefs.toggleSource()
        #expect(prefs.source == .netease)
        #expect(RoamingSource.allCases.count == 2)
    }

    @Test func modesAreRememberedPerPlatform() {
        var prefs = RoamingPreferences()
        prefs.setNeteaseMode(.explore)
        prefs.setSodaMode(.fresh)
        #expect(prefs.currentModeTitleKey == "探索模式")
        prefs.toggleSource()
        #expect(prefs.currentModeTitleKey == "新鲜模式")
        // Changing Soda's mode must not disturb NetEase's.
        prefs.setSodaMode(.familiar)
        prefs.toggleSource()
        #expect(prefs.neteaseMode == .explore)
        #expect(prefs.sodaMode == .familiar)
    }

    @Test func modeRawValuesMatchPlatformParameters() {
        #expect(NeteaseRoamingMode.default.rawValue == "DEFAULT")
        #expect(NeteaseRoamingMode.familiar.rawValue == "FAMILIAR")
        #expect(NeteaseRoamingMode.explore.rawValue == "EXPLORE")
        #expect(SodaRoamingMode.default.rawValue == "default")
        #expect(SodaRoamingMode.familiar.rawValue == "familiar")
        #expect(SodaRoamingMode.fresh.rawValue == "fresh")
        #expect(NeteaseRoamingMode.explore.titleKey == "探索模式")
        #expect(SodaRoamingMode.fresh.titleKey == "新鲜模式")
    }

    @Test func persistenceRoundTripsAndIgnoresGarbage() {
        let suite = "roaming-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var prefs = RoamingPreferences()
        prefs.toggleSource()
        prefs.setNeteaseMode(.familiar)
        prefs.setSodaMode(.fresh)
        prefs.save(to: defaults)
        #expect(RoamingPreferences.load(from: defaults) == prefs)

        defaults.set("qqmusic", forKey: RoamingPreferences.sourceKey)
        defaults.set("SCENE", forKey: RoamingPreferences.neteaseModeKey)
        let loaded = RoamingPreferences.load(from: defaults)
        #expect(loaded.source == .netease)
        #expect(loaded.neteaseMode == .default)
        #expect(loaded.sodaMode == .fresh)
    }

    @Test func sodaSceneModesCarryLunaSceneIDs() {
        // Every scene the user asked for, with the scene_mode_id
        // Luna's pc/feed/mode returns (verified live 2026-12-25).
        let expected: [(SodaRoamingMode, Int, String)] = [
            (.dj, 7, "DJ模式"), (.emo, 4, "深夜 EMO"),
            (.car, 33, "驾车"), (.douyinRoam, 9, "抖音漫游"),
            (.chill, 3, "Chill 放松"), (.bedtime, 8, "助眠模式"),
            (.nostalgic, 16, "怀旧老歌"), (.breakup, 13, "失恋必听"),
            (.game, 37, "打游戏"), (.happy, 5, "快乐时光"),
            (.bath, 41, "洗澡"), (.commute, 1, "通勤必听"),
            (.sport, 2, "动感健身"), (.electronic, 11, "电音"),
            (.lucky, 45, "好运"), (.library, 48, "图书馆"),
            (.cantonese, 10, "粤语"), (.lyingFlat, 44, "躺平"),
        ]
        #expect(SodaRoamingMode.sceneModes.count == expected.count)
        #expect(SodaRoamingMode.preferenceModes
                == [.default, .familiar, .fresh])
        for (mode, sceneID, title) in expected {
            #expect(mode.sceneModeID == sceneID)
            #expect(mode.titleKey == title)
            #expect(mode.isScene)
            // Raw value round-trips through persistence.
            #expect(SodaRoamingMode(rawValue: mode.rawValue) == mode)
        }
        #expect(SodaRoamingMode.default.sceneModeID == nil)
    }

    @Test func sodaFeedBodySendsPreferenceOrScene() throws {
        let scene = SodaMusicClient.roamingFeedBody(
            mode: .dj, totalCount: 3, modeCount: 2,
            currentModeCount: 2, isFirstRequest: false,
            queuedTrackIDs: ["111"], now: 1_700_000_000)
        let preference = try #require(
            scene["feed_preference"] as? [String: Any])
        #expect(preference["scene_mode_id"] as? Int == 7)
        #expect(preference["scene_mode_select_time"] as? Int
                == 1_700_000_000)
        #expect(preference["preference_mode"] == nil)
        #expect(scene["is_first_request"] as? Bool == false)
        let played = try #require(
            scene["played_media"] as? [[String: Any]])
        #expect(played.first?["media_id"] as? String == "111")
        #expect(played.first?["played_mills"] as? Int == -1)

        let familiar = SodaMusicClient.roamingFeedBody(
            mode: .familiar, totalCount: 1, modeCount: 1,
            currentModeCount: 1, isFirstRequest: true,
            queuedTrackIDs: [], now: 1_700_000_000)
        let familiarPreference = try #require(
            familiar["feed_preference"] as? [String: Any])
        #expect(familiarPreference["preference_mode"] as? String
                == "familiar")
        #expect(familiarPreference["scene_mode_id"] == nil)
    }

    @Test func sodaRoamingParserReadsPCAndCarFeedShapes() {
        // PC feed/song-tab: entity.track_wrapper.track.
        let pc = """
        {"has_more":true,"items":[{"id":"7634","type":"track",
          "entity":{"track_wrapper":{"track":{"id":"7634",
            "name":"雨过后的风景","duration":243133,
            "artists":[{"name":"Dizzy Dizzo"}],
            "album":{"name":"雨过后的风景",
              "url_cover":{"uri":"tos-cn-v/x",
                "urls":["https://p3-luna.douyinpic.com/img/"],
                "template_prefix":"tplv-b829550vbb"}}}}}}]}
        """
        let pcTracks = SodaMusicClient.parseRoaming(Data(pc.utf8))
        #expect(pcTracks?.count == 1)
        #expect(pcTracks?.first?.platformRef?.trackID == "7634")
        #expect(pcTracks?.first?.name == "雨过后的风景")

        // Car feed/song-tab: entity.media.track_entity.
        let car = """
        {"data":{"has_more":true,"items":[{"type":"track",
          "entity":{"media":{"media_id":"6738","media_type":"track",
            "track_entity":{
              "base_info":{"id":"6738","name":"我好想你",
                "duration_ms":326949},
              "related_info":{
                "artist_links":[{"name":"苏打绿"}],
                "album_link":{"name":"秋：故事"}},
              "display_info":{"cover_url":{"uri":"tos-cn-v/y",
                "urls":["https://p3-luna.douyinpic.com/img/"],
                "template_prefix":"tplv-b829550vbb"}}}}}}]}}
        """
        let carTracks = SodaMusicClient.parseRoaming(Data(car.utf8))
        #expect(carTracks?.count == 1)
        #expect(carTracks?.first?.platformRef?.trackID == "6738")
        #expect(carTracks?.first?.artistNames == "苏打绿")
        #expect(carTracks?.first?.platformRef?.coverURL?
            .contains("tos-cn-v/y") == true)

        // The pc/feed/mode catalog is not songs.
        let catalog = """
        {"status_code":0,"feed_mode_block":[{"title":"场景音乐",
          "feed_mode":[{"type":"scene_mode","text":"DJ模式",
            "entity":{"feed_scene_mode":{"scene_mode_id":7,
              "sub_queue_type":"scene_mode_dj"}}}]}]}
        """
        #expect(SodaMusicClient.parseRoaming(Data(catalog.utf8))
                == nil)
    }

    @Test func sodaPlayableURLReadsGetPlayInfoMainPlayUrl() {
        // Live GetPlayInfo shape: PlayInfoList with MainPlayUrl
        // per bitrate; highest unencrypted wins.
        let json = """
        {"Result":{"Data":{"PlayInfoList":[
          {"Bitrate":65489,"Format":"m4a","EncryptionMethod":"",
           "MainPlayUrl":"https://v.example.com/low"},
          {"Bitrate":324216,"Format":"m4a","EncryptionMethod":"",
           "MainPlayUrl":"https://v.example.com/high"},
          {"Bitrate":758663,"Format":"flac",
           "EncryptionMethod":"cenc",
           "MainPlayUrl":"https://v.example.com/encrypted"}
        ]}}}
        """
        #expect(SodaMusicClient.parsePlayableURL(Data(json.utf8))?
            .absoluteString == "https://v.example.com/high")
    }

    @Test func sodaRoamingParserExtractsPlatformTracks() {
        let json = """
        {"data":{"items":[
          {"entity":{"track":{"id":"7291","name":"Song A",
            "artists":[{"name":"Artist A"}],
            "album":{"name":"Album A"},"duration":201000}}},
          {"id":"7292","name":"Song B","artist_name":"Artist B"}
        ]}}
        """
        let tracks = SodaMusicClient.parseRoaming(Data(json.utf8))
        #expect(tracks?.count == 2)
        #expect(tracks?.first?.platformRef?.platformID == "qishui")
        #expect(tracks?.first?.platformRef?.trackID == "7291")
        #expect(tracks?.first?.name == "Song A")
        #expect(SodaMusicClient.parseRoaming(Data("{}".utf8)) == nil)
        #expect(SodaMusicClient.parseRoaming(Data("nope".utf8)) == nil)
    }
}
