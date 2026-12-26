package dev.yuxinqiao.kumone.data.qq

import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.Track

/**
 * QQ音乐 data-layer types (Android port of the iOS
 * Sources/Kite/Core/Platforms/QQMusicClient.swift shapes).
 * Shared cross-platform types stay in data/Models.kt; everything
 * QQ-specific (numeric song id, media_mid, membership, …) lives here.
 */

/** Search tabs, same five as iOS PlatformSearchCategory （综合/单曲/歌手/专辑/歌单）. */
enum class QQSearchCategory(val displayName: String, val searchType: Int?) {
    ALL("综合", null),
    SONGS("单曲", 0),
    ARTISTS("歌手", 1),
    ALBUMS("专辑", 2),
    PLAYLISTS("歌单", 3),
}

/**
 * QQ's own quality tiers, best first (iOS vkeyAttempts ladder).
 * [token] is the value iOS persists in settings; the downgrade walk
 * starts at the requested tier and never asks above it.
 */
enum class QQQuality(val token: String, val displayName: String) {
    ATMOS("atmos", "臻品全景声"),
    ZHENPIN("zhenpin", "臻品音质"),
    LOSSLESS("lossless", "SQ无损"),
    EXHIGH("exhigh", "HQ高品质"),
    NAC("nac", "NAC"),
    STANDARD("standard", "标准");

    companion object {
        /** Legacy stored tiers map onto QQ rungs like iOS (hires→臻品内 RS01 档）. */
        fun fromToken(token: String?): QQQuality = when (token) {
            "atmos" -> ATMOS
            "zhenpin", "hires" -> ZHENPIN
            "lossless" -> LOSSLESS
            "exhigh" -> EXHIGH
            "nac" -> NAC
            else -> STANDARD
        }
    }
}

/** Membership badge from vip_login_base (iOS parseQQVipMembership priority). */
enum class QQMembership(val displayName: String) {
    SVIP("SVIP"),
    LUXURY_GREEN_DIAMOND("豪华绿钻"),
    GREEN_DIAMOND("绿钻"),
}

data class QQMembershipInfo(val kind: QQMembership, val level: Int? = null) {
    val label: String get() = if (level != null && level > 0) "${kind.displayName} Lv$level" else kind.displayName
}

/**
 * QQ-only identifiers a shared [Track] cannot carry: numeric song id
 * (comments / play reporting), media_mid (vkey filename), singer id.
 * Cached by song mid whenever a payload is parsed; completed on
 * demand via song detail before playback (iOS playbackURL rule).
 */
data class QQTrackMeta(
    val mid: String,
    val songId: String? = null,
    val mediaMid: String? = null,
    val singerId: String? = null,
    val albumMid: String? = null,
    val artistMids: List<String> = emptyList(),
)

data class QQArtist(
    val mid: String,
    val name: String,
    val avatarUrl: String? = null,
    val trackCount: Int? = null,
    val albumCount: Int? = null,
)

data class QQSearchResult(
    val tracks: List<Track> = emptyList(),
    val artists: List<QQArtist> = emptyList(),
    /** Albums ride the shared Playlist shape with id "album:<mid>" (iOS). */
    val albums: List<Playlist> = emptyList(),
    val playlists: List<Playlist> = emptyList(),
    val hasMore: Boolean = false,
)

data class QQPlaylistDetail(
    val playlist: Playlist,
    val tracks: List<Track>,
)

data class QQToplist(
    val id: String,
    val title: String,
    val coverUrl: String? = null,
    /** Top-3 "歌名 - 歌手" preview lines (iOS Toplist.preview). */
    val preview: List<String> = emptyList(),
)

/** Signed-in account's playlists, split created vs collected (iOS UserPlaylists). */
data class QQUserPlaylists(
    val created: List<Playlist> = emptyList(),
    val subscribed: List<Playlist> = emptyList(),
    /** One log line per playlist saying why it landed in its bucket (iOS). */
    val classificationBasis: List<String> = emptyList(),
) {
    val isEmpty: Boolean get() = created.isEmpty() && subscribed.isEmpty()
    /** 「我喜欢」by title only — never guess the first created list (iOS). */
    val liked: Playlist? get() = (created + subscribed).firstOrNull { it.name.contains("我喜欢") }
}

data class QQComment(
    val id: String,
    val author: String,
    val avatarUrl: String? = null,
    val content: String,
    val likedCount: Int = 0,
    val timeMs: Long? = null,
)

data class QQCommentsResult(
    val comments: List<QQComment>,
    val total: Int,
    val hasMore: Boolean,
)

/** Account profile for the switcher (nickname/avatar/membership). */
data class QQAccountProfile(
    val uin: String,
    val nickname: String,
    val avatarUrl: String?,
    val membership: QQMembershipInfo? = null,
)

/** One rung of the vkey downgrade ladder; filename null = QQ default stream. */
data class QQVkeyAttempt(val qualityToken: String, val filename: String?)

data class QQVkeyResolution(
    val url: String,
    /** Rung that succeeded ("atmos" … "standard" / "默认"). */
    val qualityToken: String,
    val filename: String?,
    /** Rungs that failed before the success, best first. */
    val failedQualities: List<String>,
)

/** Roaming feed modes for the QQ tab of the roaming page. */
enum class QQRoamingMode {
    /** Hot playlists' tracks, shuffled (scene keyword optional). */
    RECOMMENDED,
    /** Signed-in account's recent plays. */
    RECENT,
    /** Scene keyword playlists (iOS QQBrowseAndScenes shape). */
    SCENE,
}

sealed class QQException(message: String) : Exception(message) {
    class BadResponse(message: String = "QQ音乐接口返回异常，请稍后重试") : QQException(message)
    class HttpStatus(val status: Int) :
        QQException("QQ音乐接口返回异常（HTTP $status），请稍后重试")

    /**
     * Module/endpoint code. 1000 is QQ's signed-out answer (empty data):
     * it also fires for a fallback-only uin+p_skey session that never
     * traded for qm_keyst, which the playlist endpoints reject — so the
     * user-facing text says re-login instead of showing a bare code.
     * The raw code stays available as [code] for the run log.
     */
    class ApiCode(val code: Int) : QQException(
        if (code == 1000) {
            "QQ登录态已失效或不完整，请重新扫码登录QQ音乐后再试"
        } else {
            "QQ音乐接口返回异常（code $code），请稍后重试"
        },
    )

    /** Every vkey rung failed; caller walks the audio-source order. Never a preview. */
    class NoPlayableUrl(val reasons: List<String> = emptyList()) :
        QQException("QQ音乐未能提供播放地址（可能需要登录或会员）")
    class NotLoggedIn : QQException("QQ音乐未登录，请先扫码登录")
    class Unsupported(message: String) : QQException(message)
}
