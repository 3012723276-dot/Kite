package dev.yuxinqiao.kumone.ui.pages

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.yuxinqiao.kumone.data.AppSettings
import dev.yuxinqiao.kumone.data.AudioSourceItem
import dev.yuxinqiao.kumone.data.PluginSourcePriority
import dev.yuxinqiao.kumone.data.userFacingMessage
import dev.yuxinqiao.kumone.ui.t
import dev.yuxinqiao.kumone.data.LocalStore
import dev.yuxinqiao.kumone.data.plugins.AudioSourceStore
import dev.yuxinqiao.kumone.data.plugins.InstalledPlugin
import dev.yuxinqiao.kumone.data.plugins.PluginAudioSources
import dev.yuxinqiao.kumone.data.plugins.PluginManager
import dev.yuxinqiao.kumone.data.plugins.LXSourceDeclaration
import dev.yuxinqiao.kumone.data.plugins.PluginOrigin
import dev.yuxinqiao.kumone.data.plugins.PluginRuntime
import dev.yuxinqiao.kumone.ui.PinelyColors
import dev.yuxinqiao.kumone.ui.PinelyGlyph
import dev.yuxinqiao.kumone.ui.PinelyIcon
import java.io.InputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 设置 → 插件 / 查看音源， ported from iOS `PluginsView.swift` and
 * `AudioSourcesView.swift` (0.1.7). Captions are iOS verbatim only;
 * emphasis is monochrome (black in light / white in dark), delete is
 * red, and 「去插件页安装」 is the specified blue exception.
 *
 * Two switches, one truth: a plugin's own enabled flag and its
 * 查看音源 row flag are kept in sync from both pages (the scheduler
 * requires both on), so toggling in either place flips both.
 *
 * 顶部「启用插件音源」/「音源优先级」与自定义音源声明行（第三阶段 D）：
 * 入口签名未传 AppSettings / PluginRuntime 时，本页用同一份
 * SharedPreferences 自建 AppSettings、用 pluginManager.scriptSource
 * 自建 PluginRuntime 读取声明；协调者传入共享实例后自动改用共享的。
 * 注意：自建 AppSettings 写入会落盘，但 MainActivity 那份实例的内存
 * 状态要下次启动才刷新；音源优先级目前调度器尚未读取（只落盘）。
 */

private fun audioSourceStoreAdapter(store: LocalStore): AudioSourceStore =
    object : AudioSourceStore {
        override fun audioSources(): List<AudioSourceItem> = store.audioSources()
        override fun saveAudioSources(items: List<AudioSourceItem>) =
            store.saveAudioSources(items)
    }

/** iOS switch tint is green on both pages. */
@Composable
private fun GreenSwitch(
    checked: Boolean,
    enabled: Boolean = true,
    onCheckedChange: (Boolean) -> Unit,
) {
    Switch(
        checked = checked,
        onCheckedChange = onCheckedChange,
        enabled = enabled,
        colors = SwitchDefaults.colors(
            checkedThumbColor = Color.White,
            checkedTrackColor = Color(0xFF34C759),
            uncheckedThumbColor = Color.White,
            // Locked rows stay visibly on, just dimmed (iOS disabled toggle).
            disabledCheckedThumbColor = Color.White,
            disabledCheckedTrackColor = Color(0xFF34C759).copy(alpha = 0.45f),
        ),
    )
}

@Composable
private fun RowIconButton(
    glyph: PinelyGlyph,
    color: Color,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .size(34.dp)
            .clip(RoundedCornerShape(14.dp))
            .then(if (enabled) Modifier.clickable { onClick() } else Modifier),
        contentAlignment = Alignment.Center,
    ) {
        PinelyIcon(
            glyph = glyph,
            color = if (enabled) color else color.copy(alpha = 0.22f),
            size = 17.dp,
        )
    }
}

