package dev.yuxinqiao.kumone.ui.pages

import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.yuxinqiao.kumone.data.AppSettings
import dev.yuxinqiao.kumone.data.AudioQuality
import dev.yuxinqiao.kumone.data.LocalStore
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.NowPlayingMode
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.Track
import dev.yuxinqiao.kumone.data.plugins.InstalledPlugin
import dev.yuxinqiao.kumone.data.plugins.PluginAudioSources
import dev.yuxinqiao.kumone.data.plugins.PluginManager
import dev.yuxinqiao.kumone.data.plugins.PluginQuality
import dev.yuxinqiao.kumone.data.plugins.PluginRuntime
import dev.yuxinqiao.kumone.data.plugins.PreviewDetector
import dev.yuxinqiao.kumone.playback.PlayerEngine
import dev.yuxinqiao.kumone.ui.PinelyColors
import dev.yuxinqiao.kumone.ui.PinelyGlyph
import dev.yuxinqiao.kumone.ui.PinelyIcon
import dev.yuxinqiao.kumone.ui.RemoteCover
import dev.yuxinqiao.kumone.ui.t
import kotlin.math.PI
import kotlin.math.sin
import kotlinx.coroutines.delay

/**
 * Player-page extras mirroring the iOS more-menu / secondary controls
 * (NowPlayingView.swift, NowPlayingEnhancements.swift, SleepTimerMenu.swift,
 * SongCommentsColumn.swift entry point).
 *
 * Colour rules: the menu sheet is monochrome and follows light/dark mode
 * (black in light, white in dark); the favorite heart is red; blue appears
 * only for active items in the player bottom interaction bar (specified
 * exception). The interaction bar and the source banner sit on the player's
 * dark artwork backdrop, so their inactive foreground is white.
 *
 * Small explanatory text rule: only captions that exist verbatim in iOS
 * appear here (the audio-quality note and the sleep-timer status lines).
 */

/**
 * Sleep-timer minutes offered by iOS SleepTimerMenu, with 0 = 关闭/取消
 * prepended so callers can render the cancel row from the same list.
 */
fun sleepTimerOptions(): List<Int> = listOf(0, 15, 30, 45, 60, 90)

/**
 * Sentinel passed to `onSleepTimer` for iOS「当前歌曲结束时停止」
 * (SleepTimerMenu.scheduleAtEndOfCurrentTrack), which has no minute value.
 * 0 means 关闭/取消睡眠定时； positive values are minutes.
 */
const val SLEEP_TIMER_END_OF_TRACK: Int = -1

private enum class PlayerMenuSection { SOURCE, QUALITY, SLEEP, MODE }

/** One enabled plugin audio source offered in the 播放源 section. */
data class PluginSourceOption(
    val id: String,
    val name: String,
)

