package dev.yuxinqiao.kumone.data.soda

import android.content.Context
import dev.yuxinqiao.kumone.data.AccountSlot
import dev.yuxinqiao.kumone.data.LyricLine
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.PlatformClient
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.Track
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Soda （汽水音乐） platform client — Android port of iOS SodaMusicClient
 * (0.1.7). Coordinator wiring: replace the Beta1 SodaMusicClient
 * skeleton in PlatformClients.create with
 * `MusicPlatform.SODA to SodaPlatformClientImpl(context)`.
 *
 * Playback contract (never violated): resolve returns a full track only.
 * Preview-only throws [PreviewOnlyException] so the grey-track
 * 查看音源 chain takes over; a preview URL is never handed to the
 * player or a download. CENC streams are decrypted to a local file and
 * resolve returns its file:// URI.
 *
 * Not ported from iOS: the car （车机） channel (ticket chain / mget /
 * car feed). Android login is PC scan only, which carries no car
 * ticket; catalog tracks never used the car leg on iOS either.
 * Non-track entities (Douyin originals/clips) therefore resolve via
 * h5 + same-name fallback here instead of car-first.
 */
class SodaPlatformClientImpl(context: Context) : PlatformClient {

    override val platform: MusicPlatform = MusicPlatform.SODA

    private val appContext: Context = context.applicationContext
    val sessionStore: SodaSessionStore = SodaSessionStore(appContext)
    internal val http: SodaHttp = SodaHttp(sessionStore)
    private val reporter: SodaReporter = SodaReporter(sessionStore, http)

    /** PC scan-login helper for the login UI (WebView stays UI-owned). */
    val loginHelper: SodaPcLoginHelper = SodaPcLoginHelper(http)

    // ---- search ----

    override suspend fun search(keyword: String): List<Track> =
        searchAll(keyword).tracks

    /**
     * 综合 search: search/all carries tracks/artists/albums/playlists;
     * search/playlist tops up playlists. (search/track answers empty
     * without signing, so it is never used.)
     */
    suspend fun searchAll(keyword: String): SodaSearchResult = io {
        val query = keyword.trim()
        if (query.isEmpty()) return@io SodaSearchResult()
        val all = parseSearchChecked("all", query)
        var playlists = all.playlists
        try {
            val more = SodaParsers.parseSearch(searchData("playlist", query))
            val known = playlists.map { it.id }.toSet()
            playlists = playlists + more.playlists.filter { it.id !in known }
        } catch (e: Exception) {
            // Playlist top-up is best-effort; 综合 results already
            // stand. Logged, not swallowed: a dead top-up every time
            // is exactly the kind of thing the run log exists for.
            RunLog.warn("qishui", "汽水综合搜索歌单补齐失败，保留综合结果", e)
        }
        all.copy(playlists = playlists)
    }

    /** Categorized search （综合/单曲/歌手/专辑/歌单）, same tabs as iOS. */
    suspend fun searchCategory(
        keyword: String,
        category: SodaSearchCategory,
    ): SodaSearchResult = io {
        val query = keyword.trim()
        if (query.isEmpty()) return@io SodaSearchResult()
        when (category) {
            // 单曲 has no unsigned endpoint; it reads search/all's tracks.
            SodaSearchCategory.ALL, SodaSearchCategory.SONGS ->
                parseSearchChecked("all", query)
            SodaSearchCategory.ARTISTS ->
                parseSearchChecked("artist", query)
            SodaSearchCategory.ALBUMS ->
                parseSearchChecked("album", query)
            SodaSearchCategory.PLAYLISTS ->
                parseSearchChecked("playlist", query)
        }
    }

