package dev.yuxinqiao.kumone.ui.pages

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.zIndex
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import dev.yuxinqiao.kumone.data.AppSettings
import dev.yuxinqiao.kumone.data.LocalStore
import dev.yuxinqiao.kumone.data.LikedLoadState
import dev.yuxinqiao.kumone.data.LikedPlaylistResult
import dev.yuxinqiao.kumone.data.LikedPlaylists
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.MyPlaylists
import dev.yuxinqiao.kumone.data.MyPlaylistsLoadState
import dev.yuxinqiao.kumone.data.NeteaseRepository
import dev.yuxinqiao.kumone.data.PlatformClient
import dev.yuxinqiao.kumone.data.PlatformClients
import dev.yuxinqiao.kumone.data.PlatformPlaylistsResult
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.Track
import dev.yuxinqiao.kumone.data.userFacingMessage
import dev.yuxinqiao.kumone.ui.t
import dev.yuxinqiao.kumone.data.netease.CommentSortMode
import dev.yuxinqiao.kumone.data.netease.CrossPlatformFavoritesStore
import dev.yuxinqiao.kumone.data.netease.DownloadManager
import dev.yuxinqiao.kumone.data.netease.DownloadRecord
import dev.yuxinqiao.kumone.data.netease.DownloadStatus
import dev.yuxinqiao.kumone.data.netease.ListeningPeriod
import dev.yuxinqiao.kumone.data.netease.ListeningReport
import dev.yuxinqiao.kumone.data.netease.ListeningReportFetcher
import dev.yuxinqiao.kumone.data.netease.ListeningReportSync
import dev.yuxinqiao.kumone.data.netease.LocalAggregatePlaylist
import dev.yuxinqiao.kumone.data.netease.LocalAggregatePlaylistStore
import dev.yuxinqiao.kumone.data.netease.LocalListeningStatsStore
import dev.yuxinqiao.kumone.data.netease.LocalMusicScanner
import dev.yuxinqiao.kumone.data.netease.LocalTrack
import dev.yuxinqiao.kumone.data.netease.NeteaseExtras
import dev.yuxinqiao.kumone.data.netease.NeteaseWebClient
import dev.yuxinqiao.kumone.data.netease.PlatformListening
import dev.yuxinqiao.kumone.data.netease.RecentPlayEntry
import dev.yuxinqiao.kumone.data.netease.RecentPlays
import dev.yuxinqiao.kumone.data.netease.RecentPlaysStore
import dev.yuxinqiao.kumone.data.netease.SongComment
import dev.yuxinqiao.kumone.data.qq.QQPlatformClientImpl
import dev.yuxinqiao.kumone.data.soda.SodaPlatformClientImpl
import dev.yuxinqiao.kumone.data.toPlaylist
import dev.yuxinqiao.kumone.data.toTrack
import dev.yuxinqiao.kumone.ui.AvatarImage
import dev.yuxinqiao.kumone.ui.PinelyColors
import dev.yuxinqiao.kumone.ui.PinelyGlyph
import dev.yuxinqiao.kumone.ui.PinelyIcon
import dev.yuxinqiao.kumone.ui.RemoteCover
import dev.yuxinqiao.kumone.ui.SourceBadge
import dev.yuxinqiao.kumone.ui.formatDuration
import dev.yuxinqiao.kumone.ui.formatPlayCount
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 资料库类页面：已下载 / 资料库 / 本地音乐 / 听歌报告 / 歌曲评论 /
 * 本地聚合歌单 / 最近播放。Ported from iOS DownloadedMusicView,
 * LibraryView (+ LikedSongsView), LocalMusicView, ListeningReportView,
 * SongCommentsColumn, LocalPlaylistsView and RecentsView.
 *
 * Colour rules: monochrome black/white following the colour scheme;
 * red only for the favorites heart /「我喜欢的音乐」and delete actions;
 * blue only for the specified 已下载 row icon. Captions are iOS verbatim
 * only — nothing invented.
 *
 * Wiring assumptions (coordinator injection points, see task report):
 * - The entry signatures carry no DownloadManager / stores, so this file
 *   keeps one process-wide instance of each store in [LibraryData].
 *   The download resolver here is the original-platform client only;
 *   the grey-track audio-source chain lives in PinelyApp and is NOT
 *   walked for downloads until the coordinator injects a shared
 *   DownloadManager with the full resolver.
 * - Playback of downloaded / local files needs the player resolver to
 *   short-circuit: downloaded tracks should resolve to
 *   DownloadManager.localUri(track) first, and local-music tracks carry
 *   their content:// URI as Track.id and must be returned as-is.
 * - RecentPlaysStore / LocalListeningStatsStore only fill up once the
 *   coordinator records plays into them; until then 最近播放 also shows
 *   LocalStore's recent list and the report's 本机统计 stays empty.
 */
internal object LibraryData {
    private var clients: Map<MusicPlatform, PlatformClient>? = null
    private var downloads: DownloadManager? = null
    private var localPlaylists: LocalAggregatePlaylistStore? = null
    private var favorites: CrossPlatformFavoritesStore? = null
    private var recent: RecentPlaysStore? = null
    private var stats: LocalListeningStatsStore? = null

    @Synchronized
    fun clients(context: Context): Map<MusicPlatform, PlatformClient> {
        val existing = clients
        if (existing != null) return existing
        val app = context.applicationContext
        return PlatformClients.create(app, NeteaseRepository(app)).also { clients = it }
    }

    @Synchronized
    fun downloads(context: Context): DownloadManager {
        val existing = downloads
        if (existing != null) return existing
        val app = context.applicationContext
        return DownloadManager(app) { track ->
            val client = clients(app)[track.platform]
                ?: throw IllegalStateException("${track.platform.displayName}暂未接通")
            client.resolvePlayableUrl(track)
        }.also { downloads = it }
    }

    @Synchronized
    fun localPlaylists(context: Context): LocalAggregatePlaylistStore =
        localPlaylists ?: LocalAggregatePlaylistStore(context.applicationContext)
            .also { localPlaylists = it }

    @Synchronized
    fun favorites(context: Context): CrossPlatformFavoritesStore =
        favorites ?: CrossPlatformFavoritesStore(context.applicationContext)
            .also { favorites = it }

    @Synchronized
    fun recent(context: Context): RecentPlaysStore =
        recent ?: RecentPlaysStore(context.applicationContext).also { recent = it }

    @Synchronized
    fun stats(context: Context): LocalListeningStatsStore =
        stats ?: LocalListeningStatsStore(context.applicationContext).also { stats = it }
}

// ---------------------------------------------------------------------------
// Small shared pieces
// ---------------------------------------------------------------------------

@Composable
private fun <T> rememberFlowValue(flow: StateFlow<T>): T {
    var value by remember(flow) { mutableStateOf(flow.value) }
    LaunchedEffect(flow) { flow.collect { value = it } }
    return value
}

private fun libFormatBytes(bytes: Long): String {
    if (bytes < 1024L) return "$bytes B"
    val units = listOf("KB", "MB", "GB", "TB")
    var value = bytes.toDouble()
    var unit = "B"
    for (next in units) {
        if (value < 1024.0) break
        value /= 1024.0
        unit = next
    }
    return String.format(Locale.US, "%.1f %s", value, unit)
}

/** iOS ListeningReportView.durationText. */
private fun libReportDuration(totalSeconds: Int): String {
    val hours = totalSeconds / 3600
    val minutes = (totalSeconds % 3600) / 60
    return when {
        hours > 0 -> "$hours 小时 $minutes 分钟"
        minutes > 0 -> "$minutes 分钟"
        else -> "${totalSeconds % 60} 秒"
    }
}

private fun libRelativeTime(timeMs: Long): String {
    if (timeMs <= 0L) return ""
    val diff = System.currentTimeMillis() - timeMs
    return when {
        diff < 60_000L -> "刚刚"
        diff < 3_600_000L -> "${diff / 60_000L} 分钟前"
        diff < 86_400_000L -> "${diff / 3_600_000L} 小时前"
        diff < 30L * 86_400_000L -> "${diff / 86_400_000L} 天前"
        else -> SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(timeMs))
    }
}

@Composable
private fun LibSegmented(
    options: List<String>,
    selectedIndex: Int,
    modifier: Modifier = Modifier,
    onSelect: (Int) -> Unit,
) {
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(50))
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .padding(3.dp),
    ) {
        options.forEachIndexed { index, label ->
            val selected = index == selectedIndex
            Text(
                text = label,
                fontSize = 12.5.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = if (selected) {
                    MaterialTheme.colorScheme.surface
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                },
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(50))
                    .background(
                        if (selected) {
                            MaterialTheme.colorScheme.onSurface
                        } else {
                            Color.Transparent
                        },
                    )
                    .clickable { onSelect(index) }
                    .padding(vertical = 7.dp),
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun LibPillButton(
    text: String,
    glyph: PinelyGlyph? = null,
    filled: Boolean = false,
    enabled: Boolean = true,
    textColor: Color? = null,
    onClick: () -> Unit,
) {
    val content = textColor ?: if (filled) {
        MaterialTheme.colorScheme.surface
    } else {
        MaterialTheme.colorScheme.onSurface
    }
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(
                if (filled) {
                    MaterialTheme.colorScheme.onSurface
                } else {
                    MaterialTheme.colorScheme.surfaceVariant
                },
            )
            .then(if (enabled) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (glyph != null) {
            PinelyIcon(
                glyph = glyph,
                color = if (enabled) content else content.copy(alpha = 0.4f),
                size = 13.dp,
            )
            Spacer(Modifier.width(6.dp))
        }
        Text(
            text = text,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (enabled) content else content.copy(alpha = 0.4f),
            maxLines = 1,
        )
    }
}

@Composable
private fun LibIconButton(
    glyph: PinelyGlyph,
    color: Color = MaterialTheme.colorScheme.onSurface,
    size: Int = 22,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .size(40.dp)
            .clip(CircleShape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        PinelyIcon(glyph = glyph, color = color, size = size.dp)
    }
}

@Composable
private fun LibEmpty(title: String, subtitle: String? = null) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 32.dp, vertical = 56.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        PinelyIcon(
            glyph = PinelyGlyph.MusicNote,
            color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.55f),
            size = 38.dp,
        )
        Spacer(Modifier.height(14.dp))
        Text(
            text = title,
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurface,
            textAlign = TextAlign.Center,
        )
        if (subtitle != null) {
            Spacer(Modifier.height(6.dp))
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )
        }
    }
}

@Composable
private fun LibConfirmDialog(
    title: String,
    text: String? = null,
    confirmText: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = if (text != null) {
            { Text(text) }
        } else {
            null
        },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text(confirmText, color = Color(0xFFFF3B30))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(t("取消"), color = MaterialTheme.colorScheme.onSurface)
            }
        },
    )
}

/**
 * Track row with a free trailing slot (status / actions), matching the
 * shared TrackRow metrics. [subtitle] replaces the artists · album line.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun LibTrackRow(
    track: Track,
    subtitle: String? = null,
    trailingText: String? = null,
    showDivider: Boolean = true,
    onClick: (() -> Unit)? = null,
    onLongClick: (() -> Unit)? = null,
    trailing: @Composable (() -> Unit)? = null,
) {
    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .then(
                    when {
                        onClick != null && onLongClick != null -> Modifier.combinedClickable(
                            onClick = onClick,
                            onLongClick = onLongClick,
                        )
                        onClick != null -> Modifier.clickable(onClick = onClick)
                        else -> Modifier
                    },
                )
                .padding(horizontal = 16.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RemoteCover(
                url = track.coverUrl,
                modifier = Modifier.size(46.dp),
                cornerRadius = 8.dp,
                shadowElevation = 3.dp,
            )
            Spacer(Modifier.width(14.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = track.title.ifBlank { t("未知歌曲") },
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(2.dp))
                Text(
                    text = subtitle ?: listOf(track.artists, track.album)
                        .filter { it.isNotBlank() }
                        .joinToString(" · ")
                        .ifBlank { track.platform.displayName },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (trailingText != null) {
                Spacer(Modifier.width(8.dp))
                Text(
                    text = trailingText,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                )
            } else if (track.durationMs > 0 && trailing == null) {
                Spacer(Modifier.width(8.dp))
                Text(
                    text = formatDuration(track.durationMs),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (trailing != null) trailing()
        }
        if (showDivider) {
            HorizontalDivider(
                modifier = Modifier.padding(start = 86.dp, end = 20.dp),
                thickness = 0.5.dp,
                color = MaterialTheme.colorScheme.outlineVariant,
            )
        }
    }
}

// ---------------------------------------------------------------------------
// 已下载 (iOS DownloadedMusicView + DownloadTasksView in one page)
// ---------------------------------------------------------------------------

@Composable
fun DownloadedPage(
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val manager = remember { LibraryData.downloads(context) }
    val records = rememberFlowValue(manager.records)
    val downloaded = records.filter { it.isDownloaded }
    val tasks = records.filter { !it.isDownloaded }
        .sortedByDescending { it.status.isWorking }
    var tab by remember { mutableIntStateOf(0) }
    var selecting by remember { mutableStateOf(false) }
    var selectedKeys by remember { mutableStateOf<Set<String>>(emptySet()) }
    var pendingRemoval by remember { mutableStateOf<List<DownloadRecord>?>(null) }
    var confirmCancelAll by remember { mutableStateOf(false) }

    LaunchedEffect(downloaded.size) {
        if (downloaded.isEmpty()) {
            selecting = false
            selectedKeys = emptySet()
        } else {
            selectedKeys = selectedKeys.intersect(
                downloaded.map { it.track.key }.toSet(),
            )
        }
    }

    pendingRemoval?.let { removal ->
        LibConfirmDialog(
            title = "移除所选的 ${removal.size} 首下载？",
            text = t("歌曲仍会保留在歌单中。"),
            confirmText = t("移除下载"),
            onConfirm = {
                removal.forEach { manager.delete(it.track) }
                selectedKeys = emptySet()
                selecting = false
                pendingRemoval = null
            },
            onDismiss = { pendingRemoval = null },
        )
    }
    if (confirmCancelAll) {
        LibConfirmDialog(
            title = t("取消未完成的下载？"),
            text = t("已完成的下载会保留。"),
            confirmText = t("取消下载"),
            onConfirm = {
                tasks.forEach { manager.delete(it.track) }
                confirmCancelAll = false
            },
            onDismiss = { confirmCancelAll = false },
        )
    }

    PageScaffold(
        title = t("已下载"),
        onBack = onBack,
        trailing = {
            if (tab == 0 && downloaded.isNotEmpty()) {
                Text(
                    text = if (selecting) t("完成") else t("选择"),
                    fontSize = 14.sp,
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable {
                            selecting = !selecting
                            selectedKeys = emptySet()
                        }
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                )
            }
        },
    ) {
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp)) {
                Spacer(Modifier.height(10.dp))
                LibSegmented(
                    options = listOf(
                        "已下载",
                        if (tasks.isEmpty()) "下载任务" else "下载任务 ${tasks.size}",
                    ),
                    selectedIndex = tab,
                    modifier = Modifier.fillMaxWidth(),
                ) { tab = it }
                Spacer(Modifier.height(14.dp))
                if (tab == 0) {
                    if (selecting) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = "已选择 ${selectedKeys.size} 首",
                                fontSize = 12.5.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.weight(1f),
                            )
                            val allSelected = downloaded.isNotEmpty() &&
                                selectedKeys.size == downloaded.size
                            LibPillButton(
                                text = if (allSelected) t("取消全选") else t("全选"),
                            ) {
                                selectedKeys = if (allSelected) {
                                    emptySet()
                                } else {
                                    downloaded.map { it.track.key }.toSet()
                                }
                            }
                            Spacer(Modifier.width(8.dp))
                            LibPillButton(
                                text = t("移除下载"),
                                enabled = selectedKeys.isNotEmpty(),
                                textColor = Color(0xFFFF3B30),
                            ) {
                                pendingRemoval = downloaded.filter {
                                    it.track.key in selectedKeys
                                }
                            }
                        }
                    } else {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = "已下载 ${downloaded.size} 首" +
                                    if (downloaded.isEmpty()) {
                                        ""
                                    } else {
                                        " · ${libFormatBytes(manager.totalBytes())}"
                                    },
                                fontSize = 12.5.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.weight(1f),
                            )
                            LibPillButton(
                                text = t("播放全部"),
                                glyph = PinelyGlyph.Play,
                                filled = true,
                                enabled = downloaded.isNotEmpty(),
                            ) {
                                play(downloaded.map { it.track }, 0)
                            }
                        }
                    }
                } else {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            text = "任务：${tasks.size}",
                            fontSize = 12.5.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.weight(1f),
                        )
                        LibPillButton(
                            text = t("全部暂停"),
                            glyph = PinelyGlyph.Pause,
                            enabled = tasks.any {
                                it.status.isWorking ||
                                    it.status == DownloadStatus.QUEUED
                            },
                        ) {
                            tasks.forEach { manager.pause(it.track) }
                        }
                        Spacer(Modifier.width(8.dp))
                        LibPillButton(
                            text = t("继续全部"),
                            glyph = PinelyGlyph.Play,
                            enabled = tasks.any { it.status.canResume },
                        ) {
                            tasks.filter { it.status.canResume }
                                .forEach { manager.resume(it.track) }
                        }
                    }
                    if (tasks.isNotEmpty()) {
                        Spacer(Modifier.height(10.dp))
                        Row {
                            LibPillButton(text = t("重试失败任务")) {
                                val failed = tasks.filter {
                                    it.status == DownloadStatus.FAILED
                                }
                                if (failed.isEmpty()) {
                                    message(t("没有失败的下载任务"))
                                } else {
                                    failed.forEach { manager.resume(it.track) }
                                }
                            }
                            Spacer(Modifier.width(8.dp))
                            LibPillButton(
                                text = t("取消未完成任务"),
                                textColor = Color(0xFFFF3B30),
                            ) {
                                confirmCancelAll = true
                            }
                        }
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
        }

        if (tab == 0) {
            if (downloaded.isEmpty()) {
                item {
                    LibEmpty(
                        title = t("还没有下载歌曲"),
                        subtitle = t("在歌曲菜单或歌单页面选择下载，即可离线收听"),
                    )
                }
            } else {
                item {
                    PageCard {
                        downloaded.forEachIndexed { index, record ->
                            LibTrackRow(
                                track = record.track,
                                subtitle = listOf(
                                    record.track.artists,
                                    libFormatBytes(record.receivedBytes),
                                ).filter { it.isNotBlank() }.joinToString(" · "),
                                showDivider = index != downloaded.lastIndex,
                                onClick = {
                                    if (selecting) {
                                        selectedKeys = if (record.track.key in selectedKeys) {
                                            selectedKeys - record.track.key
                                        } else {
                                            selectedKeys + record.track.key
                                        }
                                    } else {
                                        play(downloaded.map { it.track }, index)
                                    }
                                },
                                onLongClick = {
                                    if (!selecting) pendingRemoval = listOf(record)
                                },
                                trailing = {
                                    if (selecting) {
                                        val checked = record.track.key in selectedKeys
                                        Box(
                                            modifier = Modifier
                                                .size(24.dp)
                                                .clip(CircleShape)
                                                .background(
                                                    if (checked) {
                                                        MaterialTheme.colorScheme.onSurface
                                                    } else {
                                                        MaterialTheme.colorScheme.surfaceVariant
                                                    },
                                                ),
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            if (checked) {
                                                PinelyIcon(
                                                    glyph = PinelyGlyph.Check,
                                                    color = MaterialTheme.colorScheme.surface,
                                                    size = 13.dp,
                                                )
                                            }
                                        }
                                        Spacer(Modifier.width(4.dp))
                                    } else {
                                        LibIconButton(
                                            glyph = PinelyGlyph.Trash,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            size = 19,
                                        ) {
                                            pendingRemoval = listOf(record)
                                        }
                                    }
                                },
                            )
                        }
                    }
                }
            }
        } else {
            if (tasks.isEmpty()) {
                item { LibEmpty(title = t("暂无下载任务")) }
            } else {
                item {
                    PageCard {
                        tasks.forEachIndexed { index, record ->
                            Column {
                                LibTrackRow(
                                    track = record.track,
                                    subtitle = record.errorMessage
                                        ?: record.status.label,
                                    showDivider = false,
                                    trailing = {
                                        when {
                                            record.status.canResume -> LibIconButton(
                                                glyph = PinelyGlyph.Play,
                                            ) { manager.resume(record.track) }
                                            record.status.isWorking ||
                                                record.status == DownloadStatus.QUEUED ->
                                                LibIconButton(
                                                    glyph = PinelyGlyph.Pause,
                                                ) { manager.pause(record.track) }
                                        }
                                        LibIconButton(
                                            glyph = PinelyGlyph.Close,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            size = 19,
                                        ) { manager.delete(record.track) }
                                    },
                                )
                                val progress = record.progress
                                if (progress != null &&
                                    record.status != DownloadStatus.QUEUED
                                ) {
                                    Column(
                                        modifier = Modifier.padding(
                                            start = 86.dp,
                                            end = 20.dp,
                                            bottom = 10.dp,
                                        ),
                                    ) {
                                        LinearProgressIndicator(
                                            progress = { progress },
                                            modifier = Modifier.fillMaxWidth(),
                                            color = MaterialTheme.colorScheme.onSurface,
                                            trackColor = MaterialTheme.colorScheme.surfaceVariant,
                                        )
                                        Spacer(Modifier.height(4.dp))
                                        Text(
                                            text = "${libFormatBytes(record.receivedBytes)} / " +
                                                libFormatBytes(record.expectedBytes),
                                            fontSize = 10.5.sp,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                    }
                                }
                                if (index != tasks.lastIndex) {
                                    HorizontalDivider(
                                        modifier = Modifier.padding(start = 86.dp, end = 20.dp),
                                        thickness = 0.5.dp,
                                        color = MaterialTheme.colorScheme.outlineVariant,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 本地音乐 (MediaStore scan + file import; iOS LocalMusicView shape)
// ---------------------------------------------------------------------------

private fun libLocalPermission(): String =
    if (Build.VERSION.SDK_INT >= 33) {
        Manifest.permission.READ_MEDIA_AUDIO
    } else {
        Manifest.permission.READ_EXTERNAL_STORAGE
    }

private fun libHasLocalPermission(context: Context): Boolean =
    ContextCompat.checkSelfPermission(
        context,
        libLocalPermission(),
    ) == PackageManager.PERMISSION_GRANTED

/** Local files ride as Track with the content:// URI as id (see header). */
private fun LocalTrack.toLocalTrack(): Track = Track(
    id = contentUri.toString(),
    platform = MusicPlatform.NETEASE,
    title = title.ifBlank { "未知歌曲" },
    artists = artist,
    album = album,
    coverUrl = null,
    durationMs = durationMs,
    subtitle = "本地音乐",
)

