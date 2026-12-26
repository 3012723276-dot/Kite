package dev.yuxinqiao.kumone.ui.pages

import android.Manifest
import android.content.ClipData
import android.content.pm.PackageManager
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import dev.yuxinqiao.kumone.data.AppLanguage
import dev.yuxinqiao.kumone.data.AppSettings
import dev.yuxinqiao.kumone.data.AudioCacheLimit
import dev.yuxinqiao.kumone.data.FeedbackBackend
import dev.yuxinqiao.kumone.data.LocalStore
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.userFacingMessage
import dev.yuxinqiao.kumone.data.plugins.PluginManager
import dev.yuxinqiao.kumone.ui.I18n
import dev.yuxinqiao.kumone.ui.PinelyGlyph
import dev.yuxinqiao.kumone.ui.t
import dev.yuxinqiao.kumone.ui.PinelyIcon
import java.io.File
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 设置全项页 — one-to-one port of iOS SettingsView (iOS layout) plus its
 * sub-pages: 存储空间 / 关于 Pinely / 运行日志 / 新手引导 / 反馈 Bug /
 * 支持 / 赞赏. Captions are iOS verbatim only; nothing invented.
 *
 * Deliberately absent (not applicable on Android, never faked):
 * macOS AutoMix / 桌面歌词 / 快捷键 / 输出设备, iCloud 同步 section,
 * and the TrollStore/IPA caption under 检查更新.
 * Theme / language / now-playing mode etc. are persisted here via
 * [AppSettings]; the coordinator consumes them in the main UI.
 */

private enum class SettingsSubPage { MAIN, STORAGE, ABOUT, RUN_LOG, ONBOARDING, BUG_REPORT, SUPPORT }

@Composable
fun SettingsPage(
    settings: AppSettings,
    store: LocalStore,
    pluginManager: PluginManager,
    versionName: String,
    onBack: () -> Unit,
    onOpenAccounts: () -> Unit,
    onOpenPlugins: () -> Unit,
    onOpenAudioSources: () -> Unit,
    onCheckUpdate: () -> Unit,
    onCommonPlatformChanged: () -> Unit,
    message: (String) -> Unit,
) {
    var subPage by remember { mutableStateOf(SettingsSubPage.MAIN) }
    BackHandler(enabled = subPage != SettingsSubPage.MAIN) {
        subPage = SettingsSubPage.MAIN
    }
    when (subPage) {
        SettingsSubPage.MAIN -> SettingsMainPage(
            settings = settings,
            store = store,
            versionName = versionName,
            onBack = onBack,
            onOpenAccounts = onOpenAccounts,
            onOpenPlugins = onOpenPlugins,
            onOpenAudioSources = onOpenAudioSources,
            onCheckUpdate = onCheckUpdate,
            onCommonPlatformChanged = onCommonPlatformChanged,
            openSubPage = { subPage = it },
            message = message,
        )
        SettingsSubPage.STORAGE -> StorageSpacePage(
            settings = settings,
            onBack = { subPage = SettingsSubPage.MAIN },
        )
        SettingsSubPage.ABOUT -> AboutPage(
            versionName = versionName,
            onBack = { subPage = SettingsSubPage.MAIN },
            onOpenRunLog = { subPage = SettingsSubPage.RUN_LOG },
            message = message,
        )
        SettingsSubPage.RUN_LOG -> RunLogPage(
            onBack = { subPage = SettingsSubPage.MAIN },
            message = message,
        )
        SettingsSubPage.ONBOARDING -> OnboardingPage(
            settings = settings,
            onFinish = { subPage = SettingsSubPage.MAIN },
        )
        SettingsSubPage.BUG_REPORT -> BugReportPage(
            versionName = versionName,
            onBack = { subPage = SettingsSubPage.MAIN },
            message = message,
        )
        SettingsSubPage.SUPPORT -> SupportAuthorPage(
            versionName = versionName,
            onBack = { subPage = SettingsSubPage.MAIN },
            message = message,
        )
    }
}

// ---------------------------------------------------------------------------
// Shared small pieces
// ---------------------------------------------------------------------------

/** iOS verbatim caption rendered inside a card, under its row. */
@Composable
private fun InCardCaption(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.bodySmall,
        fontSize = 11.sp,
        lineHeight = 14.sp,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(start = 14.dp, end = 14.dp, top = 1.dp, bottom = 9.dp),
    )
}

/**
 * Menu-picker row matching the iOS shape: current value on the right,
 * dropdown with a checkmark on the selected option, monochrome.
 */
@Composable
private fun <T> OptionRow(
    title: String,
    options: List<Pair<T, String>>,
    selected: T,
    showDivider: Boolean = true,
    onSelect: (T) -> Unit,
) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        PageValueRow(
            title = title,
            value = options.firstOrNull { it.first == selected }?.second ?: "",
            showDivider = showDivider,
            onClick = { expanded = true },
        )
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            options.forEach { (value, label) ->
                DropdownMenuItem(
                    text = {
                        Text(
                            text = label,
                            fontSize = 14.sp,
                            color = if (value == selected) {
                                MaterialTheme.colorScheme.onSurface
                            } else {
                                MaterialTheme.colorScheme.onSurfaceVariant
                            },
                        )
                    },
                    leadingIcon = if (value == selected) {
                        {
                            PinelyIcon(
                                glyph = PinelyGlyph.Check,
                                color = MaterialTheme.colorScheme.onSurface,
                                size = 14.dp,
                            )
                        }
                    } else {
                        null
                    },
                    onClick = {
                        expanded = false
                        onSelect(value)
                    },
                )
            }
        }
    }
}

private fun openExternal(context: Context, url: String, message: (String) -> Unit) {
    runCatching {
        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
    }.onFailure { message(t("无法打开链接")) }
}

private fun copyToClipboard(context: Context, text: String) {
    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
    clipboard?.setPrimaryClip(ClipData.newPlainText("Pinely", text))
}

/** iOS AppLanguage.systemDefault, mapped from the Android system locale. */
private fun systemDefaultLanguage(): AppLanguage {
    val locale = Locale.getDefault()
    val tag = locale.toLanguageTag()
    return when {
        tag.startsWith("zh-Hant") || tag.startsWith("zh-TW") ||
            tag.startsWith("zh-HK") || tag.startsWith("zh-MO") ->
            AppLanguage.TRADITIONAL_CHINESE
        locale.language == "zh" -> AppLanguage.SIMPLIFIED_CHINESE
        locale.language == "ja" -> AppLanguage.JAPANESE
        locale.language == "ko" -> AppLanguage.KOREAN
        else -> AppLanguage.ENGLISH
    }
}