    /**
     * Parse one search answer and tell a parser miss apart from a
     * genuine no-match: when Luna sent rows of the requested kind
     * (result_groups items carry meta.item_type) but the tolerant
     * collector read none of them, that is a field-shape change, not
     * "没有找到" — log the raw group shape and say so plainly instead
     * of returning a fake empty that looks like the song does not
     * exist. A truly empty answer (no groups / no matching kind)
     * still returns empty.
     */
    private fun parseSearchChecked(path: String, keyword: String): SodaSearchResult {
        val data = searchData(path, keyword)
        val result = SodaParsers.parseSearch(data)
        val wantedCount = when (path) {
            "artist" -> result.artists.size
            "album" -> result.albums.size
            "playlist" -> result.playlists.size
            else -> result.tracks.size
        }
        RunLog.info(
            "qishui",
            "汽水搜索完成（search/$path）：歌曲${result.tracks.size}、" +
                "歌手${result.artists.size}、专辑${result.albums.size}、" +
                "歌单${result.playlists.size}",
        )
        if (wantedCount > 0) return result
        val wantedType = when (path) {
            "artist" -> "artist"
            "album" -> "album"
            "playlist" -> "playlist"
            else -> "track"
        }
        val groupShape = searchGroupShape(data)
        if (groupShape.second.contains(wantedType)) {
            RunLog.warn(
                "qishui",
                "汽水搜索解析为空但接口有数据（search/$path，期望类型=$wantedType，" +
                    "分组=${groupShape.first}）",
            )
            // 综合 with other buckets filled still stands; only a
            // wholly unparsed answer is an error, not a fake empty.
            val anythingParsed = result.tracks.isNotEmpty() ||
                result.artists.isNotEmpty() || result.albums.isNotEmpty() ||
                result.playlists.isNotEmpty()
            if (!anythingParsed) {
                throw SodaException("汽水搜索结果没解析出来，请稍后重试")
            }
        }
        return result
    }

    /** "tracks:4,artists:3" plus the set of meta.item_type values sent. */
    private fun searchGroupShape(data: ByteArray): Pair<String, Set<String>> {
        val root = SodaParsers.parseRoot(data) as? JSONObject
            ?: return "无" to emptySet()
        val groups = root.optJSONArray("result_groups") ?: return "无" to emptySet()
        val shape = mutableListOf<String>()
        val types = mutableSetOf<String>()
        for (i in 0 until groups.length()) {
            val group = groups.optJSONObject(i) ?: continue
            val rows = group.optJSONArray("data")
            shape += "${group.optString("id")}:${rows?.length() ?: 0}"
            if (rows != null) {
                for (j in 0 until rows.length()) {
                    val itemType = rows.optJSONObject(j)
                        ?.optJSONObject("meta")?.optString("item_type")
                    if (!itemType.isNullOrEmpty()) types += itemType
                }
            }
        }
        return shape.joinToString(",").ifEmpty { "无" } to types
    }

    /**
     * One search request, signed-in first (iOS shape), with one
     * anonymous retry on any failure shape: empty body (Luna's
     * signing gate), HTTP/network error, or an HTTP-200 body whose
     * status_code is non-zero (expired session / risk gate — this
     * used to parse as a silent empty result, because parseSearch
     * never looked at status_code). Search is verified to answer
     * unauthenticated, so the cookie-free retry escapes a poisoned
     * session the same way iOS fetchAnonymous does for playback.
     * Raw status detail goes to the log; the screen gets a sentence.
     */
    private fun searchData(path: String, keyword: String): ByteArray {
        val url = http.apiUrl(
            "pc/search/$path",
            SodaHttp.baseQuery() + listOf(
                "q" to keyword,
                "cursor" to "",
                "search_id" to "",
                "search_method" to "input",
                "from_search_id" to "",
                "search_scene" to "",
            ),
        )
        val firstError: Exception = try {
            val data = http.get(url)
            val code = SodaParsers.statusCode(data)
            if (code == null || code == 0) return data
            RunLog.warn(
                "qishui",
                "汽水搜索接口返回错误状态（search/$path，status_code=$code，" +
                    "status_info=${SodaParsers.statusInfoMessage(data) ?: "无"}，" +
                    "带登录态=${http.sessionCookieHeader() != null}），改用匿名请求重试一次",
            )
            SodaException(
                "汽水搜索暂不可用：接口返回异常，可能需要先登录汽水音乐账号后重试",
            )
        } catch (e: Exception) {
            RunLog.warn(
                "qishui",
                "汽水搜索请求失败（search/$path，带登录态=${http.sessionCookieHeader() != null}），" +
                    "改用匿名请求重试一次",
                e,
            )
            e
        }
        return try {
            val data = http.getAnonymous(url)
            val code = SodaParsers.statusCode(data)
            if (code != null && code != 0) {
                RunLog.warn(
                    "qishui",
                    "汽水搜索匿名重试仍返回错误状态（search/$path，status_code=$code，" +
                        "status_info=${SodaParsers.statusInfoMessage(data) ?: "无"}）",
                )
                throw SodaException(
                    "汽水搜索暂不可用：接口返回异常，可能需要先登录汽水音乐账号后重试",
                )
            }
            RunLog.info("qishui", "汽水搜索匿名重试成功（search/$path）")
            data
        } catch (e: SodaException) {
            throw e
        } catch (e: Exception) {
            RunLog.warn("qishui", "汽水搜索匿名重试也失败（search/$path）", e)
            // The signed-in attempt's sentence is the more specific
            // one (empty-body signing gate etc.); keep it.
            throw firstError
        }
    }

