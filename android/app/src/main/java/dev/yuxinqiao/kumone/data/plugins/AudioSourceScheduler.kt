package dev.yuxinqiao.kumone.data.plugins

import dev.yuxinqiao.kumone.data.AudioSourceItem
import dev.yuxinqiao.kumone.data.RunLog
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
    private val perSourceTimeoutMs: Long = 6_000,
    /** Budget for the whole walk; past it the best ready candidate (if
     *  any) wins and the rest are abandoned. */
    private val totalBudgetMs: Long = 9_000,
    /** How long earlier pending sources may still beat an already
     *  validated later source before the later source wins anyway. */
    private val headGraceMs: Long = 700,
    /** How long to keep waiting for a validated source when only an
     *  unvalidated candidate is ready, before taking it as fallback. */
    private val unvalidatedWaitMs: Long = 3_000,
    /** Budget for one stream probe. */
    private val probeTimeoutMs: Long = 1_800,
    /**
     * Optional duration probe (milliseconds) replacing the built-in
     * [StreamProbe]. A returned duration is checked like the built-in
     * one; null / throwing / timing out demotes the candidate to
     * unvalidated last-resort instead of the old fail-open acceptance.
     */
    private val durationProbe: (suspend (String) -> Long?)? = null,
    /** Run-log sink with level: source failures / preview skips /
     *  timeouts are WARN, the whole chain failing is ERROR. */
    private val logger: (RunLog.Level, String) -> Unit = { _, _ -> },
) {
    /** Validated matches live in the companion object (process-wide):
     *  this scheduler is remember{}ed by the UI, and an instance cache
     *  was dropped on every Activity recreation, forcing a full
     *  re-walk. See companion [matchCache]. */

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
    ): ResolvedStream? {
        // Order is exactly the 设置 → 查看音源 list order; there is no
        // separate plugin/builtin priority setting.
        val rows = order
            .filter { (it.enabled || it.locked) && providers[it.id] != null }
        if (rows.isEmpty()) {
            logger(
                RunLog.Level.WARN,
                "没有可用的音源（查看音源全关或无对应插件），跳过歌曲（${track.title}）",
            )
            return null
        }

        // Source order is part of the key: reordering 查看音源 must
        // not resurrect the old order's winner from cache.
        val cacheKey = "${track.key}|$quality|" +
            rows.joinToString(",") { it.id }
        matchCache[cacheKey]?.let { (at, cached) ->
            val row = rows.firstOrNull { it.id == cached.sourceToken }
            if (row != null && System.currentTimeMillis() - at < 10 * 60_000L) {
                logger(
                    RunLog.Level.INFO,
                    "音源匹配缓存命中（${row.name}，" +
                        "${(System.currentTimeMillis() - at) / 1000}s 前验证）：${track.title}",
                )
                onSourceSwitch(row)
                return cached
            }
            // Stale, or the winning source was disabled/deleted since:
            // never resurrect it from cache.
            matchCache.remove(cacheKey)
        }

        onSourceSwitch(rows.first())
        logger(
            RunLog.Level.INFO,
            "音源匹配开始：《${track.title}》共 ${rows.size} 个音源" +
                "（${rows.joinToString("→") { it.name }}）",
        )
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
                    logger(RunLog.Level.WARN, "音源失败（${row.name}）：${e.message}")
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
        // Sources still pending when selection settled were abandoned,
        // not failed — say so, or the log shows a source that was
        // tried and then never heard from again.
        states.forEachIndexed { index, state ->
            if (!state.done) {
                logger(
                    RunLog.Level.INFO,
                    "音源未在预算内返回，已放弃（${rows[index].name}，" +
                        "已等 ${System.currentTimeMillis() - startMs}ms）",
                )
            }
        }
        val walkMs = System.currentTimeMillis() - startMs
        if (winner == null) {
            logger(
                RunLog.Level.ERROR,
                "灰歌音源链全部失败，跳过歌曲（${track.title}，整链耗时 ${walkMs}ms）",
            )
            return null
        }
        val resolved = ResolvedStream(winner.url, winner.row.id, winner.row.name)
        if (winner.verdict == Verdict.VALIDATED) {
            logger(
                RunLog.Level.INFO,
                "音源匹配成功（${winner.row.name}，该源耗时 " +
                    "${winner.readyAtMs - startMs}ms，整链 ${walkMs}ms）：" +
                    "${track.title} - ${track.artists}",
            )
            matchCache[cacheKey] = System.currentTimeMillis() to resolved
        } else {
            logger(
                RunLog.Level.WARN,
                "音源未经验证兜底播放（${winner.row.name}，整链耗时 ${walkMs}ms）",
            )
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
        val attemptStartMs = System.currentTimeMillis()
        fun elapsedMs(): Long = System.currentTimeMillis() - attemptStartMs
        val resolveDeferred = detached.async {
            providers.getValue(row.id).resolve(track, quality)
        }
        val rawUrl = try {
            withTimeoutOrNull(perSourceTimeoutMs) { resolveDeferred.await() }
        } catch (e: CancellationException) {
            resolveDeferred.cancel()
            throw e
        } catch (e: Exception) {
            logger(
                RunLog.Level.WARN,
                "音源失败（${row.name}，耗时 ${elapsedMs()}ms）：${e.message}",
            )
            return null
        }
        if (rawUrl == null) {
            if (!resolveDeferred.isCompleted) {
                resolveDeferred.cancel()
                logger(
                    RunLog.Level.WARN,
                    "音源超时跳过（${row.name}，超过 ${perSourceTimeoutMs}ms 未返回）",
                )
            } else {
                logger(
                    RunLog.Level.WARN,
                    "音源无可用结果，跳过（${row.name}，耗时 ${elapsedMs()}ms）",
                )
            }
            return null
        }
        val trimmed = rawUrl.trim()
        if (trimmed.isEmpty()) {
            logger(
                RunLog.Level.WARN,
                "音源返回空链接，跳过（${row.name}，耗时 ${elapsedMs()}ms）",
            )
            return null
        }
        // Upgrade http -> https instead of discarding (iOS does the
        // same for NetEase CDN links; cleartext is blocked app-wide,
        // so an http stream could never play as-is). A source that
        // only spoke http was rejected outright before, so this can
        // only rescue; the probe still validates the https result.
        val url = when {
            trimmed.startsWith("https://", ignoreCase = true) -> trimmed
            trimmed.startsWith("http://", ignoreCase = true) ->
                "https://" + trimmed.substring("http://".length)
            else -> {
                logger(
                    RunLog.Level.WARN,
                    "音源返回非 http(s) 链接，跳过（${row.name}，耗时 ${elapsedMs()}ms）",
                )
                return null
            }
        }
        if (PreviewDetector.isPreviewUrl(url)) {
            logger(
                RunLog.Level.WARN,
                "音源返回试听链接，跳过（${row.name}，耗时 ${elapsedMs()}ms）",
            )
            return null
        }
        val (verdict, reason) = probeSemaphore.withPermit {
            probeCandidate(detached, row, track, url, attemptStartMs)
        } ?: return null
        logger(
            RunLog.Level.INFO,
            "音源可用（${row.name}，" +
                (if (verdict == Verdict.VALIDATED) "验证通过" else "未验证兜底") +
                "，耗时 ${elapsedMs()}ms）：$reason",
        )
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
        attemptStartMs: Long,
    ): Pair<Verdict, String>? {
        fun elapsedMs(): Long = System.currentTimeMillis() - attemptStartMs
        val customProbe = durationProbe
        if (customProbe != null) {
            val probeDeferred = detached.async { customProbe(url) }
            val durationMs = try {
                withTimeoutOrNull(probeTimeoutMs) { probeDeferred.await() }
            } catch (e: CancellationException) {
                probeDeferred.cancel()
                throw e
            } catch (e: Exception) {
                logger(
                    RunLog.Level.WARN,
                    "流探测异常，降为兜底（${row.name}，耗时 ${elapsedMs()}ms）：${e.message}",
                )
                return Verdict.UNVALIDATED to "流探测异常：${e.message}"
            }
            if (durationMs == null) {
                probeDeferred.cancel()
                logger(
                    RunLog.Level.WARN,
                    "流探测无时长结果，降为兜底（${row.name}，耗时 ${elapsedMs()}ms）",
                )
                return Verdict.UNVALIDATED to "流探测无时长结果"
            }
            if (PreviewDetector.isPreviewDuration(track.durationMs, durationMs)) {
                logger(
                    RunLog.Level.WARN,
                    "音源返回试听时长，跳过（${row.name}，流时长 ${durationMs / 1000}s / " +
                        "原曲 ${track.durationMs / 1000}s，耗时 ${elapsedMs()}ms）",
                )
                return null
            }
            if (PreviewDetector.isDurationMismatch(track.durationMs, durationMs)) {
                logger(
                    RunLog.Level.WARN,
                    "音源时长与原曲不符，跳过（${row.name}，流时长 ${durationMs / 1000}s / " +
                        "原曲 ${track.durationMs / 1000}s，耗时 ${elapsedMs()}ms）",
                )
                return null
            }
            return if (track.durationMs <= 0 && durationMs <= 65_000) {
                Verdict.UNVALIDATED to "原曲时长未知，流时长 ${durationMs / 1000}s 无法确认整曲"
            } else {
                Verdict.VALIDATED to "流时长 ${durationMs / 1000}s 与原曲相符"
            }
        }
        val probeDeferred = detached.async { StreamProbe.probe(url, track.durationMs) }
        val result = try {
            withTimeoutOrNull(probeTimeoutMs) { probeDeferred.await() }
        } catch (e: CancellationException) {
            probeDeferred.cancel()
            throw e
        } catch (e: Exception) {
            logger(
                RunLog.Level.WARN,
                "流探测异常，降为兜底（${row.name}，耗时 ${elapsedMs()}ms）：${e.message}",
            )
            return Verdict.UNVALIDATED to "流探测异常：${e.message}"
        }
        if (result == null) {
            probeDeferred.cancel()
            logger(
                RunLog.Level.WARN,
                "流探测超时，降为兜底（${row.name}，超过 ${probeTimeoutMs}ms）",
            )
            return Verdict.UNVALIDATED to "流探测超时"
        }
        return when (result.verdict) {
            StreamProbe.Verdict.REJECTED -> {
                logger(
                    RunLog.Level.WARN,
                    "音源流不可用，跳过（${row.name}，耗时 ${elapsedMs()}ms）：${result.reason}",
                )
                null
            }
            StreamProbe.Verdict.VALIDATED -> Verdict.VALIDATED to result.reason
            StreamProbe.Verdict.UNVALIDATED -> {
                logger(
                    RunLog.Level.WARN,
                    "音源流未验证，降为兜底（${row.name}，耗时 ${elapsedMs()}ms）：${result.reason}",
                )
                Verdict.UNVALIDATED to result.reason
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
        /** Validated matches, keyed by track+quality+source order;
         *  streams expire, so entries live 10 minutes. Unvalidated
         *  fallbacks are never cached — a replay re-walks and may
         *  find a validated one. Process-wide (see class note). */
        private val matchCache =
            java.util.concurrent.ConcurrentHashMap<String, Pair<Long, ResolvedStream>>()

        private const val MAX_CONCURRENT_PROBES = 6
        private const val SELECT_POLL_MS = 50L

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
