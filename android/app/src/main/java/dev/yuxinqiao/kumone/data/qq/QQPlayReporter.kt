package dev.yuxinqiao.kumone.data.qq

import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.util.Base64
import java.util.UUID
import java.util.zip.GZIPOutputStream
import java.util.zip.InflaterInputStream

/**
 * QQ play reporting with a persistent outbox — Kotlin reimplementation
 * of iOS QQMusicClient reportPlayStart/reportPlayFinish + flush:
 * each finished play is enqueued on disk first (scoped to the uin),
 * flushing merges pending plays per song, writes count
 * (PlayRecentlyWrite absolute listenCnt with read-back verify) then
 * duration (Android imusic_tj gzip XML), and only then drops the
 * entry. A succeeded stage is marked so a retry never double-counts.
 *
 * 未真机验证 on Android (iOS 会员标识与听歌时长同步亦仍待真机验证）:
 * success is only claimed on explicit server confirmation
 * (module code 0 + read-back for counts; HTTP 2xx + business
 * code 0 for imusic_tj), anything else stays queued for retry.
 */
class QQPlayReporter(
    private val store: QQSessionStore,
    private val api: QQMusicApi,
) {
    private data class Entry(
        val id: String = UUID.randomUUID().toString(),
        val uin: String,
        val songMid: String,
        var songId: String? = null,
        val seconds: Int,
        val lastTime: Long,
        var countDone: Boolean = false,
        var durationDone: Boolean = false,
        val audioDurationMs: Long? = null,
        val vkey: String? = null,
        val singerId: String? = null,
        val coSinger: String? = null,
    )

    private data class Merged(
        val songMid: String,
        val songId: String?,
        val plays: Int,
        val seconds: Int,
        val lastTime: Long,
        val entryIds: List<String>,
        val countPending: Boolean,
        val durationPending: Boolean,
        val audioDurationMs: Long?,
        val vkey: String?,
        val singerId: String?,
        val coSinger: String?,
    )

    private val lock = Any()
    private val flushMutex = Mutex()

    /**
     * Play started: no start write (one finish write per session),
     * but a new QQ play retries whatever the outbox still owes (iOS).
     */
    suspend fun reportPlayStart(track: Track) {
        flushOutbox()
    }

    /** Play finished (or skipped after [seconds] listened; <5s ignored). */
    suspend fun reportPlayFinish(track: Track, seconds: Int) {
        if (seconds < 5) return
        val uin = store.activeUin() ?: run {
            RunLog.warn("qq", "QQ播放上报跳过：未登录QQ音乐")
            return
        }
        if (store.activeCookie() == null) {
            RunLog.warn("qq", "QQ播放上报跳过：QQ登录态缺失")
            return
        }
        val meta = api.meta(track.id)
        synchronized(lock) {
            val entries = loadOutbox().toMutableList()
            entries.add(
                Entry(
                    uin = uin,
                    songMid = track.id,
                    songId = meta?.songId,
                    seconds = seconds,
                    lastTime = System.currentTimeMillis() / 1000,
                    audioDurationMs = track.durationMs.takeIf { it > 0 },
                    vkey = store.cachedVkey(track.id),
                    singerId = meta?.singerId,
                    coSinger = track.artists.ifEmpty { null },
                ),
            )
            // Bound the queue; oldest plays drop first.
            while (entries.size > 500) entries.removeAt(0)
            saveOutbox(entries)
        }
        flushOutbox()
    }

    /** Uploads pending plays for the active uin; others stay queued. */
    suspend fun flushOutbox() {
        val uin = store.activeUin() ?: return
        if (store.activeCookie() == null) return
        if (!flushMutex.tryLock()) return // a running flush re-reads the queue
        try {
            while (true) {
                val mine = synchronized(lock) { loadOutbox().filter { it.uin == uin } }
                if (mine.isEmpty()) return
                var progressed = false
                for (merged in merge(mine)) {
                    if (upload(merged)) progressed = true
                }
                if (!progressed) return // offline/refused: retry next trigger
            }
        } finally {
            flushMutex.unlock()
        }
    }

    private fun merge(entries: List<Entry>): List<Merged> {
        val order = mutableListOf<String>()
        val bySong = mutableMapOf<String, MutableList<Entry>>()
        for (entry in entries) {
            if (entry.songMid !in bySong) order.add(entry.songMid)
            bySong.getOrPut(entry.songMid) { mutableListOf() }.add(entry)
        }
        return order.map { mid ->
            val group = bySong.getValue(mid)
            Merged(
                songMid = mid,
                songId = group.firstNotNullOfOrNull { it.songId },
                plays = group.count { !it.countDone },
                seconds = group.filter { !it.durationDone }.sumOf { it.seconds },
                lastTime = group.maxOf { it.lastTime },
                entryIds = group.map { it.id },
                countPending = group.any { !it.countDone },
                durationPending = group.any { !it.durationDone },
                audioDurationMs = group.firstNotNullOfOrNull { it.audioDurationMs },
                vkey = group.firstNotNullOfOrNull { it.vkey },
                singerId = group.firstNotNullOfOrNull { it.singerId },
                coSinger = group.firstNotNullOfOrNull { it.coSinger },
            )
        }
    }

    /** Count and duration stages are independent; each success persists. */
    private suspend fun upload(merged: Merged): Boolean {
        var songId = merged.songId ?: ""
        var audioDurationMs = merged.audioDurationMs
        var singerId = merged.singerId
        var coSinger = merged.coSinger
        if (songId.isEmpty() || audioDurationMs == null) {
            api.songDetail(merged.songMid)?.let { full ->
                val meta = api.meta(merged.songMid)
                if (songId.isEmpty()) songId = meta?.songId ?: ""
                if (audioDurationMs == null) {
                    audioDurationMs = full.durationMs.takeIf { it > 0 }
                }
                if (singerId == null) singerId = meta?.singerId
                if (coSinger == null && full.artists.isNotEmpty()) coSinger = full.artists
            }
        }
        if (songId.isEmpty()) {
            RunLog.warn(
                "qq",
                "QQ播放上报跳过：拿不到 songid（mid=${merged.songMid}），" +
                    "已留重试队列",
            )
            return false
        }

        var progressed = false
        var countOk = !merged.countPending
        if (merged.countPending) {
            countOk = uploadPlayCount(merged, songId)
            if (countOk) {
                markStage(merged.entryIds, count = true, songId = songId)
                progressed = true
            }
        }
        var durationOk = !merged.durationPending
        if (merged.durationPending) {
            durationOk = reportListeningTime(
                songMid = merged.songMid,
                songId = songId,
                seconds = merged.seconds,
                audioDurationMs = audioDurationMs,
                vkey = merged.vkey,
                singerId = singerId,
                coSinger = coSinger,
            )
            if (durationOk) {
                markStage(merged.entryIds, count = false, songId = songId)
                progressed = true
            }
        }
        if (!countOk || !durationOk) {
            RunLog.warn(
                "qq",
                "QQ播放上报未完成：次数=${if (countOk) "成功" else "失败"}，" +
                    "时长=${if (durationOk) "成功" else "失败"}" +
                    "（${merged.plays}次/${merged.seconds}秒），失败部分留重试队列",
            )
        } else {
            RunLog.info(
                "qq",
                "QQ播放上报成功：${merged.plays}次，时长${merged.seconds}秒",
            )
        }
        if (countOk && durationOk) {
            synchronized(lock) {
                val done = merged.entryIds.toSet()
                saveOutbox(loadOutbox().filter { it.id !in done })
            }
            return true
        }
        return progressed
    }

    /**
     * Count stage: read back, absolute-value write, read back again.
     * code 0 alone is not proof — QQ silently drops writes it dislikes.
     */
    private suspend fun uploadPlayCount(merged: Merged, songId: String): Boolean {
        val rows = tryOrNull { api.recentPlays() } ?: return false
        val current = rows.firstOrNull { it.track.id == merged.songMid }?.plays ?: 0
        val param = JSONObject().put(
            "data",
            JSONArray().put(
                JSONObject()
                    .put("id", songId)
                    .put("type", 2)
                    .put("lastTime", merged.lastTime)
                    .put("listenCnt", maxOf(1, current + merged.plays))
                    .put("auxillaryID", merged.songMid),
            ),
        )
        val data = try {
            api.musicu("music.musicasset.PlayRecentlyWrite", "ReportPlayRecentlyInfo", param)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            return false
        }
        if (api.musicuCode(data) != 0) return false
        val verify = tryOrNull { api.recentPlays() }
            ?.firstOrNull { it.track.id == merged.songMid }?.plays ?: 0
        return verify >= current + merged.plays
    }

    private fun markStage(ids: List<String>, count: Boolean, songId: String) {
        synchronized(lock) {
            val wanted = ids.toSet()
            val entries = loadOutbox().map { entry ->
                if (entry.id !in wanted) entry else entry.copy(
                    countDone = entry.countDone || count,
                    durationDone = entry.durationDone || !count,
                    songId = entry.songId ?: songId,
                )
            }
            saveOutbox(entries)
        }
    }

    // ---- Android listening-time report (imusic_tj) ----
    // The Android client posts gzip XML to stat6.y.qq.com with a cmd=1
    // item, an Android comm carrying GetSession uid/sid, and a stable
    // device identity; reply is 5 zero bytes + zlib JSON, code==0 is
    // the only success signal. QIMEI not implemented (QIMEI36 empty).

    private suspend fun reportListeningTime(
        songMid: String,
        songId: String,
        seconds: Int,
        audioDurationMs: Long?,
        vkey: String?,
        singerId: String?,
        coSinger: String?,
    ): Boolean {
        val uin = store.activeUin() ?: return false
        val cookie = store.activeCookie() ?: return false
        if (seconds !in 1..86_400) return false
        if ((songId.toLongOrNull() ?: 0L) <= 0L) return false
        val fields = QQHttp.cookieFields(cookie)
        val authst = fields["qm_keyst"] ?: fields["qqmusic_key"] ?: ""
        val loginType = fields["tmeLoginType"] ?: fields["login_type"]
        val device = store.androidDevice()
        val session = androidSession(uin, authst, loginType, cookie, device)
        val optime = (System.currentTimeMillis() / 1000).toInt()
        val xml = listeningTimeXml(
            uin = uin, authst = authst, loginType = loginType,
            songId = songId, seconds = seconds,
            audioDurationMs = audioDurationMs ?: seconds * 1000L,
            vkey = vkey ?: store.cachedVkey(songMid) ?: "",
            singerId = singerId ?: "0",
            coSinger = coSinger ?: "",
            optime = optime, session = session, device = device,
        )
        val gz = gzip(xml.toByteArray(Charsets.UTF_8))
        return withContext(Dispatchers.IO) {
            runCatching {
                val resp = QQHttp.request(
                    "POST",
                    "https://stat6.y.qq.com/android/fcgi-bin/imusic_tj",
                    headers = mapOf(
                        "Content-Encoding" to "gzip",
                        "Content-Type" to "application/octet-stream",
                        "Accept" to "*/*",
                        "User-Agent" to "QQMusic 20090008(android ${device.osVersion})",
                    ),
                    body = gz,
                    explicitCookie = cookie,
                    timeoutMs = 10_000,
                )
                resp.status in 200..299 && parseImusicTjResponse(resp.body)?.first == 0
            }.getOrDefault(false)
        }
    }

    private suspend fun androidSession(
        uin: String,
        authst: String,
        loginType: String?,
        cookie: String,
        device: QQSessionStore.AndroidDevice,
    ): QQSessionStore.AndroidSession? {
        store.cachedAndroidSession(uin)?.let { return it }
        val optime = (System.currentTimeMillis() / 1000).toInt()
        val comm = JSONObject()
        for ((k, v) in androidComm(uin, authst, loginType, device, null, optime)) {
            comm.put(k, v)
        }
        val body = JSONObject()
            .put("comm", comm)
            .put(
                "req_0",
                JSONObject().put("module", "music.getSession.session")
                    .put("method", "GetSession")
                    .put(
                        "param",
                        JSONObject().put("uid", "").put("vkey", 0).put("caller", 0),
                    ),
            )
        val session = withContext(Dispatchers.IO) {
            runCatching {
                val resp = QQHttp.request(
                    "POST", "https://u.y.qq.com/cgi-bin/musicu.fcg",
                    headers = mapOf(
                        "Content-Type" to "application/json",
                        "User-Agent" to "QQMusic 20090008(android ${device.osVersion})",
                    ),
                    body = body.toString().toByteArray(Charsets.UTF_8),
                    explicitCookie = cookie,
                    timeoutMs = 10_000,
                )
                if (resp.status !in 200..299) null else parseAndroidSession(resp.body)
            }.getOrNull()
        }
        if (session != null) store.saveAndroidSession(uin, session)
        return session
    }

    private fun parseAndroidSession(data: ByteArray): QQSessionStore.AndroidSession? {
        val root = runCatching { parseJsonObject(data) }.getOrNull() ?: return null
        for (box in listOf(root.obj("req_0"), root.obj("req_1"), root)) {
            val session = box.obj("data").obj("session")
            val uid = session.str("uid")
            val sid = session.str("sid")
            if (uid != null && sid != null) {
                return QQSessionStore.AndroidSession(uid, sid)
            }
        }
        return null
    }

    /** Android comm as ordered pairs; uid/sid only with a session. */
    private fun androidComm(
        uin: String,
        authst: String,
        loginType: String?,
        device: QQSessionStore.AndroidDevice,
        session: QQSessionStore.AndroidSession?,
        optime: Int,
    ): List<Pair<String, String>> {
        val comm = mutableListOf(
            "ct" to "11", "cv" to "20090008", "v" to "20090008",
            "chid" to "10003505", "qq" to uin, "authst" to authst,
            "tmeAppID" to "qqmusic",
            "tmeLoginType" to (loginType ?: "2"),
            "traceid" to "10002_${uin}_$optime",
            "QIMEI36" to "",
            "OpenUDID" to device.openUDID,
            "udid" to device.openUDID,
        )
        session?.let { comm.add("uid" to it.uid) }
        comm.add("OpenUDID2" to device.openUDID2)
        session?.let { comm.add("sid" to it.sid) }
        comm.add("aid" to device.androidID)
        comm.add("os_ver" to device.osVersion)
        comm.add("phonetype" to device.model)
        return comm
    }

    /** timekey: uppercase MD5 of optime + seconds + uin + Android salt. */
    internal fun timekey(optime: Int, seconds: Int, uin: String): String {
        val raw = "$optime$seconds${uin}gk2\$Lh-&l4#!4iow"
        return MessageDigest.getInstance("MD5")
            .digest(raw.toByteArray(Charsets.UTF_8))
            .joinToString("") { String.format("%02X", it) }
    }

    internal fun listeningTimeXml(
        uin: String,
        authst: String,
        loginType: String?,
        songId: String,
        seconds: Int,
        audioDurationMs: Long,
        vkey: String,
        singerId: String,
        coSinger: String,
        optime: Int,
        session: QQSessionStore.AndroidSession?,
        device: QQSessionStore.AndroidDevice,
    ): String {
        fun escAttr(v: String): String = v
            .replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
            .replace("\"", "&quot;").replace("'", "&apos;")
            .replace("\n", "").replace("\r", "")
        fun escText(v: String): String = v
            .replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

        val scene = "{\"screen_on\":1,\"app_in\":1,\"app_time\":$seconds," +
            "\"playpage_time\":${seconds * 2 / 5}}"
        val sceneB64 = Base64.getEncoder()
            .encodeToString(scene.toByteArray(Charsets.UTF_8))
        val attrs = listOf(
            "cmd" to "1", "optime" to optime.toString(),
            "nettype" to "1030", "QQ" to uin,
            "uid" to (session?.uid ?: ""),
            "os" to device.osVersion, "model" to device.model,
            "version" to "20.9.0.8", "songtype" to "0",
            "playtype" to "5", "from" to "8,",
            "openstore" to "0", "crytype" to "2",
            "paytype" to "1", "hijackflag" to "1001",
            "desktoplyric" to "0", "playdevice" to "0",
            "playlist_mode" to "0", "outdev" to "0",
            "url" to "16", "playmode" to "1",
            "repeat_times" to "-1", "string25" to "free",
            "string26" to "n", "string29" to "0",
            "supersound" to "5", "cdn" to "", "cdnip" to "",
            "hasFirstBuffer" to "3", "filetype" to "4",
            "err" to "0", "time2" to "161",
            "issoftdecode" to "1", "component_type" to "-1",
            "wait_time" to "325", "player_retry" to "0",
            "audiotime" to audioDurationMs.toString(),
            "timekey" to timekey(optime, seconds, uin),
            "co_singer" to coSinger, "vkey" to vkey,
            "time" to seconds.toString(),
            "play_duration_mi" to (seconds * 1000).toString(),
            "errcode" to "", "play_speed" to "1.0",
            "vip_level" to "69632", "audio_effect" to "0:0",
            "string27" to sceneB64, "songid" to songId,
            "singerid" to singerId, "fversion" to "0",
            "buildver" to "1",
        )
        val sb = StringBuilder()
        sb.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\r\n<root>\r\n")
        // XML root always carries uid/sid elements (empty without session).
        val comm = androidComm(
            uin, authst, loginType, device,
            session ?: QQSessionStore.AndroidSession("", ""), optime,
        )
        for ((key, value) in comm) {
            sb.append("    <$key>${escText(value)}</$key>\r\n")
        }
        sb.append("    <cid>228</cid>\r\n    <item")
        for ((key, value) in attrs) {
            sb.append(" $key=\"${escAttr(value)}\"")
        }
        sb.append("/>\r\n</root>")
        return sb.toString()
    }

    /** Reply: 5 zero bytes + zlib JSON (plain JSON also accepted). */
    internal fun parseImusicTjResponse(data: ByteArray): Pair<Int, String>? {
        val payload: ByteArray = when {
            data.isNotEmpty() && data[0] == '{'.code.toByte() -> data
            data.size > 5 && data.take(5).all { it == 0.toByte() } ->
                inflateZlib(data.copyOfRange(5, data.size)) ?: return null
            else -> return null
        }
        val root = runCatching { parseJsonObject(payload) }.getOrNull() ?: return null
        val code = root.intOrNull("code") ?: return null
        return code to (root.str("msg", "errmsg") ?: "")
    }

    private fun inflateZlib(data: ByteArray): ByteArray? = runCatching {
        InflaterInputStream(ByteArrayInputStream(data)).use { input ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(8192)
            while (out.size() <= 64 * 1024) {
                val n = input.read(buf)
                if (n < 0) break
                out.write(buf, 0, n)
            }
            out.toByteArray().takeIf { it.isNotEmpty() }
        }
    }.getOrNull()

    private fun gzip(data: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        GZIPOutputStream(out).use { it.write(data) }
        return out.toByteArray()
    }

    // ---- Outbox persistence (JSON in the QQ prefs file) ----

    private fun loadOutbox(): List<Entry> {
        val raw = store.rawString(OUTBOX_KEY) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            (0 until array.length()).mapNotNull { i ->
                val o = array.optJSONObject(i) ?: return@mapNotNull null
                Entry(
                    id = o.optString("id").ifEmpty { UUID.randomUUID().toString() },
                    uin = o.optString("uin"),
                    songMid = o.optString("songMid"),
                    songId = o.optString("songId").ifEmpty { null },
                    seconds = o.optInt("seconds"),
                    lastTime = o.optLong("lastTime"),
                    countDone = o.optBoolean("countDone"),
                    durationDone = o.optBoolean("durationDone"),
                    audioDurationMs = o.optLong("audioDurationMs", 0L).takeIf { it > 0 },
                    vkey = o.optString("vkey").ifEmpty { null },
                    singerId = o.optString("singerId").ifEmpty { null },
                    coSinger = o.optString("coSinger").ifEmpty { null },
                ).takeIf { it.uin.isNotEmpty() && it.songMid.isNotEmpty() }
            }
        } catch (e: Exception) {
            emptyList()
        }
    }

    private fun saveOutbox(entries: List<Entry>) {
        val array = JSONArray()
        for (e in entries) {
            val o = JSONObject()
                .put("id", e.id).put("uin", e.uin).put("songMid", e.songMid)
                .put("seconds", e.seconds).put("lastTime", e.lastTime)
                .put("countDone", e.countDone).put("durationDone", e.durationDone)
            e.songId?.let { o.put("songId", it) }
            e.audioDurationMs?.let { o.put("audioDurationMs", it) }
            e.vkey?.let { o.put("vkey", it) }
            e.singerId?.let { o.put("singerId", it) }
            e.coSinger?.let { o.put("coSinger", it) }
            array.put(o)
        }
        store.putRawString(OUTBOX_KEY, array.toString())
    }

    companion object {
        private const val OUTBOX_KEY = "qqPlayReportOutbox.v1"
    }
}