    // ---- playlists / library ----

    /**
     * Signed-in account's playlists. Luna may demand signing; when every
     * candidate answers with nothing usable this throws
     * [SodaPlaylistSyncException] instead of showing fake playlists.
     */
    suspend fun userPlaylists(): List<Playlist> = io {
        val cookie = sessionStore.activeCookie()
            ?: throw SodaPlaylistSyncException()
        if (!SodaSessionStore.hasSession(cookie)) {
            throw SodaPlaylistSyncException(
                "汽水歌单同步：存的登录态没有 sessionid，请到登录页重新扫码登录",
            )
        }
        for (path in listOf("me/playlist", "me/collection/mixed", "pc/me/collection/mixed")) {
            val url = http.apiUrl(
                path,
                SodaHttp.baseQuery() + listOf("cursor" to "0", "count" to "100"),
            )
            val data = try {
                http.get(url)
            } catch (_: Exception) {
                continue
            }
            val playlists = try {
                SodaParsers.parseUserPlaylists(data)
            } catch (_: Exception) {
                emptyList()
            }
            if (playlists.isNotEmpty()) return@io playlists
        }
        // Fallback: pc/me -> pc/user/playlist, refreshing the session once.
        val meUrl = http.apiUrl("pc/me", SodaHttp.baseQuery())
        var meData = try {
            http.get(meUrl)
        } catch (_: Exception) {
            null
        }
        if (meData?.let { SodaParsers.parseUserId(it) } == null) {
            http.refreshSession()
            meData = try {
                http.get(meUrl)
            } catch (_: Exception) {
                null
            }
        }
        val userId = meData?.let { SodaParsers.parseUserId(it) }
            ?: throw SodaPlaylistSyncException(
                "汽水歌单同步不可用：pc/me 未返回账号，登录态可能已失效，请重新扫码登录",
            )
        val url = http.apiUrl(
            "pc/user/playlist",
            SodaHttp.baseQuery() + listOf(
                "user_id" to userId,
                "cursor" to "",
                "count" to "100",
            ),
        )
        val playlists = try {
            SodaParsers.parseUserPlaylists(http.get(url))
        } catch (_: Exception) {
            emptyList()
        }
        if (playlists.isEmpty()) {
            throw SodaPlaylistSyncException("汽水歌单同步不可用：pc/user/playlist 未返回可用歌单")
        }
        playlists
    }

    /** The account's「我喜欢」playlist among synced playlists, by title. */
    fun likedPlaylist(playlists: List<Playlist>): Playlist? =
        playlists.firstOrNull { it.name.contains("我喜欢") || it.name.contains("喜欢的音乐") }

    /**
     * Playlist detail with cursor pagination (bounded, deduped by
     * id+media_type). Album refs ("album:<id>") dispatch to
     * [albumTracks] since Soda has no unsigned album-detail endpoint.
     */
    suspend fun playlistDetail(playlist: Playlist): Pair<Playlist, List<Track>> {
        if (playlist.id.startsWith("album:")) {
            return playlist to albumTracks(playlist)
        }
        return io {
            val tracks = mutableListOf<Track>()
            val seen = HashSet<String>()
            var cursor = ""
            var resolved: Playlist? = null
            for (pageIndex in 0 until 20) {
                val url = http.apiUrl(
                    "pc/playlist/detail",
                    SodaHttp.baseQuery() + listOf(
                        "playlist_id" to playlist.id,
                        "cursor" to cursor,
                        "count" to "100",
                    ),
                )
                val data = http.get(url)
                val pageTracks = SodaParsers.collectTracks(SodaParsers.parseRoot(data))
                if (resolved == null) {
                    resolved = try {
                        SodaParsers.parseUserPlaylists(data)
                            .firstOrNull { it.id == playlist.id }
                    } catch (_: Exception) {
                        null
                    }
                }
                for (track in pageTracks) {
                    val key = track.id + "|" + SodaTrackMeta.mediaTypeOf(track.id)
                    if (seen.add(key)) tracks += track
                }
                val next = SodaParsers.nextCursor(data)
                if (next == null || next == cursor) break
                cursor = next
            }
            if (tracks.isEmpty()) throw SodaPlaylistSyncException()
            (resolved ?: playlist) to tracks
        }
    }

