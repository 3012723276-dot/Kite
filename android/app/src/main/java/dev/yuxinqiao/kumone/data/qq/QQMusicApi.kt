package dev.yuxinqiao.kumone.data.qq

import dev.yuxinqiao.kumone.data.LyricLine
import dev.yuxinqiao.kumone.data.LyricsTiming
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap

/**
 * QQ音乐 core API — Kotlin reimplementation of the iOS
 * QQMusicClient.swift protocol shapes (musicu / ag-1 encrypted search /
 * vkey downgrade ladder / profile homepage / vip_login_base).
 * Parsing is deliberately tolerant: QQ renames fields between endpoint
 * generations (mid vs songmid, name vs songname).
 *
 * No credentials are required for search/browse/lyrics. Playback URLs
 * come from the vkey service with the active slot's cookie attached so
 * VIP tracks the user is entitled to can resolve. A preview URL is
 * never returned: every rung failing throws [QQException.NoPlayableUrl]
 * so the caller walks the audio-source order (iOS grey-track rule).
 */
class QQMusicApi(private val store: QQSessionStore) {

    /** QQ-only ids per song mid, filled by every parse (see [QQTrackMeta]). */
    private val metaCache = ConcurrentHashMap<String, QQTrackMeta>()

    fun meta(mid: String): QQTrackMeta? = metaCache[mid]

    private fun remember(meta: QQTrackMeta) {
        val old = metaCache[meta.mid]
        metaCache[meta.mid] = if (old == null) meta else QQTrackMeta(
            mid = meta.mid,
            songId = meta.songId ?: old.songId,
            mediaMid = meta.mediaMid ?: old.mediaMid,
            singerId = meta.singerId ?: old.singerId,
            albumMid = meta.albumMid ?: old.albumMid,
            artistMids = meta.artistMids.ifEmpty { old.artistMids },
        )
    }

    // ---- Identity / comm blocks ----

    private fun cookie(): String? = store.activeCookie()

    /** g_tk from the session key; 5381 when signed out (iOS gTK). */
    fun gTK(): Int {
        val fields = QQHttp.cookieFields(cookie())
        for (key in listOf("qm_keyst", "qqmusic_key", "p_skey", "skey")) {
            fields[key]?.let { return QQHttp.gTK(it) }
        }
        return 5381
    }

    private fun authst(): String? {
        val fields = QQHttp.cookieFields(cookie())
        return fields["qm_keyst"] ?: fields["qqmusic_key"]
    }

    private fun musicuComm(): JSONObject = JSONObject()
        .put("ct", 24).put("cv", 4747474).put("format", "json")
        .put("inCharset", "utf-8").put("outCharset", "utf-8")
        .put("notice", 0).put("platform", "yqq.json")
        .put("needNewCode", 1)
        .put("uin", store.activeUin()?.toLongOrNull() ?: 0L)
        .put("g_tk_new_20200303", gTK()).put("g_tk", gTK())

    /** One musicu POST with full comm + authst (iOS musicu(module:method:param:)). */
    internal suspend fun musicu(module: String, method: String, param: JSONObject): ByteArray =
        withContext(Dispatchers.IO) {
            val comm = musicuComm()
            authst()?.let { comm.put("authst", it) }
            val body = JSONObject()
                .put(
                    "req_1",
                    JSONObject().put("module", module).put("method", method).put("param", param),
                )
                .put("comm", comm)
            try {
                QQHttp.postJson(MUSICU_URL, body, explicitCookie = cookie())
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // Raw detail to the log; a plain sentence to the screen.
                RunLog.warn("qqmusic", "QQ musicu请求失败（$module/$method）", e)
                if (e is QQException) throw e
                throw QQException.BadResponse("QQ音乐网络请求失败，请检查网络后重试")
            }
        }

    private suspend fun fetchGet(url: String, useCookie: Boolean = true): ByteArray =
        withContext(Dispatchers.IO) {
            try {
                QQHttp.getBytes(url, explicitCookie = if (useCookie) cookie() else null)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // Path only: the query carries userid/disstid, and the
                // cookie must never reach the log (iOS fetch parity).
                RunLog.warn(
                    "qqmusic",
                    "QQ请求失败（${url.substringBefore('?')}）",
                    e,
                )
                if (e is QQException) throw e
                throw QQException.BadResponse("QQ音乐网络请求失败，请检查网络后重试")
            }
        }

    /**
     * Session shape for the log, names only — never values. A session
     * without the music credential (qm_keyst/qqmusic_key) is the
     * fallback-only uin+p_skey login QQ's playlist endpoints reject
     * with code 1000 (iOS QQQRLoginClient note); g_tk then derives
     * from p_skey, or is the signed-out 5381 when no key is present.
     */
    private fun sessionNote(): String {
        val fields = QQHttp.cookieFields(cookie())
        val hasMusicKey = fields["qm_keyst"] != null || fields["qqmusic_key"] != null
        return "登录字段名=[${fields.keys.sorted().joinToString(",")}]" +
            "，音乐凭证有=$hasMusicKey" +
            "，g_tk为未登录值=${gTK() == 5381}"
    }

    // ---- Search (ag-1 encrypted channel + smartbox fallback) ----

    /**
     * One ag-1 search answer plus the raw verdict fields. QQ's risk
     * filter answers HTTP 200 with empty lists, `req_1.code=2001` and
     * `meta.is_filter<0` (verified live 2026-12-26: code 2001,
     * is_filter -12, every list empty; the same request minutes later
     * answered code 0 with full lists). That filtered-empty shape must
     * NOT throw before the smartbox fallback runs — throwing ApiCode
     * here was why QQ search came back dead while smartbox still had
     * songs. [filtered] / a non-zero [code] with empty lists is kept
     * apart from a genuine no-match (code 0, is_filter 0, sum 0) so
     * callers can fall back, retry, or say so plainly instead of
     * showing a fake "没有找到".
     */
    private data class MusicuSearchOutcome(
        val result: QQSearchResult,
        val code: Int?,
        val isFilter: Int?,
    ) {
        val empty: Boolean
            get() = result.tracks.isEmpty() && result.artists.isEmpty() &&
                result.albums.isEmpty() && result.playlists.isEmpty()
        val filtered: Boolean
            get() = empty && (code == 2001 || (isFilter != null && isFilter < 0))
        /** Filtered, or an error code with nothing usable in the body. */
        val blocked: Boolean
            get() = filtered || (empty && code != null && code != 0)
    }

    private fun searchBlockedError(what: String): QQException.BadResponse =
        QQException.BadResponse(
            "QQ${what}搜索被风控拦截，暂时搜不到结果，请稍后重试；" +
                "未登录的话先登录QQ音乐再试",
        )

    /**
     * ag-1 search with one anonymous retry when the first answer is
     * risk-filtered empty: the filter can be bound to the stored
     * session (or simply transient), and search needs no login, so a
     * cookie-free retry with a fresh searchid/nonce often answers
     * normally. Raw code/is_filter/session shape go to the log;
     * cookie values never do.
     */
    private suspend fun musicuSearchParsed(
        keyword: String,
        page: Int,
        pageSize: Int,
        searchType: Int,
    ): MusicuSearchOutcome {
        val first = parseMusicuSearchOutcome(
            musicuSearch(keyword, page, pageSize, searchType, useCookie = true),
        )
        if (!first.blocked) return first
        RunLog.warn(
            "qqmusic",
            "QQ搜索被风控过滤（search_type=$searchType，code=${first.code ?: "无"}，" +
                "is_filter=${first.isFilter ?: "无"}，${sessionNote()}），改用匿名请求重试一次",
        )
        val retry = tryOrNull {
            parseMusicuSearchOutcome(
                musicuSearch(keyword, page, pageSize, searchType, useCookie = false),
            )
        } ?: return first
        if (!retry.blocked) {
            RunLog.info("qqmusic", "QQ搜索匿名重试成功（search_type=$searchType）")
            return retry
        }
        RunLog.warn(
            "qqmusic",
            "QQ搜索匿名重试仍被过滤（search_type=$searchType，code=${retry.code ?: "无"}，" +
                "is_filter=${retry.isFilter ?: "无"}）",
        )
        return retry
    }

    suspend fun searchSongs(keyword: String, page: Int = 1, pageSize: Int = 30): QQSearchResult {
        val query = keyword.trim()
        if (query.isEmpty()) return QQSearchResult()
        val outcome = musicuSearchParsed(query, page, pageSize, searchType = 0)
        var result = outcome.result
        if (result.tracks.isEmpty() && page == 1) {
            // musicu risk-filters some requests empty; smartbox
            // supplies a small unpaged fallback (iOS). This must run
            // for the filtered shape too, not only code-0 empties.
            if (outcome.blocked) {
                RunLog.warn(
                    "qqmusic",
                    "QQ音乐搜索结果为空（code=${outcome.code ?: "无"}，" +
                        "is_filter=${outcome.isFilter ?: "无"}），改用智能提示兜底",
                )
            }
            val fallback = smartboxFallback(query)
            if (fallback != null && fallback.tracks.isNotEmpty()) {
                result = fallback.copy(
                    tracks = enrichedTracks(fallback.tracks),
                    playlists = fallback.playlists.ifEmpty { result.playlists },
                    artists = fallback.artists.ifEmpty { result.artists },
                    albums = fallback.albums.ifEmpty { result.albums },
                )
                return result
            }
            if (outcome.blocked) throw searchBlockedError("音乐")
        } else if (result.tracks.isEmpty() && outcome.blocked) {
            // A filtered later page is not "no more results".
            throw searchBlockedError("音乐")
        }
        return result
    }

