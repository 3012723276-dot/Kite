import Combine
import Foundation

/// Local listening statistics behind the 听歌报告 page: one event per
/// finished/skipped play, persisted as JSON under Application Support,
/// isolated per account scope (same `netease:<uid>` scope as offline
/// downloads; signed-out listening lands in a `guest` bucket). Events are
/// capped so the file cannot grow without bound.
@MainActor
final class ListeningStatsStore: ObservableObject {
    static let shared = ListeningStatsStore()

    struct Event: Codable, Equatable, Identifiable {
        let id: UUID
        let date: Date
        let trackID: Int
        let trackName: String
        let artistNames: String
        let albumName: String
        let artworkURL: String?
        /// Seconds actually listened (progress at skip, duration at end).
        let seconds: Int
        /// Beta9: which platform served the play — `netease`, `qqmusic`,
        /// `qishui`, `plugin` or `local`. Optional so pre-Beta9 JSON
        /// still decodes; `platformKey` infers those from the track id.
        let platform: String?
        /// Platform track reference, kept so report rows can replay
        /// QQ/汽水/plugin tracks. Nil for NetEase and local files.
        let platformRef: PlatformTrackRef?
        let localFileName: String?
        let durationMS: Int?

        init(id: UUID = UUID(), date: Date = Date(), trackID: Int,
             trackName: String, artistNames: String, albumName: String,
             artworkURL: String?, seconds: Int,
             platform: String? = nil, platformRef: PlatformTrackRef? = nil,
             localFileName: String? = nil, durationMS: Int? = nil) {
            self.id = id
            self.date = date
            self.trackID = trackID
            self.trackName = trackName
            self.artistNames = artistNames
            self.albumName = albumName
            self.artworkURL = artworkURL
            self.seconds = seconds
            self.platform = platform
            self.platformRef = platformRef
            self.localFileName = localFileName
            self.durationMS = durationMS
        }

        /// Canonical platform bucket. Legacy events (no platform field)
        /// infer from the id space: positive = NetEase, the local-file
        /// range = local, below `-2^62` = some platform whose identity
        /// was not recorded, bucketed as `plugin` (other).
        var platformKey: String {
            if let platform { return platform }
            if trackID > 0 { return "netease" }
            if trackID >= -(1 << 62) { return "local" }
            return "plugin"
        }

        /// The track rebuilt for tap-to-play in the report, when the
        /// stored metadata is enough to replay it.
        var restoredTrack: Track? {
            if let platformRef { return Track(platformRef: platformRef) }
            if let localFileName {
                return Track(localFileName: localFileName, name: trackName,
                             artist: artistNames, album: albumName,
                             durationMS: durationMS ?? 0)
            }
            guard trackID > 0 else { return nil }
            return Track(restoredID: trackID, name: trackName,
                         artistNames: artistNames, albumName: albumName,
                         artworkURL: artworkURL,
                         durationMS: durationMS ?? 0)
        }
    }