    /**
     * Album page tracks: no unsigned album-detail endpoint exists, so
     * this searches the album title and keeps rows actually on it.
     */
    suspend fun albumTracks(album: Playlist): List<Track> {
        val result = searchAll(album.name)
        val mine = result.tracks.filter { it.album == album.name }
        return mine.ifEmpty { result.tracks }
    }

    /**
     * Artist page tracks: no unsigned singer-song-list endpoint, so
     * search the artist name and keep rows actually by that artist.
     */
    suspend fun artistTracks(artist: SodaArtist): List<Track> {
        val result = searchAll(artist.name)
        val mine = result.tracks.filter {
            it.artists.contains(artist.name, ignoreCase = true)
        }
        return mine.ifEmpty { result.tracks }
    }

    /** Listening scene cards (iOS QishuiScene.all). */
    fun scenes(): List<SodaScene> = SodaScenes.all

    /** Recent plays, latest first; week view keeps timestamped rows ≤7d. */
    suspend fun recentPlays(week: Boolean = false): List<SodaRecentPlay> = io {
        if (sessionStore.activeCookie() == null) throw SodaPlaylistSyncException()
        val rows = fetchRecentPlays()
        if (rows.isEmpty()) throw SodaPlaylistSyncException()
        if (!week) {
            rows
        } else {
            val cutoff = System.currentTimeMillis() - 7L * 24 * 3600 * 1000
            rows.filter { (it.playedAtMs ?: 0L) >= cutoff }
        }
    }

    /** Latest plays first, keeping played-at when present. */
    suspend fun latestPlays(): List<SodaRecentPlay> = io {
        if (sessionStore.activeCookie() == null) throw SodaPlaylistSyncException()
        val rows = fetchRecentPlays()
        if (rows.isEmpty()) throw SodaPlaylistSyncException()
        rows.withIndex().sortedWith { a, b ->
            val x = a.value.playedAtMs
            val y = b.value.playedAtMs
            when {
                x != null && y != null ->
                    if (x == y) a.index.compareTo(b.index) else y.compareTo(x)
                x != null -> -1
                y != null -> 1
                else -> a.index.compareTo(b.index)
            }
        }.map { it.value }
    }

    /**
     * Recent plays with explicit play counts for the listening report.
     * Throws when the payload carries no counts — never invented; the
     * report then stays on local statistics (Soda report = platform
     * sync + local, split-labelled by the caller).
     */
    suspend fun recentPlayCounts(): List<Pair<Track, Int>> = io {
        if (sessionStore.activeCookie() == null) throw SodaPlaylistSyncException()
        val url = http.apiUrl(
            "me/recently-played",
            SodaHttp.baseQuery() + listOf("cursor" to "0", "count" to "100"),
        )
        val rows = SodaParsers.parseRecentPlayCounts(http.get(url))
        if (rows.isEmpty()) throw SodaPlaylistSyncException()
        rows
    }

    private fun fetchRecentPlays(): List<SodaRecentPlay> {
        val url = http.apiUrl(
            "me/recently-played",
            SodaHttp.baseQuery() + listOf("cursor" to "0", "count" to "100"),
        )
        return SodaParsers.parseRecentPlays(http.get(url))
    }

    /** Share-link import: playlist id from pasted share text, or null. */
    fun playlistIdFromShareText(text: String): String? {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return null
        for (pattern in listOf(
            Regex("""playlist_id=([0-9]+)"""),
            Regex("""/playlist/([0-9]+)"""),
            Regex("""playlistId=([0-9]+)"""),
        )) {
            val match = pattern.find(trimmed)?.groupValues?.get(1)
            if (match != null && match.length >= 5) return match
        }
        if (trimmed.all { it.isDigit() } && trimmed.length >= 5) return trimmed
        return null
    }

