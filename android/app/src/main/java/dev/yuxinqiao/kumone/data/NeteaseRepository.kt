package dev.yuxinqiao.kumone.data

import android.content.Context
import dev.yuxinqiao.kumone.core.FfiKugouMatch
import dev.yuxinqiao.kumone.core.FfiLyricLine
import dev.yuxinqiao.kumone.core.FfiPlaybackData
import dev.yuxinqiao.kumone.core.FfiPlaylistDetail
import dev.yuxinqiao.kumone.core.FfiPlaylistSummary
import dev.yuxinqiao.kumone.core.FfiRequestSpec
import dev.yuxinqiao.kumone.core.FfiSearchTrack
import dev.yuxinqiao.kumone.core.FfiUnblockRequest
import dev.yuxinqiao.kumone.core.FfiUnblockTrack
import dev.yuxinqiao.kumone.core.FfiUserProfile
import dev.yuxinqiao.kumone.core.buildDailySongsRequest
import dev.yuxinqiao.kumone.core.buildLyricRequest
import dev.yuxinqiao.kumone.core.buildPersonalizedPlaylistsRequest
import dev.yuxinqiao.kumone.core.buildPlaylistDetailRequest
import dev.yuxinqiao.kumone.core.buildQrCheckRequest
import dev.yuxinqiao.kumone.core.buildQrKeyRequest
import dev.yuxinqiao.kumone.core.buildRecommendResourceRequest
import dev.yuxinqiao.kumone.core.buildSongSearchRequest
import dev.yuxinqiao.kumone.core.buildSongUrlRequest
import dev.yuxinqiao.kumone.core.buildUserAccountRequest
import dev.yuxinqiao.kumone.core.buildUserPlaylistsRequest
import dev.yuxinqiao.kumone.core.clearAuthCookies
import dev.yuxinqiao.kumone.core.decodeDailySongsResponse
import dev.yuxinqiao.kumone.core.decodeLyricsResponse
import dev.yuxinqiao.kumone.core.decodePersonalizedPlaylistsResponse
import dev.yuxinqiao.kumone.core.decodePlaylistDetailResponse
import dev.yuxinqiao.kumone.core.decodeQrCheckResponse
import dev.yuxinqiao.kumone.core.decodeQrKeyResponse
import dev.yuxinqiao.kumone.core.decodeRecommendResourceResponse
import dev.yuxinqiao.kumone.core.decodeSongSearchResponse
import dev.yuxinqiao.kumone.core.decodeSongUrlResponse
import dev.yuxinqiao.kumone.core.decodeUserAccountResponse
import dev.yuxinqiao.kumone.core.decodeUserPlaylistsResponse
import dev.yuxinqiao.kumone.core.ingestCookieString
import dev.yuxinqiao.kumone.core.isLoggedIn as coreIsLoggedIn
import dev.yuxinqiao.kumone.core.unblockDecodeKugouSearchResponse
import dev.yuxinqiao.kumone.core.unblockDecodeKugouTrackResponse
import dev.yuxinqiao.kumone.core.unblockDecodeKuwoConvertResponse
import dev.yuxinqiao.kumone.core.unblockDecodeKuwoSearchResponse
import dev.yuxinqiao.kumone.core.unblockDecodePyncmdResponse
import dev.yuxinqiao.kumone.core.unblockKugouSearchRequest
import dev.yuxinqiao.kumone.core.unblockKugouTrackRequest
import dev.yuxinqiao.kumone.core.unblockKuwoConvertRequest
import dev.yuxinqiao.kumone.core.unblockKuwoSearchRequest
import dev.yuxinqiao.kumone.core.unblockPyncmdRequest
import dev.yuxinqiao.kumone.data.netease.NeteaseAccountStore
import dev.yuxinqiao.kumone.data.netease.NeteaseCloudPage
import dev.yuxinqiao.kumone.data.netease.NeteaseExtras
import dev.yuxinqiao.kumone.data.netease.NeteasePlaylistPage
import dev.yuxinqiao.kumone.data.netease.NeteaseToplist
import dev.yuxinqiao.kumone.data.netease.NeteaseWebClient
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Thin Android transport around the shared Rust protocol core.
 *
 * Rust owns request construction, crypto, response decoding, unblock provider
 * protocol and deterministic business rules. Android owns HTTP I/O and durable
 * cookie storage.
 */
