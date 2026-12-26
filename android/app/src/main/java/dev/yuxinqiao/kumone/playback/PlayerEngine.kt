package dev.yuxinqiao.kumone.playback

import android.content.ComponentName
import android.content.Context
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import dev.yuxinqiao.kumone.data.AppSettings
import dev.yuxinqiao.kumone.data.LyricLine
import dev.yuxinqiao.kumone.data.NeteaseRepository
import dev.yuxinqiao.kumone.data.PlatformClients
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

enum class RepeatMode { OFF, ALL, ONE }

/**
 * Pinely Android playback engine (Beta1).
 *
 * The queue lives here, not in ExoPlayer: tracks are resolved to a playable
 * URL one at a time through [resolver] right before playback, so grey /
 * no-VIP tracks can walk the audio-source order inside the resolver and
 * throw when nothing can play the full track. A resolver failure skips to
 * the next track (capped, see [MAX_CONSECUTIVE_FAILURES]).
 *
 * All exposed properties are backed by Compose snapshot state; reading them
 * in a composable subscribes to changes.
 *
 * Note on Dispatchers.Main: only kotlinx-coroutines-core is declared
 * explicitly, but the Android main dispatcher implementation
 * (kotlinx-coroutines-android) arrives transitively via activity-compose /
 * lifecycle, the same way rememberCoroutineScope already works in this app.
 * No new dependency is added for it.
 */
class PlayerEngine(context: Context) {

    private val appContext: Context = context.applicationContext

    // Own scope for next/previous/auto-advance resolving; never GlobalScope.
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    private var queueState by mutableStateOf<List<Track>>(emptyList())
    private var currentIndexState by mutableStateOf(-1)
    private var isPlayingState by mutableStateOf(false)
    private var positionMsState by mutableStateOf(0L)
    private var durationMsState by mutableStateOf(0L)
    private var repeatModeState by mutableStateOf(RepeatMode.OFF)
    private var shuffleState by mutableStateOf(false)

    // 音源匹配中： true while a track is being resolved (original platform
    // first, then the grey-track source walk / a manual plugin switch).
    // The player page shows its matching capsule off this state.
    private var resolvingState by mutableStateOf(false)
    private var resolvingSourceNameState by mutableStateOf<String?>(null)
    private var currentSourceNameState by mutableStateOf<String?>(null)

    val queue: List<Track> get() = queueState
    val currentIndex: Int get() = currentIndexState
    val currentTrack: Track? get() = queueState.getOrNull(currentIndexState)
    val isPlaying: Boolean get() = isPlayingState
    val positionMs: Long get() = positionMsState
    val durationMs: Long get() = durationMsState
    val repeatMode: RepeatMode get() = repeatModeState
    val shuffle: Boolean get() = shuffleState

    /** True while the current track's stream is being matched/resolved. */
    val isResolving: Boolean get() = resolvingState

    /** Source currently being tried, when the resolver reported one. */
    val resolvingSourceName: String? get() = resolvingSourceNameState

    /** Source serving the current track, when known (manual switch). */
    val currentSourceName: String? get() = currentSourceNameState

    /** Resolves a track to a full-track playable URL. Throw to skip the track.
     *  Invoked on Dispatchers.IO; implementations may still switch dispatchers. */
    var resolver: (suspend (Track) -> String)? = null

    /** Called on the main thread each time a track actually starts. */
    var onTrackStarted: ((Track) -> Unit)? = null

    /**
     * Called on the main thread when a play session ends (track
     * finished, user skipped, queue replaced): the track and the
     * ACTUAL seconds listened. This is what QQ/Soda duration+count
     * reporting settles on — without it reportPlayFinish never ran
     * and QQ counts/duration never moved.
     */
    var onTrackFinished: ((Track, Int) -> Unit)? = null

    // Listened-time accounting for the current session: accumulate
    // wall-clock only while actually playing (poll ticks), so pauses
    // and buffering do not inflate reported duration.
    private var sessionTrack: Track? = null
    private var sessionListenedMs = 0L
    private var sessionLastTickMs = 0L

    private fun beginSession(track: Track) {
        sessionTrack = track
        sessionListenedMs = 0L
        sessionLastTickMs = System.currentTimeMillis()
    }

