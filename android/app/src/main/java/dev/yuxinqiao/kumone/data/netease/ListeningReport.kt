package dev.yuxinqiao.kumone.data.netease

import android.content.Context
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.Track
import java.io.File
import java.util.Calendar
import org.json.JSONArray
import org.json.JSONObject

/**
 * Three-platform listening report （听歌报告）, ported from iOS
 * `ListeningReportSync.swift` + `ListeningStatsStore.swift` shapes.
 *
 * 口径 (never mixed silently):
 * - 网易云 / QQ: platform-synced data only when sync answers — Pinely plays
 *   already report back to those platforms, so adding local stats would
 *   double-count. No sync -> local statistics only, labelled 本机统计.
 * - 汽水： synced + local added together, labelled 平台同步 + 本机统计 with
 *   both parts kept for the detail page (overlap disclosed, not guessed).
 * - Synced rows carry play counts but no listened seconds; duration is
 *   estimated as plays × track length and must be labelled as such in UI.
 */

enum class ListeningPeriod(val title: String) {
    WEEK("本周"), MONTH("本月"), YEAR("今年"), ALL("全部"),
}

data class RankedTrack(
    val track: Track,
    val plays: Int,
    val seconds: Int,
) {
    val platform: MusicPlatform get() = track.platform
}

data class RankedArtist(
    val name: String,
    val plays: Int,
    val seconds: Int,
)

data class ListeningReport(
    val totalSeconds: Int = 0,
    val playCount: Int = 0,
    val distinctTracks: Int = 0,
    val topTracks: List<RankedTrack> = emptyList(),
    val topArtists: List<RankedArtist> = emptyList(),
) {
    companion object {
        val EMPTY = ListeningReport()
    }
}

enum class ListeningSource(val label: String) {
    SYNCED("平台同步"),
    LOCAL("本机统计"),
    SYNCED_PLUS_LOCAL("平台同步 + 本机统计"),
}

/** One platform row of the report page. */
data class PlatformListening(
    val platform: MusicPlatform,
    /** Displayed report (synced+local merged for 汽水）. */
    val report: ListeningReport,
    val source: ListeningSource,
    val isSignedIn: Boolean,
    /** Breakdown behind [report] for the detail page; null when absent. */
    val syncedReport: ListeningReport? = null,
    val localReport: ListeningReport? = null,
) {
    val displayName: String get() = platform.displayName
}

/** One locally recorded play event (this device only). */
data class LocalPlayEvent(
    val track: Track,
    val playedAtMs: Long,
    val listenedSeconds: Int,
)

/**
 * On-device play statistics, split by platform, capped at 20,000 events
 * (iOS ListeningStatsStore capacity). Stored as JSON in filesDir; the
 * coordinator records an event when a track finishes (or is skipped after
 * meaningful listening) — this store only aggregates.
 */
class LocalListeningStatsStore(context: Context) {
    private val file = File(
        File(context.applicationContext.filesDir, "listening").apply { mkdirs() },
        "events.json",
    )
    private val lock = Any()
    private var events: MutableList<LocalPlayEvent> = load().toMutableList()

    fun record(track: Track, listenedSeconds: Int, playedAtMs: Long = System.currentTimeMillis()) {
        if (listenedSeconds <= 0) return
        synchronized(lock) {
            events.add(LocalPlayEvent(track, playedAtMs, listenedSeconds))
            if (events.size > CAPACITY) {
                events = events.takeLast(CAPACITY).toMutableList()
            }
            persist()
        }
    }

    fun events(): List<LocalPlayEvent> = synchronized(lock) { events.toList() }

    /** 本机统计备份 export (iOS 导出本机统计备份): JSON envelope around
     *  the same event shape the store persists. */
    fun exportBackup(): ByteArray {
        val array = JSONArray()
        events().forEach { event ->
            array.put(
                JSONObject()
                    .put("track", TrackJson.encode(event.track))
                    .put("playedAtMs", event.playedAtMs)
                    .put("listenedSeconds", event.listenedSeconds),
            )
        }
        return JSONObject()
            .put("kind", BACKUP_KIND)
            .put("version", 1)
            .put("events", array)
            .toString()
            .toByteArray(Charsets.UTF_8)
    }