/** Up/down reorder pair (no drag library; conservative button sorting). */
@Composable
private fun MoveButtons(
    canMoveUp: Boolean,
    canMoveDown: Boolean,
    onMoveUp: () -> Unit,
    onMoveDown: () -> Unit,
) {
    val color = MaterialTheme.colorScheme.onSurfaceVariant
    RowIconButton(PinelyGlyph.ArrowUp, color, canMoveUp, onMoveUp)
    RowIconButton(PinelyGlyph.ArrowDown, color, canMoveDown, onMoveDown)
}

// ---------------------------------------------------------------------------
// 插件
// ---------------------------------------------------------------------------

@Composable
fun PluginsPage(
    pluginManager: PluginManager,
    store: LocalStore,
    onBack: () -> Unit,
    message: (String) -> Unit,
    settings: AppSettings? = null,
    runtime: PluginRuntime? = null,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val plugins by pluginManager.plugins.collectAsState()
    val appSettings = remember(settings, context) {
        settings ?: AppSettings(context)
    }
    val pluginRuntime = remember(runtime, pluginManager) {
        runtime ?: PluginRuntime(
            scriptProvider = { pluginManager.scriptSource(it) },
        )
    }
    var priorityMenuOpen by remember { mutableStateOf(false) }
    // lx 声明 (iOS CustomSourcesSection.declarations), keyed by plugin id.
    var declarations by remember {
        mutableStateOf<Map<String, Map<String, LXSourceDeclaration>>>(emptyMap())
    }

    var isImporting by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var pluginPendingDeletion by remember { mutableStateOf<InstalledPlugin?>(null) }

    // Display order follows the 查看音源 plugin-row order (that order is
    // what the grey-track scheduler walks), so 上移/下移 here persists by
    // reordering those rows. Plugins without an audio-source row keep
    // their session order only; PluginManager has no reorder API.
    var audioRows by remember { mutableStateOf(store.audioSources()) }
    var localOrder by remember { mutableStateOf<List<String>?>(null) }
    val displayPlugins = remember(plugins, audioRows, localOrder) {
        val byId = plugins.associateBy { it.id }
        val orderedIds = localOrder ?: run {
            val rowIndex = audioRows.mapIndexed { index, row -> row.id to index }.toMap()
            plugins.sortedBy {
                rowIndex[PluginAudioSources.token(it.id)] ?: Int.MAX_VALUE
            }.map { it.id }
        }
        val known = orderedIds.filter { it in byId }
        val appended = plugins.map { it.id }.filter { it !in known }
        (known + appended).mapNotNull { byId[it] }
    }

    fun refreshAudioRows() {
        audioRows = store.audioSources()
    }

    fun syncAudioRows() {
        // Coordinator already syncs via onPluginsChanged; doing it here too
        // keeps the page correct even if that wiring changes. Idempotent.
        runCatching {
            PluginAudioSources.sync(
                audioSourceStoreAdapter(store),
                pluginManager.plugins.value,
            )
        }
        refreshAudioRows()
    }

    fun setPluginEnabled(plugin: InstalledPlugin, enabled: Boolean) {
        pluginManager.setEnabled(enabled, plugin.id)
        // Mirror into the 查看音源 row so both switches always agree.
        val token = PluginAudioSources.token(plugin.id)
        val rows = store.audioSources().map { row ->
            if (row.id == token) row.copy(enabled = enabled) else row
        }
        store.saveAudioSources(rows)
        audioRows = rows
    }

    fun movePlugin(index: Int, delta: Int) {
        val target = index + delta
        if (index !in displayPlugins.indices || target !in displayPlugins.indices) return
        val ids = displayPlugins.map { it.id }.toMutableList()
        val moved = ids.removeAt(index)
        ids.add(target, moved)
        localOrder = ids
        // Persist: plugin rows keep their slots in the 查看音源 list but
        // take the new relative order.
        val rows = store.audioSources()
        val slots = rows.indices.filter { PluginAudioSources.isPluginToken(rows[it].id) }
        val sortedPluginRows = slots.map { rows[it] }.sortedBy { row ->
            val pluginId = PluginAudioSources.pluginIDFromToken(row.id)
            pluginId?.let { ids.indexOf(it) }?.takeIf { it >= 0 } ?: Int.MAX_VALUE
        }
        val reordered = rows.toMutableList()
        slots.forEachIndexed { position, slot -> reordered[slot] = sortedPluginRows[position] }
        store.saveAudioSources(reordered)
        audioRows = reordered
    }

    val importLauncher = rememberLauncherForActivityResult(
        // .js has no reliable MIME type on Android (scripts shared via chat
        // apps often arrive as octet-stream), so accept anything and let
        // the manifest parser reject non-plugins with a human message.
        ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris: List<Uri> ->
        if (uris.isEmpty() || isImporting) return@rememberLauncherForActivityResult
        isImporting = true
        scope.launch {
            val results = withContext(Dispatchers.IO) {
                uris.map { uri -> importOne(context, pluginManager, uri) }
            }
            isImporting = false
            syncAudioRows()
            val installed = results.mapNotNull { it.getOrNull() }
            val failures = results.mapNotNull { it.exceptionOrNull() }
            if (installed.isNotEmpty()) {
                message(
                    if (installed.size == 1) {
                        "已导入「${installed.first().manifest.name}」"
                    } else {
                        "已导入 ${installed.size} 个插件"
                    },
                )
            }
            // iOS shows the (last) failure in an alert; successes stay listed.
            failures.lastOrNull()?.let {
                errorMessage = userFacingMessage(it, "无法读取脚本文件")
            }
        }
    }

    val customSources = displayPlugins.filter {
        it.origin == PluginOrigin.LX_CUSTOM_SOURCE
    }
    // iOS CustomSourcesSection.task: read declarations for enabled
    // custom sources only; disabled rows show 「未启用」.
    LaunchedEffect(
        customSources.map { it.id to it.isEnabled },
        pluginRuntime,
    ) {
        val loaded = declarations.toMutableMap()
        for (plugin in customSources) {
            if (plugin.isEnabled) {
                loaded[plugin.id] = pluginRuntime.lxDeclarations(plugin)
            }
        }
        declarations = loaded
    }

    PageScaffold(
        title = t("插件"),
        onBack = onBack,
        trailing = {
            RowIconButton(
                glyph = PinelyGlyph.Plus,
                color = MaterialTheme.colorScheme.onBackground,
                enabled = !isImporting,
            ) { importLauncher.launch(arrayOf("*/*")) }
        },
    ) {
        item { PageSectionHeader(t("插件音源")) }
        item {
            PageCard {
                // iOS PluginsView top section: Toggle + Picker, verbatim
                // labels. Picker options use the iOS displayNames
                // （内置音源优先 / 插件音源优先）.
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 20.dp, end = 12.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = t("启用插件音源"),
                        fontSize = 15.5.sp,
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.weight(1f),
                    )
                    GreenSwitch(
                        checked = appSettings.enablePluginAudioSources,
                        onCheckedChange = {
                            appSettings.updateEnablePluginAudioSources(it)
                        },
                    )
                }
                PageDivider()
                Box {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { priorityMenuOpen = true }
                            .padding(horizontal = 16.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = t("音源优先级"),
                            fontSize = 15.5.sp,
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = priorityDisplayName(
                                appSettings.pluginSourcePriority,
                            ),
                            fontSize = 15.5.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Spacer(Modifier.width(4.dp))
                        PinelyIcon(
                            glyph = PinelyGlyph.ChevronRight,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            size = 16.dp,
                        )
                    }
                    DropdownMenu(
                        expanded = priorityMenuOpen,
                        onDismissRequest = { priorityMenuOpen = false },
                    ) {
                        PluginSourcePriority.entries.forEach { priority ->
                            DropdownMenuItem(
                                text = { Text(priorityDisplayName(priority)) },
                                onClick = {
                                    appSettings.updatePluginSourcePriority(priority)
                                    priorityMenuOpen = false
                                },
                            )
                        }
                    }
                }
            }
            // iOS PluginsView caption, verbatim.
            PageCaption(t("官方音源始终优先；灰色歌曲再按此顺序尝试内置音源与已启用的插件音源。插件脚本在沙箱中运行，只能通过受限的 HTTPS 请求联网，无法访问账号凭据与本地文件。"))
        }

        if (displayPlugins.isEmpty()) {
            item {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 32.dp, vertical = 28.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    PinelyIcon(
                        glyph = PinelyGlyph.Layers,
                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.55f),
                        size = 38.dp,
                    )
                    Spacer(Modifier.height(14.dp))
                    Text(
                        text = t("还没有插件"),
                        style = MaterialTheme.typography.titleMedium,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                    Spacer(Modifier.height(6.dp))
                    Text(
                        text = t("导入 .js 插件或自定义音源脚本后，在这里启用"),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Spacer(Modifier.height(18.dp))
                    ImportPluginRow(isImporting) { importLauncher.launch(arrayOf("*/*")) }
                }
            }
        } else {
            item { PageSectionHeader(t("已安装插件")) }
            item {
                PageCard {
                    displayPlugins.forEachIndexed { index, plugin ->
                        PluginRow(
                            plugin = plugin,
                            canMoveUp = index > 0,
                            canMoveDown = index < displayPlugins.lastIndex,
                            showDivider = index < displayPlugins.lastIndex,
                            onEnabledChange = { setPluginEnabled(plugin, it) },
                            onMoveUp = { movePlugin(index, -1) },
                            onMoveDown = { movePlugin(index, 1) },
                            onDelete = { pluginPendingDeletion = plugin },
                        )
                    }
                }
            }
            item {
                Spacer(Modifier.height(16.dp))
                PageCard {
                    ImportPluginRow(isImporting) { importLauncher.launch(arrayOf("*/*")) }
                }
            }
        }

        item { PageSectionHeader(t("自定义音源")) }
        if (customSources.isEmpty()) {
            item {
                // iOS CustomSourcesSection empty caption, verbatim.
                PageCaption(t("兼容 lx-music 风格的自定义音源脚本（.js）：导入后在此查看其声明的音源与音质，启用后参与灰色歌曲解析。脚本声明的音质会按当前播放音质向下匹配。"))
            }
        } else {
            item {
                PageCard {
                    customSources.forEachIndexed { index, plugin ->
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 10.dp),
                        ) {
                            Text(
                                text = plugin.manifest.name,
                                fontSize = 15.5.sp,
                                fontWeight = FontWeight.Medium,
                                color = MaterialTheme.colorScheme.onSurface,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            // iOS declarationText: 未启用 / 正在读取脚本声明… /
                            // 源（音质/音质） · 源…，原文照搬。
                            Spacer(Modifier.height(2.dp))
                            Text(
                                text = declarationText(
                                    plugin,
                                    declarations[plugin.id],
                                ),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        if (index < customSources.lastIndex) PageDivider()
                    }
                }
            }
        }
    }

    errorMessage?.let { error ->
        AlertDialog(
            onDismissRequest = { errorMessage = null },
            title = { Text(t("导入失败")) },
            text = { Text(error) },
            confirmButton = {
                TextButton(onClick = { errorMessage = null }) { Text(t("好")) }
            },
        )
    }

    pluginPendingDeletion?.let { plugin ->
        // iOS confirmationDialog, verbatim. Bundled plugins are deletable
        // on iOS too (seeding is one-time, they stay deleted).
        AlertDialog(
            onDismissRequest = { pluginPendingDeletion = null },
            title = { Text(t("删除插件？")) },
            text = { Text("将删除「${plugin.manifest.name}」及其脚本文件") },
            confirmButton = {
                TextButton(
                    onClick = {
                        pluginPendingDeletion = null
                        pluginManager.remove(plugin.id)
                        syncAudioRows()
                    },
                ) {
                    Text(t("删除"), color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { pluginPendingDeletion = null }) { Text(t("取消")) }
            },
        )
    }
}