    suspend fun searchPlaylists(keyword: String, page: Int = 0, pageSize: Int = 20): List<Playlist> {
        val query = keyword.trim()
        if (query.isEmpty()) return emptyList()
        val outcome = musicuSearchParsed(query, page + 1, pageSize, searchType = 3)
        if (outcome.result.playlists.isEmpty() && outcome.blocked) {
            // Smartbox carries no playlists, so there is no fallback
            // to hide behind: say the search was blocked instead of
            // returning a fake empty shelf.
            throw searchBlockedError("歌单")
        }
        return outcome.result.playlists
    }

    /** Five tabs like iOS searchCategory; 综合 fans out to all four types. */
    suspend fun searchCategory(keyword: String, category: QQSearchCategory): QQSearchResult {
        val query = keyword.trim()
        if (query.isEmpty()) return QQSearchResult()
        return when (category) {
            QQSearchCategory.ALL -> coroutineScope {
                val songs = async { searchSongs(query, pageSize = 12) }
                val artists = async { searchCategoryPart(query, searchType = 1) }
                val albums = async { searchCategoryPart(query, searchType = 2) }
                val playlists = async { searchCategoryPart(query, searchType = 3) }
                val songResult = songs.await()
                val artistResult = artists.await()
                val albumResult = albums.await()
                val playlistResult = playlists.await()
                songResult.copy(
                    artists = artistResult.artists.ifEmpty { songResult.artists },
                    albums = albumResult.albums.ifEmpty { songResult.albums },
                    playlists = playlistResult.playlists.ifEmpty { songResult.playlists },
                )
            }
            QQSearchCategory.SONGS -> searchSongs(query, pageSize = 50)
            else -> {
                val type = category.searchType ?: 0
                val outcome = musicuSearchParsed(query, 1, 50, searchType = type)
                val result = outcome.result
                val wantedEmpty = when (category) {
                    QQSearchCategory.ARTISTS -> result.artists.isEmpty()
                    QQSearchCategory.ALBUMS -> result.albums.isEmpty()
                    else -> result.playlists.isEmpty()
                }
                if (!wantedEmpty || !outcome.blocked) {
                    result
                } else if (category == QQSearchCategory.PLAYLISTS) {
                    throw searchBlockedError("歌单")
                } else {
                    // 歌手/专辑 have a smartbox fallback; use it before
                    // giving up, and only then report the block.
                    val fallback = smartboxFallback(query)
                    val filled = when (category) {
                        QQSearchCategory.ARTISTS ->
                            result.copy(artists = fallback?.artists ?: emptyList())
                        else ->
                            result.copy(albums = fallback?.albums ?: emptyList())
                    }
                    val stillEmpty = when (category) {
                        QQSearchCategory.ARTISTS -> filled.artists.isEmpty()
                        else -> filled.albums.isEmpty()
                    }
                    if (stillEmpty) {
                        throw searchBlockedError(
                            if (category == QQSearchCategory.ARTISTS) "歌手" else "专辑",
                        )
                    }
                    filled
                }
            }
        }
    }

    /**
     * One 综合-tab part. Failures are logged with their raw detail and
     * degrade to an empty part (the songs part still stands); a
     * filtered 歌手/专辑 part tops up from smartbox. Nothing is
     * swallowed silently.
     */
    private suspend fun searchCategoryPart(
        keyword: String,
        searchType: Int,
    ): QQSearchResult {
        val outcome = try {
            musicuSearchParsed(keyword, 1, 10, searchType)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            RunLog.warn(
                "qqmusic",
                "QQ综合搜索分项失败（search_type=$searchType），该分项暂空",
                e,
            )
            return QQSearchResult()
        }
        if (!outcome.blocked) return outcome.result
        if (searchType == 1 || searchType == 2) {
            smartboxFallback(keyword)?.let { fallback ->
                val filled = outcome.result.copy(
                    artists = fallback.artists.ifEmpty { outcome.result.artists },
                    albums = fallback.albums.ifEmpty { outcome.result.albums },
                )
                if (filled.artists.isNotEmpty() || filled.albums.isNotEmpty()) {
                    return filled
                }
            }
        }
        RunLog.warn(
            "qqmusic",
            "QQ综合搜索分项被风控过滤且无兜底（search_type=$searchType，" +
                "code=${outcome.code ?: "无"}，is_filter=${outcome.isFilter ?: "无"}）",
        )
        return outcome.result
    }

    /**
     * Encrypted ag-1 channel (musics.fcg): plaintext musicu search is
     * risk-filtered empty; the web player's encrypted channel answers
     * normally. Envelope carries only req_1 (a comm block gets it
     * filtered — verified live 2026-12-26); body AES-128-GCM, reply
     * XOR-obfuscated (plain-JSON error replies pass through).
     * [useCookie] false is the anonymous retry: search needs no login
     * and a poisoned/filtered session must not be the only attempt.
     */
    private suspend fun musicuSearch(
        keyword: String,
        page: Int,
        pageSize: Int,
        searchType: Int,
        useCookie: Boolean = true,
    ): ByteArray = withContext(Dispatchers.IO) {
        val plain = JSONObject()
            .put(
                "req_1",
                JSONObject()
                    .put("module", "music.search.SearchCgiService")
                    .put("method", "DoSearchForQQMusicDesktop")
                    .put(
                        "param",
                        JSONObject()
                            .put("remoteplace", "txt.mqq.all")
                            .put("searchid", System.currentTimeMillis().toString())
                            .put("search_type", searchType)
                            .put("query", keyword)
                            .put("page_num", page)
                            .put("num_per_page", pageSize),
                    ),
            )
            .toString().toByteArray(Charsets.UTF_8)
        val url = QQHttp.queryUrl(
            "https://u.y.qq.com/cgi-bin/musics.fcg",
            listOf(
                "_" to System.currentTimeMillis().toString(),
                "encoding" to "ag-1",
                "sign" to QQHttp.ag1Sign(plain),
            ),
        )
        val resp = try {
            QQHttp.request(
                "POST", url,
                headers = mapOf(
                    "Content-Type" to "text/plain",
                    "Accept" to "application/octet-stream",
                    "Origin" to "https://y.qq.com",
                ),
                body = QQHttp.ag1Encrypt(plain),
                explicitCookie = if (useCookie) cookie() else null,
            )
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            RunLog.warn(
                "qqmusic",
                "QQ搜索请求失败（search_type=$searchType，带登录态=$useCookie）",
                e,
            )
            throw QQException.BadResponse("QQ音乐搜索请求失败，请检查网络后重试")
        }
        if (resp.status !in 200..299) {
            RunLog.warn(
                "qqmusic",
                "QQ搜索接口返回 HTTP ${resp.status}（search_type=$searchType，带登录态=$useCookie）",
            )
            throw QQException.HttpStatus(resp.status)
        }
        val data = resp.body
        // Plain JSON replies (errors) pass through; encrypted replies
        // decrypt to the same JSON shape.
        val looksJson = runCatching {
            JSONObject(String(data, Charsets.UTF_8).trim())
        }.isSuccess
        if (looksJson) data else QQHttp.ag1Decrypt(data)
    }

