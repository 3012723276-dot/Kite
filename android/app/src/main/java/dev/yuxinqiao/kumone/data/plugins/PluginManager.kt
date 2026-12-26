package dev.yuxinqiao.kumone.data.plugins

import android.content.Context
import android.content.SharedPreferences
import dev.yuxinqiao.kumone.data.RunLog
import java.io.File
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray

/**
 * Installed-plugin registry, ported from iOS `PluginManager.swift`.
 *
 * Scripts live as `<id>.js` under `filesDir/Plugins` with an `index.json`
 * describing them. Plugins are account-independent and user imports start
 * disabled; the bundled Pinely aggregate lx source ships in
 * `assets/plugins/pinely.js` and defaults ON (one-time migration
 * flips it on, a
 * later manual off sticks and is never overridden).
 *
 * Wiring (coordinator): construct once, pass [scriptSource] into
 * [PluginRuntime], and route [onPluginsChanged] to the 查看音源 sync
 * ([PluginAudioSources.sync]) plus `runtime.invalidate` via
 * [onInvalidate]. This class deliberately does not import LocalStore or
 * the runtime, so there is no initialisation cycle.
 */
class PluginManager private constructor(
    private val directory: File,
    private val prefs: SharedPreferences?,
    /** Reads a bundled script from assets by asset path, or null. */
    private val assetReader: ((String) -> String?)?,
    private val onPluginsChanged: (List<InstalledPlugin>) -> Unit,
    private val onInvalidate: (String) -> Unit,
    private val logger: (RunLog.Level, String) -> Unit,
) {
    constructor(
        context: Context,
        onPluginsChanged: (List<InstalledPlugin>) -> Unit = {},
        onInvalidate: (String) -> Unit = {},
        logger: (RunLog.Level, String) -> Unit = { _, _ -> },
    ) : this(
        directory = File(context.applicationContext.filesDir, "Plugins"),
        prefs = context.applicationContext
            .getSharedPreferences("pinely-plugins", Context.MODE_PRIVATE),
        assetReader = bundledAssetReader(context),
        onPluginsChanged = onPluginsChanged,
        onInvalidate = onInvalidate,
        logger = logger,
    )

    class PluginException(message: String) : Exception(message)

    private val _plugins = MutableStateFlow<List<InstalledPlugin>>(emptyList())
    val plugins: StateFlow<List<InstalledPlugin>> = _plugins.asStateFlow()

    private val indexFile: File get() = File(directory, "index.json")

    init {
        _plugins.value = loadIndex().filter {
            File(directory, it.fileName).exists()
        }
        if (assetReader != null) {
            removeRetiredBundledAudioSources()
            seedBundledAudioSourcesIfNeeded()
            refreshBundledScripts()
            enableBundledAudioSourcesOnce()
            notifyChanged()
        }
    }

    val enabledPlugins: List<InstalledPlugin>
        get() = _plugins.value.filter { it.isEnabled }

    /** Enabled plugins that declare the audio-source capability, in
     *  install order. This is the plugin leg of the resolution chain. */
    val enabledAudioSourcePlugins: List<InstalledPlugin>
        get() = enabledPlugins.filter {
            PluginCapability.AUDIO_SOURCE in it.manifest.capabilities
        }

    fun plugin(id: String): InstalledPlugin? =
        _plugins.value.firstOrNull { it.id == id }

    /**
     * Installs (or replaces) a plugin from script text. The manifest is
     * parsed from the script header; the script itself is stored verbatim
     * and only ever executed inside [PluginRuntime]'s sandbox.
     * Reinstalling keeps the previous enabled state; a fresh import
     * starts disabled unless [enabledByDefault] (bundled seeding only).
     */
    fun install(
        script: String,
        idOverride: String? = null,
        nameOverride: String? = null,
        enabledByDefault: Boolean = false,
        isBundled: Boolean = false,
    ): InstalledPlugin {
        if (script.toByteArray(Charsets.UTF_8).size > MAXIMUM_SCRIPT_BYTES) {
            throw PluginException("脚本文件过大，无法导入")
        }
        val (parsed, origin) = PluginManifest.parse(script)
            ?: throw PluginException("脚本缺少插件声明（kite-plugin 清单或 @name 头）")
        val manifest = parsed.copy(
            id = idOverride?.let { PluginManifest.sanitizedID(it, parsed.name) }
                ?: parsed.id,
            name = nameOverride ?: parsed.name,
        )
        val fileName = "${manifest.id}.js"
        try {
            directory.mkdirs()
            // Write-then-rename so a crash mid-write cannot leave a
            // truncated script that later loads as a broken plugin.
            val temp = File(directory, "$fileName.tmp")
            temp.writeText(script, Charsets.UTF_8)
            if (!temp.renameTo(File(directory, fileName))) {
                temp.copyTo(File(directory, fileName), overwrite = true)
                temp.delete()
            }
        } catch (e: Exception) {
            throw PluginException("无法读取脚本文件")
        }
        val previous = plugin(manifest.id)
        val installed = InstalledPlugin(
            manifest = manifest,
            origin = origin,
            fileName = fileName,
            isEnabled = previous?.isEnabled ?: enabledByDefault,
            installedAtMs = previous?.installedAtMs ?: System.currentTimeMillis(),
            isBundled = isBundled || (previous?.isBundled ?: false),
        )
        _plugins.value = if (previous != null) {
            _plugins.value.map { if (it.id == manifest.id) installed else it }
        } else {
            _plugins.value + installed
        }
        persistIndex()
        onInvalidate(manifest.id)
        notifyChanged()
        logger(
            RunLog.Level.INFO,
            "插件已安装：${manifest.name} ${manifest.version}（${origin.displayName}）",
        )
        return installed
    }

    /**
     * Installs from raw file content (the coordinator reads the picked
     * document Uri and passes the bytes; content access stays in UI code).
     * Imported plugins start disabled.
     */
    fun installFromContent(content: ByteArray): InstalledPlugin {
        if (content.size > MAXIMUM_SCRIPT_BYTES) {
            throw PluginException("脚本文件过大，无法导入")
        }
        val script = runCatching { String(content, Charsets.UTF_8) }
            .getOrElse { throw PluginException("无法读取脚本文件") }
        return install(script)
    }

    fun setEnabled(enabled: Boolean, pluginID: String) {
        val current = plugin(pluginID) ?: return
        if (current.isEnabled == enabled) return
        _plugins.value = _plugins.value.map {
            if (it.id == pluginID) it.copy(isEnabled = enabled) else it
        }
        persistIndex()
        if (!enabled) onInvalidate(pluginID)
        notifyChanged()
        logger(
            RunLog.Level.INFO,
            "插件${if (enabled) "已启用" else "已停用"}：${current.manifest.name}",
        )
    }

    fun remove(pluginID: String) {
        val current = plugin(pluginID) ?: return
        _plugins.value = _plugins.value.filterNot { it.id == pluginID }
        runCatching { File(directory, current.fileName).delete() }
        persistIndex()
        onInvalidate(pluginID)
        notifyChanged()
        logger(RunLog.Level.INFO, "插件已删除：${current.manifest.name}")
    }

    /** The stored script text, or null when the file vanished. */
    fun scriptSource(plugin: InstalledPlugin): String? {
        val file = File(directory, plugin.fileName)
        if (!file.exists() || file.length() > MAXIMUM_SCRIPT_BYTES) return null
        return runCatching { file.readText(Charsets.UTF_8) }.getOrNull()
    }

    // MARK: - Bundled sources

    /** Retired bundled sources are deleted, not just unseeded, if an
     *  old install still has them: Beta32 (iOS) 洛雪独家音源 /
     *  独家音源V5 threw on load, and the six former bundled lx sources
     *  （全豆要/星澜/星海/念心/墨澜/长青） were replaced by the single
     *  Pinely aggregate plugin. Removing the plugins also drops their
     *  查看音源 rows via [PluginAudioSources.reconcile]. */
    private fun removeRetiredBundledAudioSources() {
        for (id in listOf(
            "bundled-luoxue-dujia", "bundled-dujia-v5",
            "quandouyao", "xinglan", "xinghai",
            "nianxin", "molan", "changqing",
        )) {
            if (plugin(id) != null) remove(id)
        }
    }

    private fun seedBundledAudioSourcesIfNeeded() {
        if (prefs?.getBoolean(KEY_BUNDLED_SEEDED, false) == true) return
        for (entry in BundledAudioSources.all) {
            if (plugin(entry.id) != null) continue
            val script = assetReader?.invoke(entry.assetPath) ?: continue
            runCatching {
                install(
                    script = script,
                    idOverride = entry.id,
                    nameOverride = entry.name,
                    // Fresh installs get bundled sources ON directly;
                    // the Beta28 migration below covers upgrades.
                    enabledByDefault = true,
                    isBundled = true,
                )
            }.onFailure {
                logger(RunLog.Level.WARN, "内置音源播种失败（${entry.name}）：${it.message}")
            }
        }
        prefs?.edit()?.putBoolean(KEY_BUNDLED_SEEDED, true)?.apply()
    }

    /**
     * Bundled script updates ship with the app: if the asset content
     * differs from the stored copy, overwrite it (enabled state and
     * install time are kept). iOS seeds once and never refreshes; Android
     * refreshes because there is no other update channel for these
     * scripts. A bundled plugin the user deleted is NOT resurrected —
     * seeding is gated by [KEY_BUNDLED_SEEDED] and this only touches
     * plugins still installed.
     */
    private fun refreshBundledScripts() {
        for (entry in BundledAudioSources.all) {
            val installed = plugin(entry.id) ?: continue
            val script = assetReader?.invoke(entry.assetPath) ?: continue
            if (scriptSource(installed) == script) continue
            runCatching {
                install(
                    script = script,
                    idOverride = entry.id,
                    nameOverride = entry.name,
                    isBundled = true,
                )
            }.onFailure {
                logger(RunLog.Level.WARN, "内置音源更新失败（${entry.name}）：${it.message}")
            }
        }
    }

    /**
     * iOS Beta28 rule: bundled plugin sources default ON, manual off
     * afterwards. One-time migration so an existing install (seeded
     * disabled by an older build) flips on once and later manual
     * toggles stick — a source the user switched off is never
     * re-enabled by an update.
     */
    private fun enableBundledAudioSourcesOnce() {
        if (prefs?.getBoolean(KEY_BUNDLED_DEFAULT_ON, false) == true) return
        for (entry in BundledAudioSources.all) {
            setEnabled(true, entry.id)
        }
        prefs?.edit()?.putBoolean(KEY_BUNDLED_DEFAULT_ON, true)?.apply()
    }

    // MARK: - Persistence

    private fun loadIndex(): List<InstalledPlugin> {
        if (!indexFile.exists()) return emptyList()
        return runCatching {
            val array = JSONArray(indexFile.readText(Charsets.UTF_8))
            buildList {
                for (i in 0 until array.length()) {
                    array.optJSONObject(i)
                        ?.let(InstalledPlugin::fromJson)
                        ?.let { add(it) }
                }
            }
        }.getOrDefault(emptyList())
    }

    private fun persistIndex() {
        runCatching {
            directory.mkdirs()
            val array = JSONArray()
            _plugins.value.forEach { array.put(it.toJson()) }
            val temp = File(directory, "index.json.tmp")
            temp.writeText(array.toString(), Charsets.UTF_8)
            if (!temp.renameTo(indexFile)) {
                temp.copyTo(indexFile, overwrite = true)
                temp.delete()
            }
        }.onFailure { logger(RunLog.Level.ERROR, "插件索引保存失败：${it.message}") }
    }

    private fun notifyChanged() = onPluginsChanged(_plugins.value)

    companion object {
        private fun bundledAssetReader(context: Context): (String) -> String? =
            { path ->
                runCatching {
                    context.applicationContext.assets.open(path)
                        .bufferedReader(Charsets.UTF_8).use { it.readText() }
                }.getOrNull()
            }

        /** Hard cap on script size; anything bigger is not a music plugin. */
        const val MAXIMUM_SCRIPT_BYTES = 2 * 1024 * 1024

        private const val KEY_BUNDLED_SEEDED = "bundledAudioSourcesSeededPinely"
        private const val KEY_BUNDLED_DEFAULT_ON = "bundledAudioSourcesDefaultOnPinely"
    }
}

/**
 * The bundled lx source: Pinely, an aggregate of the MusicFree plugin
 * hub sources, replacing the former six bundled sources. The script
 * lives in `assets/plugins/pinely.js`; its 查看音源 row (`plugin:pinely`)
 * slots in before 酷狗/酷我 via [PluginAudioSources.reconcile].
 */
object BundledAudioSources {
    data class Entry(val id: String, val name: String) {
        val assetPath: String get() = "plugins/$id.js"
    }

    val all: List<Entry> = listOf(
        Entry("pinely", "Pinely"),
    )
}