    enum Period: String, CaseIterable, Identifiable {
        case week, month, year, all

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .week: return String(localized: "本周")
            case .month: return String(localized: "本月")
            case .year: return String(localized: "今年")
            case .all: return String(localized: "全部")
            }
        }

        /// Inclusive lower bound for the period, or nil for all time.
        func startDate(now: Date = Date(), calendar: Calendar = .current) -> Date? {
            switch self {
            case .week:
                return calendar.dateInterval(of: .weekOfYear, for: now)?.start
            case .month:
                return calendar.dateInterval(of: .month, for: now)?.start
            case .year:
                return calendar.dateInterval(of: .year, for: now)?.start
            case .all:
                return nil
            }
        }
    }

    struct RankedTrack: Identifiable, Equatable {
        let trackID: Int
        let name: String
        let artistNames: String
        let artworkURL: String?
        let plays: Int
        let seconds: Int
        /// Platform bucket (`netease` / `qqmusic` / `qishui` / …).
        var platform: String = "netease"
        /// Rebuilt track for tap-to-play, when replayable.
        var track: Track? = nil
        var id: Int { trackID }
    }

    /// One platform's slice of the report (Beta9 three-platform
    /// aggregation): the same `Report` shape, filtered to one bucket.
    struct PlatformReport: Identifiable, Equatable {
        let platform: String
        let report: Report
        var id: String { platform }
    }

    /// Display order for platform buckets: the three music platforms
    /// first, then plugin/other and local files.
    nonisolated static let platformOrder = [
        "netease", "qqmusic", "qishui", "plugin", "local",
    ]

    struct RankedArtist: Identifiable, Equatable {
        let name: String
        let plays: Int
        let seconds: Int
        var id: String { name }
    }

    struct Report: Equatable {
        let totalSeconds: Int
        let playCount: Int
        let distinctTracks: Int
        let topTracks: [RankedTrack]
        let topArtists: [RankedArtist]

        static let empty = Report(totalSeconds: 0, playCount: 0,
                                  distinctTracks: 0, topTracks: [], topArtists: [])
    }

    nonisolated static let defaultCapacity = 20_000
    nonisolated static let guestScope = "guest"

    @Published private(set) var events: [Event] = []
    @Published private(set) var scope: String

    private let directory: URL
    private let capacity: Int

    /// - Parameters:
    ///   - directory: storage directory; defaults to
    ///     `KitePaths.applicationSupport/ListeningStats`. Tests inject a
    ///     temporary directory.
    ///   - scope: initial account scope; the shared store follows
    ///     `AccountStore.offlineScope` via `activate(scope:)`.
    init(directory: URL? = nil, scope: String = ListeningStatsStore.guestScope,
         capacity: Int = ListeningStatsStore.defaultCapacity) {
        self.directory = directory
            ?? KitePaths.applicationSupport.appendingPathComponent("ListeningStats", isDirectory: true)
        self.scope = scope
        self.capacity = max(1, capacity)
        self.events = Self.trimmed(Self.load(from: fileURL(for: scope)), capacity: self.capacity)
    }

    /// Switches the active account bucket, reloading its events from disk.
    func activate(scope: String?) {
        let next = scope ?? Self.guestScope
        guard next != self.scope else { return }
        self.scope = next
        events = Self.trimmed(Self.load(from: fileURL(for: next)), capacity: capacity)
    }

    func record(track: Track, seconds: Int, date: Date = Date()) {
        guard seconds > 0 else { return }
        events.append(Event(
            date: date,
            trackID: track.id,
            trackName: track.name,
            artistNames: track.artistNames,
            albumName: track.album.name,
            artworkURL: track.album.picUrl,
            seconds: seconds,
            platform: Self.platformKey(for: track),
            platformRef: track.platformRef,
            localFileName: track.localFileName,
            durationMS: track.durationMS
        ))
        events = Self.trimmed(events, capacity: capacity)
        persist()
    }

    func report(period: Period, now: Date = Date(),
                calendar: Calendar = .current, limit: Int = 10) -> Report {
        Self.aggregate(events: events, period: period, now: now,
                       calendar: calendar, limit: limit)
    }

    func platformReports(period: Period, now: Date = Date(),
                         calendar: Calendar = .current,
                         limit: Int = 50) -> [PlatformReport] {
        Self.aggregateByPlatform(events: events, period: period, now: now,
                                 calendar: calendar, limit: limit)
    }

    /// Platform bucket for a track about to be recorded.
    nonisolated static func platformKey(for track: Track) -> String {
        if track.isLocal { return "local" }
        guard let ref = track.platformRef else { return "netease" }
        switch ref.platformID {
        case "qqmusic": return "qqmusic"
        case "qishui": return "qishui"
        default: return "plugin"
        }
    }

    // MARK: - Pure aggregation (unit-tested)

    nonisolated static func aggregate(events: [Event], period: Period,
                                      now: Date = Date(),
                                      calendar: Calendar = .current,
                                      limit: Int = 10) -> Report {
        let start = period.startDate(now: now, calendar: calendar)
        let filtered = events.filter { event in
            guard let start else { return true }
            return event.date >= start && event.date <= now
        }
        guard !filtered.isEmpty else { return .empty }

        var trackPlays: [Int: Int] = [:]
        var trackSeconds: [Int: Int] = [:]
        var trackLatest: [Int: Event] = [:]
        var artistPlays: [String: Int] = [:]
        var artistSeconds: [String: Int] = [:]
        for event in filtered {
            trackPlays[event.trackID, default: 0] += 1
            trackSeconds[event.trackID, default: 0] += event.seconds
            if let existing = trackLatest[event.trackID] {
                if event.date > existing.date { trackLatest[event.trackID] = event }
            } else {
                trackLatest[event.trackID] = event
            }
            // Split "A / B" credits so collaborations count for each artist.
            for artist in event.artistNames.components(separatedBy: " / ") where !artist.isEmpty {
                artistPlays[artist, default: 0] += 1
                artistSeconds[artist, default: 0] += event.seconds
            }
        }

        let topTracks = trackLatest.values
            .map { event in
                RankedTrack(trackID: event.trackID, name: event.trackName,
                            artistNames: event.artistNames,
                            artworkURL: event.artworkURL,
                            plays: trackPlays[event.trackID] ?? 0,
                            seconds: trackSeconds[event.trackID] ?? 0,
                            platform: event.platformKey,
                            track: event.restoredTrack)
            }
            .sorted { ($0.plays, $0.seconds) > ($1.plays, $1.seconds) }
            .prefix(max(0, limit))
        let topArtists = artistPlays
            .map { name, plays in
                RankedArtist(name: name, plays: plays,
                             seconds: artistSeconds[name] ?? 0)
            }
            .sorted { ($0.plays, $0.seconds) > ($1.plays, $1.seconds) }
            .prefix(max(0, limit))

        return Report(
            totalSeconds: filtered.reduce(0) { $0 + $1.seconds },
            playCount: filtered.count,
            distinctTracks: trackPlays.count,
            topTracks: Array(topTracks),
            topArtists: Array(topArtists)
        )
    }

    /// Per-platform reports in canonical order. Buckets with no plays
    /// in the period are omitted; the caller decides how to present
    /// signed-out / empty platforms.
    nonisolated static func aggregateByPlatform(
        events: [Event], period: Period, now: Date = Date(),
        calendar: Calendar = .current, limit: Int = 50
    ) -> [PlatformReport] {
        let grouped = Dictionary(grouping: events, by: \.platformKey)
        return platformOrder.compactMap { platform in
            guard let bucket = grouped[platform], !bucket.isEmpty else {
                return nil
            }
            let report = aggregate(events: bucket, period: period,
                                   now: now, calendar: calendar,
                                   limit: limit)
            guard report.playCount > 0 else { return nil }
            return PlatformReport(platform: platform, report: report)
        }
    }

    nonisolated static func trimmed(_ events: [Event], capacity: Int) -> [Event] {
        guard capacity > 0 else { return [] }
        guard events.count > capacity else { return events }
        return Array(events.suffix(capacity))
    }

    /// Scope strings contain `:` (`netease:<uid>`); map anything outside a
    /// conservative filename alphabet to `_` so scopes stay isolated files.
    nonisolated static func fileName(forScope scope: String) -> String {
        let safe = scope.map { character -> Character in
            character.isLetter || character.isNumber || character == "-" || character == "_"
                ? character : "_"
        }
        return "listening-stats-\(String(safe)).json"
    }

    private func fileURL(for scope: String) -> URL {
        directory.appendingPathComponent(Self.fileName(forScope: scope))
    }

    private static func load(from fileURL: URL) -> [Event] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Event].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(events)
            try data.write(to: fileURL(for: scope), options: .atomic)
        } catch {
            // Statistics must never break playback; a failed write keeps
            // this session's events in memory only.
        }
    }
}