/**
 * 播放页更多菜单 (iOS ellipsis menu), presented as a bottom sheet.
 *
 * Row order follows the porting spec: 收藏 / 播放源 / 音质 / 歌曲评论 /
 * 下载 / 睡眠定时 / 播放页模式 / 分享. (In iOS itself 下载 sits at the top,
 * 收藏 is the heart button outside the menu, and 歌曲评论 precedes 播放源；
 * 下一首播放 / 加入歌单 / 添加到本地歌单 have no callbacks in this
 * signature and are not faked here.)
 *
 * 播放源 lists 网易云音乐 / QQ音乐 / 汽水音乐 with the track's own
 * platform checkmarked, plus every enabled plugin audio source (plugin
 * switch on, 查看音源 row on, 设置 → 插件音源 on). Picking a plugin
 * replays the current track from that source only, through
 * [PlayerEngine.replayCurrentWith]; a source that cannot serve the track
 * leaves the current stream playing. [pluginSources] /
 * [onSwitchPluginSource] let the coordinator inject its own list and
 * handler; by default the menu loads the installed plugins itself.
 * While a source is being matched the rows show the matching state and
 * cannot be tapped again.
 *
 * 音质 lists all eight [AudioQuality] tiers (iOS filters the ladder per
 * source; here the QQ-only tiers NAC / 臻品音质 / 臻品全景声 are labelled
 * 「QQ专属」instead, and QQ/汽水 tier names follow iOS qualityName:
 * QQ 极高=HQ、无损=SQ无损， 汽水 极高=高品质）. Picking a tier writes
 * [AppSettings.updateAudioQuality] immediately.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlayerMoreMenu(
    track: Track,
    settings: AppSettings,
    isFavorite: Boolean,
    onDismiss: () -> Unit,
    onToggleFavorite: () -> Unit,
    onSwitchSource: (MusicPlatform) -> Unit,
    onOpenComments: () -> Unit,
    onDownload: () -> Unit,
    onSleepTimer: (Int) -> Unit,
    message: (String) -> Unit,
    pluginSources: List<PluginSourceOption>? = null,
    onSwitchPluginSource: ((PluginSourceOption) -> Unit)? = null,
) {
    val context = LocalContext.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var expanded by remember(track.key) { mutableStateOf<PlayerMenuSection?>(null) }

    // Enabled plugin audio sources. Both switches must be on (the
    // plugin's own and its 查看音源 row), plus the master 设置 switch —
    // the same gate AudioSourceScheduler applies on the grey chain.
    val pluginManager = remember(context) {
        PluginManager(
            context,
            logger = { level, message -> RunLog.log(level, "plugin", message) },
        )
    }
    val enabledPlugins: List<InstalledPlugin> = remember(
        context,
        settings.enablePluginAudioSources,
    ) {
        if (!settings.enablePluginAudioSources) {
            emptyList()
        } else {
            val rows = LocalStore(context).audioSources()
                .associateBy { it.id }
            pluginManager.enabledAudioSourcePlugins.filter { plugin ->
                rows[PluginAudioSources.token(plugin.id)]?.enabled != false
            }
        }
    }
    val pluginOptions: List<PluginSourceOption> = pluginSources
        ?: enabledPlugins.map { PluginSourceOption(id = it.id, name = it.manifest.name) }
    val engine = PlayerEngine.activeInstance
    val matching = engine?.isResolving == true
    val matchingName = engine?.resolvingSourceName
    val currentSourceName = engine?.currentSourceName
    // No sleep-timer state arrives through this signature; remember the last
    // pick for this track so the row can show it while the sheet lives.
    var pickedSleep by remember(track.key) { mutableStateOf<Int?>(null) }

    fun toggleSection(section: PlayerMenuSection) {
        expanded = if (expanded == section) null else section
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = MaterialTheme.colorScheme.surface,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .navigationBarsPadding()
                .padding(bottom = 16.dp),
        ) {
            // Header: cover + title/artists, like the iOS menu's track context.
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                RemoteCover(
                    url = track.coverUrl,
                    modifier = Modifier.size(46.dp),
                    cornerRadius = 8.dp,
                    shadowElevation = 0.dp,
                )
                Spacer(Modifier.width(14.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = track.title.ifBlank { t("未知歌曲") },
                        style = MaterialTheme.typography.titleMedium,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = listOf(track.artists, track.album)
                            .filter { it.isNotBlank() }
                            .joinToString(" · ")
                            .ifBlank { track.platform.displayName },
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Text(
                    text = track.platform.badge,
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .background(MaterialTheme.colorScheme.surfaceVariant)
                        .padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }
            Spacer(Modifier.height(10.dp))
            MenuDivider()

            // 收藏 (red heart; stays open so the state flip is visible).
            MenuRow(
                title = if (isFavorite) t("取消收藏") else t("收藏"),
                glyph = PinelyGlyph.Heart,
                glyphColor = if (isFavorite) {
                    PinelyColors.FavoriteRed
                } else {
                    MaterialTheme.colorScheme.onSurface
                },
                onClick = onToggleFavorite,
            )
            MenuDivider()

            // 播放源 (iOS NowPlayingSourceMenu).
            MenuRow(
                title = t("播放源"),
                glyph = PinelyGlyph.Swap,
                value = when {
                    matching -> t("音源匹配中")
                    currentSourceName != null -> currentSourceName
                    else -> track.platform.displayName
                },
                expanded = expanded == PlayerMenuSection.SOURCE,
                onClick = { toggleSection(PlayerMenuSection.SOURCE) },
            )
            if (expanded == PlayerMenuSection.SOURCE) {
                MusicPlatform.entries.forEach { platform ->
                    MenuOptionRow(
                        title = platform.displayName,
                        selected = currentSourceName == null &&
                            platform == track.platform,
                        matching = matching && matchingName == platform.displayName,
                        enabled = !matching,
                        onClick = {
                            if (platform != track.platform ||
                                currentSourceName != null
                            ) {
                                onSwitchSource(platform)
                            }
                            onDismiss()
                        },
                    )
                }
                if (pluginOptions.isEmpty()) {
                    MenuOptionRow(
                        title = t("插件"),
                        selected = false,
                        enabled = !matching,
                        onClick = {
                            onDismiss()
                            message(t("没有已启用的插件音源，去插件页打开一个再试"))
                        },
                    )
                } else {
                    pluginOptions.forEach { option ->
                        MenuOptionRow(
                            title = option.name,
                            selected = currentSourceName == option.name,
                            badge = t("插件"),
                            matching = matching && matchingName == option.name,
                            enabled = !matching,
                            onClick = {
                                onDismiss()
                                if (onSwitchPluginSource != null) {
                                    onSwitchPluginSource(option)
                                } else {
                                    switchToPluginSource(
                                        pluginManager = pluginManager,
                                        enabledPlugins = enabledPlugins,
                                        option = option,
                                        settings = settings,
                                        message = message,
                                    )
                                }
                            },
                        )
                    }
                }
            }
            MenuDivider()

            // 音质 (iOS NowPlayingQualityMenu, eight tiers, QQ tiers labelled).
            MenuRow(
                title = t("音质"),
                glyph = PinelyGlyph.Wave,
                value = qualityName(track.platform, settings.audioQuality),
                expanded = expanded == PlayerMenuSection.QUALITY,
                onClick = { toggleSection(PlayerMenuSection.QUALITY) },
            )
            if (expanded == PlayerMenuSection.QUALITY) {
                AudioQuality.entries.forEach { quality ->
                    MenuOptionRow(
                        title = qualityName(track.platform, quality),
                        selected = quality == settings.audioQuality,
                        badge = if (quality.isQqOnlyTier) t("QQ专属") else null,
                        onClick = {
                            settings.updateAudioQuality(quality)
                            onDismiss()
                        },
                    )
                }
                // iOS verbatim caption from NowPlayingQualityMenu.
                Text(
                    text = t("切换音质后对下一首与预取生效，当前歌曲不中断"),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(
                        start = 58.dp, end = 20.dp, top = 6.dp, bottom = 10.dp,
                    ),
                )
            }
            MenuDivider()

            // 歌曲评论 (iOS SongCommentsColumn entry).
            MenuRow(
                title = t("歌曲评论"),
                customIcon = { color -> CommentIcon(color = color) },
                onClick = {
                    onDismiss()
                    onOpenComments()
                },
            )
            MenuDivider()

            // 下载 (iOS TrackDownloadActions entry; state variants such as
            // 移除下载/暂停下载 are the caller's download manager concern).
            MenuRow(
                title = t("下载"),
                glyph = PinelyGlyph.DownloadCircle,
                onClick = {
                    onDismiss()
                    onDownload()
                },
            )
            MenuDivider()

            // 睡眠定时 (iOS SleepTimerMenu: 15/30/45/60/90 分钟 +
            // 当前歌曲结束时停止 + 取消睡眠定时）.
            MenuRow(
                title = t("睡眠定时"),
                glyph = PinelyGlyph.Clock,
                value = when (val picked = pickedSleep) {
                    null, 0 -> null
                    SLEEP_TIMER_END_OF_TRACK -> t("本曲结束")
                    else -> "$picked 分钟"
                },
                expanded = expanded == PlayerMenuSection.SLEEP,
                onClick = { toggleSection(PlayerMenuSection.SLEEP) },
            )
            if (expanded == PlayerMenuSection.SLEEP) {
                sleepTimerOptions().filter { it > 0 }.forEach { minutes ->
                    MenuOptionRow(
                        title = "$minutes 分钟",
                        selected = pickedSleep == minutes,
                        onClick = {
                            pickedSleep = minutes
                            onSleepTimer(minutes)
                            onDismiss()
                            message("睡眠定时：$minutes 分钟")
                        },
                    )
                }
                MenuOptionRow(
                    title = t("当前歌曲结束时停止"),
                    selected = pickedSleep == SLEEP_TIMER_END_OF_TRACK,
                    onClick = {
                        pickedSleep = SLEEP_TIMER_END_OF_TRACK
                        onSleepTimer(SLEEP_TIMER_END_OF_TRACK)
                        onDismiss()
                        // iOS verbatim status line from SleepTimerMenu.
                        message(t("将在当前歌曲结束时停止"))
                    },
                )
                MenuOptionRow(
                    title = t("取消睡眠定时"),
                    selected = pickedSleep == 0,
                    titleColor = MaterialTheme.colorScheme.error,
                    onClick = {
                        pickedSleep = 0
                        onSleepTimer(0)
                        onDismiss()
                        message(t("已取消睡眠定时"))
                    },
                )
            }
            MenuDivider()

            // 播放页模式 (iOS NowPlayingModeMenu; same storage as 设置）.
            MenuRow(
                title = t("播放页模式"),
                glyph = PinelyGlyph.Layers,
                value = settings.nowPlayingMode.displayName,
                expanded = expanded == PlayerMenuSection.MODE,
                onClick = { toggleSection(PlayerMenuSection.MODE) },
            )
            if (expanded == PlayerMenuSection.MODE) {
                NowPlayingMode.entries.forEach { mode ->
                    MenuOptionRow(
                        title = mode.displayName,
                        selected = mode == settings.nowPlayingMode,
                        onClick = {
                            settings.updateNowPlayingMode(mode)
                            onDismiss()
                        },
                    )
                }
            }
            MenuDivider()

            // 分享 (system share sheet with plain text).
            MenuRow(
                title = t("分享"),
                customIcon = { color -> ShareIcon(color = color) },
                onClick = {
                    onDismiss()
                    shareTrackText(context, track, message)
                },
            )
        }
    }
}

/**
 * Manual plugin-source switch: replay the current track through this
 * plugin only. Preview streams are rejected (grey-track rule); any
 * failure keeps the current stream playing and says so in plain words.
 */
