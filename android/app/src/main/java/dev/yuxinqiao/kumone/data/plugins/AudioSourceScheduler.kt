package dev.yuxinqiao.kumone.data.plugins

import dev.yuxinqiao.kumone.data.AudioSourceItem
import dev.yuxinqiao.kumone.data.PluginSourcePriority
import dev.yuxinqiao.kumone.data.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Grey-track audio-source scheduler: when a track has no VIP/full stream
 * on its own platform, try the 设置 → 查看音源 sources **in list order**
 * until one yields a playable full track (user rules: a preview is
 * never played, not even from a fallback source; a source that returns
 * a preview or an unplayable stream is skipped immediately for the next
 * one; the track itself is skipped only when every source fails).
 *
 * Shape: every enabled source is asked concurrently and each candidate
 * is validated inside its own attempt (https → preview URL markers →
 * stream probe, see [StreamProbe]), so a preview/dead source is
 * discarded the moment it answers instead of serialising the walk.
 * Selection then honours list order with bounded head-of-line blocking:
 *
 * - The earliest *validated* candidate wins, but earlier sources still
 *   pending only get [headGraceMs] after it is ready — a slow or dead
 *   head source cannot stall an already-good later source.
 * - An *unvalidated* candidate (probe inconclusive: duration unreadable,
 *   probe network error) never beats a validated one at any position,
 *   and is only taken after [unvalidatedWaitMs] with nothing validated,
 *   as a last resort before skipping the track. Definite failures
 *   (preview, 403, empty stream, non-https, timeout, no result) are
 *   discarded outright and never become that fallback.
 * - Budgets: [perSourceTimeoutMs] per resolve, [probeTimeoutMs] per
 *   probe, [totalBudgetMs] for the whole walk. Timeouts are enforced by
 *   abandoning the attempt without joining it, because plugin host
 *   fetches and media probing block threads that ignore cancellation —
 *   joining them would reintroduce exactly the stall being fixed.
 *
 * `onSourceSwitch` fires for the first source at walk start and again
 * for the winner when it differs, so the UI can show 「已切换到 X 音源」
 * (user rule: source switches must be announced).
 */

/** A full-track stream one source resolved. Preview URLs never reach
 *  this type: the scheduler rejects them before returning. */
data class ResolvedStream(
    val url: String,
    /** 查看音源 token of the winning source (`builtin:…` / `plugin:<id>`). */
    val sourceToken: String,
    val displayName: String,
)

/**
 * One leg of the grey-track chain. Implementations: [PluginGreySource]
 * for plugins; the coordinator wraps QQ / 汽水 / pyncmd / 酷狗酷我
 * same-name matching in [LambdaGreySource]. Returning null (or throwing)
 * means "cannot serve this track" and the walk continues.
 */
interface GreySourceProvider {
    val token: String
    val displayName: String
    suspend fun resolve(track: Track, quality: PluginQuality): String?
}

/** Adapter for builtin sources the coordinator already has as lambdas. */
class LambdaGreySource(
    override val token: String,
    override val displayName: String,
    private val block: suspend (Track, PluginQuality) -> String?,
) : GreySourceProvider {
    override suspend fun resolve(track: Track, quality: PluginQuality): String? =
        block(track, quality)
}

/** Plugin leg: enabled state is checked by the scheduler (row switch)
 *  and here (plugin switch) — both must be on, iOS parity. */
class PluginGreySource(
    private val plugin: InstalledPlugin,
    private val runtime: PluginRuntime,
) : GreySourceProvider {
    override val token: String = PluginAudioSources.token(plugin.id)
    override val displayName: String = plugin.manifest.name

    override suspend fun resolve(track: Track, quality: PluginQuality): String? {
        if (!plugin.isEnabled) return null
        if (PluginCapability.AUDIO_SOURCE !in plugin.manifest.capabilities) return null
        return runtime.resolveAudioSource(plugin, track, quality)?.url
    }
}

