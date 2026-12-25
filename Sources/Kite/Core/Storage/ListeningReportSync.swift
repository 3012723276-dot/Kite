import Foundation

/// Beta9: three-platform listening report aggregation.
///
/// Two data sources per platform, never mixed silently:
/// - **Synced** account data pulled from the platform itself
///   (NetEase 听歌排行 via `/v1/play/record`, QQ/汽水 recent plays
///   with explicit play counts when their endpoints answer). Synced
///   rows carry play counts but no listened seconds, so duration is
///   estimated as plays × track length and labelled as such.
/// - **Local** statistics recorded by Kite itself
///   (`ListeningStatsStore`, split by platform since Beta9).
///
/// Beta17: Soda Music with synced data also adds local
/// statistics on top. NetEase does NOT: Kite playback verifiably
/// increments NetEase play count/duration, so adding local would
/// double-count. Beta21: QQ Music likewise stands alone when
/// synced (user: 能平台同步就不用加本机统计了) — Pinely QQ plays
/// report back to QQ, so synced already covers them. The 汽水
/// row is labelled 平台同步 + 本机统计 and the detail
/// page shows both parts, because the sum can double-count local
/// plays that did sync — there is no per-play timestamp in the
/// synced aggregate to deduplicate against, so the overlap is
/// disclosed instead of silently guessed away. Platforms without
/// sync show local statistics only.
///
/// The combine/total logic is pure and unit-tested; fetching is
/// best-effort and failure simply leaves that platform on local data.
struct PlatformListening: Identifiable, Equatable {
    enum Source: Equatable {
        case synced
        case local
        /// Synced account data plus Kite's on-device statistics.
        case syncedPlusLocal
    }

    /// `netease` / `qqmusic` / `qishui` / `plugin` / `local`.
    let platform: String
    /// Displayed report: synced + local when both exist.
    let report: ListeningStatsStore.Report
    let source: Source
    let isSignedIn: Bool
    /// Breakdown behind `report`, for the detail page. Nil when that
    /// source contributed nothing.
    var syncedReport: ListeningStatsStore.Report? = nil
    var localReport: ListeningStatsStore.Report? = nil

    var id: String { platform }

    var displayName: String {
        switch platform {
        case "netease": return String(localized: "网易云音乐")
        case "qqmusic": return String(localized: "QQ音乐")
        case "qishui": return String(localized: "汽水音乐")
        case "plugin": return String(localized: "插件")
        default: return String(localized: "本地音乐")
        }
    }
}

enum ListeningReportSync {
    /// The three music platforms always get a row (signed-out rows
    /// offer sign-in); plugin/local buckets appear only when they
    /// actually have plays in the period.
    nonisolated static func combine(
        local: [ListeningStatsStore.PlatformReport],
        synced: [String: ListeningStatsStore.Report],
        signedIn: Set<String>
    ) -> [PlatformListening] {
        let localByPlatform = Dictionary(
            uniqueKeysWithValues: local.map { ($0.platform, $0.report) })
        return ListeningStatsStore.platformOrder.compactMap { platform in
            let isMainPlatform = ["netease", "qqmusic", "qishui"]
                .contains(platform)
            let syncedReport = synced[platform].flatMap {
                $0.playCount > 0 ? $0 : nil
            }
            let localReport = localByPlatform[platform].flatMap {
                $0.playCount > 0 ? $0 : nil
            }
            // NetEase/QQ synced data already includes Pinely
            // playback, so it stands alone; only 汽水 adds local.
            if platform == "qishui",
               let syncedReport, let localReport {
                return PlatformListening(
                    platform: platform,
                    report: merge(synced: syncedReport,
                                  local: localReport),
                    source: .syncedPlusLocal,
                    isSignedIn: signedIn.contains(platform),
                    syncedReport: syncedReport,
                    localReport: localReport)
            }
            if let syncedReport {
                return PlatformListening(
                    platform: platform, report: syncedReport,
                    source: .synced,
                    isSignedIn: signedIn.contains(platform),
                    syncedReport: syncedReport)
            }
            if let localReport {
                return PlatformListening(
                    platform: platform, report: localReport,
                    source: .local,
                    isSignedIn: signedIn.contains(platform),
                    localReport: localReport)
            }
            guard isMainPlatform else { return nil }
            return PlatformListening(
                platform: platform, report: .empty, source: .local,
                isSignedIn: signedIn.contains(platform))
        }
    }

