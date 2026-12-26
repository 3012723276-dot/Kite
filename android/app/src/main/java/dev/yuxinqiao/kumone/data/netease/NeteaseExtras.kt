package dev.yuxinqiao.kumone.data.netease

import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.Track
import org.json.JSONArray
import org.json.JSONObject

/**
 * NetEase endpoints the Rust core does not expose, called directly over
 * weapi/eapi with the iOS `NeteaseAPI.swift` shapes:
 * daily recommendations (+ dislike replacement), song comments,
 * play records （听歌排行， the synced source of the listening report),
 * like, and weblog scrobble （播放上报）.
 *
 * Daily songs also exist in the Rust core (`buildDailySongsRequest`, used
 * by `NeteaseRepository.dailySongs()`); [dailyRecommendSongs] here is the
 * same endpoint for callers that already hold a [NeteaseWebClient] and need
 * the dislike flow beside it. Prefer the Rust path where already wired.
 */
class NeteaseExtras(
    private val client: NeteaseWebClient,
) {
    // ---- 每日推荐 ----

    /** 每日推荐歌曲 (`/v3/discovery/recommend/songs`). New accounts with no
     *  listening history get `"data": null` -> empty list. */
    suspend fun dailyRecommendSongs(): List<Track> {
        val resp = client.weapi("/v3/discovery/recommend/songs")
        val data = resp.optJSONObject("data") ?: return emptyList()
        return NeteaseTrackJson.parseArray(data.optJSONArray("dailySongs"))
    }

    /** 不感兴趣： returns the replacement track NetEase picks
     *  (`/v2/discovery/recommend/dislike`, iOS dislikeRecommendedSong). */
    suspend fun dislikeRecommendedSong(id: Long): Track {
        val resp = client.weapi(
            "/v2/discovery/recommend/dislike",
            mapOf("resId" to id, "resType" to 4, "sceneType" to 1),
        )
        val track = resp.optJSONObject("data")?.let { NeteaseTrackJson.parse(it) }
        require(track != null && track.title.isNotBlank()) {
            "Recommendation replacement is incomplete"
        }
        return track
    }

    // ---- 喜欢 ----

    /** Like/unlike a song (`/radio/like`, iOS likeTrack). */
    suspend fun likeTrack(id: Long, like: Boolean) {
        client.weapi(
            "/radio/like?alg=itembased&trackId=$id&time=3",
            mapOf("trackId" to id, "like" to like),
        )
    }

    /** All liked track ids for [uid] (`/song/like/get`). */
    suspend fun likedTrackIds(uid: Long): List<Long> {
        val resp = client.weapi("/song/like/get", mapOf("uid" to uid))
        val ids = resp.optJSONArray("ids") ?: return emptyList()
        return buildList {
            for (i in 0 until ids.length()) add(ids.optLong(i))
        }.filter { it > 0L }
    }

    // ---- 听歌排行 / 播放记录 ----

    /**
     * Play records (`/v1/play/record`): week=true -> 本周排行 (type 1),
     * week=false -> 全部排行 (type 0). This is the platform-synced source
     * for the 网易云 row of the listening report; NetEase exposes no
     * month/year split, so those periods stay local-only (iOS rule).
     */
    suspend fun playRecords(uid: Long, week: Boolean): List<NeteasePlayRecord> {
        val resp = client.weapi(
            "/v1/play/record",
            mapOf("uid" to uid, "type" to if (week) 1 else 0),
        )
        val rows = resp.optJSONArray(if (week) "weekData" else "allData")
            ?: return emptyList()
        return buildList {
            for (i in 0 until rows.length()) {
                val row = rows.optJSONObject(i) ?: continue
                val song = row.optJSONObject("song")
                    ?.let { NeteaseTrackJson.parse(it) } ?: continue
                add(
                    NeteasePlayRecord(
                        track = song,
                        playCount = row.optInt("playCount"),
                        score = row.optInt("score"),
                    ),
                )
            }
        }
    }

    // ---- 精选分类 / 排行榜 / 云盘 ----

    /**
     * Category playlists (`/playlist/list`, iOS topPlaylists). Feeds the
     * 精选 categories （全部/官方/华语/流行/… and the 汽水场景 netease shelf
     * (scene.neteaseCategory). [category] is the iOS category name verbatim.
     */
    suspend fun topPlaylists(
        category: String,
        order: String = "hot",
        limit: Int = 50,
        offset: Int = 0,
    ): NeteasePlaylistPage {
        val resp = client.weapi(
            "/playlist/list",
            mapOf(
                "cat" to category,
                "order" to order,
                "limit" to limit,
                "offset" to offset,
                "total" to true,
            ),
        )
        val playlists = parsePlaylists(resp.optJSONArray("playlists"))
        return NeteasePlaylistPage(
            playlists = playlists,
            total = resp.optInt("total", playlists.size),
            more = resp.optBoolean("more", false),
        )
    }

    /** 精品歌单 (`/playlist/highquality/list`, iOS highQualityPlaylists).
     *  Page with [before] = previous page's [NeteasePlaylistPage.lasttime]. */
    suspend fun highQualityPlaylists(
        category: String = "全部",
        limit: Int = 50,
        before: Long = 0L,
    ): NeteasePlaylistPage {
        val resp = client.weapi(
            "/playlist/highquality/list",
            mapOf(
                "cat" to category,
                "limit" to limit,
                "lasttime" to before,
                "total" to true,
            ),
        )
        val playlists = parsePlaylists(resp.optJSONArray("playlists"))
        return NeteasePlaylistPage(
            playlists = playlists,
            total = resp.optInt("total", playlists.size),
            more = resp.optBoolean("more", false),
            lasttime = resp.optLong("lasttime"),
        )
    }

    /** 排行榜 list (eapi `/toplist`, iOS toplists). Each entry's id is a
     *  real playlist id, so detail opens through the normal playlist path. */
    suspend fun toplists(): List<NeteaseToplist> {
        val resp = client.eapi("/toplist")
        val list = resp.optJSONArray("list") ?: return emptyList()
        return buildList {
            for (i in 0 until list.length()) {
                val obj = list.optJSONObject(i) ?: continue
                val id = obj.optLong("id")
                if (id <= 0L) continue
                val preview = buildList {
                    val tracks = obj.optJSONArray("tracks")
                    if (tracks != null) {
                        for (j in 0 until tracks.length()) {
                            val row = tracks.optJSONObject(j) ?: continue
                            add(row.optString("first") to row.optString("second"))
                        }
                    }
                }
                add(
                    NeteaseToplist(
                        id = id,
                        name = obj.optString("name"),
                        coverUrl = obj.optString("coverImgUrl")
                            .takeIf { it.isNotBlank() },
                        updateFrequency = obj.optString("updateFrequency")
                            .takeIf { it.isNotBlank() },
                        preview = preview,
                        playCount = obj.optDouble("playCount").toLong(),
                    ),
                )
            }
        }
    }

    /**
     * 音乐云盘 (`/v1/cloud/get`, iOS cloudSongs). Tracks come from each
     * row's simpleSong (falling back to songName/artist/privateCloud,
     * mirroring iOS CloudSongItem); size/maxSize may be numeric strings.
     */
    suspend fun cloudSongs(limit: Int = 1000, offset: Int = 0): NeteaseCloudPage {
        val resp = client.weapi(
            "/v1/cloud/get",
            mapOf("limit" to limit, "offset" to offset),
        )
        val rows = resp.optJSONArray("data")
        val tracks = buildList {
            if (rows != null) {
                for (i in 0 until rows.length()) {
                    val row = rows.optJSONObject(i) ?: continue
                    val simple = row.optJSONObject("simpleSong")
                        ?.let { NeteaseTrackJson.parse(it) }
                    if (simple != null) {
                        add(simple)
                        continue
                    }
                    val nested = row.optJSONObject("privateCloud")
                    val songId = row.optLong("songId")
                        .takeIf { it > 0L } ?: nested?.optLong("songId") ?: 0L
                    if (songId <= 0L) continue
                    add(
                        Track(
                            id = songId.toString(),
                            platform = MusicPlatform.NETEASE,
                            title = row.optString("songName")
                                .ifBlank { nested?.optString("song").orEmpty() },
                            artists = row.optString("artist")
                                .ifBlank { nested?.optString("artist").orEmpty() },
                        ),
                    )
                }
            }
        }
        fun longField(key: String): Long? = when {
            resp.has(key) && !resp.isNull(key) ->
                resp.optLong(key).takeIf { it > 0L }
                    ?: resp.optString(key).toLongOrNull()
            else -> null
        }
        return NeteaseCloudPage(
            tracks = tracks,
            sizeBytes = longField("size"),
            maxSizeBytes = longField("maxSize"),
            hasMore = resp.optBoolean("hasMore", false),
        )
    }

    /** Tolerant PlaylistSummary decoding (iOS Models.swift): cover from
     *  picUrl or coverImgUrl, playCount from playCount or playcount. */
    private fun parsePlaylists(array: JSONArray?): List<Playlist> {
        if (array == null) return emptyList()
        return buildList {
            for (i in 0 until array.length()) {
                val obj = array.optJSONObject(i) ?: continue
                val id = obj.optLong("id")
                if (id <= 0L) continue
                add(
                    Playlist(
                        id = id.toString(),
                        platform = MusicPlatform.NETEASE,
                        name = obj.optString("name"),
                        coverUrl = obj.optString("picUrl")
                            .takeIf { it.isNotBlank() }
                            ?: obj.optString("coverImgUrl")
                                .takeIf { it.isNotBlank() },
                        trackCount = obj.optLong("trackCount"),
                        playCount = when {
                            obj.has("playCount") ->
                                obj.optDouble("playCount").toLong()
                            else -> obj.optDouble("playcount").toLong()
                        },
                        description = obj.optString("copywriter")
                            .takeIf { it.isNotBlank() },
                    ),
                )
            }
        }
    }

    // ---- 评论 ----

    /**
     * Song comments, read-only (`/v1/resource/comments/R_SO_4_<id>`).
     * The first page carries [SongCommentsPage.hotComments] alongside the
     * chronological list, as served.
     *
     * No comment-posting endpoint exists on any platform: iOS
     * SongComment.swift is explicitly "read-only; posting/liking is a
     * later stage", and QQMusicClient / SodaMusicClient only fetch
     * comments. Do not add a posting UI or invent a write shape here
     * until iOS verifies one on device.
     */
    suspend fun songComments(
        id: Long,
        limit: Int = 20,
        offset: Int = 0,
    ): SongCommentsPage {
        val resp = client.weapi(
            "/v1/resource/comments/R_SO_4_$id",
            mapOf(
                "rid" to "R_SO_4_$id",
                "offset" to offset,
                "limit" to limit,
                "beforeTime" to 0,
            ),
        )
        val comments = parseComments(resp.optJSONArray("comments"))
        return SongCommentsPage(
            hotComments = parseComments(resp.optJSONArray("hotComments")),
            comments = comments,
            total = resp.optInt("total", comments.size),
            more = resp.optBoolean("more", false),
        )
    }

    private fun parseComments(array: JSONArray?): List<SongComment> {
        if (array == null) return emptyList()
        return buildList {
            for (i in 0 until array.length()) {
                val obj = array.optJSONObject(i) ?: continue
                val user = obj.optJSONObject("user")
                val replied = obj.optJSONArray("beReplied")
                add(
                    SongComment(
                        commentId = obj.optLong("commentId"),
                        userId = user?.optLong("userId") ?: 0L,
                        nickname = user?.optString("nickname").orEmpty(),
                        avatarUrl = user?.optString("avatarUrl")
                            ?.takeIf { it.isNotBlank() },
                        content = obj.optString("content"),
                        timeMs = obj.optLong("time"),
                        likedCount = obj.optInt("likedCount"),
                        repliedTo = buildList {
                            if (replied != null) {
                                for (j in 0 until replied.length()) {
                                    val item = replied.optJSONObject(j) ?: continue
                                    add(
                                        SongComment.Replied(
                                            nickname = item.optJSONObject("user")
                                                ?.optString("nickname").orEmpty(),
                                            content = item.optString("content"),
                                        ),
                                    )
                                }
                            }
                        },
                        platform = MusicPlatform.NETEASE,
                    ),
                )
            }
        }
    }

    // ---- 播放上报 (weblog scrobble) ----

    /**
     * `startplay` weblog — writes the song into 最近播放. NetEase needs this
     * *and* the `play` weblog; sending only `play` bumps the listening
     * ranking but never writes 最近播放 (iOS #33). Fire-and-forget: failures
     * are swallowed, matching iOS scrobbleStart. [sourceId] is the playlist /
     * album / radio id the track was played from (0 when unknown).
     */
    suspend fun scrobbleStart(trackId: Long, sourceId: Long = 0L) {
        sendWeblog(
            JSONArray().put(
                JSONObject()
                    .put("action", "startplay")
                    .put(
                        "json",
                        JSONObject()
                            .put("id", trackId)
                            .put("type", "song")
                            .put("mainsite", "1")
                            .put("mainsiteWeb", "1")
                            .put("content", "id=$sourceId"),
                    ),
            ),
        )
    }

    /** `play` weblog — increments listening-ranking play count and time.
     *  [seconds] is the actually-listened seconds. Fire-and-forget. */
    suspend fun scrobbleFinish(trackId: Long, sourceId: Long = 0L, seconds: Int) {
        sendWeblog(
            JSONArray().put(
                JSONObject()
                    .put("action", "play")
                    .put(
                        "json",
                        JSONObject()
                            .put("download", 0)
                            .put("end", "playend")
                            .put("id", trackId)
                            .put("sourceId", sourceId.toString())
                            .put("time", seconds)
                            .put("type", "song")
                            .put("wifi", 0)
                            .put("source", "list")
                            .put("mainsite", "1")
                            .put("mainsiteWeb", "1")
                            .put("content", "id=$sourceId"),
                    ),
            ),
        )
    }

    /** Routed via eapi with the desktop-client cookie (`os=osx`) to match
     *  the reference scrobble implementation (iOS sendWeblog). */
    private suspend fun sendWeblog(log: JSONArray) {
        runCatching {
            client.eapi(
                "/feedback/weblog",
                mapOf("logs" to log.toString()),
                cookieOverrides = mapOf("os" to "osx"),
            )
        }
    }
}