private fun switchToPluginSource(
    pluginManager: PluginManager,
    enabledPlugins: List<InstalledPlugin>,
    option: PluginSourceOption,
    settings: AppSettings,
    message: (String) -> Unit,
) {
    val engine = PlayerEngine.activeInstance
    if (engine == null || engine.currentTrack == null) {
        message(t("当前没有正在播放的歌曲"))
        return
    }
    val plugin = enabledPlugins.firstOrNull { it.id == option.id }
        ?: pluginManager.enabledAudioSourcePlugins.firstOrNull { it.id == option.id }
    if (plugin == null) {
        message(t("这个插件音源已经关掉了，去插件页打开再试"))
        return
    }
    val runtime = PluginRuntime(
        scriptProvider = { pluginManager.scriptSource(it) },
        logger = { level, message -> RunLog.log(level, "plugin", message) },
    )
    val quality = when (settings.audioQuality) {
        AudioQuality.STANDARD, AudioQuality.NAC -> PluginQuality.STANDARD
        AudioQuality.HIGHER -> PluginQuality.HIGHER
        AudioQuality.EXHIGH -> PluginQuality.EXHIGH
        AudioQuality.LOSSLESS -> PluginQuality.LOSSLESS
        AudioQuality.HIRES, AudioQuality.ZHENPIN, AudioQuality.ATMOS ->
            PluginQuality.HIRES
    }
    message(t("音源匹配中"))
    engine.replayCurrentWith(option.name) { track ->
        val resolved = runtime.resolveAudioSource(plugin, track, quality)
            ?: error("no stream")
        // http -> https upgrade (cleartext is blocked app-wide);
        // rejecting http outright discarded playable CDN links.
        val raw = resolved.url.trim()
        val url = when {
            raw.startsWith("https://", ignoreCase = true) -> raw
            raw.startsWith("http://", ignoreCase = true) ->
                "https://" + raw.substring("http://".length)
            else -> error("preview stream")
        }
        if (PreviewDetector.isPreviewUrl(url)) {
            error("preview stream")
        }
        url
    }
}