/** iOS PluginSourcePriority.displayName 原文（AppSettings 枚举的
 *  displayName 与 iOS 不一致，此处按 iOS 显示）。 */
private fun priorityDisplayName(priority: PluginSourcePriority): String =
    when (priority) {
        PluginSourcePriority.AFTER_BUILTIN -> t("内置音源优先")
        PluginSourcePriority.BEFORE_BUILTIN -> t("插件音源优先")
    }

/** iOS CustomSourcesSection.declarationText, verbatim states. */
private fun declarationText(
    plugin: InstalledPlugin,
    sources: Map<String, LXSourceDeclaration>?,
): String {
    if (!plugin.isEnabled) return t("未启用")
    if (sources.isNullOrEmpty()) return t("正在读取脚本声明…")
    return sources.keys.sorted().joinToString(" · ") { key ->
        val qualitys = sources[key]?.qualitys?.joinToString("/").orEmpty()
        if (qualitys.isEmpty()) key else "$key（$qualitys）"
    }
}

private fun importOne(
    context: android.content.Context,
    pluginManager: PluginManager,
    uri: Uri,
): Result<InstalledPlugin> = try {
    val bytes = context.contentResolver.openInputStream(uri)?.use { input ->
        readLimited(input, PluginManager.MAXIMUM_SCRIPT_BYTES + 1)
    } ?: throw PluginManager.PluginException("无法读取脚本文件")
    // Fresh imports start disabled; bundled six default on (data layer).
    Result.success(pluginManager.installFromContent(bytes))
} catch (error: PluginManager.PluginException) {
    Result.failure(error)
} catch (error: Exception) {
    Result.failure(PluginManager.PluginException("无法读取脚本文件"))
}