    /**
     * Merges a backup produced by [exportBackup]. Events already known
     * (same track, timestamp and listened seconds) are skipped, so
     * importing the same file twice never double-counts (iOS footer
     * promise). Returns how many events were added.
     */
    fun importBackup(bytes: ByteArray): Int {
        val root = runCatching {
            JSONObject(String(bytes, Charsets.UTF_8))
        }.getOrNull() ?: throw IllegalStateException(
            "这不是 Pinely 本机听歌统计备份文件",
        )
        if (root.optString("kind") != BACKUP_KIND) {
            throw IllegalStateException("这不是 Pinely 本机听歌统计备份文件")
        }
        val array = root.optJSONArray("events")
            ?: throw IllegalStateException("备份文件里没有听歌记录")
        val incoming = buildList {
            for (i in 0 until array.length()) {
                val obj = array.optJSONObject(i) ?: continue
                val track = obj.optJSONObject("track")
                    ?.let { TrackJson.decode(it) } ?: continue
                val seconds = obj.optInt("listenedSeconds")
                if (seconds <= 0) continue
                add(
                    LocalPlayEvent(
                        track = track,
                        playedAtMs = obj.optLong("playedAtMs"),
                        listenedSeconds = seconds,
                    ),
                )
            }
        }
        if (incoming.isEmpty()) {
            throw IllegalStateException("备份文件里没有听歌记录")
        }
        synchronized(lock) {
            fun keyOf(event: LocalPlayEvent) =
                "${event.track.key}|${event.playedAtMs}|" +
                    event.listenedSeconds
            val known = events.map { keyOf(it) }.toMutableSet()
            var added = 0
            for (event in incoming) {
                if (known.add(keyOf(event))) {
                    events.add(event)
                    added++
                }
            }
            events.sortBy { it.playedAtMs }
            if (events.size > CAPACITY) {
                events = events.takeLast(CAPACITY).toMutableList()
            }
            persist()
            return added
        }
    }

    /** Per-platform local reports for [period]; platforms with no plays in
     *  the period are omitted. */
    fun platformReports(
        period: ListeningPeriod,
        nowMs: Long = System.currentTimeMillis(),
    ): Map<MusicPlatform, ListeningReport> {
        val fromMs = periodStartMs(period, nowMs)
        return events()
            .filter { it.playedAtMs >= fromMs }
            .groupBy { it.track.platform }
            .mapValues { (_, platformEvents) -> aggregate(platformEvents) }
            .filterValues { it.playCount > 0 }
    }

    private fun aggregate(platformEvents: List<LocalPlayEvent>): ListeningReport {
        val byTrack = platformEvents.groupBy { it.track.key }
        val ranked = byTrack.values.map { trackEvents ->
            RankedTrack(
                track = trackEvents.first().track,
                plays = trackEvents.size,
                seconds = trackEvents.sumOf { it.listenedSeconds },
            )
        }.sortedWith(
            compareByDescending<RankedTrack> { it.plays }
                .thenByDescending { it.seconds },
        )
        val artistPlays = mutableMapOf<String, Int>()
        val artistSeconds = mutableMapOf<String, Int>()
        platformEvents.forEach { event ->
            event.track.artists.split(" / ").filter { it.isNotBlank() }.forEach { artist ->
                artistPlays[artist] = (artistPlays[artist] ?: 0) + 1
                artistSeconds[artist] =
                    (artistSeconds[artist] ?: 0) + event.listenedSeconds
            }
        }
        return ListeningReport(
            totalSeconds = platformEvents.sumOf { it.listenedSeconds },
            playCount = platformEvents.size,
            distinctTracks = byTrack.size,
            topTracks = ranked.take(REPORT_LIMIT),
            topArtists = artistPlays.map { (name, plays) ->
                RankedArtist(name, plays, artistSeconds[name] ?: 0)
            }.sortedWith(
                compareByDescending<RankedArtist> { it.plays }
                    .thenByDescending { it.seconds },
            ).take(REPORT_LIMIT),
        )
    }

    private fun load(): List<LocalPlayEvent> = runCatching {
        if (!file.exists()) return emptyList()
        val array = JSONArray(file.readText(Charsets.UTF_8))
        buildList {
            for (i in 0 until array.length()) {
                val obj = array.optJSONObject(i) ?: continue
                val track = obj.optJSONObject("track")
                    ?.let { TrackJson.decode(it) } ?: continue
                add(
                    LocalPlayEvent(
                        track = track,
                        playedAtMs = obj.optLong("playedAtMs"),
                        listenedSeconds = obj.optInt("listenedSeconds"),
                    ),
                )
            }
        }
    }.getOrDefault(emptyList())

    private fun persist() {
        runCatching {
            val array = JSONArray()
            events.forEach { event ->
                array.put(
                    JSONObject()
                        .put("track", TrackJson.encode(event.track))
                        .put("playedAtMs", event.playedAtMs)
                        .put("listenedSeconds", event.listenedSeconds),
                )
            }
            val tmp = File(file.parentFile, "events.json.tmp")
            tmp.writeText(array.toString(), Charsets.UTF_8)
            tmp.renameTo(file)
        }
    }