class NeteaseRepository(context: Context) {
    private val appContext = context.applicationContext
    private val session = SessionStore(appContext)
    private val diagnostics = DiagnosticsStore(appContext)
    private val trackCache = ConcurrentHashMap<Long, FfiSearchTrack>()

    // Multi-account slots: LocalStore holds the UI list (no credentials),
    // NeteaseAccountStore holds each slot's cookie jar. The Rust core is
    // stateless — every builder takes the cookie map — so "switching the
    // core login" is exactly swapping the shared session jar, which
    // syncAccountSlot() does before requests. UniFFI surface used here:
    // isLoggedIn(cookies) / clearAuthCookies(cookies) /
    // ingestCookieString(cookies, raw), all pure functions.
    private val localStore = LocalStore(appContext)
    private val accountStore = NeteaseAccountStore(appContext)
    private val extras: NeteaseExtras by lazy {
        NeteaseExtras(NeteaseWebClient(appContext))
    }

    init {
    syncAccountSlot()
    }

    fun isLoggedIn(): Boolean {
        syncAccountSlot()
        return coreIsLoggedIn(session.snapshot())
    }

    /** Logs out the active slot: clears the shared jar and removes that
     *  slot's saved jar so a later sync cannot resurrect it. Other saved
     *  accounts stay switchable (iOS: 登一个不能挤掉另一个）. */
    fun logout() {
        accountStore.activeAccountId()?.let { accountStore.removeAccount(it) }
        accountStore.clearActiveAccount()
        session.replace(clearAuthCookies(session.snapshot()))
    }

    /** Saved NetEase slots (credential side) for the account switcher. */
    fun accountSlots(): List<AccountSlot> = accountStore.accountSlots()

    /**
     * Switches the active NetEase account: swaps the shared session jar
     * to the slot's saved cookies (that is the whole Rust-core login
     * state) and mirrors the active flag into LocalStore. Returns false
     * when the slot has no saved jar (login predates slot capture;
     * re-login captures it).
     */
    fun switchAccount(id: String): Boolean {
        if (!accountStore.setActiveAccount(id)) return false
        val jar = accountStore.accounts().firstOrNull { it.id == id }?.cookies
            ?: return false
        session.replace(jar)
        localStore.setActiveAccount(id, MusicPlatform.NETEASE)
        return true
    }

    /**
     * Deletes one NetEase slot locally (no server logout). If it was
     * active, the next saved slot is promoted into the shared jar; when
     * none remain the jar's auth cookies are cleared. Returns the
     * promoted slot id, or null when signed out.
     */
    fun removeAccount(id: String): String? {
        val wasActive = accountStore.activeAccountId() == id ||
            session.snapshot()["MUSIC_U"] ==
            accountStore.accounts().firstOrNull { it.id == id }
                ?.cookies?.get("MUSIC_U")
        val promoted = accountStore.removeAccount(id)
        localStore.removeAccountSlot(id, MusicPlatform.NETEASE)
        if (!wasActive) return promoted
        val jar = promoted?.let { promotedId ->
            accountStore.accounts().firstOrNull { it.id == promotedId }?.cookies
        }
        if (promoted != null && jar != null) {
            localStore.setActiveAccount(promoted, MusicPlatform.NETEASE)
            session.replace(jar)
            return promoted
        }
        accountStore.clearActiveAccount()
        session.replace(clearAuthCookies(session.snapshot()))
        return null
    }

