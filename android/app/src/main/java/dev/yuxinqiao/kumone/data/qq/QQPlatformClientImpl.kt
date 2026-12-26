package dev.yuxinqiao.kumone.data.qq

import android.content.Context
import dev.yuxinqiao.kumone.data.AccountSlot
import dev.yuxinqiao.kumone.data.LyricLine
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.PlatformClient
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.Track
import kotlinx.coroutines.flow.Flow

/**
 * QQ音乐 platform client (real implementation replacing the Beta1
 * skeleton `QQMusicClient` in data/PlatformClients.kt — coordinator
 * swaps the factory entry to this class).
 *
 * Implements the shared [PlatformClient] contract (search /
 * resolvePlayableUrl / lyrics, original platform, never a preview)
 * and exposes the full QQ surface for UI wiring: QR login (QQ +
 * WeChat), categorized search, playlists/toplists/albums/artists,
 * user playlists, comments, membership, play reporting, roaming.
 *
 * Track ids are QQ song mids; playlist ids are dissids, with
 * "album:<mid>" / "top:<id>" prefixes routed in [playlistDetail]
 * (same convention as iOS).
 */
class QQPlatformClientImpl(context: Context) : PlatformClient {

    override val platform: MusicPlatform = MusicPlatform.QQ

    val store: QQSessionStore = QQSessionStore(context)
    val api: QQMusicApi = QQMusicApi(store)
    val reporter: QQPlayReporter = QQPlayReporter(store, api)
    val qrLogin: QQQRLogin = QQQRLogin(store, profileFetcher = { api.accountProfile() })

    /** Requested quality tier; the vkey ladder downgrades from here. */
    var preferredQuality: QQQuality = QQQuality.ATMOS

    // ---- PlatformClient contract ----

    override suspend fun search(keyword: String): List<Track> =
        api.searchSongs(keyword).tracks

    /**
     * Full-track URL via sequential vkey downgrade
     * （臻品全景声→臻品→SQ→HQ→标准→默认）. Throws
     * [QQException.NoPlayableUrl] when every rung fails so the caller
     * walks the 查看音源 order; never returns a preview fragment.
     */
    override suspend fun resolvePlayableUrl(track: Track): String =
        api.playbackUrl(track, preferredQuality).url

    /** Original-platform lyrics only (Beta36 rule, no cross-platform). */
    override suspend fun lyrics(track: Track): List<LyricLine> = api.lyrics(track)

    // ---- Login / accounts ----

    /** QR login state flow: QrReady → Waiting/Scanned → Success/Expired/Failed. */
    fun loginFlow(channel: QQQRLogin.Channel = QQQRLogin.Channel.QQ): Flow<QQQRLogin.State> =
        qrLogin.loginFlow(channel)

    /** All saved QQ slots (many accounts at once; login never evicts). */
    fun accountSlots(): List<AccountSlot> = store.accountSlots()

    fun activeAccount(): AccountSlot? =
        store.activeSlot()?.toAccountSlot(active = true)

    fun isLoggedIn(): Boolean = store.activeCookie() != null

    /** Switch the active account; other slots stay signed in. */
    fun switchAccount(id: String): Boolean = store.setActive(id)

    /** Local-only delete of one slot (no server logout, iOS rule). */
    fun removeAccount(id: String) = store.removeSlot(id)

    /** Long-press edit: local-only custom nickname/avatar (null clears). */
    fun setCustomProfile(id: String, customNickname: String?, customAvatarUri: String?) =
        store.setCustomProfile(id, customNickname, customAvatarUri)

    /** Refresh nickname/avatar/membership of the active account. */
    suspend fun refreshProfile(): QQAccountProfile = api.accountProfile()

    /** Cached membership badge of the active account, if known. */
    fun membership(): QQMembershipInfo? = store.activeSlot()?.membership

    // ---- Search / browse ----

    suspend fun searchCategory(
        keyword: String,
        category: QQSearchCategory,
    ): QQSearchResult = api.searchCategory(keyword, category)

    suspend fun searchPlaylists(keyword: String, page: Int = 0): List<Playlist> =
        api.searchPlaylists(keyword, page)

    /** Playlist / album ("album:<mid>") / toplist ("top:<id>") detail. */
    suspend fun playlistDetail(id: String): QQPlaylistDetail = api.playlistDetail(id)

