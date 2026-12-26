package dev.yuxinqiao.kumone.data.netease

import android.content.ContentUris
import android.content.Context
import android.net.Uri
import android.provider.MediaStore
import dev.yuxinqiao.kumone.data.AppSettings
import dev.yuxinqiao.kumone.data.AudioCacheLimit
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.Track
import dev.yuxinqiao.kumone.data.userFacingMessage
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Download / offline management + local-music scanning.
 *
 * Downloads land in `filesDir/downloads/` with a JSON index
 * (`downloads/index.json`), mirroring the iOS DownloadManager catalog idea
 * (status machine + persisted index) at Android scale: queue -> resolving ->
 * downloading (progress, pause keeps the `.part` file, resume uses HTTP
 * Range when the CDN honours it) -> complete / failed / paused.
 *
 * The playable URL comes from an injected resolver so the grey-track rule
 * stays in one place: coordinator wires `NeteaseRepository.resolvePlayback`
 * (full track via source chain, never a preview) for 网易云 and the B/C
 * clients for QQ/汽水.
 */

enum class DownloadStatus(val label: String) {
    QUEUED("排队中"),
    RESOLVING("获取下载地址"),
    DOWNLOADING("下载中"),
    PAUSED("已暂停"),
    COMPLETE("已下载"),
    FAILED("下载失败"),
    ;

    val isWorking: Boolean get() = this == RESOLVING || this == DOWNLOADING
    val canResume: Boolean get() = this == PAUSED || this == FAILED
}

data class DownloadRecord(
    val track: Track,
    val status: DownloadStatus,
    /** File name inside the downloads directory (complete file). */
    val fileName: String,
    val receivedBytes: Long = 0L,
    val expectedBytes: Long = 0L,
    val quality: String = "standard",
    val errorMessage: String? = null,
    val createdAtMs: Long = System.currentTimeMillis(),
    val completedAtMs: Long? = null,
) {
    val progress: Float?
        get() = if (expectedBytes > 0L) {
            (receivedBytes.toFloat() / expectedBytes.toFloat()).coerceIn(0f, 1f)
        } else {
            null
        }

    val isDownloaded: Boolean get() = status == DownloadStatus.COMPLETE
}

