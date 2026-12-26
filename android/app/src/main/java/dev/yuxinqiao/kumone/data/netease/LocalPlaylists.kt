package dev.yuxinqiao.kumone.data.netease

import android.content.Context
import android.util.Base64
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.Track
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import org.json.JSONArray
import org.json.JSONObject

/**
 * Local aggregate playlists + cross-platform favorites.
 * Ported from iOS `LocalAggregatePlaylistStore.swift` and
 * `CrossPlatformFavoritesStore.swift`.
 *
 * Playlists live only on this device (never uploaded), mix 网易云/QQ/汽水
 * tracks in one manually-ordered list, and export/import as `.kiteplaylist`
 * JSON backup files. The envelope and the per-track encoding intentionally
 * match the iOS Codable shapes (`format: "kite.local-playlist"`, version 1,
 * ISO-8601 dates, cover as base64, tracks in iOS Track shape with
 * `kitePlatformRef` for QQ/汽水）, so a backup exported on iPhone imports on
 * Android and vice versa.
 */

data class LocalPlaylistEntry(
    val id: String = UUID.randomUUID().toString(),
    val track: Track,
    val addedAtMs: Long = System.currentTimeMillis(),
) {
    /** Stable identity of the underlying song, used to refuse duplicates. */
    val identityKey: String get() = track.key
}

data class LocalAggregatePlaylist(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val intro: String = "",
    /** JPEG cover bytes, stored inline so backups are self-contained. */
    val coverData: ByteArray? = null,
    val entries: List<LocalPlaylistEntry> = emptyList(),
    val createdAtMs: Long = System.currentTimeMillis(),
    val updatedAtMs: Long = System.currentTimeMillis(),
) {
    val tracks: List<Track> get() = entries.map { it.track }
    val trackCount: Int get() = entries.size

    // ByteArray needs content equality for a data class.
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is LocalAggregatePlaylist) return false
        return id == other.id && name == other.name && intro == other.intro &&
            entries == other.entries && createdAtMs == other.createdAtMs &&
            updatedAtMs == other.updatedAtMs &&
            ((coverData == null && other.coverData == null) ||
                (coverData != null && other.coverData != null &&
                    coverData.contentEquals(other.coverData)))
    }

    override fun hashCode(): Int {
        var result = id.hashCode()
        result = 31 * result + name.hashCode()
        result = 31 * result + entries.hashCode()
        result = 31 * result + (coverData?.contentHashCode() ?: 0)
        return result
    }
}

class LocalPlaylistBackupException(message: String) : Exception(message)

/** `.kiteplaylist` backup envelope encode/decode (iOS LocalPlaylistBackup). */
object LocalPlaylistBackup {
    const val FORMAT_IDENTIFIER = "kite.local-playlist"
    const val CURRENT_VERSION = 1
    const val FILE_EXTENSION = "kiteplaylist"
    const val MAX_ENTRIES = 5000
    const val MAX_COVER_BYTES = 8 * 1024 * 1024

    fun encode(playlist: LocalAggregatePlaylist): ByteArray {
        val envelope = JSONObject()
            .put("format", FORMAT_IDENTIFIER)
            .put("version", CURRENT_VERSION)
            .put("exportedAt", iso8601(System.currentTimeMillis()))
            .put("playlist", encodePlaylist(playlist))
        return envelope.toString(2).toByteArray(Charsets.UTF_8)
    }

    /**
     * Parses and validates a backup file, returning a cleaned playlist:
     * trimmed name, unrestorable/duplicate entries dropped (order kept),
     * oversized cover dropped, fresh id so import never overwrites.
     */
    fun decode(data: ByteArray): LocalAggregatePlaylist {
        val envelope = runCatching {
            JSONObject(String(data, Charsets.UTF_8))
        }.getOrElse {
            throw LocalPlaylistBackupException("这不是 Pinely 本地歌单备份文件")
        }
        if (envelope.optString("format") != FORMAT_IDENTIFIER) {
            throw LocalPlaylistBackupException("这不是 Pinely 本地歌单备份文件")
        }
        val version = envelope.optInt("version", CURRENT_VERSION)
        if (version > CURRENT_VERSION) {
            throw LocalPlaylistBackupException(
                "备份文件版本 $version 不受支持，请更新 Pinely 后再导入",
            )
        }
        val raw = envelope.optJSONObject("playlist")
            ?.let { decodePlaylist(it) }
            ?: throw LocalPlaylistBackupException("这不是 Pinely 本地歌单备份文件")
        val name = raw.name.trim()
        if (name.isEmpty()) {
            throw LocalPlaylistBackupException("备份文件里的歌单没有名称")
        }
        val seen = HashSet<String>()
        val entries = raw.entries
            .filter { isRestorable(it.track) && seen.add(it.identityKey) }
            .take(MAX_ENTRIES)
        if (entries.isEmpty()) {
            throw LocalPlaylistBackupException("备份文件里没有可恢复的歌曲")
        }
        return raw.copy(
            id = UUID.randomUUID().toString(),
            name = name,
            coverData = raw.coverData?.takeIf { it.size <= MAX_COVER_BYTES },
            entries = entries,
            updatedAtMs = System.currentTimeMillis(),
        )
    }

