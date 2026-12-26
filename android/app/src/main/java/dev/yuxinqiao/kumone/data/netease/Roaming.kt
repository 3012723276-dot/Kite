package dev.yuxinqiao.kumone.data.netease

import android.content.Context
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.NotConnectedException
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.Track
import dev.yuxinqiao.kumone.data.userFacingMessage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * 漫游 (roaming / personal FM) modes, preferences and queue engine.
 * Ported from iOS `Sources/Kite/Core/Player/Roaming.swift` +
 * `PlayerServiceIOS` FM section (startFM / fmAdvance / fmTrash /
 * applyRoamingPreferences).
 *
 * iOS roaming has exactly two sources — 网易云音乐 and 汽水音乐 — each with
 * its own native modes, remembered separately. The roaming page top bar is
 * [模式下拉胶囊] + [平台切换胶囊], defaulting to 网易云 / 默认模式.
 * QQ音乐 has no roaming (removed 2026-12-27 per user, matching iOS).
 */

/** NetEase 私人漫游 modes: sent as `mode` of `/v1/radio/get`.
 *  （场景模式/拼图模式 need scene ids / puzzle UI; not offered, as on iOS.) */
enum class NeteaseRoamingMode(val rawValue: String, val title: String) {
    DEFAULT("DEFAULT", "默认模式"),
    FAMILIAR("FAMILIAR", "熟悉模式"),
    EXPLORE("EXPLORE", "探索模式"),
}

/** Soda 推荐流 modes: preference modes send `preference_mode`, scene modes
 *  send `scene_mode_id` (+ `sub_queue_type` = [rawValue]). Scene ids are the
 *  ones Luna returns from `pc/feed/mode` (verified live on iOS 2026-12-25). */
enum class SodaRoamingMode(
    val rawValue: String,
    val title: String,
    val sceneModeId: Int?,
) {
    DEFAULT("default", "默认模式", null),
    FAMILIAR("familiar", "熟悉模式", null),
    FRESH("fresh", "新鲜模式", null),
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
    }
}

/** One selectable roaming mode across platforms. The UI mode dropdown shows
 *  [title]; [platform] decides which provider fetches the batch. */
sealed interface RoamingMode {
    val platform: MusicPlatform
    val title: String

    data class Netease(val mode: NeteaseRoamingMode) : RoamingMode {
        override val platform: MusicPlatform = MusicPlatform.NETEASE
        override val title: String = mode.title
    }

    data class Soda(val mode: SodaRoamingMode) : RoamingMode {
        override val platform: MusicPlatform = MusicPlatform.SODA
        override val title: String = mode.title
    }

}

/** Roaming source as shown on the platform switch capsule (iOS two-source). */
enum class RoamingSource(val platform: MusicPlatform, val title: String) {
    NETEASE(MusicPlatform.NETEASE, "网易云音乐"),
    SODA(MusicPlatform.SODA, "汽水音乐"),
    ;

    val toggled: RoamingSource get() = if (this == NETEASE) SODA else NETEASE
}

/**
 * Persisted roaming selection: source + each platform's own remembered mode,
 * so switching source shows that source's mode (iOS RoamingPreferences).
 * Preference keys match iOS (`roaming.source` / `roaming.neteaseMode` /
 * `roaming.sodaMode`) and store the same raw values.
 */
data class RoamingPreferences(
    val source: RoamingSource = RoamingSource.NETEASE,
    val neteaseMode: NeteaseRoamingMode = NeteaseRoamingMode.DEFAULT,
    val sodaMode: SodaRoamingMode = SodaRoamingMode.DEFAULT,
) {
    val currentModeTitle: String
        get() = when (source) {
            RoamingSource.NETEASE -> neteaseMode.title
            RoamingSource.SODA -> sodaMode.title
        }

    val currentMode: RoamingMode
        get() = when (source) {
            RoamingSource.NETEASE -> RoamingMode.Netease(neteaseMode)
            RoamingSource.SODA -> RoamingMode.Soda(sodaMode)
        }

    fun toggledSource(): RoamingPreferences = copy(source = source.toggled)

    /** Set one platform's mode without touching the other's or the source. */
    fun withNeteaseMode(mode: NeteaseRoamingMode): RoamingPreferences =
        copy(neteaseMode = mode)

    fun withSodaMode(mode: SodaRoamingMode): RoamingPreferences =
        copy(sodaMode = mode)
}

class RoamingPreferencesStore(context: Context) {
    private val prefs = context.applicationContext
        .getSharedPreferences("pinely-roaming", Context.MODE_PRIVATE)