    private fun settleSession() {
        val track = sessionTrack ?: return
        sessionTrack = null
        val seconds = (sessionListenedMs / 1000L).toInt()
        sessionListenedMs = 0L
        if (seconds > 0) onTrackFinished?.invoke(track, seconds)
    }

    /** Called on the main thread with a user-facing error message. */
    var onError: ((String) -> Unit)? = null

    private var controller: MediaController? = null

    // ---- 锁屏歌词 (lock-screen lyrics) ----
    // The switch is read straight from the settings prefs on every poll,
    // so toggling it in 设置 takes effect immediately even while the
    // player page is closed. Lyrics arrive via [updateLyrics] from the
    // player page; if nobody supplied them shortly after a track starts,
    // the engine fetches original-platform lyrics itself (same clients
    // the UI uses) so the lock screen works without opening the page.
    private val settingsPrefs = appContext.getSharedPreferences(
        AppSettings.PREFS_NAME,
        Context.MODE_PRIVATE,
    )
    private var lyricsLines: List<LyricLine> = emptyList()
    private var lyricsTrackKey: String? = null

    // Signature of the metadata last pushed to the session, so the poll
    // only rewrites the media item when the visible line actually changes.
    private var pushedMetadataSignature: String? = null

    private val lyricsClients by lazy {
        PlatformClients.create(appContext, NeteaseRepository(appContext))
    }

    // Bumped on every new play request so a slow resolver result for a track
    // the user already skipped past is discarded instead of hijacking playback.
    private var playGeneration = 0

    /** Next-track stream prefetched while the current song plays, so
     *  切歌 does not wait on resolve/matching. Keyed by track key,
     *  valid 10 minutes (stream URLs expire). */
    private val prefetchedUrls =
        java.util.concurrent.ConcurrentHashMap<String, Pair<Long, String>>()
    @Volatile
    var isPrefetching: Boolean = false
        private set

    private var consecutiveFailures = 0

    // Buffering-stall detection: when the player entered STATE_BUFFERING
    // and whether this episode already produced its one warn.
    private var bufferingSinceMs = 0L
    private var bufferingStallLogged = false