    /** Imports a shared Soda playlist by share text; no login required. */
    suspend fun sharedPlaylist(shareText: String): Pair<Playlist, List<Track>> {
        val id = playlistIdFromShareText(shareText)
            ?: throw SodaException("汽水音乐接口返回异常")
        return playlistDetail(Playlist(id = id, platform = MusicPlatform.SODA, name = ""))
    }

    // ---- comments ----

    /**
     * Track comments from the Luna PC candidates. Undocumented and may
     * demand signing; null when nothing parseable (UI omits Soda).
     */
    suspend fun comments(
        track: Track,
        page: Int = 0,
        pageSize: Int = 20,
    ): SodaCommentsResult? = io {
        for (path in listOf("pc/track/comment", "pc/comment/list", "pc/track/comments")) {
            val url = http.apiUrl(
                path,
                SodaHttp.baseQuery() + listOf(
                    "track_id" to track.id,
                    "media_type" to "track",
                    "cursor" to (page * pageSize).toString(),
                    "count" to pageSize.toString(),
                ),
            )
            val data = try {
                http.get(url)
            } catch (_: Exception) {
                continue
            }
            SodaParsers.parseComments(data, pageSize)?.let { return@io it }
        }
        null
    }

    // ---- roaming ----

    private val roamingLock = Any()
    private var roamingTotalCount = 0
    private val roamingModeCounts = HashMap<String, Int>()
    private var lastRoamingBatchIds: List<String> = emptyList()

    /**
     * One roaming batch for a preference or scene mode via
     * POST pc/feed/song-tab (the real feed; pc/feed/mode is only the
     * mode catalog). Throws [SodaRoamingException] when no songs come
     * back. The iOS car-feed leg is not ported (no car ticket here).
     */
    suspend fun roamingTracks(mode: SodaRoamingMode): List<Track> = io {
        val counts = synchronized(roamingLock) {
            roamingTotalCount += 1
            val modeCount = (roamingModeCounts[mode.rawValue] ?: 0) + 1
            roamingModeCounts[mode.rawValue] = modeCount
            Triple(roamingTotalCount, modeCount, lastRoamingBatchIds)
        }
        val body = roamingFeedBody(
            mode = mode,
            totalCount = counts.first,
            modeCount = counts.second,
            currentModeCount = counts.second,
            isFirstRequest = counts.first == 1,
            queuedTrackIds = counts.third,
        )
        val url = http.apiUrl("pc/feed/song-tab", SodaHttp.baseQuery())
        val data = try {
            http.postJson(url, body)
        } catch (e: Exception) {
            throw SodaRoamingException()
        }
        val tracks = SodaParsers.parseRoaming(data)
        if (tracks.isNullOrEmpty()) throw SodaRoamingException()
        synchronized(roamingLock) { lastRoamingBatchIds = tracks.map { it.id } }
        tracks
    }

    /**
     * Pure FeedSongTab body builder. Preference modes send
     * preference_mode; scene modes send scene_mode_id + select time.
     * played_media carries the previous batch as queued-but-unplayed
     * so the next batch does not repeat songs still in the queue.
     */
    internal fun roamingFeedBody(
        mode: SodaRoamingMode,
        totalCount: Int,
        modeCount: Int,
        currentModeCount: Int,
        isFirstRequest: Boolean,
        queuedTrackIds: List<String>,
        count: Int = 10,
        nowSeconds: Long = System.currentTimeMillis() / 1000,
    ): JSONObject {
        val preference = JSONObject()
            .put("total_request_count", maxOf(1, totalCount))
            .put("current_mode_request_count", maxOf(1, currentModeCount))
        val sceneId = mode.sceneModeId
        if (sceneId != null) {
            preference.put("scene_mode_id", sceneId)
            preference.put("scene_mode_select_time", nowSeconds)
        } else {
            preference.put("preference_mode", mode.rawValue)
            preference.put("preference_mode_request_count", maxOf(1, modeCount))
        }
        val played = JSONArray()
        for (id in queuedTrackIds) {
            played.put(
                JSONObject()
                    .put("media_id", id)
                    .put("media_type", "track")
                    .put("played_mills", -1),
            )
        }
        return JSONObject()
            .put("is_first_request", isFirstRequest)
            .put("played_media", played)
            .put("count", count)
            .put("feed_preference", preference)
            .put("common_params", JSONObject())
    }

    // ---- lyrics (original platform only) ----

    override suspend fun lyrics(track: Track): List<LyricLine> =
        lyricsDetailed(track)?.lines ?: emptyList()

