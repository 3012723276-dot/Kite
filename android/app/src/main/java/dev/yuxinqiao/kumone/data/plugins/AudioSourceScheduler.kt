package dev.yuxinqiao.kumone.data.plugins

import dev.yuxinqiao.kumone.data.AudioSourceItem
import dev.yuxinqiao.kumone.data.PluginSourcePriority
import dev.yuxinqiao.kumone.data.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Grey-track audio-source scheduler: when a track has no VIP/full stream
 * on its own platform, walk the 设置 → 查看音源 list **in order** and try
 * each enabled source until one returns a full-track URL (user rule:
 * never play a preview, not even from a fallback source; only when every
 * source fails does the player skip the track).
 *
 * This is the sequential shape the user asked for on Android. iOS
 * `UnblockService` asks concurrently and collects in order under an 8 s
 * budget; the observable contract is the same (first success in list
 * order wins), sequential just trades latency for predictability and
 * fewer wasted requests. Per-source and total budgets bound the walk.
 *
 * PlayerEngine entry point (coordinator wiring): inside the resolver,
 * when the original platform cannot serve the full track —
 * ```
 * val resolved = scheduler.resolve(
 *     track = track,
 *     quality = quality,
 *     order = localStore.audioSources(),
 *     providers = providers,           // token -> GreySourceProvider
 *     onSourceSwitch = { row -> showSourceToast(row.name) },
 * )
 * if (resolved == null) throw …        // engine skips to next track
 * else play(resolved.url)
 * ```
 * `onSourceSwitch` fires before each attempt so the UI can show
 * 「已切换到 X 音源」 (user rule: source switches must be announced).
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
    /** Budget for one source attempt. Must stay above [PluginRuntime]'s
     *  15 s watchdog so a wedged plugin is abandoned by the runtime
     *  (context dropped) instead of cancelled mid-flight by the
     *  scheduler; builtin legs are bounded by the same budget. */
    private val perSourceTimeoutMs: Long = 16_000,
    /** Budget for the whole walk; sources not reached are skipped. */
    private val totalBudgetMs: Long = 45_000,
    /**
     * Optional stream-duration probe (milliseconds) supplied by the
     * coordinator, e.g. a ranged metadata read. A stream far shorter
     * than the track is a preview and the walk continues. Null disables
     * probing (URL-marker detection still applies).
     */
    private val durationProbe: (suspend (String) -> Long?)? = null,
    private val logger: (String) -> Unit = {},
) {

    /**
     * Tries each enabled row of [order] in list order. [providers] maps
     * 查看音源 tokens to legs; rows without a provider (e.g. a plugin
     * deleted after the list was saved) are skipped. Returns the first
     * full-track stream, or null when every source failed — the caller
     * then skips the track.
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
        val deadline = System.currentTimeMillis() + totalBudgetMs
        for (row in attemptOrder(order, pluginSourcePriority)) {
            // Locked rows (QQ/汽水/pyncmd) are always on; the store
            // already forces enabled=true for them, belt and braces.
            if (!row.enabled && !row.locked) continue
            val provider = providers[row.id] ?: continue
            val remaining = deadline - System.currentTimeMillis()
            if (remaining <= 0) {
                logger("灰歌音源链超时预算耗尽，跳过剩余音源（${track.title}）")
                break
            }
            onSourceSwitch(row)
            val url = try {
                withTimeoutOrNull(minOf(perSourceTimeoutMs, remaining)) {
                    provider.resolve(track, quality)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                logger("音源失败（${row.name}）：${e.message}")
                null
            }
            if (url.isNullOrBlank()) continue
            if (!url.startsWith("https://", ignoreCase = true)) {
                logger("音源返回非 https 链接，跳过（${row.name}）")
                continue
            }
            if (PreviewDetector.isPreviewUrl(url)) {
                logger("音源返回试听链接，跳过（${row.name}）")
                continue
            }
            val probedDuration = durationProbe?.let { probe ->
                try {
                    probe(url)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    null
                }
            }
            if (PreviewDetector.isPreviewDuration(track.durationMs, probedDuration)) {
                logger("音源返回试听时长，跳过（${row.name}）")
                continue
            }
            return ResolvedStream(
                url = url,
                sourceToken = row.id,
                displayName = row.name,
            )
        }
        return null
    }

    companion object {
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