/** Reads at most [limit] bytes so a huge picked file cannot OOM the import. */
private fun readLimited(input: InputStream, limit: Int): ByteArray {
    val buffer = ByteArray(64 * 1024)
    val output = java.io.ByteArrayOutputStream()
    while (output.size() <= limit) {
        val read = input.read(buffer)
        if (read < 0) break
        output.write(buffer, 0, read)
    }
    return output.toByteArray()
}

@Composable
private fun ImportPluginRow(isImporting: Boolean, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .then(if (isImporting) Modifier else Modifier.clickable { onClick() })
            .padding(horizontal = 16.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (isImporting) {
            CircularProgressIndicator(
                modifier = Modifier.size(20.dp),
                strokeWidth = 2.dp,
                color = MaterialTheme.colorScheme.onSurface,
            )
        } else {
            // iOS import button is Theme.updateBlue == Color.primary on
            // iPhone/iPad, i.e. monochrome, not the specified blue.
            PinelyIcon(
                glyph = PinelyGlyph.DownloadCircle,
                color = MaterialTheme.colorScheme.onSurface,
                size = 20.dp,
                cutout = MaterialTheme.colorScheme.surface,
            )
        }
        Spacer(Modifier.width(10.dp))
        Text(
            text = if (isImporting) t("导入中…") else t("导入插件脚本（.js）"),
            fontSize = 15.5.sp,
            color = MaterialTheme.colorScheme.onSurface,
        )
    }
}

