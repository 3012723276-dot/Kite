package dev.yuxinqiao.kumone.data

import android.content.Context
import dev.yuxinqiao.kumone.core.FfiLyricLine
import dev.yuxinqiao.kumone.core.FfiPlaylistSummary
import dev.yuxinqiao.kumone.core.FfiSearchTrack

/**
 * Platform clients for Pinely Android Beta1, mirroring the iOS dispatch shape
 * (Sources/Kite/Core/Platforms/AggregatePlatformService.swift): search /
 * resolve playable URL / lyrics per platform, original platform first, never
 * a preview URL for grey / no-VIP tracks.
 *
 * Beta1 status:
 * - 网易云音乐: real, wraps [NeteaseRepository] (Rust UniFFI core), including
 *   its pyncmd / 酷我 / 酷狗 unblock fallback chain.
 * - QQ音乐 / 汽水音乐: skeletons only. Every call throws [NotConnectedException]
 *   so the UI surfaces 「Beta1 未接通」 instead of faking success. Account
 *   slots already persist via [LocalStore]; credentials will live in each
 *   client's own session store once login is ported.
 * - Plugin audio sources (lx protocol JS runtime): NOT ported in Beta1.
 *   设置 → 查看音源 rows for plugins keep local order/switch state only
 *   (see [AudioSources]); a PluginRuntime equivalent lands in a later Beta.
 */

// ---- FFI -> shared model mapping (field names per NeteaseRepository / KiteApp) ----

fun FfiSearchTrack.toTrack(): Track = Track(
    id = id.toString(),
    platform = MusicPlatform.NETEASE,
    title = name,
    artists = artistNames,
    album = albumName,
    coverUrl = albumPicUrl,
    durationMs = durationMs,
    subtitle = subtitle,
)

fun FfiPlaylistSummary.toPlaylist(): Playlist = Playlist(
    id = id.toString(),
    platform = MusicPlatform.NETEASE,
    name = name,
    coverUrl = coverImgUrl,
    trackCount = trackCount,
    playCount = playCount,
)

fun FfiLyricLine.toLyricLine(): LyricLine = LyricLine(
    timeMs = timeMs,
    text = text,
    translation = translation,
)

/**
 * 网易云音乐 client backed by the existing Rust-core repository.
 * Playback keeps the repository's full chain: NetEase song URL first
 * (level fallback), then pyncmd / 酷我 / 酷狗 unblock providers — the same
 * grey-track rule as iOS (never play the preview, walk the source order).
 */
class NeteasePlatformClient(
    private val repository: NeteaseRepository,
) : PlatformClient {
    override val platform: MusicPlatform = MusicPlatform.NETEASE

    override suspend fun search(keyword: String): List<Track> =
        repository.searchSongs(keyword).songs.map { it.toTrack() }

    override suspend fun resolvePlayableUrl(track: Track): String =
        repository.resolvePlayback(track.id.toLong()).url

    override suspend fun lyrics(track: Track): List<LyricLine> =
        repository.lyrics(track.id.toLong()).lines.map { it.toLyricLine() }
}

/**
 * QQ音乐 client — Beta1 skeleton, not connected yet.
 *
 * iOS reference (Sources/Kite/Core/Platforms/QQMusicClient.swift) to port:
 * - Login: QQ 扫码 and 微信扫码, multi-account slots (logging in never
 *   evicts another slot; custom nickname/avatar stay local-only).
 * - Playback: vkey 取链逐档尝试 (vkeyFilenames / vkeyAttempts /
 *   resolveVkeySequentially / playbackURL), with vkey caching and
 *   dead-stream detection; full track only, never a preview.
 * - Membership badge: vip_login_base parsing (parseQQVipMembership).
 * - Play reporting: reportPlayStart / reportPlayFinish with an outbox
 *   (loadPlayReportOutbox / flushPlayReportOutbox) so 听歌时长/次数 sync.
 * - Search / playlists / lyrics / comments via musicu (ag1 sign+encrypt).
 *
 * Beta1 未接通原因: 扫码登录与 vkey 取链是整套协议移植（签名、加密、逐档
 * 试链、会员标识、上报队列），骨架版先把接口面和账号槽位立住，后续 Beta
 * 再逐块接通；在此之前所有调用明确抛错，不假装成功。
 */