    /** Soda's own lyrics with verbatim word timing; null when none. */
    suspend fun lyricsDetailed(track: Track): SodaLyrics.Result? = io {
        val mediaType = SodaTrackMeta.mediaTypeOf(track.id)
        val shapes = listOf(
            http.apiUrl(
                "pc/track_v2",
                http.pcClientQuery() + listOf(
                    "track_id" to track.id,
                    "media_type" to mediaType,
                    "queue_type" to "",
                ),
            ),
            http.apiUrl(
                "track",
                listOf(
                    "aid" to "386088",
                    "track_id" to track.id,
                    "media_type" to mediaType,
                    "device_platform" to "web",
                ),
            ),
            http.apiUrl(
                "pc/track_v2",
                SodaHttp.baseQuery() + listOf(
                    "track_id" to track.id,
                    "media_type" to mediaType,
                    "queue_type" to "",
                ),
            ),
        )
        for (url in shapes) {
            val data = try {
                http.get(url, SodaHttp.LUNA_PC_USER_AGENT)
            } catch (_: Exception) {
                continue
            }
            SodaLyrics.parse(data)?.let { return@io it }
        }
        null
    }

    // ---- account ----

    /** Signed-in account profile; placeholder when no candidate answers. */
    suspend fun accountProfile(): SodaAccountProfile = io {
        if (sessionStore.activeCookie() == null) throw SodaPlaylistSyncException()
        for (path in listOf("pc/me", "me/profile", "pc/user/profile", "pc/me/profile")) {
            val url = http.apiUrl(path, SodaHttp.baseQuery())
            val data = try {
                http.get(url)
            } catch (_: Exception) {
                continue
            }
            SodaParsers.parseAccountProfile(data)?.let { return@io it }
        }
        SodaAccountProfile(nickname = "汽水音乐账号")
    }

    /**
     * Saves a harvested login cookie as its own account slot (never
     * evicting other accounts), makes it active, and best-effort fills
     * nickname/avatar from the profile. Returns the slot id.
     * Throws IllegalArgumentException when the cookie has no session.
     */
    suspend fun saveLogin(cookieHeader: String): String {
        val id = sessionStore.upsertAccount(cookieHeader)
        try {
            val profile = accountProfile()
            sessionStore.updateProfile(id, profile.nickname, profile.avatarUrl)
        } catch (_: Exception) {
            // Slot is saved; profile fills in on a later sync.
        }
        return id
    }

    fun accountSlots(): List<AccountSlot> = sessionStore.accountSlots()

    fun isLoggedIn(): Boolean =
        sessionStore.activeCookie()?.let { SodaSessionStore.hasSession(it) } == true

    /** Registered PC device (blocking registration on first use). */
    suspend fun pcDevice(): SodaSessionStore.PcDevice = io { http.pcDevice() }

    // ---- reporting ----

    /** Call once when a Soda track starts playing. */
    suspend fun reportPlayStart(track: Track) = io { reporter.reportPlayStart(track) }

    /** Call once when playback finishes/skips, with actual seconds heard. */
    suspend fun reportPlayFinish(track: Track, seconds: Int) =
        io { reporter.reportPlayFinish(track, seconds) }

    // ---- playback resolution ----

    override suspend fun resolvePlayableUrl(track: Track): String = io {
        resolveBlocking(track)
    }

    /**
     * Original-platform-first resolution: try the entity itself, then a
     * same-name full version inside Soda; only when Soda truly has no
     * corresponding version throw [NoCorrespondingVersionException] for
     * the player's cross-platform chain. Preview-only propagates
     * immediately (same-name search cannot fix entitlement).
     */
    private fun resolveBlocking(track: Track): String {
        val firstError: Exception
        try {
            return resolveOnce(track)
        } catch (e: PreviewOnlyException) {
            throw e
        } catch (e: Exception) {
            firstError = e
        }
        val keyword = if (track.artists.isEmpty()) {
            track.title
        } else {
            "${track.title} ${track.artists}"
        }
        val candidates = try {
            val result = SodaParsers.parseSearch(searchData("all", keyword))
            rankedSameName(result.tracks, track)
        } catch (_: Exception) {
            throw firstError // search failed: original error stands
        }
        if (candidates.isEmpty()) throw NoCorrespondingVersionException()
        for (candidate in candidates) {
            try {
                return resolveOnce(candidate)
            } catch (_: Exception) {
                // Try the next same-name version.
            }
        }
        // A same-name version exists but would not resolve either:
        // signing/login trouble, not a missing version.
        throw firstError
    }

