import Foundation

/// Routes one play session's start/finish report to the platform the
/// track belongs to, so listening in Kite also counts on that
/// platform's account (play count + listening time): NetEase via its
/// existing weblog scrobble, QQ Music and Soda Music via their
/// clients' best-effort report calls. Local files and plugin-platform
/// tracks have nowhere to report and are skipped.
///
/// The player services own the once-per-session flags
/// (`startScrobbled` / `scrobbled`); this type only decides *where* a
/// report goes and fires it detached. Every platform call is silent
/// on failure — reporting must never disturb playback.
enum PlaybackReporter {
    enum Target: Equatable {
        case netease
        case qq(PlatformTrackRef)
        case soda(PlatformTrackRef)
        case none
    }

    static func target(for track: Track) -> Target {
        if let ref = track.platformRef {
            switch ref.platformID {
            case QQMusicClient.platformID: return .qq(ref)
            case SodaMusicClient.platformID: return .soda(ref)
            default: return .none // plugin platforms: no report API
            }
        }
        // Local files carry a negative synthetic id, no NetEase song.
        if track.isLocal || track.id <= 0 { return .none }
        return .netease
    }

    /// Actual seconds to report: never negative, never past the
    /// track's own duration (a seek to the end must not inflate the
    /// listening time beyond the song).
    static func reportSeconds(progress: TimeInterval,
                              duration: TimeInterval,
                              completed: Bool) -> Int {
        let raw = completed ? duration : progress
        let capped = duration > 0 ? min(raw, duration) : raw
        return max(0, Int(capped))
    }

    static func reportStart(track: Track, neteaseSourceID: Int) {
        switch target(for: track) {
        case .netease:
            let trackID = track.id
            Task.detached {
                await NeteaseAPI.scrobbleStart(trackID: trackID,
                                               sourceID: neteaseSourceID)
            }
        case .qq(let ref):
            Task.detached { await QQMusicClient.reportPlayStart(ref: ref) }
        case .soda(let ref):
            Task.detached { await SodaMusicClient.reportPlayStart(ref: ref) }
        case .none:
            break
        }
    }

    static func reportFinish(track: Track, neteaseSourceID: Int,
                             seconds: Int) {
        guard seconds > 0 else { return }
        switch target(for: track) {
        case .netease:
            let trackID = track.id
            Task.detached {
                await NeteaseAPI.scrobbleFinish(
                    trackID: trackID, sourceID: neteaseSourceID,
                    seconds: seconds)
            }
        case .qq(let ref):
            Task.detached {
                await QQMusicClient.reportPlayFinish(ref: ref,
                                                     seconds: seconds)
            }
        case .soda(let ref):
            Task.detached {
                await SodaMusicClient.reportPlayFinish(ref: ref,
                                                       seconds: seconds)
            }
        case .none:
            break
        }
    }
}