    /// Synced + local for one platform: play counts and seconds add,
    /// ranked tracks/artists merge by identity with summed plays.
    /// Distinct tracks subtract the overlap visible in the ranked
    /// lists; overlap beyond those lists cannot be known from the
    /// synced aggregate, which the UI discloses.
    nonisolated static func merge(
        synced: ListeningStatsStore.Report,
        local: ListeningStatsStore.Report, limit: Int = 50
    ) -> ListeningStatsStore.Report {
        let combined = total([
            PlatformListening(platform: "", report: synced,
                              source: .synced, isSignedIn: true),
            PlatformListening(platform: "", report: local,
                              source: .local, isSignedIn: true),
        ], limit: limit)
        let syncedIDs = Set(synced.topTracks.map(\.trackID))
        let overlap = local.topTracks.filter {
            syncedIDs.contains($0.trackID)
        }.count
        return ListeningStatsStore.Report(
            totalSeconds: combined.totalSeconds,
            playCount: combined.playCount,
            distinctTracks: max(combined.topTracks.count,
                                synced.distinctTracks
                                    + local.distinctTracks - overlap),
            topTracks: combined.topTracks,
            topArtists: combined.topArtists)
    }

    /// Grand total across the displayed platforms, so the headline
    /// card always adds up with the per-platform rows under it.
    nonisolated static func total(
        _ platforms: [PlatformListening], limit: Int = 10
    ) -> ListeningStatsStore.Report {
        var trackPlays: [Int: Int] = [:]
        var trackSeconds: [Int: Int] = [:]
        var trackSample: [Int: ListeningStatsStore.RankedTrack] = [:]
        var artistPlays: [String: Int] = [:]
        var artistSeconds: [String: Int] = [:]
        for platform in platforms {
            for track in platform.report.topTracks {
                trackPlays[track.trackID, default: 0] += track.plays
                trackSeconds[track.trackID, default: 0] += track.seconds
                if trackSample[track.trackID] == nil {
                    trackSample[track.trackID] = track
                }
            }
            for artist in platform.report.topArtists {
                artistPlays[artist.name, default: 0] += artist.plays
                artistSeconds[artist.name, default: 0] += artist.seconds
            }
        }
        let topTracks = trackSample.values
            .map { sample in
                ListeningStatsStore.RankedTrack(
                    trackID: sample.trackID, name: sample.name,
                    artistNames: sample.artistNames,
                    artworkURL: sample.artworkURL,
                    plays: trackPlays[sample.trackID] ?? 0,
                    seconds: trackSeconds[sample.trackID] ?? 0,
                    platform: sample.platform, track: sample.track)
            }
            .sorted { ($0.plays, $0.seconds) > ($1.plays, $1.seconds) }
            .prefix(max(0, limit))
        let topArtists = artistPlays
            .map { name, plays in
                ListeningStatsStore.RankedArtist(
                    name: name, plays: plays,
                    seconds: artistSeconds[name] ?? 0)
            }
            .sorted { ($0.plays, $0.seconds) > ($1.plays, $1.seconds) }
            .prefix(max(0, limit))
        return ListeningStatsStore.Report(
            totalSeconds: platforms.reduce(0) { $0 + $1.report.totalSeconds },
            playCount: platforms.reduce(0) { $0 + $1.report.playCount },
            distinctTracks: platforms.reduce(0) {
                $0 + $1.report.distinctTracks
            },
            topTracks: Array(topTracks),
            topArtists: Array(topArtists))
    }