/** One page of category / high-quality playlists (iOS TopPlaylistResponse
 *  + HighQualityResponse merged; [lasttime] only set by the latter). */
data class NeteasePlaylistPage(
    val playlists: List<Playlist>,
    val total: Int,
    val more: Boolean,
    val lasttime: Long = 0L,
)

/** One 排行榜 entry (iOS ToplistItem); [preview] is (first, second) rows. */
data class NeteaseToplist(
    val id: Long,
    val name: String,
    val coverUrl: String? = null,
    val updateFrequency: String? = null,
    val preview: List<Pair<String, String>> = emptyList(),
    val playCount: Long = 0L,
) {
    fun toPlaylist(): Playlist = Playlist(
        id = id.toString(),
        platform = MusicPlatform.NETEASE,
        name = name,
        coverUrl = coverUrl,
        playCount = playCount,
    )
}

/** 音乐云盘 page (iOS CloudResponse); sizes in bytes when served. */
data class NeteaseCloudPage(
    val tracks: List<Track>,
    val sizeBytes: Long? = null,
    val maxSizeBytes: Long? = null,
    val hasMore: Boolean = false,
)

data class NeteasePlayRecord(
    val track: Track,
    val playCount: Int,
    val score: Int,
)

/** One song comment (read-only). [platform] tags the origin for the
 *  aggregated comment column; QQ/汽水 adapters map onto this same shape. */
