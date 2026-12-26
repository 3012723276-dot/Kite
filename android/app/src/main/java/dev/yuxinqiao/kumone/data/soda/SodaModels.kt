package dev.yuxinqiao.kumone.data.soda

import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.Track
import java.util.concurrent.ConcurrentHashMap

/**
 * Soda (汽水音乐 / Luna) data-layer models, mirroring the iOS shapes in
 * Sources/Kite/Core/Platforms/SodaMusicClient.swift (0.1.7). Shared domain
 * types (Track / Playlist / LyricLine / AccountSlot) stay in
 * dev.yuxinqiao.kumone.data.Models; only Soda-specific extras live here.
 */

/** Base failure of the Soda channel; message is user-facing Chinese. */
open class SodaException(message: String) : Exception(message)

/**
 * Catalog track resolved preview-only. The player must treat this as a
 * grey track and walk the 查看音源 chain; a preview URL is never returned
 * as playable (iOS Beta32/33 rule).
 */
class PreviewOnlyException(
    message: String = "汽水音乐只有试听片段，按灰度歌曲处理",
) : SodaException(message)

/** No corresponding version inside Soda at all (Douyin original/clip). */
class NoCorrespondingVersionException(
    message: String = "汽水音乐里没有这首歌的对应版本（可能是抖音原声/剪辑，未收录进汽水音乐曲库）",
) : SodaException(message)

/** Playlist sync unavailable (no session / signing gate / empty answer). */
class SodaPlaylistSyncException(
    message: String = "已登录汽水音乐，但暂无法同步歌单（接口未开放或需要签名）",
) : SodaException(message)

/** Roaming feed returned no songs. */
class SodaRoamingException(
    message: String = "汽水漫游暂不可用：接口未返回推荐歌曲，可能需要先登录汽水音乐账号后重试",
) : SodaException(message)

/**
 * Passport error_code 2046: Soda demands extra security verification.
 * iOS has no challenge page for this; surface it and tell the user to
 * verify inside the Soda app first, then retry the QR login.
 */
class SodaChallenge2046Exception(
    message: String = "汽水要求额外安全验证，请先在汽水音乐 App 里完成验证后重试",
) : SodaException(message)

/** Categorized search tabs, same as iOS PlatformSearchCategory. */
enum class SodaSearchCategory { ALL, SONGS, ARTISTS, ALBUMS, PLAYLISTS }

data class SodaArtist(
    val id: String,
    val name: String,
    val avatarUrl: String? = null,
    val trackCount: Long? = null,
    val albumCount: Long? = null,
)

data class SodaSearchResult(
    val tracks: List<Track> = emptyList(),
    val playlists: List<Playlist> = emptyList(),
    val artists: List<SodaArtist> = emptyList(),
    /** Albums ride as Playlist with id "album:<id>", as on iOS. */
    val albums: List<Playlist> = emptyList(),
)

data class SodaComment(
    val id: String,
    val author: String,
    val avatarUrl: String? = null,
    val content: String,
    val likedCount: Long = 0L,
    val timeMs: Long = 0L,
)

data class SodaCommentsResult(
    val comments: List<SodaComment>,
    val total: Int,
    val hasMore: Boolean,
)

data class SodaAccountProfile(
    val nickname: String,
    val avatarUrl: String? = null,
    val isVip: Boolean = false,
    val vipLevel: Int? = null,
    /** e.g. "抖音号 xxx" when the payload carries a handle. */
    val accountHandle: String? = null,
    val userId: String? = null,
)

data class SodaRecentPlay(
    val track: Track,
    /** Only when the payload explicitly carries a count; never invented. */
    val plays: Int? = null,
    val playedAtMs: Long? = null,
)

/** One listening scene card (iOS QishuiScene.all). */
data class SodaScene(
    val id: String,
    val title: String,
    val subtitle: String,
    val neteaseCategory: String,
    val qqKeyword: String,
)