    private suspend fun smartboxSearch(
        keyword: String,
        useCookie: Boolean = true,
    ): QQSearchResult {
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg",
            listOf(
                "key" to keyword,
                "format" to "json",
                "g_tk" to if (useCookie) gTK().toString() else "5381",
            ),
        )
        return parseSmartboxSearch(fetchGet(url, useCookie = useCookie))
    }

    /**
     * Smartbox with an anonymous second attempt when the signed-in
     * attempt fails or comes back empty (same poisoned-session escape
     * as the ag-1 retry). Null only when both attempts yield nothing;
     * each failure is logged, never swallowed.
     */
    private suspend fun smartboxFallback(keyword: String): QQSearchResult? {
        val first = try {
            smartboxSearch(keyword, useCookie = true)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            RunLog.warn("qqmusic", "QQ智能提示兜底失败（带登录态）", e)
            null
        }
        if (first != null &&
            (first.tracks.isNotEmpty() || first.artists.isNotEmpty() ||
                first.albums.isNotEmpty())
        ) {
            return first
        }
        if (cookie() == null) return first
        val retry = try {
            smartboxSearch(keyword, useCookie = false)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            RunLog.warn("qqmusic", "QQ智能提示兜底失败（匿名重试）", e)
            null
        }
        return retry?.takeIf {
            it.tracks.isNotEmpty() || it.artists.isNotEmpty() || it.albums.isNotEmpty()
        } ?: first
    }

    // ---- Browse: playlist / toplist / album / artist ----

    suspend fun playlistDetail(id: String): QQPlaylistDetail {
        // Route prefixed ids the way iOS AggregatePlatformService does.
        if (id.startsWith("album:")) return albumDetail(id.removePrefix("album:"))
        if (id.startsWith("top:")) return toplistDetail(id.removePrefix("top:"))
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg",
            listOf(
                "type" to "1", "json" to "1", "utf8" to "1", "onlysong" to "0",
                "new_format" to "1", "disstid" to id, "format" to "json",
                "g_tk" to gTK().toString(), "loginUin" to "0", "hostUin" to "0",
                "inCharset" to "utf8", "outCharset" to "utf-8", "notice" to "0",
                "platform" to "yqq.json", "needNewCode" to "0",
            ),
        )
        return try {
            val detail = parsePlaylistDetail(fetchGet(url), id)
            RunLog.info(
                "qqmusic",
                "QQ歌单详情加载成功：id=$id「${detail.playlist.name}」" +
                    "解析歌曲${detail.tracks.size}首（songnum=${detail.playlist.trackCount}）",
            )
            detail
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            RunLog.warn("qqmusic", "QQ歌单详情加载失败：id=$id，${sessionNote()}", e)
            throw e
        }
    }

    suspend fun toplists(): List<QQToplist> {
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/v8/fcg-bin/fcg_myqq_toplist.fcg",
            listOf(
                "format" to "json", "g_tk" to gTK().toString(), "uin" to "0",
                "inCharset" to "utf-8", "outCharset" to "utf-8", "notice" to "0",
                "platform" to "h5", "needNewCode" to "1",
            ),
        )
        return parseToplists(fetchGet(url))
    }

    suspend fun toplistDetail(id: String): QQPlaylistDetail {
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg",
            listOf(
                "tpl" to "3", "page" to "detail", "topid" to id, "type" to "top",
                "song_begin" to "0", "song_num" to "100", "g_tk" to gTK().toString(),
                "loginUin" to "0", "hostUin" to "0", "format" to "json",
                "inCharset" to "utf8", "outCharset" to "utf-8", "notice" to "0",
                "platform" to "yqq.json", "needNewCode" to "0",
            ),
        )
        return parseToplistDetail(fetchGet(url), id)
    }

    suspend fun albumDetail(mid: String): QQPlaylistDetail {
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/v8/fcg-bin/fcg_v8_album_info_cp.fcg",
            listOf(
                "albummid" to mid, "format" to "json", "g_tk" to gTK().toString(),
                "platform" to "yqq.json", "needNewCode" to "0",
            ),
        )
        return parseAlbumDetail(fetchGet(url), mid)
    }

    /**
     * Artist page tracks: no unsigned singer-song-list endpoint answered
     * on iOS either, so search the artist name and keep rows actually by
     * that artist (iOS AggregatePlatformService.artistTracks).
     */
    suspend fun artistTracks(artist: QQArtist): List<Track> {
        val result = searchSongs(artist.name, pageSize = 50)
        val mine = result.tracks.filter {
            it.artists.contains(artist.name, ignoreCase = true)
        }
        return mine.ifEmpty { result.tracks }
    }

    // ---- Signed-in user's playlists ----

    /**
     * Created vs collected, merged from every source QQ answers with:
     * profile homepage (mymusic + mydiss) and musicu GetPlaylistByUin
     * for created (iOS userPlaylists), plus the collected-playlists
     * endpoint iOS never read (fcg_get_profile_order_asset reqtype=3),
     * so [QQUserPlaylists.subscribed] is no longer structurally empty.
     * When both created sources come back empty/failing, the public
     * created-diss list (fcg_user_created_diss) is tried as a last
     * resort. Any one source yielding rows is enough; an all-empty
     * merge is an error, not a silent empty screen — a real account
     * always has at least「我喜欢」, so empty means the session or a
     * payload shape is wrong, and the log must say which.
     */
    suspend fun userPlaylists(): QQUserPlaylists {
        val uin = store.activeUin() ?: throw QQException.NotLoggedIn()
        RunLog.info("qqmusic", "QQ我的歌单开始加载：${sessionNote()}")
        return coroutineScope {
            val profile = async { tryResult { profileHomePlaylists(uin) } }
            val byUin = async { tryResult { createdPlaylistsByUin(uin) } }
            val collected = async { tryResult { collectedPlaylists(uin) } }
            val profileResult = profile.await()
            val byUinResult = byUin.await()
            val collectedResult = collected.await()
            val profilePlaylists = profileResult.getOrNull()
            var byUinEntries = byUinResult.getOrDefault(emptyList())
            val collectedPlaylists = collectedResult.getOrDefault(emptyList())

            val profileNote = profilePlaylists?.let {
                "主页创建${it.created.size}/收藏${it.subscribed.size}"
            } ?: "主页失败（${profileResult.exceptionOrNull()?.message}）"
            var byUinNote = byUinResult.exceptionOrNull()?.let {
                "GetPlaylistByUin失败（${it.message}）"
            } ?: "GetPlaylistByUin ${byUinEntries.size}个"
            val collectedNote = collectedResult.exceptionOrNull()?.let {
                "收藏歌单失败（${it.message}）"
            } ?: "收藏歌单${collectedPlaylists.size}个"

            if ((profilePlaylists?.created.isNullOrEmpty()) && byUinEntries.isEmpty()) {
                val dissResult = tryResult { createdDissPlaylists(uin) }
                val dissEntries = dissResult.getOrDefault(emptyList())
                byUinNote += dissResult.exceptionOrNull()?.let {
                    "；创建列表兜底失败（${it.message}）"
                } ?: "；创建列表兜底${dissEntries.size}个"
                if (dissEntries.isNotEmpty()) byUinEntries = dissEntries
            }

            var merged = mergeUserPlaylists(profilePlaylists, byUinEntries)
            merged = mergeCollectedPlaylists(merged, collectedPlaylists)
            val summary = "QQ歌单分类：$profileNote；$byUinNote；$collectedNote；" +
                "合并后创建${merged.created.size}/收藏${merged.subscribed.size}"
            if (merged.isEmpty) {
                RunLog.warn("qqmusic", "$summary，无可用来源；${sessionNote()}")
                merged.classificationBasis.forEach {
                    RunLog.info("qqmusic", "QQ歌单分类依据 $it")
                }
                // Prefer the most actionable cause: code 1000 from any
                // source means the session itself is rejected.
                val errors = listOf(
                    profileResult.exceptionOrNull(),
                    byUinResult.exceptionOrNull(),
                    collectedResult.exceptionOrNull(),
                )
                val loginRejected = errors.any {
                    it is QQException.ApiCode && it.code == 1000
                }
                throw when {
                    loginRejected -> QQException.ApiCode(1000)
                    authst() == null -> QQException.BadResponse(
                        "QQ登录态不完整（没换到音乐凭证），歌单加载不出来，" +
                            "请退出QQ账号后重新扫码登录",
                    )
                    else -> errors.firstOrNull { it != null }
                        ?: QQException.BadResponse(
                            "QQ歌单没加载出来：主页、创建和收藏列表都返回空，" +
                                "请确认登录的是本人QQ账号后重试",
                        )
                }
            }
            RunLog.info("qqmusic", summary)
            merged.classificationBasis.forEach {
                RunLog.info("qqmusic", "QQ歌单分类依据 $it")
            }
            merged
        }
    }

    /** Fold order_asset rows into subscribed; created wins duplicates. */
    internal fun mergeCollectedPlaylists(
        base: QQUserPlaylists,
        collected: List<Playlist>,
    ): QQUserPlaylists {
        if (collected.isEmpty()) return base
        val subscribed = base.subscribed.toMutableList()
        val basis = base.classificationBasis.toMutableList()
        for (playlist in collected) {
            when {
                base.created.any { it.id == playlist.id } ->
                    basis.add(
                        "「${playlist.name}」(id=${playlist.id})→创建：" +
                            "收藏列表也有，但已在创建区，重复合并",
                    )
                subscribed.any { it.id == playlist.id } ->
                    basis.add("「${playlist.name}」(id=${playlist.id})→收藏：重复合并")
                else -> {
                    subscribed.add(playlist)
                    basis.add(
                        "「${playlist.name}」(id=${playlist.id})→收藏：" +
                            "fcg_get_profile_order_asset收藏列表",
                    )
                }
            }
        }
        return base.copy(subscribed = subscribed, classificationBasis = basis)
    }

    /**
     * Collected （收藏） playlists: fcg_get_profile_order_asset with
     * reqtype=3 (2 = albums), sin/ein paging, rows in data.cdlist
     * with data.totaldiss (jsososo/QQMusicApi routes/user.js
     * /collect/songlist shape). One wide page covers any realistic
     * collection; the total is logged so a truncated page is visible.
     */
    private suspend fun collectedPlaylists(uin: String): List<Playlist> {
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/fav/fcgi-bin/fcg_get_profile_order_asset.fcg",
            listOf(
                "g_tk" to gTK().toString(), "inCharset" to "utf-8",
                "outCharset" to "utf-8", "notice" to "0", "format" to "json",
                "platform" to "h5", "needNewCode" to "1", "cid" to "205360956",
                "ct" to "20", "userid" to uin, "reqtype" to "3",
                "sin" to "0", "ein" to "200",
            ),
        )
        return parseCollectedPlaylists(fetchGet(url))
    }

    internal fun parseCollectedPlaylists(data: ByteArray): List<Playlist> {
        val root = parseJsonObject(data)
        val code = root.intOrNull("code") ?: 0
        val payload = root.obj("data")
        var rows = payload.arr("cdlist")
        if (rows.isEmpty()) rows = payload.arr("list")
        if (rows.isEmpty()) rows = root.arr("cdlist")
        val total = payload.intOrNull("totaldiss", "total")
        RunLog.info(
            "qqmusic",
            "QQ收藏歌单回包：code=$code，data字段=[" +
                "${payload?.keys()?.asSequence()?.sorted()?.joinToString(",") ?: ""}]" +
                "，cdlist ${rows.size}条" +
                (total?.let { "（totaldiss=$it）" } ?: "") +
                (rows.firstOrNull()?.let {
                    "，首条字段:${it.keys().asSequence().sorted().joinToString(",")}"
                } ?: ""),
        )
        if (code != 0) throw QQException.ApiCode(code)
        val seen = mutableSetOf<String>()
        return rows.mapNotNull { item ->
            val id = item.str("dissid", "diss_id", "tid", "id") ?: return@mapNotNull null
            if (id == "0" || !seen.add(id)) return@mapNotNull null
            Playlist(
                id = id,
                platform = MusicPlatform.QQ,
                name = item.str(
                    "dissname", "diss_name", "dirName", "title", "name",
                ) ?: "",
                coverUrl = item.str(
                    "logo", "picurl", "imgurl", "cover", "diss_cover",
                ),
                trackCount = (item.intOrNull(
                    "songnum", "song_num", "song_count", "song_cnt", "num0",
                ) ?: 0).toLong(),
                playCount = (item.intOrNull("listennum", "listen_num") ?: 0).toLong(),
            )
        }.filter { it.name.isNotEmpty() }
    }

    /**
     * Last-resort created list: fcg_user_created_diss (public profile
     * shape, g_tk 5381 + hostuin; jsososo/QQMusicApi /user/songlist).
     * Rows in data.disslist with dirid (201 =「我喜欢」) / tid /
     * diss_name / diss_cover / song_cnt. Code 4000 = profile not
     * public, which is an empty answer here, not an error.
     */
    private suspend fun createdDissPlaylists(
        uin: String,
    ): List<CreatedByUinEntry> {
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/rsc/fcgi-bin/fcg_user_created_diss",
            listOf(
                "hostUin" to "0", "hostuin" to uin, "sin" to "0",
                "size" to "200", "g_tk" to "5381", "loginUin" to "0",
                "format" to "json", "inCharset" to "utf8",
                "outCharset" to "utf-8", "notice" to "0",
                "platform" to "yqq.json", "needNewCode" to "0",
            ),
        )
        return parseCreatedDissPlaylists(fetchGet(url))
    }

    internal fun parseCreatedDissPlaylists(
        data: ByteArray,
    ): List<CreatedByUinEntry> {
        val root = parseJsonObject(data)
        val code = root.intOrNull("code") ?: 0
        val payload = root.obj("data")
        var rows = payload.arr("disslist")
        if (rows.isEmpty()) rows = payload.arr("list")
        RunLog.info(
            "qqmusic",
            "QQ创建列表兜底回包：code=$code，data字段=[" +
                "${payload?.keys()?.asSequence()?.sorted()?.joinToString(",") ?: ""}]" +
                "，disslist ${rows.size}条" +
                (rows.firstOrNull()?.let {
                    "，首条字段:${it.keys().asSequence().sorted().joinToString(",")}"
                } ?: ""),
        )
        if (code == 4000) return emptyList()
        if (code != 0) throw QQException.ApiCode(code)
        val seen = mutableSetOf<String>()
        return rows.mapNotNull { item ->
            val id = item.str("tid", "dissid", "diss_id", "id")
                ?: return@mapNotNull null
            if (id == "0" || !seen.add(id)) return@mapNotNull null
            val dirId = item.intOrNull("dirid", "dirId", "dir_id")
            var title = item.str(
                "diss_name", "dissname", "dirName", "name", "title",
            ) ?: ""
            if (title.isEmpty() && dirId == 201) title = "我喜欢"
            if (title.isEmpty()) return@mapNotNull null
            CreatedByUinEntry(
                playlist = Playlist(
                    id = id,
                    platform = MusicPlatform.QQ,
                    name = title,
                    coverUrl = item.str(
                        "diss_cover", "picurl", "imgurl", "cover", "logo",
                    ),
                    trackCount = (item.intOrNull(
                        "song_cnt", "songnum", "song_num", "song_count",
                    ) ?: 0).toLong(),
                    playCount = (item.intOrNull(
                        "listen_num", "listennum",
                    ) ?: 0).toLong(),
                ),
                dirId = dirId,
            )
        }
    }

    private suspend fun profileHomePlaylists(uin: String): QQUserPlaylists {
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg",
            listOf(
                "g_tk" to gTK().toString(), "inCharset" to "utf-8",
                "outCharset" to "utf-8", "notice" to "0", "format" to "json",
                "platform" to "h5", "needNewCode" to "1", "cid" to "205360838",
                "ct" to "20", "userid" to uin, "reqfrom" to "1", "reqtype" to "0",
            ),
        )
        return parseUserPlaylists(fetchGet(url))
    }

    internal data class CreatedByUinEntry(val playlist: Playlist, val dirId: Int?)

    /** Shape variants tried in turn; first non-empty wins (iOS Beta17). */
    private suspend fun createdPlaylistsByUin(uin: String): List<CreatedByUinEntry> {
        val uinLong = uin.toLongOrNull() ?: 0L
        val webComm = JSONObject()
            .put("ct", 24).put("cv", 0).put("format", "json")
            .put("inCharset", "utf-8").put("outCharset", "utf-8")
            .put("notice", 0).put("platform", "yqq.json")
            .put("needNewCode", 1).put("uin", uinLong)
            .put("g_tk_new_20200303", gTK()).put("g_tk", gTK())
        val shapes = listOf(
            Triple("uin数字+桌面comm", JSONObject().put("uin", uinLong), musicuComm()),
            Triple("uin字符串+网页comm", JSONObject().put("uin", uin), webComm),
            Triple(
                "hostUin+网页comm",
                JSONObject().put("hostUin", uinLong).put("uin", uinLong),
                webComm,
            ),
        )
        var lastError: Throwable? = null
        var sawEmptySuccess = false
        for ((label, param, comm) in shapes) {
            // The music credential rides in comm too, like the generic
            // musicu() path; iOS omitted it here and relied on the
            // Cookie header alone.
            authst()?.let { comm.put("authst", it) }
            try {
                val body = JSONObject()
                    .put(
                        "req_1",
                        JSONObject()
                            .put("module", "music.musicasset.PlaylistBaseRead")
                            .put("method", "GetPlaylistByUin")
                            .put("param", param),
                    )
                    .put("comm", comm)
                val data = withContext(Dispatchers.IO) {
                    QQHttp.postJson(MUSICU_URL, body, explicitCookie = cookie())
                }
                val entries = parseCreatedByUin(data)
                RunLog.info(
                    "qqmusic",
                    "QQ GetPlaylistByUin[$label]：${createdByUinDiagnostics(data)}" +
                        "，解析出${entries.size}个创建歌单" +
                        "（${entries.joinToString("、") { it.playlist.name }}）",
                )
                if (entries.isNotEmpty()) return entries
                sawEmptySuccess = true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                lastError = e
                RunLog.warn("qqmusic", "QQ GetPlaylistByUin[$label]失败", e)
            }
        }
        // A code-0 empty answer from any shape means QQ answered;
        // another shape's error must not poison the whole source.
        if (!sawEmptySuccess) lastError?.let { throw it }
        return emptyList()
    }

    /**
     * One-line shape summary of a GetPlaylistByUin reply for the run
     * log (iOS createdByUinDiagnostics): module code plus payload/list
     * keys, so an empty parse says whether QQ sent nothing or sent a
     * shape the parser does not know. No credential values.
     */
    internal fun createdByUinDiagnostics(data: ByteArray): String {
        val root = runCatching { parseJsonObject(data) }.getOrNull()
            ?: return "回包非JSON（${data.size}字节）"
        val req = root.obj("req_1") ?: root.obj("req_0")
        val payload = req.obj("data") ?: root.obj("data")
        val code = req.intOrNull("code") ?: root.intOrNull("code") ?: -1
        val payloadKeys = payload?.keys()?.asSequence()?.sorted()
            ?.joinToString(",") ?: ""
        var listNote = "无列表字段"
        for (key in listOf("v_playlist", "v_list", "list", "playlist")) {
            val rows = payload.arr(key)
            if (rows.isNotEmpty()) {
                val fields = rows.first().keys().asSequence().sorted()
                    .joinToString(",")
                listNote = "$key 共${rows.size}条，首条字段:$fields"
                break
            }
        }
        return "code=$code，data字段:[$payloadKeys]，$listNote"
    }

    // ---- Account profile + membership ----

    /**
     * Nickname/avatar from GetLoginUserInfo, falling back to the profile
     * homepage, then a QQ-avatar placeholder; membership merged from
     * vip_login_base (the only payload carrying 绿钻/SVIP flags).
     * A vip failure keeps the profile with no badge, never fabricated.
     */
    suspend fun accountProfile(): QQAccountProfile {
        val uin = store.activeUin() ?: throw QQException.NotLoggedIn()
        var profile: QQAccountProfile? = null
        val loginInfoBody = JSONObject()
            .put(
                "req_1",
                JSONObject()
                    .put("module", "music.UserInfo.userInfoServer")
                    .put("method", "GetLoginUserInfo")
                    .put("param", JSONObject()),
            )
            .put(
                "comm",
                JSONObject().put("uin", uin.toLongOrNull() ?: 0L)
                    .put("format", "json").put("ct", 24).put("cv", 0),
            )
        tryOrNull {
            val data = withContext(Dispatchers.IO) {
                QQHttp.postJson(MUSICU_URL, loginInfoBody, explicitCookie = cookie())
            }
            parseAccountProfile(data, uin)
        }?.takeIf { it.nickname != "QQ音乐账号" }?.let { profile = it }

        if (profile == null) {
            profile = tryOrNull { parseAccountProfile(profileHomeRaw(uin), uin) }
                ?: QQAccountProfile(
                    uin = uin,
                    nickname = "QQ音乐账号",
                    avatarUrl = "https://q.qlogo.cn/headimg_dl?dst_uin=$uin&spec=100",
                )
        }
        val membership = tryOrNull {
            parseQQVipMembership(
                musicu("VipLogin.VipLoginInter", "vip_login_base", JSONObject()),
            )
        }
        val base = profile ?: QQAccountProfile(
            uin = uin, nickname = "QQ音乐账号",
            avatarUrl = "https://q.qlogo.cn/headimg_dl?dst_uin=$uin&spec=100",
        )
        val result = base.copy(membership = membership)
        store.updateProfile(
            id = uin,
            nickname = result.nickname,
            avatarUrl = result.avatarUrl,
            membership = membership,
            clearMembership = membership == null,
        )
        return result
    }

    private suspend fun profileHomeRaw(uin: String): ByteArray {
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg",
            listOf(
                "g_tk" to gTK().toString(), "inCharset" to "utf-8",
                "outCharset" to "utf-8", "notice" to "0", "format" to "json",
                "platform" to "h5", "needNewCode" to "1", "cid" to "205360838",
                "ct" to "20", "userid" to uin, "reqfrom" to "1", "reqtype" to "0",
            ),
        )
        return fetchGet(url)
    }

    // ---- Playback: vkey sequential downgrade ----

    /**
     * Downgrade ladder from the requested tier down （臻品全景声 Q001/Q000 →
     * 臻品 AI00/RS01 → SQ F000 → HQ M800 → NAC TL01（仅选 NAC 时）→
     * 标准 M500/C400 → 默认无 filename). NAC is skipped unless picked:
     * ExoPlayer cannot decode the proprietary .nac codec either.
     */
    fun vkeyAttempts(mediaMid: String, quality: QQQuality): List<QQVkeyAttempt> {
        val ladder = listOf(
            QQVkeyAttempt("atmos", "Q001$mediaMid.flac"),
            QQVkeyAttempt("atmos", "Q000$mediaMid.flac"),
            QQVkeyAttempt("zhenpin", "AI00$mediaMid.flac"),
            QQVkeyAttempt("zhenpin", "RS01$mediaMid.flac"),
            QQVkeyAttempt("lossless", "F000$mediaMid.flac"),
            QQVkeyAttempt("exhigh", "M800$mediaMid.mp3"),
            QQVkeyAttempt("nac", "TL01$mediaMid.nac"),
            QQVkeyAttempt("standard", "M500$mediaMid.mp3"),
            QQVkeyAttempt("standard", "C400$mediaMid.m4a"),
        )
        val start = when (quality) {
            QQQuality.ATMOS -> 0
            QQQuality.ZHENPIN -> 2
            QQQuality.LOSSLESS -> 4
            QQQuality.EXHIGH -> 5
            QQQuality.NAC -> 6
            QQQuality.STANDARD -> 7
        }
        return ladder.drop(start)
            .filter { quality == QQQuality.NAC || it.qualityToken != "nac" } +
            QQVkeyAttempt("默认", null)
    }

    /**
     * Full-track playable URL for [track] (id = song mid), walking the
     * ladder one rung at a time and stopping at the first success.
     * Throws [QQException.NoPlayableUrl] only when every rung failed —
     * never returns a preview. Missing media_mid is completed from
     * song detail first (smartbox-sourced rows).
     */
    suspend fun playbackUrl(
        track: Track,
        quality: QQQuality = QQQuality.ATMOS,
    ): QQVkeyResolution {
        var meta = metaCache[track.id]
        if (meta?.mediaMid == null) {
            songDetail(track.id)?.let { meta = metaCache[track.id] }
        }
        val mediaMid = meta?.mediaMid ?: track.id
        val failed = mutableListOf<String>()
        val reasons = mutableListOf<String>()
        for (attempt in vkeyAttempts(mediaMid, quality)) {
            try {
                val url = vkeyUrl(track.id, attempt.filename)
                return QQVkeyResolution(url, attempt.qualityToken, attempt.filename, failed)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failed.add(attempt.qualityToken)
                reasons.add("${attempt.qualityToken}（${attempt.filename ?: "默认"}）: ${e.message}")
            }
        }
        throw QQException.NoPlayableUrl(reasons)
    }

    private suspend fun vkeyUrl(songMid: String, filename: String?): String {
        val param = JSONObject()
            .put("guid", store.vkeyGuid())
            .put("songmid", JSONArray().put(songMid))
            .put("songtype", JSONArray().put(0))
            .put("uin", store.activeUin() ?: "0")
            .put("loginflag", 1)
            .put("platform", "20")
        filename?.let { param.put("filename", JSONArray().put(it)) }
        // VIP tracks need the membership credential in the param itself
        // (authst = musickey), not only the Cookie header (iOS).
        authst()?.let { param.put("authst", it) }
        val comm = JSONObject()
            .put("uin", store.activeUin()?.toLongOrNull() ?: 0L)
            .put("format", "json").put("ct", 24).put("cv", 0)
            .put("platform", "yqq").put("needNewCode", 1)
            .put("g_tk", gTK()).put("g_tk_new_20200303", gTK())
        authst()?.let { comm.put("authst", it) }
        val body = JSONObject()
            .put(
                "req_1",
                JSONObject().put("module", "vkey.GetVkeyServer")
                    .put("method", "CgiGetVkey").put("param", param),
            )
            .put("comm", comm)
        val data = withContext(Dispatchers.IO) {
            QQHttp.postJson(MUSICU_URL, body, explicitCookie = cookie())
        }
        val url = parseVkey(data)
        store.cacheVkey(songMid, extractVkey(url))
        // QQ sometimes issues a purl whose CDN file does not exist;
        // a 1-byte Range probe rejects only a definitive 404/410 so
        // the ladder downgrades instead of the source dying (iOS).
        if (isDeadStreamUrl(url)) throw QQException.NoPlayableUrl()
        return url
    }

    private suspend fun isDeadStreamUrl(url: String): Boolean =
        withContext(Dispatchers.IO) {
            runCatching {
                val resp = QQHttp.request(
                    "GET", url,
                    headers = mapOf("Range" to "bytes=0-0"),
                    timeoutMs = 8_000,
                )
                resp.status == 404 || resp.status == 410
            }.getOrDefault(false)
        }

    /** `vkey` query value of an issued purl, null when absent. */
    fun extractVkey(url: String): String? =
        QQHttp.queryValue(url, "vkey")?.ifEmpty { null }

    // ---- Song detail / enrichment ----

    /** Full song object via musicu song detail; null on any failure. */
    suspend fun songDetail(mid: String): Track? {
        val body = JSONObject()
            .put("comm", musicuComm())
            .put(
                "req_1",
                JSONObject().put("module", "music.pf_song_detail_svr")
                    .put("method", "get_song_detail_yqq")
                    .put("param", JSONObject().put("song_mid", mid)),
            )
        val data = tryOrNull {
            withContext(Dispatchers.IO) {
                QQHttp.postJson(MUSICU_URL, body, explicitCookie = cookie())
            }
        } ?: return null
        val info = parseJsonObject(data).obj("req_1").obj("data").obj("track_info")
        return info?.let { trackFromSong(it) }
    }

    /** Fill missing media_mid/cover in one CgiGetTrackInfo batch (iOS). */
    suspend fun enrichedTracks(tracks: List<Track>): List<Track> {
        val needy = tracks.filter {
            metaCache[it.id]?.mediaMid == null || it.coverUrl == null
        }
        if (needy.isEmpty()) return tracks
        val mids = JSONArray()
        val types = JSONArray()
        needy.forEach { mids.put(it.id); types.put(0) }
        val body = JSONObject()
            .put("comm", musicuComm())
            .put(
                "req_1",
                JSONObject().put("module", "music.trackInfo.UniformRuleCtrl")
                    .put("method", "CgiGetTrackInfo")
                    .put(
                        "param",
                        JSONObject()
                            .put("ids", JSONArray()).put("mids", mids)
                            .put("types", types).put("scene", 0)
                            .put("modify_stamp", JSONArray())
                            .put("ctx", 0).put("client", 1),
                    ),
            )
        val data = tryOrNull {
            withContext(Dispatchers.IO) {
                QQHttp.postJson(MUSICU_URL, body, explicitCookie = cookie())
            }
        } ?: return tracks
        val full = parseJsonObject(data).obj("req_1").obj("data").arr("tracks")
            .mapNotNull { trackFromSong(it) }
        if (full.isEmpty()) return tracks
        val byMid = full.associateBy { it.id }
        return tracks.map { track ->
            val merged = byMid[track.id] ?: return@map track
            merged.copy(
                title = merged.title.ifEmpty { track.title },
                artists = merged.artists.ifEmpty { track.artists },
            )
        }
    }

    // ---- Lyrics (original platform only) / comments ----

    /** Raw LRC + translation from QQ itself; no cross-platform fallback. */
    suspend fun lyricsRaw(songMid: String): Pair<String, String?> {
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg",
            listOf(
                "songmid" to songMid, "format" to "json", "nobase64" to "1",
                "g_tk" to gTK().toString(), "loginUin" to "0", "hostUin" to "0",
                "inCharset" to "utf8", "outCharset" to "utf-8", "notice" to "0",
                "platform" to "yqq.json", "needNewCode" to "0",
            ),
        )
        val root = parseJsonObject(fetchGet(url))
        fun decode(value: String?): String? {
            if (value.isNullOrEmpty()) return null
            if (value.contains('[')) return value
            // nobase64 is sometimes ignored; fall back to base64.
            return runCatching {
                String(Base64.getDecoder().decode(value), Charsets.UTF_8)
            }.getOrDefault(value)
        }
        val lyric = decode(root.str("lyric")) ?: throw QQException.BadResponse()
        return lyric to decode(root.str("trans"))
    }

    suspend fun lyrics(track: Track): List<LyricLine> {
        val (lyric, translation) = lyricsRaw(track.id)
        return parseLrc(lyric, translation)
    }

    /**
     * LRC → lines, translation merged by timestamp (nearest within 500ms).
     * QQ's classic endpoint returns plain LRC (iOS parity, no qrc); when a
     * body carries inline word tags (`<mm:ss.xx>字` / `(startMs,durMs,0)字`)
     * the measured per-word timing is recovered onto the line.
     */
    internal fun parseLrc(lyric: String, translation: String?): List<LyricLine> {
        val stamp = Regex("""\[(\d+):(\d+)(?:[.:](\d+))?]""")
        fun parse(text: String): List<Pair<Long, String>> {
            val out = mutableListOf<Pair<Long, String>>()
            for (line in text.lineSequence()) {
                val matches = stamp.findAll(line).toList()
                if (matches.isEmpty()) continue
                val content = line.replace(stamp, "").trim()
                for (m in matches) {
                    val min = m.groupValues[1].toLongOrNull() ?: continue
                    val sec = m.groupValues[2].toLongOrNull() ?: continue
                    val fracRaw = m.groupValues[3]
                    val fracMs = when (fracRaw.length) {
                        0 -> 0L
                        1 -> fracRaw.toLong() * 100
                        2 -> fracRaw.toLong() * 10
                        else -> fracRaw.take(3).toLong()
                    }
                    out.add((min * 60 + sec) * 1000 + fracMs to content)
                }
            }
            return out.sortedBy { it.first }
        }
        val transLines = translation?.let { parse(it) } ?: emptyList()
        return parse(lyric).map { (timeMs, rawText) ->
            val words = LyricsTiming.parseInlineWordTags(rawText, timeMs)
            val text = if (words != null) {
                words.joinToString("") { it.text }.trim()
            } else {
                LyricsTiming.stripInlineWordTags(rawText).trim()
            }
            val trans = transLines.minByOrNull { kotlin.math.abs(it.first - timeMs) }
                ?.takeIf { kotlin.math.abs(it.first - timeMs) <= 500 }
                ?.second?.let { LyricsTiming.stripInlineWordTags(it).trim() }
                ?.takeIf { it.isNotEmpty() && it != text }
            LyricLine(
                timeMs = timeMs,
                text = text,
                translation = trans,
                words = words.orEmpty(),
                endMs = words?.lastOrNull()?.endMs?.takeIf { it > timeMs },
            )
        }
    }

    /** Comments by numeric song id (completed via song detail when unknown). */
    suspend fun comments(track: Track, page: Int = 0, pageSize: Int = 20): QQCommentsResult {
        var songId = metaCache[track.id]?.songId
        if (songId == null) {
            songDetail(track.id)
            songId = metaCache[track.id]?.songId
        }
        val id = songId ?: throw QQException.BadResponse("QQ评论需要数字 songID")
        return commentsBySongId(id, page, pageSize)
    }

    suspend fun commentsBySongId(
        songId: String,
        page: Int = 0,
        pageSize: Int = 20,
    ): QQCommentsResult {
        val url = QQHttp.queryUrl(
            "https://c.y.qq.com/base/fcgi-bin/fcg_global_comment_h5.fcg",
            listOf(
                "biztype" to "1", "topid" to songId, "cmd" to "8",
                "pagenum" to page.toString(), "pagesize" to pageSize.toString(),
                "format" to "json",
            ),
        )
        return parseComments(fetchGet(url), pageSize)
    }

    // ---- Recent plays / listening-report counts ----

    data class RecentPlay(val track: Track, val plays: Int, val playedAtMs: Long? = null)

    /** Recent-play window rows with listenCnt (PlayRecentlyRead, type 2). */
    suspend fun recentPlays(requestCount: Int = 2500): List<RecentPlay> {
        if (store.activeUin() == null) throw QQException.NotLoggedIn()
        val data = musicu(
            "music.musicasset.PlayRecentlyRead", "GetPlayRecentlyInfo",
            JSONObject().put("requestCnt", requestCount).put("type", 2)
                .put("updateTime", 0).put("lastTime", 0),
        )
        val code = musicuCode(data)
        if (code != 0) throw QQException.ApiCode(code ?: -1)
        return parseRecentPlays(data)
    }

    /** musicu module code (req_1.code); 0 = accepted. */
    internal fun musicuCode(data: ByteArray): Int? =
        runCatching { parseJsonObject(data).obj("req_1").intOrNull("code") }.getOrNull()

    // ---- Parsers (tolerant, iOS shapes) ----

    /** One QQ song object in either endpoint generation → shared Track + meta. */
    internal fun trackFromSong(song: JSONObject): Track? {
        val mid = song.str("mid", "songmid") ?: return null
        val singers = song.arr("singer")
        val singerNames = singers.mapNotNull { it.str("name") }
        val album = song.obj("album")
        val albumMid = album.str("pmid", "mid") ?: song.str("albummid")
        val file = song.obj("file")
        remember(
            QQTrackMeta(
                mid = mid,
                songId = song.str("id", "songid"),
                mediaMid = file.str("media_mid") ?: song.str("strMediaMid"),
                singerId = singers.firstOrNull().str("id", "singerid"),
                albumMid = albumMid,
                artistMids = singers.mapNotNull { it.str("mid", "singermid", "singerMID") },
            ),
        )
        // pay.pay_play == 1 marks a VIP-gated track in desktop payloads;
        // absent elsewhere, so grey stays false rather than guessed.
        val grey = song.obj("pay").intOrNull("pay_play") == 1
        return Track(
            id = mid,
            platform = MusicPlatform.QQ,
            title = song.str("name", "songname", "title") ?: "",
            artists = singerNames.joinToString(" / "),
            album = album.str("name") ?: song.str("albumname") ?: "",
            coverUrl = albumMid?.let {
                "https://y.gtimg.cn/music/photo_new/T002R300x300M000$it.jpg"
            },
            durationMs = (song.intOrNull("interval") ?: 0) * 1000L,
            grey = grey,
        )
    }

    internal fun parseMusicuSearch(data: ByteArray): QQSearchResult {
        val outcome = parseMusicuSearchOutcome(data)
        // A non-zero module code with nothing usable is an explicit
        // error for direct callers; the search paths use the outcome
        // form so the filtered shape can fall back instead of dying.
        if (outcome.blocked && outcome.code != null && outcome.code != 0) {
            throw QQException.ApiCode(outcome.code)
        }
        return outcome.result
    }

    private fun parseMusicuSearchOutcome(data: ByteArray): MusicuSearchOutcome {
        val root = parseJsonObject(data)
        val req = root.obj("req_1")
        val code = req.intOrNull("code")
        val body = req.obj("data").obj("body")
        val songRows = body.obj("song").arr("list")
        val tracks = songRows.mapNotNull { trackFromSong(it) }
        if (songRows.isNotEmpty() && tracks.isEmpty()) {
            // QQ sent songs the parser could not read (field rename);
            // that is not a genuine empty result. Raw shape to log.
            RunLog.warn(
                "qqmusic",
                "QQ搜索歌曲解析为空：song.list ${songRows.size}条，首条字段:" +
                    songRows.first().keys().asSequence().sorted().joinToString(","),
            )
        }
        val albums = body.obj("album").arr("list").mapNotNull { item ->
            val mid = item.str("albumMID", "albumMid", "mid") ?: return@mapNotNull null
            Playlist(
                id = "album:$mid",
                platform = MusicPlatform.QQ,
                name = item.str("albumName", "name", "title") ?: "",
                coverUrl = item.str("albumPic", "pic")?.replace("http://", "https://")
                    ?: "https://y.gtimg.cn/music/photo_new/T002R300x300M000$mid.jpg",
                trackCount = (item.intOrNull("song_count", "songnum") ?: 0).toLong(),
            )
        }
        val artists = body.obj("singer").arr("list").mapNotNull { item ->
            val mid = item.str("singerMID", "singerMid", "mid") ?: return@mapNotNull null
            QQArtist(
                mid = mid,
                name = item.str("singerName", "name") ?: "",
                avatarUrl = item.str("singerPic", "pic")?.replace("http://", "https://")
                    ?: "https://y.gtimg.cn/music/photo_new/T001R300x300M000$mid.jpg",
                trackCount = item.intOrNull("songNum", "song_num"),
                albumCount = item.intOrNull("albumNum", "album_num"),
            )
        }
        val playlists = body.obj("songlist").arr("list").mapNotNull { playlistFromItem(it) }
        val meta = req.obj("data").obj("meta")
        val total = meta.intOrNull("sum") ?: tracks.size
        return MusicuSearchOutcome(
            result = QQSearchResult(
                tracks = tracks, artists = artists, albums = albums,
                playlists = playlists, hasMore = tracks.size < total,
            ),
            code = code,
            isFilter = meta.intOrNull("is_filter"),
        )
    }

    private fun playlistFromItem(item: JSONObject): Playlist? {
        val id = item.str("dissid", "tid", "id") ?: return null
        return Playlist(
            id = id,
            platform = MusicPlatform.QQ,
            name = item.str("dissname", "name", "title") ?: "",
            coverUrl = item.str("imgurl", "picurl", "cover"),
            trackCount = (item.intOrNull("song_count", "songnum") ?: 0).toLong(),
            playCount = (item.intOrNull("listennum", "listen_num") ?: 0).toLong(),
        )
    }

    internal fun parseSmartboxSearch(data: ByteArray): QQSearchResult {
        val root = parseJsonObject(data)
        val code = root.intOrNull("code")
        if (code != null && code != 0) throw QQException.ApiCode(code)
        val payload = root.obj("data")
        val tracks = payload.obj("song").arr("itemlist").mapNotNull { item ->
            val mid = item.str("mid") ?: return@mapNotNull null
            remember(QQTrackMeta(mid = mid, songId = item.str("id", "docid")))
            Track(
                id = mid,
                platform = MusicPlatform.QQ,
                title = item.str("name") ?: "",
                artists = item.str("singer") ?: "",
            )
        }
        val albums = payload.obj("album").arr("itemlist").mapNotNull { item ->
            val mid = item.str("mid") ?: return@mapNotNull null
            Playlist(
                id = "album:$mid",
                platform = MusicPlatform.QQ,
                name = item.str("name") ?: "",
                coverUrl = item.str("pic")?.replace("http://", "https://"),
            )
        }
        // Singer rows ride along too (verified live 2026-12-26:
        // data.singer.itemlist carries mid/name/pic), so a filtered
        // 歌手 tab still has a fallback instead of a fake empty.
        val artists = payload.obj("singer").arr("itemlist").mapNotNull { item ->
            val mid = item.str("mid") ?: return@mapNotNull null
            QQArtist(
                mid = mid,
                name = item.str("name", "singer") ?: "",
                avatarUrl = item.str("pic")?.replace("http://", "https://")
                    ?: "https://y.gtimg.cn/music/photo_new/T001R300x300M000$mid.jpg",
            )
        }
        return QQSearchResult(tracks = tracks, artists = artists, albums = albums)
    }

    internal fun parsePlaylistDetail(data: ByteArray, playlistId: String): QQPlaylistDetail {
        val root = parseJsonObject(data)
        val cd = root.arr("cdlist").firstOrNull()
        if (cd == null) {
            // Surface the endpoint code (1000 = login rejected, e.g. a
            // private/own playlist on a fallback-only session) instead
            // of a generic failure; raw shape goes to the log.
            val code = root.intOrNull("code")
            RunLog.warn(
                "qqmusic",
                "QQ歌单详情回包无cdlist：id=$playlistId，code=${code ?: "无"}，" +
                    "顶层字段:[${root.keys().asSequence().sorted().joinToString(",")}]",
            )
            if (code != null && code != 0) throw QQException.ApiCode(code)
            throw QQException.BadResponse("QQ歌单详情没加载出来，请稍后重试")
        }
        val songRows = cd.arr("songlist")
        val tracks = songRows.mapNotNull { trackFromSong(it) }
        val declared = cd.intOrNull("songnum") ?: 0
        if (tracks.isEmpty() && (declared > 0 || songRows.isNotEmpty())) {
            // QQ sent songs the parser could not read (field rename),
            // which is not the same as a genuinely empty playlist.
            RunLog.warn(
                "qqmusic",
                "QQ歌单详情歌曲解析为空：id=$playlistId，songnum=$declared" +
                    "，songlist ${songRows.size}条" +
                    (songRows.firstOrNull()?.let {
                        "，首条字段:${it.keys().asSequence().sorted().joinToString(",")}"
                    } ?: ""),
            )
            throw QQException.BadResponse("QQ歌单歌曲没解析出来，请稍后重试")
        }
        return QQPlaylistDetail(
            playlist = Playlist(
                id = playlistId,
                platform = MusicPlatform.QQ,
                name = cd.str("dissname", "name") ?: "",
                coverUrl = cd.str("logo", "picurl"),
                trackCount = (cd.intOrNull("songnum") ?: tracks.size).toLong(),
                description = cd.str("desc"),
            ),
            tracks = tracks,
        )
    }

    internal fun parseToplists(data: ByteArray): List<QQToplist> {
        val root = parseJsonObject(data)
        return root.obj("data").arr("topList").mapNotNull { item ->
            val id = item.str("id", "topId") ?: return@mapNotNull null
            val preview = item.arr("songList").take(3).map { song ->
                val name = song.str("songname", "name") ?: ""
                val singer = song.str("singername", "singer") ?: ""
                if (singer.isEmpty()) name else "$name - $singer"
            }
            QQToplist(
                id = id,
                title = item.str("topTitle", "title", "name") ?: "",
                coverUrl = item.str("picUrl", "picurl"),
                preview = preview,
            )
        }
    }

    internal fun parseToplistDetail(data: ByteArray, toplistId: String): QQPlaylistDetail {
        val root = parseJsonObject(data)
        val tracks = root.arr("songlist").mapNotNull { entry ->
            val inner = entry.obj("data")
            trackFromSong(if (inner == null || inner.length() == 0) entry else inner)
        }
        val topinfo = root.obj("topinfo")
        return QQPlaylistDetail(
            playlist = Playlist(
                id = "top:$toplistId",
                platform = MusicPlatform.QQ,
                name = topinfo.str("ListName", "name") ?: "",
                coverUrl = topinfo.str("pic_v12", "picUrl"),
                trackCount = tracks.size.toLong(),
            ),
            tracks = tracks,
        )
    }

    internal fun parseAlbumDetail(data: ByteArray, mid: String): QQPlaylistDetail {
        val root = parseJsonObject(data)
        val album = root.obj("data") ?: throw QQException.BadResponse()
        if (album.length() == 0) throw QQException.BadResponse()
        val tracks = album.arr("list").mapNotNull { trackFromSong(it) }
        return QQPlaylistDetail(
            playlist = Playlist(
                id = "album:$mid",
                platform = MusicPlatform.QQ,
                name = album.str("name") ?: "",
                coverUrl = "https://y.gtimg.cn/music/photo_new/T002R300x300M000$mid.jpg",
                trackCount = (album.intOrNull("total_song_num") ?: tracks.size).toLong(),
                description = album.str("desc"),
            ),
            tracks = tracks,
        )
    }

    internal fun parseVkey(data: ByteArray): String {
        val root = parseJsonObject(data)
        val req = root.obj("req_1")
        val payload = req.obj("data")
        val sipArray = payload?.optJSONArray("sip")
        val sip = mutableListOf<String>()
        if (sipArray != null) {
            for (i in 0 until sipArray.length()) {
                sipArray.optString(i).takeIf { it.isNotEmpty() }?.let { sip.add(it) }
            }
        }
        val infos = payload.arr("midurlinfo")
        val purl = infos.firstOrNull().str("purl")
        val host = sip.firstOrNull()
        if (purl == null || host == null) {
            // Surface why purl is empty: module code + per-song result
            // (e.g. 104003 = no permission/VIP).
            val code = req.intOrNull("code") ?: root.intOrNull("code") ?: -1
            val result = infos.firstOrNull().intOrNull("result") ?: -1
            throw QQException.ApiCode(if (code != 0) code else result)
        }
        return (host + purl).replace("http://", "https://")
    }

    internal fun parseCreatedByUin(data: ByteArray): List<CreatedByUinEntry> {
        val root = parseJsonObject(data)
        val req = root.obj("req_1") ?: root.obj("req_0")
        val payload = req.obj("data") ?: root.obj("data")
        val code = req.intOrNull("code") ?: root.intOrNull("code") ?: 0
        if (code != 0) throw QQException.ApiCode(code)
        var list = payload.arr("v_playlist")
        if (list.isEmpty()) list = payload.arr("v_list")
        if (list.isEmpty()) list = payload.arr("list")
        if (list.isEmpty()) list = payload.arr("playlist")
        if (list.isEmpty()) list = payload.obj("data").arr("v_playlist")
        val seen = mutableSetOf<String>()
        return list.mapNotNull { item ->
            val id = item.str("tid", "dissid", "id") ?: return@mapNotNull null
            if (id == "0" || !seen.add(id)) return@mapNotNull null
            val dirId = item.intOrNull("dirId", "dir_id", "dirid")
            var title = item.str("dirName", "dir_name", "dissname", "name", "title") ?: ""
            if (title.isEmpty() && dirId == 201) title = "我喜欢"
            if (title.isEmpty()) return@mapNotNull null
            CreatedByUinEntry(
                playlist = Playlist(
                    id = id,
                    platform = MusicPlatform.QQ,
                    name = title,
                    coverUrl = item.str("picurl", "imgurl", "cover", "logo", "picUrl"),
                    trackCount = (item.intOrNull(
                        "songNum", "songnum", "song_count", "num0",
                    ) ?: 0).toLong(),
                ),
                dirId = dirId,
            )
        }
    }

    /**
     * Homepage payload: data.mymusic = system lists （我喜欢 first),
     * data.mydiss.list = created lists. The homepage is queried with
     * userid=<own uin>, so mydiss rows are created unconditionally —
     * creator fields are encrypted and must not demote rows (iOS Beta17).
     */
    internal fun parseUserPlaylists(data: ByteArray): QQUserPlaylists {
        val root = parseJsonObject(data)
        val payload = root.obj("data")
        if (payload == null || payload.length() == 0) {
            val code = root.intOrNull("code")
            if (code != null && code != 0) throw QQException.ApiCode(code)
            throw QQException.BadResponse()
        }
        fun row(item: JSONObject): Playlist? {
            val id = item.str("dissid", "diss_id", "tid", "id") ?: return null
            if (id == "0") return null
            return Playlist(
                id = id,
                platform = MusicPlatform.QQ,
                name = item.str(
                    "dissname", "diss_name", "dirName", "title", "name",
                ) ?: "",
                coverUrl = item.str(
                    "picurl", "imgurl", "cover", "logo", "diss_cover",
                ),
                trackCount = (item.intOrNull(
                    "songnum", "song_num", "song_count", "song_cnt", "num0",
                ) ?: 0).toLong(),
            )
        }
        fun rows(value: Any?): List<JSONObject> {
            // mymusic/mydiss ship as bare arrays and {list:[…]} dicts.
            when (value) {
                is JSONArray -> {
                    val out = mutableListOf<JSONObject>()
                    for (i in 0 until value.length()) {
                        value.optJSONObject(i)?.let { out.add(it) }
                    }
                    if (out.isNotEmpty()) return out
                }
                is JSONObject -> {
                    for (key in listOf("list", "v_list", "v_playlist")) {
                        val nested = value.arr(key)
                        if (nested.isNotEmpty()) return nested
                    }
                }
            }
            return emptyList()
        }
        val mymusicRows = rows(payload.opt("mymusic"))
        val mydissRows = rows(payload.opt("mydiss"))
        val mydissNum = payload.obj("mydiss")
            .intOrNull("num", "total", "count")
        val created = mutableListOf<Playlist>()
        // Header line like iOS: payload shape first, so an empty parse
        // in the log says whether QQ sent nothing or sent a new shape.
        val basis = mutableListOf(
            "主页回包：code=${root.intOrNull("code") ?: "无"}，data字段[" +
                payload.keys().asSequence().sorted().joinToString(",") +
                "]，mymusic ${mymusicRows.size}条，mydiss ${mydissRows.size}条" +
                (mydissNum?.let { "（num=$it）" } ?: ""),
        )
        fun add(playlist: Playlist, why: String) {
            if (created.any { it.id == playlist.id }) {
                basis.add("「${playlist.name}」(id=${playlist.id})→重复合并：$why")
                return
            }
            created.add(playlist)
            basis.add("「${playlist.name}」(id=${playlist.id})→创建：$why")
        }
        for (item in mymusicRows) {
            row(item)?.let { add(it, "mymusic系统列表") }
                ?: basis.add(
                    "mymusic条目无可用id，跳过（字段:" +
                        item.keys().asSequence().sorted().joinToString(",") + "）",
                )
        }
        for (item in mydissRows) {
            row(item)?.let { add(it, "mydiss.list自建列表") }
                ?: basis.add(
                    "mydiss条目无可用id，跳过（字段:" +
                        item.keys().asSequence().sorted().joinToString(",") + "）",
                )
        }
        return QQUserPlaylists(created = created, classificationBasis = basis)
    }

    /** Fold GetPlaylistByUin rows into the homepage split (iOS merge). */
    internal fun mergeUserPlaylists(
        profile: QQUserPlaylists?,
        byUin: List<CreatedByUinEntry>,
    ): QQUserPlaylists {
        val created = (profile?.created ?: emptyList()).toMutableList()
        val subscribed = (profile?.subscribed ?: emptyList()).toMutableList()
        val basis = (profile?.classificationBasis ?: emptyList()).toMutableList()
        for (entry in byUin) {
            val playlist = entry.playlist
            val dirNote = entry.dirId?.let { "dirId=$it" } ?: "dirId缺失"
            when {
                created.any { it.id == playlist.id } ->
                    basis.add("「${playlist.name}」(id=${playlist.id})→创建：GetPlaylistByUin确认（$dirNote），与主页重复合并")
                subscribed.any { it.id == playlist.id } -> {
                    subscribed.removeAll { it.id == playlist.id }
                    created.add(playlist)
                    basis.add("「${playlist.name}」(id=${playlist.id})→创建：主页误判收藏，GetPlaylistByUin确认自建（$dirNote）")
                }
                entry.dirId == 201 && created.any { it.name.contains("我喜欢") } ->
                    basis.add("「${playlist.name}」(id=${playlist.id})→创建：GetPlaylistByUin的我喜欢（$dirNote），与主页我喜欢合并")
                else -> {
                    created.add(playlist)
                    basis.add("「${playlist.name}」(id=${playlist.id})→创建：仅GetPlaylistByUin返回（$dirNote)，主页未返回，可能是私密歌单）")
                }
            }
        }
        return QQUserPlaylists(created, subscribed, basis)
    }

    /** Tolerant profile parser over either payload generation (iOS). */
    internal fun parseAccountProfile(data: ByteArray, uin: String): QQAccountProfile? {
        val root = runCatching { parseJsonObject(data) }.getOrNull() ?: return null
        val dicts = mutableListOf<JSONObject>()
        fun collect(node: Any?) {
            when (node) {
                is JSONObject -> {
                    dicts.add(node)
                    node.keys().forEach { collect(node.opt(it)) }
                }
                is JSONArray -> for (i in 0 until node.length()) collect(node.opt(i))
            }
        }
        collect(root)
        var nickname: String? = null
        var avatar: String? = null
        for (dict in dicts) {
            if (nickname == null) nickname = dict.str("nick", "nickname", "name", "user_name")
            if (avatar == null) {
                avatar = dict.str(
                    "headpic", "headurl", "head_url", "avatar",
                    "avatarurl", "avatar_url", "picurl",
                )
            }
            if (nickname != null && avatar != null) break
        }
        return QQAccountProfile(
            uin = uin,
            nickname = nickname ?: "QQ音乐账号",
            avatarUrl = avatar
                ?: "https://q.qlogo.cn/headimg_dl?dst_uin=$uin&spec=100",
            membership = null, // merged from vip_login_base only
        )
    }

    /**
     * Membership from vip_login_base: top-level svip + identity block
     * (vip / HugeVip / level). Priority SVIP > 豪华绿钻 > 绿钻； all
     * flags zero/missing means no membership. 未真机验证 (same status
     * as iOS: 会员标识仍待真机验证）.
     */
    internal fun parseQQVipMembership(data: ByteArray): QQMembershipInfo? {
        val root = runCatching { parseJsonObject(data) }.getOrNull() ?: return null
        var payload = root.obj("req_1").obj("data")
        if (payload == null || payload.length() == 0) payload = root.obj("req_0").obj("data")
        if (payload == null || payload.length() == 0) payload = root.obj("data")
        val identity = payload.obj("identity")
        val level = identity.intOrNull("level")?.takeIf { it > 0 }
        return when {
            (payload.intOrNull("svip") ?: 0) > 0 ->
                QQMembershipInfo(QQMembership.SVIP, level)
            (identity.intOrNull("HugeVip") ?: 0) > 0 ->
                QQMembershipInfo(QQMembership.LUXURY_GREEN_DIAMOND, level)
            (identity.intOrNull("vip") ?: 0) > 0 ->
                QQMembershipInfo(QQMembership.GREEN_DIAMOND, level)
            else -> null
        }
    }

    internal fun parseComments(data: ByteArray, pageSize: Int): QQCommentsResult {
        val root = parseJsonObject(data)
        val comment = root.obj("comment")
        val comments = comment.arr("commentlist").map { item ->
            QQComment(
                id = item.str("rootcommentid", "commentid")
                    ?: java.util.UUID.randomUUID().toString(),
                author = item.str("nick", "nickname") ?: "",
                avatarUrl = item.str("avatarurl", "avatar"),
                content = item.str("rootcommentcontent", "content") ?: "",
                likedCount = item.intOrNull("praisenum", "likenum") ?: 0,
                timeMs = item.intOrNull("time")?.let { it * 1000L },
            )
        }
        val total = comment.intOrNull("commenttotal", "total") ?: comments.size
        return QQCommentsResult(comments, total, hasMore = comments.size >= pageSize)
    }

    internal fun parseRecentPlays(data: ByteArray): List<RecentPlay> {
        val root = runCatching { parseJsonObject(data) }.getOrNull() ?: return emptyList()
        val rows = mutableListOf<RecentPlay>()
        val seen = mutableSetOf<String>()
        fun walk(node: Any?) {
            when (node) {
                is JSONObject -> {
                    // Rows are {track, listenCnt, lastTime} (iOS walk).
                    val track = node.obj("track")?.let { trackFromSong(it) }
                    if (track != null && seen.add(track.id)) {
                        val stamp = node.intOrNull(
                            "lastTime", "last_time", "updateTime", "playTime",
                        )?.takeIf { it > 0 }
                        rows.add(
                            RecentPlay(
                                track = track,
                                plays = node.intOrNull("listenCnt", "listen_cnt")
                                    ?.takeIf { it > 0 } ?: 0,
                                playedAtMs = stamp?.let {
                                    if (it > 10_000_000_000L) it.toLong() else it * 1000L
                                },
                            ),
                        )
                        return
                    }
                    node.keys().forEach { walk(node.opt(it)) }
                }
                is JSONArray -> for (i in 0 until node.length()) walk(node.opt(i))
            }
        }
        walk(root)
        // Latest first; rows without a timestamp keep payload order after.
        return rows.withIndex().sortedWith { a, b ->
            val x = a.value.playedAtMs
            val y = b.value.playedAtMs
            when {
                x != null && y != null ->
                    if (x == y) a.index - b.index else y.compareTo(x)
                x != null -> -1
                y != null -> 1
                else -> a.index - b.index
            }
        }.map { it.value }
    }

    companion object {
        private const val MUSICU_URL = "https://u.y.qq.com/cgi-bin/musicu.fcg"
    }
}