    /** A track that can be rebuilt after restore: any platform track with a
     *  non-empty id. (Local files are never accepted, as on iOS.) */
    fun isRestorable(track: Track): Boolean = track.id.isNotBlank() &&
        (track.platform != MusicPlatform.NETEASE ||
            (track.id.toLongOrNull() ?: 0L) > 0L)

    // ---- iOS-shape JSON ----

    internal fun encodePlaylist(playlist: LocalAggregatePlaylist): JSONObject {
        val obj = JSONObject()
            .put("id", playlist.id.uppercase())
            .put("name", playlist.name)
            .put("intro", playlist.intro)
            .put("createdAt", iso8601(playlist.createdAtMs))
            .put("updatedAt", iso8601(playlist.updatedAtMs))
        playlist.coverData?.let {
            obj.put("coverData", Base64.encodeToString(it, Base64.NO_WRAP))
        }
        val entries = JSONArray()
        playlist.entries.forEach { entry ->
            entries.put(
                JSONObject()
                    .put("id", entry.id.uppercase())
                    .put("track", encodeIosTrack(entry.track))
                    .put("addedAt", iso8601(entry.addedAtMs)),
            )
        }
        obj.put("entries", entries)
        return obj
    }

    internal fun decodePlaylist(obj: JSONObject): LocalAggregatePlaylist {
        val entriesArray = obj.optJSONArray("entries")
        val entries = buildList {
            if (entriesArray != null) {
                for (i in 0 until entriesArray.length()) {
                    val entryObj = entriesArray.optJSONObject(i) ?: continue
                    val track = entryObj.optJSONObject("track")
                        ?.let { decodeIosTrack(it) } ?: continue
                    add(
                        LocalPlaylistEntry(
                            id = entryObj.optString("id")
                                .takeIf { it.isNotBlank() }
                                ?: UUID.randomUUID().toString(),
                            track = track,
                            addedAtMs = parseIso8601(entryObj.optString("addedAt"))
                                ?: System.currentTimeMillis(),
                        ),
                    )
                }
            }
        }
        val createdAt = parseIso8601(obj.optString("createdAt"))
            ?: System.currentTimeMillis()
        return LocalAggregatePlaylist(
            id = obj.optString("id").takeIf { it.isNotBlank() }
                ?: UUID.randomUUID().toString(),
            name = obj.optString("name"),
            intro = obj.optString("intro"),
            coverData = obj.optString("coverData").takeIf { it.isNotBlank() }
                ?.let { runCatching { Base64.decode(it, Base64.DEFAULT) }.getOrNull() },
            entries = entries,
            createdAtMs = createdAt,
            updatedAtMs = parseIso8601(obj.optString("updatedAt")) ?: createdAt,
        )
    }

    /**
     * Android [Track] -> iOS Track Codable shape. 网易云 tracks keep their
     * positive numeric id; QQ/汽水 tracks get the same negative FNV-1a id
     * iOS computes plus a `kitePlatformRef`, so iOS can import the file.
     */
    internal fun encodeIosTrack(track: Track): JSONObject {
        val platformId = when (track.platform) {
            MusicPlatform.NETEASE -> "netease"
            MusicPlatform.QQ -> "qqmusic"
            MusicPlatform.SODA -> "qishui"
        }
        val numericId = if (track.platform == MusicPlatform.NETEASE) {
            track.id.toLongOrNull() ?: 0L
        } else {
            platformTrackId(platformId, track.id)
        }
        val artists = JSONArray()
        track.artists.split(" / ").filter { it.isNotBlank() }.forEach { name ->
            artists.put(JSONObject().put("id", 0).put("name", name))
        }
        val album = JSONObject()
            .put("id", 0)
            .put("name", track.album)
        track.coverUrl?.let { album.put("picUrl", it) }
        val obj = JSONObject()
            .put("id", numericId)
            .put("name", track.title)
            .put("ar", artists)
            .put("al", album)
            .put("dt", track.durationMs)
            .put("alia", JSONArray())
            .put(
                "tns",
                JSONArray().also { array ->
                    track.subtitle?.let { array.put(it) }
                },
            )
            .put("fee", if (track.grey) 1 else 0)
            .put("mv", 0)
            .put("no", 0)
        if (track.platform != MusicPlatform.NETEASE) {
            val ref = JSONObject()
                .put("platformID", platformId)
                .put("trackID", track.id)
                .put("title", track.title)
                .put("artist", track.artists)
                .put("album", track.album)
                .put("durationMS", track.durationMs)
            track.coverUrl?.let { ref.put("coverURL", it) }
            obj.put("kitePlatformRef", ref)
        }
        return obj
    }