// ---------------------------------------------------------------------------
// Main settings list (iOS SettingsView order)
// ---------------------------------------------------------------------------

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SettingsMainPage(
    settings: AppSettings,
    store: LocalStore,
    versionName: String,
    onBack: () -> Unit,
    onOpenAccounts: () -> Unit,
    onOpenPlugins: () -> Unit,
    onOpenAudioSources: () -> Unit,
    onCheckUpdate: () -> Unit,
    onCommonPlatformChanged: () -> Unit,
    openSubPage: (SettingsSubPage) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    var commonPlatform by remember { mutableStateOf(store.commonPlatform) }
    val effectiveLanguage = settings.appLanguage ?: systemDefaultLanguage()
    // iOS orderedAppLanguages: current language first, then the rest.
    val orderedLanguages = listOf(effectiveLanguage) +
        AppLanguage.entries.filter { it != effectiveLanguage }

    PageScaffold(
        title = t("设置"),
        onBack = onBack,
        trailing = {
            // iOS settings sheet: 完成 capsule, top right.
            Text(
                text = t("完成"),
                fontSize = 13.5.sp,
                lineHeight = 17.sp,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier
                    .clip(RoundedCornerShape(14.dp))
                    .background(MaterialTheme.colorScheme.surface)
                    .clickable { onBack() }
                    .padding(horizontal = 14.dp, vertical = 5.dp),
            )
        },
    ) {
        // ---- 播放 ----
        item { PageSectionHeader(t("播放")) }
        item {
            PageCard {
                PageSwitchRow(
                    title = t("灰色歌曲解锁"),
                    checked = settings.enableUnblock,
                    showDivider = false,
                    onCheckedChange = { settings.updateEnableUnblock(it) },
                )
                InCardCaption(t("无版权或下架歌曲将从已启用音源中匹配播放"))
                PageDivider()
                OptionRow(
                    title = t("常用音乐软件"),
                    options = MusicPlatform.entries.map { it to t(it.displayName) },
                    selected = commonPlatform,
                    showDivider = false,
                    onSelect = { platform ->
                        commonPlatform = platform
                        store.commonPlatform = platform
                        onCommonPlatformChanged()
                    },
                )
            }
        }

        // ---- 音源 (only while grey-song unlock is on, as in iOS) ----
        if (settings.enableUnblock) {
            item { PageSectionHeader(t("音源")) }
            item {
                PageCard {
                    PageRow(
                        title = t("查看音源"),
                        glyph = PinelyGlyph.Wave,
                        showDivider = false,
                        onClick = onOpenAudioSources,
                    )
                }
            }
        }

        // ---- 外观 ----
        item { PageSectionHeader(t("外观")) }
        item {
            PageCard {
                OptionRow(
                    title = t("主题"),
                    options = dev.yuxinqiao.kumone.data.AppAppearance.entries
                        .map { it to t(it.displayName) },
                    selected = settings.appearance,
                    onSelect = { settings.updateAppearance(it) },
                )
                OptionRow(
                    title = t("播放页模式"),
                    options = dev.yuxinqiao.kumone.data.NowPlayingMode.entries
                        .map { it to t(it.displayName) },
                    selected = settings.nowPlayingMode,
                    onSelect = { settings.updateNowPlayingMode(it) },
                )
                OptionRow(
                    title = t("语言"),
                    options = orderedLanguages.map { it to it.nativeName },
                    selected = effectiveLanguage,
                    onSelect = { settings.updateAppLanguage(it); I18n.setLanguage(it) },
                )
                // Android-only (user-requested, no iOS counterpart):
                // overall UI scale, same slider shape as 背景色强度 below.
                Column(
                    modifier = Modifier.padding(
                        start = 14.dp, end = 14.dp, top = 6.dp, bottom = 2.dp,
                    ),
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            text = t("界面大小"),
                            fontSize = 14.sp,
                            lineHeight = 18.sp,
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = "${Math.round(settings.uiScale * 100)}%",
                            fontSize = 12.5.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    Slider(
                        value = settings.uiScale,
                        onValueChange = { settings.updateUiScale(it) },
                        valueRange = AppSettings.UI_SCALE_MIN..AppSettings.UI_SCALE_MAX,
                        // 50%–200% in 5% stops (29 intermediate ticks).
                        steps = 29,
                        colors = SliderDefaults.colors(
                            thumbColor = MaterialTheme.colorScheme.onSurface,
                            activeTrackColor = MaterialTheme.colorScheme.onSurface,
                            inactiveTrackColor = MaterialTheme.colorScheme.surfaceVariant,
                        ),
                    )
                    Row {
                        Text(
                            text = "50%",
                            style = MaterialTheme.typography.bodySmall,
                            fontSize = 11.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = "200%",
                            style = MaterialTheme.typography.bodySmall,
                            fontSize = 11.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                InCardCaption(t("调整界面文字与控件的整体大小"))
                PageDivider()
                PageSwitchRow(
                    title = t("显示会员标识"),
                    checked = settings.showMembershipBadge,
                    onCheckedChange = { settings.updateShowMembershipBadge(it) },
                )
                PageSwitchRow(
                    title = t("点击封面打开专辑"),
                    checked = settings.openAlbumOnArtworkClick,
                    onCheckedChange = { settings.updateOpenAlbumOnArtworkClick(it) },
                )
                PageSwitchRow(
                    title = t("锁屏歌词"),
                    checked = settings.lockScreenLyrics,
                    onCheckedChange = { settings.updateLockScreenLyrics(it) },
                )
                PageSwitchRow(
                    title = t("流光背景"),
                    checked = settings.fluidNowPlayingBackground,
                    showDivider = false,
                    onCheckedChange = { settings.updateFluidNowPlayingBackground(it) },
                )
                InCardCaption(t("播放页背景随封面颜色缓慢流动；低电量或减少动态效果时自动静止"))
                PageDivider()
                PageSwitchRow(
                    title = t("横屏封面流"),
                    checked = settings.coverFlowEnabled,
                    showDivider = false,
                    onCheckedChange = { settings.updateCoverFlowEnabled(it) },
                )
                InCardCaption(t("横屏时在资料库以封面流浏览歌单"))
                PageDivider()
                PageSwitchRow(
                    title = t("显示歌词翻译"),
                    checked = settings.showLyricsTranslation,
                    onCheckedChange = { settings.updateShowLyricsTranslation(it) },
                )
                PageSwitchRow(
                    title = t("逐字歌词（卡拉OK）"),
                    checked = settings.verbatimLyrics,
                    onCheckedChange = { settings.updateVerbatimLyrics(it) },
                )
                OptionRow(
                    title = t("日文歌词读音"),
                    options = dev.yuxinqiao.kumone.data.LyricsAnnotation.entries
                        .map { it to t(it.displayName) },
                    selected = settings.lyricsAnnotation,
                    showDivider = false,
                    onSelect = { settings.updateLyricsAnnotation(it) },
                )
                InCardCaption(t("罗马音在歌词上方另起一行，汉字读音把假名标在汉字正上方；缺少官方罗马音时自动生成读音"))
                PageDivider()
                PageSwitchRow(
                    title = t("主界面环境色"),
                    checked = settings.showMainWindowAmbientBackground,
                    showDivider = settings.showMainWindowAmbientBackground,
                    onCheckedChange = { settings.updateShowMainWindowAmbientBackground(it) },
                )
                if (settings.showMainWindowAmbientBackground) {
                    Column(
                        modifier = Modifier.padding(
                            start = 14.dp, end = 14.dp, top = 6.dp, bottom = 9.dp,
                        ),
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = t("背景色强度"),
                                fontSize = 14.sp,
                                lineHeight = 18.sp,
                                color = MaterialTheme.colorScheme.onSurface,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                text = "${(settings.mainWindowAmbientBackgroundIntensity * 100).toInt()}%",
                                fontSize = 12.5.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        Slider(
                            value = settings.mainWindowAmbientBackgroundIntensity,
                            onValueChange = {
                                settings.updateMainWindowAmbientBackgroundIntensity(it)
                            },
                            valueRange = 0.5f..1.5f,
                            steps = 9,
                            colors = SliderDefaults.colors(
                                thumbColor = MaterialTheme.colorScheme.onSurface,
                                activeTrackColor = MaterialTheme.colorScheme.onSurface,
                                inactiveTrackColor = MaterialTheme.colorScheme.surfaceVariant,
                            ),
                        )
                        Row {
                            Text(
                                text = "50%",
                                style = MaterialTheme.typography.bodySmall,
                                fontSize = 11.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                text = "150%",
                                style = MaterialTheme.typography.bodySmall,
                                fontSize = 11.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
        }

        // ---- 存储 ----
        item { PageSectionHeader(t("存储")) }
        item {
            PageCard {
                PageRow(
                    title = t("存储空间"),
                    glyph = PinelyGlyph.Layers,
                    showDivider = false,
                    onClick = { openSubPage(SettingsSubPage.STORAGE) },
                )
            }
        }

        // ---- 更新 ----
        item { PageSectionHeader(t("更新")) }
        item {
            PageCard {
                PageSwitchRow(
                    title = t("启动时自动检查更新"),
                    checked = settings.autoCheckUpdates,
                    showDivider = false,
                    onCheckedChange = { settings.updateAutoCheckUpdates(it) },
                )
                InCardCaption(t("关闭后启动不再自动弹出更新提示，仍可手动检查更新"))
            }
        }

        // ---- 通用 ----
        item { PageSectionHeader(t("通用")) }
        item {
            PageCard {
                PageRow(
                    title = t("新手引导"),
                    glyph = PinelyGlyph.Star,
                    onClick = { openSubPage(SettingsSubPage.ONBOARDING) },
                )
                PageRow(
                    title = t("插件"),
                    glyph = PinelyGlyph.Grid,
                    onClick = onOpenPlugins,
                )
                PageRow(
                    title = t("平台账号"),
                    glyph = PinelyGlyph.Person,
                    showDivider = false,
                    onClick = onOpenAccounts,
                )
            }
        }

        // ---- 关于 ----
        item { PageSectionHeader(t("关于")) }
        item {
            PageCard {
                PageRow(
                    title = "Pinely",
                    value = versionName,
                    showChevron = false,
                )
                InCardCaption(t("安卓版，基于iOSv1.0.7 "))
                PageRow(
                    title = t("关于 Pinely"),
                    glyph = PinelyGlyph.MusicNote,
                    onClick = { openSubPage(SettingsSubPage.ABOUT) },
                )
                PageRow(
                    title = t("运行日志"),
                    glyph = PinelyGlyph.Queue,
                    onClick = { openSubPage(SettingsSubPage.RUN_LOG) },
                )
                PageRow(
                    title = t("检查更新"),
                    glyph = PinelyGlyph.Swap,
                    showDivider = false,
                    onClick = onCheckUpdate,
                )
                InCardCaption(t("有新版本时可下载 APK 安装更新，登录状态与设置保留"))
            }
        }

        // ---- 联系作者 ----
        item { PageSectionHeader(t("联系作者")) }
        item {
            PageCard {
                ContactRow(
                    title = "Telegram",
                    value = "t.me/Kite_090127",
                    onClick = { openExternal(context, "https://t.me/Kite_090127", message) },
                    onLongClick = {
                        copyToClipboard(context, "t.me/Kite_090127")
                        message(t("已复制"))
                    },
                )
                ContactRow(
                    title = "Twitter",
                    value = "x.com/kite_090127",
                    onClick = {
                        openExternal(context, "https://x.com/kite_090127?s=11", message)
                    },
                    onLongClick = {
                        copyToClipboard(context, "x.com/kite_090127")
                        message(t("已复制"))
                    },
                )
                ContactRow(
                    title = "Email",
                    value = "kite090127@gmail.com",
                    onClick = {
                        openExternal(context, "mailto:kite090127@gmail.com", message)
                    },
                    onLongClick = {
                        copyToClipboard(context, "kite090127@gmail.com")
                        message(t("已复制"))
                    },
                )
                PageRow(
                    title = t("反馈 Bug"),
                    onClick = { openSubPage(SettingsSubPage.BUG_REPORT) },
                )
                PageRow(
                    title = t("支持 / 赞赏"),
                    showDivider = false,
                    onClick = { openSubPage(SettingsSubPage.SUPPORT) },
                )
            }
        }
    }
}

/** Contact row: tap opens, long-press copies (iOS context menu). No icon. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ContactRow(
    title: String,
    value: String,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .combinedClickable(onClick = onClick, onLongClick = onLongClick)
                .padding(horizontal = 14.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = title,
                fontSize = 14.sp,
                lineHeight = 18.sp,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.weight(1f),
            )
            Text(
                text = value,
                style = MaterialTheme.typography.bodyMedium,
                fontSize = 12.5.sp,
                lineHeight = 16.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        PageDivider()
    }
}

// ---------------------------------------------------------------------------
// 存储空间 (iOS StorageSpaceView)
// ---------------------------------------------------------------------------

private data class StorageSnapshot(
    val deviceTotal: Long,
    val deviceUsed: Long,
    val appBytes: Long,
    val imageCache: Long,
    val musicCache: Long,
    val downloads: Long,
    val plugins: Long,
    val appData: Long,
)

private fun directorySize(file: File): Long {
    if (!file.exists()) return 0L
    if (file.isFile) return file.length()
    return file.listFiles()?.sumOf { directorySize(it) } ?: 0L
}

/**
 * Real on-disk accounting. Android layout today: downloads in
 * filesDir/downloads, plugin scripts in filesDir/Plugins, decrypted soda
 * audio in cacheDir/PinelySodaDecrypted (歌曲缓存); the rest of cacheDir
 * counts as 图片缓存 (covers are memory-cached only for now, so this is
 * whatever else the system cache holds). 应用数据 is the remainder of
 * filesDir. Clearing deletes the real files.
 */
private fun computeStorage(context: Context): StorageSnapshot {
    val filesDir = context.filesDir
    val cacheDir = context.cacheDir
    val downloadsDir = File(filesDir, "downloads")
    val pluginsDir = File(filesDir, "Plugins")
    val musicCacheDir = File(cacheDir, "PinelySodaDecrypted")
    val downloads = directorySize(downloadsDir)
    val plugins = directorySize(pluginsDir)
    val musicCache = directorySize(musicCacheDir)
    val cacheTotal = directorySize(cacheDir)
    val imageCache = (cacheTotal - musicCache).coerceAtLeast(0L)
    val filesTotal = directorySize(filesDir)
    val appData = (filesTotal - downloads - plugins).coerceAtLeast(0L)
    val stat = runCatching { StatFs(filesDir.absolutePath) }.getOrNull()
    val total = stat?.totalBytes ?: 0L
    val available = stat?.availableBytes ?: 0L
    return StorageSnapshot(
        deviceTotal = total,
        deviceUsed = (total - available).coerceAtLeast(0L),
        appBytes = filesTotal + cacheTotal,
        imageCache = imageCache,
        musicCache = musicCache,
        downloads = downloads,
        plugins = plugins,
        appData = appData,
    )
}

@Composable
private fun StorageSpacePage(settings: AppSettings, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var snapshot by remember { mutableStateOf<StorageSnapshot?>(null) }
    var clearing by remember { mutableStateOf(false) }
    // Real automatic limit for the 「自动（X）」label (iOS automaticLimitMB).
    var automaticLimitMB by remember { mutableStateOf<Int?>(null) }

    suspend fun reload() {
        snapshot = withContext(Dispatchers.IO) { computeStorage(context) }
    }

    LaunchedEffect(Unit) { reload() }

    // iOS StorageSpaceView cycle: entering the page or changing the
    // cache switch / limit recomputes the effective limit (automatic
    // formula or manual size), evicts oldest cache files past it, then
    // re-reads the snapshot so the rows show post-cleanup sizes.
    LaunchedEffect(
        settings.enableAudioCache,
        settings.audioCacheAutomatic,
        settings.audioCacheSizeMB,
    ) {
        val limit = withContext(Dispatchers.IO) {
            AudioCacheLimit.enforceCurrentLimit(context, settings, refresh = true)
        }
        automaticLimitMB = if (settings.audioCacheAutomatic) limit else null
        reload()
    }

    fun clear(target: File, exclude: File? = null) {
        if (clearing) return
        clearing = true
        scope.launch {
            withContext(Dispatchers.IO) {
                target.listFiles()?.forEach { child ->
                    if (exclude == null || child.absolutePath != exclude.absolutePath) {
                        child.deleteRecursively()
                    }
                }
            }
            reload()
            clearing = false
        }
    }

    fun format(bytes: Long): String = Formatter.formatFileSize(context, bytes)

    // iOS manual cache limits; a previously stored off-ladder size stays
    // selectable until changed (same rule as StorageSpaceView).
    val manualLimits = remember(settings.audioCacheAutomatic, settings.audioCacheSizeMB) {
        val sizes = mutableListOf(500, 1_000, 2_000, 5_000, 10_000)
        if (!settings.audioCacheAutomatic && settings.audioCacheSizeMB !in sizes) {
            sizes.add(settings.audioCacheSizeMB)
            sizes.sort()
        }
        sizes
    }

    PageScaffold(title = t("存储空间"), onBack = onBack) {
        item {
            Spacer(Modifier.height(16.dp))
            PageCard {
                Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) {
                    val snap = snapshot
                    if (snap == null) {
                        Text(
                            text = t("正在计算存储空间…"),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    } else if (snap.deviceTotal > 0) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = Build.MODEL ?: "Android",
                                fontWeight = FontWeight.SemiBold,
                                color = MaterialTheme.colorScheme.onSurface,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                text = t("已用 %@，共 %@", format(snap.deviceUsed), format(snap.deviceTotal)),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        Spacer(Modifier.height(10.dp))
                        // Capacity bar: Pinely share in black/white, the
                        // rest of the used space in muted grey.
                        val appFraction = (snap.appBytes.toFloat() / snap.deviceTotal)
                            .coerceIn(0f, 1f)
                        val usedFraction = (snap.deviceUsed.toFloat() / snap.deviceTotal)
                            .coerceIn(appFraction, 1f)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(8.dp)
                                .clip(RoundedCornerShape(4.dp))
                                .background(MaterialTheme.colorScheme.surfaceVariant),
                        ) {
                            if (appFraction > 0f) {
                                Box(
                                    modifier = Modifier
                                        .weight(appFraction)
                                        .height(8.dp)
                                        .background(MaterialTheme.colorScheme.onSurface),
                                )
                            }
                            if (usedFraction > appFraction) {
                                Box(
                                    modifier = Modifier
                                        .weight(usedFraction - appFraction)
                                        .height(8.dp)
                                        .background(MaterialTheme.colorScheme.outline),
                                )
                            }
                            if (usedFraction < 1f) {
                                Spacer(Modifier.weight(1f - usedFraction))
                            }
                        }
                    } else {
                        Text(
                            text = t("暂时无法读取设备容量"),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }

        item { Spacer(Modifier.height(16.dp)) }
        item {
            PageCard {
                PageRow(
                    title = t("Pinely 占用"),
                    value = snapshot?.let { format(it.appBytes) } ?: "—",
                    showChevron = false,
                    showDivider = false,
                )
            }
        }

        // 图片缓存
        item { Spacer(Modifier.height(16.dp)) }
        item {
            PageCard {
                PageRow(
                    title = t("图片缓存"),
                    value = snapshot?.let { format(it.imageCache) } ?: "—",
                    glyph = PinelyGlyph.Grid,
                    showChevron = false,
                )
                PageRow(
                    title = t("清除图片缓存"),
                    titleColor = if ((snapshot?.imageCache ?: 0L) > 0 && !clearing) {
                        Color(0xFFFF3B30)
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    },
                    showChevron = false,
                    showDivider = false,
                    onClick = if ((snapshot?.imageCache ?: 0L) > 0 && !clearing) {
                        {
                            clear(
                                context.cacheDir,
                                exclude = File(context.cacheDir, "PinelySodaDecrypted"),
                            )
                        }
                    } else {
                        null
                    },
                )
            }
            PageCaption(t("清除后保留已下载歌曲的封面。"))
        }

        // 歌曲缓存 + 上限 (iOS keeps these rows in the storage page)
        item { Spacer(Modifier.height(16.dp)) }
        item {
            PageCard {
                PageRow(
                    title = t("歌曲缓存"),
                    value = snapshot?.let { format(it.musicCache) } ?: "—",
                    glyph = PinelyGlyph.MusicNote,
                    showChevron = false,
                )
                PageSwitchRow(
                    title = t("歌曲缓存"),
                    checked = settings.enableAudioCache,
                    showDivider = settings.enableAudioCache,
                    onCheckedChange = { settings.updateEnableAudioCache(it) },
                )
                if (settings.enableAudioCache) {
                    // Tag 0 = 自动, the rest are megabytes (iOS shape).
                    // The automatic row shows its real computed value:
                    // 「自动（X）」, plain 「自动」until first computed.
                    OptionRow(
                        title = t("上限"),
                        options = listOf(
                            0 to (automaticLimitMB?.let { mb ->
                                t("自动（%@）", format(mb.toLong() * 1_000_000L))
                            } ?: t("自动")),
                        ) + manualLimits.map { mb ->
                            mb to format(mb.toLong() * 1_000_000L)
                        },
                        selected = if (settings.audioCacheAutomatic) {
                            0
                        } else {
                            settings.audioCacheSizeMB
                        },
                        onSelect = { value ->
                            if (value == 0) {
                                settings.updateAudioCacheAutomatic(true)
                            } else {
                                settings.updateAudioCacheAutomatic(false)
                                settings.updateAudioCacheSizeMB(value)
                            }
                        },
                    )
                }
                PageRow(
                    title = t("清除歌曲缓存"),
                    titleColor = if ((snapshot?.musicCache ?: 0L) > 0 && !clearing) {
                        Color(0xFFFF3B30)
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    },
                    showChevron = false,
                    showDivider = false,
                    onClick = if ((snapshot?.musicCache ?: 0L) > 0 && !clearing) {
                        { clear(File(context.cacheDir, "PinelySodaDecrypted")) }
                    } else {
                        null
                    },
                )
            }
            PageCaption(t("暂存最近播放的歌曲，不含已下载音乐。"))
        }

        // 已下载 (size only here; the downloads list lives in 资料库)
        item { Spacer(Modifier.height(16.dp)) }
        item {
            PageCard {
                PageRow(
                    title = t("已下载"),
                    value = snapshot?.let { format(it.downloads) } ?: "—",
                    glyph = PinelyGlyph.DownloadCircle,
                    showChevron = false,
                    showDivider = false,
                )
            }
        }

        // 插件脚本
        item { Spacer(Modifier.height(16.dp)) }
        item {
            PageCard {
                PageRow(
                    title = t("插件脚本"),
                    value = snapshot?.let { format(it.plugins) } ?: "—",
                    glyph = PinelyGlyph.Grid,
                    showChevron = false,
                    showDivider = false,
                )
            }
        }

        // 应用数据
        item { Spacer(Modifier.height(16.dp)) }
        item {
            PageCard {
                PageRow(
                    title = t("应用数据"),
                    value = snapshot?.let { format(it.appData) } ?: "—",
                    glyph = PinelyGlyph.Layers,
                    showChevron = false,
                    showDivider = false,
                )
            }
            PageCaption(t("应用、歌词、离线封面与账号资料。"))
        }
    }
}

// ---------------------------------------------------------------------------
// 关于 Pinely (iOS AboutView)
// ---------------------------------------------------------------------------

@Composable
private fun AboutPage(
    versionName: String,
    onBack: () -> Unit,
    onOpenRunLog: () -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    PageScaffold(title = t("关于"), onBack = onBack) {
        item {
            Spacer(Modifier.height(16.dp))
            PageCard {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    PinelyIcon(
                        glyph = PinelyGlyph.MusicNote,
                        color = MaterialTheme.colorScheme.onSurface,
                        size = 38.dp,
                    )
                    Spacer(Modifier.height(8.dp))
                    Text(
                        text = "Pinely",
                        fontSize = 18.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = t("松下听歌 · 网易云音乐 / QQ音乐 / 汽水音乐第三方客户端"),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
            }
        }

        item { PageSectionHeader(t("版本")) }
        item {
            PageCard {
                PageRow(
                    title = t("版本号"),
                    value = versionName,
                    showChevron = false,
                    showDivider = false,
                )
            }
            PageCaption(t("测试版功能可能不稳定，欢迎反馈问题；正式版版本号以应用内显示为准"))
        }

        item { PageSectionHeader(t("项目")) }
        item {
            PageCard {
                PageRow(
                    title = t("项目仓库"),
                    glyph = PinelyGlyph.Swap,
                    onClick = {
                        openExternal(
                            context,
                            "https://github.com/3012723276-dot/Kite",
                            message,
                        )
                    },
                )
                PageRow(
                    title = t("开源许可证"),
                    value = "LGPL-3.0-only",
                    showChevron = false,
                    showDivider = false,
                )
            }
            PageCaption(t("Pinely 以 LGPL-3.0-only 协议开源，随附 GPL-3.0 文本；音乐数据与版权归网易云音乐、QQ音乐、汽水音乐及各音源平台所有"))
        }

        item { Spacer(Modifier.height(16.dp)) }
        item {
            PageCard {
                PageRow(
                    title = t("运行日志"),
                    glyph = PinelyGlyph.Queue,
                    showDivider = false,
                    onClick = onOpenRunLog,
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 新手引导 (iOS OnboardingView; the iCloud page is dropped on Android and
// the first page no longer claims SwiftUI — everything else verbatim)
// ---------------------------------------------------------------------------

private data class OnboardingPageData(
    val glyph: PinelyGlyph,
    val title: String,
    val message: String,
)

@Composable
fun OnboardingPage(settings: AppSettings, onFinish: () -> Unit) {
    val pages = remember {
        listOf(
            OnboardingPageData(
                glyph = PinelyGlyph.MusicNote,
                title = t("欢迎使用 Pinely"),
                message = t("松下听歌。多平台音乐客户端，网易云音乐、QQ音乐、汽水音乐的歌单与喜欢的音乐都在这里。"),
            ),
            OnboardingPageData(
                glyph = PinelyGlyph.Layers,
                title = t("资料库与离线下载"),
                message = t("在「我的」里找到喜欢的音乐、最近播放、收藏与音乐云盘；下载的歌曲可离线播放，边播边缓存。"),
            ),
            OnboardingPageData(
                glyph = PinelyGlyph.Lyrics,
                title = t("逐字歌词与播放页"),
                message = t("支持逐字卡拉OK歌词、翻译与日文读音标注；播放页可在黑胶、经典、沉浸与简洁模式间切换。"),
            ),
        )
    }
    var page by remember { mutableIntStateOf(0) }

    fun finish() {
        settings.updateHasSeenOnboarding(true)
        onFinish()
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp),
    ) {
        Row(modifier = Modifier.fillMaxWidth()) {
            Spacer(Modifier.weight(1f))
            Text(
                text = t("跳过"),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier
                    .clip(RoundedCornerShape(14.dp))
                    .clickable { finish() }
                    .padding(horizontal = 12.dp, vertical = 12.dp),
            )
        }
        Spacer(Modifier.height(24.dp))
        val current = pages[page]
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            PinelyIcon(
                glyph = current.glyph,
                color = MaterialTheme.colorScheme.onSurface,
                size = 54.dp,
            )
            Spacer(Modifier.height(20.dp))
            Text(
                text = current.title,
                fontSize = 19.sp,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurface,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(12.dp))
            Text(
                text = current.message,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(horizontal = 8.dp),
            )
        }
        Spacer(Modifier.height(24.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Spacer(Modifier.weight(1f))
            pages.indices.forEach { index ->
                Box(
                    modifier = Modifier
                        .padding(horizontal = 4.dp)
                        .size(8.dp)
                        .clip(CircleShape)
                        .background(
                            if (index == page) {
                                MaterialTheme.colorScheme.onSurface
                            } else {
                                MaterialTheme.colorScheme.surfaceVariant
                            },
                        ),
                )
            }
            Spacer(Modifier.weight(1f))
        }
        Spacer(Modifier.height(24.dp))
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(22.dp))
                .background(MaterialTheme.colorScheme.onSurface)
                .clickable {
                    if (page < pages.lastIndex) page += 1 else finish()
                }
                .padding(vertical = 14.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = if (page < pages.lastIndex) t("继续") else t("开始使用"),
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.surface,
            )
        }
        Spacer(Modifier.height(24.dp))
    }
}

// ---------------------------------------------------------------------------
// 反馈 / 赞赏后端：自建 Cloudflare Worker（仓库 backend/feedback-worker/），
// 客户端在 data/FeedbackBackend.kt。原来的 FormSubmit 中继已删除；后端
// 不可用时走 mailto 兜底（收件人同后端 MAIL_TO）。
// ---------------------------------------------------------------------------

private const val USDT_ADDRESS = "TXdSsrdn1dSqbfXipB8wwKUUtyJkyivbf3"

/** 后端提交失败时的兜底：打开邮箱 App，预填标题正文发给作者。 */
private fun openMailtoFallback(
    context: Context,
    subject: String,
    body: String,
    message: (String) -> Unit,
) {
    openExternal(context, FeedbackBackend.mailtoUrl(subject, body), message)
}

// ---------------------------------------------------------------------------
// 支持 / 赞赏 (iOS SupportAuthorView). Order per the user's screenshot:
// segmented 微信 | 支付宝 | USDT (default 微信), the 开源免费 caption, the QR
// image on a white card, 保存到相册 button, then the per-channel caption.
// The WeChat/USDT QR images are the exact iOS imagesets, copied into
// assets at build time (copySupportQr in app/build.gradle.kts); saving
// goes through MediaStore, long-press offers 保存到相册 / 分享. The Alipay tab
// shows the author's current code fetched from the feedback backend
// (GET /alipay-code, so it can change without an app update) and reports
// the user's own code back through it (POST /alipay-code/report), with a
// mailto fallback when the backend is unreachable / not deployed yet.
// ---------------------------------------------------------------------------

@Composable
private fun SupportAuthorPage(
    versionName: String,
    onBack: () -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val channels = listOf("微信", "支付宝", "USDT")
    var channel by remember { mutableIntStateOf(0) }
    var alipayCode by remember { mutableStateOf("") }
    var alipayNote by remember { mutableStateOf("") }
    var isSubmitting by remember { mutableStateOf(false) }
    var showMailtoFallback by remember { mutableStateOf(false) }
    // Long-pressed QR image awaiting 保存到相册 / 分享 choice (asset, file name).
    var qrMenuFor by remember { mutableStateOf<Pair<String, String>?>(null) }
    val deviceInfo = remember(versionName) {
        FeedbackBackend.currentDeviceInfo(versionName)
    }

    fun saveQrNow(assetName: String, fileName: String) {
        scope.launch {
            val saved = withContext(Dispatchers.IO) {
                saveSupportQrToGallery(context, assetName, fileName)
            }
            message(if (saved) t("已保存到相册") else t("保存失败，请长按图片分享后再保存"))
        }
    }

    var pendingSave by remember { mutableStateOf<Pair<String, String>?>(null) }
    val writePermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        val pending = pendingSave
        pendingSave = null
        if (granted && pending != null) {
            saveQrNow(pending.first, pending.second)
        } else if (!granted) {
            message(t("保存失败，请长按图片分享后再保存"))
        }
    }

    fun saveQr(assetName: String, fileName: String) {
        // API 26-28 gallery writes need the runtime permission declared
        // in the manifest (maxSdkVersion 28); API 29+ needs none.
        val needsPermission = Build.VERSION.SDK_INT < 29 &&
            context.checkSelfPermission(
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            ) != PackageManager.PERMISSION_GRANTED
        if (needsPermission) {
            pendingSave = assetName to fileName
            writePermissionLauncher.launch(
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            )
        } else {
            saveQrNow(assetName, fileName)
        }
    }

    // 打开页面即取作者当前口令；取不到（后端未部署/未设置/没网）显示本地兜底文案。
    var currentCode by remember { mutableStateOf<FeedbackBackend.AlipayCodeInfo?>(null) }
    var currentCodeFailed by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        FeedbackBackend.fetchAlipayCode(context)
            .onSuccess { currentCode = it }
            .onFailure { currentCodeFailed = true }
    }

    PageScaffold(title = t("支持 / 赞赏"), onBack = onBack) {
        item { PageSectionHeader(t("支持 / 赞赏")) }
        item {
            PageCard {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(12.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(MaterialTheme.colorScheme.surfaceVariant),
                ) {
                    channels.forEachIndexed { index, title ->
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .padding(3.dp)
                                .clip(RoundedCornerShape(9.dp))
                                .background(
                                    if (index == channel) {
                                        MaterialTheme.colorScheme.surface
                                    } else {
                                        Color.Transparent
                                    },
                                )
                                .clickable { channel = index }
                                .padding(vertical = 8.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = t(title),
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                        }
                    }
                }
            }
            PageCaption(t("Pinely 开源免费。如果它对你有帮助，欢迎自愿赞赏，支持后续开发。"))
        }

        when (channel) {
            0 -> item {
                Spacer(Modifier.height(16.dp))
                SupportQrCard(
                    assetName = "support-wechat.jpg",
                    caption = t("微信扫一扫赞赏，长按图片可保存到相册"),
                    onSave = { saveQr("support-wechat.jpg", "pinely-support-wechat.jpg") },
                    onLongPress = {
                        qrMenuFor = "support-wechat.jpg" to "pinely-support-wechat.jpg"
                    },
                )
            }
            2 -> {
                item {
                    Spacer(Modifier.height(16.dp))
                    SupportQrCard(
                        assetName = "support-usdt-tron.jpg",
                        caption = t("USDT (TRON) 扫一扫，长按图片可保存到相册"),
                        onSave = {
                            saveQr("support-usdt-tron.jpg", "pinely-support-usdt.jpg")
                        },
                        onLongPress = {
                            qrMenuFor =
                                "support-usdt-tron.jpg" to "pinely-support-usdt.jpg"
                        },
                    )
                }
                item { PageSectionHeader(t("收款地址")) }
                item {
                    PageCard {
                        Text(
                            text = USDT_ADDRESS,
                            fontSize = 12.5.sp,
                            fontFamily = FontFamily.Monospace,
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.padding(
                                start = 20.dp, end = 20.dp, top = 16.dp, bottom = 8.dp,
                            ),
                        )
                        PageRow(
                            title = t("复制地址"),
                            showChevron = false,
                            showDivider = false,
                            onClick = {
                                copyToClipboard(context, USDT_ADDRESS)
                                message(t("地址已复制"))
                            },
                        )
                    }
                    PageCaption(t("仅支持接收 TRON 资产"))
                }
            }
            else -> item {
                Spacer(Modifier.height(16.dp))
                // 作者当前口令（后端下发）；取不到时本地兜底文案说明情况，
                // 不编造口令。
                PageCard {
                    val fetched = currentCode
                    when {
                        fetched != null -> Column(
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                        ) {
                            Text(
                                text = t("作者当前口令"),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                            Spacer(Modifier.height(6.dp))
                            Text(
                                text = fetched.code,
                                fontSize = 15.sp,
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                            if (fetched.note.isNotBlank()) {
                                Spacer(Modifier.height(6.dp))
                                Text(
                                    text = fetched.note,
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                        currentCodeFailed -> Text(
                            text = t("暂时取不到作者的当前口令，请稍后再试。"),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                        )
                        else -> Text(
                            text = t("正在获取作者当前口令…"),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                        )
                    }
                    if (currentCode != null) {
                        PageRow(
                            title = t("复制当前口令"),
                            showChevron = false,
                            showDivider = false,
                            onClick = {
                                copyToClipboard(context, currentCode!!.code)
                                message(t("口令已复制"))
                            },
                        )
                    }
                }
                Spacer(Modifier.height(16.dp))
                PageCard {
                    Column(
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                    ) {
                        OutlinedTextField(
                            value = alipayCode,
                            onValueChange = { alipayCode = it },
                            placeholder = { Text(t("输入支付宝红包口令")) },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Spacer(Modifier.height(12.dp))
                        OutlinedTextField(
                            value = alipayNote,
                            onValueChange = { alipayNote = it },
                            placeholder = { Text(t("备注（可选）")) },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Spacer(Modifier.height(16.dp))
                        val canSubmit = !isSubmitting && alipayCode.isNotBlank()
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(
                                    if (canSubmit) {
                                        MaterialTheme.colorScheme.onSurface
                                    } else {
                                        MaterialTheme.colorScheme.surfaceVariant
                                    },
                                )
                                .clickable(enabled = canSubmit) {
                                    isSubmitting = true
                                    val code = alipayCode.trim()
                                    val note = alipayNote.trim()
                                    scope.launch {
                                        val result = FeedbackBackend.reportAlipayCode(
                                            context = context,
                                            code = code,
                                            note = note,
                                            version = versionName,
                                            device = deviceInfo.deviceLabel,
                                            deviceInfo = deviceInfo,
                                        )
                                        isSubmitting = false
                                        result.onSuccess {
                                            message(t("已提交，感谢支持！"))
                                            alipayCode = ""
                                            alipayNote = ""
                                            showMailtoFallback = false
                                        }.onFailure { error ->
                                            showMailtoFallback = true
                                            message(
                                                userFacingMessage(
                                                    error,
                                                    t("提交失败，请稍后再试"),
                                                ),
                                            )
                                        }
                                    }
                                }
                                .padding(vertical = 14.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = t("提交支付宝口令"),
                                color = if (canSubmit) {
                                    MaterialTheme.colorScheme.surface
                                } else {
                                    MaterialTheme.colorScheme.onSurfaceVariant
                                },
                            )
                        }
                    }
                }
                PageCaption(t("口令会通过免费后端转发到作者邮箱，作者收到后自行领取。"))
                    }
        }
    }

    qrMenuFor?.let { (assetName, fileName) ->
        AlertDialog(
            onDismissRequest = { qrMenuFor = null },
            title = { Text(t("赞赏码")) },
            text = { Text(t("保存到相册后，可在微信 / 钱包里选相册图片扫码。")) },
            confirmButton = {
                TextButton(
                    onClick = {
                        qrMenuFor = null
                        saveQr(assetName, fileName)
                    },
                ) { Text(t("保存到相册")) }
            },
            dismissButton = {
                Row {
                    TextButton(
                        onClick = {
                            qrMenuFor = null
                            shareSupportQr(context, assetName, fileName, message)
                        },
                    ) { Text(t("分享")) }
                    TextButton(onClick = { qrMenuFor = null }) { Text(t("取消")) }
                }
            },
        )
    }
}

/**
 * QR image on a white card + 保存到相册 button + per-channel caption
 * (iOS qrSection). The bitmap is decoded from the build-time-copied
 * asset; if the asset is missing the card says so instead of faking a QR.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SupportQrCard(
    assetName: String,
    caption: String,
    onSave: () -> Unit,
    onLongPress: () -> Unit,
) {
    val context = LocalContext.current
    val bitmap = remember(assetName) {
        runCatching {
            context.assets.open(assetName).use { BitmapFactory.decodeStream(it) }
        }.getOrNull()
    }
    PageCard {
        if (bitmap != null) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Image(
                    bitmap = bitmap.asImageBitmap(),
                    contentDescription = t("赞赏二维码"),
                    contentScale = ContentScale.Fit,
                    modifier = Modifier
                        .width(300.dp)
                        .aspectRatio(
                            bitmap.width.toFloat() / bitmap.height.toFloat(),
                        )
                        .clip(RoundedCornerShape(10.dp))
                        .combinedClickable(
                            onClick = {},
                            onLongClick = onLongPress,
                        ),
                )
            }
            PageDivider()
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { onSave() }
                    .padding(vertical = 15.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = t("保存到相册"),
                    fontSize = 15.5.sp,
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }
        } else {
            Text(
                text = t("赞赏码图片加载失败，可通过支付宝口令或复制下方地址支持。"),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
            )
        }
    }
    PageCaption(caption)
}

/** Save a bundled QR asset into Pictures/Pinely via MediaStore. */
private fun saveSupportQrToGallery(
    context: Context,
    assetName: String,
    fileName: String,
): Boolean = runCatching {
    val bytes = context.assets.open(assetName).use { it.readBytes() }
    val resolver = context.contentResolver
    val values = ContentValues().apply {
        put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
        put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            put(
                MediaStore.Images.Media.RELATIVE_PATH,
                Environment.DIRECTORY_PICTURES + "/Pinely",
            )
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
    }
    val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
        ?: return@runCatching false
    val written = runCatching {
        resolver.openOutputStream(uri)?.use { it.write(bytes) } != null
    }.getOrDefault(false)
    if (!written) {
        resolver.delete(uri, null, null)
        return@runCatching false
    }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        values.clear()
        values.put(MediaStore.Images.Media.IS_PENDING, 0)
        resolver.update(uri, values, null, null)
    }
    true
}.getOrDefault(false)

/** Share a bundled QR asset through the system chooser (FileProvider). */
private fun shareSupportQr(
    context: Context,
    assetName: String,
    fileName: String,
    message: (String) -> Unit,
) {
    val shared = runCatching {
        val dir = File(context.cacheDir, "support").apply { mkdirs() }
        val file = File(dir, fileName)
        context.assets.open(assetName).use { input ->
            file.outputStream().use { input.copyTo(it) }
        }
        val uri = FileProvider.getUriForFile(
            context,
            context.packageName + ".fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "image/jpeg"
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(Intent.createChooser(intent, t("分享赞赏码")))
    }.isSuccess
    if (!shared) message(t("分享失败，请先保存到相册再发送"))
}

// ---------------------------------------------------------------------------
// 反馈 Bug (iOS BugReportView). The iOS footer about .ips analysis logs is
// dropped rather than rewritten. 设备信息（厂商+型号、安卓版本+SDK、App
// 版本）自动识别、只读展示、提交时自动带上，用户不用手填。提交先走自建
// 后端（POST /feedback），失败保留表单并给出 mailto 兜底。
// ---------------------------------------------------------------------------

@Composable
private fun BugReportPage(
    versionName: String,
    onBack: () -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var title by remember { mutableStateOf("") }
    var contact by remember { mutableStateOf("") }
    var detail by remember { mutableStateOf("") }
    var logText by remember { mutableStateOf("") }
    var attachRunLog by remember { mutableStateOf(true) }
    var attachments by remember {
        mutableStateOf<List<FeedbackBackend.Attachment>>(emptyList())
    }
    var isSubmitting by remember { mutableStateOf(false) }
    var showMailtoFallback by remember { mutableStateOf(false) }
    val deviceInfo = remember(versionName) {
        FeedbackBackend.currentDeviceInfo(versionName)
    }
    // Live count for the 附带运行日志 row, so the user can see the log
    // that will ride along is the current full ring, not a stale copy.
    val logEntries by RunLog.entriesFlow.collectAsState()

    /**
     * The log attached to a submission, built at click time from the
     * live ring (never a copy captured when the page opened): header
     * with counts, any manually pasted log, then the full export.
     * [tailOnly] caps it for mailto, whose URI cannot carry 500
     * entries; the 分享完整日志文件 fallback always sends everything.
     */
    fun buildAttachedLog(tailOnly: Boolean): String {
        val entries = RunLog.entries()
        val warnCount = entries.count { it.level == RunLog.Level.WARN }
        val errorCount = entries.count { it.level == RunLog.Level.ERROR }
        val shown = if (tailOnly) entries.takeLast(200) else entries
        val header = "Pinely 运行日志（共 ${entries.size} 条，警告 $warnCount / " +
            "错误 $errorCount" +
            (if (shown.size < entries.size) {
                "，此处附最近 ${shown.size} 条，完整日志见分享的日志文件"
            } else {
                ""
            }) + "）"
        return listOf(
            header,
            logText.trim().takeIf { it.isNotEmpty() }
                ?.let { "手动粘贴的日志：\n$it" } ?: "",
            shown.joinToString("\n") { it.exportLine() },
        ).filter { it.isNotBlank() }.joinToString("\n\n")
    }

    fun loadUris(uris: List<Uri>) {
        if (uris.isEmpty()) return
        scope.launch {
            val loaded = withContext(Dispatchers.IO) {
                uris.mapNotNull { uri ->
                    runCatching {
                        val name = context.contentResolver
                            .query(uri, null, null, null, null)?.use { cursor ->
                                val index = cursor.getColumnIndex(
                                    OpenableColumns.DISPLAY_NAME,
                                )
                                if (index >= 0 && cursor.moveToFirst()) {
                                    cursor.getString(index)
                                } else {
                                    null
                                }
                            } ?: uri.lastPathSegment ?: "attachment"
                        val mime = context.contentResolver.getType(uri)
                            ?: "application/octet-stream"
                        val data = context.contentResolver.openInputStream(uri)
                            ?.use { it.readBytes() } ?: return@runCatching null
                        FeedbackBackend.Attachment(name, mime, data)
                    }.getOrNull()
                }
            }
            attachments = (attachments + loaded).take(6)
        }
    }

    val mediaLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.GetMultipleContents(),
    ) { uris -> loadUris(uris) }
    val fileLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.GetMultipleContents(),
    ) { uris -> loadUris(uris) }

    val canSubmit = title.isNotBlank() && detail.isNotBlank() && !isSubmitting

    PageScaffold(title = t("反馈 Bug"), onBack = onBack) {
        item { PageSectionHeader(t("自动识别的设备信息")) }
        item {
            PageCard {
                PageRow(
                    title = t("手机型号"),
                    value = deviceInfo.deviceLabel,
                    showChevron = false,
                )
                PageRow(
                    title = t("安卓版本"),
                    value = deviceInfo.systemLabel,
                    showChevron = false,
                )
                PageRow(
                    title = t("Pinely 版本"),
                    value = versionName,
                    showChevron = false,
                    showDivider = false,
                )
            }
            PageCaption(
                t(
                    "提交时将自动附带手机型号、系统版本与 Pinely 版本号" +
                        "（绝不包含密码、令牌或聊天隐私），用于快速定位修复。",
                ),
            )
        }
        item { PageSectionHeader(t("标题（必填）")) }
        item {
            PageCard {
                OutlinedTextField(
                    value = title,
                    onValueChange = { title = it },
                    placeholder = { Text(t("一句话说清问题，如：播放页闪退")) },
                    singleLine = true,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 11.dp),
                )
            }
        }
        item { PageSectionHeader(t("联系方式（选填）")) }
        item {
            PageCard {
                OutlinedTextField(
                    value = contact,
                    onValueChange = { contact = it },
                    placeholder = { Text(t("QQ / 微信 / TG，方便联系复现")) },
                    singleLine = true,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 11.dp),
                )
            }
        }
        item { PageSectionHeader(t("Bug 详细描述（必填）")) }
        item {
            PageCard {
                OutlinedTextField(
                    value = detail,
                    onValueChange = { detail = it },
                    placeholder = {
                        Text(t("请描述具体异常现象与操作步骤（例如：在哪个页面、开启了什么功能后出现）"))
                    },
                    minLines = 5,
                    maxLines = 10,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 11.dp),
                )
            }
        }
        item { PageSectionHeader(t("日志（选填）")) }
        item {
            PageCard {
                OutlinedTextField(
                    value = logText,
                    onValueChange = { logText = it },
                    placeholder = { Text(t("可粘贴运行日志（设置 → 关于 → 运行日志）")) },
                    minLines = 3,
                    maxLines = 8,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 11.dp),
                )
            }
        }
        item { PageSectionHeader(t("上传截图 / 录屏 / 文件（选填，最多 6 个，单个不超过 2MB）")) }
        item {
            PageCard {
                PageRow(
                    title = t("添加图片 / 视频"),
                    glyph = PinelyGlyph.Grid,
                    showChevron = false,
                    onClick = { mediaLauncher.launch("image/*") },
                )
                PageRow(
                    title = t("添加文件 / 调试包"),
                    glyph = PinelyGlyph.Plus,
                    showChevron = false,
                    showDivider = attachments.isNotEmpty(),
                    onClick = { fileLauncher.launch("*/*") },
                )
                attachments.forEachIndexed { index, file ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = file.filename,
                            maxLines = 1,
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier.weight(1f),
                        )
                        Spacer(Modifier.width(12.dp))
                        PinelyIcon(
                            glyph = PinelyGlyph.Trash,
                            color = Color(0xFFFF3B30),
                            size = 18.dp,
                            modifier = Modifier.clickable {
                                attachments = attachments.filterIndexed { i, _ ->
                                    i != index
                                }
                            },
                        )
                    }
                    if (index < attachments.lastIndex) PageDivider()
                }
            }
        }
        item {
            Spacer(Modifier.height(20.dp))
            PageCard {
                PageSwitchRow(
                    // Live count in the title: what will be attached
                    // is the current full ring at submit time.
                    title = t("附带运行日志") +
                        "（${logEntries.size} 条，警告 " +
                        "${logEntries.count { it.level == RunLog.Level.WARN }} / 错误 " +
                        "${logEntries.count { it.level == RunLog.Level.ERROR }}）",
                    checked = attachRunLog,
                    showDivider = false,
                    onCheckedChange = { attachRunLog = it },
                )
            }
        }
        item {
            Spacer(Modifier.height(20.dp))
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(
                        if (canSubmit) {
                            MaterialTheme.colorScheme.onSurface
                        } else {
                            MaterialTheme.colorScheme.surfaceVariant
                        },
                    )
                    .clickable(enabled = canSubmit) {
                        isSubmitting = true
                        val submittedTitle = title.trim()
                        val submittedDetail = detail.trim()
                        val submittedContact = contact.trim()
                        // Built at click time: the latest full ring,
                        // including whatever just failed.
                        val submittedLog = if (attachRunLog) {
                            buildAttachedLog(tailOnly = false)
                        } else {
                            logText.trim()
                        }
                        val files = attachments
                        scope.launch {
                            val result = FeedbackBackend.submitFeedback(
                                context = context,
                                title = submittedTitle,
                                content = submittedDetail,
                                version = versionName,
                                device = deviceInfo.deviceLabel,
                                deviceInfo = deviceInfo,
                                contact = submittedContact,
                                log = submittedLog,
                                attachments = files,
                            )
                            isSubmitting = false
                            result.onSuccess {
                                message(t("反馈已提交，感谢！"))
                                title = ""
                                detail = ""
                                attachments = emptyList()
                                contact = ""
                                logText = ""
                                showMailtoFallback = false
                            }.onFailure { error ->
                                // 表单内容保留，用户可改走邮件兜底，不用重填。
                                showMailtoFallback = true
                                message(
                                    if ((error as? FeedbackBackend.FeedbackException)
                                            ?.code == "backend_not_deployed"
                                    ) {
                                        t("反馈服务还没开通，请用下面的邮箱或分享日志文件发送")
                                    } else {
                                        userFacingMessage(
                                            error,
                                            t("提交失败，请稍后再试"),
                                        )
                                    },
                                )
                            }
                        }
                    }
                    .padding(vertical = 15.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = t("提交反馈"),
                    fontSize = 15.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (canSubmit) {
                        MaterialTheme.colorScheme.surface
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    },
                )
            }
        }
        // Backend unreachable / not deployed: this fallback used to be
        // a state flag nothing rendered, so a failed submit was a dead
        // end and the log could not be sent at all. Mail carries the
        // form plus the recent log tail; the file share carries the
        // complete latest log. Both re-export at click time, so the
        // submit-failure entry itself is included.
        if (showMailtoFallback) {
            item {
                Spacer(Modifier.height(20.dp))
                PageSectionHeader(t("提交没发出去，换个方式发"))
                PageCard {
                    PageRow(
                        title = t("用邮箱发送反馈（附带最近日志）"),
                        showChevron = false,
                        onClick = {
                            val body = buildString {
                                appendLine(detail.trim())
                                appendLine()
                                appendLine("手机型号：${deviceInfo.deviceLabel}")
                                appendLine("安卓版本：${deviceInfo.systemLabel}")
                                appendLine("Pinely 版本：$versionName")
                                if (contact.isNotBlank()) {
                                    appendLine("联系方式：${contact.trim()}")
                                }
                                if (attachments.isNotEmpty()) {
                                    appendLine(
                                        "（另有 ${attachments.size} 个附件，" +
                                            "邮件兜底带不了，请另行发送）",
                                    )
                                }
                                if (attachRunLog) {
                                    appendLine()
                                    append(buildAttachedLog(tailOnly = true))
                                }
                            }
                            RunLog.info("feedback", "反馈改走邮件兜底发送")
                            openMailtoFallback(
                                context,
                                "[Pinely反馈] ${title.trim()}",
                                body,
                                message,
                            )
                        },
                    )
                    PageRow(
                        title = t("分享完整日志文件"),
                        showChevron = false,
                        onClick = {
                            scope.launch {
                                val uri = withContext(Dispatchers.IO) {
                                    runCatching {
                                        val file = File(
                                            context.cacheDir,
                                            "pinely-log-" +
                                                "${System.currentTimeMillis()}.log",
                                        )
                                        file.writeText(
                                            buildAttachedLog(tailOnly = false),
                                            Charsets.UTF_8,
                                        )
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
                                RunLog.info("feedback", "反馈改走分享完整日志文件")
                                val intent = Intent(Intent.ACTION_SEND).apply {
                                    type = "text/plain"
                                    putExtra(Intent.EXTRA_SUBJECT, "Pinely-运行日志")
                                    putExtra(Intent.EXTRA_STREAM, uri)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                runCatching {
                                    context.startActivity(
                                        Intent.createChooser(intent, t("分享日志")),
                                    )
                                }.onFailure { message(t("无法分享日志")) }
                            }
                        },
                    )
                    PageRow(
                        title = t("复制完整日志"),
                        showChevron = false,
                        showDivider = false,
                        onClick = {
                            val clipboard = context.getSystemService(
                                Context.CLIPBOARD_SERVICE,
                            ) as? ClipboardManager
                            clipboard?.setPrimaryClip(
                                ClipData.newPlainText(
                                    "Pinely",
                                    buildAttachedLog(tailOnly = false),
                                ),
                            )
                            message(t("日志已复制"))
                        },
                    )
                }
            }
        }
    }
}
