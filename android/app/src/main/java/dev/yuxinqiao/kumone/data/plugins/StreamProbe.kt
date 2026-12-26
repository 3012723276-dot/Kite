package dev.yuxinqiao.kumone.data.plugins

import android.media.MediaMetadataRetriever
import java.net.HttpURLConnection
import java.net.MalformedURLException
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Built-in stream probe for the grey-track chain. Before this existed the
 * scheduler only probed when a coordinator injected a duration probe —
 * and the app never injected one, so a clean-looking 60 s preview URL
 * (no marker in the URL, plugin discarded the platform's trial fields)
 * won the walk and played. Now every candidate is probed by default:
 *
 * 1. Ranged HTTP GET: 403/404/5xx, a redirect off https, an empty body,
 *    or an HTML/JSON error page served with 200 are all definite
 *    "cannot play this" — the source is skipped immediately.
 * 2. Stream duration: HLS playlists are summed from `#EXTINF`;
 *    everything else goes through [MediaMetadataRetriever]. A duration
 *    far shorter than the track is a preview, whatever the URL looks
 *    like, and is rejected; a duration far longer is a wrong-song match.
 * 3. When duration cannot be read (exotic container, retriever failure,
 *    probe network error) the verdict is [Verdict.UNVALIDATED], not a
 *    rejection: the scheduler tries every other source first and only
 *    falls back to an unvalidated stream when nothing validated exists,
 *    so a probe quirk never skips a song outright — but an unvalidated
 *    (possibly preview) stream also never beats a validated one.
 *
 * The probe runs on IO with short socket timeouts; the scheduler
 * additionally bounds it with its own timeout and abandons (without
 * joining) a probe thread that ignores cancellation, so probing can
 * never stall selection of an already-validated source.
 */
internal object StreamProbe {

    enum class Verdict { VALIDATED, UNVALIDATED, REJECTED }

    data class Result(
        val verdict: Verdict,
        val durationMs: Long? = null,
        val reason: String = "",
    )

    private const val USER_AGENT =
        "Mozilla/5.0 (Linux; Android) AppleWebKit/537.36 Pinely/0.1.1"
    private const val CONNECT_TIMEOUT_MS = 1_500
    private const val READ_TIMEOUT_MS = 2_000
    private const val MAX_PROBE_BYTES = 256 * 1024
    /** A full song is never this small; below it the body is empty/truncated. */
    private const val MIN_STREAM_BYTES = 32L * 1024
    /** ~40 kbps floor: below it, for a known long track, the file is a
     *  preview fragment or truncated even if duration is unreadable. */
    private const val MIN_BYTES_PER_SECOND = 5_000L

    suspend fun probe(url: String, trackDurationMs: Long): Result =
        withContext(Dispatchers.IO) { probeBlocking(url, trackDurationMs) }

    private fun probeBlocking(url: String, trackDurationMs: Long): Result {
        var connection: HttpURLConnection? = null
        try {
            connection = open(url, range = true)
            val status = connection.responseCode
            if (status == 416) {
                // Range not satisfiable on a small file: a broken-CDN
                // quirk the player may not hit. Demote, don't discard.
                return Result(Verdict.UNVALIDATED, reason = "流探测 Range 不被接受")
            }
            if (status >= 400) {
                return rejected("流探测 HTTP $status")
            }
            if (status in 300..399) {
                // HttpURLConnection does not follow https -> http hops;
                // a redirect we cannot follow to an https target is dead.
                val location = connection.getHeaderField("Location").orEmpty()
                return rejected(
                    if (location.startsWith("http://", ignoreCase = true)) {
                        "流重定向到非 https"
                    } else {
                        "流重定向无法跟随（HTTP $status）"
                    },
                )
            }
            if (!connection.url.protocol.equals("https", ignoreCase = true)) {
                return rejected("流最终地址非 https")
            }
            val body = readCapped(connection)
            if (body.isEmpty()) return rejected("空流")
            val contentType = connection.contentType?.lowercase().orEmpty()
            val path = connection.url.path?.lowercase().orEmpty()
            val head = body.toString(Charsets.UTF_8)
            val isPlaylist = "mpegurl" in contentType || path.endsWith(".m3u8") ||
                head.trimStart().startsWith("#EXTM3U")
            if (isPlaylist) {
                val durationMs = playlistDurationMs(head, connection.url)
                return durationVerdict(durationMs, trackDurationMs, totalBytes = null)
            }
            if (isErrorPage(contentType, body)) {
                return rejected("流返回错误页（$contentType）")
            }
            val totalBytes = totalBytes(connection)
            if (totalBytes != null && totalBytes < MIN_STREAM_BYTES &&
                trackDurationMs > 60_000
            ) {
                return rejected("流体积异常小（$totalBytes 字节）")
            }
            val durationMs = retrieverDurationMs(url)
            if (durationMs == null && totalBytes != null &&
                trackDurationMs >= 90_000 &&
                totalBytes * 1_000 / trackDurationMs < MIN_BYTES_PER_SECOND
            ) {
                return rejected("流体积与原曲时长不符，疑似试听片段")
            }
            return durationVerdict(durationMs, trackDurationMs, totalBytes)
        } catch (e: MalformedURLException) {
            return rejected("流地址无效")
        } catch (e: Exception) {
            // DNS/connect/read failure of the probe itself: the player
            // might still succeed (transient network, CDN quirks), so
            // demote to last-resort instead of discarding outright.
            return Result(
                Verdict.UNVALIDATED,
                reason = "流探测异常（${e.javaClass.simpleName}）",
            )
        } finally {
            runCatching { connection?.disconnect() }
        }
    }

    private fun durationVerdict(
        durationMs: Long?,
        trackDurationMs: Long,
        totalBytes: Long?,
    ): Result {
        if (durationMs == null || durationMs <= 0) {
            return Result(Verdict.UNVALIDATED, reason = "流时长未知")
        }
        if (PreviewDetector.isPreviewDuration(trackDurationMs, durationMs)) {
            return rejected(
                "试听时长（流 ${durationMs / 1_000}s / 原曲 ${trackDurationMs / 1_000}s）",
            )
        }
        if (PreviewDetector.isDurationMismatch(trackDurationMs, durationMs)) {
            return rejected(
                "流时长与原曲不符（流 ${durationMs / 1_000}s / 原曲 ${trackDurationMs / 1_000}s）",
            )
        }
        if (trackDurationMs <= 0 && durationMs <= 65_000) {
            // No reference duration and the stream is preview-sized:
            // could be a short song, could be a 60 s trial. Only ever
            // a last resort, never a winner over a validated source.
            return Result(Verdict.UNVALIDATED, durationMs, "原曲时长未知且流较短")
        }
        return Result(Verdict.VALIDATED, durationMs)
    }

    private fun rejected(reason: String): Result = Result(Verdict.REJECTED, reason = reason)

    private fun open(url: String, range: Boolean): HttpURLConnection =
        (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = CONNECT_TIMEOUT_MS
            readTimeout = READ_TIMEOUT_MS
            instanceFollowRedirects = true
            useCaches = false
            setRequestProperty("User-Agent", USER_AGENT)
            setRequestProperty("Accept", "*/*")
            if (range) {
                setRequestProperty("Range", "bytes=0-${MAX_PROBE_BYTES - 1}")
            }
        }

    /** Reads at most [MAX_PROBE_BYTES]; a server ignoring Range and
     *  streaming the whole file is cut off, never fully downloaded. */
    private fun readCapped(connection: HttpURLConnection): ByteArray {
        val stream = connection.inputStream ?: return ByteArray(0)
        return stream.use { input ->
            val buffer = java.io.ByteArrayOutputStream()
            val chunk = ByteArray(16 * 1024)
            while (buffer.size() < MAX_PROBE_BYTES) {
                val read = input.read(
                    chunk, 0,
                    minOf(chunk.size, MAX_PROBE_BYTES - buffer.size()),
                )
                if (read < 0) break
                buffer.write(chunk, 0, read)
            }
            buffer.toByteArray()
        }
    }

    private fun isErrorPage(contentType: String, body: ByteArray): Boolean {
        if ("text/html" in contentType || "application/json" in contentType ||
            "application/xml" in contentType || "text/xml" in contentType ||
            contentType.startsWith("image/")
        ) {
            return true
        }
        // Error pages also arrive as octet-stream / text/plain with 200.
        val first = body.firstOrNull { it > ' '.code.toByte() } ?: return true
        return first == '<'.code.toByte() || first == '{'.code.toByte()
    }

    private fun totalBytes(connection: HttpURLConnection): Long? {
        val range = connection.getHeaderField("Content-Range")
        if (!range.isNullOrEmpty()) {
            range.substringAfterLast('/', "")
                .toLongOrNull()?.takeIf { it > 0 }?.let { return it }
        }
        return connection.contentLengthLong.takeIf { it > 0 }
    }

    /** Sums `#EXTINF`; follows one master-playlist variant hop. */
    private fun playlistDurationMs(text: String, base: URL): Long? {
        var sumSeconds = 0.0
        var variant: String? = null
        for (rawLine in text.lineSequence()) {
            val line = rawLine.trim()
            when {
                line.startsWith("#EXTINF:") -> {
                    line.removePrefix("#EXTINF:")
                        .substringBefore(',')
                        .toDoubleOrNull()?.let { sumSeconds += it }
                }
                line.isNotEmpty() && !line.startsWith("#") && variant == null ->
                    variant = line
            }
        }
        if (sumSeconds > 0) return (sumSeconds * 1_000).toLong()
        val variantUrl = variant?.let {
            runCatching { URL(base, it) }.getOrNull()
        } ?: return null
        if (!variantUrl.protocol.equals("https", ignoreCase = true)) return null
        val variantText = fetchText(variantUrl.toString()) ?: return null
        var variantSum = 0.0
        for (rawLine in variantText.lineSequence()) {
            val line = rawLine.trim()
            if (line.startsWith("#EXTINF:")) {
                line.removePrefix("#EXTINF:")
                    .substringBefore(',')
                    .toDoubleOrNull()?.let { variantSum += it }
            }
        }
        return if (variantSum > 0) (variantSum * 1_000).toLong() else null
    }

    private fun fetchText(url: String): String? {
        var connection: HttpURLConnection? = null
        return try {
            connection = open(url, range = true)
            if (connection.responseCode >= 400) {
                null
            } else {
                readCapped(connection).toString(Charsets.UTF_8)
                    .takeIf { it.isNotEmpty() }
            }
        } catch (e: Exception) {
            null
        } finally {
            runCatching { connection?.disconnect() }
        }
    }

    private fun retrieverDurationMs(url: String): Long? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(url, hashMapOf("User-Agent" to USER_AGENT))
            retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()?.takeIf { it > 0 }
        } catch (e: Exception) {
            null
        } finally {
            runCatching { retriever.release() }
        }
    }
}
