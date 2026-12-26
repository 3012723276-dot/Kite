package dev.yuxinqiao.kumone.ui.pages

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.ui.PinelyGlyph
import dev.yuxinqiao.kumone.ui.PinelyIcon
import dev.yuxinqiao.kumone.ui.t
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 运行日志 — Android port of iOS RunLogView over the in-app [RunLog] ring
 * buffer (replaces the old logcat-reading page in SettingsPage.kt; the
 * coordinator deletes that private copy and points the settings entry
 * here). Copy is iOS verbatim where iOS has it: title, empty state,
 * footer caption, clear confirmation, 分享日志 / 复制日志 / 清空日志.
 * Android adds what the user asked for on top: level filter capsules,
 * keyword search, share-as-file and save-to-file (SAF), so a log can
 * always be attached to a bug report.
 *
 * Colours follow the Pinely rule: black/white with the light/dark mode,
 * red only for errors and 清空日志.
 */
@Composable
fun RunLogPage(onBack: () -> Unit, message: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val entries by RunLog.entriesFlow.collectAsState()
    var levelFilter by remember { mutableStateOf<RunLog.Level?>(null) }
    var query by remember { mutableStateOf("") }
    var showClearConfirmation by remember { mutableStateOf(false) }

    val hasLog = entries.isNotEmpty()
    val filtered = remember(entries, levelFilter, query) {
        val keyword = query.trim()
        entries.filter { entry ->
            (levelFilter == null || entry.level == levelFilter) &&
                (keyword.isEmpty() ||
                    entry.message.contains(keyword, ignoreCase = true) ||
                    entry.tag.contains(keyword, ignoreCase = true))
        }.asReversed() // newest first, like iOS
    }

    fun shareLogText() {
        // EXTRA_TEXT rides the Binder transaction (~1 MB cap); a full
        // 500-entry ring can exceed it, so share the newest tail as text
        // and leave the complete log to 分享日志文件 / 保存到文件.
        val full = RunLog.exportText()
        val text = if (full.length > MAX_SHARE_TEXT_CHARS) {
            full.takeLast(MAX_SHARE_TEXT_CHARS)
        } else {
            full
        }
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_SUBJECT, "Pinely-运行日志")
            putExtra(Intent.EXTRA_TEXT, text)
        }
        runCatching {
            context.startActivity(Intent.createChooser(intent, t("分享日志")))
        }.onFailure { message(t("无法分享日志")) }
    }

    fun shareLogFile() {
        scope.launch {
            val uri = withContext(Dispatchers.IO) {
                runCatching {
                    val file = File(context.cacheDir, logFileName())
                    file.writeText(RunLog.exportText(), Charsets.UTF_8)
                    FileProvider.getUriForFile(
                        context,
                        "${context.packageName}.fileprovider",
                        file,
                    )
                }.getOrNull()
            }
            if (uri == null) {
                message(t("无法分享日志"))
                return@launch
            }
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_SUBJECT, "Pinely-运行日志")
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            runCatching {
                context.startActivity(Intent.createChooser(intent, t("分享日志")))
            }.onFailure { message(t("无法分享日志")) }
        }
    }

    val saveLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("text/plain"),
    ) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val ok = withContext(Dispatchers.IO) {
                runCatching {
                    context.contentResolver.openOutputStream(uri)?.use { out ->
                        out.write(RunLog.exportText().toByteArray(Charsets.UTF_8))
                    } ?: throw IllegalStateException("写不进这个文件")
                }.isSuccess
            }
            message(if (ok) t("日志已保存") else t("保存失败，换个位置再试"))
        }
    }

    if (showClearConfirmation) {
        AlertDialog(
            onDismissRequest = { showClearConfirmation = false },
            title = { Text(t("清空运行日志？")) },
            confirmButton = {
                TextButton(
                    onClick = {
                        showClearConfirmation = false
                        RunLog.clear()
                        // iOS parity: the cleared log immediately gains
                        // this one entry (category "log").
                        RunLog.info("log", "运行日志已清空")
                    },
                ) {
                    Text(t("清空日志"), color = Color(0xFFFF3B30))
                }
            },
            dismissButton = {
                TextButton(onClick = { showClearConfirmation = false }) {
                    Text(t("取消"), color = MaterialTheme.colorScheme.onSurface)
                }
            },
        )
    }

    PageScaffold(title = t("运行日志"), onBack = onBack) {
        item {
            Spacer(Modifier.height(16.dp))
            PageCard {
                val actionColor = if (hasLog) {
                    MaterialTheme.colorScheme.onSurface
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                }
                PageRow(
                    title = t("分享日志"),
                    titleColor = actionColor,
                    showChevron = false,
                    onClick = if (hasLog) ({ shareLogText() }) else null,
                )
                PageRow(
                    title = t("分享日志文件"),
                    titleColor = actionColor,
                    showChevron = false,
                    onClick = if (hasLog) ({ shareLogFile() }) else null,
                )
                PageRow(
                    title = t("保存到文件"),
                    titleColor = actionColor,
                    showChevron = false,
                    onClick = if (hasLog) {
                        { saveLauncher.launch(logFileName()) }
                    } else {
                        null
                    },
                )
                PageRow(
                    title = t("复制日志"),
                    titleColor = actionColor,
                    showChevron = false,
                    onClick = if (hasLog) {
                        {
                            copyLogToClipboard(context, RunLog.exportText())
                            message(t("日志已复制"))
                        }
                    } else {
                        null
                    },
                )
                PageRow(
                    title = t("清空日志"),
                    titleColor = if (hasLog) {
                        Color(0xFFFF3B30)
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    },
                    showChevron = false,
                    showDivider = false,
                    onClick = if (hasLog) {
                        { showClearConfirmation = true }
                    } else {
                        null
                    },
                )
            }
        }
        item {
            Spacer(Modifier.height(16.dp))
            PageCard {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text(t("搜索日志")) },
                    singleLine = true,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 11.dp),
                )
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // Counts on the chips: 筛选本身一直能用，但没有警告时
                // 看起来像筛选坏了；数字直接说明每级各有多少条。
                LevelFilterChip(
                    label = "${t("全部")} ${entries.size}",
                    selected = levelFilter == null,
                    onClick = { levelFilter = null },
                )
                RunLog.Level.entries.forEach { level ->
                    Spacer(Modifier.width(8.dp))
                    LevelFilterChip(
                        label = "${level.displayName} " +
                            "${entries.count { it.level == level }}",
                        selected = levelFilter == level,
                        onClick = { levelFilter = level },
                    )
                }
            }
        }
        when {
            entries.isEmpty() -> item {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 24.dp, vertical = 18.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    PinelyIcon(
                        glyph = PinelyGlyph.Queue,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        size = 40.dp,
                    )
                    Spacer(Modifier.height(10.dp))
                    Text(
                        text = t("暂无运行日志"),
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = t("应用运行中的关键事件会记录在这里"),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
            }
            filtered.isEmpty() -> item {
                Text(
                    text = t("这个筛选下暂无日志"),
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 24.dp, vertical = 18.dp),
                )
            }
            else -> {
                items(filtered) { entry ->
                    RunLogEntryRow(entry)
                }
                item {
                    PageCaption(
                        "日志保存在本机，不包含密码或 Cookie；反馈问题时可分享保存到文件后附上",
                    )
                }
            }
        }
    }
}