/** QQ-only tiers on the shared ladder (iOS PlaybackSourceID.qualityTiers). */
private val AudioQuality.isQqOnlyTier: Boolean
    get() = this == AudioQuality.NAC ||
        this == AudioQuality.ZHENPIN ||
        this == AudioQuality.ATMOS

/** Per-platform tier names, mirroring iOS PlaybackSourceID.qualityName. */
private fun qualityName(platform: MusicPlatform, quality: AudioQuality): String =
    when {
        platform == MusicPlatform.QQ && quality == AudioQuality.EXHIGH -> "HQ"
        platform == MusicPlatform.QQ && quality == AudioQuality.LOSSLESS -> "SQ无损"
        platform == MusicPlatform.SODA && quality == AudioQuality.EXHIGH -> "高品质"
        else -> quality.displayName
    }

private fun shareTrackText(
    context: android.content.Context,
    track: Track,
    message: (String) -> Unit,
) {
    val lines = mutableListOf<String>()
    val headline = listOf(track.title.ifBlank { "未知歌曲" }, track.artists)
        .filter { it.isNotBlank() }
        .joinToString(" - ")
    lines += headline
    if (track.album.isNotBlank()) lines += track.album
    // Only the NetEase link shape is verified from iOS （复制链接）; QQ/汽水
    // ids are not known to be URL-ready, so no link is invented for them.
    if (track.platform == MusicPlatform.NETEASE && track.id.isNotBlank()) {
        lines += "https://music.163.com/#/song?id=${track.id}"
    }
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_SUBJECT, headline)
        putExtra(Intent.EXTRA_TEXT, lines.joinToString("\n"))
    }
    try {
        context.startActivity(Intent.createChooser(intent, t("分享")))
    } catch (error: ActivityNotFoundException) {
        message(t("分享失败"))
    }
}

@Composable
private fun MenuDivider() {
    HorizontalDivider(
        modifier = Modifier.padding(start = 58.dp),
        thickness = 0.5.dp,
        color = MaterialTheme.colorScheme.outlineVariant,
    )
}

@Composable
private fun MenuRow(
    title: String,
    glyph: PinelyGlyph? = null,
    glyphColor: Color? = null,
    customIcon: (@Composable (Color) -> Unit)? = null,
    value: String? = null,
    expanded: Boolean? = null,
    onClick: () -> Unit,
) {
    val contentColor = MaterialTheme.colorScheme.onSurface
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 11.dp)
            .semantics { contentDescription = title },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        when {
            glyph != null -> PinelyIcon(
                glyph = glyph,
                color = glyphColor ?: contentColor,
                size = 21.dp,
                cutout = MaterialTheme.colorScheme.surface,
            )
            customIcon != null -> customIcon(contentColor)
            else -> Spacer(Modifier.width(24.dp))
        }
        Spacer(Modifier.width(14.dp))
        Text(
            text = title,
            style = MaterialTheme.typography.bodyLarge,
            color = contentColor,
            modifier = Modifier.weight(1f),
        )
        if (value != null) {
            Text(
                text = value,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (expanded != null) {
            Spacer(Modifier.width(6.dp))
            PinelyIcon(
                glyph = if (expanded) PinelyGlyph.ChevronDown else PinelyGlyph.ChevronRight,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                size = 16.dp,
            )
        }
    }
}

@Composable
private fun MenuOptionRow(
    title: String,
    selected: Boolean,
    badge: String? = null,
    titleColor: Color? = null,
    matching: Boolean = false,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = enabled, onClick = onClick)
            .padding(start = 58.dp, end = 20.dp, top = 12.dp, bottom = 12.dp)
            .semantics {
                contentDescription = if (matching) "$title，音源匹配中" else title
            },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = title,
            style = MaterialTheme.typography.bodyLarge,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            color = titleColor ?: MaterialTheme.colorScheme.onSurface.copy(
                alpha = if (enabled || matching) 1f else 0.45f,
            ),
            modifier = Modifier.weight(1f),
        )
        if (matching) {
            CircularProgressIndicator(
                modifier = Modifier.size(18.dp),
                strokeWidth = 2.dp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.width(8.dp))
            Text(
                text = t("匹配中"),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.width(10.dp))
        }
        if (badge != null) {
            Text(
                text = badge,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier
                    .clip(RoundedCornerShape(50))
                    .background(MaterialTheme.colorScheme.surfaceVariant)
                    .padding(horizontal = 8.dp, vertical = 3.dp),
            )
            Spacer(Modifier.width(10.dp))
        }
        if (selected) {
            PinelyIcon(
                glyph = PinelyGlyph.Check,
                color = MaterialTheme.colorScheme.onSurface,
                size = 18.dp,
            )
        } else {
            Spacer(Modifier.width(20.dp))
        }
    }
}

/** Speech-bubble glyph (iOS text.bubble); no such PinelyGlyph exists yet. */
@Composable
private fun CommentIcon(color: Color, size: Dp = 24.dp) {
    Canvas(modifier = Modifier.size(size)) {
        val s = this.size.minDimension / 24f
        drawRoundRect(
            color = color,
            topLeft = Offset(3.2f * s, 4f * s),
            size = Size(17.6f * s, 12.4f * s),
            cornerRadius = androidx.compose.ui.geometry.CornerRadius(4f * s, 4f * s),
            style = Stroke(width = 2f * s),
        )
        drawLine(
            color = color,
            start = Offset(7.4f * s, 16.2f * s),
            end = Offset(6.2f * s, 20.4f * s),
            strokeWidth = 2f * s,
            cap = StrokeCap.Round,
        )
        drawLine(
            color = color,
            start = Offset(6.2f * s, 20.4f * s),
            end = Offset(11.4f * s, 16.4f * s),
            strokeWidth = 2f * s,
            cap = StrokeCap.Round,
        )
        listOf(8f, 12f, 16f).forEach { x ->
            drawCircle(color = color, radius = 1.15f * s, center = Offset(x * s, 10.2f * s))
        }
    }
}

