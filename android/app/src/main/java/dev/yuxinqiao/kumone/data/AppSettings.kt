package dev.yuxinqiao.kumone.data

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * Android mirror of iOS SettingsManager (Sources/Kite/Core/Storage/
 * SettingsManager.swift). Same keys, same defaults, same option ladders so
 * the settings page can be a one-to-one replica. Every property persists
 * immediately; consumers read the live value (Compose state) or the prefs
 * directly for non-UI paths.
 *
 * macOS-only iOS items (AutoMix, desktop lyrics window, shortcuts, output
 * device) are intentionally absent on Android; the settings report lists
 * them as not applicable instead of faking switches.
 */
enum class AudioQuality(val displayName: String, val badge: String) {
    STANDARD("标准", "标准"),
    NAC("NAC", "NAC"),
    HIGHER("较高", "较高"),
    EXHIGH("极高", "极高"),
    LOSSLESS("无损", "无损"),
    HIRES("Hi-Res", "高解析"),
    ZHENPIN("臻品音质", "臻品音质"),
    ATMOS("臻品全景声", "臻品全景声"),
    ;

    /** NetEase `level` parameter; QQ-only tiers map to the nearest rung. */
    val neteaseLevel: String
        get() = when (this) {
            NAC -> "standard"
            ZHENPIN, ATMOS -> "hires"
            else -> name.lowercase()
        }

    companion object {
        fun fromRaw(raw: String?): AudioQuality =
            entries.firstOrNull { it.name.equals(raw, ignoreCase = true) } ?: EXHIGH
    }
}

enum class AppAppearance(val displayName: String) {
    AUTO("跟随系统"), LIGHT("浅色"), DARK("深色"),
    ;

    companion object {
        fun fromRaw(raw: String?): AppAppearance =
            entries.firstOrNull { it.name.equals(raw, ignoreCase = true) } ?: AUTO
    }
}

/** Option names are always shown in their own script, never translated. */
enum class AppLanguage(val code: String, val nativeName: String) {
    SIMPLIFIED_CHINESE("zh-Hans", "简体中文"),
    TRADITIONAL_CHINESE("zh-Hant", "繁體中文"),
    ENGLISH("en", "English"),
    JAPANESE("ja", "日本語"),
    KOREAN("ko", "한국어"),
    ;

    companion object {
        fun fromCode(code: String?): AppLanguage? =
            entries.firstOrNull { it.code == code }
    }
}

enum class LyricsAnnotation(val displayName: String) {
    OFF("关闭"), ROMAJI("罗马音"), FURIGANA("汉字读音"),
    ;

    companion object {
        fun fromRaw(raw: String?): LyricsAnnotation =
            entries.firstOrNull { it.name.equals(raw, ignoreCase = true) } ?: OFF
    }
}

enum class NowPlayingMode(val displayName: String) {
    VINYL("黑胶模式"), CLASSIC("经典模式"), IMMERSIVE("沉浸模式"), MINIMAL("简洁模式"),
    ;

    companion object {
        fun fromRaw(raw: String?): NowPlayingMode =
            entries.firstOrNull { it.name.equals(raw, ignoreCase = true) } ?: IMMERSIVE
    }
}


class AppSettings(context: Context) {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    var audioQuality: AudioQuality by mutableStateOf(
        AudioQuality.fromRaw(prefs.getString(KEY_QUALITY, null)),
    )
        private set

    fun updateAudioQuality(value: AudioQuality) {
        audioQuality = value
        prefs.edit().putString(KEY_QUALITY, value.name.lowercase()).apply()
    }

    var appearance: AppAppearance by mutableStateOf(
        AppAppearance.fromRaw(prefs.getString(KEY_APPEARANCE, null)),
    )
        private set

    fun updateAppearance(value: AppAppearance) {
        appearance = value
        prefs.edit().putString(KEY_APPEARANCE, value.name.lowercase()).apply()
    }

    /** Explicit in-app language, or null to follow the system (iOS semantics). */
    var appLanguage: AppLanguage? by mutableStateOf(
        AppLanguage.fromCode(prefs.getString(KEY_LANGUAGE, null)),
    )
        private set

    fun updateAppLanguage(value: AppLanguage?) {
        appLanguage = value
        val editor = prefs.edit()
        if (value == null) editor.remove(KEY_LANGUAGE) else editor.putString(KEY_LANGUAGE, value.code)
        editor.apply()
    }

    var nowPlayingMode: NowPlayingMode by mutableStateOf(
        NowPlayingMode.fromRaw(prefs.getString(KEY_NOW_PLAYING_MODE, null)),
    )
        private set