    /**
     * Same title+artist versions inside Soda, best first (exact title,
     * artist overlap, closest duration). The original entity and
     * non-track entities are excluded. Duration is a preference, not a
     * gate: a clip's full version is minutes long.
     */
    internal fun rankedSameName(candidates: List<Track>, wanted: Track): List<Track> {
        val wantedTitle = normalize(wanted.title)
        if (wantedTitle.isEmpty()) return emptyList()
        val wantedArtist = normalize(wanted.artists)
        val scored = mutableListOf<Pair<Track, Int>>()
        for (candidate in candidates) {
            if (candidate.id == wanted.id) continue
            if (SodaTrackMeta.mediaTypeOf(candidate.id) != "track") continue
            val titleKey = normalize(candidate.title)
            if (titleKey.isEmpty()) continue
            var score = when {
                titleKey == wantedTitle -> 100
                titleKey.contains(wantedTitle) || wantedTitle.contains(titleKey) -> 70
                else -> continue
            }
            val artistKey = normalize(candidate.artists)
            if (wantedArtist.isNotEmpty() && artistKey.isNotEmpty()) {
                score += when {
                    artistKey == wantedArtist -> 40
                    artistKey.contains(wantedArtist) || wantedArtist.contains(artistKey) -> 25
                    else -> {
                        val parts = wanted.artists
                            .split('/', '、', ',', '&')
                            .map { normalize(it) }
                            .filter { it.isNotEmpty() }
                        if (parts.none { artistKey.contains(it) }) continue
                        15
                    }
                }
            }
            if (wanted.durationMs > 0 && candidate.durationMs > 0) {
                val diffSeconds = kotlin.math.abs(wanted.durationMs - candidate.durationMs) / 1000
                score += maxOf(0L, 20L - diffSeconds / 10).toInt()
            }
            scored += candidate to score
        }
        return scored.sortedByDescending { it.second }.take(5).map { it.first }
    }

    private fun normalize(text: String): String =
        text.lowercase().filter { it.isLetterOrDigit() }

    private data class Attempt(val url: String?, val isPreview: Boolean, val reason: String)

    /**
     * One entity, full-track order: catalog tracks go PC identity first
     * (luna/track, then luna/pc/track_v2), then exactly one h5/track_v2
     * leg (logged-in when a session exists, else anonymous). Non-track
     * entities keep both h5 paths x login/anonymous. Preview-only
     * throws [PreviewOnlyException]; the preview URL itself is dropped.
     */
    private fun resolveOnce(track: Track): String {
        val mediaType = SodaTrackMeta.mediaTypeOf(track.id)
        val reasons = mutableListOf<String>()
        var previewSeen = false

        if (mediaType == "track") {
            val pc = pcAttempt(track, mediaType)
            reasons += pc.reason
            if (pc.url != null && !pc.isPreview) return pc.url
            if (pc.isPreview) previewSeen = true
        }

        val h5Paths = if (mediaType == "track") {
            listOf("h5/track_v2")
        } else {
            listOf("h5/track_v2", "h5/seo_track")
        }
        for (path in h5Paths) {
            var query = SodaHttp.baseQuery() + listOf(
                "track_id" to track.id,
                "media_type" to mediaType,
                "queue_type" to "",
            )
            if (mediaType != "track") query = query + ("media_id" to track.id)
            val url = http.apiUrl(path, query)
            val anonymousModes = if (mediaType == "track") {
                listOf(sessionStore.activeCookie() == null)
            } else {
                listOf(false, true)
            }
            for (anonymous in anonymousModes) {
                val attempt = h5Attempt(url, anonymous, track)
                reasons += "$path${if (anonymous) "匿名" else "带登录"}: ${attempt.reason}"
                if (attempt.url != null && !attempt.isPreview) return attempt.url
                if (attempt.isPreview) previewSeen = true
            }
        }

        if (previewSeen) {
            // Grey-track rule: never hand the clip to the player.
            if (mediaType == "track") throw PreviewOnlyException()
            throw SodaException("汽水音乐未能提供播放地址：只有试听片段")
        }
        throw SodaException(
            "汽水音乐未能提供播放地址：接口未返回数据（需要签名或登录态失效），" +
                "请重新扫码登录后重试（${reasons.joinToString("；")}）",
        )
    }