@Composable
private fun PluginRow(
    plugin: InstalledPlugin,
    canMoveUp: Boolean,
    canMoveDown: Boolean,
    showDivider: Boolean,
    onEnabledChange: (Boolean) -> Unit,
    onMoveUp: () -> Unit,
    onMoveDown: () -> Unit,
    onDelete: () -> Unit,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 20.dp, end = 12.dp, top = 12.dp, bottom = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        text = plugin.manifest.name,
                        fontSize = 15.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = plugin.manifest.version,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                    )
                }
                val subtitle = listOfNotNull(
                    plugin.manifest.author.takeIf { it.isNotEmpty() },
                    plugin.manifest.description?.takeIf { it.isNotEmpty() },
                ).joinToString(" · ")
                if (subtitle.isNotEmpty()) {
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = subtitle,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Spacer(Modifier.height(6.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (plugin.isBundled) PluginChip(t("内置"))
                    PluginChip(plugin.origin.displayName)
                    plugin.manifest.capabilities.forEach { capability ->
                        PluginChip(capability.displayName)
                    }
                }
            }
            Spacer(Modifier.width(8.dp))
            Column(horizontalAlignment = Alignment.End) {
                GreenSwitch(
                    checked = plugin.isEnabled,
                    onCheckedChange = onEnabledChange,
                )
                Row(verticalAlignment = Alignment.CenterVertically) {
                    MoveButtons(canMoveUp, canMoveDown, onMoveUp, onMoveDown)
                    RowIconButton(
                        glyph = PinelyGlyph.Trash,
                        color = MaterialTheme.colorScheme.error,
                        onClick = onDelete,
                    )
                }
            }
        }
        if (showDivider) PageDivider()
    }
}