    fun updateNowPlayingMode(value: NowPlayingMode) {
        nowPlayingMode = value
        prefs.edit().putString(KEY_NOW_PLAYING_MODE, value.name.lowercase()).apply()
    }

    var lyricsAnnotation: LyricsAnnotation by mutableStateOf(
        LyricsAnnotation.fromRaw(prefs.getString(KEY_ANNOTATION, null)),
    )
        private set

    fun updateLyricsAnnotation(value: LyricsAnnotation) {
        lyricsAnnotation = value
        prefs.edit().putString(KEY_ANNOTATION, value.name.lowercase()).apply()
    }


    // Boolean switches, defaults copied from iOS SettingsManager.init.
    var enableUnblock: Boolean by boolState(KEY_UNBLOCK, true); private set
    var enablePluginAudioSources: Boolean by boolState(KEY_PLUGIN_SOURCES, true); private set
    var openAlbumOnArtworkClick: Boolean by boolState(KEY_OPEN_ALBUM, true); private set
    var lockScreenLyrics: Boolean by boolState(KEY_LOCK_SCREEN_LYRICS, true); private set
    var showLyricsTranslation: Boolean by boolState(KEY_SHOW_TRANSLATION, true); private set
    var verbatimLyrics: Boolean by boolState(KEY_VERBATIM, true); private set
    var autoCheckUpdates: Boolean by boolState(KEY_AUTO_UPDATE, true); private set
    var fluidNowPlayingBackground: Boolean by boolState(KEY_FLUID_BG, true); private set
    var coverFlowEnabled: Boolean by boolState(KEY_COVER_FLOW, true); private set
    var showMembershipBadge: Boolean by boolState(KEY_MEMBERSHIP_BADGE, false); private set
    var showMainWindowAmbientBackground: Boolean by boolState(KEY_AMBIENT_BG, true); private set
    var hasSeenOnboarding: Boolean by boolState(KEY_ONBOARDING, false); private set
    var enableAudioCache: Boolean by boolState(KEY_AUDIO_CACHE, true); private set
    var audioCacheAutomatic: Boolean by boolState(KEY_AUDIO_CACHE_AUTO, true); private set

    fun updateEnableUnblock(value: Boolean) { enableUnblock = value; putBool(KEY_UNBLOCK, value) }
    fun updateEnablePluginAudioSources(value: Boolean) {
        enablePluginAudioSources = value; putBool(KEY_PLUGIN_SOURCES, value)
    }
    fun updateOpenAlbumOnArtworkClick(value: Boolean) {
        openAlbumOnArtworkClick = value; putBool(KEY_OPEN_ALBUM, value)
    }
    fun updateLockScreenLyrics(value: Boolean) {
        lockScreenLyrics = value; putBool(KEY_LOCK_SCREEN_LYRICS, value)
    }
    fun updateShowLyricsTranslation(value: Boolean) {
        showLyricsTranslation = value; putBool(KEY_SHOW_TRANSLATION, value)
    }
    fun updateVerbatimLyrics(value: Boolean) { verbatimLyrics = value; putBool(KEY_VERBATIM, value) }
    fun updateAutoCheckUpdates(value: Boolean) {
        autoCheckUpdates = value; putBool(KEY_AUTO_UPDATE, value)
    }
    fun updateFluidNowPlayingBackground(value: Boolean) {
        fluidNowPlayingBackground = value; putBool(KEY_FLUID_BG, value)
    }
    fun updateCoverFlowEnabled(value: Boolean) {
        coverFlowEnabled = value; putBool(KEY_COVER_FLOW, value)
    }
    fun updateShowMembershipBadge(value: Boolean) {
        showMembershipBadge = value; putBool(KEY_MEMBERSHIP_BADGE, value)
    }
    fun updateShowMainWindowAmbientBackground(value: Boolean) {
        showMainWindowAmbientBackground = value; putBool(KEY_AMBIENT_BG, value)
    }
    fun updateHasSeenOnboarding(value: Boolean) {
        hasSeenOnboarding = value; putBool(KEY_ONBOARDING, value)
    }
    fun updateEnableAudioCache(value: Boolean) {
        enableAudioCache = value; putBool(KEY_AUDIO_CACHE, value)
    }
    fun updateAudioCacheAutomatic(value: Boolean) {
        audioCacheAutomatic = value; putBool(KEY_AUDIO_CACHE_AUTO, value)
    }

    var mainWindowAmbientBackgroundIntensity: Float by mutableStateOf(
        prefs.getFloat(KEY_AMBIENT_INTENSITY, 1f).coerceIn(0.5f, 1.5f),
    )
        private set