@Composable
private fun LevelFilterChip(label: String, selected: Boolean, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(
                if (selected) {
                    MaterialTheme.colorScheme.onSurface
                } else {
                    MaterialTheme.colorScheme.surfaceVariant
                },
            )
            .clickable { onClick() }
            .padding(horizontal = 16.dp, vertical = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            fontSize = 13.5.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            color = if (selected) {
                MaterialTheme.colorScheme.surface
            } else {
                MaterialTheme.colorScheme.onSurfaceVariant
            },
        )
    }
}

@Composable
private fun RunLogEntryRow(entry: RunLog.Entry) {
    val timeFormat = remember {
        SimpleDateFormat("MM-dd HH:mm:ss", Locale.US)
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 5.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(MaterialTheme.colorScheme.surface)
            .padding(horizontal = 16.dp, vertical = 10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                text = entry.level.displayName,
                fontSize = 11.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = when (entry.level) {
                    RunLog.Level.INFO -> MaterialTheme.colorScheme.onSurface
                    // Orange, not muted grey: a warning must not look
                    // weaker than an info line.
                    RunLog.Level.WARN -> Color(0xFFFF9500)
                    RunLog.Level.ERROR -> Color(0xFFFF3B30)
                },
            )
            Spacer(Modifier.size(6.dp))
            Text(
                text = entry.tag,
                fontSize = 11.5.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.weight(1f))
            Text(
                text = timeFormat.format(Date(entry.timestampMs)),
                fontSize = 11.5.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Spacer(Modifier.height(3.dp))
        SelectionContainer {
            Text(
                text = entry.message,
                fontSize = 12.5.sp,
                color = MaterialTheme.colorScheme.onSurface,
            )
        }
    }
}

/** `pinely-log-20261226-123456.log` for share-file and save-to-file. */
private fun logFileName(): String {
    val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
    return "pinely-log-$stamp.log"
}

private fun copyLogToClipboard(context: Context, text: String) {
    val clipboard =
        context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
    clipboard?.setPrimaryClip(ClipData.newPlainText("Pinely", text))
}

/** Cap for ACTION_SEND text; the file routes always carry the full log. */
private const val MAX_SHARE_TEXT_CHARS = 120_000
