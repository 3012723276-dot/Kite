package dev.yuxinqiao.kumone.data

import android.content.Context
import dev.yuxinqiao.kumone.core.FfiPlaylistSummary
import dev.yuxinqiao.kumone.data.netease.NeteaseExtras
import dev.yuxinqiao.kumone.data.netease.NeteaseTrackJson
import dev.yuxinqiao.kumone.data.netease.NeteaseWebClient
import dev.yuxinqiao.kumone.data.qq.QQPlatformClientImpl
import dev.yuxinqiao.kumone.data.soda.SodaPlatformClientImpl
import kotlinx.coroutines.CancellationException
import org.json.JSONObject

/**
 * 「我喜欢的音乐」aggregation (iOS LikedSongsView): each platform tab is
 * that platform's own liked playlist pulled from the server — 网易云
 * 「<昵称>喜欢的音乐」(specialType 5 on iOS; the Rust FFI summary does
 * not carry specialType, so it is matched by title, then the first
 * created list, mirroring iOS `likedSongsPlaylist`'s fallback), QQ音乐
 * 「我喜欢」, 汽水音乐「我喜欢」. The page must never render the
 * device-local favorites list alone as if it were the platform list:
 * a freshly signed-in account has no local hearts yet, which is
 * exactly the Beta2 "我喜欢的音乐什么都没有" report.
 *
 * Local hearts still merge in (platform order first, local-only tracks
 * of the same platform appended) so a song hearted inside Pinely but
 * not yet synced to the platform does not vanish from the page.
 *
 * [LikedLoadState] keeps the empty states honest: signed-out /
 * liked-playlist-not-found / load-failed / genuinely-empty are four
 * different screens, never one blanket "还没有喜欢的音乐".
 */
enum class LikedLoadState { OK, SIGNED_OUT, NOT_FOUND, FAILED }

data class LikedPlaylistResult(
    val platform: MusicPlatform,
    /** The platform liked playlist (cover / counts for the header). */
    val playlist: Playlist? = null,
    /** Server tracks of the liked playlist, platform order. */
    val tracks: List<Track> = emptyList(),
    val state: LikedLoadState = LikedLoadState.OK,
    val errorMessage: String? = null,
) {
    val signedIn: Boolean get() = state != LikedLoadState.SIGNED_OUT
}

object LikedPlaylists {

    /**
     * Default tab: 设置 → 常用音乐软件 first (display only, iOS rule).
     * When the common platform is not signed in but another one is,
     * land on the first signed-in platform instead of an empty
     * signed-out tab — the common platform still wins whenever it is
     * signed in.
     */
    fun initialPlatform(
        common: MusicPlatform,
        signedIn: Set<MusicPlatform>,
    ): MusicPlatform {
        if (common in signedIn || signedIn.isEmpty()) return common
        return MusicPlatform.entries.firstOrNull { it in signedIn } ?: common
    }

    /** Cheap synchronous sign-in probe per platform (cookie presence). */
    fun signedInPlatforms(
        context: Context,
        clients: Map<MusicPlatform, PlatformClient>,
    ): Set<MusicPlatform> {
        val signedIn = mutableSetOf<MusicPlatform>()
        if (runCatching { NeteaseRepository(context).isLoggedIn() }
                .getOrDefault(false)
        ) {
            signedIn.add(MusicPlatform.NETEASE)
        }
        if ((clients[MusicPlatform.QQ] as? QQPlatformClientImpl)
                ?.isLoggedIn() == true
        ) {
            signedIn.add(MusicPlatform.QQ)
        }
        if ((clients[MusicPlatform.SODA] as? SodaPlatformClientImpl)
                ?.isLoggedIn() == true
        ) {
            signedIn.add(MusicPlatform.SODA)
        }
        return signedIn
    }

    /**
     * Platform tracks first (server order), then local-only favorites
     * of the same platform; de-duplicated by track key. A local copy
     * of a platform track never replaces the fresher server row.
     */
    fun merge(platformTracks: List<Track>, localTracks: List<Track>): List<Track> {
        val seen = HashSet<String>()
        return (platformTracks + localTracks).filter { seen.add(it.key) }
    }

    /** 网易云 liked summary: title match, else first created, else first. */
    fun neteaseLikedSummary(
        summaries: List<FfiPlaylistSummary>,
    ): FfiPlaylistSummary? =
        summaries.firstOrNull {
            it.name.contains("喜欢的音乐") || it.name.contains("我喜欢")
        } ?: summaries.firstOrNull { !it.subscribed }
            ?: summaries.firstOrNull()