    /** iOS Track shape -> Android [Track]; null for local-file tracks. */
    internal fun decodeIosTrack(obj: JSONObject): Track? {
        if (obj.has("kiteLocalFile") && !obj.isNull("kiteLocalFile")) return null
        val ref = obj.optJSONObject("kitePlatformRef")
        if (ref != null) {
            val platform = when (ref.optString("platformID")) {
                "qqmusic" -> MusicPlatform.QQ
                "qishui" -> MusicPlatform.SODA
                "netease" -> MusicPlatform.NETEASE
                else -> return null
            }
            val trackId = ref.optString("trackID").takeIf { it.isNotBlank() }
                ?: return null
            return Track(
                id = trackId,
                platform = platform,
                title = ref.optString("title").ifBlank { obj.optString("name") },
                artists = ref.optString("artist"),
                album = ref.optString("album"),
                coverUrl = ref.optString("coverURL").takeIf { it.isNotBlank() },
                durationMs = ref.optLong("durationMS"),
            )
        }
        val id = obj.optLong("id", 0L)
        if (id <= 0L) return null
        val artistsArray = obj.optJSONArray("ar") ?: obj.optJSONArray("artists")
        val artists = buildList {
            if (artistsArray != null) {
                for (i in 0 until artistsArray.length()) {
                    val name = artistsArray.optJSONObject(i)
                        ?.optString("name").orEmpty()
                    if (name.isNotBlank()) add(name)
                }
            }
        }
        val albumObj = obj.optJSONObject("al") ?: obj.optJSONObject("album")
        return Track(
            id = id.toString(),
            platform = MusicPlatform.NETEASE,
            title = obj.optString("name"),
            artists = artists.joinToString(" / "),
            album = albumObj?.optString("name").orEmpty(),
            coverUrl = albumObj?.optString("picUrl")?.takeIf { it.isNotBlank() },
            durationMs = obj.optLong("dt", obj.optLong("duration")),
            subtitle = obj.optJSONArray("tns")?.optString(0)
                ?.takeIf { it.isNotBlank() },
            grey = obj.optInt("fee") == 1,
        )
    }

    /** iOS `Track.platformTrackID`: negative FNV-1a, below -2^62. */
    internal fun platformTrackId(platformId: String, trackId: String): Long {
        var hash = 0xcbf29ce484222325uL
        for (byte in "platform\u0000$platformId\u0000$trackId".toByteArray(Charsets.UTF_8)) {
            hash = hash xor (byte.toInt() and 0xFF).toULong()
            hash *= 0x100000001b3uL
        }
        return -(1L shl 62) - (hash and 0x1fff_ffff_ffff_ffffuL).toLong() - 1L
    }

    internal fun iso8601(epochMs: Long): String {
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
        format.timeZone = TimeZone.getTimeZone("UTC")
        return format.format(Date(epochMs))
    }

    internal fun parseIso8601(raw: String?): Long? {
        if (raw.isNullOrBlank()) return null
        val patterns = listOf(
            "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",
            "yyyy-MM-dd'T'HH:mm:ss'Z'",
            "yyyy-MM-dd'T'HH:mm:ss.SSSXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXX",
        )
        for (pattern in patterns) {
            val format = SimpleDateFormat(pattern, Locale.US)
            format.timeZone = TimeZone.getTimeZone("UTC")
            runCatching { format.parse(raw)?.time }.getOrNull()?.let { return it }
        }
        return raw.toLongOrNull()
    }
}