    /// Builds a `Report` from synced (track, play count) rows.
    /// Seconds are an estimate — plays × track length — because no
    /// platform reports actual listened time per song.
    nonisolated static func syncedReport(
        rows: [(track: Track, plays: Int)], platform: String,
        limit: Int = 50
    ) -> ListeningStatsStore.Report {
        let usable = rows.filter { $0.plays > 0 }
        guard !usable.isEmpty else { return .empty }
        var artistPlays: [String: Int] = [:]
        var artistSeconds: [String: Int] = [:]
        var ranked: [ListeningStatsStore.RankedTrack] = []
        for row in usable {
            let seconds = row.plays * row.track.durationMS / 1000
            ranked.append(ListeningStatsStore.RankedTrack(
                trackID: row.track.id, name: row.track.name,
                artistNames: row.track.artistNames,
                artworkURL: row.track.album.picUrl,
                plays: row.plays, seconds: seconds,
                platform: platform, track: row.track))
            for artist in row.track.artistNames
                .components(separatedBy: " / ") where !artist.isEmpty {
                artistPlays[artist, default: 0] += row.plays
                artistSeconds[artist, default: 0] += seconds
            }
        }
        ranked.sort { ($0.plays, $0.seconds) > ($1.plays, $1.seconds) }
        let topArtists = artistPlays
            .map { name, plays in
                ListeningStatsStore.RankedArtist(
                    name: name, plays: plays,
                    seconds: artistSeconds[name] ?? 0)
            }
            .sorted { ($0.plays, $0.seconds) > ($1.plays, $1.seconds) }
            .prefix(max(0, limit))
        return ListeningStatsStore.Report(
            totalSeconds: ranked.reduce(0) { $0 + $1.seconds },
            playCount: usable.reduce(0) { $0 + $1.plays },
            distinctTracks: usable.count,
            topTracks: Array(ranked.prefix(max(0, limit))),
            topArtists: Array(topArtists))
    }

    /// Pulls synced listening data for every signed-in platform,
    /// concurrently. Period coverage is per platform and never
    /// faked: NetEase exposes week / all-time only, Soda's recent
    /// list has no counts at all (sync only if a payload ever
    /// carries them, week/all), QQ's ListenReport rank covers
    /// week/month/year and its recent window covers all. A period
    /// a platform cannot answer stays on local statistics.
    static func fetchSynced(
        period: ListeningStatsStore.Period, neteaseUID: Int?,
        qqSignedIn: Bool, qishuiSignedIn: Bool
    ) async -> [String: ListeningStatsStore.Report] {
        return await withTaskGroup(
            of: (String, ListeningStatsStore.Report)?.self
        ) { group in
            if let neteaseUID, period == .week || period == .all {
                group.addTask {
                    guard let records = try? await NeteaseAPI.playRecords(
                        uid: neteaseUID, week: period == .week),
                          !records.isEmpty else { return nil }
                    return ("netease", syncedReport(
                        rows: records.map { ($0.song, $0.playCount) },
                        platform: "netease"))
                }
            }
            if qqSignedIn {
                group.addTask {
                    // Upload any local QQ plays still in the
                    // outbox first, so the synced counts below
                    // already include them.
                    await QQMusicClient.flushPlayReportOutbox()
                    guard let rows = try? await QQMusicClient
                        .recentPlayCounts(period: period),
                          !rows.isEmpty else {
                        return nil
                    }
                    return ("qqmusic", syncedReport(
                        rows: rows.map { (Track(platformRef: $0.ref),
                                          $0.plays) },
                        platform: "qqmusic"))
                }
            }
            if qishuiSignedIn, period == .week || period == .all {
                group.addTask {
                    guard let rows = try? await SodaMusicClient
                        .recentPlayCounts(), !rows.isEmpty else {
                        return nil
                    }
                    return ("qishui", syncedReport(
                        rows: rows.map { (Track(platformRef: $0.ref),
                                          $0.plays) },
                        platform: "qishui"))
                }
            }
            var result: [String: ListeningStatsStore.Report] = [:]
            for await entry in group {
                if let entry, entry.1.playCount > 0 {
                    result[entry.0] = entry.1
                }
            }
            return result
        }
    }
}