    suspend fun load(
        context: Context,
        platform: MusicPlatform,
        clients: Map<MusicPlatform, PlatformClient>,
    ): LikedPlaylistResult = try {
        when (platform) {
            MusicPlatform.NETEASE -> loadNetease(context)
            MusicPlatform.QQ -> loadQq(clients)
            MusicPlatform.SODA -> loadSoda(clients)
        }
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        RunLog.warn("liked", "${platform.displayName}我喜欢加载失败", error)
        LikedPlaylistResult(
            platform = platform,
            state = LikedLoadState.FAILED,
            errorMessage = userFacingMessage(
                error,
                "${platform.displayName}我喜欢的音乐加载失败，请稍后重试",
            ),
        )
    }

    private suspend fun loadNetease(context: Context): LikedPlaylistResult {
        val repository = NeteaseRepository(context)
        if (!repository.isLoggedIn()) {
            return LikedPlaylistResult(
                MusicPlatform.NETEASE,
                state = LikedLoadState.SIGNED_OUT,
            )
        }
        val uid = repository.account()?.userId
        if (uid == null || uid <= 0L) {
            return LikedPlaylistResult(
                MusicPlatform.NETEASE,
                state = LikedLoadState.SIGNED_OUT,
            )
        }
        val summaries = repository.userPlaylists(uid, limit = 1000)
        val liked = neteaseLikedSummary(summaries)
            ?: return LikedPlaylistResult(
                MusicPlatform.NETEASE,
                state = LikedLoadState.NOT_FOUND,
            )
        // Web detail first: it carries fee (VIP标) + privileges and the
        // full track list (iOS /v6/playlist/detail n=100000). The Rust
        // FFI detail is the proven fallback when the web shape fails.
        val web = try {
            neteaseWebDetail(context, liked.id)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            RunLog.warn("liked", "网易云我喜欢 web 详情失败，回落 FFI", error)
            null
        }
        if (web != null && (web.tracks.isNotEmpty() || liked.trackCount == 0L)) {
            return web
        }
        val detail = repository.playlistDetail(liked.id)
        return LikedPlaylistResult(
            platform = MusicPlatform.NETEASE,
            playlist = detail.summary.toPlaylist().let { summary ->
                summary.copy(
                    coverUrl = summary.coverUrl ?: liked.coverImgUrl,
                    trackCount = maxOf(summary.trackCount, liked.trackCount),
                    playCount = maxOf(summary.playCount, liked.playCount),
                )
            },
            tracks = detail.tracks.map { it.toTrack() },
        )
    }

    private suspend fun neteaseWebDetail(
        context: Context,
        playlistId: Long,
    ): LikedPlaylistResult {
        val response = NeteaseWebClient(context).weapi(
            "/v6/playlist/detail",
            mapOf("id" to playlistId, "n" to 100_000, "s" to 8),
        )
        val playlist = response.optJSONObject("playlist")
            ?: error("网易云未返回歌单详情，请重试")
        val privileges = HashMap<Long, JSONObject>()
        response.optJSONArray("privileges")?.let { array ->
            for (i in 0 until array.length()) {
                val item = array.optJSONObject(i) ?: continue
                privileges[item.optLong("id")] = item
            }
        }
        val tracks = NeteaseTrackJson.parseArray(playlist.optJSONArray("tracks"))
            .map { track ->
                val privilege = privileges[track.id.toLongOrNull() ?: -1L]
                val pl = privilege?.optInt("pl", -1) ?: -1
                if (privilege != null && pl == 0 && !track.grey) {
                    track.copy(grey = true)
                } else {
                    track
                }
            }
        return LikedPlaylistResult(
            platform = MusicPlatform.NETEASE,
            playlist = Playlist(
                id = playlist.optLong("id", playlistId).toString(),
                platform = MusicPlatform.NETEASE,
                name = playlist.optString("name"),
                coverUrl = playlist.optString("coverImgUrl")
                    .takeIf { it.isNotBlank() },
                trackCount = playlist.optLong("trackCount"),
                playCount = playlist.optLong("playCount"),
                description = playlist.optString("description")
                    .takeIf { it.isNotBlank() },
            ),
            tracks = tracks,
        )
    }