    private val _preferences = MutableStateFlow(load())
    val preferences: StateFlow<RoamingPreferences> = _preferences.asStateFlow()

    fun load(): RoamingPreferences {
        var result = RoamingPreferences()
        prefs.getString(KEY_SOURCE, null)?.let { raw ->
            RoamingSource.entries.firstOrNull { it.name.lowercase() == raw }
                ?.let { result = result.copy(source = it) }
        }
        prefs.getString(KEY_NETEASE_MODE, null)?.let { raw ->
            NeteaseRoamingMode.entries.firstOrNull { it.rawValue == raw }
                ?.let { result = result.copy(neteaseMode = it) }
        }
        prefs.getString(KEY_SODA_MODE, null)?.let { raw ->
            SodaRoamingMode.entries.firstOrNull { it.rawValue == raw }
                ?.let { result = result.copy(sodaMode = it) }
        }
        return result
    }

    fun toggleSource() = update(_preferences.value.toggledSource())

    fun setSource(source: RoamingSource) =
        update(_preferences.value.copy(source = source))

    fun setNeteaseMode(mode: NeteaseRoamingMode) =
        update(_preferences.value.withNeteaseMode(mode))

    fun setSodaMode(mode: SodaRoamingMode) =
        update(_preferences.value.withSodaMode(mode))

    private fun update(next: RoamingPreferences) {
        _preferences.value = next
        prefs.edit()
            .putString(KEY_SOURCE, next.source.name.lowercase())
            .putString(KEY_NETEASE_MODE, next.neteaseMode.rawValue)
            .putString(KEY_SODA_MODE, next.sodaMode.rawValue)
            .apply()
    }

    private companion object {
        const val KEY_SOURCE = "roaming.source"
        const val KEY_NETEASE_MODE = "roaming.neteaseMode"
        const val KEY_SODA_MODE = "roaming.sodaMode"
    }
}

/**
 * Batch source for one roaming platform. Implementations:
 * - 网易云： [NeteaseRoamingProvider] in this package (real, weapi).
 * - 汽水： coordinator adapts subtask C's roaming取歌 (mode carries
 *   preference/scene ids above).
 * - QQ: coordinator adapts subtask B's取歌 if/when QQ漫游 exists.
 */
fun interface RoamingBatchProvider {
    suspend fun fetchBatch(mode: RoamingMode): List<Track>
}

/** 网易云私人漫游取歌： `POST /weapi/v1/radio/get {mode}` (iOS personalFM). */
class NeteaseRoamingProvider(
    private val client: NeteaseWebClient,
) : RoamingBatchProvider {
    override suspend fun fetchBatch(mode: RoamingMode): List<Track> {
        val neteaseMode = (mode as? RoamingMode.Netease)?.mode
            ?: NeteaseRoamingMode.DEFAULT
        return personalFm(neteaseMode)
    }

    suspend fun personalFm(mode: NeteaseRoamingMode): List<Track> {
        val resp = client.weapi("/v1/radio/get", mapOf("mode" to mode.rawValue))
        return NeteaseTrackJson.parseArray(resp.optJSONArray("data"))
    }

    /** 不喜欢 / 垃圾桶： only NetEase has a trash endpoint (iOS fmTrash). */
    suspend fun trash(trackId: Long) {
        client.weapi(
            "/radio/trash/add?alg=RT&songId=$trackId&time=25",
            mapOf("songId" to trackId),
        )
    }
}

enum class RoamingPlaybackState { IDLE, LOADING, PLAYING, PAUSED, FAILED }

data class RoamingState(
    val platform: MusicPlatform = MusicPlatform.NETEASE,
    val mode: RoamingMode = RoamingMode.Netease(NeteaseRoamingMode.DEFAULT),
    val playback: RoamingPlaybackState = RoamingPlaybackState.IDLE,
    /** Track handed to the player most recently (null before start). */
    val current: Track? = null,
    /** Buffered upcoming tracks, in play order. */
    val upcoming: List<Track> = emptyList(),
    val errorMessage: String? = null,
) {
    val isActive: Boolean
        get() = playback == RoamingPlaybackState.PLAYING ||
            playback == RoamingPlaybackState.PAUSED ||
            playback == RoamingPlaybackState.LOADING
}