    /**
     * Follows the LocalStore active flag (what the accounts page flips
     * on 切换/删除） into the credential store + shared jar, so those UI
     * actions take effect on the next request even though the page does
     * not call [switchAccount] directly. No-ops until a jar has been
     * captured (see [account]); a UI slot without a saved jar keeps the
     * current jar instead of logging the user out.
     */
    private fun syncAccountSlot() {
        runCatching {
            val saved = accountStore.accounts()
            if (saved.isEmpty()) return
            val uiSlots = localStore.accountSlots(MusicPlatform.NETEASE)
            if (uiSlots.isEmpty()) {
                // Every NetEase slot was deleted in the UI: drop the
                // saved jars and the login with them.
                saved.forEach { accountStore.removeAccount(it.id) }
                accountStore.clearActiveAccount()
                session.replace(clearAuthCookies(session.snapshot()))
                return
            }
            // Prune jars whose UI slot was deleted, but only when the
            // two lists share at least one id — otherwise the UI ids
            // are legacy fallbacks ("netease-main") and pruning would
            // delete the only captured jar.
            if (saved.any { slot -> uiSlots.any { it.id == slot.id } }) {
                saved.filter { slot -> uiSlots.none { it.id == slot.id } }
                    .forEach { accountStore.removeAccount(it.id) }
            }
            val uiActive = uiSlots.firstOrNull { it.active }
            if (uiActive == null) {
                // Logged out (logout removes the active UI slot without
                // promoting another): clear the jar, keep saved slots.
                accountStore.clearActiveAccount()
                if (coreIsLoggedIn(session.snapshot())) {
                    session.replace(clearAuthCookies(session.snapshot()))
                }
                return
            }
            if (accountStore.activeAccountId() != uiActive.id &&
                accountStore.setActiveAccount(uiActive.id)
            ) {
                val jar = accountStore.accounts()
                    .firstOrNull { it.id == uiActive.id }?.cookies
                if (jar != null &&
                    session.snapshot()["MUSIC_U"] != jar["MUSIC_U"]
                ) {
                    session.replace(jar)
                }
            }
        }
    }

    fun exportDiagnostics(): String {
        val file = File(appContext.filesDir, "diagnostics.json")
        file.writeText(diagnostics.json(), Charsets.UTF_8)
        return file.absolutePath
    }

    suspend fun beginQrLogin(): QrLoginSession = withContext(Dispatchers.IO) {
        syncAccountSlot()
        // Adding another account overwrites the shared jar during QR
        // check; make sure the current account's jar is saved first so
        // it stays switchable instead of being evicted (iOS rule).
        accountStore.refreshActiveCookies(session.snapshot())
        val requestResult = buildQrKeyRequest(session.snapshot())
        val request = requestResult.request
            ?: error(requestResult.error ?: "Unable to create QR login request")
        val decoded = decodeQrKeyResponse(execute(request))
        decoded.error?.let(::error)
        QrLoginSession(
            key = decoded.key ?: error("网易云未返回登录二维码，请重试"),
            url = decoded.url ?: error("网易云未返回登录二维码，请重试"),
        )
    }

    suspend fun checkQrLogin(key: String): QrLoginStatus = withContext(Dispatchers.IO) {
        val requestResult = buildQrCheckRequest(key, session.snapshot())
        val request = requestResult.request
            ?: error(requestResult.error ?: "Unable to build QR check request")
        val decoded = decodeQrCheckResponse(execute(request))
        decoded.error?.let(::error)
        QrLoginStatus(
            code = decoded.code,
            state = decoded.state,
            message = decoded.message,
            nickname = decoded.nickname,
            avatarUrl = decoded.avatarUrl,
        )
    }

    suspend fun account(): FfiUserProfile? = withContext(Dispatchers.IO) {
        syncAccountSlot()
        val requestResult = buildUserAccountRequest(session.snapshot())
        val request = requestResult.request
            ?: error(requestResult.error ?: "Unable to build account request")
        val decoded = decodeUserAccountResponse(execute(request))
        decoded.error?.let(::error)
        // Capture/refresh this account's slot jar. This is what makes a
        // later 账号切换 able to restore it; login success already calls
        // account(), so no login-page wiring is needed for capture.
        decoded.profile?.takeIf { it.userId > 0 }?.let { profile ->
            accountStore.upsertAccount(
                id = profile.userId.toString(),
                cookies = session.snapshot(),
                nickname = profile.nickname,
                avatarUrl = profile.avatarUrl,
            )
        }
        decoded.profile
    }

    /**
     * 黑胶/SVIP membership with level from the membership-info endpoint
     * the web client uses (iOS `NeteaseAPI.vipMembership`): `redVipLevel`
     * carries the SVIP level (e.g. 黑胶SVIP Lv7). Best-effort — null when
     * the endpoint answers nothing usable; caller falls back to the
     * profile's `vipType` (badge without level). Never fabricates a level.
     */
    suspend fun vipMembership(): MembershipBadgeInfo? {
        syncAccountSlot()
        val client = NeteaseWebClient(appContext)
        for (path in listOf("/music-vip-membership/front/vip/info", "/vip/info")) {
            val info = runCatching { parseVipMembership(client.weapi(path)) }.getOrNull()
            if (info != null) return info
        }
        return null
    }