    companion object {
        const val BACKUP_KIND = "pinely-listening-stats-backup"
        const val CAPACITY = 20_000
        const val REPORT_LIMIT = 50

        /** Period window start (local calendar, Monday week start). */
        fun periodStartMs(period: ListeningPeriod, nowMs: Long): Long {
            if (period == ListeningPeriod.ALL) return 0L
            val calendar = Calendar.getInstance().apply { timeInMillis = nowMs }
            calendar.set(Calendar.HOUR_OF_DAY, 0)
            calendar.set(Calendar.MINUTE, 0)
            calendar.set(Calendar.SECOND, 0)
            calendar.set(Calendar.MILLISECOND, 0)
            when (period) {
                ListeningPeriod.WEEK -> {
                    // Calendar.MONDAY-based offset from today.
                    val dow = calendar.get(Calendar.DAY_OF_WEEK)
                    val offset = (dow - Calendar.MONDAY + 7) % 7
                    calendar.add(Calendar.DAY_OF_YEAR, -offset)
                }
                ListeningPeriod.MONTH -> calendar.set(Calendar.DAY_OF_MONTH, 1)
                ListeningPeriod.YEAR -> calendar.set(Calendar.DAY_OF_YEAR, 1)
                ListeningPeriod.ALL -> Unit
            }
            return calendar.timeInMillis
        }
    }
}

/** Pure combine/total logic (iOS ListeningReportSync), unit-testable. */
object ListeningReportSync {
    /** Display order: the three music platforms. */
    val platformOrder: List<MusicPlatform> = listOf(
        MusicPlatform.NETEASE, MusicPlatform.QQ, MusicPlatform.SODA,
    )

    /**
     * The three platforms always get a row (signed-out rows offer sign-in).
     * 网易云/QQ synced stands alone; only 汽水 adds local on top.
     */
    fun combine(
        local: Map<MusicPlatform, ListeningReport>,
        synced: Map<MusicPlatform, ListeningReport>,
        signedIn: Set<MusicPlatform>,
    ): List<PlatformListening> = platformOrder.map { platform ->
        val syncedReport = synced[platform]?.takeIf { it.playCount > 0 }
        val localReport = local[platform]?.takeIf { it.playCount > 0 }
        when {
            platform == MusicPlatform.SODA &&
                syncedReport != null && localReport != null ->
                PlatformListening(
                    platform = platform,
                    report = merge(syncedReport, localReport),
                    source = ListeningSource.SYNCED_PLUS_LOCAL,
                    isSignedIn = platform in signedIn,
                    syncedReport = syncedReport,
                    localReport = localReport,
                )
            syncedReport != null -> PlatformListening(
                platform = platform,
                report = syncedReport,
                source = ListeningSource.SYNCED,
                isSignedIn = platform in signedIn,
                syncedReport = syncedReport,
            )
            localReport != null -> PlatformListening(
                platform = platform,
                report = localReport,
                source = ListeningSource.LOCAL,
                isSignedIn = platform in signedIn,
                localReport = localReport,
            )
            else -> PlatformListening(
                platform = platform,
                report = ListeningReport.EMPTY,
                source = ListeningSource.LOCAL,
                isSignedIn = platform in signedIn,
            )
        }
    }

    /** Synced + local: counts/seconds add, ranked tracks/artists merge by
     *  identity with summed plays. Distinct tracks subtract the overlap
     *  visible in the ranked lists (beyond them it cannot be known). */
    fun merge(
        synced: ListeningReport,
        local: ListeningReport,
        limit: Int = LocalListeningStatsStore.REPORT_LIMIT,
    ): ListeningReport {
        val trackMap = LinkedHashMap<String, RankedTrack>()
        (synced.topTracks + local.topTracks).forEach { ranked ->
            val existing = trackMap[ranked.track.key]
            trackMap[ranked.track.key] = if (existing == null) {
                ranked
            } else {
                existing.copy(
                    plays = existing.plays + ranked.plays,
                    seconds = existing.seconds + ranked.seconds,
                )
            }
        }
        val artistMap = LinkedHashMap<String, RankedArtist>()
        (synced.topArtists + local.topArtists).forEach { ranked ->
            val existing = artistMap[ranked.name]
            artistMap[ranked.name] = if (existing == null) {
                ranked
            } else {
                existing.copy(
                    plays = existing.plays + ranked.plays,
                    seconds = existing.seconds + ranked.seconds,
                )
            }
        }
        val syncedKeys = synced.topTracks.map { it.track.key }.toSet()
        val overlap = local.topTracks.count { it.track.key in syncedKeys }
        return ListeningReport(
            totalSeconds = synced.totalSeconds + local.totalSeconds,
            playCount = synced.playCount + local.playCount,
            distinctTracks = synced.distinctTracks + local.distinctTracks - overlap,
            topTracks = trackMap.values.sortedWith(
                compareByDescending<RankedTrack> { it.plays }
                    .thenByDescending { it.seconds },
            ).take(limit),
            topArtists = artistMap.values.sortedWith(
                compareByDescending<RankedArtist> { it.plays }
                    .thenByDescending { it.seconds },
            ).take(limit),
        )
    }