@Composable
private fun PluginChip(text: String) {
    // iOS chip: updateBlue (== primary on iOS) text on 12% primary capsule.
    Text(
        text = text,
        style = MaterialTheme.typography.labelSmall,
        color = MaterialTheme.colorScheme.onSurface,
        maxLines = 1,
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.10f))
            .padding(horizontal = 7.dp, vertical = 2.5.dp),
    )
}

// ---------------------------------------------------------------------------
// 查看音源
// ---------------------------------------------------------------------------

/** iOS row labels for the builtin tokens (store names may differ slightly). */
private fun builtinDisplayName(token: String): String? = when (token) {
    "builtin:qqmusic" -> t("QQ音乐")
    "builtin:qishui" -> t("汽水音乐")
    "builtin:pyncmd" -> "pyncmd"
    "builtin:kugouKuwo" -> t("酷狗/酷我音乐")
    else -> null
}

@Composable
fun AudioSourcesPage(
    store: LocalStore,
    pluginManager: PluginManager,
    onBack: () -> Unit,
    onOpenPlugins: () -> Unit,
    message: (String) -> Unit,
) {
    val plugins by pluginManager.plugins.collectAsState()

    // Reconcile on entry so imported plugins appear even if the
    // coordinator's onPluginsChanged sync was missed; order and switch
    // states of existing rows are preserved by reconcile.
    var rows by remember {
        mutableStateOf(
            runCatching {
                PluginAudioSources.sync(
                    audioSourceStoreAdapter(store),
                    pluginManager.plugins.value,
                )
            }.getOrDefault(store.audioSources()),
        )
    }

    // Plugin installed/deleted elsewhere while this page is open: refresh
    // the row set (order/state kept), persisting only when rows change.
    LaunchedEffect(plugins) {
        val reconciled = PluginAudioSources.reconcile(rows, plugins)
        if (reconciled.map { it.id } != rows.map { it.id }) {
            rows = reconciled
            store.saveAudioSources(reconciled)
        }
    }

    fun setRowEnabled(row: AudioSourceItem, enabled: Boolean) {
        if (row.locked) return
        // Plugin rows flip the plugin's own switch too (iOS binds the row
        // directly to plugin.isEnabled); both flags must agree.
        PluginAudioSources.pluginIDFromToken(row.id)?.let { pluginId ->
            pluginManager.setEnabled(enabled, pluginId)
        }
        val updated = rows.map {
            if (it.id == row.id) it.copy(enabled = enabled) else it
        }
        rows = updated
        store.saveAudioSources(updated)
    }

    fun moveRow(index: Int, delta: Int) {
        val target = index + delta
        if (index !in rows.indices || target !in rows.indices) return
        val updated = rows.toMutableList()
        val moved = updated.removeAt(index)
        updated.add(target, moved)
        rows = updated
        store.saveAudioSources(updated)
    }

    // Long-press drag reorder (iOS caption behaviour); the up/down
    // buttons stay as the accessible alternative. Index is resolved
    // fresh by id on every step because rows move under the finger.
    fun moveRowById(id: String, delta: Int) {
        val index = rows.indexOfFirst { it.id == id }
        if (index >= 0) moveRow(index, delta)
    }

    PageScaffold(title = t("查看音源"), onBack = onBack) {
        item { PageSectionHeader(t("音源")) }
        item {
            PageCard {
                rows.forEachIndexed { index, row ->
                    val plugin = PluginAudioSources.pluginIDFromToken(row.id)
                        ?.let { pluginId -> plugins.firstOrNull { it.id == pluginId } }
                    val displayName = builtinDisplayName(row.id)
                        ?: plugin?.manifest?.name
                        ?: row.name
                    // Plugin row shows the plugin switch; locked rows are
                    // always on; other builtin rows show their row flag.
                    val checked = when {
                        row.locked -> true
                        plugin != null -> plugin.isEnabled
                        else -> row.enabled
                    }
                    Column {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .pointerInput(row.id) {
                                    var dragAccum = 0f
                                    detectDragGesturesAfterLongPress(
                                        onDragStart = { dragAccum = 0f },
                                        onDragEnd = { dragAccum = 0f },
                                        onDragCancel = { dragAccum = 0f },
                                    ) { change, dragAmount ->
                                        change.consume()
                                        dragAccum += dragAmount.y
                                        val step = 54.dp.toPx()
                                        while (dragAccum > step) {
                                            moveRowById(row.id, 1)
                                            dragAccum -= step
                                        }
                                        while (dragAccum < -step) {
                                            moveRowById(row.id, -1)
                                            dragAccum += step
                                        }
                                    }
                                }
                                .padding(start = 20.dp, end = 12.dp, top = 8.dp, bottom = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = displayName,
                                fontSize = 15.5.sp,
                                color = MaterialTheme.colorScheme.onSurface,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            MoveButtons(
                                canMoveUp = index > 0,
                                canMoveDown = index < rows.lastIndex,
                                onMoveUp = { moveRow(index, -1) },
                                onMoveDown = { moveRow(index, 1) },
                            )
                            GreenSwitch(
                                checked = checked,
                                // Locked rows can be reordered, never switched
                                // off; the caption below is the iOS explanation.
                                enabled = !row.locked,
                                onCheckedChange = { setRowEnabled(row, it) },
                            )
                        }
                        if (index < rows.lastIndex) PageDivider()
                    }
                }
            }
        }
        item {
            // iOS AudioSourcesView captions, verbatim (long-press drag
            // reorder is implemented on the rows above).
            PageCaption(t("长按拖动可以排序：遇到灰度歌曲时，会按这里排的顺序依次试每个音源能不能播放，排越前越先试"))
            PageCaption(t("QQ音乐、汽水音乐与 pyncmd 音源固定开启、不能关，但可以排序；取链失败时按上面排的顺序依次找替代链接"))
            PageCaption(t("pyncmd 是补网易云会员歌曲的：没开通网易云会员时靠它才能听会员歌，所以锁定开启、不能关"))
            PageCaption(t("导入的插件音源会自动同步到这里，可以开关和排序"))
            PageCaption(t("因版权问题，部分歌曲目前暂不支持播放，建议从云端导入"))
        }
        item {
            Spacer(Modifier.height(16.dp))
            PageCard {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onOpenPlugins() }
                        .padding(horizontal = 16.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    // Specified blue exception: 「去插件页安装」 stays blue.
                    PinelyIcon(
                        glyph = PinelyGlyph.Layers,
                        color = PinelyColors.SpecifiedBlue,
                        size = 20.dp,
                    )
                    Spacer(Modifier.width(10.dp))
                    Text(
                        text = t("去插件页安装"),
                        fontSize = 15.5.sp,
                        color = PinelyColors.SpecifiedBlue,
                    )
                }
            }
        }
    }
}