    suspend fun toplists(): List<QQToplist> = api.toplists()

    suspend fun albumDetail(mid: String): QQPlaylistDetail = api.albumDetail(mid)

    suspend fun artistTracks(artist: QQArtist): List<Track> = api.artistTracks(artist)

    /** Signed-in account's created/collected playlists （含「我喜欢」）. */
    suspend fun userPlaylists(): QQUserPlaylists = api.userPlaylists()

    suspend fun comments(track: Track, page: Int = 0, pageSize: Int = 20): QQCommentsResult =
        api.comments(track, page, pageSize)

    suspend fun recentPlays(): List<QQPlayReporterRecent> =
        api.recentPlays().map { QQPlayReporterRecent(it.track, it.plays, it.playedAtMs) }

    /** Playback with the rung that succeeded (for 音质 display/logging). */
    suspend fun resolvePlayable(track: Track): QQVkeyResolution =
        api.playbackUrl(track, preferredQuality)

    // ---- Play reporting (未真机验证， outbox-backed) ----

    suspend fun reportPlayStart(track: Track) = reporter.reportPlayStart(track)

    suspend fun reportPlayFinish(track: Track, seconds: Int) =
        reporter.reportPlayFinish(track, seconds)

    // ---- Roaming ----
    // iOS has no QQ roaming feed (漫游 is 网易云/汽水； QQ scenes are
    // keyword playlist shelves). This Android-side feed reuses those
    // shapes so the roaming page's QQ tab has real tracks; 未真机验证.

    suspend fun roamingTracks(
        mode: QQRoamingMode = QQRoamingMode.RECOMMENDED,
        sceneKeyword: String? = null,
        limit: Int = 50,
    ): List<Track> = when (mode) {
        QQRoamingMode.RECENT -> {
            if (!isLoggedIn()) throw QQException.NotLoggedIn()
            api.recentPlays().map { it.track }.shuffled().take(limit)
        }
        QQRoamingMode.SCENE -> sceneTracks(sceneKeyword ?: "热门", limit)
        QQRoamingMode.RECOMMENDED -> {
            // Prefer the account's own taste when signed in, else hot shelves.
            val recent = if (isLoggedIn()) {
                tryOrNull { api.recentPlays().map { it.track } } ?: emptyList()
            } else {
                emptyList()
            }
            if (recent.isNotEmpty()) {
                recent.shuffled().take(limit)
            } else {
                sceneTracks(sceneKeyword ?: "热门", limit)
            }
        }
    }

    /** Scene shelf: keyword playlists' tracks merged + shuffled (iOS scenes). */
    private suspend fun sceneTracks(keyword: String, limit: Int): List<Track> {
        val playlists = api.searchPlaylists(keyword, pageSize = 10)
        val tracks = mutableListOf<Track>()
        val seen = mutableSetOf<String>()
        for (playlist in playlists.shuffled().take(3)) {
            val detail = tryOrNull { api.playlistDetail(playlist.id) }
                ?: continue
            for (track in detail.tracks) {
                if (seen.add(track.id)) tracks.add(track)
            }
            if (tracks.size >= limit) break
        }
        if (tracks.isEmpty()) throw QQException.BadResponse("QQ漫游暂无可用歌曲")
        return tracks.shuffled().take(limit)
    }

    // ---- Favorite write ----
    // iOS QQMusicClient has NO add/remove-to-playlist write endpoint
    // (收藏 is local cross-platform state there), so there is no
    // verified protocol shape to port. These throw instead of faking
    // success; wire them once a shape is verified on device.

    suspend fun addToPlaylist(playlistId: String, track: Track): Nothing =
        throw QQException.Unsupported(
            "QQ收藏写入未接通：iOS 版无此接口形状，待真机验证协议后再实现",
        )

    suspend fun removeFromPlaylist(playlistId: String, track: Track): Nothing =
        throw QQException.Unsupported(
            "QQ取消收藏写入未接通：iOS 版无此接口形状，待真机验证协议后再实现",
        )
}

/** Recent-play row for UI/report use (track + synced count + time). */
data class QQPlayReporterRecent(
    val track: Track,
    val plays: Int,
    val playedAtMs: Long?,
)