    private val playerListener = object : Player.Listener {
        override fun onIsPlayingChanged(isPlaying: Boolean) {
            syncPlayingState()
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            syncPlayingState()
            when (playbackState) {
                Player.STATE_READY -> {
                    consecutiveFailures = 0
                    bufferingSinceMs = 0L
                    bufferingStallLogged = false
                    syncPositionAndDuration()
                }
                Player.STATE_BUFFERING -> {
                    if (bufferingSinceMs == 0L) {
                        bufferingSinceMs = System.currentTimeMillis()
                        bufferingStallLogged = false
                    }
                }
                Player.STATE_ENDED -> {
                    bufferingSinceMs = 0L
                    onTrackEnded()
                }
                Player.STATE_IDLE -> bufferingSinceMs = 0L
                else -> Unit
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            val index = currentIndexState
            if (index < 0) return
            // The stream itself died (403/expired URL, network, decoder):
            // record code + cause before handleFailure logs the skip.
            // Never the URL — it carries signed query parameters.
            RunLog.error(
                "player",
                "播放器错误（code=${error.errorCode}）：《${currentTrack?.title}》",
                error.cause ?: error,
            )
            scope.launch {
                // Ignore a stale error if the user already moved to another track.
                if (index == currentIndexState) {
                    handleFailure(index, "播放失败：${error.message ?: "未知错误"}")
                }
            }
        }
    }

    // Type is inferred (ListenableFuture<MediaController>) to avoid naming a
    // Guava type that is only a transitive dependency of media3-session.
    private val controllerFuture = MediaController.Builder(
        appContext,
        SessionToken(appContext, ComponentName(appContext, PlaybackService::class.java)),
    ).buildAsync()

    init {
        activeInstance = this
        controllerFuture.addListener(
            {
                runCatching { controllerFuture.get() }
                    .onSuccess { connected ->
                        controller = connected
                        connected.addListener(playerListener)
                        syncPlayingState()
                        syncPositionAndDuration()
                    }
                    .onFailure { error ->
                        RunLog.error("player", "播放服务连接失败", error)
                        onError?.invoke("播放服务连接失败：${error.message ?: "未知错误"}")
                    }
            },
            ContextCompat.getMainExecutor(appContext),
        )
        startPositionPolling()
    }

    /**
     * Replaces the queue and starts playing at [index]. Suspends until the
     * track has been resolved and handed to the player (or skipped on
     * failure). If the MediaController has not connected yet, waits for the
     * connection instead of crashing; gives up with [onError] on timeout.
     */
    suspend fun playQueue(tracks: List<Track>, index: Int) {
        if (tracks.isEmpty()) {
            RunLog.warn("player", "播放队列为空，无法播放")
            onError?.invoke("播放队列为空")
            return
        }
        withContext(Dispatchers.Main) {
            queueState = tracks
            consecutiveFailures = 0
            playAt(index.coerceIn(tracks.indices))
        }
    }

    fun toggle() {
        val player = controller
        if (player == null) {
            RunLog.logThrottled(
                RunLog.Level.WARN, "player", "toggle-no-controller",
                "播放服务未连接，播放/暂停被忽略",
            )
            onError?.invoke("播放服务连接中，请稍后再试")
            return
        }
        if (queueState.isEmpty()) return
        if (currentIndexState !in queueState.indices) {
            scope.launch { playAt(0) }
            return
        }
        if (player.playbackState == Player.STATE_IDLE) {
            // Nothing loaded (e.g. earlier resolve failed): retry current track.
            consecutiveFailures = 0
            scope.launch { playAt(currentIndexState) }
            return
        }
        if (player.playWhenReady && player.playbackState != Player.STATE_ENDED) {
            player.pause()
            isPlayingState = false
        } else {
            if (player.playbackState == Player.STATE_ENDED) {
                player.seekTo(0L)
                positionMsState = 0L
            }
            player.play()
            isPlayingState = true
        }
    }

    fun next() {
        if (queueState.isEmpty()) return
        val target = nextIndex() ?: return
        consecutiveFailures = 0
        scope.launch { playAt(target) }
    }

    fun previous() {
        if (queueState.isEmpty()) return
        // Standard player behaviour: well into a track, "previous" restarts it.
        val player = controller
        if (player != null && positionMsState > RESTART_THRESHOLD_MS &&
            currentIndexState in queueState.indices
        ) {
            player.seekTo(0L)
            positionMsState = 0L
            if (!player.playWhenReady) {
                player.play()
                isPlayingState = true
            }
            return
        }
        val target = when {
            shuffleState && queueState.size > 1 -> randomIndexExcept(currentIndexState)
            currentIndexState > 0 -> currentIndexState - 1
            repeatModeState == RepeatMode.ALL && queueState.isNotEmpty() ->
                queueState.lastIndex
            else -> 0
        }
        consecutiveFailures = 0
        scope.launch { playAt(target) }
    }

    fun seekTo(ms: Long) {
        val target = ms.coerceAtLeast(0L)
        controller?.seekTo(target)
        positionMsState = target
        refreshLockScreenLyrics()
    }

    fun cycleRepeatMode() {
        repeatModeState = when (repeatModeState) {
            RepeatMode.OFF -> RepeatMode.ALL
            RepeatMode.ALL -> RepeatMode.ONE
            RepeatMode.ONE -> RepeatMode.OFF
        }
    }

    fun toggleShuffle() {
        shuffleState = !shuffleState
    }

    /**
     * Hands the engine the current track's lyrics for 锁屏歌词. The player
     * page calls this whenever its lyrics change; lines for a track that
     * is no longer current are ignored. Passing an empty list for the
     * current track withdraws the lock-screen line (artist name returns).
     */
    fun updateLyrics(trackKey: String, lines: List<LyricLine>) {
        if (currentTrack?.key != trackKey) return
        lyricsTrackKey = trackKey
        lyricsLines = lines
        refreshLockScreenLyrics()
    }

    /**
     * Resolver-side progress report for the 音源匹配中 UI: call with the
     * source name each time the grey-track walk tries a source (the
     * scheduler's `onSourceSwitch`), and with null when it settles.
     * [isResolving] itself is owned by the engine around the resolver.
     */
    fun notifySourceMatching(sourceName: String?) {
        resolvingSourceNameState = sourceName
        if (sourceName != null) resolvingState = true
    }

    /** Records which source ended up serving the current track. */
    fun reportCurrentSource(sourceName: String?) {
        currentSourceNameState = sourceName
    }

    /**
     * Manual source switch （播放页更多菜单 → 插件音源）: re-resolves the
     * current track through [forcedResolver] only and restarts it from
     * that stream. The queue and current index are untouched. If the
     * forced source cannot serve the track, the song that was playing
     * keeps playing and [onError] reports it — a manual switch never
     * skips to the next track.
     */
    fun replayCurrentWith(
        sourceName: String,
        forcedResolver: suspend (Track) -> String,
    ) {
        val index = currentIndexState
        if (index !in queueState.indices) {
            RunLog.warn("player", "手动切换音源失败：当前没有正在播放的歌曲")
            onError?.invoke("当前没有正在播放的歌曲")
            return
        }
        scope.launch {
            playAt(index, forcedSourceName = sourceName, forcedResolver = forcedResolver)
        }
    }

    /** Releases the controller connection and cancels internal work.
     *  Not part of the UI contract; call from DisposableEffect if convenient. */
    fun release() {
        if (activeInstance === this) activeInstance = null
        playGeneration++
        controller?.removeListener(playerListener)
        controller?.release()
        controller = null
        controllerFuture.cancel(true)
        scope.cancel()
    }

    // ---- internals (all called on the main thread) ----

    private suspend fun playAt(
        index: Int,
        forcedSourceName: String? = null,
        forcedResolver: (suspend (Track) -> String)? = null,
    ) {
        val track = queueState.getOrNull(index) ?: return
        val generation = ++playGeneration
        val forced = forcedResolver != null
        currentIndexState = index
        if (!forced) {
            // Switching away ends the previous session: settle its
            // listened seconds for platform reporting first.
            settleSession()
            // A manual source switch keeps the old stream (and its
            // position) until the new one is ready, so a failed switch
            // does not interrupt the song.
            positionMsState = 0L
            durationMsState = track.durationMs
            currentSourceNameState = null
            if (lyricsTrackKey != track.key) {
                lyricsTrackKey = null
                lyricsLines = emptyList()
            }
            pushedMetadataSignature = null
            // 切歌立即停旧声：新歌解析/匹配期间上一首不能继续唱。
            controller?.let { player ->
                player.pause()
                player.stop()
                player.clearMediaItems()
            }
            isPlayingState = false
        }

        if (forced) {
            RunLog.info(
                "player",
                "手动切换音源解析（${forcedSourceName ?: "未知音源"}）：《${track.title}》",
            )
        } else {
            RunLog.info(
                "player",
                "开始解析播放地址：《${track.title}》- ${track.artists}" +
                    "（${track.platform.displayName}，队列 ${index + 1}/${queueState.size}）",
            )
        }
        val resolve = forcedResolver ?: resolver
        if (resolve == null) {
            RunLog.error("player", "音源未就绪，无法播放《${track.title}》")
            isPlayingState = false
            onError?.invoke("音源未就绪，无法播放《${track.title}》")
            return
        }

        resolvingState = true
        resolvingSourceNameState = forcedSourceName
        val resolveStartMs = System.currentTimeMillis()
        var fromPrefetch = false
        val url = try {
            val cached = if (forced) null else prefetchedUrls.remove(track.key)
                ?.takeIf { System.currentTimeMillis() - it.first < 10 * 60_000L }
                ?.second
            if (cached != null) fromPrefetch = true
            cached ?: withContext(Dispatchers.IO) { resolve(track) }
        } catch (e: CancellationException) {
            if (generation == playGeneration) {
                resolvingState = false
                resolvingSourceNameState = null
            }
            throw e
        } catch (e: Exception) {
            if (generation == playGeneration) {
                resolvingState = false
                resolvingSourceNameState = null
                if (forced) {
                    RunLog.warn(
                        "player",
                        "手动切换音源失败（${forcedSourceName ?: "未知音源"}）：" +
                            "《${track.title}》，继续用原来的音源" +
                            "（耗时 ${System.currentTimeMillis() - resolveStartMs}ms）",
                        e,
                    )
                    onError?.invoke(
                        "${forcedSourceName ?: "这个音源"}没能播这首歌，还在用原来的音源",
                    )
                } else {
                    handleFailure(
                        index,
                        "《${track.title}》播放失败：${e.message ?: "无可用音源"}",
                    )
                }
            }
            return
        }
        if (generation != playGeneration) return
        resolvingState = false
        resolvingSourceNameState = null
        RunLog.info(
            "player",
            "播放地址解析成功：《${track.title}》" +
                (if (fromPrefetch) "（预取命中）" else "") +
                "，耗时 ${System.currentTimeMillis() - resolveStartMs}ms",
        )

        val player = awaitController()
        if (generation != playGeneration) return
        if (player == null) {
            RunLog.error("player", "播放服务连接超时：《${track.title}》未开始播放")
            isPlayingState = false
            onError?.invoke("播放服务连接超时，请重试")
            return
        }

        val item = MediaItem.Builder()
            .setMediaId(track.key)
            .setUri(url)
            .setMediaMetadata(buildMetadata(track, lyricLine = null))
            .build()

        player.setMediaItem(item)
        player.prepare()
        player.play()
        isPlayingState = true
        positionMsState = 0L
        durationMsState = track.durationMs
        pushedMetadataSignature = metadataSignature(track, lyricLine = null)
        if (forced) {
            currentSourceNameState = forcedSourceName
        }
        if (!forced) beginSession(track)
        onTrackStarted?.invoke(track)
        prefetchNext(index)
        scheduleLockScreenLyricsFetch(track)
        refreshLockScreenLyrics()
    }

    private fun prefetchNext(currentIndex: Int) {
        val resolve = resolver ?: return
        val next = nextIndex() ?: return
        if (next == currentIndex) return
        val track = queueState.getOrNull(next) ?: return
        if (prefetchedUrls.containsKey(track.key)) return
        scope.launch {
            isPrefetching = true
            try {
                val url = withContext(Dispatchers.IO) { resolve(track) }
                prefetchedUrls[track.key] = System.currentTimeMillis() to url
            } catch (e: Exception) {
                // Prefetch failure stays off-screen (the real play
                // retries and logs then), but it belongs in the log:
                // it is often the first sign a source chain is dead.
                RunLog.logThrottled(
                    RunLog.Level.WARN, "player", "prefetch",
                    "下一首预取解析失败：《${track.title}》，切歌时重试", e,
                )
            } finally {
                isPrefetching = false
            }
        }
    }

    // ---- 锁屏歌词 metadata ----

    private fun lockScreenLyricsEnabled(): Boolean = settingsPrefs.getBoolean(
        AppSettings.KEY_LOCK_SCREEN_LYRICS,
        true,
    )

    private fun metadataSignature(track: Track, lyricLine: String?): String =
        "${track.key}|${lyricLine.orEmpty()}"

    /**
     * Session metadata for [track]. With 锁屏歌词 on and a current line,
     * the title carries 「歌名 — 歌手」 and the artist/subtitle slots carry
     * the lyric line (the Android media notification's second line is the
     * artist, same trick iOS uses on the lock-screen card); otherwise the
     * plain title / artist pair. Album and artwork always ride along.
     */
    private fun buildMetadata(track: Track, lyricLine: String?): MediaMetadata =
        MediaMetadata.Builder()
            .setTitle(
                if (lyricLine != null && track.artists.isNotBlank()) {
                    "${track.title} — ${track.artists}"
                } else {
                    track.title
                },
            )
            .setArtist(lyricLine ?: track.artists)
            .apply {
                if (lyricLine != null) {
                    setSubtitle(lyricLine)
                    setDescription(lyricLine)
                }
                if (track.album.isNotBlank()) setAlbumTitle(track.album)
                track.coverUrl?.takeIf { it.isNotBlank() }?.let {
                    setArtworkUri(Uri.parse(it))
                }
            }
            .build()

    /**
     * Pushes the current lyric line (or, when the switch is off / no line
     * is active, the artist name) into the MediaSession metadata.
     * Signature-gated: called from the 250 ms poll, it only rewrites the
     * media item when the visible line actually changes. Replacing the
     * item with the same URI keeps playback position (media3 reuses the
     * source); the position is also re-asserted if it visibly drifted.
     */
    private fun refreshLockScreenLyrics() {
        val player = controller ?: return
        val track = currentTrack ?: return
        if (player.currentMediaItem?.mediaId != track.key) return
        val lyricLine = if (lockScreenLyricsEnabled() && lyricsTrackKey == track.key) {
            val position = player.currentPosition.coerceAtLeast(0L) + LYRIC_LEAD_MS
            lyricsLines.lastOrNull { it.timeMs <= position }
                ?.text?.trim()?.takeIf { it.isNotEmpty() }
        } else {
            null
        }
        val signature = metadataSignature(track, lyricLine)
        if (signature == pushedMetadataSignature) return
        val currentItem = player.currentMediaItem ?: return
        val positionBefore = player.currentPosition.coerceAtLeast(0L)
        val updated = currentItem.buildUpon()
            .setMediaMetadata(buildMetadata(track, lyricLine))
            .build()
        runCatching {
            player.replaceMediaItem(player.currentMediaItemIndex, updated)
        }.onSuccess {
            pushedMetadataSignature = signature
            // Belt and braces: if the replace ever restarted the item,
            // put the playhead back where it was.
            val positionAfter = player.currentPosition.coerceAtLeast(0L)
            if (positionBefore > 1_000L && positionAfter < positionBefore - 1_000L) {
                player.seekTo(positionBefore)
            }
        }
    }

    /**
     * If the player page has not supplied lyrics shortly after a track
     * starts, fetch original-platform lyrics here so 锁屏歌词 works from
     * the mini player / background too. The grace delay lets the UI's
     * own fetch win and avoids a duplicate request in the common case.
     */
    private fun scheduleLockScreenLyricsFetch(track: Track) {
        if (!lockScreenLyricsEnabled()) return
        if (lyricsTrackKey == track.key && lyricsLines.isNotEmpty()) return
        scope.launch {
            delay(LOCK_LYRICS_FETCH_GRACE_MS)
            if (currentTrack?.key != track.key) return@launch
            if (lyricsTrackKey == track.key && lyricsLines.isNotEmpty()) return@launch
            if (!lockScreenLyricsEnabled()) return@launch
            val client = lyricsClients[track.platform] ?: return@launch
            val lines = runCatching { client.lyrics(track) }
                .getOrDefault(emptyList())
            if (lines.isNotEmpty() && currentTrack?.key == track.key) {
                lyricsTrackKey = track.key
                lyricsLines = lines
                refreshLockScreenLyrics()
            }
        }
    }

    /** Waits (without blocking) for the async MediaController connection. */
    private suspend fun awaitController(): MediaController? {
        var waitedMs = 0L
        while (controller == null && waitedMs < CONNECT_TIMEOUT_MS) {
            delay(CONNECT_POLL_MS)
            waitedMs += CONNECT_POLL_MS
        }
        return controller
    }

    private fun onTrackEnded() {
        val index = currentIndexState
        if (index !in queueState.indices) {
            isPlayingState = false
            return
        }
        if (repeatModeState == RepeatMode.ONE) {
            val player = controller ?: return
            player.seekTo(0L)
            player.play()
            positionMsState = 0L
            isPlayingState = true
            settleSession()
            currentTrack?.let { beginSession(it); onTrackStarted?.invoke(it) }
            return
        }
        val target = nextIndex()
        if (target == null) {
            // End of queue with repeat off: stop on the last track.
            RunLog.info("player", "队列播放完毕")
            settleSession()
            isPlayingState = false
            positionMsState = durationMsState
            return
        }
        scope.launch { playAt(target) }
    }

    /** Next index honouring shuffle/repeat, or null when playback should stop.
     *  Manual next ignores repeat-one (it still moves on), and at the end of
     *  the queue only wraps when repeat-all is on. */
    private fun nextIndex(): Int? {
        val size = queueState.size
        if (size == 0) return null
        if (shuffleState && size > 1) return randomIndexExcept(currentIndexState)
        val next = currentIndexState + 1
        return when {
            next < size -> next
            repeatModeState == RepeatMode.ALL -> 0
            // Single-track queue, auto-advance with repeat-one is handled in
            // onTrackEnded before reaching here; manual next does nothing.
            else -> null
        }
    }

    private fun randomIndexExcept(except: Int): Int {
        val size = queueState.size
        if (size <= 1) return 0
        var candidate = except
        while (candidate == except) {
            candidate = (0 until size).random()
        }
        return candidate
    }

    /** Resolver/player failure: report, then skip ahead (never repeat-one the
     *  failing track). Stops after [MAX_CONSECUTIVE_FAILURES] in a row so a
     *  dead queue cannot spin forever. */
    private suspend fun handleFailure(failedIndex: Int, message: String) {
        onError?.invoke(message)
        consecutiveFailures++
        if (consecutiveFailures >= MAX_CONSECUTIVE_FAILURES) {
            RunLog.error(
                "player",
                "连续 $consecutiveFailures 首歌曲播放失败，已停止播放。最后一首：$message",
            )
            isPlayingState = false
            controller?.pause()
            onError?.invoke("连续多首歌曲播放失败，已停止")
            return
        }
        val size = queueState.size
        if (size == 0) {
            isPlayingState = false
            return
        }
        val target = when {
            shuffleState && size > 1 -> randomIndexExcept(failedIndex)
            failedIndex + 1 < size -> failedIndex + 1
            repeatModeState == RepeatMode.ALL -> 0
            else -> null
        }
        if (target == null) {
            RunLog.error(
                "player",
                "播放失败且队列已无下一首，停止播放：$message" +
                    "（连续失败 $consecutiveFailures/$MAX_CONSECUTIVE_FAILURES）",
            )
            isPlayingState = false
            return
        }
        RunLog.error(
            "player",
            "播放失败，跳到下一首《${queueState.getOrNull(target)?.title}》：$message" +
                "（连续失败 $consecutiveFailures/$MAX_CONSECUTIVE_FAILURES）",
        )
        playAt(target)
    }

    /** isPlaying reflects user intent (playWhenReady), so the UI does not
     *  flicker to "paused" while a track is buffering. */
    private fun syncPlayingState() {
        val player = controller ?: return
        isPlayingState = player.playWhenReady &&
            player.playbackState != Player.STATE_ENDED &&
            player.playbackState != Player.STATE_IDLE
    }

    private fun syncPositionAndDuration() {
        val player = controller ?: return
        positionMsState = player.currentPosition.coerceAtLeast(0L)
        val playerDuration = player.duration
        durationMsState = if (playerDuration != C.TIME_UNSET && playerDuration > 0L) {
            playerDuration
        } else {
            currentTrack?.durationMs ?: 0L
        }
    }

    private fun startPositionPolling() {
        scope.launch {
            while (isActive) {
                if (controller != null) {
                    syncPositionAndDuration()
                    syncPlayingState()
                    // One warn per buffering episode past the stall
                    // threshold: a stream that keeps rebuffering is
                    // usually a dying CDN link or a throttled source.
                    val bufferingForMs = if (bufferingSinceMs > 0L) {
                        System.currentTimeMillis() - bufferingSinceMs
                    } else {
                        0L
                    }
                    if (bufferingForMs >= BUFFERING_STALL_MS &&
                        !bufferingStallLogged
                    ) {
                        bufferingStallLogged = true
                        RunLog.warn(
                            "player",
                            "缓冲卡顿：《${currentTrack?.title}》已缓冲 " +
                                "${bufferingForMs / 1000}s 仍未就绪",
                        )
                    }
                    // Listened-time tick: only while really playing.
                    val nowMs = System.currentTimeMillis()
                    if (sessionTrack != null) {
                        if (controller?.isPlaying == true &&
                            sessionLastTickMs > 0L
                        ) {
                            sessionListenedMs +=
                                (nowMs - sessionLastTickMs).coerceIn(0L, 1000L)
                        }
                        sessionLastTickMs = nowMs
                    }
                    // 锁屏歌词 line follows the playhead (signature-gated,
                    // and reads the settings switch live each poll).
                    refreshLockScreenLyrics()
                }
                delay(POSITION_POLL_MS)
            }
        }
    }

    companion object {
        /**
         * The live engine, for player-page components that are not handed
         * it through their signature (more-menu plugin switch, matching
         * capsule, album overlay play). Set on init, cleared on release.
         */
        var activeInstance: PlayerEngine? = null
            private set

        private const val POSITION_POLL_MS = 250L
        private const val CONNECT_POLL_MS = 50L
        private const val CONNECT_TIMEOUT_MS = 10_000L
        private const val MAX_CONSECUTIVE_FAILURES = 5
        private const val RESTART_THRESHOLD_MS = 3_000L
        private const val BUFFERING_STALL_MS = 5_000L

        // Slight lead so the lock-screen line flips just before it is
        // sung, absorbing system render latency (iOS uses 0.35 s).
        private const val LYRIC_LEAD_MS = 350L
        private const val LOCK_LYRICS_FETCH_GRACE_MS = 2_000L
    }
}
