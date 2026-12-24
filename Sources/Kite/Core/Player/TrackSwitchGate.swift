import Foundation

/// Monotonic ticket for track switches (iOS player).
///
/// Every switch — manual next/previous, tapping a song, a roaming
/// advance, an account change — takes a new ticket. Async work
/// started for an earlier ticket (source matching, stream-URL
/// resolution, lyrics, a roaming batch fetch) must check
/// `isCurrent(_:)` before it installs an item or starts playback,
/// so a slow resolve for a song the user already skipped past can
/// never come back and play over the current song. Rapid skips
/// therefore settle on the last tap, not on whichever request
/// happened to finish last.
struct TrackSwitchGate {
    private(set) var generation = 0

    /// Begin a new switch, invalidating every earlier ticket.
    /// Returns the ticket the new switch's async work must present.
    @discardableResult
    mutating func begin() -> Int {
        generation += 1
        return generation
    }

    func isCurrent(_ ticket: Int) -> Bool {
        ticket == generation
    }
}