/** Share glyph (arrow up out of a tray); no such PinelyGlyph exists yet. */
@Composable
private fun ShareIcon(color: Color, size: Dp = 24.dp) {
    Canvas(modifier = Modifier.size(size)) {
        val s = this.size.minDimension / 24f
        fun line(x1: Float, y1: Float, x2: Float, y2: Float) {
            drawLine(
                color = color,
                start = Offset(x1 * s, y1 * s),
                end = Offset(x2 * s, y2 * s),
                strokeWidth = 2.1f * s,
                cap = StrokeCap.Round,
            )
        }
        line(12f, 3.4f, 12f, 14.6f)
        line(7.2f, 7.6f, 12f, 3.2f)
        line(16.8f, 7.6f, 12f, 3.2f)
        line(5.4f, 10.6f, 5.4f, 19.6f)
        line(5.4f, 19.6f, 18.6f, 19.6f)
        line(18.6f, 19.6f, 18.6f, 10.6f)
    }
}

/**
 * 播放页底部互动栏： 收藏 / 歌词 / 队列 / 评论 / 更多.
 *
 * Sits on the player's dark artwork backdrop (iOS CompactSecondaryControls):
 * inactive items are white, active 歌词/队列 are blue (specified exception),
 * and the favorite heart is red when active. 评论/更多 carry no active
 * state in this signature, so they never turn blue.
 */
@Composable
fun PlayerInteractionBar(
    isFavorite: Boolean,
    lyricsOn: Boolean,
    queueOn: Boolean,
    onToggleFavorite: () -> Unit,
    onToggleLyrics: () -> Unit,
    onToggleQueue: () -> Unit,
    onOpenComments: () -> Unit,
    onMore: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 8.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.SpaceEvenly,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        InteractionItem(
            label = if (isFavorite) "取消收藏" else "收藏",
            displayLabel = t("收藏"),
            color = if (isFavorite) PinelyColors.FavoriteRed else InactiveOnPlayer,
            onClick = onToggleFavorite,
        ) { color ->
            PinelyIcon(glyph = PinelyGlyph.Heart, color = color, size = 20.dp)
        }
        InteractionItem(
            label = if (lyricsOn) t("显示封面") else t("显示歌词"),
            displayLabel = t("歌词"),
            color = if (lyricsOn) PinelyColors.SpecifiedBlue else InactiveOnPlayer,
            onClick = onToggleLyrics,
        ) { color ->
            PinelyIcon(glyph = PinelyGlyph.Lyrics, color = color, size = 20.dp)
        }
        InteractionItem(
            label = if (queueOn) t("关闭播放队列") else t("显示播放队列"),
            displayLabel = t("队列"),
            color = if (queueOn) PinelyColors.SpecifiedBlue else InactiveOnPlayer,
            onClick = onToggleQueue,
        ) { color ->
            PinelyIcon(glyph = PinelyGlyph.Queue, color = color, size = 20.dp)
        }
        InteractionItem(
            label = t("歌曲评论"),
            displayLabel = t("评论"),
            color = InactiveOnPlayer,
            onClick = onOpenComments,
        ) { color ->
            CommentIcon(color = color, size = 20.dp)
        }
        InteractionItem(
            label = t("更多操作"),
            displayLabel = t("更多"),
            color = InactiveOnPlayer,
            onClick = onMore,
        ) { color ->
            PinelyIcon(glyph = PinelyGlyph.More, color = color, size = 20.dp)
        }
    }
}

private val InactiveOnPlayer: Color = Color.White.copy(alpha = 0.75f)

@Composable
private fun InteractionItem(
    label: String,
    displayLabel: String,
    color: Color,
    onClick: () -> Unit,
    icon: @Composable (Color) -> Unit,
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .clip(RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 6.dp)
            .semantics { contentDescription = label },
    ) {
        icon(color)
        Spacer(Modifier.height(3.dp))
        Text(
            text = displayLabel,
            style = MaterialTheme.typography.labelSmall,
            color = color,
        )
    }
}

/**
 * 音源切换顶部提示： 「已切换到X音源」capsule. Pass null to hide; the caller
 * owns the auto-dismiss timing (set the name, then clear it after a delay).
 * A trailing「音乐」in [sourceName] is trimmed so QQ音乐 reads
 * 「已切换到QQ音源」rather than 「已切换到QQ音乐音源」.
 */