data class SongComment(
    val commentId: Long,
    val userId: Long = 0L,
    val nickname: String,
    val avatarUrl: String? = null,
    val content: String,
    /** Milliseconds since the epoch, as served. */
    val timeMs: Long,
    val likedCount: Int = 0,
    val repliedTo: List<Replied> = emptyList(),
    val platform: MusicPlatform = MusicPlatform.NETEASE,
) {
    data class Replied(val nickname: String, val content: String)

    val id: String get() = "${platform.name}-$commentId"
    val sourceDisplayName: String get() = platform.displayName
}

data class SongCommentsPage(
    val hotComments: List<SongComment>,
    val comments: List<SongComment>,
    val total: Int,
    val more: Boolean,
)

/** Aggregated-comment ordering (iOS CommentSortMode): 热门 = most liked
 *  first, 最新 = newest first. Ties break deterministically. */
enum class CommentSortMode {
    HOT, LATEST,
    ;

    companion object {
        fun sorted(comments: List<SongComment>, by: CommentSortMode): List<SongComment> =
            when (by) {
                HOT -> comments.sortedWith(
                    compareByDescending<SongComment> { it.likedCount }
                        .thenByDescending { it.timeMs },
                )
                LATEST -> comments.sortedWith(
                    compareByDescending<SongComment> { it.timeMs }
                        .thenByDescending { it.likedCount },
                )
            }

        /** Merge pages from several platforms, dropping duplicates
         *  (same platform + id, e.g. NetEase hot ∩ latest). */
        fun merged(
            existing: List<SongComment>,
            adding: List<SongComment>,
        ): List<SongComment> {
            val seen = existing.map { it.id }.toMutableSet()
            return existing + adding.filter { seen.add(it.id) }
        }
    }
}
