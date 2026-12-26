package dev.yuxinqiao.kumone.data

/**
 * Pinely Android shared models. This file is the single source of truth for
 * cross-platform domain types (mirrors the iOS Track / PlatformTrackRef /
 * account-slot shapes in Sources/Kite/Core/Platforms). Do not redefine these
 * types in UI or playback code.
 */

enum class MusicPlatform(val displayName: String, val badge: String) {
    NETEASE("网易云音乐", "网易云"),
    QQ("QQ音乐", "QQ"),
    SODA("汽水音乐", "汽水"),
}

data class Track(
    val id: String,
    val platform: MusicPlatform,
    val title: String,
    val artists: String,
    val album: String = "",
    val coverUrl: String? = null,
    val durationMs: Long = 0L,
    val subtitle: String? = null,
    /** Grey / no-VIP track: never play the preview, walk the audio-source order instead. */
    val grey: Boolean = false,
    /** VIP-only track (iOS fee == 1): drives the VIP标 on rows. */
    val vip: Boolean = false,
) {
    val key: String get() = "${platform.name}:$id"
}

data class Playlist(
    val id: String,
    val platform: MusicPlatform,
    val name: String,
    val coverUrl: String? = null,
    val trackCount: Long = 0L,
    val playCount: Long = 0L,
    val description: String? = null,
)

/** One timed word (or short run) inside a lyric line: measured timing from
 *  NetEase `yrc` / Soda word tags / inline QQ word tags when the platform
 *  carries it (mirrors iOS `LyricWord`). [startMs] is absolute track time. */
data class LyricWord(
    val text: String,
    val startMs: Long,
    val durationMs: Long,
) {
    val endMs: Long get() = startMs + durationMs
}

data class LyricLine(
    val timeMs: Long,
    val text: String,
    val translation: String? = null,
    /** Per-word measured timing for karaoke highlighting; empty when the
     *  platform only gave line timing (UI spreads the line instead).
     *  When non-empty, the words' text joined is exactly [text]. */
    val words: List<LyricWord> = emptyList(),
    /** When the line's singing ends (yrc/Soda line duration), if known. */
    val endMs: Long? = null,
)

/** One saved login slot. Platforms may hold many slots at once; logging in
 *  never evicts another slot (iOS rule). Custom nickname/avatar are local-only. */
data class AccountSlot(
    val id: String,
    val platform: MusicPlatform,
    val nickname: String,
    val avatarUrl: String? = null,
    val customNickname: String? = null,
    val customAvatarUri: String? = null,
    val active: Boolean = false,
) {
    val displayName: String get() = customNickname?.takeIf { it.isNotBlank() } ?: nickname
}

/** Membership badge kinds, mirroring iOS `MembershipKind`. */
enum class MembershipKind {
    NETEASE_VINYL, NETEASE_SVIP,
    QQ_GREEN_DIAMOND, QQ_LUXURY_GREEN_DIAMOND, QQ_SVIP,
    SODA_VIP, GENERIC_VIP,
}

/**
 * Membership badge as the platform reports it (iOS `MembershipBadgeInfo`):
 * level is null when the platform confirms membership but reports no
 * level — never a fabricated level. Label e.g. "黑胶SVIP Lv7".
 */
data class MembershipBadgeInfo(val kind: MembershipKind, val level: Int? = null) {
    val label: String
        get() {
            val base = when (kind) {
                MembershipKind.NETEASE_VINYL -> "黑胶VIP"
                MembershipKind.NETEASE_SVIP -> "黑胶SVIP"
                MembershipKind.QQ_GREEN_DIAMOND -> "绿钻"
                MembershipKind.QQ_LUXURY_GREEN_DIAMOND -> "豪华绿钻"
                MembershipKind.QQ_SVIP -> "SVIP"
                MembershipKind.SODA_VIP -> "汽水会员"
                MembershipKind.GENERIC_VIP -> "VIP"
            }
            return if (level != null && level > 0) "$base Lv$level" else base
        }

    companion object {
        /** NetEase from profile `vipType` alone (110+ = 黑胶SVIP); no level known. */
        fun netease(vipType: Long): MembershipBadgeInfo? = when {
            vipType <= 0L -> null
            vipType >= 100L -> MembershipBadgeInfo(MembershipKind.NETEASE_SVIP)
            else -> MembershipBadgeInfo(MembershipKind.NETEASE_VINYL)
        }
    }
}

/** One row of 设置 → 查看音源. Locked rows (QQ/汽水/pyncmd) can be reordered
 *  but never switched off, matching iOS. */
data class AudioSourceItem(
    val id: String,
    val name: String,
    val locked: Boolean = false,
    val enabled: Boolean = true,
    val note: String? = null,
)

object AudioSources {
    /** Combined 酷狗/酷我 row id; last in the iOS default order. */
    const val KUGOU_KUWO_ID = "builtin:kugouKuwo"

    // Fresh-install seed, mirroring iOS
    // SettingsManager.defaultAudioSourceOrder: QQ音乐 / 汽水音乐 /
    // pyncmd (locked on, pyncmd third — never on top), then the
    // plugin sources, and 酷狗/酷我 at the very bottom. All rows
    // default on (iOS Beta28: bundled plugins and 酷狗/酷我 default
    // ON, manual off afterwards).
    val defaults: List<AudioSourceItem> = listOf(
        AudioSourceItem("builtin:qqmusic", "QQ音乐", locked = true),
        AudioSourceItem("builtin:qishui", "汽水音乐", locked = true),
        AudioSourceItem(
            "builtin:pyncmd", "pyncmd", locked = true,
            note = "补网易云会员歌曲，锁定常开",
        ),
        AudioSourceItem(KUGOU_KUWO_ID, "酷狗 / 酷我"),
        // Plugin rows (plugin:<id>) are owned by data/plugins
        // PluginAudioSources.sync, which slots them in before
        // 酷狗/酷我 (bundled Pinely aggregate first, then imports);
        // do not hardcode them here or deleted bundled plugins would
        // resurrect as zombie rows. Default order: QQ / 汽水 / pyncmd /
        // Pinely / 酷狗·酷我.
    )
}

/** Thrown by platform clients whose Beta1 implementation is only a skeleton.
 *  UI must surface this as 「Beta1 未接通」, never fake success. */
class NotConnectedException(message: String) : Exception(message)

/**
 * Platform client shape mirroring iOS AggregatePlatformService dispatch:
 * search / resolve playable URL / lyrics, always original-platform first.
 * Implementations: NeteasePlatformClient (real, wraps the Rust core),
 * QQMusicClient / SodaMusicClient (Beta1 skeletons).
 */
interface PlatformClient {
    val platform: MusicPlatform
    suspend fun search(keyword: String): List<Track>
    /** Returns a full-track playable URL. Must never return a preview URL. */
    suspend fun resolvePlayableUrl(track: Track): String
    suspend fun lyrics(track: Track): List<LyricLine>
}
