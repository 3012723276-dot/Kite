package dev.yuxinqiao.kumone.data

import android.content.Context
import dev.yuxinqiao.kumone.data.qq.QQPlatformClientImpl
import dev.yuxinqiao.kumone.data.soda.SodaPlatformClientImpl
import kotlinx.coroutines.CancellationException

/**
 * 「我的歌单」platform aggregation (iOS LocalPlaylistsView): each
 * platform's own playlists synced read-only — 网易云 / QQ音乐 split
 * into 创建的歌单 vs 收藏的歌单， 汽水音乐 as one undivided list
 * (iOS shows no kind label for soda). Local aggregate playlists stay
 * a separate section owned by the page; nothing here writes to a
 * platform or deletes anything.
 *
 * [MyPlaylistsLoadState] keeps the section states honest: signed-out
 * (show the iOS 登录后同步 hint) and load-failed (human-readable
 * error + 重试） are different rows, never one blanket empty state.
 * Loading is the page's concern (a null result), matching iOS where
 * qqPlaylists / sodaPlaylists start nil.
 */
enum class MyPlaylistsLoadState { OK, SIGNED_OUT, FAILED }

data class PlatformPlaylistsResult(
    val platform: MusicPlatform,
    /** 创建的歌单 (soda: every synced playlist, iOS has no split). */
    val created: List<Playlist> = emptyList(),
    /** 收藏的歌单 (always empty for soda). */
    val subscribed: List<Playlist> = emptyList(),
    val state: MyPlaylistsLoadState = MyPlaylistsLoadState.OK,
    val errorMessage: String? = null,
) {
    val isEmpty: Boolean get() = created.isEmpty() && subscribed.isEmpty()
}

object MyPlaylists {

    /**
     * Section order (iOS Beta33): 常用音乐软件 first, then the local
     * section (the page inserts it), then the remaining platforms in
     * 网易云 / QQ音乐 / 汽水音乐 order. Display only — it must never
     * influence playback-source order.
     */
    fun orderedPlatforms(common: MusicPlatform): List<MusicPlatform> =
        listOf(common) + MusicPlatform.entries.filter { it != common }

    /** Cheap synchronous sign-in probe, shared with 我喜欢的音乐. */
    fun signedInPlatforms(
        context: Context,
        clients: Map<MusicPlatform, PlatformClient>,
    ): Set<MusicPlatform> = LikedPlaylists.signedInPlatforms(context, clients)

    suspend fun load(
        context: Context,
        platform: MusicPlatform,
        clients: Map<MusicPlatform, PlatformClient>,
    ): PlatformPlaylistsResult = try {
        when (platform) {
            MusicPlatform.NETEASE -> loadNetease(context)
            MusicPlatform.QQ -> loadQq(clients)
            MusicPlatform.SODA -> loadSoda(clients)
        }
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        RunLog.warn("my-playlists", "${platform.displayName}歌单同步失败", error)
        PlatformPlaylistsResult(
            platform = platform,
            state = MyPlaylistsLoadState.FAILED,
            errorMessage = userFacingMessage(
                error,
                "${platform.displayName}歌单同步失败，请稍后重试",
            ),
        )
    }

    private suspend fun loadNetease(context: Context): PlatformPlaylistsResult {
        val repository = NeteaseRepository(context)
        if (!repository.isLoggedIn()) {
            return PlatformPlaylistsResult(
                MusicPlatform.NETEASE,
                state = MyPlaylistsLoadState.SIGNED_OUT,
            )
        }
        val uid = repository.account()?.userId
        if (uid == null || uid <= 0L) {
            return PlatformPlaylistsResult(
                MusicPlatform.NETEASE,
                state = MyPlaylistsLoadState.SIGNED_OUT,
            )
        }
        // The subscribed flag splits 创建 / 收藏 (iOS AccountStore).
        val summaries = repository.userPlaylists(uid, limit = 1000)
        val created = summaries.filter { !it.subscribed }
            .map { it.toPlaylist() }
        val subscribed = summaries.filter { it.subscribed }
            .map { it.toPlaylist() }
        return PlatformPlaylistsResult(
            platform = MusicPlatform.NETEASE,
            created = dedupe(created),
            subscribed = dedupe(subscribed, exclude = created),
        )
    }

    private suspend fun loadQq(
        clients: Map<MusicPlatform, PlatformClient>,
    ): PlatformPlaylistsResult {
        val qq = clients[MusicPlatform.QQ] as? QQPlatformClientImpl
            ?: return PlatformPlaylistsResult(
                MusicPlatform.QQ,
                state = MyPlaylistsLoadState.FAILED,
                errorMessage = "QQ音乐暂未接通",
            )
        if (!qq.isLoggedIn()) {
            return PlatformPlaylistsResult(
                MusicPlatform.QQ,
                state = MyPlaylistsLoadState.SIGNED_OUT,
            )
        }
        // Created / collected split already classified by the QQ
        // client (上一轮接的收藏接口）; reuse it read-only.
        val playlists = qq.userPlaylists()
        return PlatformPlaylistsResult(
            platform = MusicPlatform.QQ,
            created = dedupe(playlists.created),
            subscribed = dedupe(playlists.subscribed, exclude = playlists.created),
        )
    }

    private suspend fun loadSoda(
        clients: Map<MusicPlatform, PlatformClient>,
    ): PlatformPlaylistsResult {
        val soda = clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
            ?: return PlatformPlaylistsResult(
                MusicPlatform.SODA,
                state = MyPlaylistsLoadState.FAILED,
                errorMessage = "汽水音乐暂未接通",
            )
        if (!soda.isLoggedIn()) {
            return PlatformPlaylistsResult(
                MusicPlatform.SODA,
                state = MyPlaylistsLoadState.SIGNED_OUT,
            )
        }
        // iOS lists soda playlists undivided (kind = nil); a stale
        // session throws a Chinese re-login message, which surfaces
        // as FAILED, not as the signed-out hint.
        return PlatformPlaylistsResult(
            platform = MusicPlatform.SODA,
            created = dedupe(soda.userPlaylists()),
        )
    }

    /** One row per playlist id; created wins over subscribed. */
    private fun dedupe(
        playlists: List<Playlist>,
        exclude: List<Playlist> = emptyList(),
    ): List<Playlist> {
        val seen = exclude.mapTo(HashSet()) { it.id }
        return playlists.filter { it.id.isNotBlank() && seen.add(it.id) }
    }

    /**
     * Tracks of one synced playlist, for 导入到本地歌单 and for the
     * in-page detail fallback when the host did not inject its own
     * playlist-detail opener. Original platform only, read-only.
     */
    suspend fun loadTracks(
        context: Context,
        playlist: Playlist,
        clients: Map<MusicPlatform, PlatformClient>,
    ): List<Track> = when (playlist.platform) {
        MusicPlatform.NETEASE -> {
            val id = playlist.id.toLongOrNull()
                ?: error("网易云歌单打开失败，请稍后重试")
            NeteaseRepository(context).playlistDetail(id)
                .tracks.map { it.toTrack() }
        }
        MusicPlatform.QQ -> {
            val qq = clients[MusicPlatform.QQ] as? QQPlatformClientImpl
                ?: error("QQ音乐暂未接通")
            qq.playlistDetail(playlist.id).tracks
        }
        MusicPlatform.SODA -> {
            val soda = clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
                ?: error("汽水音乐暂未接通")
            // Soda detail throws on an empty track list; a playlist
            // the server itself reports as empty is genuinely empty.
            try {
                soda.playlistDetail(playlist).second
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                if (playlist.trackCount == 0L) emptyList() else throw error
            }
        }
    }
}