class DownloadManager(
    context: Context,
    /** Resolves a full-track downloadable URL (never a preview). */
    private val urlResolver: suspend (Track) -> String,
) {
    private val directory = File(
        context.applicationContext.filesDir, "downloads",
    ).apply { mkdirs() }
    private val indexFile = File(directory, "index.json")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val jobs = mutableMapOf<String, Job>()

    private val _records = MutableStateFlow(loadIndex())
    /** All download records, newest first. 已下载列表 = filter isDownloaded. */
    val records: StateFlow<List<DownloadRecord>> = _records.asStateFlow()

    init {
        // 存储自动上限: trim the song cache to its effective limit
        // (automatic = iOS AutomaticCacheLimit formula, manual = stored
        // size) whenever the download/cache layer first comes up, so
        // over-limit caches are cleaned oldest-first without waiting
        // for a visit to 设置 → 存储空间. Downloads themselves are
        // never evicted (see AudioCacheLimit).
        val appContext = context.applicationContext
        scope.launch {
            runCatching {
                AudioCacheLimit.enforceCurrentLimit(
                    appContext,
                    AppSettings(appContext),
                )
            }
        }
    }

    fun downloaded(): List<DownloadRecord> =
        _records.value.filter { it.isDownloaded && fileFor(it).exists() }

    fun recordFor(track: Track): DownloadRecord? =
        _records.value.firstOrNull { it.track.key == track.key }

    fun isDownloaded(track: Track): Boolean =
        recordFor(track)?.let { it.isDownloaded && fileFor(it).exists() } == true

    /** Local file for offline playback, or null when not downloaded. */
    fun localFile(track: Track): File? =
        recordFor(track)?.takeIf { it.isDownloaded }
            ?.let { fileFor(it) }?.takeIf { it.exists() && it.length() > 0L }

    fun localUri(track: Track): Uri? = localFile(track)?.let { Uri.fromFile(it) }

    fun totalBytes(): Long = downloaded().sumOf { fileFor(it).length() }

    /**
     * Queue (or resume) a download. No-op when already complete or working.
     * Returns the record as queued.
     */
    fun enqueue(track: Track, quality: String = "standard"): DownloadRecord {
        val existing = recordFor(track)
        if (existing != null &&
            (existing.isDownloaded || existing.status.isWorking ||
                existing.status == DownloadStatus.QUEUED)
        ) {
            return existing
        }
        val record = (existing ?: DownloadRecord(
            track = track,
            status = DownloadStatus.QUEUED,
            fileName = fileNameFor(track),
            quality = quality,
        )).copy(
            status = DownloadStatus.QUEUED,
            quality = quality,
            errorMessage = null,
        )
        upsert(record)
        // Throttled: 下载全部 enqueues a whole playlist at once.
        RunLog.logThrottled(
            RunLog.Level.INFO, "download", "download-start",
            "下载开始：《${track.title}》（${track.platform.displayName}）",
            intervalMs = 3_000L,
        )
        startJob(record)
        return record
    }

    fun enqueueAll(tracks: List<Track>, quality: String = "standard") {
        tracks.forEach { enqueue(it, quality) }
    }

    /** Pause: cancels the transfer, keeps the `.part` file for resume. */
    fun pause(track: Track) {
        jobs.remove(track.key)?.cancel()
        recordFor(track)?.let { record ->
            if (record.status.isWorking || record.status == DownloadStatus.QUEUED) {
                upsert(record.copy(status = DownloadStatus.PAUSED))
            }
        }
    }

    fun resume(track: Track) {
        val record = recordFor(track) ?: return
        if (record.status.canResume) enqueue(record.track, record.quality)
    }

    /** Remove the record and its files (complete + partial). */
    fun delete(track: Track) {
        jobs.remove(track.key)?.cancel()
        recordFor(track)?.let { record ->
            fileFor(record).delete()
            partFileFor(record).delete()
        }
        _records.update { list -> list.filterNot { it.track.key == track.key } }
        persist()
    }

    fun deleteAll() {
        jobs.values.forEach { it.cancel() }
        jobs.clear()
        _records.value.forEach { record ->
            fileFor(record).delete()
            partFileFor(record).delete()
        }
        _records.value = emptyList()
        persist()
    }

    private fun startJob(record: DownloadRecord) {
        jobs[record.track.key]?.cancel()
        jobs[record.track.key] = scope.launch {
            try {
                download(record)
            } catch (error: CancellationException) {
                // pause()/delete() already updated the record.
                throw error
            } catch (error: Throwable) {
                RunLog.error(
                    "download",
                    "下载失败：《${record.track.title}》" +
                        "（${record.track.platform.displayName}）",
                    error,
                )
                recordFor(record.track)?.let { current ->
                    upsert(
                        current.copy(
                            status = DownloadStatus.FAILED,
                            errorMessage = userFacingMessage(error, "下载失败，请检查网络后重试"),
                        ),
                    )
                }
            } finally {
                jobs.remove(record.track.key)
            }
        }
    }

    private suspend fun download(initial: DownloadRecord) {
        var record = initial.copy(status = DownloadStatus.RESOLVING)
        upsert(record)
        val url = urlResolver(record.track)
        val partFile = partFileFor(record)
        val existingBytes = if (partFile.exists()) partFile.length() else 0L

        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 15_000
            readTimeout = 30_000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", "Pinely Android")
            if (existingBytes > 0L) {
                setRequestProperty("Range", "bytes=$existingBytes-")
            }
        }
        try {
            val status = connection.responseCode
            val append = existingBytes > 0L && status == HttpURLConnection.HTTP_PARTIAL
            if (status !in 200..299) error("下载失败 HTTP $status")
            val contentLength = connection.contentLengthLong
            val expected = when {
                contentLength <= 0L -> record.expectedBytes
                append -> existingBytes + contentLength
                else -> contentLength
            }
            record = record.copy(
                status = DownloadStatus.DOWNLOADING,
                receivedBytes = if (append) existingBytes else 0L,
                expectedBytes = expected,
            )
            upsert(record)

            var received = record.receivedBytes
            var lastPersisted = received
            connection.inputStream.use { input ->
                FileOutputStream(partFile, append).use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        // Socket reads ignore cancellation; check between
                        // chunks so pause() cannot be overwritten by COMPLETE.
                        currentCoroutineContext().ensureActive()
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                        received += read
                        // Throttle StateFlow/index churn to ~256KB steps.
                        if (received - lastPersisted >= 256 * 1024L) {
                            lastPersisted = received
                            record = record.copy(receivedBytes = received)
                            upsert(record, persistIndex = false)
                        }
                    }
                }
            }
            val target = fileFor(record)
            if (target.exists()) target.delete()
            check(partFile.renameTo(target)) { "下载文件保存失败" }
            RunLog.logThrottled(
                RunLog.Level.INFO, "download", "download-complete",
                "下载完成：《${record.track.title}》" +
                    "（${target.length() / 1024} KB）",
                intervalMs = 3_000L,
            )
            upsert(
                record.copy(
                    status = DownloadStatus.COMPLETE,
                    receivedBytes = target.length(),
                    expectedBytes = target.length(),
                    errorMessage = null,
                    completedAtMs = System.currentTimeMillis(),
                ),
            )
        } finally {
            connection.disconnect()
        }
    }

    private fun fileFor(record: DownloadRecord): File = File(directory, record.fileName)

    private fun partFileFor(record: DownloadRecord): File =
        File(directory, record.fileName + ".part")

    private fun fileNameFor(track: Track): String {
        val safeId = track.id.replace(Regex("[^A-Za-z0-9._-]"), "_")
        return "${track.platform.name.lowercase()}_$safeId.audio"
    }

    private fun upsert(record: DownloadRecord, persistIndex: Boolean = true) {
        _records.update { list ->
            val index = list.indexOfFirst { it.track.key == record.track.key }
            if (index >= 0) {
                list.toMutableList().also { it[index] = record }
            } else {
                listOf(record) + list
            }
        }
        if (persistIndex) persist()
    }

    private fun loadIndex(): List<DownloadRecord> = runCatching {
        if (!indexFile.exists()) return emptyList()
        val array = JSONArray(indexFile.readText(Charsets.UTF_8))
        buildList {
            for (i in 0 until array.length()) {
                val obj = array.optJSONObject(i) ?: continue
                val track = obj.optJSONObject("track")
                    ?.let { TrackJson.decode(it) } ?: continue
                val status = runCatching {
                    DownloadStatus.valueOf(obj.optString("status"))
                }.getOrDefault(DownloadStatus.FAILED)
                add(
                    DownloadRecord(
                        track = track,
                        // A transfer cannot survive process death: anything
                        // mid-flight reloads as paused (resumable via .part).
                        status = if (status.isWorking ||
                            status == DownloadStatus.QUEUED
                        ) {
                            DownloadStatus.PAUSED
                        } else {
                            status
                        },
                        fileName = obj.optString("fileName"),
                        receivedBytes = obj.optLong("receivedBytes"),
                        expectedBytes = obj.optLong("expectedBytes"),
                        quality = obj.optString("quality", "standard"),
                        errorMessage = obj.optString("errorMessage")
                            .takeIf { it.isNotBlank() },
                        createdAtMs = obj.optLong("createdAtMs"),
                        completedAtMs = obj.optLong("completedAtMs")
                            .takeIf { it > 0L },
                    ),
                )
            }
        }
    }.getOrDefault(emptyList())

    private fun persist() {
        runCatching {
            val array = JSONArray()
            _records.value.forEach { record ->
                array.put(
                    JSONObject()
                        .put("track", TrackJson.encode(record.track))
                        .put("status", record.status.name)
                        .put("fileName", record.fileName)
                        .put("receivedBytes", record.receivedBytes)
                        .put("expectedBytes", record.expectedBytes)
                        .put("quality", record.quality)
                        .put("errorMessage", record.errorMessage ?: "")
                        .put("createdAtMs", record.createdAtMs)
                        .put("completedAtMs", record.completedAtMs ?: 0L),
                )
            }
            val tmp = File(directory, "index.json.tmp")
            tmp.writeText(array.toString(), Charsets.UTF_8)
            tmp.renameTo(indexFile)
        }
    }
}