    /** Tolerant parser mirroring iOS `parseVipMembership`. */
    private fun parseVipMembership(root: JSONObject): MembershipBadgeInfo? {
        val payload = root.optJSONObject("data") ?: root
        fun intOf(dict: JSONObject?, vararg keys: String): Int? {
            if (dict == null) return null
            for (key in keys) {
                if (!dict.has(key) || dict.isNull(key)) continue
                dict.optString(key).toIntOrNull()?.let { return it }
                val value = dict.optInt(key, Int.MIN_VALUE)
                if (value != Int.MIN_VALUE) return value
            }
            return null
        }
        fun isActive(dict: JSONObject?): Boolean {
            if (dict == null) return false
            // expireTime is epoch ms; 0/absent means no package.
            intOf(dict, "expireTime", "expire_time")?.let {
                return it.toLong() > System.currentTimeMillis()
            }
            return intOf(dict, "vipCode", "vip_code") != null
        }
        val associator = payload.optJSONObject("associator")
        val musicPackage = payload.optJSONObject("musicPackage")
        val redVipLevel = intOf(payload, "redVipLevel", "red_vip_level")
        if (redVipLevel != null && redVipLevel > 0) {
            return MembershipBadgeInfo(MembershipKind.NETEASE_SVIP, redVipLevel)
        }
        if (isActive(associator) || isActive(musicPackage)) {
            return MembershipBadgeInfo(
                MembershipKind.NETEASE_VINYL,
                intOf(associator, "vipLevel", "vip_level", "level"),
            )
        }
        return null
    }

    suspend fun userPlaylists(uid: Long, limit: Long = 100, offset: Long = 0): List<FfiPlaylistSummary> =
        withContext(Dispatchers.IO) {
            syncAccountSlot()
            val requestResult = buildUserPlaylistsRequest(uid, limit, offset, session.snapshot())
            val request = requestResult.request
                ?: error(requestResult.error ?: "Unable to build library request")
            val decoded = decodeUserPlaylistsResponse(execute(request))
            decoded.error?.let(::error)
            decoded.playlists
        }

    suspend fun personalizedPlaylists(limit: Long = 12): List<FfiPlaylistSummary> =
        withContext(Dispatchers.IO) {
            syncAccountSlot()
            val requestResult = buildPersonalizedPlaylistsRequest(limit, session.snapshot())
            val request = requestResult.request
                ?: error(requestResult.error ?: "Unable to build recommendation request")
            val decoded = decodePersonalizedPlaylistsResponse(execute(request))
            decoded.error?.let(::error)
            decoded.playlists
        }

    suspend fun recommendedPlaylists(): List<FfiPlaylistSummary> = withContext(Dispatchers.IO) {
        syncAccountSlot()
        val requestResult = buildRecommendResourceRequest(session.snapshot())
        val request = requestResult.request
            ?: error(requestResult.error ?: "Unable to build personalized recommendation request")
        val decoded = decodeRecommendResourceResponse(execute(request))
        decoded.error?.let(::error)
        decoded.playlists
    }

    suspend fun dailySongs(): List<FfiSearchTrack> = withContext(Dispatchers.IO) {
        syncAccountSlot()
        val requestResult = buildDailySongsRequest(session.snapshot())
        val request = requestResult.request
            ?: error(requestResult.error ?: "Unable to build daily songs request")
        val decoded = decodeDailySongsResponse(execute(request))
        decoded.error?.let(::error)
        rememberTracks(decoded.tracks)
    }

    suspend fun playlistDetail(id: Long): FfiPlaylistDetail = withContext(Dispatchers.IO) {
        syncAccountSlot()
        val requestResult = buildPlaylistDetailRequest(id, session.snapshot())
        val request = requestResult.request
            ?: error(requestResult.error ?: "Unable to build playlist request")
        val decoded = decodePlaylistDetailResponse(execute(request))
        decoded.error?.let(::error)
        val detail = decoded.detail ?: error("网易云未返回歌单详情，请重试")
        rememberTracks(detail.tracks)
        detail
    }

