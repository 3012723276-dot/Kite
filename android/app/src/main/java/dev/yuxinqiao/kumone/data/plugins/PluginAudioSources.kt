package dev.yuxinqiao.kumone.data.plugins

import dev.yuxinqiao.kumone.data.AudioSourceItem
import dev.yuxinqiao.kumone.data.AudioSources

/**
 * 设置 → 查看音源 linkage for plugin sources, mirroring iOS Beta32:
 * every installed plugin with the audio-source capability shows up in
 * the 查看音源 list with its own switch and a place in the sort order;
 * importing a plugin adds its row automatically, deleting the plugin
 * removes the row.
 *
 * Token shape matches `data/Models.kt`: `plugin:<id>` next to the
 * `builtin:qqmusic / builtin:qishui / builtin:pyncmd /
 * builtin:kugouKuwo` rows.
 *
 * Two switches exist on purpose (iOS parity): the plugin's own enabled
 * flag in [PluginManager] and the row's enabled flag in 查看音源.
 * [AudioSourceScheduler] only tries a plugin when both are on.
 *
 * Coordinator wiring:
 * ```
 * val pluginManager = PluginManager(
 *     context,
 *     onPluginsChanged = { plugins ->
 *         PluginAudioSources.sync(localStoreAdapter, plugins)
 *     },
 *     onInvalidate = runtime::invalidate,
 * )
 * ```
 * where `localStoreAdapter` wraps `LocalStore.audioSources()` /
 * `saveAudioSources()` (same signatures as [AudioSourceStore]; adding
 * `: AudioSourceStore` to LocalStore also works).
 *
 * Default order mirrors iOS `SettingsManager.defaultAudioSourceOrder`:
 * QQ音乐 / 汽水音乐 / pyncmd (locked on), then the plugin sources
 * (bundled 全豆要/星澜/星海/念心/墨澜/长青 in seed order, then
 * user-imported in install order), and 酷狗/酷我 last — so a newly
 * appearing plugin row slots in before `builtin:kugouKuwo`, never
 * after it. Rows the user already sorted are never moved.
 */
object PluginAudioSources {

    const val TOKEN_PREFIX = "plugin:"

    /** The combined 酷狗/酷我 row; iOS keeps it last in the default
     *  order, with plugin sources ahead of it. */
    const val KUGOU_KUWO_TOKEN = AudioSources.KUGOU_KUWO_ID

    fun token(pluginID: String): String = TOKEN_PREFIX + pluginID

    fun pluginIDFromToken(token: String): String? =
        token.removePrefix(TOKEN_PREFIX).takeIf { token.startsWith(TOKEN_PREFIX) && it.isNotEmpty() }

    fun isPluginToken(token: String): Boolean = pluginIDFromToken(token) != null

    /** The 查看音源 row for one plugin. New rows mirror the plugin's
     *  enabled state (bundled: on; fresh import: off). */
    fun rowFor(plugin: InstalledPlugin): AudioSourceItem = AudioSourceItem(
        id = token(plugin.id),
        name = plugin.manifest.name,
        locked = false,
        enabled = plugin.isEnabled,
        note = "插件音源",
    )

    /**
     * Reconciles the saved 查看音源 list with the installed plugins:
     * existing rows keep their order, switch state and note (a renamed
     * plugin updates its row name); rows for deleted plugins drop out;
     * newly installed plugins slot in before 酷狗/酷我 in install
     * order (iOS `normalizedAudioSourceOrder`: missing sources land
     * before `builtin:kugouKuwo`, which stays last by default).
     * Builtin rows pass through untouched, so a saved user order —
     * including pyncmd dragged to the top — is never reset.
     */
    fun reconcile(
        current: List<AudioSourceItem>,
        plugins: List<InstalledPlugin>,
    ): List<AudioSourceItem> {
        val audioPlugins = plugins.filter {
            PluginCapability.AUDIO_SOURCE in it.manifest.capabilities
        }
        val byToken = audioPlugins.associateBy { token(it.id) }
        val kept = current.mapNotNull { row ->
            if (!isPluginToken(row.id)) {
                row
            } else {
                val plugin = byToken[row.id] ?: return@mapNotNull null
                row.copy(name = plugin.manifest.name)
            }
        }
        val known = kept.map { it.id }.toSet()
        val added = audioPlugins
            .filter { token(it.id) !in known }
            .map { rowFor(it) }
        if (added.isEmpty()) return kept
        val kugouIndex = kept.indexOfFirst { it.id == KUGOU_KUWO_TOKEN }
        return if (kugouIndex >= 0) {
            kept.subList(0, kugouIndex) + added +
                kept.subList(kugouIndex, kept.size)
        } else {
            kept + added
        }
    }

    /** Reads, reconciles and saves in one step; returns the saved list. */
    fun sync(
        store: AudioSourceStore,
        plugins: List<InstalledPlugin>,
    ): List<AudioSourceItem> {
        val reconciled = reconcile(store.audioSources(), plugins)
        store.saveAudioSources(reconciled)
        return reconciled
    }
}

/**
 * The slice of `LocalStore` this layer needs. `LocalStore` already has
 * both methods with identical signatures; the coordinator either adds
 * this interface to it or passes a two-lambda adapter.
 */
interface AudioSourceStore {
    fun audioSources(): List<AudioSourceItem>
    fun saveAudioSources(items: List<AudioSourceItem>)
}