@Composable
fun SourceSwitchBanner(sourceName: String?, modifier: Modifier = Modifier) {
    // Keep the last name around so the exit animation still has text.
    var lastName by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(sourceName) {
        if (sourceName != null) lastName = sourceName
    }
    val shown = sourceName ?: lastName
    Box(modifier = modifier, contentAlignment = Alignment.Center) {
        AnimatedVisibility(
            visible = sourceName != null,
            enter = fadeIn() + slideInVertically { -it / 2 },
            exit = fadeOut() + slideOutVertically { -it / 2 },
        ) {
            if (shown != null) {
                val shortName = shown.removeSuffix("音乐").ifBlank { shown }
                Row(
                    modifier = Modifier
                        .shadow(elevation = 10.dp, shape = RoundedCornerShape(50))
                        .clip(RoundedCornerShape(50))
                        .background(
                            MaterialTheme.colorScheme.inverseSurface.copy(alpha = 0.92f),
                        )
                        .padding(horizontal = 16.dp, vertical = 7.dp)
                        .semantics {
                            contentDescription = "已切换到${shortName}音源"
                        },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    PinelyIcon(
                        glyph = PinelyGlyph.Swap,
                        color = MaterialTheme.colorScheme.inverseOnSurface,
                        size = 15.dp,
                    )
                    Spacer(Modifier.width(7.dp))
                    Text(
                        text = "已切换到${shortName}音源",
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.inverseOnSurface,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

/**
 * 音源匹配中 capsule: shown while a source is being matched — the
 * grey-track walk trying sources in 查看音源 order, or a manual switch
 * from the more menu. [sourceName] names the source currently being
 * tried when the resolver reported one. Pass [matching] = false to hide.
 */
@Composable
fun SourceMatchingBanner(
    matching: Boolean,
    sourceName: String? = null,
    modifier: Modifier = Modifier,
) {
    var lastName by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(sourceName) {
        if (sourceName != null) lastName = sourceName
    }
    val shownName = sourceName ?: lastName
    Box(modifier = modifier, contentAlignment = Alignment.Center) {
        AnimatedVisibility(
            visible = matching,
            enter = fadeIn() + slideInVertically { -it / 2 },
            exit = fadeOut() + slideOutVertically { -it / 2 },
        ) {
            Row(
                modifier = Modifier
                    .shadow(elevation = 10.dp, shape = RoundedCornerShape(50))
                    .clip(RoundedCornerShape(50))
                    .background(
                        MaterialTheme.colorScheme.inverseSurface.copy(alpha = 0.92f),
                    )
                    .padding(horizontal = 16.dp, vertical = 7.dp)
                    .semantics {
                        contentDescription = if (shownName != null) {
                            "音源匹配中，正在试${shownName}音源"
                        } else {
                            "音源匹配中"
                        }
                    },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CircularProgressIndicator(
                    modifier = Modifier.size(16.dp),
                    strokeWidth = 2.dp,
                    color = MaterialTheme.colorScheme.inverseOnSurface,
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    text = if (shownName != null) {
                        "音源匹配中 · ${shownName.removeSuffix("音乐")}"
                    } else {
                        "音源匹配中"
                    },
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.inverseOnSurface,
                    maxLines = 1,
                )
            }
        }
    }
}

/**
 * 黑胶模式唱片 + 唱臂 (iOS VinylTurntableView / VinylTonearmView):
 * grooved black disc with the cover as the centre label, rotating while
 * [isPlaying] and holding its angle when paused; the tonearm swings in
 * with a spring when playback starts, parks 32° away when it pauses,
 * wobbles faintly while playing, and lifts briefly on track change.
 *
 * The caller gives it a width (e.g. Modifier.width(320.dp)); the stage
 * is taller than the disc by the tonearm's headroom, like iOS.
 */
@Composable
fun VinylDisc(
    coverUrl: String?,
    isPlaying: Boolean,
    modifier: Modifier = Modifier,
    trackKey: String? = null,
) {
    val rotation = remember { Animatable(0f) }
    LaunchedEffect(isPlaying) {
        if (!isPlaying) return@LaunchedEffect
        while (true) {
            rotation.animateTo(
                targetValue = rotation.value + 360f,
                animationSpec = tween(durationMillis = 14_000, easing = LinearEasing),
            )
            rotation.snapTo(rotation.value - 360f)
        }
    }

    // Tonearm engage/disengage: spring swing between parked (-32°, iOS
    // parkedDegrees) and engaged (0° on the record); a track change
    // lifts it briefly, like iOS VinylTurntableView.
    var lifted by remember { mutableStateOf(false) }
    var firstTrack by remember { mutableStateOf(true) }
    LaunchedEffect(trackKey) {
        if (firstTrack) {
            firstTrack = false
            return@LaunchedEffect
        }
        lifted = true
        delay(320L)
        lifted = false
    }
    val engaged = isPlaying && !lifted
    val armAngle = animateFloatAsState(
        targetValue = if (engaged) 0f else -32f,
        animationSpec = spring(dampingRatio = 0.74f, stiffness = 170f),
        label = "tonearmAngle",
    )
    // Idle wobble while playing (iOS wobbleDegrees: two sines meeting
    // every 35.2 s). Read inside graphicsLayer so it never recomposes.
    val wobbleTransition = rememberInfiniteTransition(label = "tonearmWobble")
    val wobblePhase = wobbleTransition.animateFloat(
        initialValue = 0f,
        targetValue = (2.0 * PI).toFloat(),
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 35_200, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "tonearmWobblePhase",
    )

    // Stage: disc + tonearm headroom (iOS armHeight = disc * 0.68,
    // stageHeight = disc + armHeight * 0.38).
    BoxWithConstraints(
        modifier = modifier
            .aspectRatio(1f / 1.2584f)
            .semantics { contentDescription = t("黑胶唱片") },
    ) {
        val discSize = maxWidth
        val armHeight = discSize * 0.68f
        val armWidth = armHeight * 0.58f
        val coverSize = discSize * 0.38f

        // Rotating disc, sitting at the bottom of the stage.
        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .size(discSize)
                .shadow(elevation = 18.dp, shape = CircleShape)
                .clip(CircleShape)
                .background(Color(0xFF0B0B0D)),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer { rotationZ = rotation.value },
                contentAlignment = Alignment.Center,
            ) {
                Canvas(modifier = Modifier.fillMaxSize()) {
                    val radius = size.minDimension / 2f
                    val centre = Offset(size.width / 2f, size.height / 2f)
                    // Grooves: concentric rings from the label out to the
                    // rim, alternating alpha so the rotation is visible.
                    var ring = 0
                    var r = radius * 0.985f
                    while (r > radius * 0.42f) {
                        val alpha = when {
                            ring % 7 == 0 -> 0.16f
                            ring % 2 == 0 -> 0.07f
                            else -> 0.035f
                        }
                        drawCircle(
                            color = Color.White.copy(alpha = alpha),
                            radius = r,
                            center = centre,
                            style = Stroke(width = radius * 0.006f),
                        )
                        r -= radius * 0.022f
                        ring++
                    }
                    // Outer rim and label edge.
                    drawCircle(
                        color = Color.White.copy(alpha = 0.22f),
                        radius = radius * 0.995f,
                        center = centre,
                        style = Stroke(width = radius * 0.01f),
                    )
                    drawCircle(
                        color = Color.Black.copy(alpha = 0.55f),
                        radius = radius * 0.40f,
                        center = centre,
                        style = Stroke(width = radius * 0.012f),
                    )
                    // One brighter groove marker so a paused disc still
                    // reads as a record and a spinning one shows motion.
                    drawArc(
                        color = Color.White.copy(alpha = 0.20f),
                        startAngle = -38f,
                        sweepAngle = 52f,
                        useCenter = false,
                        topLeft = Offset(
                            centre.x - radius * 0.78f,
                            centre.y - radius * 0.78f,
                        ),
                        size = Size(radius * 1.56f, radius * 1.56f),
                        style = Stroke(
                            width = radius * 0.05f,
                            cap = StrokeCap.Round,
                        ),
                    )
                }
                RemoteCover(
                    url = coverUrl,
                    modifier = Modifier.size(coverSize),
                    cornerRadius = coverSize / 2f,
                    shadowElevation = 0.dp,
                )
            }
            // Spindle hole, fixed at the centre above the rotating label.
            Canvas(
                modifier = Modifier
                    .size(discSize * 0.045f)
                    .clip(CircleShape)
                    .background(Color(0xFF17171A)),
            ) {
                drawCircle(
                    color = Color.White.copy(alpha = 0.35f),
                    radius = size.minDimension / 2f,
                    style = Stroke(width = size.minDimension * 0.14f),
                )
            }
        }

        // Tonearm above the disc, pivot top-centre shifted right
        // (iOS offset x = disc * 0.12).
        Box(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .offset(x = discSize * 0.12f)
                .size(width = armWidth, height = armHeight),
        ) {
            // Rotating arm assembly (tube / counterweight / headshell).
            Canvas(
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        val seconds = wobblePhase.value / (2.0 * PI) * 35.2
                        val wobble = if (engaged) {
                            (sin(seconds * 2.0 * PI / 3.2) * 0.20 +
                                sin(seconds * 2.0 * PI / 1.1 + 0.6) * 0.08)
                                .toFloat()
                        } else {
                            0f
                        }
                        rotationZ = armAngle.value + wobble
                        // Pivot: centre-x, pivotSize / 2 down from the top
                        // (pivotSize = armWidth * 0.46, armWidth = h * 0.58).
                        transformOrigin = TransformOrigin(0.5f, 0.1334f)
                        shadowElevation = 6f
                    },
            ) {
                drawTonearmAssembly()
            }
            // Static pivot base above the arm.
            Canvas(modifier = Modifier.fillMaxSize()) {
                drawTonearmPivotBase()
            }
        }
    }
}

/**
 * Rotating tonearm assembly in a width x height box (width = height *
 * 0.58), geometry ported from iOS VinylTonearmView: S-curve metallic
 * tube from the pivot down-left, counterweight behind the pivot,
 * headshell + red cartridge + stylus at (0.31w, 0.74h) of the assembly
 * (which itself sits pivotY below the box top).
 */
private fun androidx.compose.ui.graphics.drawscope.DrawScope.drawTonearmAssembly() {
    val w = size.width
    val h = size.height
    val pivotY = w * 0.46f * 0.5f
    val tubeWidth = (w * 0.058f).coerceAtLeast(5f)

    // Counterweight behind the pivot.
    val counterWidth = tubeWidth * 2.6f
    val counterHeight = h * 0.15f
    drawRoundRect(
        brush = Brush.horizontalGradient(
            listOf(
                Color.White.copy(alpha = 0.75f),
                Color.White.copy(alpha = 0.25f),
                Color.White.copy(alpha = 0.65f),
            ),
        ),
        topLeft = Offset(w / 2f - counterWidth / 2f, pivotY - h * 0.08f - counterHeight / 2f),
        size = Size(counterWidth, counterHeight),
        cornerRadius = CornerRadius(counterWidth / 2f, counterWidth / 2f),
    )

    // S-curve tube path (iOS TonearmPath control points).
    fun tubePath(dx: Float, dy: Float): Path = Path().apply {
        moveTo(w * 0.5f + dx, pivotY + dy)
        cubicTo(
            w * 0.52f + dx, pivotY + h * 0.10f + dy,
            w * 0.58f + dx, pivotY + h * 0.20f + dy,
            w * 0.58f + dx, pivotY + h * 0.28f + dy,
        )
        cubicTo(
            w * 0.58f + dx, pivotY + h * 0.38f + dy,
            w * 0.45f + dx, pivotY + h * 0.48f + dy,
            w * 0.42f + dx, pivotY + h * 0.55f + dy,
        )
        cubicTo(
            w * 0.38f + dx, pivotY + h * 0.62f + dy,
            w * 0.33f + dx, pivotY + h * 0.70f + dy,
            w * 0.31f + dx, pivotY + h * 0.74f + dy,
        )
    }
    // Shadow behind the arm, then the metallic tube.
    drawPath(
        path = tubePath(3f, 4f),
        color = Color.Black.copy(alpha = 0.35f),
        style = Stroke(width = tubeWidth * 1.5f, cap = StrokeCap.Round),
    )
    drawPath(
        path = tubePath(0f, 0f),
        brush = Brush.horizontalGradient(
            listOf(
                Color.White.copy(alpha = 0.98f),
                Color.White.copy(alpha = 0.55f),
                Color.White.copy(alpha = 0.92f),
                Color.White.copy(alpha = 0.40f),
            ),
        ),
        style = Stroke(width = tubeWidth, cap = StrokeCap.Round),
    )

    // Headshell & cartridge, tilted 24° (iOS).
    val headWidth = w * 0.24f
    val headHeight = h * 0.22f
    val headCentre = Offset(w * 0.31f, pivotY + h * 0.74f)
    withTransform({ rotate(24f, headCentre) }) {
        drawRoundRect(
            brush = Brush.verticalGradient(
                listOf(
                    Color.White.copy(alpha = 0.32f),
                    Color.Black.copy(alpha = 0.90f),
                ),
            ),
            topLeft = Offset(
                headCentre.x - headWidth / 2f,
                headCentre.y - headHeight / 2f,
            ),
            size = Size(headWidth, headHeight),
            cornerRadius = CornerRadius(4f, 4f),
        )
        drawRoundRect(
            color = Color.White.copy(alpha = 0.35f),
            topLeft = Offset(
                headCentre.x - headWidth / 2f,
                headCentre.y - headHeight / 2f,
            ),
            size = Size(headWidth, headHeight),
            cornerRadius = CornerRadius(4f, 4f),
            style = Stroke(width = 1.2f),
        )
        // Finger lift on the headshell side.
        drawRoundRect(
            brush = Brush.verticalGradient(
                listOf(
                    Color.White.copy(alpha = 0.85f),
                    Color.White.copy(alpha = 0.40f),
                ),
            ),
            topLeft = Offset(
                headCentre.x + headWidth * 0.52f - 2f,
                headCentre.y - headHeight * 0.1f - headHeight * 0.225f,
            ),
            size = Size(4f, headHeight * 0.45f),
            cornerRadius = CornerRadius(2f, 2f),
        )
        // Red cartridge band + silver stylus tip at the bottom.
        val bandWidth = headWidth * 0.65f
        drawRoundRect(
            brush = Brush.verticalGradient(
                listOf(Color(0xFFEB3838), Color(0xFF8C1414)),
            ),
            topLeft = Offset(
                headCentre.x - bandWidth / 2f,
                headCentre.y + headHeight / 2f - 10f,
            ),
            size = Size(bandWidth, 7f),
            cornerRadius = CornerRadius(1.5f, 1.5f),
        )
        val needle = Path().apply {
            moveTo(headCentre.x - 2.5f, headCentre.y + headHeight / 2f - 3f)
            lineTo(headCentre.x + 2.5f, headCentre.y + headHeight / 2f - 3f)
            lineTo(headCentre.x, headCentre.y + headHeight / 2f + 3f)
            close()
        }
        drawPath(needle, Color.White.copy(alpha = 0.95f))
    }
}

/** Static metallic pivot base (iOS pivotBase), centred at the pivot. */
private fun androidx.compose.ui.graphics.drawscope.DrawScope.drawTonearmPivotBase() {
    val w = size.width
    val pivotSize = w * 0.46f
    val centre = Offset(w / 2f, pivotSize / 2f)
    // Drop shadow.
    drawCircle(
        color = Color.Black.copy(alpha = 0.5f),
        radius = pivotSize * 0.55f,
        center = centre + Offset(0f, 3f),
    )
    // Outer metallic rim.
    drawCircle(
        brush = Brush.linearGradient(
            listOf(
                Color.White.copy(alpha = 0.82f),
                Color.White.copy(alpha = 0.35f),
                Color.White.copy(alpha = 0.75f),
            ),
            start = centre - Offset(pivotSize / 2f, pivotSize / 2f),
            end = centre + Offset(pivotSize / 2f, pivotSize / 2f),
        ),
        radius = pivotSize / 2f,
        center = centre,
    )
    drawCircle(
        color = Color.White.copy(alpha = 0.5f),
        radius = pivotSize / 2f,
        center = centre,
        style = Stroke(width = 1.2f),
    )
    // Dark inner disc.
    drawCircle(
        brush = Brush.radialGradient(
            listOf(
                Color.White.copy(alpha = 0.24f),
                Color.Black.copy(alpha = 0.92f),
            ),
            center = centre,
            radius = pivotSize * 0.42f,
        ),
        radius = pivotSize * 0.40f,
        center = centre,
    )
    // Chrome bearing cap + centre screw.
    drawCircle(
        brush = Brush.linearGradient(
            listOf(
                Color.White.copy(alpha = 0.95f),
                Color.White.copy(alpha = 0.55f),
                Color.White.copy(alpha = 0.85f),
            ),
            start = centre - Offset(pivotSize * 0.2f, pivotSize * 0.2f),
            end = centre + Offset(pivotSize * 0.2f, pivotSize * 0.2f),
        ),
        radius = pivotSize * 0.20f,
        center = centre,
    )
    drawCircle(
        color = Color.Black.copy(alpha = 0.88f),
        radius = pivotSize * 0.07f,
        center = centre,
    )
}