    /** Grand total across displayed rows, so the headline card adds up. */
    fun total(
        platforms: List<PlatformListening>,
        limit: Int = 10,
    ): ListeningReport {
        var merged = ListeningReport.EMPTY
        platforms.forEach { merged = merge(merged, it.report, limit = Int.MAX_VALUE) }
        return merged.copy(
            topTracks = merged.topTracks.take(limit),
            topArtists = merged.topArtists.take(limit),
        )
    }

    /** Build a report from synced (track, play count) rows. Seconds are an
     *  estimate — plays × track length — because no platform reports actual
     *  listened time per song. */
    fun syncedReport(
        rows: List<Pair<Track, Int>>,
        limit: Int = LocalListeningStatsStore.REPORT_LIMIT,
    ): ListeningReport {
        val usable = rows.filter { it.second > 0 }
        if (usable.isEmpty()) return ListeningReport.EMPTY
        val ranked = usable.map { (track, plays) ->
            RankedTrack(
                track = track,
                plays = plays,
                seconds = (plays * track.durationMs / 1000L).toInt(),
            )
        }.sortedWith(
            compareByDescending<RankedTrack> { it.plays }
                .thenByDescending { it.seconds },
        )
        val artistPlays = mutableMapOf<String, Int>()
        val artistSeconds = mutableMapOf<String, Int>()
        ranked.forEach { row ->
            row.track.artists.split(" / ").filter { it.isNotBlank() }.forEach { artist ->
                artistPlays[artist] = (artistPlays[artist] ?: 0) + row.plays
                artistSeconds[artist] = (artistSeconds[artist] ?: 0) + row.seconds
            }
        }
        return ListeningReport(
            totalSeconds = ranked.sumOf { it.seconds },
            playCount = usable.sumOf { it.second },
            distinctTracks = usable.size,
            topTracks = ranked.take(limit),
            topArtists = artistPlays.map { (name, plays) ->
                RankedArtist(name, plays, artistSeconds[name] ?: 0)
            }.sortedWith(
                compareByDescending<RankedArtist> { it.plays }
                    .thenByDescending { it.seconds },
            ).take(limit),
        )
    }
}

/**
 * Fetches synced reports per platform. 网易云 is implemented here from play
 * records (week/all only — month/year return null so the row stays local,
 * never faked). QQ/汽水 rows come from subtask B/C via [syncedRowsProvider]:
 * return (track, plays) rows for the period, or null when the platform
 * cannot answer that period / is signed out.
 */
class ListeningReportFetcher(
    private val netease: NeteaseExtras,
    private val syncedRowsProvider: (suspend (
        platform: MusicPlatform,
        period: ListeningPeriod,
    ) -> List<Pair<Track, Int>>?)? = null,
) {
    suspend fun fetchSynced(
        period: ListeningPeriod,
        neteaseUid: Long?,
        qqSignedIn: Boolean,
        sodaSignedIn: Boolean,
    ): Map<MusicPlatform, ListeningReport> {
        val result = mutableMapOf<MusicPlatform, ListeningReport>()
        if (neteaseUid != null &&
            (period == ListeningPeriod.WEEK || period == ListeningPeriod.ALL)
        ) {
            runCatching {
                netease.playRecords(neteaseUid, week = period == ListeningPeriod.WEEK)
            }.getOrNull()?.takeIf { it.isNotEmpty() }?.let { records ->
                val report = ListeningReportSync.syncedReport(
                    records.map { it.track to it.playCount },
                )
                if (report.playCount > 0) result[MusicPlatform.NETEASE] = report
            }
        }
        val provider = syncedRowsProvider
        if (provider != null) {
            if (qqSignedIn) {
                fetchViaProvider(provider, MusicPlatform.QQ, period)
                    ?.let { result[MusicPlatform.QQ] = it }
            }
            // 汽水 recent list has no period split on iOS (week/all only).
            if (sodaSignedIn &&
                (period == ListeningPeriod.WEEK || period == ListeningPeriod.ALL)
            ) {
                fetchViaProvider(provider, MusicPlatform.SODA, period)
                    ?.let { result[MusicPlatform.SODA] = it }
            }
        }
        return result
    }

    private suspend fun fetchViaProvider(
        provider: suspend (MusicPlatform, ListeningPeriod) -> List<Pair<Track, Int>>?,
        platform: MusicPlatform,
        period: ListeningPeriod,
    ): ListeningReport? {
        val rows = runCatching { provider(platform, period) }.getOrNull()
            ?.takeIf { it.isNotEmpty() } ?: return null
        return ListeningReportSync.syncedReport(rows)
            .takeIf { it.playCount > 0 }
    }
}
