package dev.yuxinqiao.kumone.data

import android.content.Context
import dev.yuxinqiao.kumone.data.netease.NeteaseWebClient
import dev.yuxinqiao.kumone.data.qq.QQPlatformClientImpl
import dev.yuxinqiao.kumone.data.soda.SodaPlatformClientImpl
import dev.yuxinqiao.kumone.core.FfiLyricLine
import dev.yuxinqiao.kumone.core.FfiPlaylistSummary
import dev.yuxinqiao.kumone.core.FfiSearchTrack

/**
 * Platform clients for Pinely Android Beta1, mirroring the iOS dispatch shape
 * (Sources/Kite/Core/Platforms/AggregatePlatformService.swift): search /
 * resolve playable URL / lyrics per platform, original platform first, never
 * a preview URL for grey / no-VIP tracks.
 *
 * QQ音乐 / 汽水音乐: full ports in data/qq and data/soda
 * (login, search, resolve, lyrics, reporting). Plugin audio sources
 * live in data/plugins (QuickJS lx runtime).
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
 * Playback is original-platform only here: NetEase song URL with
 * quality downgrade; pyncmd / 酷狗酷我 are grey-source legs the
 * coordinator runs through AudioSourceScheduler in parallel when
 * the repository confirms no full stream (NoFullStreamException).
 */
class NeteasePlatformClient(
    private val repository: NeteaseRepository,
    private val webClient: NeteaseWebClient? = null,
) : PlatformClient {
    override val platform: MusicPlatform = MusicPlatform.NETEASE

    override suspend fun search(keyword: String): List<Track> =
        repository.searchSongs(keyword).songs.map { it.toTrack() }

    override suspend fun resolvePlayableUrl(track: Track): String =
        // Track overload: keeps duration for the trial guard and lets
        // the repository apply the settings quality (the id-only call
        // silently forced standard, then upgraded tier by tier).
        repository.resolvePlayback(track).url

    /**
     * Original-platform lyrics with real word timing: `/song/lyric/v1`
     * also returns verbatim `yrc` (iOS `NeteaseAPI.lyric`), which the Rust
     * core's classic `/song/lyric` chain does not carry. Falls back to
     * the Rust chain whenever v1 yields nothing usable, so plain lyrics
     * never regress.
     */
    override suspend fun lyrics(track: Track): List<LyricLine> {
        val id = track.id.toLongOrNull()
        val web = webClient
        if (id != null && web != null) {
            val lines = runCatching {
                val response = web.weapi(
                    "/song/lyric/v1",
                    mapOf(
                        "id" to id,
                        "cp" to false,
                        "lv" to 0, "kv" to 0, "tv" to 0, "rv" to 0,
                        "yv" to 0, "ytv" to 0, "yrv" to 0,
                    ),
                )
                LyricsTiming.parseNeteaseLyricResponse(response)
            }.getOrDefault(emptyList())
            if (lines.isNotEmpty()) return lines
        }
        return repository.lyrics(track.id.toLong()).lines.map { it.toLyricLine() }
    }
}

/** Factory mirroring iOS AggregatePlatformService dispatch table. */
object PlatformClients {
    fun create(
        context: Context,
        repository: NeteaseRepository,
    ): Map<MusicPlatform, PlatformClient> = mapOf(
        MusicPlatform.NETEASE to NeteasePlatformClient(
            repository,
            webClient = NeteaseWebClient(context),
        ),
        MusicPlatform.QQ to QQPlatformClientImpl(context),
        MusicPlatform.SODA to SodaPlatformClientImpl(context),
    )
}