    suspend fun searchSongs(query: String, limit: Long = 30, offset: Long = 0): SearchPage =
        withContext(Dispatchers.IO) {
            syncAccountSlot()
            val requestResult = buildSongSearchRequest(
                keywords = query.trim(),
                limit = limit,
                offset = offset,
                cookies = session.snapshot(),
                requestId = requestId(),
                buildVersion = buildVersion(),
            )
            val request = requestResult.request
                ?: error(requestResult.error ?: "Unable to build search request")
            val decoded = decodeSongSearchResponse(execute(request))
            decoded.error?.let(::error)
            SearchPage(rememberTracks(decoded.songs), decoded.total)
        }

    /**
     * Compatibility entry point used by the Compose player. Tracks returned by
     * search/home/playlist APIs are cached so provider fallbacks retain title,
     * artist and duration without duplicating those fields in UI callbacks.
     */
    suspend fun resolvePlayback(trackId: Long, level: String = "standard"): PlaybackResolution =
        withContext(Dispatchers.IO) {
            syncAccountSlot()
            val track = trackCache[trackId]
            if (track != null) {
                return@withContext resolvePlaybackInternal(track, level)
            }

            runCatching { resolveNeteasePlayback(trackId, level) }
                .map { PlaybackResolution(url = it.url, source = "netease") }
                .getOrElse { neteaseError ->
                    val pyncmdOnlyTarget = FfiUnblockTrack(
                        id = trackId,
                        name = "",
                        artistName = "",
                        durationMs = 0,
                    )
                    runCatching {
                        unblockDecodePyncmdResponse(
                            executeUnblock(unblockPyncmdRequest(pyncmdOnlyTarget)),
                        )
                    }.getOrNull()?.let { url ->
                        return@withContext PlaybackResolution(url = url, source = "pyncmd")
                    }
                    error(neteaseError.message ?: "没有可播放的音源")
                }
        }

    suspend fun resolvePlayback(track: FfiSearchTrack, level: String = "standard"): PlaybackResolution =
        withContext(Dispatchers.IO) {
            syncAccountSlot()
            trackCache[track.id] = track
            resolvePlaybackInternal(track, level)
        }

    suspend fun lyrics(trackId: Long): LyricsPage = withContext(Dispatchers.IO) {
        syncAccountSlot()
        val requestResult = buildLyricRequest(trackId, session.snapshot())
        val request = requestResult.request
            ?: error(requestResult.error ?: "歌词请求失败，请重试")
        val decoded = decodeLyricsResponse(execute(request))
        decoded.error?.let(::error)
        LyricsPage(
            lines = decoded.lines,
            isInstrumental = decoded.isInstrumental,
            contributor = decoded.contributor,
            translationContributor = decoded.translationContributor,
        )
    }

    // ---- 精选分类 / 排行榜 / 云盘 (NeteaseExtras, iOS NeteaseAPI shapes) ----

    /** 精选分类歌单 / 汽水场景网易云货架 (iOS topPlaylists). */
    suspend fun topPlaylists(
        category: String,
        limit: Int = 50,
        offset: Int = 0,
    ): NeteasePlaylistPage {
        syncAccountSlot()
        return extras.topPlaylists(category, limit = limit, offset = offset)
    }

    /** 精品歌单 (iOS highQualityPlaylists). */
    suspend fun highQualityPlaylists(
        category: String = "全部",
        limit: Int = 50,
        before: Long = 0L,
    ): NeteasePlaylistPage {
        syncAccountSlot()
        return extras.highQualityPlaylists(category, limit, before)
    }

    /** 排行榜 (iOS toplists). */
    suspend fun toplists(): List<NeteaseToplist> {
        syncAccountSlot()
        return extras.toplists()
    }

    /** 音乐云盘 (iOS cloudSongs). */
    suspend fun cloudSongs(limit: Int = 1000, offset: Int = 0): NeteaseCloudPage {
        syncAccountSlot()
        return extras.cloudSongs(limit, offset)
    }