    /** PC-identity leg: luna/track, then luna/pc/track_v2, LunaPC UA. */
    private fun pcAttempt(track: Track, mediaType: String): Attempt {
        val shapes = listOf(
            "pc/track" to http.apiUrl(
                "track",
                listOf(
                    "aid" to "386088",
                    "track_id" to track.id,
                    "media_type" to mediaType,
                    "device_platform" to "web",
                ),
            ),
            "pc/track_v2" to http.apiUrl(
                "pc/track_v2",
                http.pcClientQuery() + listOf(
                    "track_id" to track.id,
                    "media_type" to mediaType,
                ),
            ),
        )
        val reasons = mutableListOf<String>()
        var previewSeen = false
        for ((label, url) in shapes) {
            val data = try {
                http.get(url, SodaHttp.LUNA_PC_USER_AGENT)
            } catch (e: Exception) {
                reasons += "$label: ${e.message}"
                continue
            }
            val attempt = attemptFromPayload(
                data = data,
                track = track,
                userAgent = SodaHttp.LUNA_PC_USER_AGENT,
                anonymous = false,
            )
            reasons += "$label${attempt.reason}"
            if (attempt.url != null && !attempt.isPreview) return attempt
            if (attempt.isPreview) previewSeen = true
        }
        return Attempt(null, previewSeen, reasons.joinToString("；"))
    }

    private fun h5Attempt(url: String, anonymous: Boolean, track: Track): Attempt {
        val data = try {
            if (anonymous) http.getAnonymous(url) else http.get(url)
        } catch (e: Exception) {
            return Attempt(null, false, e.message ?: "请求失败")
        }
        return attemptFromPayload(data, track, userAgent = null, anonymous = anonymous)
    }

    /**
     * Follows url_player_info to GetPlayInfo, picks the highest-bitrate
     * stream, classifies full vs preview by markers + duration, and
     * materializes CENC streams to a decrypted local file. Preview
     * streams are classified before any download/decrypt work.
     */
    private fun attemptFromPayload(
        data: ByteArray,
        track: Track,
        userAgent: String?,
        anonymous: Boolean,
    ): Attempt {
        val marker = SodaParsers.previewMarker(data)
        val playerInfo = SodaParsers.parsePlayerInfoUrl(data)
        if (playerInfo == null) {
            val direct = SodaParsers.parsePlayableUrl(data)
            return when {
                direct != null && !marker -> Attempt(direct, false, "直出整曲地址")
                direct != null -> Attempt(null, true, "直出试听地址")
                else -> Attempt(
                    null, false,
                    "无播放信息（${data.size} 字节，status_code " +
                        "${SodaParsers.statusCode(data)?.toString() ?: "无"}）",
                )
            }
        }
        val infoData = try {
            if (anonymous) http.getAnonymous(playerInfo) else http.get(playerInfo, userAgent)
        } catch (e: Exception) {
            return Attempt(null, false, "player-info: ${e.message}")
        }
        val stream = SodaParsers.parsePlayableStream(infoData)
            ?: return Attempt(null, false, "播放信息无音频地址")
        val seconds = SodaParsers.playInfoDurationSeconds(infoData)
        val isPreview = marker ||
            (seconds?.let { SodaParsers.isPreviewDuration(it, track.durationMs) } ?: false)
        val detail = seconds?.let { "${it.toInt()}秒" } ?: "时长未知"
        if (isPreview) return Attempt(null, true, "只有试听片段（$detail）")
        val playAuth = stream.playAuth
            ?: return Attempt(stream.url, false, "整曲（$detail）")
        // CENC ciphertext: validate key + decrypt to a local file.
        val file: File = try {
            SodaAudioDecryptor.materializeToFile(
                cacheDir = appContext.cacheDir,
                trackId = track.id,
                streamUrl = stream.url,
                playAuth = playAuth,
            ) { url -> http.download(url, userAgent) }
        } catch (e: Exception) {
            return Attempt(null, false, "解密失败：${e.message}")
        }
        return Attempt(file.toURI().toString(), false, "整曲（$detail，已解密）")
    }

    private suspend fun <T> io(block: () -> T): T = withContext(Dispatchers.IO) { block() }
}
