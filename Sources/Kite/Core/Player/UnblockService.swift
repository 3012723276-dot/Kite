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
        excluding attemptedSources: Set<AudioSourceID>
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
        if enabledSources.contains(.pyncmd), !attemptedSources.contains(.pyncmd) {
            attempts.append((.pyncmd, Task {
                do {
                    return try await pyncmd(track)
                } catch {
                    logFailure(source: .pyncmd, operation: "resolve", error: error)
                    return nil
                }
            }))
        }
        for provider in fallbackProviders where enabledSources.contains(provider.id)
            && !attemptedSources.contains(provider.id) {
            attempts.append((provider.id, Task {
                do {
                    return try await provider.resolve(track: track)
                } catch {
                    logFailure(source: provider.id, operation: "resolve", error: error)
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

    private static func pyncmd(_ track: Track) async throws -> ResolvedAudioSource {
        let urlString = "https://music-api.gdstudio.xyz/api.php?types=url&source=netease&id=\(track.id)&br=320"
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