    /** Read-only GitHub Release check. Android delegates installation to the
     * system/browser; it never attempts to bypass package-signature policy. */
    suspend fun latestRelease(): ReleaseInfo = withContext(Dispatchers.IO) {
        val connection = (URL("https://api.github.com/repos/3012723276-dot/Pinely/releases/latest")
            .openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 10_000
            readTimeout = 10_000
            setRequestProperty("Accept", "application/vnd.github+json")
            setRequestProperty("User-Agent", "Pinely Android")
        }
        try {
            val status = connection.responseCode
            val body = (if (status in 200..299) connection.inputStream else connection.errorStream)
                ?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (status !in 200..299) error("检查更新失败（HTTP $status）")
            val json = org.json.JSONObject(body)
            ReleaseInfo(
                version = json.optString("tag_name")
                    .removePrefix("android-v")
                    .removePrefix("downstream-v")
                    .removePrefix("v"),
                url = json.optString("html_url"),
            )
        } finally {
            connection.disconnect()
        }
    }

    private fun resolvePlaybackInternal(track: FfiSearchTrack, level: String): PlaybackResolution {
        var lastError: Throwable? = null
        listOf(level, "lossless", "exhigh", "standard").distinct().forEach { candidate ->
            runCatching { resolveNeteasePlayback(track.id, candidate) }
                .onSuccess { resolved ->
                    return PlaybackResolution(url = resolved.url, source = "netease")
                }
                .onFailure { lastError = it }
        }
        return resolveUnblocked(track)
            ?: error(lastError?.message ?: "没有可播放的音源")
    }

    private fun resolveNeteasePlayback(trackId: Long, level: String): FfiPlaybackData {
        val requestResult = buildSongUrlRequest(
            trackId = trackId,
            level = level,
            cookies = session.snapshot(),
            requestId = requestId(),
            buildVersion = buildVersion(),
        )
        val request = requestResult.request
            ?: error(requestResult.error ?: "播放请求失败，请重试")
        val decoded = decodeSongUrlResponse(execute(request), trackId)
        decoded.error?.let(::error)
        return decoded.data ?: error("网易云未返回播放地址")
    }

    private fun resolveUnblocked(track: FfiSearchTrack): PlaybackResolution? {
        val target = FfiUnblockTrack(
            id = track.id,
            name = track.name,
            artistName = track.artistNames.substringBefore(" / "),
            durationMs = track.durationMs,
        )

        runCatching {
            val response = executeUnblock(unblockPyncmdRequest(target))
            unblockDecodePyncmdResponse(response)
        }.getOrNull()?.let { url ->
            return PlaybackResolution(url = url, source = "pyncmd")
        }

        runCatching {
            val searchBody = executeUnblock(unblockKuwoSearchRequest(target))
            val match = unblockDecodeKuwoSearchResponse(searchBody, target.durationMs)
                ?: return@runCatching null
            val convertBody = executeUnblock(unblockKuwoConvertRequest(match.rid))
            unblockDecodeKuwoConvertResponse(convertBody)
        }.getOrNull()?.let { url ->
            return PlaybackResolution(url = url, source = "kuwo")
        }

        runCatching {
            val searchBody = executeUnblock(unblockKugouSearchRequest(target))
            val match: FfiKugouMatch = unblockDecodeKugouSearchResponse(searchBody, target.durationMs)
                ?: return@runCatching null
            val trackBody = executeUnblock(unblockKugouTrackRequest(match))
            unblockDecodeKugouTrackResponse(trackBody)
        }.getOrNull()?.let { url ->
            return PlaybackResolution(url = url, source = "kugou")
        }

        return null
    }

    private fun rememberTracks(tracks: List<FfiSearchTrack>): List<FfiSearchTrack> {
        tracks.forEach { trackCache[it.id] = it }
        return tracks
    }

    private fun execute(request: FfiRequestSpec): String {
        var attempt = 0
        while (true) {
            try {
                return executeOnce(request)
            } catch (error: Throwable) {
                diagnostics.record(error.message.orEmpty())
                val message = error.message.orEmpty()
                val retryable = message.contains("HTTP 408") || message.contains("HTTP 429") ||
                    message.contains("HTTP 500") || message.contains("HTTP 502") ||
                    message.contains("HTTP 503") || message.contains("timed out", ignoreCase = true)
                if (!retryable || attempt >= 1) throw error
                attempt += 1
                Thread.sleep(350L)
            }
        }
    }