/**
 * One audio file found on the device via MediaStore. Kept separate from the
 * shared [Track] model: `MusicPlatform` has no LOCAL case and Models.kt is
 * coordinator-owned. Coordinator either adds a LOCAL platform or plays
 * [contentUri] through a local-track wrapper.
 */
data class LocalTrack(
    val mediaStoreId: Long,
    val title: String,
    val artist: String,
    val album: String,
    val durationMs: Long,
    val sizeBytes: Long,
    val contentUri: Uri,
    val albumArtUri: Uri?,
    val dateAddedMs: Long,
    val mimeType: String?,
)

/**
 * Local music scanning via MediaStore (model + query only).
 * Requires READ_MEDIA_AUDIO (API 33+) / READ_EXTERNAL_STORAGE (older) —
 * permission request and manifest entry are coordinator/UI work; without
 * permission the query simply returns what MediaStore exposes (often empty).
 */
class LocalMusicScanner(context: Context) {
    private val appContext = context.applicationContext

    suspend fun scan(minDurationMs: Long = 0L): List<LocalTrack> =
        withContext(Dispatchers.IO) {
            val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            val projection = arrayOf(
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.TITLE,
                MediaStore.Audio.Media.ARTIST,
                MediaStore.Audio.Media.ALBUM,
                MediaStore.Audio.Media.DURATION,
                MediaStore.Audio.Media.SIZE,
                MediaStore.Audio.Media.ALBUM_ID,
                MediaStore.Audio.Media.DATE_ADDED,
                MediaStore.Audio.Media.MIME_TYPE,
                MediaStore.Audio.Media.IS_MUSIC,
            )
            val selection = "${MediaStore.Audio.Media.IS_MUSIC} != 0 AND " +
                "${MediaStore.Audio.Media.DURATION} >= ?"
            val tracks = mutableListOf<LocalTrack>()
            appContext.contentResolver.query(
                collection,
                projection,
                selection,
                arrayOf(minDurationMs.toString()),
                "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC",
            )?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val titleCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
                val artistCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
                val albumCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
                val durationCol =
                    cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
                val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
                val albumIdCol =
                    cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ID)
                val dateAddedCol =
                    cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_ADDED)
                val mimeCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.MIME_TYPE)
                while (cursor.moveToNext()) {
                    val id = cursor.getLong(idCol)
                    val albumId = cursor.getLong(albumIdCol)
                    tracks.add(
                        LocalTrack(
                            mediaStoreId = id,
                            title = cursor.getString(titleCol).orEmpty(),
                            artist = cursor.getString(artistCol)
                                ?.takeIf { it.isNotBlank() && it != "<unknown>" }
                                .orEmpty(),
                            album = cursor.getString(albumCol).orEmpty(),
                            durationMs = cursor.getLong(durationCol),
                            sizeBytes = cursor.getLong(sizeCol),
                            contentUri = ContentUris.withAppendedId(collection, id),
                            albumArtUri = if (albumId > 0L) {
                                ContentUris.withAppendedId(ALBUM_ART_URI, albumId)
                            } else {
                                null
                            },
                            dateAddedMs = cursor.getLong(dateAddedCol) * 1000L,
                            mimeType = cursor.getString(mimeCol),
                        ),
                    )
                }
            }
            tracks
        }

    private companion object {
        val ALBUM_ART_URI: Uri = Uri.parse("content://media/external/audio/albumart")
    }
}