class QQMusicClient(context: Context) : PlatformClient {
    // Held for the future session store / QR login; unused in Beta1.
    @Suppress("unused")
    private val appContext: Context = context.applicationContext

    override val platform: MusicPlatform = MusicPlatform.QQ

    override suspend fun search(keyword: String): List<Track> =
        throw NotConnectedException("QQ音乐 Beta1 未接通：扫码登录与取链待后续 Beta 移植")

    override suspend fun resolvePlayableUrl(track: Track): String =
        throw NotConnectedException("QQ音乐 Beta1 未接通：扫码登录与取链待后续 Beta 移植")

    override suspend fun lyrics(track: Track): List<LyricLine> =
        throw NotConnectedException("QQ音乐 Beta1 未接通：扫码登录与取链待后续 Beta 移植")

    /** Saved QQ account slots (local state only until login is ported). */
    fun savedSlots(store: LocalStore): List<AccountSlot> =
        store.accountSlots(MusicPlatform.QQ)
}

/**
 * 汽水音乐 client — Beta1 skeleton, not connected yet.
 *
 * iOS reference (Sources/Kite/Core/Platforms/SodaMusicClient.swift) to port:
 * - Login: PC 扫码 via the official SDK isolated web page (pcQRCode /
 *   pcQRStatus), PC identity for playback requests (pcAttempt).
 * - Playback: PC 身份取链, PlayAuth 解密 CENC encrypted streams; 整曲不要
 *   试听 — a 60s preview response is rejected and the source chain moves on,
 *   same-name fallback only after the original platform is exhausted.
 * - Lyrics: original-platform lyrics only, no cross-platform fallback.
 * - Play reporting: applog + pc/action 上报时长/次数 so playback data syncs
 *   back to 汽水音乐.
 * - Known gap carried over from iOS: 2046 安全验证挑战页未做.
 *
 * Beta1 未接通原因: PC 扫码（官方 SDK 隔离网页）与 PlayAuth/CENC 整曲解密
 * 都还没移植，骨架版先立接口面和账号槽位；在此之前所有调用明确抛错，
 * 绝不拿试听冒充整曲。
 */
class SodaMusicClient(context: Context) : PlatformClient {
    // Held for the future session store / PC QR login; unused in Beta1.
    @Suppress("unused")
    private val appContext: Context = context.applicationContext

    override val platform: MusicPlatform = MusicPlatform.SODA

    override suspend fun search(keyword: String): List<Track> =
        throw NotConnectedException("汽水音乐 Beta1 未接通：PC 扫码与整曲解密待后续 Beta 移植")

    override suspend fun resolvePlayableUrl(track: Track): String =
        throw NotConnectedException("汽水音乐 Beta1 未接通：PC 扫码与整曲解密待后续 Beta 移植")

    override suspend fun lyrics(track: Track): List<LyricLine> =
        throw NotConnectedException("汽水音乐 Beta1 未接通：PC 扫码与整曲解密待后续 Beta 移植")

    /** Saved 汽水 account slots (local state only until login is ported). */
    fun savedSlots(store: LocalStore): List<AccountSlot> =
        store.accountSlots(MusicPlatform.SODA)
}

/** Factory mirroring iOS AggregatePlatformService dispatch table. */
object PlatformClients {
    fun create(
        context: Context,
        repository: NeteaseRepository,
    ): Map<MusicPlatform, PlatformClient> = mapOf(
        MusicPlatform.NETEASE to NeteasePlatformClient(repository),
        MusicPlatform.QQ to QQMusicClient(context),
        MusicPlatform.SODA to SodaMusicClient(context),
    )
}
