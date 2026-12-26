package dev.yuxinqiao.kumone.data.soda

import dev.yuxinqiao.kumone.data.Track
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.UUID

/**
 * Play reporting back to Soda, three channels (iOS Beta35 shape):
 *
 * 1. Recently played: POST /luna/me/recently-played `{track_ids:[id]}`
 *    at play start, PC identity, verified by native readback with a
 *    bounded-retry outbox. This is history, NOT play count/duration.
 * 2. Listening duration: applog events (audio_play at start;
 *    audio_over + audio_finish + player_metrics with played ms at
 *    finish). Identity rides in the envelope (user_id + PC device_id).
 * 3. Play count: POST /luna/pc/action `{actions:[{action_type:"play"}]}`.
 *    The official client signs this and Pinely has no PC signer; the
 *    endpoint answers 200 even anonymously, so a 200 here only means
 *    SENT, never counted — pc/action 计数未证实，是否计入时长/次数以
 *    汽水音乐 App 为准.
 *
 * All functions block on network and swallow failures (reporting must
 * never break playback); call on an IO dispatcher.
 */
internal class SodaReporter(
    private val store: SodaSessionStore,
    private val http: SodaHttp,
) {
    private data class OutboxEntry(
        val id: String,
        val trackId: String,
        val seconds: Int,
        var attempts: Int = 0,
    )

    private val lock = Any()
    private var lastReportTrackId: String? = null
    private var lastReportAtMs: Long = 0L
    private var cachedUserId: Pair<String, String>? = null // accountId -> userId

    fun reportPlayStart(track: Track) {
        if (track.id.isEmpty()) return
        enqueue(track.id, seconds = 0)
        sendApplog(
            events = listOf(applogEvent("audio_play", track.id, JSONObject())),
            isPlaying = true,
        )
        reportPlayAction(track.id)
    }

    fun reportPlayFinish(track: Track, seconds: Int) {
        if (seconds < 5 || track.id.isEmpty()) return
        val playedMs = seconds * 1000L
        val totalSeconds = track.durationMs / 1000.0
        val pct = if (totalSeconds > 0) {
            minOf(1.0, playedMs / (totalSeconds * 1000.0))
        } else {
            0.0
        }
        sendApplog(
            events = listOf(
                applogEvent(
                    "audio_over", track.id,
                    JSONObject()
                        .put("duration", playedMs)
                        .put("duration_pct", pct)
                        .put("audio_over_status", "finished"),
                ),
                applogEvent(
                    "audio_finish", track.id,
                    JSONObject()
                        .put("duration", playedMs)
                        .put("duration_pct", pct)
                        .put("audio_finish_status", "finished")
                        .put("foreground_dur", playedMs)
                        .put("background_dur", 0)
                        .put("is_lyrics_move", 0)
                        .put("is_progress_bar_move", 0),
                ),
                applogEvent(
                    "player_metrics", track.id,
                    JSONObject()
                        .put("type", "finish")
                        .put("engine_version", "v4")
                        .put("cost", playedMs)
                        .put("duration", totalSeconds)
                        .put("extra_data", ""),
                ),
            ),
            isPlaying = false,
        )
        // Recently-played: start already wrote this play; only backfill
        // when the start write never happened (e.g. resumed session).
        val recentStart = synchronized(lock) {
            lastReportTrackId == track.id &&
                System.currentTimeMillis() - lastReportAtMs < 3600_000L
        }
        if (recentStart) {
            flushOutbox()
        } else {
            enqueue(track.id, seconds)
        }
    }

    // ---- applog (listening duration) ----

    /** One applog event; params travel as a JSON string. */
    private fun applogEvent(name: String, trackId: String, params: JSONObject): JSONObject {
        val merged = JSONObject()
            .put("group_type", "track")
            .put("group_id", trackId)
            .put("media_type", "track")
        val keys = params.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            merged.put(key, params.opt(key))
        }
        return JSONObject()
            .put("event", name)
            .put("params", merged.toString())
            .put("time", System.currentTimeMillis() / 1000)
    }

    /** Applog envelope carrying account + device identity. */
    private fun applogBody(
        deviceId: String,
        userId: String,
        isPlaying: Boolean,
        events: List<JSONObject>,
    ): JSONObject {
        val custom = JSONObject()
            .put("pc_channel", "official")
            .put("is_playing", if (isPlaying) 1 else 0)
            .put("background_type", "foreground")
        val loggedIn = userId.isNotEmpty()
        return JSONObject()
            .put("caller", "luna.desktop.client")
            .put(
                "user",
                JSONObject()
                    .put("user_unique_id", deviceId)
                    .put("user_type", 12)
                    .put("user_id", userId)
                    .put("user_is_auth", loggedIn)
                    .put("user_is_login", loggedIn)
                    .put("device_id", deviceId),
            )
            .put(
                "header",
                JSONObject()
                    .put("app_id", "386088")
                    .put("app_channel", "official")
                    .put("channel", "official")
                    .put("pc_channel", "official")
                    .put("app_version", SodaHttp.PC_CLIENT_VERSION)
                    .put("os_name", "windows")
                    .put("os_version", "Windows 10")
                    .put("ab_version", "")
                    .put("resolution", "")
                    .put("custom", custom.toString()),
            )
            .put("events", JSONArray(events))
    }

    private fun sendApplog(events: List<JSONObject>, isPlaying: Boolean) {
        if (store.activeCookie() == null) return
        try {
            val deviceId = store.storedPcDevice()?.id ?: store.applogFallbackDeviceId()
            val body = applogBody(deviceId, sodaUserId(), isPlaying, events)
            val payload = body.toString().toByteArray(Charsets.UTF_8)
            val stub = MessageDigest.getInstance("MD5").digest(payload)
                .joinToString("") { "%02X".format(it) }
            http.request(
                url = "https://mcs.zijieapi.com/v1/json",
                method = "POST",
                body = payload,
                contentType = "application/json",
                userAgent = null,
                attachCookie = false,
                extraHeaders = mapOf("X-SS-STUB" to stub),
                timeoutMs = 10_000,
            )
        } catch (_: Exception) {
            // Reporting failure is silent; playback already happened.
        }
    }

    /** Account user_id for applog identity, from pc/me, cached per account. */
    private fun sodaUserId(): String {
        val cookie = store.activeCookie() ?: return ""
        val account = SodaSessionStore.accountId(cookie)
        synchronized(lock) {
            cachedUserId?.let { if (it.first == account) return it.second }
        }
        val url = http.apiUrl("pc/me", SodaHttp.baseQuery())
        val userId = try {
            SodaParsers.parseUserId(http.get(url)) ?: return ""
        } catch (_: Exception) {
            return ""
        }
        if (userId.isEmpty()) return ""
        synchronized(lock) { cachedUserId = account to userId }
        return userId
    }

    // ---- pc/action (play count; sent, counting unproven) ----

    /** Play-count action body (official shape). */
    private fun playActionBody(trackId: String): JSONObject =
        JSONObject().put(
            "actions",
            JSONArray().put(
                JSONObject()
                    .put("action_type", "play")
                    .put("item_type", "track")
                    .put("item_id", trackId)
                    .put("scene_name", "")
                    .put("queue_type", "")
                    .put("sub_queue_type", "")
                    .put("is_collected", false)
                    .put("need_report_feed", false)
                    .put("feed_request_id", "")
                    .put("is_listen_video", false),
            ),
        )

    private fun reportPlayAction(trackId: String) {
        if (store.activeCookie() == null || trackId.isEmpty()) return
        try {
            // No signer: a 200 proves nothing (anonymous gets the same),
            // so this is "sent", never "counted".
            http.postJsonPc("pc/action", playActionBody(trackId))
        } catch (_: Exception) {
            // Silent, as above.
        }
    }

    // ---- recently-played outbox ----

    /** Measured body shape is exactly `{track_ids:[id]}`. */
    private fun recentlyPlayedBody(trackId: String): JSONObject =
        JSONObject().put("track_ids", JSONArray().put(trackId))

    private fun enqueue(trackId: String, seconds: Int) {
        if (trackId.isEmpty() || store.activeCookie() == null) return
        synchronized(lock) {
            lastReportTrackId = trackId
            lastReportAtMs = System.currentTimeMillis()
            val entries = loadOutbox().filter { it.trackId != trackId }.toMutableList()
            entries += OutboxEntry(UUID.randomUUID().toString(), trackId, seconds)
            while (entries.size > 500) entries.removeAt(0)
            saveOutbox(entries)
        }
        flushOutbox()
    }

    /**
     * Sends queued recently-played writes and verifies each landed by
     * native readback (same PC identity). Entries drop after
     * [MAX_ATTEMPTS] failures instead of retrying forever.
     */
    fun flushOutbox() {
        if (store.activeCookie() == null) return
        val entries = synchronized(lock) { loadOutbox() }
        if (entries.isEmpty()) return
        val done = HashSet<String>()
        val bumped = HashMap<String, Int>()
        for (entry in entries) {
            try {
                val data = http.postJsonPc("me/recently-played", recentlyPlayedBody(entry.trackId))
                val code = SodaParsers.statusCode(data)
                if (code != null && code != 0) {
                    bumped[entry.id] = entry.attempts + 1
                    continue
                }
                if (entry.trackId !in recentPlayedTrackIdsNative()) {
                    bumped[entry.id] = entry.attempts + 1
                    continue
                }
                done += entry.id
            } catch (_: Exception) {
                bumped[entry.id] = entry.attempts + 1
            }
        }
        if (done.isEmpty() && bumped.isEmpty()) return
        synchronized(lock) {
            val remaining = loadOutbox()
                .filter { it.id !in done }
                .map { entry ->
                    bumped[entry.id]?.let { entry.copy(attempts = it) } ?: entry
                }
                .filter { it.attempts < MAX_ATTEMPTS }
            saveOutbox(remaining)
        }
    }

    private fun recentPlayedTrackIdsNative(): List<String> {
        val url = http.apiUrl(
            "me/recently-played",
            http.pcClientQuery() + listOf("cursor" to "0", "count" to "100"),
        )
        return try {
            SodaParsers.parseRecentPlays(http.get(url, SodaHttp.LUNA_PC_USER_AGENT))
                .map { it.track.id }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun loadOutbox(): List<OutboxEntry> {
        val raw = store.loadOutboxJson() ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            buildList {
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    val trackId = obj.optString("trackID")
                    if (trackId.isEmpty()) continue
                    add(
                        OutboxEntry(
                            id = obj.optString("id").ifEmpty { UUID.randomUUID().toString() },
                            trackId = trackId,
                            seconds = obj.optInt("seconds", 0),
                            attempts = obj.optInt("attempts", 0),
                        ),
                    )
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun saveOutbox(entries: List<OutboxEntry>) {
        if (entries.isEmpty()) {
            store.saveOutboxJson(null)
            return
        }
        val array = JSONArray()
        for (entry in entries) {
            array.put(
                JSONObject()
                    .put("id", entry.id)
                    .put("trackID", entry.trackId)
                    .put("seconds", entry.seconds)
                    .put("attempts", entry.attempts),
            )
        }
        store.saveOutboxJson(array.toString())
    }

    companion object {
        const val MAX_ATTEMPTS = 3
    }
}