/**
 * Roaming queue engine: owns the upcoming buffer and refills it so playback
 * never runs dry. Mirrors iOS fmAdvance: when the buffer is empty it retries
 * the batch fetch up to 3 times (1s apart); after handing out a track, if
 * fewer than [REFILL_THRESHOLD] remain it prefetches one more batch.
 * A generation ticket drops batches fetched for a superseded source/mode.
 *
 * The engine does not play audio: [start]/[advance] return the track the
 * coordinator's player should play; [pause]/[resume] only flip engine state
 * (the player pauses its own output). Call [onTrackFinished] (or [advance])
 * when the current track ends to get the next one.
 */
class RoamingEngine(
    private val providers: Map<MusicPlatform, RoamingBatchProvider>,
    private val neteaseTrash: (suspend (Long) -> Unit)? = null,
) {
    private val mutex = Mutex()
    private var generation = 0L
    private val recentKeys = ArrayDeque<String>()

    private val _state = MutableStateFlow(RoamingState())
    val state: StateFlow<RoamingState> = _state.asStateFlow()

    /**
     * Start (or restart) roaming on [platform] in [mode]. Drops any buffered
     * tracks from the previous source/mode and returns the first track to
     * play, or null if every fetch attempt failed (state = FAILED).
     */
    suspend fun start(platform: MusicPlatform, mode: RoamingMode): Track? {
        require(mode.platform == platform) {
            "漫游模式 ${mode.title} 不属于平台 ${platform.displayName}"
        }
        RunLog.info("roaming", "漫游开始（${platform.displayName} · ${mode.title}）")
        mutex.withLock {
            generation += 1
            recentKeys.clear()
            _state.value = RoamingState(
                platform = platform,
                mode = mode,
                playback = RoamingPlaybackState.LOADING,
            )
        }
        return advanceInternal()
    }

    /** Start from persisted preferences (default 网易云 / 默认模式）. */
    suspend fun start(preferences: RoamingPreferences): Track? =
        start(preferences.source.platform, preferences.currentMode)

    /**
     * Apply a source/mode change from the roaming page capsules. While
     * roaming is active the upcoming batch is dropped and the next track
     * comes from the new source/mode (iOS applyRoamingPreferences); when
     * idle this only updates the remembered selection and returns null.
     */
    suspend fun applyPreferences(preferences: RoamingPreferences): Track? {
        if (!_state.value.isActive) {
            _state.update {
                it.copy(
                    platform = preferences.source.platform,
                    mode = preferences.currentMode,
                )
            }
            return null
        }
        return start(preferences.source.platform, preferences.currentMode)
    }

    /** Next track to play (user pressed next, or current finished). */
    suspend fun advance(): Track? = advanceInternal()

    /** Alias for the player-end callback; identical to [advance]. */
    suspend fun onTrackFinished(): Track? = advanceInternal()

    /** Fetch and buffer one more batch without consuming the queue.
     *  Returns the tracks actually added (after de-duplication). */
    suspend fun nextBatch(): List<Track> {
        val snapshot = _state.value
        val ticket = generation
        val batch = fetchBatchWithRetry(snapshot.platform, snapshot.mode)
            ?: return emptyList()
        return mutex.withLock {
            if (ticket != generation) return@withLock emptyList()
            val fresh = dedupe(batch)
            _state.update { it.copy(upcoming = it.upcoming + fresh) }
            fresh
        }
    }

    fun pause() {
        _state.update {
            if (it.playback == RoamingPlaybackState.PLAYING) {
                it.copy(playback = RoamingPlaybackState.PAUSED)
            } else {
                it
            }
        }
    }

    fun resume() {
        _state.update {
            if (it.playback == RoamingPlaybackState.PAUSED) {
                it.copy(playback = RoamingPlaybackState.PLAYING)
            } else {
                it
            }
        }
    }

    fun stop() {
        RunLog.info(
            "roaming",
            "漫游停止（${_state.value.platform.displayName} · " +
                "${_state.value.mode.title}）",
        )
        generation += 1
        _state.update {
            it.copy(
                playback = RoamingPlaybackState.IDLE,
                current = null,
                upcoming = emptyList(),
                errorMessage = null,
            )
        }
    }

    /**
     * 不喜欢当前曲： advance first, then report trash (NetEase only; other
     * platforms just move on, as on iOS). Returns the next track to play.
     */
    suspend fun trashCurrent(): Track? {
        val current = _state.value.current
        val platform = _state.value.platform
        val next = advanceInternal()
        if (platform == MusicPlatform.NETEASE && current != null) {
            current.id.toLongOrNull()?.let { id ->
                runCatching { neteaseTrash?.invoke(id) }
                    .onFailure {
                        RunLog.warn("roaming", "漫游不喜欢上报失败：《${current.title}》", it)
                    }
            }
        }
        return next
    }

    private suspend fun advanceInternal(): Track? {
        val ticket = generation
        // Refill synchronously when the buffer is empty (iOS fmAdvance).
        if (_state.value.upcoming.isEmpty()) {
            val snapshot = _state.value
            _state.update { it.copy(playback = RoamingPlaybackState.LOADING) }
            val batch = fetchBatchWithRetry(snapshot.platform, snapshot.mode)
            if (ticket != generation) return null
            if (batch.isNullOrEmpty()) {
                RunLog.error(
                    "roaming",
                    "漫游取歌失败（${snapshot.platform.displayName} · " +
                        "${snapshot.mode.title}）：重试后仍无歌曲，漫游停止",
                )
                _state.update {
                    it.copy(
                        playback = RoamingPlaybackState.FAILED,
                        errorMessage = "获取私人漫游数据失败",
                    )
                }
                return null
            }
            mutex.withLock {
                if (ticket != generation) return null
                _state.update { it.copy(upcoming = dedupe(batch)) }
            }
        }
        val next = mutex.withLock {
            if (ticket != generation) return@withLock null
            val upcoming = _state.value.upcoming
            if (upcoming.isEmpty()) return@withLock null
            val head = upcoming.first()
            remember(head)
            _state.update {
                it.copy(
                    current = head,
                    upcoming = upcoming.drop(1),
                    playback = RoamingPlaybackState.PLAYING,
                    errorMessage = null,
                )
            }
            head
        } ?: return null
        // Keep the buffer warm so the next advance is instant.
        if (_state.value.upcoming.size < REFILL_THRESHOLD) {
            runCatching { nextBatch() }
        }
        return next
    }

    private suspend fun fetchBatchWithRetry(
        platform: MusicPlatform,
        mode: RoamingMode,
    ): List<Track>? {
        val provider = providers[platform]
        if (provider == null) {
            RunLog.error(
                "roaming",
                "漫游取歌失败：${platform.displayName}漫游未接通（${mode.title}）",
            )
            throw NotConnectedException("${platform.displayName}漫游未接通")
        }
        var lastError: Throwable? = null
        repeat(3) { attempt ->
            try {
                val batch = provider.fetchBatch(mode)
                if (batch.isNotEmpty()) {
                    RunLog.info(
                        "roaming",
                        "漫游取歌成功（${platform.displayName} · ${mode.title}）：" +
                            "${batch.size} 首",
                    )
                    return batch
                }
                RunLog.warn(
                    "roaming",
                    "漫游取歌返回空（${platform.displayName} · ${mode.title}，" +
                        "第 ${attempt + 1}/3 次）",
                )
            } catch (error: CancellationException) {
                throw error
            } catch (error: Throwable) {
                lastError = error
                RunLog.warn(
                    "roaming",
                    "漫游取歌失败（${platform.displayName} · ${mode.title}，" +
                        "第 ${attempt + 1}/3 次）",
                    error,
                )
                // A not-connected provider will not heal by retrying.
                if (error is NotConnectedException) throw error
            }
            if (attempt < 2) delay(1_000L)
        }
        if (lastError != null) {
            _state.update {
                it.copy(
                    errorMessage = userFacingMessage(
                        lastError,
                        "漫游暂时取不到歌，请稍后重试",
                    ),
                )
            }
        }
        return null
    }

    /** Drop tracks already played/buffered in this session (bounded memory). */
    private fun dedupe(batch: List<Track>): List<Track> {
        val buffered = _state.value.upcoming.map { it.key }.toSet()
        val currentKey = _state.value.current?.key
        val seen = HashSet<String>()
        return batch.filter { track ->
            track.key != currentKey &&
                track.key !in buffered &&
                track.key !in recentKeys &&
                seen.add(track.key)
        }
    }

    private fun remember(track: Track) {
        recentKeys.addLast(track.key)
        while (recentKeys.size > RECENT_MEMORY) recentKeys.removeFirst()
    }

    companion object {
        /** Prefetch another batch when fewer than this many tracks remain. */
        const val REFILL_THRESHOLD = 2
        private const val RECENT_MEMORY = 100

        /** Engine with only 网易云 wired; coordinator adds QQ/汽水 providers. */
        fun neteaseOnly(client: NeteaseWebClient): RoamingEngine {
            val provider = NeteaseRoamingProvider(client)
            return RoamingEngine(
                providers = mapOf(MusicPlatform.NETEASE to provider),
                neteaseTrash = provider::trash,
            )
        }
    }
}