/**
 * Device-global aggregate playlist store (not account-scoped: these belong
 * to the phone), persisted as a JSON index in filesDir. Manual ordering is
 * the stored entry order; [moveEntry] is the drag-reorder primitive.
 */
class LocalAggregatePlaylistStore(context: Context) {
    private val directory = File(
        context.applicationContext.filesDir, "local-playlists",
    ).apply { mkdirs() }
    private val indexFile = File(directory, "playlists.json")
    private val lock = Any()

    private val _playlists = MutableStateFlow(load())
    val playlists: StateFlow<List<LocalAggregatePlaylist>> = _playlists.asStateFlow()

    fun playlist(id: String): LocalAggregatePlaylist? =
        _playlists.value.firstOrNull { it.id == id }

    fun create(
        name: String,
        intro: String = "",
        coverData: ByteArray? = null,
    ): LocalAggregatePlaylist {
        val playlist = LocalAggregatePlaylist(
            name = name.trim(),
            intro = intro,
            coverData = coverData,
        )
        synchronized(lock) {
            _playlists.update { listOf(playlist) + it }
            persist()
        }
        return playlist
    }

    fun update(id: String, name: String, intro: String, coverData: ByteArray?) {
        mutate(id) {
            it.copy(name = name.trim(), intro = intro, coverData = coverData)
        }
    }

    fun delete(id: String) {
        synchronized(lock) {
            _playlists.update { list -> list.filterNot { it.id == id } }
            persist()
        }
    }

    fun delete(ids: Set<String>) {
        synchronized(lock) {
            _playlists.update { list -> list.filterNot { it.id in ids } }
            persist()
        }
    }

    /** Append a track unless already present. Returns whether it was added. */
    fun add(track: Track, playlistId: String): Boolean {
        if (!LocalPlaylistBackup.isRestorable(track)) return false
        var added = false
        mutate(playlistId) { playlist ->
            if (playlist.entries.any { it.identityKey == track.key }) {
                playlist
            } else {
                added = true
                playlist.copy(
                    entries = playlist.entries + LocalPlaylistEntry(track = track),
                )
            }
        }
        return added
    }

    fun addAll(tracks: List<Track>, playlistId: String): Int =
        tracks.count { add(it, playlistId) }

    fun removeEntry(entryId: String, playlistId: String) {
        mutate(playlistId) { playlist ->
            playlist.copy(
                entries = playlist.entries.filterNot { it.id == entryId },
            )
        }
    }

    /** Manual reorder: move the entry at [fromIndex] to [toIndex]. */
    fun moveEntry(playlistId: String, fromIndex: Int, toIndex: Int) {
        mutate(playlistId) { playlist ->
            val entries = playlist.entries.toMutableList()
            if (fromIndex !in entries.indices) return@mutate playlist
            val entry = entries.removeAt(fromIndex)
            entries.add(toIndex.coerceIn(0, entries.size), entry)
            playlist.copy(entries = entries)
        }
    }

    /**
     * Copy a synced platform playlist into a new local aggregate playlist
     * (for backup/export). Duplicates/unrestorable tracks drop, order is
     * preserved, a name clash gets the「导入」suffix. The platform playlist
     * itself is never touched.
     */
    fun importAsLocalPlaylist(
        name: String,
        intro: String = "",
        tracks: List<Track>,
    ): Pair<LocalAggregatePlaylist, Int> {
        val seen = HashSet<String>()
        val entries = tracks
            .filter { LocalPlaylistBackup.isRestorable(it) && seen.add(it.key) }
            .map { LocalPlaylistEntry(track = it) }
        val playlist = LocalAggregatePlaylist(
            name = uniqueName(name.trim(), _playlists.value.map { it.name }),
            intro = intro,
            entries = entries,
        )
        synchronized(lock) {
            _playlists.update { listOf(playlist) + it }
            persist()
        }
        return playlist to entries.size
    }

    /** Export bytes for a `.kiteplaylist` file (share/save via UI). */
    fun exportData(playlistId: String): ByteArray? =
        playlist(playlistId)?.let { LocalPlaylistBackup.encode(it) }

    /** Suggested export file name, e.g. `我的歌单.kiteplaylist`. */
    fun exportFileName(playlistId: String): String {
        val name = playlist(playlistId)?.name
            ?.replace(Regex("[/\\\\:*?\"<>|]"), "_")
            ?.takeIf { it.isNotBlank() } ?: "playlist"
        return "$name.${LocalPlaylistBackup.FILE_EXTENSION}"
    }

