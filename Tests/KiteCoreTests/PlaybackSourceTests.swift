import Foundation
import Testing
@testable import KiteCore

@Suite("Beta8: playback source switching + order")
struct PlaybackSourceTests {
    @Test("Persisted order is repaired: dedupe, drop unknown, fill missing")
    func normalizedOrder() {
        #expect(PlaybackSourceID.normalizedOrder([])
                == [.netease, .qqmusic, .qishui, .plugin])
        #expect(PlaybackSourceID.normalizedOrder(
                    ["qqmusic", "netease", "qqmusic", "bogus"])
                == [.qqmusic, .netease, .qishui, .plugin])
    }

    @Test("Beta33: playback order derives from 查看音源 tokens")
    func fromAudioSourceOrder() {
        // pyncmd stands in for NetEase, plugin tokens collapse
        // to one 插件， 酷狗/酷我 skipped, missing appended.
        #expect(PlaybackSourceID.fromAudioSourceOrder(
                    ["builtin:qqmusic", "builtin:qishui",
                     "builtin:pyncmd", "plugin:a", "plugin:b",
                     "builtin:kugouKuwo"])
                == [.qqmusic, .qishui, .netease, .plugin])
        #expect(PlaybackSourceID.fromAudioSourceOrder(
                    ["builtin:pyncmd", "builtin:qishui"])
                == [.netease, .qishui, .qqmusic, .plugin])
        #expect(PlaybackSourceID.fromAudioSourceOrder([])
                == [.netease, .qqmusic, .qishui, .plugin])
    }

    @Test("Manual pin leads the fallback chain until next switch")
    func fallbackChain() {
        let order: [PlaybackSourceID] = [.qqmusic, .netease, .qishui, .plugin]
        #expect(PlaybackSourceID.fallbackChain(manual: nil, order: order)
                == order)
        #expect(PlaybackSourceID.fallbackChain(manual: .qishui, order: order)
                == [.qishui, .qqmusic, .netease, .plugin])
    }

    @Test("Menu puts the source in use first, rest in user order")
    func menuOrder() {
        let order: [PlaybackSourceID] = [.qqmusic, .netease, .qishui, .plugin]
        #expect(PlaybackSourceID.menuOrder(current: .netease, order: order)
                == [.netease, .qqmusic, .qishui, .plugin])
        #expect(PlaybackSourceID.menuOrder(current: nil, order: order)
                == order)
    }

    @Test("Quality tiers and names follow each platform's own naming")
    func qualityTiers() {
        #expect(PlaybackSourceID.netease.qualityTiers
                == [.standard, .higher, .exhigh, .lossless, .hires])
        // QQ音乐's own six tiers; QQ-only tiers never leak to
        // NetEase/plugin/汽水音乐.
        #expect(PlaybackSourceID.qqmusic.qualityTiers
                == [.standard, .nac, .exhigh, .lossless,
                    .zhenpin, .atmos])
        #expect(PlaybackSourceID.qishui.qualityTiers
                == [.standard, .exhigh, .lossless, .hires])
        #expect(PlaybackSourceID.qqmusic.qualityName(.exhigh) == "HQ")
        #expect(PlaybackSourceID.qqmusic.qualityName(.nac) == "NAC")
        #expect(AudioQuality.atmos.neteaseLevel == "hires")
        #expect(AudioQuality.nac.neteaseLevel == "standard")
        // QQ: FLAC is SQ无损.
        #expect(PlaybackSourceID.qqmusic.qualityName(.exhigh)
                != PlaybackSourceID.netease.qualityName(.exhigh)
                || PlaybackSourceID.qqmusic.qualityName(.lossless)
                != PlaybackSourceID.netease.qualityName(.lossless))
        // A stored 较高 has no QQ tier: shows the nearest below.
        #expect(PlaybackSourceID.qqmusic.selectedTier(for: .higher)
                == .standard)
        #expect(PlaybackSourceID.qqmusic.selectedTier(for: .lossless)
                == .lossless)
        #expect(PlaybackSourceID.qqmusic.selectedTier(for: .hires)
                == .zhenpin)
        #expect(PlaybackSourceID.netease.selectedTier(for: .atmos)
                == .hires)
        #expect(PlaybackSourceID.netease.selectedTier(for: .higher)
                == .higher)
    }

    @Test("Matching: title + artist + duration, strict on mismatch")
    func matching() {
        typealias Candidate = PlaybackSourceMatcher.Candidate
        let wanted = Candidate(title: "南屏晚钟", artist: "辉星",
                               durationMS: 204_000)
        #expect(PlaybackSourceMatcher.score(
            wanted: wanted,
            candidate: Candidate(title: "南屏晚钟", artist: "辉星",
                                 durationMS: 205_000)) != nil)
        // Bracketed suffixes and spacing normalize away.
        #expect(PlaybackSourceMatcher.score(
            wanted: wanted,
            candidate: Candidate(title: "南屏晚钟 (Live)", artist: "辉星",
                                 durationMS: 204_000)) != nil)
        // Different artist or far-off duration: no match (grey row).
        #expect(PlaybackSourceMatcher.score(
            wanted: wanted,
            candidate: Candidate(title: "南屏晚钟", artist: "别人",
                                 durationMS: 204_000)) == nil)
        #expect(PlaybackSourceMatcher.score(
            wanted: wanted,
            candidate: Candidate(title: "南屏晚钟", artist: "辉星",
                                 durationMS: 300_000)) == nil)
        #expect(PlaybackSourceMatcher.score(
            wanted: wanted,
            candidate: Candidate(title: "另一首歌", artist: "辉星",
                                 durationMS: 204_000)) == nil)
        // Best of several: exact beats contains.
        let index = PlaybackSourceMatcher.bestIndex(
            wanted: wanted,
            candidates: [
                Candidate(title: "南屏晚钟伴奏", artist: "辉星",
                          durationMS: 204_000),
                Candidate(title: "南屏晚钟", artist: "辉星",
                          durationMS: 204_000),
            ])
        #expect(index == 1)
    }

    @Test("Track's own source from its platform ref")
    func ownSource() {
        let qq = Track(platformRef: PlatformTrackRef(
            platformID: QQMusicClient.platformID, trackID: "m1",
            title: "t", artist: "a"))
        #expect(PlaybackSourceID.of(qq) == .qqmusic)
        let soda = Track(platformRef: PlatformTrackRef(
            platformID: SodaMusicClient.platformID, trackID: "s1",
            title: "t", artist: "a"))
        #expect(PlaybackSourceID.of(soda) == .qishui)
        let plugin = Track(platformRef: PlatformTrackRef(
            platformID: "some-plugin", trackID: "p1",
            title: "t", artist: "a"))
        #expect(PlaybackSourceID.of(plugin) == .plugin)
        let local = Track(localFileName: "a.mp3", name: "t",
                          artist: "a", album: "", durationMS: 1000)
        #expect(PlaybackSourceID.of(local) == nil)
    }

    @Test("matchFirst: empty chain and own source need no search")
    @MainActor
    func matchFirstTrivial() async {
        let qq = Track(platformRef: PlatformTrackRef(
            platformID: QQMusicClient.platformID, trackID: "m1",
            title: "t", artist: "a"))
        #expect(await PlaybackSourceMatcher.matchFirst(
            qq, sources: []) == nil)
        let hit = await PlaybackSourceMatcher.matchFirst(
            qq, sources: [.qqmusic])
        #expect(hit?.source == .qqmusic)
        #expect(hit?.track.id == qq.id)
    }

    @Test("firstMusicPlatform: head of order, plugin skipped")
    func firstMusicPlatform() {
        #expect(PlaybackSourceID.firstMusicPlatform(
            in: [.qqmusic, .netease, .qishui, .plugin]) == .qqmusic)
        #expect(PlaybackSourceID.firstMusicPlatform(
            in: [.plugin, .qishui, .netease, .qqmusic]) == .qishui)
        #expect(PlaybackSourceID.firstMusicPlatform(in: []) == .netease)
    }
}