private data class LibImportedLocal(
    val uri: Uri,
    val title: String,
    val artist: String,
    val durationMs: Long,
) {
    fun toTrack(): Track = Track(
        id = uri.toString(),
        platform = MusicPlatform.NETEASE,
        title = title.ifBlank { "未知歌曲" },
        artists = artist,
        durationMs = durationMs,
        subtitle = "本地音乐",
    )
}

private fun libReadImported(context: Context, uri: Uri): LibImportedLocal {
    var title = ""
    var artist = ""
    var durationMs = 0L
    runCatching {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(context, uri)
            title = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_TITLE,
            ).orEmpty()
            artist = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_ARTIST,
            ).orEmpty()
            durationMs = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_DURATION,
            )?.toLongOrNull() ?: 0L
        } finally {
            retriever.release()
        }
    }
    if (title.isBlank()) {
        title = runCatching {
            context.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        }.getOrNull().orEmpty().substringBeforeLast('.')
    }
    return LibImportedLocal(uri, title, artist, durationMs)
}

@Composable
fun LocalMusicPage(
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var granted by remember { mutableStateOf(libHasLocalPermission(context)) }
    var deniedOnce by remember { mutableStateOf(false) }
    var scanned by remember { mutableStateOf<List<LocalTrack>?>(null) }
    var scanning by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf("") }
    val importPrefs = remember {
        context.applicationContext.getSharedPreferences(
            "pinely-local-music",
            Context.MODE_PRIVATE,
        )
    }
    var imported by remember { mutableStateOf<List<LibImportedLocal>>(emptyList()) }

    fun rescan() {
        if (!libHasLocalPermission(context)) return
        scanning = true
        scope.launch {
            scanned = runCatching { LocalMusicScanner(context).scan() }
                .getOrDefault(emptyList())
            scanning = false
        }
    }

    LaunchedEffect(Unit) {
        val saved = importPrefs.getStringSet("uris", emptySet()).orEmpty()
        if (saved.isNotEmpty()) {
            imported = withContext(Dispatchers.IO) {
                saved.mapNotNull { raw ->
                    runCatching { libReadImported(context, Uri.parse(raw)) }.getOrNull()
                }
            }
        }
        if (granted) rescan()
    }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { ok ->
        granted = ok
        if (ok) {
            deniedOnce = false
            rescan()
        } else {
            deniedOnce = true
        }
    }
    val importLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.GetMultipleContents(),
    ) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            val added = withContext(Dispatchers.IO) {
                uris.mapNotNull { uri ->
                    runCatching {
                        context.contentResolver.takePersistableUriPermission(
                            uri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION,
                        )
                    }
                    runCatching { libReadImported(context, uri) }.getOrNull()
                }
            }
            if (added.isEmpty()) {
                message(t("导入失败，换个音频文件试试"))
            } else {
                val merged = (imported + added)
                    .distinctBy { it.uri.toString() }
                imported = merged
                importPrefs.edit()
                    .putStringSet("uris", merged.map { it.uri.toString() }.toSet())
                    .apply()
            }
        }
    }

    val scannedTracks = scanned.orEmpty().map { it.toLocalTrack() }
    val importedTracks = imported.map { it.toTrack() }
    val allTracks = (importedTracks + scannedTracks)
        .distinctBy { it.id }
    val shown = if (query.isBlank()) {
        allTracks
    } else {
        allTracks.filter {
            it.title.contains(query, ignoreCase = true) ||
                it.artists.contains(query, ignoreCase = true) ||
                it.album.contains(query, ignoreCase = true)
        }
    }
    val sizeById = remember(scanned) {
        scanned.orEmpty().associate { it.contentUri.toString() to it.sizeBytes }
    }

    PageScaffold(
        title = t("本地音乐"),
        onBack = onBack,
        trailing = {
            LibIconButton(glyph = PinelyGlyph.Plus) {
                importLauncher.launch("audio/*")
            }
        },
    ) {
        if (!granted) {
            item {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 24.dp, vertical = 48.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    PinelyIcon(
                        glyph = PinelyGlyph.MusicNote,
                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.55f),
                        size = 38.dp,
                    )
                    Spacer(Modifier.height(14.dp))
                    Text(
                        text = if (deniedOnce) {
                            "没有读取本地音频的权限，Pinely 读不到手机里的歌曲。" +
                                "点下面重新授权，或者去系统设置里给 Pinely 打开「音乐和音频」权限。"
                        } else {
                            "Pinely 需要读取本地音频的权限，才能把手机里的歌曲列出来播放。"
                        },
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                    Spacer(Modifier.height(18.dp))
                    LibPillButton(text = t("授权读取本地音乐"), filled = true) {
                        permissionLauncher.launch(libLocalPermission())
                    }
                    if (deniedOnce) {
                        Spacer(Modifier.height(10.dp))
                        LibPillButton(text = t("去系统设置")) {
                            runCatching {
                                context.startActivity(
                                    Intent(
                                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                        Uri.parse("package:${context.packageName}"),
                                    ),
                                )
                            }.onFailure { message(t("打不开系统设置，请手动到设置里授权")) }
                        }
                    }
                    Spacer(Modifier.height(18.dp))
                    LibPillButton(text = t("导入音频文件"), glyph = PinelyGlyph.Plus) {
                        importLauncher.launch("audio/*")
                    }
                }
            }
        }

        if (granted || importedTracks.isNotEmpty()) {
            item {
                Column(modifier = Modifier.padding(horizontal = 16.dp)) {
                    Spacer(Modifier.height(10.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            text = "本地歌曲 ${allTracks.size} 首",
                            fontSize = 12.5.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.weight(1f),
                        )
                        LibPillButton(text = t("导入音频文件"), glyph = PinelyGlyph.Plus) {
                            importLauncher.launch("audio/*")
                        }
                        Spacer(Modifier.width(8.dp))
                        LibPillButton(
                            text = t("播放全部"),
                            glyph = PinelyGlyph.Play,
                            filled = true,
                            enabled = shown.isNotEmpty(),
                        ) {
                            play(shown, 0)
                        }
                    }
                    if (allTracks.isNotEmpty()) {
                        Spacer(Modifier.height(12.dp))
                        OutlinedTextField(
                            value = query,
                            onValueChange = { query = it },
                            placeholder = { Text(t("搜索歌曲、歌手")) },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    Spacer(Modifier.height(8.dp))
                }
            }
            when {
                scanning && scanned == null -> item {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 48.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        CircularProgressIndicator(
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                    }
                }
                shown.isEmpty() -> item {
                    LibEmpty(
                        title = t("还没有本地音乐"),
                        subtitle = t("从「文件」导入音频，离线也能播放"),
                    )
                }
                else -> item {
                    PageCard {
                        shown.forEachIndexed { index, track ->
                            val size = sizeById[track.id]
                            LibTrackRow(
                                track = track,
                                subtitle = listOf(
                                    track.artists,
                                    track.album,
                                    size?.let { libFormatBytes(it) } ?: "",
                                ).filter { it.isNotBlank() }.joinToString(" · ")
                                    .ifBlank { "本地音乐" },
                                trailingText = if (track.durationMs > 0) {
                                    formatDuration(track.durationMs)
                                } else {
                                    null
                                },
                                showDivider = index != shown.lastIndex,
                                onClick = { play(shown, index) },
                            )
                        }
                    }
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 资料库 (iOS LibraryView aggregate + LikedSongsView / 跨平台收藏 inside)
// ---------------------------------------------------------------------------

private enum class LibRoute {
    MAIN, FAVORITES, CROSS_FAVORITES, LOCAL_PLAYLISTS, DOWNLOADED,
    LOCAL_MUSIC, RECENT, REPORT, DAILY, CLOUD,
}

private fun libMergedFavorites(
    store: LocalStore,
    cross: CrossPlatformFavoritesStore,
): List<Track> {
    val seen = HashSet<String>()
    return (cross.favorites.value + store.favorites())
        .filter { seen.add(it.key) }
}

@Composable
fun LibraryPage(
    store: LocalStore,
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
    openPlaylist: (Playlist) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val libraryClients = remember { LibraryData.clients(context) }
    var route by remember { mutableStateOf(LibRoute.MAIN) }
    BackHandler(enabled = route != LibRoute.MAIN) { route = LibRoute.MAIN }

    when (route) {
        LibRoute.FAVORITES -> {
            LibFavoritesPage(
                store = store,
                onBack = { route = LibRoute.MAIN },
                play = play,
                message = message,
            )
            return
        }
        LibRoute.CROSS_FAVORITES -> {
            LibCrossFavoritesPage(
                store = store,
                onBack = { route = LibRoute.MAIN },
                play = play,
                message = message,
            )
            return
        }
        LibRoute.LOCAL_PLAYLISTS -> {
            LocalPlaylistsPage(
                store = store,
                onBack = { route = LibRoute.MAIN },
                play = play,
                message = message,
                openPlatformPlaylist = openPlaylist,
            )
            return
        }
        LibRoute.DOWNLOADED -> {
            DownloadedPage(
                onBack = { route = LibRoute.MAIN },
                play = play,
                message = message,
            )
            return
        }
        LibRoute.LOCAL_MUSIC -> {
            LocalMusicPage(
                onBack = { route = LibRoute.MAIN },
                play = play,
                message = message,
            )
            return
        }
        LibRoute.RECENT -> {
            RecentPlaysPage(
                store = store,
                clients = libraryClients,
                onBack = { route = LibRoute.MAIN },
                play = play,
                message = message,
            )
            return
        }
        LibRoute.REPORT -> {
            ListeningReportPage(
                clients = libraryClients,
                onBack = { route = LibRoute.MAIN },
                message = message,
            )
            return
        }
        LibRoute.DAILY -> {
            LibDailyPage(
                onBack = { route = LibRoute.MAIN },
                play = play,
            )
            return
        }
        LibRoute.CLOUD -> {
            LibCloudPage(
                onBack = { route = LibRoute.MAIN },
                play = play,
            )
            return
        }
        LibRoute.MAIN -> Unit
    }

    val crossFavorites = remember { LibraryData.favorites(context) }
    val crossList = rememberFlowValue(crossFavorites.favorites)
    val localPlaylistsStore = remember { LibraryData.localPlaylists(context) }
    val localPlaylists = rememberFlowValue(localPlaylistsStore.playlists)
    val downloadManager = remember { LibraryData.downloads(context) }
    val downloadRecords = rememberFlowValue(downloadManager.records)
    val recentStore = remember { LibraryData.recent(context) }
    val recentEntries = rememberFlowValue(recentStore.entries)

    var localMusicCount by remember { mutableStateOf<Int?>(null) }
    var createdPlaylists by remember { mutableStateOf<List<Playlist>>(emptyList()) }
    var subscribedPlaylists by remember { mutableStateOf<List<Playlist>>(emptyList()) }
    var playlistsLoading by remember { mutableStateOf(true) }

    LaunchedEffect(Unit) {
        if (libHasLocalPermission(context)) {
            localMusicCount = runCatching {
                LocalMusicScanner(context).scan().size
            }.getOrNull()
        }
        val clients = LibraryData.clients(context)
        val created = mutableListOf<Playlist>()
        val subscribed = mutableListOf<Playlist>()
        // 网易云: subscribed flag splits 创建 / 收藏.
        runCatching {
            val repository = NeteaseRepository(context)
            val uid = repository.account()?.userId
            if (uid != null && uid > 0) {
                repository.userPlaylists(uid).forEach { summary ->
                    if (summary.subscribed) {
                        subscribed.add(summary.toPlaylist())
                    } else {
                        created.add(summary.toPlaylist())
                    }
                }
            }
        }
        // QQ音乐: only the created bucket enters 创建的歌单 (iOS).
        (clients[MusicPlatform.QQ] as? QQPlatformClientImpl)?.let { qq ->
            if (qq.isLoggedIn()) {
                runCatching { qq.userPlaylists() }.getOrNull()?.let { playlists ->
                    created.addAll(playlists.created)
                    subscribed.addAll(playlists.subscribed)
                }
            }
        }
        // 汽水音乐: own playlists as returned (no created/collected split).
        (clients[MusicPlatform.SODA] as? SodaPlatformClientImpl)?.let { soda ->
            if (soda.isLoggedIn()) {
                runCatching { soda.userPlaylists() }.getOrNull()?.let {
                    created.addAll(it)
                }
            }
        }
        createdPlaylists = created
        subscribedPlaylists = subscribed
        playlistsLoading = false
    }

    val downloadedCount = downloadRecords.count { it.isDownloaded }
    val recentCount = run {
        val keys = recentEntries.map { it.track.key }.toSet()
        recentEntries.size + store.recentPlays().count { it.key !in keys }
    }

    // 横屏封面流 (iOS LibraryView.showsCoverFlow): landscape + the
    // 设置 switch on + at least one playlist to browse replaces the
    // list with the Cover Flow wall. Portrait, switch off, or no
    // playlists (not logged in anywhere) keeps the list exactly.
    val coverFlowEnabled = rememberCoverFlowEnabled()
    val isLandscape = LocalConfiguration.current.orientation ==
        Configuration.ORIENTATION_LANDSCAPE
    if (coverFlowEnabled && isLandscape) {
        val coverFlowItems = buildList {
            localPlaylists.forEach { playlist ->
                add(
                    LibCoverFlowItem(
                        id = "local:${playlist.id}",
                        title = playlist.name,
                        subtitle = "${playlist.trackCount} 首",
                        coverUrl = playlist.entries.firstOrNull()?.track?.coverUrl,
                        platform = null,
                        badge = t("本地歌单"),
                        onOpen = { route = LibRoute.LOCAL_PLAYLISTS },
                    ),
                )
            }
            (createdPlaylists + subscribedPlaylists).forEach { playlist ->
                add(
                    LibCoverFlowItem(
                        id = "${playlist.platform.name}:${playlist.id}",
                        title = playlist.name,
                        subtitle = "${playlist.trackCount} 首",
                        coverUrl = playlist.coverUrl,
                        platform = playlist.platform,
                        badge = null,
                        onOpen = { openPlaylist(playlist) },
                    ),
                )
            }
        }.distinctBy { it.id }
        if (coverFlowItems.isNotEmpty()) {
            LibCoverFlowPage(items = coverFlowItems, onBack = onBack)
            return
        }
    }

    PageScaffold(title = t("资料库"), onBack = onBack) {
        item { PageSectionHeader(t("我的音乐")) }
        item {
            PageCard {
                PageRow(
                    title = t("我喜欢的音乐"),
                    glyph = PinelyGlyph.Heart,
                    glyphColor = PinelyColors.FavoriteRed,
                    titleColor = PinelyColors.FavoriteRed,
                    onClick = { route = LibRoute.FAVORITES },
                )
                PageRow(
                    title = t("我的歌单"),
                    value = "${localPlaylists.size} 个",
                    glyph = PinelyGlyph.Weave,
                    onClick = { route = LibRoute.LOCAL_PLAYLISTS },
                )
                // iOS LibraryView order: 每日推荐 after 我的歌单，
                // 音乐云盘 after 收藏.
                PageRow(
                    title = t("每日推荐"),
                    glyph = PinelyGlyph.Calendar,
                    onClick = { route = LibRoute.DAILY },
                )
                PageRow(
                    title = t("最近播放"),
                    value = "$recentCount 首",
                    glyph = PinelyGlyph.Clock,
                    onClick = { route = LibRoute.RECENT },
                )
                PageRow(
                    title = t("跨平台收藏"),
                    value = "${crossList.size} 首",
                    glyph = PinelyGlyph.HeartCircle,
                    onClick = { route = LibRoute.CROSS_FAVORITES },
                )
                PageRow(
                    title = t("音乐云盘"),
                    glyph = PinelyGlyph.DownloadCircle,
                    onClick = { route = LibRoute.CLOUD },
                )
                PageRow(
                    title = t("听歌报告"),
                    glyph = PinelyGlyph.Wave,
                    showDivider = false,
                    onClick = { route = LibRoute.REPORT },
                )
            }
        }
        item { Spacer(Modifier.height(16.dp)) }
        item {
            PageCard {
                PageRow(
                    title = t("已下载"),
                    value = "$downloadedCount 首",
                    glyph = PinelyGlyph.DownloadCircle,
                    glyphColor = PinelyColors.SpecifiedBlue,
                    onClick = { route = LibRoute.DOWNLOADED },
                )
                PageRow(
                    title = t("本地音乐"),
                    value = localMusicCount?.let { "$it 首" },
                    glyph = PinelyGlyph.Layers,
                    showDivider = false,
                    onClick = { route = LibRoute.LOCAL_MUSIC },
                )
            }
        }

        if (localPlaylists.isNotEmpty() || createdPlaylists.isNotEmpty()) {
            item { PageSectionHeader(t("创建的歌单")) }
            item {
                PageCard {
                    localPlaylists.forEachIndexed { index, playlist ->
                        LibPlaylistRow(
                            name = playlist.name,
                            coverUrl = playlist.entries.firstOrNull()?.track?.coverUrl,
                            badge = t("本地歌单"),
                            trackCount = playlist.trackCount.toLong(),
                            showDivider = index != localPlaylists.lastIndex ||
                                createdPlaylists.isNotEmpty(),
                        ) { route = LibRoute.LOCAL_PLAYLISTS }
                    }
                    createdPlaylists.forEachIndexed { index, playlist ->
                        LibPlaylistRow(
                            name = playlist.name,
                            coverUrl = playlist.coverUrl,
                            platform = playlist.platform,
                            trackCount = playlist.trackCount,
                            showDivider = index != createdPlaylists.lastIndex,
                        ) { openPlaylist(playlist) }
                    }
                }
            }
        }
        if (subscribedPlaylists.isNotEmpty()) {
            item { PageSectionHeader(t("收藏的歌单")) }
            item {
                PageCard {
                    subscribedPlaylists.forEachIndexed { index, playlist ->
                        LibPlaylistRow(
                            name = playlist.name,
                            coverUrl = playlist.coverUrl,
                            platform = playlist.platform,
                            trackCount = playlist.trackCount,
                            showDivider = index != subscribedPlaylists.lastIndex,
                        ) { openPlaylist(playlist) }
                    }
                }
            }
        }
        if (playlistsLoading) {
            item {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 18.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.size(22.dp),
                        strokeWidth = 2.dp,
                    )
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 横屏封面流 (iOS CoverFlowView / CoverFlowMath, verbatim geometry)
// ---------------------------------------------------------------------------

/**
 * Live 设置 → 横屏封面流 value. Observed via the settings prefs so a
 * toggle in 设置 takes effect without recreating this page (a fresh
 * AppSettings instance would not see the settings page's writes).
 */
@Composable
private fun rememberCoverFlowEnabled(): Boolean {
    val context = LocalContext.current
    val prefs = remember {
        context.applicationContext.getSharedPreferences(
            AppSettings.PREFS_NAME,
            Context.MODE_PRIVATE,
        )
    }
    var enabled by remember {
        mutableStateOf(prefs.getBoolean(AppSettings.KEY_COVER_FLOW, true))
    }
    DisposableEffect(prefs) {
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == AppSettings.KEY_COVER_FLOW) {
                enabled = prefs.getBoolean(AppSettings.KEY_COVER_FLOW, true)
            }
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    return enabled
}

private data class LibCoverFlowItem(
    val id: String,
    val title: String,
    val subtitle: String,
    val coverUrl: String?,
    val platform: MusicPlatform?,
    val badge: String?,
    val onOpen: () -> Unit,
)

/** iOS CoverFlowMath, ported 1:1. */
private object LibCoverFlowMath {
    /** Horizontal distance between neighbouring cover centres. */
    fun stride(coverSize: Float): Float = coverSize * 0.62f

    fun clampedIndex(index: Int, count: Int): Int =
        if (count <= 0) 0 else index.coerceIn(0, count - 1)

    /** Y rotation: side covers turn toward the centre, saturating. */
    fun rotationDegrees(distance: Float): Float =
        -distance.coerceIn(-2f, 2f) * 32f

    fun scale(distance: Float): Float =
        1f - minOf(kotlin.math.abs(distance), 3f) * 0.09f

    fun opacity(distance: Float): Float =
        1f - minOf(kotlin.math.abs(distance), 4f) * 0.14f

    /** Rubber-banding past either end of the strip. */
    fun rubberBanded(position: Float, count: Int): Float {
        if (count <= 0) return 0f
        val last = (count - 1).toFloat()
        return when {
            position < 0f -> position * 0.35f
            position > last -> last + (position - last) * 0.35f
            else -> position
        }
    }
}

/**
 * 横屏封面流 — landscape library browsing: covers with a floor
 * reflection flip past the centre, a light haptic tick per cover, tap
 * a side cover to centre it, tap the centred cover to open it (iOS
 * CoverFlowView behaviour). Manual drag + snap, same as iOS.
 */
@Composable
private fun LibCoverFlowPage(items: List<LibCoverFlowItem>, onBack: () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background),
    ) {
        PageHeader(title = t("资料库"), onBack = onBack)
        LibCoverFlow(
            items = items,
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                // Clear the floating mini player / tab capsule; iOS
                // hides the tab row here (PinelyApp wiring point).
                .padding(bottom = 72.dp),
        )
    }
}

@Composable
private fun LibCoverFlow(items: List<LibCoverFlowItem>, modifier: Modifier = Modifier) {
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    val density = LocalDensity.current
    // Centred position in covers (fractional while dragging), iOS `position`.
    val position = remember { Animatable(0f) }
    // Synchronous drag accumulator; Animatable snaps are async, so
    // reading position.value mid-drag would lag behind the finger.
    var dragPosition by remember {
        androidx.compose.runtime.mutableFloatStateOf(0f)
    }
    val centredIndex = LibCoverFlowMath.clampedIndex(
        kotlin.math.round(position.value).toInt(),
        items.size,
    )

    // Light tick per cover passed (iOS UISelectionFeedbackGenerator).
    var lastHapticIndex by remember { mutableIntStateOf(-1) }
    LaunchedEffect(centredIndex) {
        if (lastHapticIndex >= 0 && centredIndex != lastHapticIndex) {
            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        }
        lastHapticIndex = centredIndex
    }

    fun moveTo(index: Int) {
        val target = LibCoverFlowMath.clampedIndex(index, items.size).toFloat()
        scope.launch {
            // iOS spring(response: 0.42, dampingFraction: 0.86).
            position.animateTo(
                target,
                spring(dampingRatio = 0.86f, stiffness = 224f),
            )
        }
    }

    BoxWithConstraints(
        modifier = modifier
            .clip(RoundedCornerShape(0.dp))
            .semantics { contentDescription = t("封面流") },
    ) {
        // Size by total column height (cover + reflection + labels
        // ≈ 1.34×cover + 56) so the centred cover never overflows.
        val coverSizeDp = minOf(
            230f,
            maxOf(120f, (maxHeight.value - 56f) / 1.34f),
        ).dp
        val stridePx = with(density) {
            LibCoverFlowMath.stride(coverSizeDp.toPx())
        }
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(items.size, stridePx) {
                    val velocityTracker = VelocityTracker()
                    detectHorizontalDragGestures(
                        onDragStart = {
                            dragPosition = position.value
                            velocityTracker.resetTracking()
                        },
                        onDragEnd = {
                            // Flick velocity carries one extra cover at
                            // most; the snap itself stays predictable.
                            val velocityX = velocityTracker.calculateVelocity().x
                            val flick = (-velocityX * 0.18f / stridePx)
                                .coerceIn(-1f, 1f)
                            moveTo(
                                kotlin.math.round(position.value + flick).toInt(),
                            )
                        },
                        onDragCancel = {
                            moveTo(kotlin.math.round(position.value).toInt())
                        },
                    ) { change, dragAmount ->
                        velocityTracker.addPosition(
                            change.uptimeMillis,
                            change.position,
                        )
                        dragPosition -= dragAmount / stridePx
                        val target = LibCoverFlowMath.rubberBanded(
                            dragPosition,
                            items.size,
                        )
                        scope.launch { position.snapTo(target) }
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            items.forEachIndexed { index, item ->
                val distance = index - position.value
                if (kotlin.math.abs(distance) <= 4.5f) {
                    key(item.id) {
                        LibCoverFlowCover(
                            item = item,
                            coverSize = coverSizeDp,
                            distance = distance,
                            modifier = Modifier
                                .offset(
                                    x = with(density) {
                                        (distance * stridePx).toDp()
                                    },
                                )
                                .zIndex(100f - kotlin.math.abs(distance)),
                            onClick = {
                                if (index == centredIndex) {
                                    item.onOpen()
                                } else {
                                    moveTo(index)
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun LibCoverFlowCover(
    item: LibCoverFlowItem,
    coverSize: androidx.compose.ui.unit.Dp,
    distance: Float,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val density = LocalDensity.current
    Column(
        modifier = modifier
            .graphicsLayer {
                val scale = LibCoverFlowMath.scale(distance)
                scaleX = scale
                scaleY = scale
                alpha = LibCoverFlowMath.opacity(distance)
                rotationY = LibCoverFlowMath.rotationDegrees(distance)
                // iOS perspective 0.55: a short camera distance keeps
                // the 3D turn pronounced.
                cameraDistance = 10f * density.density
            }
            .clickable(onClick = onClick)
            .semantics {
                contentDescription = "${item.title}，${item.subtitle}"
            }
            .padding(bottom = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        RemoteCover(
            url = item.coverUrl,
            modifier = Modifier.size(coverSize),
            cornerRadius = 14.dp,
            shadowElevation = 10.dp,
        )
        Spacer(Modifier.height(2.dp))
        // Floor reflection: flipped copy fading out under the cover.
        Box(
            modifier = Modifier
                .width(coverSize)
                .height(coverSize * 0.32f)
                .clip(RoundedCornerShape(0.dp))
                .graphicsLayer {
                    compositingStrategy = CompositingStrategy.Offscreen
                }
                .drawWithContent {
                    drawContent()
                    drawRect(
                        brush = Brush.verticalGradient(
                            colors = listOf(
                                Color.Black.copy(alpha = 0.35f),
                                Color.Transparent,
                            ),
                        ),
                        blendMode = BlendMode.DstIn,
                    )
                },
        ) {
            RemoteCover(
                url = item.coverUrl,
                modifier = Modifier
                    // requiredSize: the reflection box is only 0.32×
                    // tall and must clip, not squash, the flipped cover.
                    .requiredSize(coverSize)
                    .graphicsLayer { scaleY = -1f },
                cornerRadius = 14.dp,
                shadowElevation = 0.dp,
            )
        }
        Spacer(Modifier.height(4.dp))
        Column(
            modifier = Modifier
                .width(coverSize + 40.dp)
                .graphicsLayer {
                    alpha = if (kotlin.math.abs(distance) < 0.5f) 1f else 0f
                }
                .offset(y = (-6).dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                text = item.title,
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onBackground,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = item.subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(2.dp))
            val platform = item.platform
            if (platform != null) {
                SourceBadge(platform)
            } else if (item.badge != null) {
                Text(
                    text = item.badge,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .background(MaterialTheme.colorScheme.surfaceVariant)
                        .padding(horizontal = 7.dp, vertical = 3.dp),
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 每日推荐 / 音乐云盘 (iOS DailySongsView / CloudView; 入口在资料库，
// 小字全部 iOS 原文）
// ---------------------------------------------------------------------------

@Composable
private fun LibDailyPage(
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
) {
    val context = LocalContext.current
    var tracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var reload by remember { mutableIntStateOf(0) }

    LaunchedEffect(reload) {
        loading = true
        errorMessage = null
        val repository = NeteaseRepository(context)
        if (!repository.isLoggedIn()) {
            // iOS DailySongsView.load guard, verbatim.
            errorMessage = t("登录后才能查看每日推荐")
            loading = false
            return@LaunchedEffect
        }
        try {
            tracks = repository.dailySongs().map { it.toTrack() }
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            throw e
        } catch (e: Exception) {
            errorMessage = userFacingMessage(
                e,
                "每日推荐加载失败，请稍后重试",
            )
        }
        loading = false
    }

    PageScaffold(title = t("每日推荐"), onBack = onBack) {
        item {
            PageCaption(t("根据你的音乐口味 · 每天 6:00 更新"))
        }
        when {
            loading && tracks.isEmpty() -> item {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 56.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
            errorMessage != null && tracks.isEmpty() -> item {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    LibEmpty(title = errorMessage.orEmpty())
                    TextButton(onClick = { reload++ }) { Text(t("重试")) }
                }
            }
            tracks.isEmpty() -> item {
                LibEmpty(
                    title = t("暂无每日推荐"),
                    subtitle = t("多听几首歌培养口味，每天 6:00 更新"),
                )
            }
            else -> {
                item {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { play(tracks, 0) }
                            .padding(horizontal = 16.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        PinelyIcon(
                            glyph = PinelyGlyph.Play,
                            color = MaterialTheme.colorScheme.onSurface,
                            size = 18.dp,
                        )
                        Spacer(Modifier.width(10.dp))
                        Text(
                            text = t("播放全部"),
                            fontSize = 15.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                    }
                }
                item {
                    PageCard {
                        tracks.forEachIndexed { index, track ->
                            LibTrackRow(
                                track = track,
                                showDivider = index != tracks.lastIndex,
                                onClick = { play(tracks, index) },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun LibCloudPage(
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
) {
    val context = LocalContext.current
    var tracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var sizeInfo by remember { mutableStateOf<String?>(null) }
    var loading by remember { mutableStateOf(true) }
    var reload by remember { mutableIntStateOf(0) }

    LaunchedEffect(reload) {
        loading = true
        try {
            val page = NeteaseRepository(context).cloudSongs()
            tracks = page.tracks
            val size = page.sizeBytes
            val maxSize = page.maxSizeBytes
            sizeInfo = if (size != null && maxSize != null && maxSize > 0) {
                // iOS CloudView size line, verbatim format.
                "已使用 ${"%.1f".format(size / 1_073_741_824.0)} GB / " +
                    "${"%.0f".format(maxSize / 1_073_741_824.0)} GB"
            } else {
                null
            }
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            throw e
        } catch (_: Exception) {
            // iOS CloudView.load swallows failure into the empty state.
            tracks = emptyList()
        }
        loading = false
    }

    PageScaffold(title = t("音乐云盘"), onBack = onBack) {
        if (sizeInfo != null || tracks.isNotEmpty()) {
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = sizeInfo.orEmpty(),
                        fontSize = 11.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.weight(1f),
                    )
                    if (tracks.isNotEmpty()) {
                        Row(
                            modifier = Modifier.clickable { play(tracks, 0) },
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            PinelyIcon(
                                glyph = PinelyGlyph.Play,
                                color = MaterialTheme.colorScheme.onSurface,
                                size = 16.dp,
                            )
                            Spacer(Modifier.width(6.dp))
                            Text(
                                text = t("播放全部"),
                                fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                        }
                    }
                }
            }
        }
        when {
            loading && tracks.isEmpty() -> item {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 56.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
            tracks.isEmpty() -> item {
                LibEmpty(
                    title = t("云盘还没有歌曲"),
                    subtitle = t("在网易云音乐客户端上传的歌曲会出现在这里"),
                )
            }
            else -> item {
                PageCard {
                    tracks.forEachIndexed { index, track ->
                        LibTrackRow(
                            track = track,
                            showDivider = index != tracks.lastIndex,
                            onClick = { play(tracks, index) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun LibPlaylistRow(
    name: String,
    coverUrl: String?,
    badge: String? = null,
    platform: MusicPlatform? = null,
    trackCount: Long,
    showDivider: Boolean = true,
    onClick: () -> Unit,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onClick)
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RemoteCover(
                url = coverUrl,
                modifier = Modifier.size(40.dp),
                cornerRadius = 8.dp,
                shadowElevation = 2.dp,
            )
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = name.ifBlank { t("未命名歌单") },
                    fontSize = 14.sp,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(3.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (platform != null) {
                        SourceBadge(platform)
                        Spacer(Modifier.width(6.dp))
                    } else if (badge != null) {
                        Text(
                            text = badge,
                            fontSize = 10.sp,
                            fontWeight = FontWeight.SemiBold,
                            // 黑白随深浅 (not a blue exception).
                            color = MaterialTheme.colorScheme
                                .onSurfaceVariant,
                            modifier = Modifier
                                .clip(RoundedCornerShape(50))
                                .background(
                                    MaterialTheme.colorScheme.surfaceVariant,
                                )
                                .padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                        Spacer(Modifier.width(6.dp))
                    }
                    Text(
                        text = "$trackCount 首",
                        fontSize = 11.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            PinelyIcon(
                glyph = PinelyGlyph.ChevronRight,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                size = 16.dp,
            )
        }
        if (showDivider) PageDivider(startIndent = 76)
    }
}

/**
 * 我喜欢的音乐 (iOS LikedSongsView): platform switcher over each
 * platform's own liked playlist pulled from the server, default tab =
 * 常用音乐软件 (first signed-in platform when the common one is signed
 * out). Header + rows mirror the iOS compact playlist header: cover,
 * title + 首数/播放次数， 播放全部 capsule + download circle +
 * heart/plus circle, then cover/title/VIP/歌手/红心/时长 rows.
 * Device-local hearts merge in behind the platform list; they are
 * never the whole page on their own.
 */
@Composable
fun LikedSongsPage(
    store: LocalStore,
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
) {
    LibFavoritesPage(store = store, onBack = onBack, play = play, message = message)
}

@Composable
private fun LibFavoritesPage(
    store: LocalStore,
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val cross = remember { LibraryData.favorites(context) }
    val crossList = rememberFlowValue(cross.favorites)
    val clients = remember { LibraryData.clients(context) }
    val platforms = MusicPlatform.entries
    var platformIndex by remember {
        val initial = LikedPlaylists.initialPlatform(
            common = store.commonPlatform,
            signedIn = LikedPlaylists.signedInPlatforms(context, clients),
        )
        mutableIntStateOf(platforms.indexOf(initial).coerceAtLeast(0))
    }
    val platform = platforms[platformIndex]
    // Per-platform results survive tab switches (iOS keeps platformRef);
    // 重试 evicts the current platform's entry and refetches.
    val cache = remember { mutableMapOf<MusicPlatform, LikedPlaylistResult>() }
    var result by remember { mutableStateOf<LikedPlaylistResult?>(null) }
    var loading by remember { mutableStateOf(true) }
    var reloadKey by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()

    LaunchedEffect(platform, reloadKey) {
        val cached = cache[platform]
        if (cached != null) {
            result = cached
            loading = false
            return@LaunchedEffect
        }
        loading = true
        result = null
        val loaded = LikedPlaylists.load(context, platform, clients)
        cache[platform] = loaded
        result = loaded
        loading = false
    }

    val localTracks = remember(crossList, platform, reloadKey) {
        libMergedFavorites(store, cross).filter { it.platform == platform }
    }
    val shown = remember(result, localTracks) {
        LikedPlaylists.merge(result?.tracks.orEmpty(), localTracks)
    }
    val playlist = result?.playlist
    val headerCount = maxOf(
        shown.size.toLong(),
        playlist?.trackCount ?: 0L,
    )
    val coverUrl = playlist?.coverUrl ?: shown.firstOrNull()?.coverUrl

    fun retry() {
        cache.remove(platform)
        reloadKey += 1
    }

    fun removeShown(track: Track) {
        result?.let { current ->
            val updated = current.copy(
                tracks = current.tracks.filterNot { it.key == track.key },
            )
            cache[platform] = updated
            result = updated
        }
    }

    fun onHeart(track: Track) {
        val isPlatformTrack = result?.tracks?.any { it.key == track.key } == true
        when {
            // Local-only heart: removing it removes the row.
            !isPlatformTrack -> {
                cross.remove(track)
                if (store.isFavorite(track)) store.toggleFavorite(track)
                message(t("已取消收藏"))
            }
            // 网易云： unlike syncs to the platform (iOS likeTrack).
            platform == MusicPlatform.NETEASE -> {
                cross.remove(track)
                if (store.isFavorite(track)) store.toggleFavorite(track)
                removeShown(track)
                message(t("已取消收藏"))
                scope.launch {
                    runCatching { LikedPlaylists.neteaseUnlike(context, track) }
                        .onFailure { error ->
                            message(
                                userFacingMessage(
                                    error,
                                    t("网易云取消喜欢失败，刷新后可能恢复"),
                                ),
                            )
                        }
                }
            }
            // QQ/汽水 have no verified unlike write (iOS keeps the heart
            // as cross-platform favorite state); never fake a sync.
            else -> {
                if (cross.contains(track) || store.isFavorite(track)) {
                    cross.remove(track)
                    if (store.isFavorite(track)) store.toggleFavorite(track)
                    message(t("已取消收藏"))
                } else {
                    cross.add(track)
                    message(t("已添加到我喜欢的音乐"))
                }
            }
        }
    }

    PageScaffold(title = t("我喜欢的音乐"), onBack = onBack) {
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp)) {
                Spacer(Modifier.height(8.dp))
                LibSegmented(
                    options = platforms.map { t(it.displayName) },
                    selectedIndex = platformIndex,
                    modifier = Modifier.fillMaxWidth(),
                ) { index ->
                    if (index != platformIndex) {
                        // Swap in the target tab's cached result (or a
                        // loading state) immediately; never paint the
                        // previous platform's tracks under the new tab.
                        result = cache[platforms[index]]
                        loading = result == null
                        platformIndex = index
                    }
                }
            }
        }
        if (shown.isNotEmpty()) {
            item {
                Column(modifier = Modifier.padding(horizontal = 16.dp)) {
                    Spacer(Modifier.height(14.dp))
                    Row(verticalAlignment = Alignment.Top) {
                        if (coverUrl != null) {
                            RemoteCover(
                                url = coverUrl,
                                modifier = Modifier.size(104.dp),
                                cornerRadius = 12.dp,
                                shadowElevation = 8.dp,
                            )
                        } else {
                            // No server cover: red tile + white heart,
                            // the liked-list artwork shape.
                            Box(
                                modifier = Modifier
                                    .size(104.dp)
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(
                                        Brush.linearGradient(
                                            listOf(
                                                PinelyColors.FavoriteRed,
                                                Color(0xFFB3122E),
                                            ),
                                        ),
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                PinelyIcon(
                                    glyph = PinelyGlyph.Heart,
                                    color = Color.White,
                                    size = 42.dp,
                                )
                            }
                        }
                        Spacer(Modifier.width(14.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = t("我喜欢的音乐"),
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Bold,
                                color = MaterialTheme.colorScheme.onSurface,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Spacer(Modifier.height(6.dp))
                            Text(
                                text = buildString {
                                    append(t("%lld 首", headerCount))
                                    val playCount = playlist?.playCount ?: 0L
                                    if (playCount > 0L) {
                                        append(" · ")
                                        append(
                                            t(
                                                "%@ 次播放",
                                                formatPlayCount(playCount),
                                            ),
                                        )
                                    } else if (platform != MusicPlatform.NETEASE) {
                                        append(" · ")
                                        append(t(platform.displayName))
                                    }
                                },
                                fontSize = 11.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                            )
                        }
                    }
                    Spacer(Modifier.height(14.dp))
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        // 播放全部 black capsule (white in dark mode).
                        Row(
                            modifier = Modifier
                                .weight(1f)
                                .height(38.dp)
                                .clip(RoundedCornerShape(50))
                                .background(MaterialTheme.colorScheme.onSurface)
                                .clickable { play(shown, 0) },
                            horizontalArrangement = Arrangement.Center,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            PinelyIcon(
                                glyph = PinelyGlyph.Play,
                                color = MaterialTheme.colorScheme.surface,
                                size = 13.dp,
                            )
                            Spacer(Modifier.width(6.dp))
                            Text(
                                text = t("播放全部 (%lld)", shown.size),
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = MaterialTheme.colorScheme.surface,
                                maxLines = 1,
                            )
                        }
                        LibCircleButton(glyph = PinelyGlyph.DownloadCircle) {
                            LibraryData.downloads(context).enqueueAll(shown)
                            message(t("已加入下载"))
                        }
                        if (platform == MusicPlatform.NETEASE) {
                            // 心动模式 (iOS heart circle on the liked list).
                            LibCircleButton(glyph = PinelyGlyph.HeartCircle) {
                                val playlistId = playlist?.id
                                if (playlistId == null) {
                                    message(t("心动模式暂时不可用"))
                                } else {
                                    scope.launch {
                                        val tracks = runCatching {
                                            LikedPlaylists.heartbeat(
                                                context,
                                                playlistId,
                                                shown.random(),
                                            )
                                        }.getOrDefault(emptyList())
                                        if (tracks.isEmpty()) {
                                            message(t("心动模式暂时不可用"))
                                        } else {
                                            play(tracks, 0)
                                            message(t("已开启心动模式"))
                                        }
                                    }
                                }
                            }
                        } else {
                            // QQ/汽水： import into a local playlist (iOS +).
                            LibCircleButton(glyph = PinelyGlyph.Plus) {
                                val (imported, count) = LibraryData
                                    .localPlaylists(context)
                                    .importAsLocalPlaylist(
                                        name = t("我喜欢的音乐"),
                                        intro = "从${platform.displayName}同步导入",
                                        tracks = shown,
                                    )
                                message(
                                    "已导入到本地歌单「${imported.name}」" +
                                        "（$count 首）",
                                )
                            }
                        }
                    }
                    if (result?.state == LikedLoadState.FAILED) {
                        Spacer(Modifier.height(10.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = result?.errorMessage
                                    ?: t("歌单加载失败"),
                                fontSize = 11.5.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.weight(1f),
                            )
                            LibPillButton(text = t("重试")) { retry() }
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                }
            }
            itemsIndexed(shown, key = { _, track -> track.key }) { index, track ->
                LibLikedTrackRow(
                    track = track,
                    onClick = { play(shown, index) },
                    onHeart = { onHeart(track) },
                )
            }
        } else {
            item {
                when {
                    loading -> Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 48.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        CircularProgressIndicator(
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.size(24.dp),
                            strokeWidth = 2.dp,
                        )
                    }
                    else -> Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        LibEmpty(
                            title = when (result?.state) {
                                LikedLoadState.SIGNED_OUT -> when (platform) {
                                    MusicPlatform.NETEASE ->
                                        t("登录后查看你喜欢的音乐")
                                    MusicPlatform.QQ ->
                                        t("登录后查看QQ音乐我喜欢的音乐")
                                    MusicPlatform.SODA ->
                                        t("登录后查看汽水音乐我喜欢的音乐")
                                }
                                LikedLoadState.NOT_FOUND -> when (platform) {
                                    MusicPlatform.NETEASE ->
                                        t("未找到网易云音乐「我喜欢」歌单")
                                    MusicPlatform.QQ ->
                                        t("未找到QQ音乐「我喜欢」歌单")
                                    MusicPlatform.SODA ->
                                        t("未找到汽水音乐「我喜欢」歌单")
                                }
                                LikedLoadState.FAILED -> t("歌单加载失败")
                                else -> t("歌单里还没有歌曲")
                            },
                            subtitle = if (
                                result?.state == LikedLoadState.FAILED
                            ) {
                                result?.errorMessage
                            } else {
                                null
                            },
                        )
                        LibPillButton(text = t("重试")) { retry() }
                    }
                }
            }
        }
    }
}

/** 38dp circle action beside 播放全部 (iOS compact header buttons). */
@Composable
private fun LibCircleButton(glyph: PinelyGlyph, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .size(38.dp)
            .clip(CircleShape)
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        PinelyIcon(
            glyph = glyph,
            color = MaterialTheme.colorScheme.onSurface,
            size = 19.dp,
        )
    }
}

/**
 * Liked-list row at iOS pitch: 44 cover, title + VIP标， 歌手，
 * red heart, fixed-width duration. Every row here is already liked,
 * so the heart is always red (iOS likedHeart).
 */
@Composable
private fun LibLikedTrackRow(
    track: Track,
    onClick: () -> Unit,
    onHeart: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RemoteCover(
            url = track.coverUrl,
            modifier = Modifier.size(44.dp),
            cornerRadius = 8.dp,
            shadowElevation = 3.dp,
        )
        Spacer(Modifier.width(12.dp))
        Column(modifier = Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = track.title.ifBlank { t("未知歌曲") },
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Medium,
                    color = if (track.grey && !track.vip) {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    } else {
                        MaterialTheme.colorScheme.onSurface
                    },
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (track.vip) {
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = "VIP",
                        fontSize = 8.5.sp,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 1,
                        modifier = Modifier
                            .border(
                                width = 1.dp,
                                color = MaterialTheme.colorScheme.onSurface
                                    .copy(alpha = 0.8f),
                                shape = RoundedCornerShape(3.dp),
                            )
                            .padding(horizontal = 4.dp, vertical = 1.dp),
                    )
                }
            }
            Spacer(Modifier.height(2.dp))
            Text(
                text = track.artists.ifBlank {
                    track.album.ifBlank { track.platform.displayName }
                },
                fontSize = 12.5.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Spacer(Modifier.width(4.dp))
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(CircleShape)
                .clickable(onClick = onHeart),
            contentAlignment = Alignment.Center,
        ) {
            PinelyIcon(
                glyph = PinelyGlyph.Heart,
                color = PinelyColors.FavoriteRed,
                size = 17.dp,
            )
        }
        if (track.durationMs > 0L) {
            Text(
                text = formatDuration(track.durationMs),
                fontSize = 11.5.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.End,
                maxLines = 1,
                modifier = Modifier.width(36.dp),
            )
        } else {
            Spacer(Modifier.width(36.dp))
        }
    }
}

@Composable
private fun LibCrossFavoritesPage(
    store: LocalStore,
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val cross = remember { LibraryData.favorites(context) }
    val crossList = rememberFlowValue(cross.favorites)
    var reloadKey by remember { mutableIntStateOf(0) }
    val shown = remember(crossList, reloadKey) {
        libMergedFavorites(store, cross)
    }

    PageScaffold(title = t("跨平台收藏"), onBack = onBack) {
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp)) {
                Spacer(Modifier.height(10.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        text = "${shown.size} 首",
                        fontSize = 12.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.weight(1f),
                    )
                    LibPillButton(
                        text = t("播放全部"),
                        glyph = PinelyGlyph.Play,
                        filled = true,
                        enabled = shown.isNotEmpty(),
                    ) { play(shown, 0) }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
        if (shown.isEmpty()) {
            item { LibEmpty(title = t("还没有跨平台收藏")) }
        } else {
            item {
                PageCard {
                    shown.forEachIndexed { index, track ->
                        LibTrackRow(
                            track = track,
                            subtitle = listOf(
                                track.artists,
                                track.platform.displayName,
                            ).filter { it.isNotBlank() }.joinToString(" · "),
                            showDivider = index != shown.lastIndex,
                            onClick = { play(shown, index) },
                            trailing = {
                                LibIconButton(
                                    glyph = PinelyGlyph.Heart,
                                    color = PinelyColors.FavoriteRed,
                                    size = 20,
                                ) {
                                    cross.remove(track)
                                    if (store.isFavorite(track)) {
                                        store.toggleFavorite(track)
                                    }
                                    reloadKey += 1
                                    message(t("已取消收藏"))
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 听歌报告 (iOS ListeningReportView)
// 口径：网易云/QQ 平台同步站得住时只显示平台同步、不叠加本机统计；
// 同步不到时才显示本机统计并标注。汽水 = 平台同步 + 本机统计，分开标注。
// ---------------------------------------------------------------------------

@Composable
fun ListeningReportPage(
    clients: Map<MusicPlatform, PlatformClient>,
    onBack: () -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    var period by remember { mutableStateOf(ListeningPeriod.WEEK) }
    var platforms by remember { mutableStateOf<List<PlatformListening>>(emptyList()) }
    var syncing by remember { mutableStateOf(true) }
    var detailPlatform by remember { mutableStateOf<MusicPlatform?>(null) }
    var backupVersion by remember { mutableIntStateOf(0) }
    BackHandler(enabled = detailPlatform != null) { detailPlatform = null }

    val reportScope = rememberCoroutineScope()
    val statsExportLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument(
            "application/json",
        ),
    ) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        reportScope.launch {
            val ok = withContext(Dispatchers.IO) {
                runCatching {
                    val bytes = LibraryData.stats(context).exportBackup()
                    context.contentResolver.openOutputStream(uri)
                        ?.use { out -> out.write(bytes) }
                        ?: throw IllegalStateException("写不进这个文件")
                }.isSuccess
            }
            message(if (ok) t("备份文件已导出") else t("导出失败，换个位置再试"))
        }
    }
    val statsImportLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        reportScope.launch {
            val result = withContext(Dispatchers.IO) {
                runCatching {
                    val bytes = context.contentResolver
                        .openInputStream(uri)?.use { it.readBytes() }
                        ?: throw IllegalStateException("读不到这个文件")
                    LibraryData.stats(context).importBackup(bytes)
                }
            }
            result.onSuccess { added ->
                backupVersion += 1
                message(
                    if (added > 0) {
                        "已导入 $added 条听歌记录"
                    } else {
                        "这份备份已经导入过了"
                    },
                )
            }.onFailure { error ->
                message(
                    userFacingMessage(
                        error,
                        "导入失败，这不是 Pinely 本机听歌统计备份文件",
                    ),
                )
            }
        }
    }

    LaunchedEffect(period, backupVersion) {
        syncing = true
        val neteaseWeb = NeteaseWebClient(context)
        val qq = clients[MusicPlatform.QQ] as? QQPlatformClientImpl
        val soda = clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
        val signedIn = mutableSetOf<MusicPlatform>()
        if (neteaseWeb.isLoggedIn) signedIn.add(MusicPlatform.NETEASE)
        if (qq?.isLoggedIn() == true) signedIn.add(MusicPlatform.QQ)
        if (soda?.isLoggedIn() == true) signedIn.add(MusicPlatform.SODA)
        val uid = if (MusicPlatform.NETEASE in signedIn) {
            runCatching { NeteaseRepository(context).account()?.userId }
                .getOrNull()?.takeIf { it > 0 }
        } else {
            null
        }
        val fetcher = ListeningReportFetcher(
            netease = NeteaseExtras(neteaseWeb),
            syncedRowsProvider = { platform, forPeriod ->
                when (platform) {
                    MusicPlatform.QQ -> {
                        val rows = qq?.recentPlays().orEmpty()
                            .filter { it.plays > 0 }
                        val fromMs = LocalListeningStatsStore
                            .periodStartMs(forPeriod, System.currentTimeMillis())
                        rows.filter { row ->
                            when {
                                forPeriod == ListeningPeriod.ALL -> true
                                row.playedAtMs == null -> false
                                else -> row.playedAtMs >= fromMs
                            }
                        }.map { it.track to it.plays }
                            .takeIf { it.isNotEmpty() }
                    }
                    MusicPlatform.SODA -> soda?.recentPlayCounts()
                    MusicPlatform.NETEASE -> null
                }
            },
        )
        val synced = runCatching {
            fetcher.fetchSynced(
                period = period,
                neteaseUid = uid,
                qqSignedIn = MusicPlatform.QQ in signedIn,
                sodaSignedIn = MusicPlatform.SODA in signedIn,
            )
        }.getOrDefault(emptyMap())
        val local = LibraryData.stats(context).platformReports(period)
        platforms = ListeningReportSync.combine(local, synced, signedIn)
        syncing = false
    }

    val detail = platforms.firstOrNull { it.platform == detailPlatform }
    if (detail != null) {
        LibReportDetailPage(
            platform = detail,
            period = period,
            onBack = { detailPlatform = null },
        )
        return
    }

    val total = ListeningReportSync.total(platforms)
    val periods = ListeningPeriod.entries

    PageScaffold(
        title = t("听歌报告"),
        onBack = onBack,
        trailing = {
            if (syncing) {
                CircularProgressIndicator(
                    modifier = Modifier.size(20.dp),
                    strokeWidth = 2.dp,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                Spacer(Modifier.width(4.dp))
            }
            // iOS toolbar ShareLink（分享听歌报告）: renders the summary
            // card to a PNG and shares it; text fallback if the image
            // path fails. Hidden until there is something to share
            // (iOS renderShareCard returns nil at playCount == 0).
            if (total.playCount > 0) {
                TextButton(
                    onClick = {
                        reportScope.launch {
                            val shared = withContext(Dispatchers.IO) {
                                runCatching {
                                    libShareReportCard(
                                        context, period, total, platforms,
                                    )
                                }.isSuccess
                            }
                            if (!shared) {
                                runCatching {
                                    val text = libReportShareText(
                                        period, total, platforms,
                                    )
                                    val intent = Intent(Intent.ACTION_SEND)
                                        .apply {
                                            type = "text/plain"
                                            putExtra(Intent.EXTRA_TEXT, text)
                                        }
                                    context.startActivity(
                                        Intent.createChooser(
                                            intent, t("分享听歌报告"),
                                        ),
                                    )
                                }
                                // No invented failure toast: iOS
                                // ShareLink has no failure text.
                            }
                        }
                    },
                ) {
                    Text(
                        text = t("分享"),
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
        },
    ) {
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp)) {
                Spacer(Modifier.height(10.dp))
                LibSegmented(
                    options = periods.map { it.title },
                    selectedIndex = periods.indexOf(period),
                    modifier = Modifier.fillMaxWidth(),
                ) { period = periods[it] }
                Spacer(Modifier.height(8.dp))
            }
        }
        if (syncing && platforms.isEmpty()) {
            item {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 56.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
        } else if (total.playCount == 0 && platforms.none { it.isSignedIn } && !syncing) {
            item {
                LibEmpty(
                    title = t("这段时间还没有听歌记录"),
                    subtitle = t("播放一些音乐，报告会从这里开始统计"),
                )
            }
        } else {
            item {
                Spacer(Modifier.height(8.dp))
                PageCard {
                    Column(modifier = Modifier.padding(20.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            PinelyIcon(
                                glyph = PinelyGlyph.Wave,
                                color = MaterialTheme.colorScheme.onSurface,
                                size = 18.dp,
                            )
                            Spacer(Modifier.width(8.dp))
                            Text(
                                text = "听歌报告 · ${period.title}",
                                fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = MaterialTheme.colorScheme.onSurface,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                text = "Pinely",
                                fontSize = 12.5.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        Spacer(Modifier.height(16.dp))
                        Text(
                            text = libReportDuration(total.totalSeconds),
                            fontSize = 29.sp,
                            fontWeight = FontWeight.Bold,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                        Spacer(Modifier.height(16.dp))
                        Row(modifier = Modifier.fillMaxWidth()) {
                            LibReportStat(
                                value = "${total.playCount}",
                                label = t("播放次数"),
                                modifier = Modifier.weight(1f),
                            )
                            LibReportStat(
                                value = "${total.distinctTracks}",
                                label = t("听过的歌曲"),
                                modifier = Modifier.weight(1f),
                            )
                            LibReportStat(
                                value = total.topArtists.firstOrNull()?.name ?: "—",
                                label = t("最常听的歌手"),
                                modifier = Modifier.weight(1f),
                            )
                        }
                        total.topTracks.firstOrNull()?.let { top ->
                            Spacer(Modifier.height(16.dp))
                            HorizontalDivider(
                                thickness = 0.5.dp,
                                color = MaterialTheme.colorScheme.outlineVariant,
                            )
                            Spacer(Modifier.height(12.dp))
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                RemoteCover(
                                    url = top.track.coverUrl,
                                    modifier = Modifier.size(40.dp),
                                    cornerRadius = 8.dp,
                                    shadowElevation = 2.dp,
                                )
                                Spacer(Modifier.width(12.dp))
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = t("最常听"),
                                        fontSize = 10.5.sp,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                    Text(
                                        text = "${top.track.title} · ${top.track.artists}",
                                        fontSize = 13.5.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = MaterialTheme.colorScheme.onSurface,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                Text(
                                    text = "${top.plays} 次",
                                    fontSize = 12.5.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                    }
                }
            }
            item { PageSectionHeader(t("各平台听歌时长")) }
            item {
                PageCard {
                    platforms.forEachIndexed { index, platform ->
                        val signedOutEmpty = !platform.isSignedIn &&
                            platform.report.playCount == 0
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    if (signedOutEmpty) {
                                        message(
                                            "登录入口在「我的」页，" +
                                                "登录${platform.displayName}后这里会同步听歌数据",
                                        )
                                    } else {
                                        detailPlatform = platform.platform
                                    }
                                }
                                .padding(horizontal = 16.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            PinelyIcon(
                                glyph = when (platform.platform) {
                                    MusicPlatform.NETEASE -> PinelyGlyph.MusicNote
                                    MusicPlatform.QQ -> PinelyGlyph.HeartCircle
                                    MusicPlatform.SODA -> PinelyGlyph.Droplet
                                },
                                color = MaterialTheme.colorScheme.onSurface,
                                size = 20.dp,
                            )
                            Spacer(Modifier.width(12.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = platform.displayName,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.onSurface,
                                )
                                Text(
                                    text = if (signedOutEmpty) {
                                        t("未登录 · 去登录")
                                    } else {
                                        platform.source.label
                                    },
                                    fontSize = 10.5.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            Column(horizontalAlignment = Alignment.End) {
                                Text(
                                    text = libReportDuration(
                                        platform.report.totalSeconds,
                                    ),
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.onSurface,
                                )
                                Text(
                                    text = "${platform.report.playCount} 次",
                                    fontSize = 11.5.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            Spacer(Modifier.width(6.dp))
                            PinelyIcon(
                                glyph = PinelyGlyph.ChevronRight,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                size = 16.dp,
                            )
                        }
                        if (index != platforms.lastIndex) {
                            PageDivider(startIndent = 54)
                        }
                    }
                }
            }
            item {
                PageCaption(
                    "平台同步的时长按播放次数 × 歌曲长度估算；网易云音乐和 QQ音乐只显示平台同步" +
                        "（Pinely 播放已计入），汽水音乐再加上 Pinely 本机统计，合计为两者相加，" +
                        "本机播放若已同步到平台可能重复计算；同步不到的平台只显示本机统计。",
                )
            }
            if (total.topTracks.isNotEmpty()) {
                item { PageSectionHeader(t("常听歌曲")) }
                item {
                    PageCard {
                        total.topTracks.forEachIndexed { index, ranked ->
                            LibRankedTrackRow(
                                index = index,
                                track = ranked.track,
                                plays = ranked.plays,
                                showDivider = index != total.topTracks.lastIndex,
                            )
                        }
                    }
                }
            }
            if (total.topArtists.isNotEmpty()) {
                item { PageSectionHeader(t("常听歌手")) }
                item {
                    PageCard {
                        total.topArtists.forEachIndexed { index, artist ->
                            LibRankedArtistRow(
                                index = index,
                                name = artist.name,
                                plays = artist.plays,
                                seconds = artist.seconds,
                                showDivider = index != total.topArtists.lastIndex,
                            )
                        }
                    }
                }
            }
        }
            // 本机统计备份 (iOS ListeningReportView section + footer).
            item { PageSectionHeader(t("本机统计备份")) }
            item {
                PageCard {
                    PageRow(
                        title = t("导出本机统计备份"),
                        glyph = PinelyGlyph.Swap,
                        showChevron = false,
                        onClick = {
                            statsExportLauncher.launch(
                                "pinely-listening-stats.json",
                            )
                        },
                    )
                    PageRow(
                        title = t("导入本机统计备份"),
                        glyph = PinelyGlyph.DownloadCircle,
                        showChevron = false,
                        showDivider = false,
                        onClick = {
                            statsImportLauncher.launch(arrayOf("*/*"))
                        },
                    )
                }
                PageCaption(
                    t(
                        "把这台设备上的本机听歌记录导出成备份文件，换设备后在新设备导入即可合并；" +
                            "重复导入同一文件不会重复计算。",
                    ),
                )
            }
    }
}

/**
 * Renders the iOS ListeningReportShareCard content to a PNG in cache
 * and opens the system share sheet (iOS renderShareCard). Monochrome
 * black card / white text per the 黑白 rule; labels are iOS verbatim.
 * Throws on failure so the caller can fall back to text sharing.
 */
private fun libShareReportCard(
    context: Context,
    period: ListeningPeriod,
    total: ListeningReport,
    platforms: List<PlatformListening>,
) {
    val width = 1080
    val played = platforms.filter { it.report.playCount > 0 }
    val top = total.topTracks.firstOrNull()
    val height = 720 +
        (if (played.size > 1) 150 else 0) +
        (if (top != null) 170 else 0)
    val bitmap = android.graphics.Bitmap.createBitmap(
        width, height, android.graphics.Bitmap.Config.ARGB_8888,
    )
    val canvas = android.graphics.Canvas(bitmap)
    canvas.drawColor(android.graphics.Color.BLACK)
    val paint = android.graphics.Paint(
        android.graphics.Paint.ANTI_ALIAS_FLAG,
    ).apply { color = android.graphics.Color.WHITE }
    val pad = 72f
    var y = 120f

    paint.textSize = 44f
    paint.typeface = android.graphics.Typeface.DEFAULT_BOLD
    canvas.drawText("听歌报告 · ${period.title}", pad, y, paint)
    paint.textAlign = android.graphics.Paint.Align.RIGHT
    paint.textSize = 40f
    canvas.drawText("Pinely", width - pad, y, paint)
    paint.textAlign = android.graphics.Paint.Align.LEFT

    y += 150f
    paint.textSize = 104f
    canvas.drawText(libReportDuration(total.totalSeconds), pad, y, paint)

    y += 120f
    val stats = buildList {
        add("${total.playCount}" to "播放次数")
        add("${total.distinctTracks}" to "听过的歌曲")
        total.topArtists.firstOrNull()?.let { add(it.name to "最常听的歌手") }
    }
    val columnWidth = (width - pad * 2) / stats.size
    stats.forEachIndexed { index, (value, label) ->
        val x = pad + columnWidth * index
        paint.typeface = android.graphics.Typeface.DEFAULT_BOLD
        paint.textSize = 52f
        val clipped = if (paint.measureText(value) > columnWidth - 24f) {
            var text = value
            while (text.isNotEmpty() &&
                paint.measureText("$text…") > columnWidth - 24f
            ) {
                text = text.dropLast(1)
            }
            "$text…"
        } else {
            value
        }
        canvas.drawText(clipped, x, y, paint)
        paint.typeface = android.graphics.Typeface.DEFAULT
        paint.textSize = 34f
        paint.alpha = 190
        canvas.drawText(label, x, y + 52f, paint)
        paint.alpha = 255
    }
    y += 52f

    if (played.size > 1) {
        y += 130f
        val platformWidth = (width - pad * 2) / played.size
        played.forEachIndexed { index, platform ->
            val x = pad + platformWidth * index
            paint.typeface = android.graphics.Typeface.DEFAULT_BOLD
            paint.textSize = 44f
            canvas.drawText(
                libReportDuration(platform.report.totalSeconds), x, y, paint,
            )
            paint.typeface = android.graphics.Typeface.DEFAULT
            paint.textSize = 34f
            paint.alpha = 190
            canvas.drawText(platform.displayName, x, y + 52f, paint)
            paint.alpha = 255
        }
        y += 52f
    }

    if (top != null) {
        y += 110f
        paint.typeface = android.graphics.Typeface.DEFAULT
        paint.textSize = 34f
        paint.alpha = 190
        canvas.drawText("最常听", pad, y, paint)
        paint.alpha = 255
        y += 58f
        paint.typeface = android.graphics.Typeface.DEFAULT_BOLD
        paint.textSize = 42f
        val line = "${top.track.title} · ${top.track.artists}"
        val maxWidth = width - pad * 2 - 160f
        val clipped = if (paint.measureText(line) > maxWidth) {
            var text = line
            while (text.isNotEmpty() &&
                paint.measureText("$text…") > maxWidth
            ) {
                text = text.dropLast(1)
            }
            "$text…"
        } else {
            line
        }
        canvas.drawText(clipped, pad, y, paint)
        paint.textAlign = android.graphics.Paint.Align.RIGHT
        paint.typeface = android.graphics.Typeface.DEFAULT
        canvas.drawText("${top.plays} 次", width - pad, y, paint)
        paint.textAlign = android.graphics.Paint.Align.LEFT
    }

    val dir = File(context.cacheDir, "shared-reports").apply { mkdirs() }
    val file = File(dir, "pinely-listening-report-${period.name.lowercase()}.png")
    file.outputStream().use { out ->
        check(
            bitmap.compress(
                android.graphics.Bitmap.CompressFormat.PNG, 100, out,
            ),
        ) { "分享图生成失败" }
    }
    bitmap.recycle()
    val uri = FileProvider.getUriForFile(
        context, "${context.packageName}.fileprovider", file,
    )
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = "image/png"
        putExtra(Intent.EXTRA_STREAM, uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(intent, t("分享听歌报告")))
}

/** Plain-text version of the share card, used when image sharing fails. */
private fun libReportShareText(
    period: ListeningPeriod,
    total: ListeningReport,
    platforms: List<PlatformListening>,
): String = buildString {
    appendLine("听歌报告 · ${period.title}")
    appendLine(libReportDuration(total.totalSeconds))
    appendLine("播放次数 ${total.playCount} · 听过的歌曲 ${total.distinctTracks}")
    total.topArtists.firstOrNull()?.let {
        appendLine("最常听的歌手 ${it.name}")
    }
    val played = platforms.filter { it.report.playCount > 0 }
    if (played.size > 1) {
        appendLine(
            played.joinToString(" · ") {
                "${it.displayName} ${libReportDuration(it.report.totalSeconds)}"
            },
        )
    }
    total.topTracks.firstOrNull()?.let { top ->
        appendLine("最常听 ${top.track.title} · ${top.track.artists}（${top.plays} 次）")
    }
    append("Pinely")
}

@Composable
private fun LibReportStat(value: String, label: String, modifier: Modifier = Modifier) {
    Column(modifier = modifier) {
        Text(
            text = value,
            fontSize = 15.5.sp,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.height(2.dp))
        Text(
            text = label,
            fontSize = 10.5.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun LibRankedTrackRow(
    index: Int,
    track: Track,
    plays: Int,
    showDivider: Boolean,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = "${index + 1}",
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.width(28.dp),
            )
            RemoteCover(
                url = track.coverUrl,
                modifier = Modifier.size(40.dp),
                cornerRadius = 8.dp,
                shadowElevation = 2.dp,
            )
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = track.title.ifBlank { t("未知歌曲") },
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = track.artists,
                    fontSize = 11.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(
                text = "$plays 次",
                fontSize = 11.5.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (showDivider) PageDivider(startIndent = 104)
    }
}

@Composable
private fun LibRankedArtistRow(
    index: Int,
    name: String,
    plays: Int,
    seconds: Int,
    showDivider: Boolean,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = "${index + 1}",
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.width(28.dp),
            )
            Text(
                text = name,
                fontSize = 14.sp,
                color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Text(
                text = "$plays 次 · ${libReportDuration(seconds)}",
                fontSize = 11.5.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (showDivider) PageDivider(startIndent = 48)
    }
}

@Composable
private fun LibReportDetailPage(
    platform: PlatformListening,
    period: ListeningPeriod,
    onBack: () -> Unit,
) {
    val report: ListeningReport = platform.report
    PageScaffold(title = platform.displayName, onBack = onBack) {
        item {
            Spacer(Modifier.height(8.dp))
            PageCard {
                Column(modifier = Modifier.padding(20.dp)) {
                    Text(
                        text = "${platform.displayName} · ${period.title}",
                        fontSize = 12.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Spacer(Modifier.height(8.dp))
                    Text(
                        text = libReportDuration(report.totalSeconds),
                        fontSize = 26.sp,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                    Spacer(Modifier.height(6.dp))
                    Text(
                        text = "${report.playCount} 次播放 · ${report.distinctTracks} 首歌曲",
                        fontSize = 12.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    val synced = platform.syncedReport
                    val local = platform.localReport
                    if (synced != null && local != null) {
                        Spacer(Modifier.height(14.dp))
                        Text(
                            text = "平台同步 ${libReportDuration(synced.totalSeconds)}" +
                                " · ${synced.playCount} 次",
                            fontSize = 12.5.sp,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                        Spacer(Modifier.height(4.dp))
                        Text(
                            text = "本机统计 ${libReportDuration(local.totalSeconds)}" +
                                " · ${local.playCount} 次",
                            fontSize = 12.5.sp,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                        Spacer(Modifier.height(8.dp))
                        Text(
                            text = "合计为两者相加；本机播放若已同步到平台可能重复计算。" +
                                "平台同步时长按播放次数 × 歌曲长度估算",
                            fontSize = 10.5.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    } else if (synced != null) {
                        Spacer(Modifier.height(8.dp))
                        Text(
                            text = t("时长按播放次数 × 歌曲长度估算"),
                            fontSize = 10.5.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
        if (report.playCount == 0) {
            item {
                LibEmpty(
                    title = t("这段时间还没有听歌记录"),
                    subtitle = if (platform.isSignedIn) {
                        "在这个平台播放一些音乐，报告会从这里开始统计"
                    } else {
                        "登录后可同步这个平台的听歌数据"
                    },
                )
            }
        } else {
            if (report.topTracks.isNotEmpty()) {
                item { PageSectionHeader(t("常听歌曲")) }
                item {
                    PageCard {
                        report.topTracks.forEachIndexed { index, ranked ->
                            LibRankedTrackRow(
                                index = index,
                                track = ranked.track,
                                plays = ranked.plays,
                                showDivider = index != report.topTracks.lastIndex,
                            )
                        }
                    }
                }
            }
            if (report.topArtists.isNotEmpty()) {
                item { PageSectionHeader(t("常听歌手")) }
                item {
                    PageCard {
                        report.topArtists.forEachIndexed { index, artist ->
                            LibRankedArtistRow(
                                index = index,
                                name = artist.name,
                                plays = artist.plays,
                                seconds = artist.seconds,
                                showDivider = index != report.topArtists.lastIndex,
                            )
                        }
                    }
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 歌曲评论 (iOS SongCommentsColumn: same song matched on the three
// platforms, comments merged, each row tagged with its source platform.
// Read-only — no data-layer endpoint exists for posting a comment.)
// ---------------------------------------------------------------------------

private fun libNormalizeForMatch(text: String): String {
    val builder = StringBuilder()
    var depth = 0
    for (character in text.lowercase()) {
        when {
            character == '（' || character == '(' -> depth += 1
            character == '）' || character == ')' -> depth = maxOf(0, depth - 1)
            depth == 0 && (character.isLetterOrDigit()) -> builder.append(character)
        }
    }
    return builder.toString()
}

/** iOS PlaybackSourceMatcher.score; null = no match. */
private fun libMatchScore(wanted: Track, candidate: Track): Int? {
    val wantedTitle = libNormalizeForMatch(wanted.title)
    val title = libNormalizeForMatch(candidate.title)
    if (wantedTitle.isEmpty() || title.isEmpty()) return null
    var score = when {
        title == wantedTitle -> 100
        title.contains(wantedTitle) || wantedTitle.contains(title) -> 70
        else -> return null
    }
    val wantedArtist = libNormalizeForMatch(wanted.artists)
    val artist = libNormalizeForMatch(candidate.artists)
    if (wantedArtist.isNotEmpty() && artist.isNotEmpty()) {
        score += when {
            artist == wantedArtist -> 40
            artist.contains(wantedArtist) || wantedArtist.contains(artist) -> 25
            else -> {
                val parts = wanted.artists
                    .split('/', '、', ',', '&')
                    .map { libNormalizeForMatch(it) }
                    .filter { it.isNotEmpty() }
                if (parts.none { artist.contains(it) }) return null
                15
            }
        }
    }
    if (wanted.durationMs > 0 && candidate.durationMs > 0) {
        val diff = kotlin.math.abs(wanted.durationMs - candidate.durationMs)
        if (diff > 15_000L) return null
        score += if (diff <= 3_000L) 20 else 5
    }
    return score
}

private data class LibCommentFetch(
    val comments: List<SongComment>,
    val total: Int,
    val more: Boolean,
)

@Composable
fun CommentsPage(
    track: Track,
    clients: Map<MusicPlatform, PlatformClient>,
    onBack: () -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val isLocal = track.id.startsWith("content://") || track.id.startsWith("file://")
    var comments by remember(track.key) { mutableStateOf<List<SongComment>>(emptyList()) }
    var total by remember(track.key) { mutableIntStateOf(0) }
    var sortMode by remember { mutableStateOf(CommentSortMode.HOT) }
    var loading by remember(track.key) { mutableStateOf(!isLocal) }
    var loadingMore by remember { mutableStateOf(false) }
    var failed by remember(track.key) { mutableStateOf(false) }
    var matched by remember(track.key) {
        mutableStateOf<Map<MusicPlatform, Track>>(emptyMap())
    }
    var pages by remember(track.key) {
        mutableStateOf<Map<MusicPlatform, Int>>(emptyMap())
    }
    var exhausted by remember(track.key) {
        mutableStateOf<Set<MusicPlatform>>(emptySet())
    }
    var reloadKey by remember { mutableIntStateOf(0) }

    suspend fun fetchPage(
        platform: MusicPlatform,
        matchedTrack: Track,
        page: Int,
    ): LibCommentFetch {
        val pageSize = 20
        return when (platform) {
            MusicPlatform.NETEASE -> {
                val id = matchedTrack.id.toLongOrNull()
                    ?: return LibCommentFetch(emptyList(), 0, false)
                val result = NeteaseExtras(NeteaseWebClient(context))
                    .songComments(id, limit = pageSize, offset = page * pageSize)
                val rows = if (page == 0) {
                    result.hotComments + result.comments
                } else {
                    result.comments
                }
                LibCommentFetch(rows, result.total, result.more)
            }
            MusicPlatform.QQ -> {
                val qq = clients[MusicPlatform.QQ] as? QQPlatformClientImpl
                    ?: return LibCommentFetch(emptyList(), 0, false)
                val result = qq.comments(matchedTrack, page, pageSize)
                LibCommentFetch(
                    comments = result.comments.map { comment ->
                        SongComment(
                            commentId = comment.id.toLongOrNull()
                                ?: comment.id.hashCode().toLong(),
                            nickname = comment.author,
                            avatarUrl = comment.avatarUrl,
                            content = comment.content,
                            timeMs = comment.timeMs ?: 0L,
                            likedCount = comment.likedCount,
                            platform = MusicPlatform.QQ,
                        )
                    },
                    total = result.total,
                    more = result.hasMore,
                )
            }
            MusicPlatform.SODA -> {
                val soda = clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
                    ?: return LibCommentFetch(emptyList(), 0, false)
                val result = soda.comments(matchedTrack, page, pageSize)
                    ?: return LibCommentFetch(emptyList(), 0, false)
                LibCommentFetch(
                    comments = result.comments.map { comment ->
                        SongComment(
                            commentId = comment.id.toLongOrNull()
                                ?: comment.id.hashCode().toLong(),
                            nickname = comment.author,
                            avatarUrl = comment.avatarUrl,
                            content = comment.content,
                            timeMs = comment.timeMs,
                            likedCount = comment.likedCount
                                .coerceIn(0L, Int.MAX_VALUE.toLong()).toInt(),
                            platform = MusicPlatform.SODA,
                        )
                    },
                    total = result.total,
                    more = result.hasMore,
                )
            }
        }
    }

    suspend fun fetchPages(firstPage: Boolean) {
        val collected = mutableListOf<SongComment>()
        var collectedTotal = 0
        var failures = 0
        val nextPages = pages.toMutableMap()
        val nextExhausted = exhausted.toMutableSet()
        for (platform in MusicPlatform.entries) {
            if (platform in nextExhausted) continue
            val matchedTrack = matched[platform] ?: continue
            val page = nextPages[platform] ?: 0
            val result = runCatching { fetchPage(platform, matchedTrack, page) }
            val fetched = result.getOrNull()
            if (fetched == null) {
                nextExhausted.add(platform)
                failures += 1
                continue
            }
            collected.addAll(fetched.comments)
            if (firstPage) collectedTotal += fetched.total
            nextPages[platform] = page + 1
            if (!fetched.more || fetched.comments.isEmpty()) {
                nextExhausted.add(platform)
            }
        }
        pages = nextPages
        exhausted = nextExhausted
        if (firstPage) {
            total = collectedTotal
            comments = CommentSortMode.merged(emptyList(), collected)
            failed = comments.isEmpty() && failures > 0
        } else {
            comments = CommentSortMode.merged(comments, collected)
        }
    }

    LaunchedEffect(track.key, reloadKey) {
        if (isLocal) {
            loading = false
            return@LaunchedEffect
        }
        loading = true
        failed = false
        val found = mutableMapOf<MusicPlatform, Track>()
        for (platform in MusicPlatform.entries) {
            if (platform == track.platform) {
                found[platform] = track
            } else {
                val client = clients[platform] ?: continue
                val candidates = runCatching {
                    client.search("${track.title} ${track.artists}")
                }.getOrDefault(emptyList())
                val best = candidates
                    .mapNotNull { candidate ->
                        libMatchScore(track, candidate)?.let { candidate to it }
                    }
                    .maxByOrNull { it.second }
                    ?.first
                if (best != null) found[platform] = best
            }
        }
        matched = found
        pages = emptyMap()
        exhausted = MusicPlatform.entries.filter { it !in found }.toSet()
        fetchPages(firstPage = true)
        loading = false
    }

    val displayed = CommentSortMode.sorted(comments, sortMode)
    val hasMore = matched.keys.any { it !in exhausted }

    PageScaffold(title = t("歌曲评论"), onBack = onBack) {
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp)) {
                Spacer(Modifier.height(6.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = track.title.ifBlank { t("未知歌曲") },
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = if (total > 0) {
                                "${track.artists} · $total 条"
                            } else {
                                track.artists
                            },
                            fontSize = 11.5.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Spacer(Modifier.width(12.dp))
                    LibSegmented(
                        options = listOf(t("热门"), t("最新")),
                        selectedIndex = if (sortMode == CommentSortMode.HOT) 0 else 1,
                        modifier = Modifier.width(116.dp),
                    ) { index ->
                        sortMode = if (index == 0) {
                            CommentSortMode.HOT
                        } else {
                            CommentSortMode.LATEST
                        }
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
        when {
            isLocal -> item {
                LibEmpty(
                    title = t("本地歌曲没有评论"),
                    subtitle = t("评论来自网易云音乐、QQ音乐与汽水音乐"),
                )
            }
            loading && comments.isEmpty() -> item {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 56.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    CircularProgressIndicator(
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                    Spacer(Modifier.height(12.dp))
                    Text(
                        text = t("评论加载中…"),
                        fontSize = 11.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            failed && comments.isEmpty() -> item {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    LibEmpty(title = t("评论加载失败"))
                    LibPillButton(text = t("重试"), filled = true) { reloadKey += 1 }
                }
            }
            comments.isEmpty() -> item {
                LibEmpty(
                    title = t("还没有评论"),
                    subtitle = t("来听这首歌的人还没有留下评论"),
                )
            }
            else -> {
                item {
                    PageCard {
                        displayed.forEachIndexed { index, comment ->
                            LibCommentRow(comment)
                            if (index != displayed.lastIndex) {
                                HorizontalDivider(
                                    modifier = Modifier.padding(start = 62.dp, end = 20.dp),
                                    thickness = 0.5.dp,
                                    color = MaterialTheme.colorScheme.outlineVariant,
                                )
                            }
                        }
                    }
                }
                if (hasMore) {
                    item {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 14.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            LibPillButton(
                                text = if (loadingMore) t("加载中…") else t("加载更多评论"),
                                enabled = !loadingMore,
                            ) {
                                loadingMore = true
                                scope.launch {
                                    fetchPages(firstPage = false)
                                    loadingMore = false
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun LibCommentRow(comment: SongComment) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 10.dp),
    ) {
        AvatarImage(url = comment.avatarUrl, size = 28.dp)
        Spacer(Modifier.width(10.dp))
        Column(modifier = Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = comment.nickname.ifBlank {
                        when (comment.platform) {
                            MusicPlatform.NETEASE -> t("网易云用户")
                            MusicPlatform.QQ -> t("QQ音乐用户")
                            MusicPlatform.SODA -> t("汽水音乐用户")
                        }
                    },
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                val whenText = libRelativeTime(comment.timeMs)
                if (whenText.isNotEmpty()) {
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = whenText,
                        fontSize = 10.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Spacer(Modifier.weight(1f))
                if (comment.likedCount > 0) {
                    PinelyIcon(
                        glyph = PinelyGlyph.Heart,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        size = 12.dp,
                    )
                    Spacer(Modifier.width(3.dp))
                    Text(
                        text = "${comment.likedCount}",
                        fontSize = 10.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            val replied = comment.repliedTo.firstOrNull {
                it.content.isNotEmpty()
            }
            if (replied != null) {
                Spacer(Modifier.height(6.dp))
                Text(
                    text = "回复 ${replied.nickname}：${replied.content}",
                    fontSize = 11.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(8.dp))
                        .background(MaterialTheme.colorScheme.surfaceVariant)
                        .padding(8.dp),
                )
            }
            Spacer(Modifier.height(4.dp))
            Text(
                text = comment.content,
                fontSize = 13.sp,
                color = MaterialTheme.colorScheme.onSurface,
            )
            Spacer(Modifier.height(4.dp))
            Row {
                Spacer(Modifier.weight(1f))
                Text(
                    text = comment.sourceDisplayName,
                    fontSize = 10.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 本地聚合歌单 (iOS LocalPlaylistsView)
// ---------------------------------------------------------------------------

@Composable
private fun LibPlaylistCover(playlist: LocalAggregatePlaylist, size: Int = 52) {
    val bitmap = remember(playlist.id, playlist.coverData?.size) {
        playlist.coverData?.let { bytes ->
            runCatching {
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                    ?.asImageBitmap()
            }.getOrNull()
        }
    }
    if (bitmap != null) {
        Image(
            bitmap = bitmap,
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier
                .size(size.dp)
                .clip(RoundedCornerShape(8.dp)),
        )
    } else {
        RemoteCover(
            url = playlist.entries.firstOrNull()?.track?.coverUrl,
            modifier = Modifier.size(size.dp),
            cornerRadius = 8.dp,
            shadowElevation = 3.dp,
        )
    }
}

/**
 * 我的歌单 (iOS LocalPlaylistsView): 常用音乐软件's platform section
 * first, then 本地歌单， then the other platforms. Platform playlists
 * are read-only sync (view / play / 导入到本地歌单）; only local
 * playlists are deletable or multi-selectable, and the platform
 * sections hide while selecting, exactly like iOS.
 *
 * [openPlatformPlaylist] is the host's full playlist-detail opener
 * (LibraryPage passes it). The 我的页 entry in PinelyApp does not
 * inject one yet, so a null opener falls back to the in-page detail
 * below instead of a dead row.
 */
@Composable
fun LocalPlaylistsPage(
    store: LocalStore,
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
    openPlatformPlaylist: ((Playlist) -> Unit)? = null,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val playlistStore = remember { LibraryData.localPlaylists(context) }
    val playlists = rememberFlowValue(playlistStore.playlists)
    val clients = remember { LibraryData.clients(context) }
    val commonPlatform = store.commonPlatform
    val orderedPlatforms = remember(commonPlatform) {
        MyPlaylists.orderedPlatforms(commonPlatform)
    }
    // Null result = still syncing; signed-out platforms start settled
    // so their 登录后同步 hint never flashes a spinner first.
    var platformResults by remember {
        val signedIn = MyPlaylists.signedInPlatforms(context, clients)
        mutableStateOf<Map<MusicPlatform, PlatformPlaylistsResult?>>(
            MusicPlatform.entries.associateWith { platform ->
                if (platform in signedIn) {
                    null
                } else {
                    PlatformPlaylistsResult(
                        platform,
                        state = MyPlaylistsLoadState.SIGNED_OUT,
                    )
                }
            },
        )
    }
    var importingId by remember { mutableStateOf<String?>(null) }
    var openPlatform by remember { mutableStateOf<Playlist?>(null) }

    fun loadPlatform(platform: MusicPlatform) {
        platformResults = platformResults + (platform to null)
        scope.launch {
            val result = MyPlaylists.load(context, platform, clients)
            platformResults = platformResults + (platform to result)
        }
    }

    LaunchedEffect(Unit) {
        MusicPlatform.entries
            .filter { platformResults[it] == null }
            .forEach { platform ->
                launch {
                    val result = MyPlaylists.load(context, platform, clients)
                    platformResults = platformResults + (platform to result)
                }
            }
    }

    fun openSyncedPlaylist(playlist: Playlist) {
        val opener = openPlatformPlaylist
        if (opener != null) opener(playlist) else openPlatform = playlist
    }

    // iOS context-menu 导入到本地歌单： copy into a new local
    // aggregate playlist; the platform playlist is never touched.
    fun importSyncedPlaylist(playlist: Playlist) {
        if (importingId != null) return
        importingId = "${playlist.platform.name}:${playlist.id}"
        scope.launch {
            try {
                val tracks = MyPlaylists.loadTracks(context, playlist, clients)
                if (tracks.isEmpty()) {
                    message(t("歌单里没有可导入的歌曲"))
                } else {
                    val (imported, added) = playlistStore.importAsLocalPlaylist(
                        name = playlist.name.ifBlank { t("未命名歌单") },
                        intro = "从${playlist.platform.displayName}同步导入",
                        tracks = tracks,
                    )
                    message("已导入到本地歌单「${imported.name}」（$added 首）")
                }
            } catch (error: kotlin.coroutines.cancellation.CancellationException) {
                throw error
            } catch (error: Exception) {
                message(
                    userFacingMessage(
                        error,
                        "${playlist.platform.displayName}歌单导入失败，请稍后重试",
                    ),
                )
            } finally {
                importingId = null
            }
        }
    }

    var openId by remember { mutableStateOf<String?>(null) }
    var editing by remember { mutableStateOf<LocalAggregatePlaylist?>(null) }
    var creating by remember { mutableStateOf(false) }
    var pendingDelete by remember { mutableStateOf<LocalAggregatePlaylist?>(null) }
    var showSodaImport by remember { mutableStateOf(false) }
    var exportTargetId by remember { mutableStateOf<String?>(null) }
    // iOS LocalPlaylistsView multi-select batch delete.
    var isSelecting by remember { mutableStateOf(false) }
    var selection by remember { mutableStateOf<Set<String>>(emptySet()) }
    var showBatchDeleteConfirm by remember { mutableStateOf(false) }
    BackHandler(enabled = openId != null) { openId = null }
    BackHandler(enabled = openPlatform != null) { openPlatform = null }
    BackHandler(enabled = isSelecting && openId == null && openPlatform == null) {
        isSelecting = false
        selection = emptySet()
    }

    val importLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val result = withContext(Dispatchers.IO) {
                runCatching {
                    val bytes = context.contentResolver.openInputStream(uri)
                        ?.use { it.readBytes() }
                        ?: throw IllegalStateException("读不到这个文件")
                    playlistStore.importBackup(bytes)
                }
            }
            result.onSuccess { playlist ->
                message("已恢复歌单「${playlist.name}」")
            }.onFailure { error ->
                message(
                    userFacingMessage(
                        error,
                        "导入失败，这不是 Pinely 本地歌单备份文件",
                    ),
                )
            }
        }
    }
    val exportLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument(
            "application/octet-stream",
        ),
    ) { uri ->
        val playlistId = exportTargetId
        exportTargetId = null
        if (uri == null || playlistId == null) {
            return@rememberLauncherForActivityResult
        }
        scope.launch {
            val ok = withContext(Dispatchers.IO) {
                runCatching {
                    val bytes = playlistStore.exportData(playlistId)
                        ?: throw IllegalStateException("歌单不存在")
                    context.contentResolver.openOutputStream(uri)?.use { out ->
                        out.write(bytes)
                    } ?: throw IllegalStateException("写不进这个文件")
                }.isSuccess
            }
            message(if (ok) t("备份文件已导出") else t("导出失败，换个位置再试"))
        }
    }

    fun exportPlaylist(playlist: LocalAggregatePlaylist) {
        exportTargetId = playlist.id
        exportLauncher.launch(playlistStore.exportFileName(playlist.id))
    }

    fun sharePlaylist(playlist: LocalAggregatePlaylist) {
        val authority = "${context.packageName}.fileprovider"
        val providerReady = runCatching {
            context.packageManager.resolveContentProvider(authority, 0) != null
        }.getOrDefault(false)
        if (!providerReady) {
            // No FileProvider in the manifest yet (coordinator injection):
            // fall back to saving the backup file instead of crashing.
            message(t("暂时不能直接分享备份文件，先为你导出保存"))
            exportPlaylist(playlist)
            return
        }
        scope.launch {
            val shared = withContext(Dispatchers.IO) {
                runCatching {
                    val bytes = playlistStore.exportData(playlist.id)
                        ?: throw IllegalStateException("歌单不存在")
                    val dir = File(context.cacheDir, "shared-playlists")
                        .apply { mkdirs() }
                    val file = File(dir, playlistStore.exportFileName(playlist.id))
                    file.writeBytes(bytes)
                    val uri = FileProvider.getUriForFile(context, authority, file)
                    val intent = Intent(Intent.ACTION_SEND).apply {
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    context.startActivity(
                        Intent.createChooser(intent, t("导出备份文件")),
                    )
                }.isSuccess
            }
            if (!shared) message(t("分享失败，改用导出备份文件试试"))
        }
    }

    val openPlaylist = playlists.firstOrNull { it.id == openId }
    val detailPlatform = openPlatform
    if (detailPlatform != null) {
        LibSyncedPlaylistDetail(
            playlist = detailPlatform,
            clients = clients,
            onBack = { openPlatform = null },
            play = play,
        )
    } else if (openPlaylist != null) {
        LibLocalPlaylistDetail(
            store = store,
            playlist = openPlaylist,
            onBack = { openId = null },
            play = play,
            message = message,
            onEdit = { editing = openPlaylist },
            onExport = { exportPlaylist(openPlaylist) },
            onShare = { sharePlaylist(openPlaylist) },
            onDelete = { pendingDelete = openPlaylist },
        )
    } else {
        PageScaffold(
            title = t("我的歌单"),
            onBack = onBack,
            trailing = {
                // iOS toolbar: 多选 / 完成 (only with local playlists).
                if (isSelecting) {
                    TextButton(
                        onClick = {
                            isSelecting = false
                            selection = emptySet()
                        },
                    ) {
                        Text(
                            text = t("完成"),
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                    }
                } else if (playlists.isNotEmpty()) {
                    TextButton(onClick = { isSelecting = true }) {
                        Text(
                            text = t("多选"),
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                    }
                }
            },
        ) {
            // iOS order: 常用音乐软件 section, 本地歌单, then the
            // other platforms; platform sections hide while selecting.
            if (!isSelecting) {
                libPlatformPlaylistsSection(
                    platform = orderedPlatforms.first(),
                    result = platformResults[orderedPlatforms.first()],
                    importingId = importingId,
                    onOpen = ::openSyncedPlaylist,
                    onImport = ::importSyncedPlaylist,
                    onRetry = { loadPlatform(orderedPlatforms.first()) },
                    onSodaShareImport = { showSodaImport = true },
                )
            }
            item { PageSectionHeader(t("本地歌单")) }
            // iOS hides 创建/导入 while selecting.
            if (!isSelecting) item {
                PageCard {
                    PageRow(
                        title = t("创建歌单"),
                        glyph = PinelyGlyph.Plus,
                        showChevron = false,
                        onClick = { creating = true },
                    )
                    PageRow(
                        title = t("导入歌单"),
                        glyph = PinelyGlyph.DownloadCircle,
                        showChevron = false,
                        showDivider = false,
                        onClick = {
                            importLauncher.launch(arrayOf("*/*"))
                        },
                    )
                }
            }
            if (playlists.isEmpty()) {
                item {
                    PageCaption(t("还没有本地歌单，在下面新建一个"))
                    PageCaption(
                        "还没有本地聚合歌单，把网易云、QQ音乐、汽水音乐的歌放进同一个歌单，" +
                            "只存在这台手机上，还能导出备份",
                    )
                }
            } else {
                item { Spacer(Modifier.height(16.dp)) }
                item {
                    PageCard {
                        playlists.forEachIndexed { index, playlist ->
                            LibLocalPlaylistRow(
                                playlist = playlist,
                                showDivider = index != playlists.lastIndex,
                                selecting = isSelecting,
                                selected = playlist.id in selection,
                                onClick = {
                                    if (isSelecting) {
                                        selection = if (playlist.id in selection) {
                                            selection - playlist.id
                                        } else {
                                            selection + playlist.id
                                        }
                                    } else {
                                        openId = playlist.id
                                    }
                                },
                                onEdit = { editing = playlist },
                                onExport = { exportPlaylist(playlist) },
                                onShare = { sharePlaylist(playlist) },
                                onDelete = { pendingDelete = playlist },
                            )
                        }
                    }
                }
            }
            // iOS bottom bar while selecting: 已选 N 个歌单 + red 删除
            // (disabled with an empty selection). Rendered as the last
            // list item; PageScaffold has no sticky-footer slot.
            if (isSelecting) {
                item {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = "已选 ${selection.size} 个歌单",
                            fontSize = 14.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.weight(1f),
                        )
                        TextButton(
                            onClick = { showBatchDeleteConfirm = true },
                            enabled = selection.isNotEmpty(),
                        ) {
                            PinelyIcon(
                                glyph = PinelyGlyph.Trash,
                                color = if (selection.isEmpty()) {
                                    MaterialTheme.colorScheme.onSurfaceVariant
                                        .copy(alpha = 0.4f)
                                } else {
                                    Color(0xFFFF3B30)
                                },
                                size = 16.dp,
                            )
                            Spacer(Modifier.width(6.dp))
                            Text(
                                text = t("删除"),
                                color = if (selection.isEmpty()) {
                                    MaterialTheme.colorScheme.onSurfaceVariant
                                        .copy(alpha = 0.4f)
                                } else {
                                    Color(0xFFFF3B30)
                                },
                            )
                        }
                    }
                }
            }
            if (!isSelecting) {
                orderedPlatforms.drop(1).forEach { platform ->
                    libPlatformPlaylistsSection(
                        platform = platform,
                        result = platformResults[platform],
                        importingId = importingId,
                        onOpen = ::openSyncedPlaylist,
                        onImport = ::importSyncedPlaylist,
                        onRetry = { loadPlatform(platform) },
                        onSodaShareImport = { showSodaImport = true },
                    )
                }
            }
        }
    }

    if (showBatchDeleteConfirm) {
        // iOS confirmationDialog, verbatim.
        LibConfirmDialog(
            title = "删除选中的 ${selection.size} 个歌单？",
            text = t("删除后不可恢复，已导出的备份文件不受影响"),
            confirmText = t("删除歌单"),
            onConfirm = {
                selection.forEach { playlistStore.delete(it) }
                if (openId in selection) openId = null
                selection = emptySet()
                isSelecting = false
                showBatchDeleteConfirm = false
            },
            onDismiss = { showBatchDeleteConfirm = false },
        )
    }
    if (creating) {
        LibPlaylistEditDialog(
            existing = null,
            onDismiss = { creating = false },
            onSave = { name, intro, coverData ->
                val created = playlistStore.create(name, intro, coverData)
                creating = false
                openId = created.id
            },
            message = message,
        )
    }
    editing?.let { target ->
        LibPlaylistEditDialog(
            existing = target,
            onDismiss = { editing = null },
            onSave = { name, intro, coverData ->
                playlistStore.update(target.id, name, intro, coverData)
                editing = null
            },
            message = message,
        )
    }
    pendingDelete?.let { target ->
        LibConfirmDialog(
            title = t("确认删除歌单？"),
            text = "确定要删除「${target.name}」吗？删除后不可恢复，已导出的备份文件不受影响",
            confirmText = t("删除歌单"),
            onConfirm = {
                playlistStore.delete(target.id)
                if (openId == target.id) openId = null
                pendingDelete = null
            },
            onDismiss = { pendingDelete = null },
        )
    }
    if (showSodaImport) {
        LibSodaShareImportDialog(
            onDismiss = { showSodaImport = false },
            onImported = { playlist ->
                showSodaImport = false
                openId = playlist.id
            },
            message = message,
        )
    }
}

/**
 * One platform's synced-playlist section (iOS neteaseSection /
 * qqSection / sodaSection). Header is the platform name + badge;
 * the card holds exactly one of: syncing row, 未登录 hint (iOS
 * verbatim, per platform), human-readable error + 重试， 暂无同步
 * hint, or the 创建/收藏 rows. 汽水 always ends with the share-link
 * import row, signed in or not (iOS).
 */
private fun LazyListScope.libPlatformPlaylistsSection(
    platform: MusicPlatform,
    result: PlatformPlaylistsResult?,
    importingId: String?,
    onOpen: (Playlist) -> Unit,
    onImport: (Playlist) -> Unit,
    onRetry: () -> Unit,
    onSodaShareImport: () -> Unit,
) {
    item(key = "my-playlists-${platform.name}") {
        Row(
            modifier = Modifier.padding(
                start = 28.dp, end = 14.dp, top = 12.dp, bottom = 4.dp,
            ),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = t(platform.displayName),
                fontSize = 12.sp,
                lineHeight = 15.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.width(6.dp))
            SourceBadge(platform)
        }
        PageCard {
            val sodaRowFollows = platform == MusicPlatform.SODA
            when {
                result == null -> LibSyncStateRow(
                    text = t(
                        when (platform) {
                            MusicPlatform.NETEASE -> "正在同步网易云音乐歌单…"
                            MusicPlatform.QQ -> "正在同步QQ音乐歌单…"
                            MusicPlatform.SODA -> "正在同步汽水音乐歌单…"
                        },
                    ),
                    loading = true,
                    showDivider = sodaRowFollows,
                )
                result.state == MyPlaylistsLoadState.SIGNED_OUT ->
                    LibSyncStateRow(
                        text = t(
                            when (platform) {
                                MusicPlatform.NETEASE ->
                                    "未登录，登录后同步你在网易云创建和收藏的歌单"
                                MusicPlatform.QQ ->
                                    "未登录，登录后同步你在QQ音乐创建和收藏的歌单"
                                MusicPlatform.SODA ->
                                    "未登录，登录后同步你在汽水音乐创建和收藏的歌单"
                            },
                        ),
                        showDivider = sodaRowFollows,
                    )
                result.state == MyPlaylistsLoadState.FAILED ->
                    LibSyncStateRow(
                        text = result.errorMessage
                            ?: "${platform.displayName}歌单同步失败，请稍后重试",
                        onRetry = onRetry,
                        showDivider = sodaRowFollows,
                    )
                result.isEmpty -> LibSyncStateRow(
                    text = t("暂无同步到的歌单，下拉刷新试试"),
                    onRetry = onRetry,
                    showDivider = sodaRowFollows,
                )
                else -> {
                    val rows = result.created.map { it to "创建的歌单" } +
                        result.subscribed.map { it to "收藏的歌单" }
                    rows.forEachIndexed { index, (playlist, kind) ->
                        LibSyncedPlaylistRow(
                            playlist = playlist,
                            // 汽水 has no 创建/收藏 split on iOS.
                            kind = if (platform == MusicPlatform.SODA) {
                                null
                            } else {
                                kind
                            },
                            importing = importingId ==
                                "${platform.name}:${playlist.id}",
                            importEnabled = importingId == null,
                            showDivider = index != rows.lastIndex ||
                                sodaRowFollows,
                            onClick = { onOpen(playlist) },
                            onImport = { onImport(playlist) },
                        )
                    }
                }
            }
            if (sodaRowFollows) {
                PageRow(
                    title = t("粘贴汽水歌单分享链接导入"),
                    glyph = PinelyGlyph.Swap,
                    showChevron = false,
                    showDivider = false,
                    onClick = onSodaShareImport,
                )
            }
        }
    }
}

/** Syncing / hint / error row inside a platform section card. */
@Composable
private fun LibSyncStateRow(
    text: String,
    loading: Boolean = false,
    onRetry: (() -> Unit)? = null,
    showDivider: Boolean = false,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (loading) {
                CircularProgressIndicator(
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.size(16.dp),
                    strokeWidth = 2.dp,
                )
                Spacer(Modifier.width(10.dp))
            }
            Text(
                text = text,
                fontSize = 12.5.sp,
                lineHeight = 16.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.weight(1f),
            )
            if (onRetry != null) {
                Spacer(Modifier.width(10.dp))
                Text(
                    text = t("重试"),
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    // Monochrome accent (not a blue exception).
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable(onClick = onRetry)
                        .padding(horizontal = 6.dp, vertical = 4.dp),
                )
            }
        }
        if (showDivider) PageDivider(startIndent = 16)
    }
}

/**
 * Synced platform playlist row (iOS neteaseRow / platformRow) at the
 * compact density: 42dp cover, 44dp row, 13sp title, badge + 首数 ·
 * 创建/收藏 subtitle. Long-press imports to a local playlist (iOS
 * context menu); the row itself is never deletable here.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun LibSyncedPlaylistRow(
    playlist: Playlist,
    kind: String?,
    importing: Boolean,
    importEnabled: Boolean,
    showDivider: Boolean,
    onClick: () -> Unit,
    onImport: () -> Unit,
) {
    var menuOpen by remember { mutableStateOf(false) }
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .combinedClickable(
                    onClick = onClick,
                    onLongClick = { menuOpen = true },
                )
                .padding(horizontal = 16.dp, vertical = 1.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RemoteCover(
                url = playlist.coverUrl,
                modifier = Modifier.size(42.dp),
                cornerRadius = 8.dp,
                shadowElevation = 2.dp,
            )
            Spacer(Modifier.width(10.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = playlist.name.ifBlank { t("未命名歌单") },
                    fontSize = 13.sp,
                    lineHeight = 16.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(1.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    SourceBadge(playlist.platform)
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = if (kind == null) {
                            "${playlist.trackCount} 首"
                        } else {
                            "${playlist.trackCount} 首 · ${t(kind)}"
                        },
                        fontSize = 11.sp,
                        lineHeight = 13.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                    )
                }
            }
            if (importing) {
                CircularProgressIndicator(
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.size(16.dp),
                    strokeWidth = 2.dp,
                )
            } else {
                PinelyIcon(
                    glyph = PinelyGlyph.ChevronRight,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    size = 14.dp,
                )
            }
        }
        if (showDivider) PageDivider(startIndent = 68)
    }
    DropdownMenu(
        expanded = menuOpen,
        onDismissRequest = { menuOpen = false },
    ) {
        DropdownMenuItem(
            text = { Text(t("导入到本地歌单")) },
            enabled = importEnabled,
            onClick = {
                menuOpen = false
                onImport()
            },
        )
    }
}

/**
 * In-page detail for a synced playlist, used only when the host did
 * not inject its playlist-detail opener (我的页 entry). Tracks load
 * from the original platform; tap plays, 播放全部 starts the list.
 */
@Composable
private fun LibSyncedPlaylistDetail(
    playlist: Playlist,
    clients: Map<MusicPlatform, PlatformClient>,
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
) {
    val context = LocalContext.current
    var tracks by remember(playlist.platform, playlist.id) {
        mutableStateOf<List<Track>?>(null)
    }
    var error by remember(playlist.platform, playlist.id) {
        mutableStateOf<String?>(null)
    }
    var reloadKey by remember { mutableIntStateOf(0) }

    LaunchedEffect(playlist.platform, playlist.id, reloadKey) {
        tracks = null
        error = null
        try {
            tracks = MyPlaylists.loadTracks(context, playlist, clients)
        } catch (failure: kotlin.coroutines.cancellation.CancellationException) {
            throw failure
        } catch (failure: Exception) {
            error = userFacingMessage(
                failure,
                "${playlist.platform.displayName}歌单加载失败，请稍后重试",
            )
        }
    }

    PageScaffold(
        title = playlist.name.ifBlank { t("未命名歌单") },
        onBack = onBack,
    ) {
        item {
            Row(
                modifier = Modifier.padding(
                    start = 16.dp, end = 16.dp, top = 10.dp, bottom = 6.dp,
                ),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                RemoteCover(
                    url = playlist.coverUrl,
                    modifier = Modifier.size(42.dp),
                    cornerRadius = 8.dp,
                    shadowElevation = 2.dp,
                )
                Spacer(Modifier.width(10.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = playlist.name.ifBlank { t("未命名歌单") },
                        fontSize = 13.sp,
                        lineHeight = 16.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(1.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        SourceBadge(playlist.platform)
                        Spacer(Modifier.width(6.dp))
                        Text(
                            text = "${tracks?.size?.toLong() ?: playlist.trackCount} 首",
                            fontSize = 11.sp,
                            lineHeight = 13.5.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                LibPillButton(
                    text = t("播放全部"),
                    glyph = PinelyGlyph.Play,
                    filled = true,
                    enabled = !tracks.isNullOrEmpty(),
                ) {
                    tracks?.let { play(it, 0) }
                }
            }
        }
        when {
            error != null -> item {
                PageCard {
                    LibSyncStateRow(
                        text = error.orEmpty(),
                        onRetry = { reloadKey += 1 },
                    )
                }
            }
            tracks == null -> item {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 48.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
            tracks.orEmpty().isEmpty() -> item {
                LibEmpty(title = t("歌单里还没有歌曲"))
            }
            else -> item {
                val loaded = tracks.orEmpty()
                PageCard {
                    loaded.forEachIndexed { index, track ->
                        LibTrackRow(
                            track = track,
                            showDivider = index != loaded.lastIndex,
                            onClick = { play(loaded, index) },
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun LibLocalPlaylistRow(
    playlist: LocalAggregatePlaylist,
    showDivider: Boolean,
    onClick: () -> Unit,
    onEdit: () -> Unit,
    onExport: () -> Unit,
    onShare: () -> Unit,
    onDelete: () -> Unit,
    selecting: Boolean = false,
    selected: Boolean = false,
) {
    var menuOpen by remember { mutableStateOf(false) }
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .combinedClickable(
                    onClick = onClick,
                    onLongClick = { if (!selecting) menuOpen = true },
                )
                .padding(horizontal = 16.dp, vertical = 1.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (selecting) {
                // iOS selection checkmark circle, monochrome.
                Box(
                    modifier = Modifier
                        .size(24.dp)
                        .clip(CircleShape)
                        .background(
                            if (selected) {
                                MaterialTheme.colorScheme.onSurface
                            } else {
                                MaterialTheme.colorScheme.surfaceVariant
                            },
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    if (selected) {
                        PinelyIcon(
                            glyph = PinelyGlyph.Check,
                            color = MaterialTheme.colorScheme.surface,
                            size = 14.dp,
                        )
                    }
                }
                Spacer(Modifier.width(12.dp))
            }
            LibPlaylistCover(playlist, size = 42)
            Spacer(Modifier.width(10.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = playlist.name.ifBlank { "未命名歌单" },
                    fontSize = 13.sp,
                    lineHeight = 16.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(1.dp))
                Text(
                    text = "${playlist.trackCount} 首 · 本地歌单",
                    fontSize = 11.sp,
                    lineHeight = 13.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (!selecting) Box {
                LibIconButton(
                    glyph = PinelyGlyph.More,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                ) { menuOpen = true }
                DropdownMenu(
                    expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                ) {
                    DropdownMenuItem(
                        text = { Text(t("编辑歌单")) },
                        onClick = {
                            menuOpen = false
                            onEdit()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(t("导出备份文件")) },
                        onClick = {
                            menuOpen = false
                            onExport()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(t("分享备份文件")) },
                        onClick = {
                            menuOpen = false
                            onShare()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(t("删除"), color = Color(0xFFFF3B30)) },
                        onClick = {
                            menuOpen = false
                            onDelete()
                        },
                    )
                }
            }
        }
        if (showDivider) PageDivider(startIndent = 68)
    }
}

@Composable
private fun LibPlaylistEditDialog(
    existing: LocalAggregatePlaylist?,
    onDismiss: () -> Unit,
    onSave: (String, String, ByteArray?) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var name by remember(existing?.id) { mutableStateOf(existing?.name ?: "") }
    var intro by remember(existing?.id) { mutableStateOf(existing?.intro ?: "") }
    var coverData by remember(existing?.id) {
        mutableStateOf(existing?.coverData)
    }
    val coverPicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.GetContent(),
    ) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val bytes = withContext(Dispatchers.IO) {
                runCatching {
                    context.contentResolver.openInputStream(uri)
                        ?.use { it.readBytes() }
                }.getOrNull()
            }
            when {
                bytes == null -> message(t("这张图片读不了，换一张试试"))
                bytes.size > 8 * 1024 * 1024 -> message(t("封面图片太大了，换一张小一点的"))
                else -> coverData = bytes
            }
        }
    }
    val previewBitmap = remember(coverData) {
        coverData?.let { bytes ->
            runCatching {
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                    ?.asImageBitmap()
            }.getOrNull()
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(if (existing == null) t("新建本地歌单") else t("编辑歌单")) },
        text = {
            Column {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (previewBitmap != null) {
                        Image(
                            bitmap = previewBitmap,
                            contentDescription = null,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier
                                .size(46.dp)
                                .clip(RoundedCornerShape(8.dp)),
                        )
                    } else {
                        Box(
                            modifier = Modifier
                                .size(46.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .background(MaterialTheme.colorScheme.surfaceVariant),
                            contentAlignment = Alignment.Center,
                        ) {
                            PinelyIcon(
                                glyph = PinelyGlyph.MusicNote,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                size = 21.dp,
                            )
                        }
                    }
                    Spacer(Modifier.width(12.dp))
                    Column {
                        Text(
                            text = t("选择封面"),
                            fontSize = 13.5.sp,
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .clickable { coverPicker.launch("image/*") }
                                .padding(horizontal = 4.dp, vertical = 4.dp),
                        )
                        if (coverData != null) {
                            Text(
                                text = t("移除封面"),
                                fontSize = 13.5.sp,
                                color = Color(0xFFFF3B30),
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable { coverData = null }
                                    .padding(horizontal = 4.dp, vertical = 4.dp),
                            )
                        }
                    }
                }
                Spacer(Modifier.height(16.dp))
                Text(
                    text = t("歌单名称"),
                    fontSize = 11.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(6.dp))
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    placeholder = { Text(t("给歌单起个名字")) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(Modifier.height(14.dp))
                Text(
                    text = t("简介"),
                    fontSize = 11.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(6.dp))
                OutlinedTextField(
                    value = intro,
                    onValueChange = { intro = it },
                    placeholder = { Text(t("写点什么介绍这个歌单（可选）")) },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = {
            TextButton(
                onClick = {
                    if (name.isBlank()) {
                        message(t("先给歌单起个名字"))
                    } else {
                        onSave(name.trim(), intro.trim(), coverData)
                    }
                },
            ) {
                Text(t("保存"), color = MaterialTheme.colorScheme.onSurface)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(t("取消"), color = MaterialTheme.colorScheme.onSurface)
            }
        },
    )
}

@Composable
private fun LibSodaShareImportDialog(
    onDismiss: () -> Unit,
    onImported: (LocalAggregatePlaylist) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var text by remember { mutableStateOf("") }
    var importing by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(t("导入汽水歌单")) },
        text = {
            Column {
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    placeholder = { Text(t("粘贴汽水歌单分享链接")) },
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(Modifier.height(10.dp))
                Text(
                    text = t("在汽水音乐里分享歌单、复制链接粘贴到这里，不用登录就能导入到本地歌单。"),
                    fontSize = 11.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        confirmButton = {
            TextButton(
                enabled = !importing,
                onClick = {
                    importing = true
                    scope.launch {
                        val soda = LibraryData.clients(context)[MusicPlatform.SODA]
                            as? SodaPlatformClientImpl
                        val result = runCatching {
                            val (playlist, tracks) = soda?.sharedPlaylist(text)
                                ?: throw IllegalStateException("汽水音乐暂未接通")
                            if (tracks.isEmpty()) {
                                throw IllegalStateException("歌单里没有可导入的歌曲")
                            }
                            LibraryData.localPlaylists(context)
                                .importAsLocalPlaylist(
                                    name = playlist.name.ifBlank { "汽水音乐歌单" },
                                    intro = "从汽水音乐同步导入",
                                    tracks = tracks,
                                )
                        }
                        importing = false
                        result.onSuccess { (playlist, count) ->
                            message(
                                "已导入到本地歌单「${playlist.name}」（$count 首）",
                            )
                            onImported(playlist)
                        }.onFailure {
                            message(t("导入失败：链接里没找到歌单，或汽水接口未返回数据"))
                        }
                    }
                },
            ) {
                Text(
                    if (importing) t("导入中…") else t("导入"),
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(t("取消"), color = MaterialTheme.colorScheme.onSurface)
            }
        },
    )
}

@Composable
private fun LibLocalPlaylistDetail(
    store: LocalStore,
    playlist: LocalAggregatePlaylist,
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
    onEdit: () -> Unit,
    onExport: () -> Unit,
    onShare: () -> Unit,
    onDelete: () -> Unit,
) {
    val context = LocalContext.current
    val playlistStore = remember { LibraryData.localPlaylists(context) }
    var adding by remember { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }
    BackHandler(enabled = adding) { adding = false }

    if (adding) {
        LibAddTracksPage(
            store = store,
            playlist = playlist,
            onBack = { adding = false },
            message = message,
        )
        return
    }

    val tracks = playlist.tracks
    PageScaffold(
        title = playlist.name.ifBlank { t("本地歌单") },
        onBack = onBack,
        trailing = {
            Box {
                LibIconButton(glyph = PinelyGlyph.More) { menuOpen = true }
                DropdownMenu(
                    expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                ) {
                    DropdownMenuItem(
                        text = { Text(t("编辑歌单")) },
                        onClick = {
                            menuOpen = false
                            onEdit()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(t("导出备份文件")) },
                        onClick = {
                            menuOpen = false
                            onExport()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(t("分享备份文件")) },
                        onClick = {
                            menuOpen = false
                            onShare()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(t("删除歌单"), color = Color(0xFFFF3B30)) },
                        onClick = {
                            menuOpen = false
                            onDelete()
                        },
                    )
                }
            }
        },
    ) {
        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Spacer(Modifier.height(8.dp))
                LibPlaylistCover(playlist, size = 120)
                if (playlist.intro.isNotBlank()) {
                    Spacer(Modifier.height(12.dp))
                    Text(
                        text = playlist.intro,
                        fontSize = 12.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
                Spacer(Modifier.height(8.dp))
                Text(
                    text = "${playlist.trackCount} 首 · 仅保存在本机",
                    fontSize = 11.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(16.dp))
                Row {
                    LibPillButton(
                        text = "播放全部 (${playlist.trackCount})",
                        glyph = PinelyGlyph.Play,
                        filled = true,
                        enabled = tracks.isNotEmpty(),
                    ) { play(tracks, 0) }
                    Spacer(Modifier.width(10.dp))
                    LibPillButton(text = t("添加歌曲"), glyph = PinelyGlyph.Plus) {
                        adding = true
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
        if (tracks.isEmpty()) {
            item {
                LibEmpty(title = t("歌单里还没有歌曲，去搜索或歌单里长按歌曲添加到这里"))
            }
        } else {
            item {
                PageCard {
                    playlist.entries.forEachIndexed { index, entry ->
                        LibTrackRow(
                            track = entry.track,
                            subtitle = listOf(
                                entry.track.artists,
                                entry.track.platform.displayName,
                            ).filter { it.isNotBlank() }.joinToString(" · "),
                            showDivider = index != playlist.entries.lastIndex,
                            onClick = { play(tracks, index) },
                            trailing = {
                                LibIconButton(
                                    glyph = PinelyGlyph.ArrowUp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    size = 17,
                                ) {
                                    if (index > 0) {
                                        playlistStore.moveEntry(
                                            playlist.id,
                                            index,
                                            index - 1,
                                        )
                                    }
                                }
                                LibIconButton(
                                    glyph = PinelyGlyph.ArrowDown,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    size = 17,
                                ) {
                                    if (index < playlist.entries.lastIndex) {
                                        playlistStore.moveEntry(
                                            playlist.id,
                                            index,
                                            index + 1,
                                        )
                                    }
                                }
                                LibIconButton(
                                    glyph = PinelyGlyph.Trash,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    size = 18,
                                ) {
                                    playlistStore.removeEntry(entry.id, playlist.id)
                                    message(t("已从歌单移除"))
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun LibAddTracksPage(
    store: LocalStore,
    playlist: LocalAggregatePlaylist,
    onBack: () -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val playlistStore = remember { LibraryData.localPlaylists(context) }
    val playlists = rememberFlowValue(playlistStore.playlists)
    val current = playlists.firstOrNull { it.id == playlist.id } ?: playlist
    val existingKeys = current.entries.map { it.identityKey }.toSet()
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<Track>>(emptyList()) }
    var searchErrors by remember { mutableStateOf<List<String>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var searched by remember { mutableStateOf(false) }

    fun add(track: Track) {
        if (playlistStore.add(track, playlist.id)) {
            message("已添加到「${current.name}」")
        } else {
            message("这首歌已经在「${current.name}」里了")
        }
    }

    val favorites = remember {
        libMergedFavorites(store, LibraryData.favorites(context))
    }

    PageScaffold(title = t("添加歌曲"), onBack = onBack) {
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp)) {
                Spacer(Modifier.height(10.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(
                        value = query,
                        onValueChange = { query = it },
                        placeholder = { Text(t("搜索歌曲、歌手")) },
                        singleLine = true,
                        modifier = Modifier.weight(1f),
                    )
                    Spacer(Modifier.width(10.dp))
                    LibPillButton(text = t("搜索"), filled = true, enabled = !searching) {
                        val keyword = query.trim()
                        if (keyword.isEmpty()) return@LibPillButton
                        searching = true
                        searched = true
                        searchErrors = emptyList()
                        scope.launch {
                            val clients = LibraryData.clients(context)
                            val collected = mutableListOf<Track>()
                            val failures = mutableListOf<String>()
                            for (platform in MusicPlatform.entries) {
                                val client = clients[platform] ?: continue
                                try {
                                    collected.addAll(client.search(keyword))
                                } catch (
                                    e: kotlin.coroutines.cancellation.CancellationException
                                ) {
                                    throw e
                                } catch (e: Exception) {
                                    // A failed platform is not "no results":
                                    // log the raw error, show the plain
                                    // message, keep other platforms' hits.
                                    RunLog.error(
                                        "library",
                                        "添加歌曲页${platform.displayName}搜索失败",
                                        e,
                                    )
                                    failures.add(
                                        userFacingMessage(
                                            e,
                                            "${platform.displayName}搜索失败，请稍后重试",
                                        ),
                                    )
                                }
                            }
                            results = collected
                            searchErrors = failures
                            searching = false
                        }
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
        if (searching) {
            item {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 24.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
        } else if (searched) {
            item { PageSectionHeader(t("搜索结果")) }
            if (results.isEmpty() && searchErrors.isNotEmpty()) {
                // Every hit is missing because platforms failed, not
                // because nothing matched: say so instead of 没有找到.
                item {
                    LibEmpty(
                        title = searchErrors.first(),
                        subtitle = searchErrors.drop(1)
                            .joinToString("\n")
                            .ifEmpty { null },
                    )
                }
            } else if (results.isEmpty()) {
                item { LibEmpty(title = t("没有找到相关结果")) }
            } else {
                // Partial failure: keep the hits, still surface which
                // platform dropped out above them.
                searchErrors.forEach { error ->
                    item { PageCaption(error) }
                }
                item {
                    PageCard {
                        results.forEachIndexed { index, track ->
                            val added = track.key in existingKeys
                            LibTrackRow(
                                track = track,
                                subtitle = listOf(
                                    track.artists,
                                    track.platform.displayName,
                                ).filter { it.isNotBlank() }.joinToString(" · "),
                                trailingText = if (added) t("已添加") else null,
                                showDivider = index != results.lastIndex,
                                onClick = { if (!added) add(track) },
                                trailing = {
                                    if (!added) {
                                        LibIconButton(glyph = PinelyGlyph.Plus) {
                                            add(track)
                                        }
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
        if (favorites.isNotEmpty()) {
            item { PageSectionHeader(t("我喜欢的音乐")) }
            item {
                PageCard {
                    favorites.forEachIndexed { index, track ->
                        val added = track.key in existingKeys
                        LibTrackRow(
                            track = track,
                            subtitle = listOf(
                                track.artists,
                                track.platform.displayName,
                            ).filter { it.isNotBlank() }.joinToString(" · "),
                            trailingText = if (added) t("已添加") else null,
                            showDivider = index != favorites.lastIndex,
                            onClick = { if (!added) add(track) },
                            trailing = {
                                if (!added) {
                                    LibIconButton(glyph = PinelyGlyph.Plus) {
                                        add(track)
                                    }
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 最近播放 (iOS RecentsView: 最新播放 / 最近一周 / 所有时间)
// ---------------------------------------------------------------------------

private enum class LibRecentMode(val title: String) {
    LATEST("最新播放"), WEEK("最近一周"), ALL("所有时间"),
}

@Composable
fun RecentPlaysPage(
    store: LocalStore,
    clients: Map<MusicPlatform, PlatformClient>,
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val recentStore = remember { LibraryData.recent(context) }
    var mode by remember { mutableStateOf(LibRecentMode.LATEST) }
    var entries by remember { mutableStateOf<List<RecentPlayEntry>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var clearedLocal by remember { mutableStateOf(false) }
    var confirmClear by remember { mutableStateOf(false) }
    var reloadKey by remember { mutableIntStateOf(0) }

    LaunchedEffect(mode, reloadKey) {
        loading = entries.isEmpty()
        val qq = clients[MusicPlatform.QQ] as? QQPlatformClientImpl
        val soda = clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
        val loaded = runCatching {
            when (mode) {
                LibRecentMode.LATEST -> {
                    val aggregated = recentStore.aggregated(
                        syncedProvider = { platform ->
                            when (platform) {
                                MusicPlatform.QQ -> qq?.recentPlays().orEmpty()
                                    .map { row ->
                                        RecentPlayEntry(
                                            track = row.track,
                                            playedAtMs = row.playedAtMs ?: 0L,
                                            playCount = row.plays.takeIf { it > 0 },
                                            source = RecentPlayEntry.Source.SYNCED,
                                        )
                                    }
                                MusicPlatform.SODA -> soda?.latestPlays().orEmpty()
                                    .map { row ->
                                        RecentPlayEntry(
                                            track = row.track,
                                            playedAtMs = row.playedAtMs ?: 0L,
                                            playCount = row.plays,
                                            source = RecentPlayEntry.Source.SYNCED,
                                        )
                                    }
                                // 网易云 has no timestamped recent API; this
                                // device's local records cover it (iOS).
                                MusicPlatform.NETEASE -> emptyList()
                            }
                        },
                    )
                    if (clearedLocal) {
                        aggregated
                    } else {
                        val known = aggregated.map { it.track.key }.toSet()
                        aggregated + store.recentPlays()
                            .filter { it.key !in known }
                            .map { track ->
                                RecentPlayEntry(
                                    track = track,
                                    playedAtMs = 0L,
                                    source = RecentPlayEntry.Source.LOCAL,
                                )
                            }
                    }
                }
                LibRecentMode.WEEK, LibRecentMode.ALL -> {
                    val week = mode == LibRecentMode.WEEK
                    val lists = mutableListOf<List<RecentPlayEntry>>()
                    if (!clearedLocal) lists.add(recentStore.entries.value)
                    // 网易云 counted ranking (week / all).
                    runCatching {
                        val uid = NeteaseRepository(context).account()?.userId
                        if (uid != null && uid > 0) {
                            lists.add(
                                RecentPlaysStore.neteaseSyncedEntries(
                                    NeteaseExtras(NeteaseWebClient(context)),
                                    uid,
                                    week = week,
                                ),
                            )
                        }
                    }
                    val fromMs = System.currentTimeMillis() -
                        7L * 24 * 3600 * 1000
                    runCatching {
                        qq?.recentPlays().orEmpty()
                            .filter { row ->
                                !week || (row.playedAtMs ?: 0L) >= fromMs
                            }
                            .map { row ->
                                RecentPlayEntry(
                                    track = row.track,
                                    playedAtMs = row.playedAtMs ?: 0L,
                                    playCount = row.plays.takeIf { it > 0 },
                                    source = RecentPlayEntry.Source.SYNCED,
                                )
                            }
                    }.getOrNull()?.let { lists.add(it) }
                    runCatching {
                        soda?.recentPlays(week = week).orEmpty()
                            .map { row ->
                                RecentPlayEntry(
                                    track = row.track,
                                    playedAtMs = row.playedAtMs ?: 0L,
                                    playCount = row.plays,
                                    source = RecentPlayEntry.Source.SYNCED,
                                )
                            }
                    }.getOrNull()?.let { lists.add(it) }
                    // Counted ranking: plays first, then recency (iOS).
                    RecentPlays.merge(*lists.toTypedArray<List<RecentPlayEntry>>())
                        .sortedWith(
                            compareByDescending<RecentPlayEntry> {
                                it.playCount ?: 0
                            }.thenByDescending { it.playedAtMs },
                        )
                }
            }
        }.getOrDefault(emptyList())
        entries = loaded
        loading = false
    }

    if (confirmClear) {
        LibConfirmDialog(
            title = t("清空最近播放？"),
            text = t("只清空这台设备上的播放记录，平台同步的记录不受影响。"),
            confirmText = t("清空"),
            onConfirm = {
                recentStore.clear()
                clearedLocal = true
                confirmClear = false
                reloadKey += 1
                message(t("已清空本机播放记录"))
            },
            onDismiss = { confirmClear = false },
        )
    }

    val tracks = entries.map { it.track }
    PageScaffold(
        title = t("最近播放"),
        onBack = onBack,
        trailing = {
            LibIconButton(
                glyph = PinelyGlyph.Trash,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                size = 20,
            ) {
                if (entries.isEmpty()) {
                    message(t("暂无播放记录"))
                } else {
                    confirmClear = true
                }
            }
        },
    ) {
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp)) {
                Spacer(Modifier.height(10.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    LibSegmented(
                        options = LibRecentMode.entries.map { it.title },
                        selectedIndex = LibRecentMode.entries.indexOf(mode),
                        modifier = Modifier.weight(1f),
                    ) { mode = LibRecentMode.entries[it] }
                    Spacer(Modifier.width(10.dp))
                    LibPillButton(
                        text = t("播放全部"),
                        glyph = PinelyGlyph.Play,
                        filled = true,
                        enabled = tracks.isNotEmpty(),
                    ) { play(tracks, 0) }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
        when {
            loading && entries.isEmpty() -> item {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 56.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
            entries.isEmpty() -> item {
                LibEmpty(title = t("暂无播放记录"))
            }
            else -> item {
                PageCard {
                    entries.forEachIndexed { index, entry ->
                        val trailing = entry.playCount?.let { count ->
                            "${entry.platform.displayName} · $count 次"
                        } ?: entry.platform.displayName
                        LibTrackRow(
                            track = entry.track,
                            subtitle = entry.track.artists
                                .ifBlank { entry.platform.displayName },
                            trailingText = trailing,
                            showDivider = index != entries.lastIndex,
                            onClick = { play(tracks, index) },
                            onLongClick = {
                                recentStore.remove(entry.track)
                                entries = entries.filterNot {
                                    it.track.key == entry.track.key
                                }
                                message(t("已移除这条播放记录"))
                            },
                        )
                    }
                }
            }
        }
    }
}