    /** Import a backup file; a name clash renames with「导入」, never overwrites. */
    fun importBackup(data: ByteArray): LocalAggregatePlaylist {
        val decoded = LocalPlaylistBackup.decode(data)
        val playlist = decoded.copy(
            name = uniqueName(decoded.name, _playlists.value.map { it.name }),
        )
        synchronized(lock) {
            _playlists.update { listOf(playlist) + it }
            persist()
        }
        return playlist
    }

    private fun mutate(
        id: String,
        change: (LocalAggregatePlaylist) -> LocalAggregatePlaylist,
    ) {
        synchronized(lock) {
            _playlists.update { list ->
                list.map { playlist ->
                    if (playlist.id == id) {
                        change(playlist).copy(
                            updatedAtMs = System.currentTimeMillis(),
                        )
                    } else {
                        playlist
                    }
                }
            }
            persist()
        }
    }

    private fun load(): List<LocalAggregatePlaylist> = runCatching {
        if (!indexFile.exists()) return emptyList()
        val array = JSONArray(indexFile.readText(Charsets.UTF_8))
        buildList {
            for (i in 0 until array.length()) {
                array.optJSONObject(i)
                    ?.let { LocalPlaylistBackup.decodePlaylist(it) }
                    ?.let(::add)
            }
        }
    }.getOrDefault(emptyList())

    private fun persist() {
        runCatching {
            val array = JSONArray()
            _playlists.value.forEach { playlist ->
                array.put(LocalPlaylistBackup.encodePlaylist(playlist))
            }
            val tmp = File(directory, "playlists.json.tmp")
            tmp.writeText(array.toString(), Charsets.UTF_8)
            tmp.renameTo(indexFile)
        }
    }

    companion object {
        fun uniqueName(name: String, existing: List<String>): String {
            if (name !in existing) return name
            val imported = "$name（导入）"
            if (imported !in existing) return imported
            var number = 2
            while ("$name（导入 $number）" in existing) number += 1
            return "$name（导入 $number）"
        }
    }
}

/**
 * Cross-platform favorites: one local list holding tracks from all three
 * platforms, de-duplicated by track key, newest first (iOS
 * CrossPlatformFavoritesStore). On iOS 网易云 favorites live in 我喜欢的音乐
 * and this store holds QQ/汽水； on Android it accepts all three so the
 * aggregated favorites page has one source — coordinator decides whether
 * 网易云 likes also sync to the platform via [NeteaseExtras.likeTrack].
 */
class CrossPlatformFavoritesStore(context: Context) {
    private val directory = File(
        context.applicationContext.filesDir, "platforms",
    ).apply { mkdirs() }
    private val indexFile = File(directory, "favorites.json")
    private val lock = Any()

    private val _favorites = MutableStateFlow(load())
    val favorites: StateFlow<List<Track>> = _favorites.asStateFlow()

    fun contains(track: Track): Boolean =
        _favorites.value.any { it.key == track.key }

    /** Returns the new favorite state. */
    fun toggle(track: Track): Boolean = synchronized(lock) {
        if (contains(track)) {
            _favorites.update { list -> list.filterNot { it.key == track.key } }
            persist()
            false
        } else {
            _favorites.update { list -> listOf(track) + list }
            persist()
            true
        }
    }

    fun add(track: Track) {
        synchronized(lock) {
            if (!contains(track)) {
                _favorites.update { list -> listOf(track) + list }
                persist()
            }
        }
    }

    fun remove(track: Track) {
        synchronized(lock) {
            _favorites.update { list -> list.filterNot { it.key == track.key } }
            persist()
        }
    }

    fun byPlatform(platform: MusicPlatform): List<Track> =
        _favorites.value.filter { it.platform == platform }

    private fun load(): List<Track> = runCatching {
        if (!indexFile.exists()) return emptyList()
        deduplicated(TrackJson.decodeList(JSONArray(indexFile.readText(Charsets.UTF_8))))
    }.getOrDefault(emptyList())

    private fun persist() {
        runCatching {
            val tmp = File(directory, "favorites.json.tmp")
            tmp.writeText(
                TrackJson.encodeList(_favorites.value).toString(),
                Charsets.UTF_8,
            )
            tmp.renameTo(indexFile)
        }
    }

    companion object {
        /** First occurrence (newest) wins, order preserved. */
        fun deduplicated(tracks: List<Track>): List<Track> {
            val seen = HashSet<String>()
            return tracks.filter { seen.add(it.key) }
        }
    }
}