    private fun executeOnce(request: FfiRequestSpec): String {
        val connection = (URL(request.url).openConnection() as HttpURLConnection).apply {
            requestMethod = request.method
            connectTimeout = 15_000
            readTimeout = 20_000
            instanceFollowRedirects = true
            request.headers.forEach { (name, value) -> setRequestProperty(name, value) }
            if (request.body.isNotEmpty()) {
                doOutput = true
                outputStream.use { stream ->
                    stream.write(request.body.toByteArray(Charsets.UTF_8))
                }
            }
        }

        return try {
            val status = connection.responseCode
            absorbCookies(connection)
            val stream = if (status in 200..399) connection.inputStream else connection.errorStream
            val body = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (status !in 200..399) {
                error("网易云接口异常（HTTP $status）")
            }
            body
        } finally {
            connection.disconnect()
        }
    }

    private fun executeUnblock(request: FfiUnblockRequest): String {
        val connection = (URL(request.url).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 10_000
            readTimeout = 10_000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", request.userAgent)
        }
        return try {
            val status = connection.responseCode
            if (status !in 200..299) error("音源接口异常（HTTP $status）")
            connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        } finally {
            connection.disconnect()
        }
    }

    private fun absorbCookies(connection: HttpURLConnection) {
        val raw = connection.headerFields
            .filterKeys { key -> key?.equals("Set-Cookie", ignoreCase = true) == true }
            .values
            .flatten()
            .filter(String::isNotBlank)
            .joinToString(";;")
        if (raw.isNotEmpty()) {
            session.replace(ingestCookieString(session.snapshot(), raw))
            // Keep the active slot's saved jar fresh (guarded inside:
            // a changed MUSIC_U from a new login never overwrites it).
            accountStore.refreshActiveCookies(session.snapshot())
        }
    }

    private fun requestId(): String =
        (System.currentTimeMillis() % 100_000_000L).toString().padStart(8, '0')

    private fun buildVersion(): String = (System.currentTimeMillis() / 1000L).toString()
}

data class QrLoginSession(
    val key: String,
    val url: String,
)

data class QrLoginStatus(
    val code: Long,
    val state: String,
    val message: String?,
    val nickname: String?,
    val avatarUrl: String?,
)

data class PlaybackResolution(
    val url: String,
    val source: String,
)

data class SearchPage(
    val songs: List<FfiSearchTrack>,
    val total: Long,
)

data class LyricsPage(
    val lines: List<FfiLyricLine>,
    val isInstrumental: Boolean,
    val contributor: String?,
    val translationContributor: String?,
)

data class ReleaseInfo(
    val version: String,
    val url: String,
)

private class SessionStore(context: Context) {
    private val preferences = context.getSharedPreferences("netease-session", Context.MODE_PRIVATE)

    fun snapshot(): Map<String, String> = preferences.all.mapNotNull { (key, value) ->
        (value as? String)?.let { key to it }
    }.toMap()

    fun replace(values: Map<String, String>) {
        preferences.edit().clear().apply {
            values.forEach { (key, value) -> putString(key, value) }
        }.apply()
    }
}

private class DiagnosticsStore(context: Context) {
    private val preferences = context.getSharedPreferences("kumone-diagnostics", Context.MODE_PRIVATE)
    private val versionName = runCatching {
        context.packageManager.getPackageInfo(context.packageName, 0).versionName
    }.getOrNull().orEmpty()

    fun record(message: String) {
        preferences.edit()
            .putLong("request_count", preferences.getLong("request_count", 0L) + 1L)
            .putString("last_error", message.take(240))
            .apply()
    }

    fun json(): String = org.json.JSONObject()
        .put("schema_version", 1)
        .put("product", "pinely")
        .put("platform", "android")
        .put("app_version", versionName)
        .put("privacy", org.json.JSONObject().put("redacted", true).put("network_upload", false))
        .put(
            "events",
            org.json.JSONArray().put(
                org.json.JSONObject()
                    .put("request_count", preferences.getLong("request_count", 0L))
                    .put("last_error", preferences.getString("last_error", null)),
            ),
        )
        .toString(2)
}