class AudioSourceScheduler(
    /** Budget for one source's resolve step. Deliberately below
     *  [PluginRuntime]'s 15 s watchdog: a plugin still running at 8 s
     *  is abandoned (its session dropped) rather than allowed to hold
     *  the walk; builtin legs are bounded by the same budget. */
    private val perSourceTimeoutMs: Long = 8_000,
    /** Budget for the whole walk; past it the best ready candidate (if
     *  any) wins and the rest are abandoned. */
    private val totalBudgetMs: Long = 12_000,
    /** How long earlier pending sources may still beat an already
     *  validated later source before the later source wins anyway. */
    private val headGraceMs: Long = 2_000,
    /** How long to keep waiting for a validated source when only an
     *  unvalidated candidate is ready, before taking it as fallback. */
    private val unvalidatedWaitMs: Long = 6_000,
    /** Budget for one stream probe. */
    private val probeTimeoutMs: Long = 2_500,
    /**
     * Optional duration probe (milliseconds) replacing the built-in
     * [StreamProbe]. A returned duration is checked like the built-in
     * one; null / throwing / timing out demotes the candidate to
     * unvalidated last-resort instead of the old fail-open acceptance.
     */
    private val durationProbe: (suspend (String) -> Long?)? = null,
    private val logger: (String) -> Unit = {},
) {
    /** Successful validated matches, keyed by track+quality; streams
     *  expire, so entries live 10 minutes. Unvalidated fallbacks are
     *  never cached — a replay re-walks and may find a validated one. */
    private val matchCache =
        java.util.concurrent.ConcurrentHashMap<String, Pair<Long, ResolvedStream>>()

    private enum class Verdict { VALIDATED, UNVALIDATED }

    /** Completion state of one attempt, polled by [select]. Written by
     *  the attempt coroutine, read by the selection loop. */
    private class AttemptState {
        @Volatile var done: Boolean = false
        @Volatile var candidate: Candidate? = null
    }

    private data class Candidate(
        val index: Int,
        val row: AudioSourceItem,
        val url: String,
        val verdict: Verdict,
        val readyAtMs: Long,
    )

    /**
     * Tries each enabled row of [order] (see class doc for the exact
     * selection rules). [providers] maps 查看音源 tokens to legs; rows
     * without a provider (e.g. a plugin deleted after the list was
     * saved) are skipped. Returns the winning full-track stream, or
     * null when every source failed — the caller then skips the track.
     */
    suspend fun resolve(
        track: Track,
        quality: PluginQuality,
        order: List<AudioSourceItem>,
        providers: Map<String, GreySourceProvider>,
        onSourceSwitch: (AudioSourceItem) -> Unit = {},
        pluginSourcePriority: PluginSourcePriority =
            PluginSourcePriority.AFTER_BUILTIN,
    ): ResolvedStream? {
        val rows = attemptOrder(order, pluginSourcePriority)
            .filter { (it.enabled || it.locked) && providers[it.id] != null }
        if (rows.isEmpty()) return null

        val cacheKey = "${track.key}|$quality"
        matchCache[cacheKey]?.let { (at, cached) ->
            val row = rows.firstOrNull { it.id == cached.sourceToken }
            if (row != null && System.currentTimeMillis() - at < 10 * 60_000L) {
                onSourceSwitch(row)
                return cached
            }
            // Stale, or the winning source was disabled/deleted since:
            // never resurrect it from cache.
            matchCache.remove(cacheKey)
        }

        onSourceSwitch(rows.first())
        val startMs = System.currentTimeMillis()
        val deadlineMs = startMs + totalBudgetMs
        // Detached supervisor scope: attempts are abandoned without
        // joining, so a thread blocked in a plugin fetch or a media
        // probe cannot stall selection. Caller cancellation is handled
        // explicitly below (the supervisor job severs parent linkage).
        val detached = CoroutineScope(currentCoroutineContext() + SupervisorJob())
        val probeSemaphore = Semaphore(MAX_CONCURRENT_PROBES)
        val states = rows.map { AttemptState() }
        val jobs = rows.mapIndexed { index, row ->
            detached.launch {
                try {
                    states[index].candidate = attempt(
                        detached, probeSemaphore, index, row, track, quality, providers,
                    )
                } catch (e: CancellationException) {
                    // Abandoned after selection; nothing to record.
                } catch (e: Exception) {
                    logger("音源失败（${row.name}）：${e.message}")
                } finally {
                    states[index].done = true
                }
            }
        }
        val winner = try {
            select(states, startMs, deadlineMs)
        } catch (e: CancellationException) {
            jobs.forEach { it.cancel() }
            throw e
        }
        jobs.forEach { it.cancel() }
        if (winner == null) {
            logger("灰歌音源链全部失败，跳过歌曲（${track.title}）")
            return null
        }
        val resolved = ResolvedStream(winner.url, winner.row.id, winner.row.name)
        if (winner.verdict == Verdict.VALIDATED) {
            matchCache[cacheKey] = System.currentTimeMillis() to resolved
        } else {
            logger("音源未经验证兜底播放（${winner.row.name}）")
        }
        if (winner.row.id != rows.first().id) {
            onSourceSwitch(winner.row)
        }
        return resolved
    }

    /** One source's full pipeline: resolve → static preview checks →
     *  stream probe. Null means definite failure; the walk moves on
     *  without waiting for anything else from this source. */
    private suspend fun attempt(
        detached: CoroutineScope,
        probeSemaphore: Semaphore,
        index: Int,
        row: AudioSourceItem,
        track: Track,
        quality: PluginQuality,
        providers: Map<String, GreySourceProvider>,
    ): Candidate? {
        val resolveDeferred = detached.async {
            providers.getValue(row.id).resolve(track, quality)
        }
        val rawUrl = try {
            withTimeoutOrNull(perSourceTimeoutMs) { resolveDeferred.await() }
        } catch (e: CancellationException) {
            resolveDeferred.cancel()
            throw e
        } catch (e: Exception) {
            logger("音源失败（${row.name}）：${e.message}")
            return null
        }
        if (rawUrl == null) {
            if (!resolveDeferred.isCompleted) {
                resolveDeferred.cancel()
                logger("音源超时跳过（${row.name}）")
            } else {
                logger("音源无可用结果，跳过（${row.name}）")
            }
            return null
        }
        val url = rawUrl.trim()
        if (url.isEmpty()) return null
        if (!url.startsWith("https://", ignoreCase = true)) {
            logger("音源返回非 https 链接，跳过（${row.name}）")
            return null
        }
        if (PreviewDetector.isPreviewUrl(url)) {
            logger("音源返回试听链接，跳过（${row.name}）")
            return null
        }
        val verdict = probeSemaphore.withPermit {
            probeCandidate(detached, row, track, url)
        } ?: return null
        return Candidate(index, row, url, verdict, System.currentTimeMillis())
    }

    /** Null = definite rejection (preview / dead stream); otherwise
     *  the candidate's verdict. Bounded by [probeTimeoutMs] enforced
     *  by abandonment, since probing blocks threads. */
    private suspend fun probeCandidate(
        detached: CoroutineScope,
        row: AudioSourceItem,
        track: Track,
        url: String,
    ): Verdict? {
        val customProbe = durationProbe
        if (customProbe != null) {
            val probeDeferred = detached.async { customProbe(url) }
            val durationMs = try {
                withTimeoutOrNull(probeTimeoutMs) { probeDeferred.await() }
            } catch (e: CancellationException) {
                probeDeferred.cancel()
                throw e
            } catch (e: Exception) {
                logger("流探测异常，降为兜底（${row.name}）：${e.message}")
                return Verdict.UNVALIDATED
            }
            if (durationMs == null) {
                probeDeferred.cancel()
                return Verdict.UNVALIDATED
            }
            if (PreviewDetector.isPreviewDuration(track.durationMs, durationMs)) {
                logger("音源返回试听时长，跳过（${row.name}）")
                return null
            }
            if (PreviewDetector.isDurationMismatch(track.durationMs, durationMs)) {
                logger("音源时长与原曲不符，跳过（${row.name}）")
                return null
            }
            return if (track.durationMs <= 0 && durationMs <= 65_000) {
                Verdict.UNVALIDATED
            } else {
                Verdict.VALIDATED
            }
        }
        val probeDeferred = detached.async { StreamProbe.probe(url, track.durationMs) }
        val result = try {
            withTimeoutOrNull(probeTimeoutMs) { probeDeferred.await() }
        } catch (e: CancellationException) {
            probeDeferred.cancel()
            throw e
        } catch (e: Exception) {
            logger("流探测异常，降为兜底（${row.name}）：${e.message}")
            return Verdict.UNVALIDATED
        }
        if (result == null) {
            probeDeferred.cancel()
            logger("流探测超时，降为兜底（${row.name}）")
            return Verdict.UNVALIDATED
        }
        return when (result.verdict) {
            StreamProbe.Verdict.REJECTED -> {
                logger("音源流不可用，跳过（${row.name}）：${result.reason}")
                null
            }
            StreamProbe.Verdict.VALIDATED -> Verdict.VALIDATED
            StreamProbe.Verdict.UNVALIDATED -> {
                logger("音源流未验证，降为兜底（${row.name}）：${result.reason}")
                Verdict.UNVALIDATED
            }
        }
    }

    /** Selection loop implementing the class-doc rules. Polls attempt
     *  completion; attempts themselves run fully concurrently. */
    private suspend fun select(
        states: List<AttemptState>,
        startMs: Long,
        deadlineMs: Long,
    ): Candidate? {
        while (true) {
            val now = System.currentTimeMillis()
            val candidates = states.mapNotNull { if (it.done) it.candidate else null }
            val pendingIndices = states.indices.filter { !states[it].done }
            val validated = candidates
                .filter { it.verdict == Verdict.VALIDATED }
                .minByOrNull { it.index }
            if (validated != null) {
                val earlierPending = pendingIndices.any { it < validated.index }
                if (!earlierPending ||
                    now >= validated.readyAtMs + headGraceMs ||
                    now >= deadlineMs
                ) {
                    return validated
                }
            } else {
                val fallback = candidates.minByOrNull { it.index }
                if (fallback != null) {
                    val waitUntil = maxOf(
                        startMs + unvalidatedWaitMs,
                        fallback.readyAtMs + headGraceMs,
                    )
                    if (pendingIndices.isEmpty() || now >= waitUntil || now >= deadlineMs) {
                        return fallback
                    }
                } else if (pendingIndices.isEmpty() || now >= deadlineMs) {
                    return null
                }
            }
            delay(SELECT_POLL_MS)
        }
    }

    companion object {
        private const val MAX_CONCURRENT_PROBES = 6
        private const val SELECT_POLL_MS = 50L

        /**
         * iOS PluginSourcePriority.attemptOrder applied to the 查看音源
         * rows: plugin rows and builtin rows each keep their relative
         * (user-sorted) order, but the two groups swap as a whole —
         * BEFORE_BUILTIN tries every plugin source before any builtin,
         * AFTER_BUILTIN (default) the reverse. The official platform
         * stream is attempted by the caller before this walk either way.
         */
        fun attemptOrder(
            order: List<AudioSourceItem>,
            priority: PluginSourcePriority,
        ): List<AudioSourceItem> {
            val (plugins, builtins) = order.partition {
                PluginAudioSources.isPluginToken(it.id)
            }
            if (plugins.isEmpty() || builtins.isEmpty()) return order
            return if (priority == PluginSourcePriority.BEFORE_BUILTIN) {
                plugins + builtins
            } else {
                builtins + plugins
            }
        }

        /**
         * Builds the provider map for the plugin leg from the manager's
         * current list. The coordinator merges in builtin legs:
         * `providers = AudioSourceScheduler.pluginProviders(manager, runtime) + builtinProviders`
         */
        fun pluginProviders(
            manager: PluginManager,
            runtime: PluginRuntime,
        ): Map<String, GreySourceProvider> =
            manager.plugins.value
                .filter { PluginCapability.AUDIO_SOURCE in it.manifest.capabilities }
                .associate { plugin ->
                    PluginAudioSources.token(plugin.id) to
                        PluginGreySource(plugin, runtime)
                }
    }
}