object SodaScenes {
    val all: List<SodaScene> = listOf(
        SodaScene("focus", "专注", "写代码、读书时的背景声", "学习", "专注 轻音乐"),
        SodaScene("workout", "运动", "跑步健身的节奏", "运动", "运动 跑步"),
        SodaScene("sleep", "睡眠", "睡前慢慢安静下来", "夜晚", "睡眠 助眠"),
        SodaScene("relax", "放松", "放空一会儿", "放松", "放松 治愈"),
        SodaScene("drive", "驾车", "路上听的歌", "驾车", "驾车 公路"),
        SodaScene("work", "工作", "不打扰的陪伴", "工作", "工作 背景音乐"),
        SodaScene("heal", "治愈", "心情低落时", "治愈", "治愈 温暖"),
        SodaScene("happy", "快乐", "把音量开大", "快乐", "快乐 派对"),
    )
}

/**
 * Soda roaming modes (iOS SodaRoamingMode): three preference modes plus
 * the 18 scene modes. [rawValue] is Luna's preference_mode for the
 * preference modes and the sub_queue_type for scenes; [sceneModeId] is
 * what the feed request actually sends for scenes.
 */
enum class SodaRoamingMode(
    val rawValue: String,
    val title: String,
    val sceneModeId: Int? = null,
) {
    DEFAULT("default", "默认模式"),
    FAMILIAR("familiar", "熟悉模式"),
    FRESH("fresh", "新鲜模式"),
    DJ("scene_mode_dj", "DJ模式", 7),
    EMO("scene_mode_emo", "深夜 EMO", 4),
    CAR("scene_mode_car_mode", "驾车", 33),
    DOUYIN_ROAM("scene_mode_douyin_roam", "抖音漫游", 9),
    CHILL("scene_mode_chill", "Chill 放松", 3),
    BEDTIME("scene_mode_bedtime", "助眠模式", 8),
    NOSTALGIC("scene_mode_nostalgic", "怀旧老歌", 16),
    BREAKUP("scene_mode_breakup", "失恋必听", 13),
    GAME("scene_mode_game", "打游戏", 37),
    HAPPY("scene_mode_happy", "快乐时光", 5),
    BATH("scene_mode_bath", "洗澡", 41),
    COMMUTE("scene_mode_commute", "通勤必听", 1),
    SPORT("scene_mode_sport", "动感健身", 2),
    ELECTRONIC("scene_mode_electronic", "电音", 11),
    LUCKY("scene_mode_lucky", "好运", 45),
    LIBRARY("scene_mode_library", "图书馆", 48),
    CANTONESE("scene_mode_cantonese", "粤语", 10),
    LYING_FLAT("scene_mode_lying_flat", "躺平", 44),
    ;

    val isScene: Boolean get() = sceneModeId != null

    companion object {
        val preferenceModes: List<SodaRoamingMode> = listOf(DEFAULT, FAMILIAR, FRESH)
        val sceneModes: List<SodaRoamingMode> = entries.filter { it.isScene }
        fun fromRawValue(raw: String?): SodaRoamingMode =
            entries.firstOrNull { it.rawValue == raw } ?: DEFAULT
    }
}

/**
 * Side-channel metadata the shared [Track] model has no field for:
 * the entity's real media_type (Douyin originals/clips are not Luna
 * `track` entities and playback must ask with the real type), plus
 * album/artist ids for 查看专辑/查看歌手. Parsers register entries as
 * tracks are produced; the client looks them up at resolve time and
 * defaults to media_type "track" for unknown ids (e.g. after process
 * death, when only the Track survived).
 */
object SodaTrackMeta {
    data class Meta(
        val mediaType: String = "track",
        val albumId: String? = null,
        val artistIds: List<String> = emptyList(),
    )

    private const val MAX_ENTRIES = 4096
    private val byTrackId = ConcurrentHashMap<String, Meta>()

    fun register(trackId: String, meta: Meta) {
        if (trackId.isEmpty()) return
        if (byTrackId.size >= MAX_ENTRIES) byTrackId.clear()
        byTrackId[trackId] = meta
    }

    fun of(trackId: String): Meta = byTrackId[trackId] ?: Meta()

    fun mediaTypeOf(trackId: String): String = of(trackId).mediaType
}
