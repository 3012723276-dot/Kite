package dev.yuxinqiao.kumone.data.netease

import android.content.Context
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.Track
import java.io.File
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject

/**
 * 最近播放 aggregation across the three platforms.
 *
 * Two layers, like iOS: this device records every play locally with a real
 * timestamp ([RecentPlaysStore.record]); platform-synced recent lists
 * (网易云 play records carry no timestamps, QQ/汽水 recent rows come from
 * subtask B/C) merge in as timestamp-less entries ranked by their platform
 * order/play count. Merging is pure ([RecentPlays.merge]) so the UI page is
 * a straight render of one sorted, de-duplicated list.
 */

data class RecentPlayEntry(
    val track: Track,
    /** Epoch ms of the latest known play; 0 when only platform-synced
     *  (platforms do not expose per-play timestamps). */
    val playedAtMs: Long = 0L,
    /** Platform-reported play count when known (synced rows). */
    val playCount: Int? = null,
    val source: Source = Source.LOCAL,
) {
    enum class Source { LOCAL, SYNCED }

    val platform: MusicPlatform get() = track.platform
}

object RecentPlays {
    /**
     * Merge entry lists into one 最近播放 list: de-duplicated by track key
     * (newest timestamp wins; synced play count is kept), sorted by
     * playedAt desc, then playCount desc, then title for determinism.
     * Timestamp-less synced entries therefore sink below timestamped local
     * plays unless they also have a local timestamp.
     */
    fun merge(
        vararg lists: List<RecentPlayEntry>,
        limit: Int = 200,
    ): List<RecentPlayEntry> {
        val byKey = LinkedHashMap<String, RecentPlayEntry>()
        lists.forEach { list ->
            list.forEach { entry ->
                val existing = byKey[entry.track.key]
                byKey[entry.track.key] = when {
                    existing == null -> entry
                    entry.playedAtMs > existing.playedAtMs -> entry.copy(
                        playCount = entry.playCount ?: existing.playCount,
                    )
                    else -> existing.copy(
                        playCount = existing.playCount ?: entry.playCount,
                    )
                }
            }
        }
        return byKey.values.sortedWith(
            compareByDescending<RecentPlayEntry> { it.playedAtMs }
                .thenByDescending { it.playCount ?: 0 }
                .thenBy { it.track.title },
        ).take(limit)
    }

    /** Group a merged list by platform, preserving merged order inside
     *  each group (for the platform-filter chips on the recent page). */
    fun byPlatform(
        entries: List<RecentPlayEntry>,
    ): Map<MusicPlatform, List<RecentPlayEntry>> =
        entries.groupBy { it.platform }
}

/**
 * Local recent-plays store (this device, all platforms), persisted as JSON.
 * Distinct from LocalStore's track-only recent list: entries carry
 * timestamps and play counts for cross-platform merging. Coordinator should
 * record here on every play start and may retire the LocalStore list.
 */
class RecentPlaysStore(context: Context) {
    private val file = File(
        File(context.applicationContext.filesDir, "recent").apply { mkdirs() },
        "recent.json",
    )
    private val lock = Any()

    private val _entries = MutableStateFlow(load())
    val entries: StateFlow<List<RecentPlayEntry>> = _entries.asStateFlow()

    fun record(track: Track, playedAtMs: Long = System.currentTimeMillis()) {
        synchronized(lock) {
            val existing = _entries.value.firstOrNull { it.track.key == track.key }
            val entry = RecentPlayEntry(
                track = track,
                playedAtMs = playedAtMs,
                playCount = (existing?.playCount ?: 0) + 1,
                source = RecentPlayEntry.Source.LOCAL,
            )
            _entries.value = RecentPlays.merge(
                listOf(entry),
                _entries.value.filterNot { it.track.key == track.key },
            )
            persist()
        }
    }

    fun clear() {
        synchronized(lock) {
            _entries.value = emptyList()
            persist()
        }
    }

    fun remove(track: Track) {
        synchronized(lock) {
            _entries.value = _entries.value.filterNot { it.track.key == track.key }
            persist()
        }
    }

    /**
     * Local entries merged with platform-synced recent rows. [syncedProvider]
     * is wired by the coordinator to subtask B/C recent取歌 (and may use
     * [neteaseSyncedEntries] for 网易云）; a platform that throws or returns
     * empty simply contributes nothing.
     */
    suspend fun aggregated(
        syncedProvider: (suspend (MusicPlatform) -> List<RecentPlayEntry>)? = null,
        limit: Int = 200,
    ): List<RecentPlayEntry> {
        val lists = mutableListOf(_entries.value)
        if (syncedProvider != null) {
            MusicPlatform.entries.forEach { platform ->
                runCatching { syncedProvider(platform) }
                    .getOrNull()?.takeIf { it.isNotEmpty() }
                    ?.let { lists.add(it) }
            }
        }
        return RecentPlays.merge(*lists.toTypedArray(), limit = limit)
    }

    private fun load(): List<RecentPlayEntry> = runCatching {
        if (!file.exists()) return emptyList()
        val array = JSONArray(file.readText(Charsets.UTF_8))
        buildList {
            for (i in 0 until array.length()) {
                val obj = array.optJSONObject(i) ?: continue
                val track = obj.optJSONObject("track")
                    ?.let { TrackJson.decode(it) } ?: continue
                add(
                    RecentPlayEntry(
                        track = track,
                        playedAtMs = obj.optLong("playedAtMs"),
                        playCount = obj.optInt("playCount", -1)
                            .takeIf { it >= 0 },
                        source = RecentPlayEntry.Source.LOCAL,
                    ),
                )
            }
        }
    }.getOrDefault(emptyList())

    private fun persist() {
        runCatching {
            val array = JSONArray()
            _entries.value.forEach { entry ->
                array.put(
                    JSONObject()
                        .put("track", TrackJson.encode(entry.track))
                        .put("playedAtMs", entry.playedAtMs)
                        .put("playCount", entry.playCount ?: -1),
                )
            }
            val tmp = File(file.parentFile, "recent.json.tmp")
            tmp.writeText(array.toString(), Charsets.UTF_8)
            tmp.renameTo(file)
        }
    }

    companion object {
        /**
         * 网易云 synced recent entries from play records. NetEase exposes
         * ranking counts, not a timestamped recent list (最近播放 is written
         * by the startplay weblog but has no read endpoint in iOS either),
         * so these carry playCount and no timestamp.
         */
        suspend fun neteaseSyncedEntries(
            extras: NeteaseExtras,
            uid: Long,
            week: Boolean = true,
        ): List<RecentPlayEntry> =
            extras.playRecords(uid, week).map { record ->
                RecentPlayEntry(
                    track = record.track,
                    playedAtMs = 0L,
                    playCount = record.playCount,
                    source = RecentPlayEntry.Source.SYNCED,
                )
            }
    }
}
