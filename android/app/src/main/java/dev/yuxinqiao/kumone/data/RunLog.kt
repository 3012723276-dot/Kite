package dev.yuxinqiao.kumone.data

import android.content.Context
import android.util.Log
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject

/**
 * In-app run log — Android port of iOS `RunLogStore`
 * (Core/Storage/RunLogStore.swift): a bounded ring buffer of diagnostic
 * events shown on the 运行日志 page, shareable / savable to a file and
 * attachable to a bug report.
 *
 * Differences from iOS, per the Android requirements:
 * - Entries persist as JSON lines in `filesDir/logs/run.log` (iOS keeps a
 *   JSON array in Application Support) and are read back on [init], so the
 *   log survives process death.
 * - The ring is capped by BOTH count (500, same as iOS) and serialized
 *   size (512 KB), whichever is hit first; oldest entries drop first.
 * - Every message is redacted before it is stored (see [redact]): cookie /
 *   token / session / authorization / password style key-values and
 *   sensitive URL query parameters are masked, so an exported log never
 *   carries credentials. iOS relies on callers never logging secrets;
 *   Android call sites include plugin scripts and platform error strings,
 *   so the store itself enforces it.
 * - Entries are also mirrored to logcat (already-redacted) so `adb logcat`
 *   keeps working.
 *
 * Logging must never break the app: every file operation is wrapped and a
 * failure just leaves the entries in memory for this session.
 */
object RunLog {

    enum class Level(val rawValue: String, val displayName: String) {
        INFO("info", "信息"),
        WARN("warning", "警告"),
        ERROR("error", "错误"),
        ;

        companion object {
            fun fromRawValue(raw: String?): Level =
                entries.firstOrNull { it.rawValue == raw } ?: INFO
        }
    }

    data class Entry(
        val timestampMs: Long,
        val level: Level,
        val tag: String,
        val message: String,
    ) {
        /** One-line export form, same as iOS: `2026-12-24T08:16:26Z [info] app: …`. */
        fun exportLine(): String =
            "${iso8601(timestampMs)} [${level.rawValue}] $tag: $message"
    }

    /** Ring capacity in entries — iOS `RunLogStore.defaultCapacity`. */
    const val MAX_ENTRIES = 500

    /** Ring capacity in serialized bytes, whichever cap is hit first. */
    const val MAX_BYTES = 512 * 1024

    /** A single message longer than this is truncated before storing. */
    private const val MAX_MESSAGE_CHARS = 2_000

    private val lock = Any()
    private val buffer = ArrayDeque<Entry>()

    /** Serialized byte size of [buffer], kept in step under [lock]. */
    private var bufferBytes = 0L

    private val _entriesFlow = MutableStateFlow<List<Entry>>(emptyList())

    /** Oldest-first snapshot for the UI; updated on every change. */
    val entriesFlow: StateFlow<List<Entry>> = _entriesFlow.asStateFlow()

    /** `filesDir/logs/run.log`, set by [init]; null = memory-only so far. */
    private var logFile: File? = null

    /**
     * Point the store at `filesDir/logs/run.log` and read back whatever a
     * previous process left there. Idempotent: later calls are no-ops, so
     * the coordinator can call it from both MainActivity and PinelyApp.
     * Entries logged before [init] are kept and appended after the loaded
     * ones (they are newer), then the merged ring is rewritten to disk.
     */
    fun init(context: Context) {
        synchronized(lock) {
            if (logFile != null) return
            // filesDir can be unavailable very early (direct boot); stay
            // memory-only then and let a later init retry.
            val filesDir = runCatching { context.filesDir }.getOrNull() ?: return
            val file = File(File(filesDir, "logs"), "run.log")
            logFile = file
            val loaded = loadFrom(file)
            if (loaded.isNotEmpty() || buffer.isNotEmpty()) {
                val merged = loaded + buffer.toList()
                buffer.clear()
                buffer.addAll(merged)
                bufferBytes = 0L // force trimLocked to recompute from scratch
                trimLocked()
                publishLocked()
                rewriteLocked()
            }
        }
    }

    fun log(level: Level, tag: String, message: String) {
        val entry = Entry(
            timestampMs = System.currentTimeMillis(),
            level = level,
            tag = tag.ifBlank { "app" },
            message = redact(message).let {
                if (it.length > MAX_MESSAGE_CHARS) {
                    it.take(MAX_MESSAGE_CHARS) + "…"
                } else {
                    it
                }
            },
        )
        // Mirror the redacted text to logcat; never the raw message.
        when (level) {
            Level.INFO -> Log.i(entry.tag, entry.message)
            Level.WARN -> Log.w(entry.tag, entry.message)
            Level.ERROR -> Log.e(entry.tag, entry.message)
        }
        synchronized(lock) {
            buffer.addLast(entry)
            bufferBytes += serializedSize(entry)
            val trimmed = trimLocked()
            publishLocked()
            // Fast path appends one line; a trim (or a not-yet-created
            // file) rewrites the whole ring so disk matches memory.
            if (trimmed) rewriteLocked() else appendLocked(entry)
        }
    }