    fun updateMainWindowAmbientBackgroundIntensity(value: Float) {
        val bounded = value.coerceIn(0.5f, 1.5f)
        mainWindowAmbientBackgroundIntensity = bounded
        prefs.edit().putFloat(KEY_AMBIENT_INTENSITY, bounded).apply()
    }

    /**
     * Android-only (no iOS counterpart): overall UI scale, applied globally
     * via LocalDensity in PinelyTheme. 0.5–2.0 in 5% steps, default 1.
     */
    var uiScale: Float by mutableStateOf(
        normalizedUiScale(prefs.getFloat(KEY_UI_SCALE, 1f)),
    )
        private set

    fun updateUiScale(value: Float) {
        val normalized = normalizedUiScale(value)
        uiScale = normalized
        prefs.edit().putFloat(KEY_UI_SCALE, normalized).apply()
    }

    var audioCacheSizeMB: Int by mutableStateOf(
        normalizedAudioCacheSizeMB(prefs.getInt(KEY_AUDIO_CACHE_SIZE, DEFAULT_CACHE_MB)),
    )
        private set

    fun updateAudioCacheSizeMB(value: Int) {
        val normalized = normalizedAudioCacheSizeMB(value)
        audioCacheSizeMB = normalized
        prefs.edit().putInt(KEY_AUDIO_CACHE_SIZE, normalized).apply()
    }

    private fun boolState(key: String, default: Boolean) =
        mutableStateOf(prefs.getBoolean(key, default))

    private fun putBool(key: String, value: Boolean) {
        prefs.edit().putBoolean(key, value).apply()
    }

    companion object {
        const val PREFS_NAME = "pinely-settings"
        const val DEFAULT_CACHE_MB = 1024
        const val CACHE_MIN_MB = 100
        const val CACHE_MAX_MB = 10_000
        const val CACHE_STEP_MB = 100

        // Keys identical to iOS SettingsManager.Keys.
        const val KEY_QUALITY = "settings.audioQuality"
        const val KEY_APPEARANCE = "settings.appearance"
        const val KEY_NOW_PLAYING_MODE = "settings.nowPlayingMode"
        const val KEY_OPEN_ALBUM = "settings.openAlbumOnArtworkClick"
        const val KEY_LOCK_SCREEN_LYRICS = "settings.lockScreenLyrics"
        const val KEY_SHOW_TRANSLATION = "settings.showLyricsTranslation"
        const val KEY_ANNOTATION = "settings.lyricsAnnotation"
        const val KEY_VERBATIM = "settings.verbatimLyrics"
        const val KEY_UNBLOCK = "settings.enableUnblock"
        const val KEY_AUTO_UPDATE = "settings.autoCheckUpdates"
        const val KEY_LANGUAGE = "settings.appLanguage"
        const val KEY_AMBIENT_BG = "settings.showMainWindowAmbientBackground"
        const val KEY_AMBIENT_INTENSITY = "settings.mainWindowAmbientBackgroundIntensity"
        const val KEY_ONBOARDING = "settings.hasSeenOnboarding"
        const val KEY_FLUID_BG = "settings.fluidNowPlayingBackground"
        const val KEY_COVER_FLOW = "settings.coverFlowEnabled"
        const val KEY_MEMBERSHIP_BADGE = "settings.showMembershipBadge"
        const val KEY_AUDIO_CACHE = "settings.enableAudioCache"
        const val KEY_PLUGIN_SOURCES = "settings.enablePluginAudioSources"
        const val KEY_AUDIO_CACHE_SIZE = "settings.audioCacheSizeMB"
        const val KEY_AUDIO_CACHE_AUTO = "settings.audioCacheAutomatic"
        // Android-only key (iOS has no UI-scale setting).
        const val KEY_UI_SCALE = "settings.uiScale"

        const val UI_SCALE_MIN = 0.5f
        const val UI_SCALE_MAX = 2f

        /** Snap to the 5% ladder (0.50, 0.55, …, 2.00). */
        fun normalizedUiScale(value: Float): Float =
            (Math.round(value.coerceIn(UI_SCALE_MIN, UI_SCALE_MAX) * 20f) / 20f)
                .coerceIn(UI_SCALE_MIN, UI_SCALE_MAX)

        fun normalizedAudioCacheSizeMB(value: Int): Int {
            val bounded = value.coerceIn(CACHE_MIN_MB, CACHE_MAX_MB)
            val steps = Math.round((bounded - CACHE_MIN_MB).toDouble() / CACHE_STEP_MB)
            return CACHE_MIN_MB + steps.toInt() * CACHE_STEP_MB
        }
    }
}
