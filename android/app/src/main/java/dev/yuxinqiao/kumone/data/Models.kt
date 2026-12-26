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
    // Token shape mirrors iOS SettingsManager.audioSourceOrder:
    // builtin:qqmusic / builtin:qishui / builtin:pyncmd / builtin:kugouKuwo / plugin:<id>
    val defaults: List<AudioSourceItem> = listOf(
        AudioSourceItem("builtin:qqmusic", "QQ音乐", locked = true),
        AudioSourceItem("builtin:qishui", "汽水音乐", locked = true),
        AudioSourceItem(
            "builtin:pyncmd", "pyncmd", locked = true,
            note = "补网易云会员歌曲，锁定常开",
        ),
        AudioSourceItem("builtin:kugouKuwo", "酷狗 / 酷我"),
        // Plugin rows (plugin:<id>) are owned by data/plugins
        // PluginAudioSources.sync; do not hardcode them here or deleted
        // bundled plugins would resurrect as zombie rows.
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