    fun info(tag: String, message: String) = log(Level.INFO, tag, message)

    fun warn(tag: String, message: String) = log(Level.WARN, tag, message)

    fun error(tag: String, message: String) = log(Level.ERROR, tag, message)

    /** Error with a throwable: appends `（ClassName: message）`, redacted. */
    fun error(tag: String, message: String, throwable: Throwable?) {
        if (throwable == null) {
            log(Level.ERROR, tag, message)
        } else {
            val detail = throwable.message?.takeIf { it.isNotBlank() }
            log(
                Level.ERROR,
                tag,
                if (detail == null) {
                    "$message（${throwable.javaClass.simpleName}）"
                } else {
                    "$message（${throwable.javaClass.simpleName}: $detail）"
                },
            )
        }
    }

    fun warn(tag: String, message: String, throwable: Throwable?) {
        log(Level.WARN, tag, withThrowable(message, throwable))
    }

    private fun withThrowable(message: String, throwable: Throwable?): String {
        if (throwable == null) return message
        val detail = throwable.message?.takeIf { it.isNotBlank() }
        return if (detail == null) {
            "$message（${throwable.javaClass.simpleName}）"
        } else {
            "$message（${throwable.javaClass.simpleName}: $detail）"
        }
    }

    // Throttle state for logThrottled: key -> [lastLoggedMs, suppressed].
    private val throttleLock = Any()
    private val throttleState = HashMap<String, LongArray>()

    /**
     * Like [log], but identical [key]s inside [intervalMs] collapse into
     * one entry; the next entry that does get through notes how many
     * were merged. For failure paths that can repeat in a loop and
     * would otherwise flush the 500-entry ring on their own: cover
     * loads retrying while a shelf scrolls, QR-login status polls
     * failing every 1.5 s during an outage, buffering stalls.
     */
    fun logThrottled(
        level: Level,
        tag: String,
        key: String,
        message: String,
        throwable: Throwable? = null,
        intervalMs: Long = 30_000L,
    ) {
        val now = System.currentTimeMillis()
        var suppressed = 0L
        val shouldLog = synchronized(throttleLock) {
            val state = throttleState.getOrPut("$tag|$key") { longArrayOf(0L, 0L) }
            if (now - state[0] >= intervalMs) {
                suppressed = state[1]
                state[0] = now
                state[1] = 0L
                true
            } else {
                state[1] += 1
                false
            }
        }
        if (!shouldLog) return
        val merged = if (suppressed > 0) {
            "（另有 $suppressed 条同类日志已合并）"
        } else {
            ""
        }
        log(level, tag, withThrowable(message, throwable) + merged)
    }

    /** Oldest-first copy of the current ring. */
    fun entries(): List<Entry> = synchronized(lock) { buffer.toList() }

    fun clear() {
        synchronized(lock) {
            buffer.clear()
            bufferBytes = 0L
            publishLocked()
            rewriteLocked()
        }
    }

    /** Plain-text export, oldest first, one entry per line (iOS format). */
    fun exportText(): String = entries().joinToString("\n") { it.exportLine() }

    // ------------------------------------------------------------------
    // Redaction
    // ------------------------------------------------------------------

    /**
     * Mask credentials in [text] before it is stored or exported:
     * - `Cookie:` / `Set-Cookie:` / `cookie=` values are masked to the end
     *   of the line (a cookie header is a `;`-separated list; masking only
     *   the first pair would leak the rest).
     * - `Authorization:` values and bare `Bearer …` / `Basic …` tokens.
     * - JSON-style `"token": "…"` and key=value / key: value pairs for
     *   token / sessionid / password / secret / api-key style keys,
     *   including the platform cookie names this app actually handles
     *   (MUSIC_U, __csrf, qm_keyst, qqmusic_key, p_skey, skey, …).
     * - Sensitive URL query parameters (`?token=…&vkey=…&sign=…`), with a
     *   broader name list that is only applied after `?` / `&` so plain
     *   prose like `key=副歌` is left alone.
     * - JWT-shaped blobs (`eyJ….….…`).
     * The key name stays visible; only the value becomes `***`.
     */
    fun redact(text: String): String {
        var out = text
        out = COOKIE_HEADER.replace(out) { "${it.groupValues[1]}${it.groupValues[2]}***" }
        out = AUTH_HEADER.replace(out) { "${it.groupValues[1]}${it.groupValues[2]}***" }
        out = BEARER_TOKEN.replace(out) { "${it.groupValues[1]} ***" }
        out = JSON_SECRET.replace(out) {
            "${it.groupValues[1]}***${it.groupValues[2]}"
        }
        out = URL_PARAM.replace(out) { "${it.groupValues[1]}***" }
        out = KEY_VALUE.replace(out) { "${it.groupValues[1]}${it.groupValues[2]}***" }
        out = JWT.replace(out, "***")
        return out
    }

