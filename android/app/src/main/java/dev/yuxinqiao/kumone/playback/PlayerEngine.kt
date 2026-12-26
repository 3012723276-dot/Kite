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

    val queue: List<Track> get() = queueState
    val currentIndex: Int get() = currentIndexState
    val currentTrack: Track? get() = queueState.getOrNull(currentIndexState)
    val isPlaying: Boolean get() = isPlayingState
    val positionMs: Long get() = positionMsState
    val durationMs: Long get() = durationMsState
    val repeatMode: RepeatMode get() = repeatModeState
    val shuffle: Boolean get() = shuffleState

    /** Resolves a track to a full-track playable URL. Throw to skip the track.
     *  Invoked on Dispatchers.IO; implementations may still switch dispatchers. */
    var resolver: (suspend (Track) -> String)? = null

    /** Called on the main thread each time a track actually starts. */
    var onTrackStarted: ((Track) -> Unit)? = null

    /** Called on the main thread with a user-facing error message. */
    var onError: ((String) -> Unit)? = null

    private var controller: MediaController? = null

    // Bumped on every new play request so a slow resolver result for a track
    // the user already skipped past is discarded instead of hijacking playback.
    private var playGeneration = 0

    private var consecutiveFailures = 0

    private val playerListener = object : Player.Listener {
        override fun onIsPlayingChanged(isPlaying: Boolean) {
            syncPlayingState()
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            syncPlayingState()
            when (playbackState) {
                Player.STATE_READY -> {
                    consecutiveFailures = 0
                    syncPositionAndDuration()
                }
                Player.STATE_ENDED -> onTrackEnded()
                else -> Unit
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            val index = currentIndexState
            if (index < 0) return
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

    /** Releases the controller connection and cancels internal work.
     *  Not part of the UI contract; call from DisposableEffect if convenient. */
    fun release() {
        playGeneration++
        controller?.removeListener(playerListener)
        controller?.release()
        controller = null
        controllerFuture.cancel(true)
        scope.cancel()
    }

    // ---- internals (all called on the main thread) ----

    private suspend fun playAt(index: Int) {
        val track = queueState.getOrNull(index) ?: return
        val generation = ++playGeneration
        currentIndexState = index
        positionMsState = 0L
        durationMsState = track.durationMs

        val resolve = resolver
        if (resolve == null) {
            isPlayingState = false
            onError?.invoke("音源未就绪，无法播放《${track.title}》")
            return
        }

        val url = try {
            withContext(Dispatchers.IO) { resolve(track) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (generation == playGeneration) {
                handleFailure(index, "《${track.title}》播放失败：${e.message ?: "无可用音源"}")
            }
            return
        }
        if (generation != playGeneration) return

        val player = awaitController()
        if (generation != playGeneration) return
        if (player == null) {
            isPlayingState = false
            onError?.invoke("播放服务连接超时，请重试")
            return
        }

        val metadata = MediaMetadata.Builder()
            .setTitle(track.title)
            .setArtist(track.artists)
            .apply {
                if (track.album.isNotBlank()) setAlbumTitle(track.album)
                track.coverUrl?.takeIf { it.isNotBlank() }?.let {
                    setArtworkUri(Uri.parse(it))
                }
            }
            .build()
        val item = MediaItem.Builder()
            .setMediaId(track.key)
            .setUri(url)
            .setMediaMetadata(metadata)
            .build()

        player.setMediaItem(item)
        player.prepare()
        player.play()
        isPlayingState = true
        onTrackStarted?.invoke(track)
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
            currentTrack?.let { onTrackStarted?.invoke(it) }
            return
        }
        val target = nextIndex()
        if (target == null) {
            // End of queue with repeat off: stop on the last track.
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
            isPlayingState = false
            return
        }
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
                }
                delay(POSITION_POLL_MS)
            }
        }
    }

    private companion object {
        const val POSITION_POLL_MS = 250L
        const val CONNECT_POLL_MS = 50L
        const val CONNECT_TIMEOUT_MS = 10_000L
        const val MAX_CONSECUTIVE_FAILURES = 5
        const val RESTART_THRESHOLD_MS = 3_000L
    }
}
