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