    /** Strong secret key names, masked wherever `key=value` / `key: value` appears. */
    private const val SECRET_KEYS =
        "cookie|set-cookie|token|access[_-]?token|refresh[_-]?token|" +
            "id[_-]?token|sessionid|session[_-]?id|session|authorization|" +
            "password|passwd|pwd|secret|api[_-]?key|apikey|auth|credential|" +
            "music_u|__csrf|csrf[_-]?token|qm_keyst|qqmusic_key|p_skey|" +
            "skey|openid|unionid|authkey|vkey"

    private val COOKIE_HEADER = Regex(
        "(?i)\\b(cookie|set-cookie)(\\s*[:=]\\s*)[^\\r\\n]+",
    )
    private val AUTH_HEADER = Regex(
        "(?i)\\b(authorization)(\\s*[:=]\\s*)[^\\r\\n]+",
    )
    private val BEARER_TOKEN = Regex(
        "(?i)\\b(bearer|basic)\\s+[A-Za-z0-9._\\-+/=]{8,}",
    )
    private val JSON_SECRET = Regex(
        "(?i)([\"'](?:$SECRET_KEYS)[\"']\\s*:\\s*[\"'])[^\"']*([\"'])",
    )

    /** Broader names, only inside a URL query string (`?name=` / `&name=`). */
    private val URL_PARAM = Regex(
        "(?i)([?&](?:$SECRET_KEYS|key|code|sign|signature|ticket|guid|uin)=)" +
            "[^&\\s\"'<>]+",
    )
    private val KEY_VALUE = Regex(
        "(?i)\\b($SECRET_KEYS)(\\s*[:=]\\s*\"?)[^\\s\"',;}&]+",
    )
    private val JWT = Regex(
        "eyJ[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+",
    )

    // ------------------------------------------------------------------
    // Persistence (JSON lines; corrupt lines are skipped on load)
    // ------------------------------------------------------------------

    private fun serialize(entry: Entry): String = JSONObject()
        .put("t", entry.timestampMs)
        .put("l", entry.level.rawValue)
        .put("tag", entry.tag)
        .put("m", entry.message)
        .toString()

    private fun serializedSize(entry: Entry): Long =
        serialize(entry).toByteArray(Charsets.UTF_8).size + 1L // + newline

    private fun loadFrom(file: File): List<Entry> = runCatching {
        if (!file.isFile) return emptyList()
        file.readLines(Charsets.UTF_8).mapNotNull { line ->
            if (line.isBlank()) return@mapNotNull null
            runCatching {
                val json = JSONObject(line)
                Entry(
                    timestampMs = json.optLong("t", 0L),
                    level = Level.fromRawValue(json.optString("l")),
                    tag = json.optString("tag", "app").ifBlank { "app" },
                    // Re-redact on the way in: a log file written by an
                    // older build (or edited by hand) gets the same
                    // treatment as a fresh message.
                    message = redact(json.optString("m")),
                )
            }.getOrNull()
        }
    }.getOrDefault(emptyList())

    /** Drop oldest entries until both caps hold. Returns true if any dropped. */
    private fun trimLocked(): Boolean {
        var dropped = false
        // bufferBytes is only maintained incrementally on append; after a
        // load/merge it may be stale, so recompute when it looks wrong.
        if (bufferBytes <= 0L && buffer.isNotEmpty()) {
            bufferBytes = buffer.sumOf { serializedSize(it) }
        }
        while (buffer.size > MAX_ENTRIES || bufferBytes > MAX_BYTES) {
            val removed = buffer.removeFirstOrNull() ?: break
            bufferBytes -= serializedSize(removed)
            dropped = true
        }
        if (buffer.isEmpty()) bufferBytes = 0L
        return dropped
    }

    private fun publishLocked() {
        _entriesFlow.value = buffer.toList()
    }

    private fun appendLocked(entry: Entry) {
        val file = logFile ?: return
        runCatching {
            file.parentFile?.mkdirs()
            if (!file.exists()) {
                // First write of the process (or the file was deleted
                // under us): rewrite so disk cannot miss earlier entries.
                rewriteLocked()
            } else {
                file.appendText(serialize(entry) + "\n", Charsets.UTF_8)
            }
        }
    }

    private fun rewriteLocked() {
        val file = logFile ?: return
        runCatching {
            file.parentFile?.mkdirs()
            val text = buffer.joinToString("") { serialize(it) + "\n" }
            // Write-then-rename so a crash mid-write cannot truncate the
            // previous log; fall back to a direct write if rename fails.
            val tmp = File(file.parentFile, file.name + ".tmp")
            tmp.writeText(text, Charsets.UTF_8)
            if (!tmp.renameTo(file)) {
                file.writeText(text, Charsets.UTF_8)
                tmp.delete()
            }
        }
    }

    private fun iso8601(timestampMs: Long): String {
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
        format.timeZone = TimeZone.getTimeZone("UTC")
        return format.format(Date(timestampMs))
    }
}
