import Foundation
import os.log

/// Resolves gray tracks from the direct pyncmd source, then built-in search
/// providers when pyncmd cannot serve the original NetEase song ID.
enum UnblockService {
    private static let log = Logger(subsystem: "im.missuo.Kite", category: "audio-source")
    private static let httpClient = AudioSourceClient.shared
    private static let fallbackProviders: [any AudioSourceProvider] = [
        KugouAudioSourceProvider(),
        KuwoAudioSourceProvider(),
    ]

    struct Resolution {
        let source: ResolvedAudioSource?
        let attemptedSources: Set<AudioSourceID>
    }

    static func resolve(
        _ track: Track,
        enabledSources: Set<AudioSourceID>,
        excluding attemptedSources: Set<AudioSourceID>,
        orderedSources: [AudioSourceID] =
            AudioSourceID.priorityOrder
    ) async -> Resolution {
        // Beta9 切歌加速：all sources are asked concurrently and
        // collected in priority order under one budget, instead of
        // serially — a gray track used to wait out pyncmd's full
        // timeout, then 酷狗's, then 酷我's (up to ~30s of silence).
        // `attemptedSources` still only reports the sources up to
        // the winner, so if the winning stream then fails to play,
        // the lower-priority sources remain available for the
        // failure fall-through exactly as before.
        var attempts: [(AudioSourceID, Task<ResolvedAudioSource?, Never>)] = []
        // Beta31: collection order is the user's 查看音源
        // order (locked sources included — they can be
        // reordered, just not switched off).
        for id in orderedSources {
            guard enabledSources.contains(id),
                  !attemptedSources.contains(id) else { continue }
            attempts.append((id, Task {
                do {
                    switch id {
                    case .qqmusic, .qishui:
                        return try await platformFallback(
                            track, source: id)
                    case .pyncmd:
                        return try await pyncmd(track)
                    case .kugou, .kuwo:
                        guard let provider = fallbackProviders
                            .first(where: { $0.id == id })
                        else { return nil }
                        return try await provider.resolve(
                            track: track)
                    }
                } catch {
                    logFailure(source: id, operation: "resolve",
                               error: error)
                    return nil
                }
            }))
        }
        defer { attempts.forEach { $0.1.cancel() } }

        var newlyAttemptedSources = Set<AudioSourceID>()
        let deadline = Date().addingTimeInterval(8)
        for (sourceID, task) in attempts {
            newlyAttemptedSources.insert(sourceID)
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { break }
            if let resolved = await race(task, timeout: remaining) {
                return Resolution(
                    source: resolved,
                    attemptedSources: newlyAttemptedSources
                )
            }
            if Task.isCancelled { break }
        }
        return Resolution(source: nil, attemptedSources: newlyAttemptedSources)
    }

    /// `task`'s value, or nil on timeout. Awaiting `task.value`
    /// ignores waiter cancellation, so this races continuations
    /// instead of a task group (same pattern as
    /// PlaybackSourceMatcher.race).
    private static func race(
        _ task: Task<ResolvedAudioSource?, Never>,
        timeout: TimeInterval
    ) async -> ResolvedAudioSource? {
        await withCheckedContinuation { continuation in
            let box = RaceBox(continuation: continuation)
            Task { box.finish(await task.value) }
            Task {
                try? await Task.sleep(
                    nanoseconds: UInt64(timeout * 1_000_000_000))
                task.cancel()
                box.finish(nil)
            }
        }
    }

    private final class RaceBox: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation:
            CheckedContinuation<ResolvedAudioSource?, Never>?
        init(continuation:
                CheckedContinuation<ResolvedAudioSource?, Never>) {
            self.continuation = continuation
        }
        func finish(_ value: ResolvedAudioSource?) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: value)
        }
    }

    /// Same song on QQ音乐/汽水音乐 via strict playback-source
    /// matching, then that platform's own stream URL.
    private static func platformFallback(
        _ track: Track, source: AudioSourceID
    ) async throws -> ResolvedAudioSource? {
        // Already that platform's track: nothing to fall back to.
        if let ref = track.platformRef,
           (source == .qqmusic
               && ref.platformID == QQMusicClient.platformID)
            || (source == .qishui
               && ref.platformID == SodaMusicClient.platformID) {
            return nil
        }
        let keyword = AudioSourceTrackMatcher.keyword(for: track)
        let result = source == .qqmusic
            ? try await QQMusicClient.searchSongs(keyword: keyword)
            : try await SodaMusicClient.searchSongs(keyword: keyword)
        let wanted = PlaybackSourceMatcher.Candidate(
            title: track.name, artist: track.artistNames,
            durationMS: track.durationMS)
        let candidates = result.tracks.map {
            PlaybackSourceMatcher.Candidate(
                title: $0.title, artist: $0.artist,
                durationMS: $0.durationMS ?? 0)
        }
        guard let index = PlaybackSourceMatcher.bestIndex(
                wanted: wanted, candidates: candidates)
        else { return nil }
        let ref = result.tracks[index]
        let url = source == .qqmusic
            ? try await QQMusicClient.playbackURL(
                ref: ref,
                quality: UserDefaults.standard.string(
                    forKey: SettingsManager.Keys.quality) ?? "standard")
            : try await SodaMusicClient.playbackURL(ref: ref)
        return ResolvedAudioSource(
            id: source, displayName: source.displayName, url: url)
    }

    private static func pyncmd(_ track: Track) async throws -> ResolvedAudioSource {
        // pyncmd keys on the NetEase song id. A platform
        // track's id is a synthetic hash, never a NetEase
        // id — Beta32 gray platform tracks first match the
        // same song on NetEase (strict matcher) and only
        // then ask pyncmd, so it cannot serve a wrong song.
        let neteaseID: Int
        if track.platformRef == nil {
            neteaseID = track.id
        } else if let matched = await PlaybackSourceMatcher
            .match(track, on: .netease),
                  matched.platformRef == nil {
            neteaseID = matched.id
        } else {
            throw AudioSourceProviderError.missingStreamURL
        }
        let urlString = "https://music-api.gdstudio.xyz/api.php?types=url&source=netease&id=\(neteaseID)&br=320"
        let data = try await httpClient.data(
            from: urlString,
            source: .pyncmd,
            operation: "resolve"
        )
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AudioSourceProviderError.invalidResponse
        }
        guard let bitrate = object["br"] as? Int, bitrate > 0 else {
            throw AudioSourceProviderError.missingBitrate
        }
        guard let urlValue = object["url"] as? String else {
            throw AudioSourceProviderError.missingStreamURL
        }
        guard let url = URL(string: urlValue.replacingOccurrences(of: "http://", with: "https://")) else {
            throw AudioSourceProviderError.invalidURL
        }
        return ResolvedAudioSource(id: .pyncmd, displayName: AudioSourceID.pyncmd.displayName, url: url)
    }

    private static func logFailure(source: AudioSourceID, operation: String, error: Error) {
        log.error(
            "source=\(source.rawValue, privacy: .public) operation=\(operation, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
        )
    }
}