    private suspend fun loadQq(
        clients: Map<MusicPlatform, PlatformClient>,
    ): LikedPlaylistResult {
        val qq = clients[MusicPlatform.QQ] as? QQPlatformClientImpl
            ?: return LikedPlaylistResult(
                MusicPlatform.QQ,
                state = LikedLoadState.FAILED,
                errorMessage = "QQ音乐暂未接通",
            )
        if (!qq.isLoggedIn()) {
            return LikedPlaylistResult(
                MusicPlatform.QQ,
                state = LikedLoadState.SIGNED_OUT,
            )
        }
        val playlists = qq.userPlaylists()
        val liked = playlists.liked
            ?: (playlists.created + playlists.subscribed).firstOrNull {
                it.name.contains("喜欢的音乐")
            }
            ?: return LikedPlaylistResult(
                MusicPlatform.QQ,
                state = LikedLoadState.NOT_FOUND,
            )
        val detail = qq.playlistDetail(liked.id)
        return LikedPlaylistResult(
            platform = MusicPlatform.QQ,
            playlist = detail.playlist.copy(
                name = detail.playlist.name.ifBlank { liked.name },
                coverUrl = detail.playlist.coverUrl ?: liked.coverUrl,
                trackCount = maxOf(
                    detail.playlist.trackCount,
                    liked.trackCount,
                    detail.tracks.size.toLong(),
                ),
                playCount = maxOf(detail.playlist.playCount, liked.playCount),
            ),
            tracks = detail.tracks,
        )
    }

    private suspend fun loadSoda(
        clients: Map<MusicPlatform, PlatformClient>,
    ): LikedPlaylistResult {
        val soda = clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
            ?: return LikedPlaylistResult(
                MusicPlatform.SODA,
                state = LikedLoadState.FAILED,
                errorMessage = "汽水音乐暂未接通",
            )
        if (!soda.isLoggedIn()) {
            return LikedPlaylistResult(
                MusicPlatform.SODA,
                state = LikedLoadState.SIGNED_OUT,
            )
        }
        val playlists = soda.userPlaylists()
        val liked = soda.likedPlaylist(playlists)
            ?: playlists.firstOrNull { it.name.contains("喜欢") }
            ?: return LikedPlaylistResult(
                MusicPlatform.SODA,
                state = LikedLoadState.NOT_FOUND,
            )
        // Soda detail throws on an empty track list; a liked playlist
        // the server itself reports as empty is genuinely empty, not
        // a load failure.
        val detail = try {
            soda.playlistDetail(liked)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (liked.trackCount == 0L) {
                return LikedPlaylistResult(
                    platform = MusicPlatform.SODA,
                    playlist = liked,
                    tracks = emptyList(),
                )
            }
            throw error
        }
        return LikedPlaylistResult(
            platform = MusicPlatform.SODA,
            playlist = detail.first.copy(
                name = detail.first.name.ifBlank { liked.name },
                coverUrl = detail.first.coverUrl ?: liked.coverUrl,
                trackCount = maxOf(
                    detail.first.trackCount,
                    liked.trackCount,
                    detail.second.size.toLong(),
                ),
                playCount = maxOf(detail.first.playCount, liked.playCount),
            ),
            tracks = detail.second,
        )
    }

    /**
     * 心动模式 (iOS intelligenceList): queue generated from a seed song
     * in the liked playlist. Returns empty when unavailable; the UI
     * says so instead of faking a shuffle.
     */
    suspend fun heartbeat(
        context: Context,
        playlistId: String,
        seed: Track,
    ): List<Track> {
        val songId = seed.id.toLongOrNull() ?: return emptyList()
        val listId = playlistId.toLongOrNull() ?: return emptyList()
        val response = NeteaseWebClient(context).weapi(
            "/playmode/intelligence/list",
            mapOf(
                "songId" to songId,
                "type" to "fromPlayOne",
                "playlistId" to listId,
                "startMusicId" to songId,
                "count" to 1,
            ),
        )
        val data = response.optJSONArray("data") ?: return emptyList()
        return buildList {
            for (i in 0 until data.length()) {
                val info = data.optJSONObject(i)?.optJSONObject("songInfo")
                    ?: continue
                NeteaseTrackJson.parse(info)?.let(::add)
            }
        }
    }

    /** 网易云 unlike sync for a heart tap on the liked page. */
    suspend fun neteaseUnlike(context: Context, track: Track) {
        val id = track.id.toLongOrNull() ?: return
        NeteaseExtras(NeteaseWebClient(context)).likeTrack(id, like = false)
    }
}
