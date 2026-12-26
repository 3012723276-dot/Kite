package dev.yuxinqiao.kumone.ui.pages

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.yuxinqiao.kumone.data.AppSettings
import dev.yuxinqiao.kumone.data.LyricLine
import dev.yuxinqiao.kumone.data.LyricsAnnotation
import dev.yuxinqiao.kumone.data.LyricsReading
import dev.yuxinqiao.kumone.data.userFacingMessage
import dev.yuxinqiao.kumone.ui.t
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.NowPlayingMode
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.Track
import dev.yuxinqiao.kumone.data.netease.NeteaseTrackJson
import dev.yuxinqiao.kumone.data.netease.NeteaseWebClient
import dev.yuxinqiao.kumone.data.qq.QQPlatformClientImpl
import dev.yuxinqiao.kumone.data.qq.QQSearchCategory
import dev.yuxinqiao.kumone.data.soda.SodaPlatformClientImpl
import dev.yuxinqiao.kumone.data.soda.SodaTrackMeta
import dev.yuxinqiao.kumone.playback.PlayerEngine
import dev.yuxinqiao.kumone.ui.PinelyColors
import dev.yuxinqiao.kumone.ui.PinelyGlyph
import dev.yuxinqiao.kumone.ui.PinelyIcon
import dev.yuxinqiao.kumone.ui.RemoteCover
import dev.yuxinqiao.kumone.ui.normalizeCoverUrl
import dev.yuxinqiao.kumone.ui.formatDuration
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 全屏播放页四形态，照 iOS NowPlayingView.swift compact 布局复刻：
 *
 * - 沉浸模式 (IMMERSIVE，默认): 顶部拖拽条 + 左对齐歌名/歌手 + 右上爱心/三点，
 *   大封面（白边圆角大阴影）+ 封面下两行迷你歌词；点封面/迷你歌词切全屏歌词
 *   （小封面头部 + 左对齐大字滚动歌词 + 逐字卡拉OK），点歌词区任意处回封面态。
 *   与 iOS 一致：沉浸模式打开播放页时先是全屏歌词态（onAppear 置
 *   showLyricsOnMobile = mode == .immersive），点任意处回封面态。
 * - 黑胶模式 (VINYL): 同沉浸头部/控制，中间换旋转唱片 (VinylDisc) + 两行迷你
 *   歌词，点唱片/歌词进全屏歌词，点歌词区回唱片。
 * - 经典模式 (CLASSIC): 无拖拽条，左上收起圆钮 + 右上歌词切换圆钮；居中大封面
 *   + 居中歌名/歌手 + 迷你歌词，点迷你歌词/右上钮切整列大字歌词（点行 seek）；
 *   控制行是小圆钮（收藏/队列/上一首/白圆播放/下一首/更多）。
 * - 简洁模式 (MINIMAL): 超大封面无迷你歌词，封面下歌名行（左对齐 + 爱心/三点），
 *   点封面切歌词（顶部居中歌名 + 小字号歌词列 + 底部爱心/三点行），队列是
 *   底部半屏浮层，点浮层外关闭；传输行左队列右漫游。
 *
 * 背景：封面取色渐变（手工采样，见 [extractCoverColors]，算法照 iOS
 * ArtworkPalette）；流光开关开时两团取色光晕缓慢漂移，关时静止纯深灰渐变
 * （任务口径；iOS 本体关流光仍保留取色渐变、只是没光晕）。
 *
 * 模式读 [AppSettings.nowPlayingMode]（Compose state），设置/更多菜单里切换
 * 立即重组生效，并按 iOS onChange 语义重置歌词/队列态。签名里没有
 * shuffle/repeat/音量值/评论开闭状态：经典/简洁的对应槽位改放队列/漫游等
 * 真实回调，不造假状态；评论/音量按钮的激活蓝是本页本地态（点开置蓝，
 * 切歌重置），协调者若有真实开闭状态需扩签名。
 *
 * 横屏（宽 > 高）：照 iOS NowPlayingView.regularLayout 双栏——左列
 * 封面/唱片 + 居中歌名/歌手 + 进度条 + 控制行，右列大字歌词常显
 * （点行 seek，不再有封面/歌词切换态），左上收起圆钮、右上更多圆钮
 * （iOS RegularNowPlayingMenu，评论/音源/音质/模式都在里面）；无歌词
 * 且不在加载时右列不出现、左列居中（iOS band 560）。四模式的横屏
 * 差异只保留 iOS 本体就有的与安卓已有的：黑胶左列是唱片（点唱片
 * 播放/暂停，照 iOS regular）、沉浸封面带白边、经典/简洁无白边暂停
 * 缩小；控制行沉浸/黑胶大传输 + 四圆钮（评论/漫游/音量/队列，挪到
 * 右列歌词下方，横屏高度放不下左列两行控制）、经典小圆钮行（更多
 * 槽位换音量，更多已在右上）、简洁五槽传输 + 歌名行爱心。队列打开
 * 时右列换队列（照 iOS 评论占右列）。底栏（胶囊 + 迷你条）在播放页
 * 打开时由 PinelyApp 整排不组合，横竖屏一致。
 *
 * 点击封面打开专辑（[AppSettings.openAlbumOnArtworkClick]）：开时四种
 * 模式点封面/唱片都进专辑页（[onOpenAlbum] 给了走外部导航，没给走页内
 * 专辑浮层，无专辑信息时人话提示），关时恢复各模式原封面行为（沉浸/黑胶/
 * 简洁切歌词、经典无动作）。音源匹配中状态读 [PlayerEngine]（切源/灰歌
 * 试音源），顶部胶囊 + 播放键转圈；本页歌词同步喂给引擎做锁屏歌词。
 */
@Composable
fun ImmersivePlayerScreen(
    track: Track,
    lyrics: List<LyricLine>,
    isPlaying: Boolean,
    positionMs: Long,
    durationMs: Long,
    isFavorite: Boolean,
    settings: AppSettings,
    queueContent: @Composable () -> Unit,
    onClose: () -> Unit,
    onTogglePlay: () -> Unit,
    onPrevious: () -> Unit,
    onNext: () -> Unit,
    onSeek: (Long) -> Unit,
    onToggleFavorite: () -> Unit,
    onMore: () -> Unit,
    onOpenComments: () -> Unit,
    onOpenRoam: () -> Unit,
    onVolume: () -> Unit,
    onOpenAlbum: ((Track) -> Unit)? = null,
    message: ((String) -> Unit)? = null,
    isResolving: Boolean? = null,
    resolvingSourceName: String? = null,
    lyricsLoading: Boolean = false,
) {
    val mode = settings.nowPlayingMode
    // iOS: onAppear / mode 变化时 showLyrics = (mode == .immersive)，队列关闭；
    // 切歌时简洁/黑胶回封面态，沉浸/经典保持当前歌词态。
    var showLyrics by remember { mutableStateOf(mode == NowPlayingMode.IMMERSIVE) }
    var showQueue by remember { mutableStateOf(false) }
    var commentsActive by remember(track.key) { mutableStateOf(false) }
    var volumeActive by remember(track.key) { mutableStateOf(false) }
    // 专辑浮层 (cover click) + transient prompt when there is no album.
    var showAlbum by remember { mutableStateOf(false) }
    var albumTrack by remember { mutableStateOf<Track?>(null) }
    var albumData by remember { mutableStateOf<AlbumPageData?>(null) }
    var albumLoading by remember { mutableStateOf(false) }
    var albumError by remember { mutableStateOf<String?>(null) }
    var prompt by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val engine = PlayerEngine.activeInstance
    val resolving = isResolving ?: engine?.isResolving ?: false
    val matchingSourceName = resolvingSourceName ?: engine?.resolvingSourceName

    // 锁屏歌词: hand the engine the same lyrics this page shows.
    LaunchedEffect(track.key, lyrics) {
        engine?.updateLyrics(track.key, lyrics)
    }
    LaunchedEffect(prompt) {
        if (prompt != null) {
            delay(3_000L)
            prompt = null
        }
    }
    LaunchedEffect(showAlbum, albumTrack?.key) {
        val target = albumTrack
        if (!showAlbum || target == null || albumData != null) {
            return@LaunchedEffect
        }
        albumLoading = true
        albumError = null
        try {
            albumData = loadAlbumPage(context, target)
        } catch (error: kotlinx.coroutines.CancellationException) {
            albumLoading = false
            throw error
        } catch (error: Exception) {
            albumError = userFacingMessage(error, t("专辑暂时打不开，请稍后再试"))
        }
        albumLoading = false
    }

    fun showPrompt(text: String) {
        if (message != null) message(text) else prompt = text
    }

    fun openAlbum() {
        if (track.album.isBlank()) {
            showPrompt(t("这首歌没有专辑信息"))
            return
        }
        if (onOpenAlbum != null) {
            onOpenAlbum(track)
            return
        }
        if (albumTrack?.key != track.key) {
            albumTrack = track
            albumData = null
            albumError = null
        }
        showAlbum = true
    }

    // Cover click: 设置 → 点击封面打开专辑 on = album page in all four
    // modes; off = each mode's previous cover behaviour.
    val artworkClick: () -> Unit = {
        if (settings.openAlbumOnArtworkClick) {
            openAlbum()
        } else {
            when (mode) {
                NowPlayingMode.IMMERSIVE, NowPlayingMode.VINYL -> {
                    showQueue = false
                    showLyrics = true
                }
                NowPlayingMode.CLASSIC -> Unit
                NowPlayingMode.MINIMAL -> {
                    if (showLyrics || lyrics.isNotEmpty()) {
                        showLyrics = !showLyrics
                    }
                }
            }
        }
    }
    LaunchedEffect(mode) {
        showLyrics = mode == NowPlayingMode.IMMERSIVE
        showQueue = false
    }
    LaunchedEffect(track.key) {
        if (mode == NowPlayingMode.MINIMAL || mode == NowPlayingMode.VINYL) {
            showLyrics = false
        }
    }

    val activeIndex = remember(lyrics, positionMs) {
        lyrics.indexOfLast { it.timeMs <= positionMs }
    }
    val effectiveDuration = if (durationMs > 0) durationMs else track.durationMs

    val colors = rememberCoverColors(track.coverUrl)
    val primary by animateColorAsState(colors.first, tween(800), label = "playerPrimary")
    val secondary by animateColorAsState(colors.second, tween(800), label = "playerSecondary")

    val callbacks = PlayerCallbacks(
        onClose = onClose,
        onTogglePlay = onTogglePlay,
        onPrevious = onPrevious,
        onNext = onNext,
        onSeek = onSeek,
        onToggleFavorite = onToggleFavorite,
        onMore = onMore,
        onOpenComments = {
            commentsActive = true
            onOpenComments()
        },
        onOpenRoam = onOpenRoam,
        onVolume = {
            volumeActive = !volumeActive
            onVolume()
        },
        onArtworkClick = artworkClick,
    )
    val state = PlayerUiState(
        track = track,
        lyrics = lyrics,
        activeIndex = activeIndex,
        isPlaying = isPlaying,
        positionMs = positionMs,
        durationMs = effectiveDuration,
        isFavorite = isFavorite,
        settings = settings,
        showLyrics = showLyrics,
        showQueue = showQueue,
        commentsActive = commentsActive,
        volumeActive = volumeActive,
        isResolving = resolving,
        lyricsLoading = lyricsLoading,
    )

    BoxWithConstraints(modifier = Modifier.fillMaxSize()) {
        PlayerBackdrop(
            primary = primary,
            secondary = secondary,
            fluid = settings.fluidNowPlayingBackground,
        )

        // 横屏双栏 (iOS regularLayout, width >= 720pt; 安卓以宽 > 高判
        // 横屏，折叠屏/平板竖屏不误入)。歌词常显右列，showLyrics 竖屏
        // 态横屏不参与、回竖屏仍在。
        val isLandscape = maxWidth > maxHeight
        if (isLandscape) {
            LandscapeLayout(
                state = state,
                callbacks = callbacks,
                queueContent = queueContent,
                maxWidthDp = maxWidth,
                maxHeightDp = maxHeight,
                onToggleQueue = { showQueue = !showQueue },
            )
        } else when (mode) {
            NowPlayingMode.IMMERSIVE -> ImmersiveLayout(
                state = state,
                callbacks = callbacks,
                queueContent = queueContent,
                maxWidthDp = maxWidth,
                maxHeightDp = maxHeight,
                onShowLyrics = {
                    showQueue = false
                    showLyrics = true
                },
                onShowCover = {
                    showLyrics = false
                    showQueue = false
                },
                onToggleQueue = { showQueue = !showQueue },
            )
            NowPlayingMode.VINYL -> VinylLayout(
                state = state,
                callbacks = callbacks,
                queueContent = queueContent,
                maxWidthDp = maxWidth,
                maxHeightDp = maxHeight,
                onShowLyrics = {
                    showQueue = false
                    showLyrics = true
                },
                onShowCover = {
                    showLyrics = false
                    showQueue = false
                },
                onToggleQueue = { showQueue = !showQueue },
            )
            NowPlayingMode.CLASSIC -> ClassicLayout(
                state = state,
                callbacks = callbacks,
                queueContent = queueContent,
                maxWidthDp = maxWidth,
                maxHeightDp = maxHeight,
                onToggleLyrics = {
                    showQueue = false
                    showLyrics = !showLyrics
                },
                onToggleQueue = { showQueue = !showQueue },
            )
            NowPlayingMode.MINIMAL -> MinimalLayout(
                state = state,
                callbacks = callbacks,
                queueContent = queueContent,
                maxWidthDp = maxWidth,
                maxHeightDp = maxHeight,
                onToggleLyrics = {
                    if (showLyrics || lyrics.isNotEmpty()) showLyrics = !showLyrics
                },
                onToggleQueue = { showQueue = !showQueue },
                onCloseQueue = { showQueue = false },
            )
        }

        // 拖拽条：经典模式没有（iOS isInteractive = mode != .classic），
        // 其余三模式顶部居中 44x5 白 38%，点按或下拉关闭。横屏没有
        // 拖拽条，照 iOS regular 用左上收起圆钮（LandscapeLayout 内）。
        if (!isLandscape && mode != NowPlayingMode.CLASSIC) {
            DragIndicator(
                onClose = onClose,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .statusBarsPadding(),
            )
        }

        // 音源匹配中：切源 / 灰歌试音源时顶部胶囊（SourceSwitchBanner
        // 在切换成功后由调用方显示「已切换到X音源」）。
        SourceMatchingBanner(
            matching = resolving,
            sourceName = matchingSourceName,
            modifier = Modifier
                .align(Alignment.TopCenter)
                .statusBarsPadding()
                .padding(top = 52.dp),
        )

        // 无专辑信息等提示（调用方没给 message 时页内显示）。
        if (prompt != null) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .statusBarsPadding()
                    .padding(top = 52.dp)
                    .clip(RoundedCornerShape(50))
                    .background(Color.White.copy(alpha = 0.92f))
                    .padding(horizontal = 16.dp, vertical = 9.dp)
                    .semantics { contentDescription = prompt ?: "" },
            ) {
                Text(
                    text = prompt ?: "",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.Black.copy(alpha = 0.85f),
                    maxLines = 1,
                )
            }
        }

        // 专辑页浮层（点击封面打开专辑）。
        if (showAlbum) {
            AlbumOverlay(
                albumTrack = albumTrack ?: track,
                data = albumData,
                loading = albumLoading,
                error = albumError,
                currentKey = track.key,
                onClose = { showAlbum = false },
                onPlayTrack = { tracks, index ->
                    val active = PlayerEngine.activeInstance
                    if (active == null) {
                        showPrompt(t("播放服务连接中，请稍后再试"))
                    } else {
                        scope.launch { active.playQueue(tracks, index) }
                    }
                },
            )
        }
    }
}

private class PlayerCallbacks(
    val onClose: () -> Unit,
    val onTogglePlay: () -> Unit,
    val onPrevious: () -> Unit,
    val onNext: () -> Unit,
    val onSeek: (Long) -> Unit,
    val onToggleFavorite: () -> Unit,
    val onMore: () -> Unit,
    val onOpenComments: () -> Unit,
    val onOpenRoam: () -> Unit,
    val onVolume: () -> Unit,
    val onArtworkClick: () -> Unit,
)

private class PlayerUiState(
    val track: Track,
    val lyrics: List<LyricLine>,
    val activeIndex: Int,
    val isPlaying: Boolean,
    val positionMs: Long,
    val durationMs: Long,
    val isFavorite: Boolean,
    val settings: AppSettings,
    val showLyrics: Boolean,
    val showQueue: Boolean,
    val commentsActive: Boolean,
    val volumeActive: Boolean,
    val isResolving: Boolean,
    val lyricsLoading: Boolean = false,
)

// ---------------------------------------------------------------------------
// 四形态布局
// ---------------------------------------------------------------------------

@Composable
private fun ImmersiveLayout(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    queueContent: @Composable () -> Unit,
    maxWidthDp: Dp,
    maxHeightDp: Dp,
    onShowLyrics: () -> Unit,
    onShowCover: () -> Unit,
    onToggleQueue: () -> Unit,
) {
    val expanded = !state.showLyrics && !state.showQueue
    // iOS immersive: min(width - 112, height * 0.3, 250)
    val artworkSize = minOf(maxWidthDp - 112.dp, maxHeightDp * 0.3f, 250.dp)
        .coerceAtLeast(120.dp)
    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .navigationBarsPadding()
            .padding(horizontal = 32.dp),
    ) {
        Spacer(Modifier.height(19.dp)) // 拖拽条 1+5 + 13 间距（iOS metrics）
        CompactTrackHeader(
            state = state,
            callbacks = callbacks,
            expanded = expanded,
            onTapArtwork = onShowCover,
        )
        Spacer(Modifier.height(14.dp))
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
        ) {
            when {
                state.showQueue -> queueContent()
                state.showLyrics -> FullLyricsColumn(
                    state = state,
                    callbacks = callbacks,
                    activeSize = 26,
                    inactiveSize = 21,
                    lineSpacing = 22.dp,
                    lineSeek = false,
                    onTapBackground = onShowCover,
                )
                else -> Column(
                    modifier = Modifier.fillMaxSize(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Spacer(Modifier.height(8.dp))
                    BigCover(
                        coverUrl = state.track.coverUrl,
                        size = artworkSize,
                        whiteBorder = true,
                        onClick = callbacks.onArtworkClick,
                        clickLabel = artworkClickLabel(state),
                    )
                    Spacer(Modifier.height(18.dp))
                    MiniLyrics(
                        state = state,
                        modifier = Modifier
                            .fillMaxWidth()
                            .weight(1f),
                        onOpen = onShowLyrics,
                    )
                }
            }
        }
        ImmersiveControls(
            state = state,
            callbacks = callbacks,
            onToggleQueue = onToggleQueue,
        )
    }
}

@Composable
private fun VinylLayout(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    queueContent: @Composable () -> Unit,
    maxWidthDp: Dp,
    maxHeightDp: Dp,
    onShowLyrics: () -> Unit,
    onShowCover: () -> Unit,
    onToggleQueue: () -> Unit,
) {
    val expanded = !state.showLyrics && !state.showQueue
    // iOS vinyl: min(width - 64, height * 0.42, 320) for the disc; the
    // tonearm stage is taller than the disc, so the height share drops.
    val discSize = minOf(maxWidthDp - 64.dp, maxHeightDp * 0.34f, 320.dp)
        .coerceAtLeast(160.dp)
    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .navigationBarsPadding()
            .padding(horizontal = 32.dp),
    ) {
        Spacer(Modifier.height(19.dp))
        CompactTrackHeader(
            state = state,
            callbacks = callbacks,
            expanded = expanded,
            onTapArtwork = onShowCover,
        )
        Spacer(Modifier.height(10.dp))
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
        ) {
            when {
                state.showQueue -> queueContent()
                state.showLyrics -> FullLyricsColumn(
                    state = state,
                    callbacks = callbacks,
                    activeSize = 26,
                    inactiveSize = 21,
                    lineSpacing = 22.dp,
                    lineSeek = false,
                    onTapBackground = onShowCover,
                )
                else -> Column(
                    modifier = Modifier.fillMaxSize(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Spacer(Modifier.height(4.dp))
                    Box(
                        modifier = Modifier
                            .clickable(
                                interactionSource = remember {
                                    MutableInteractionSource()
                                },
                                indication = null,
                                onClick = callbacks.onArtworkClick,
                            )
                            .semantics {
                                contentDescription = artworkClickLabel(state)
                            },
                    ) {
                        VinylDisc(
                            coverUrl = state.track.coverUrl,
                            isPlaying = state.isPlaying,
                            modifier = Modifier.width(discSize),
                            trackKey = state.track.key,
                        )
                    }
                    Spacer(Modifier.height(12.dp))
                    MiniLyrics(
                        state = state,
                        modifier = Modifier
                            .fillMaxWidth()
                            .weight(1f),
                        onOpen = onShowLyrics,
                    )
                }
            }
        }
        ImmersiveControls(
            state = state,
            callbacks = callbacks,
            onToggleQueue = onToggleQueue,
        )
    }
}

@Composable
private fun ClassicLayout(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    queueContent: @Composable () -> Unit,
    maxWidthDp: Dp,
    maxHeightDp: Dp,
    onToggleLyrics: () -> Unit,
    onToggleQueue: () -> Unit,
) {
    // iOS classic: min(width - 64, height * 0.38, 300)，横向 padding 16
    val artworkSize = minOf(maxWidthDp - 64.dp, maxHeightDp * 0.38f, 300.dp)
        .coerceAtLeast(140.dp)
    Box(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.height(44.dp))
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
            ) {
                when {
                    state.showQueue -> queueContent()
                    state.showLyrics -> FullLyricsColumn(
                        state = state,
                        callbacks = callbacks,
                        activeSize = 26,
                        inactiveSize = 20,
                        lineSpacing = 26.dp,
                        lineSeek = true,
                        onTapBackground = null,
                    )
                    else -> Column(
                        modifier = Modifier.fillMaxSize(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        BigCover(
                            coverUrl = state.track.coverUrl,
                            size = artworkSize,
                            whiteBorder = false,
                            pausedScale = if (state.isPlaying) 1f else 0.95f,
                            onClick = if (
                                state.settings.openAlbumOnArtworkClick
                            ) {
                                callbacks.onArtworkClick
                            } else {
                                null
                            },
                            clickLabel = artworkClickLabel(state),
                        )
                        Spacer(Modifier.height(20.dp))
                        Text(
                            text = state.track.title.ifBlank { t("未知歌曲") },
                            fontSize = 21.sp,
                            fontWeight = FontWeight.Bold,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.padding(horizontal = 24.dp),
                        )
                        Spacer(Modifier.height(5.dp))
                        Text(
                            text = state.track.artists.ifBlank {
                                state.track.platform.displayName
                            },
                            fontSize = 13.5.sp,
                            color = Color.White.copy(alpha = 0.65f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.padding(horizontal = 24.dp),
                        )
                        MiniLyrics(
                            state = state,
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f),
                            onOpen = onToggleLyrics,
                        )
                    }
                }
            }
            Spacer(Modifier.height(12.dp))
            PlayerScrubber(
                positionMs = state.positionMs,
                durationMs = state.durationMs,
                onSeek = callbacks.onSeek,
                modifier = Modifier.padding(horizontal = 24.dp),
            )
            Spacer(Modifier.height(12.dp))
            ClassicControls(
                state = state,
                callbacks = callbacks,
                onToggleQueue = onToggleQueue,
            )
            Spacer(Modifier.height(24.dp))
        }
        // 经典 chrome：左上收起、右上歌词切换（36dp 白 12% 圆钮）
        ClassicChromeButton(
            label = t("收起播放页"),
            onClick = callbacks.onClose,
            modifier = Modifier
                .align(Alignment.TopStart)
                .statusBarsPadding()
                .padding(start = 20.dp, top = 12.dp),
        ) {
            PinelyIcon(
                glyph = PinelyGlyph.ChevronDown,
                color = Color.White.copy(alpha = 0.85f),
                size = 17.dp,
            )
        }
        ClassicChromeButton(
            label = if (state.showLyrics) t("显示封面") else t("显示歌词"),
            onClick = onToggleLyrics,
            modifier = Modifier
                .align(Alignment.TopEnd)
                .statusBarsPadding()
                .padding(end = 20.dp, top = 12.dp),
        ) {
            if (state.showLyrics) {
                PinelyIcon(
                    glyph = PinelyGlyph.MusicNote,
                    color = Color.White,
                    size = 16.dp,
                )
            } else {
                CommentBubbleIcon(
                    color = Color.White.copy(alpha = 0.85f),
                    filled = false,
                    size = 17.dp,
                )
            }
        }
    }
}

@Composable
private fun MinimalLayout(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    queueContent: @Composable () -> Unit,
    maxWidthDp: Dp,
    maxHeightDp: Dp,
    onToggleLyrics: () -> Unit,
    onToggleQueue: () -> Unit,
    onCloseQueue: () -> Unit,
) {
    // iOS minimal: min(width - 64, height * 0.52, 378)，横向 padding 32，底部 32
    val artworkSize = minOf(maxWidthDp - 64.dp, maxHeightDp * 0.52f, 378.dp)
        .coerceAtLeast(160.dp)
    Box(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 32.dp),
        ) {
            // 歌词态顶部居中歌名行（封面态占位保持高度 90 不跳动）
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(90.dp),
                contentAlignment = Alignment.TopCenter,
            ) {
                if (state.showLyrics) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        modifier = Modifier
                            .padding(top = 19.dp, start = 48.dp, end = 48.dp),
                    ) {
                        Text(
                            text = state.track.title.ifBlank { t("未知歌曲") },
                            fontSize = 16.sp,
                            fontWeight = FontWeight.Bold,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                        )
                        Spacer(Modifier.height(4.dp))
                        Text(
                            text = state.track.artists.ifBlank {
                                state.track.platform.displayName
                            },
                            fontSize = 13.sp,
                            color = Color.White.copy(alpha = 0.62f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentAlignment = Alignment.TopCenter,
            ) {
                if (state.showLyrics) {
                    FullLyricsColumn(
                        state = state,
                        callbacks = callbacks,
                        activeSize = 17,
                        inactiveSize = 17,
                        lineSpacing = 18.dp,
                        lineSeek = true,
                        onTapBackground = onToggleLyrics,
                    )
                } else {
                    BigCover(
                        coverUrl = state.track.coverUrl,
                        size = artworkSize,
                        whiteBorder = false,
                        pausedScale = if (state.isPlaying) 1f else 0.95f,
                        onClick = callbacks.onArtworkClick,
                        clickLabel = artworkClickLabel(state),
                    )
                }
            }
            Spacer(Modifier.height(20.dp))
            // 歌名行：封面态左对齐歌名+歌手+爱心+三点；歌词态只剩爱心/三点两端
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(44.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (state.showLyrics) {
                    HeartButton(state = state, callbacks = callbacks)
                    Spacer(Modifier.weight(1f))
                    MoreButton(callbacks = callbacks)
                } else {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = state.track.title.ifBlank { t("未知歌曲") },
                            fontSize = 16.sp,
                            fontWeight = FontWeight.Bold,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Spacer(Modifier.height(4.dp))
                        Text(
                            text = state.track.artists.ifBlank {
                                state.track.platform.displayName
                            },
                            fontSize = 13.sp,
                            color = Color.White.copy(alpha = 0.62f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    HeartButton(state = state, callbacks = callbacks)
                    MoreButton(callbacks = callbacks)
                }
            }
            Spacer(Modifier.height(16.dp))
            PlayerScrubber(
                positionMs = state.positionMs,
                durationMs = state.durationMs,
                onSeek = callbacks.onSeek,
                modifier = Modifier.padding(horizontal = 2.dp),
            )
            Spacer(Modifier.height(8.dp))
            MinimalTransport(
                state = state,
                callbacks = callbacks,
                onToggleQueue = onToggleQueue,
            )
            Spacer(Modifier.height(32.dp))
        }
        // 简洁队列：底部半屏浮层，点浮层外关闭（iOS sheet detent 0.5）
        if (state.showQueue) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.35f))
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        onClick = onCloseQueue,
                    )
                    .semantics { contentDescription = t("关闭播放列表") },
            )
            Box(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .fillMaxHeight(0.5f)
                    .clip(RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp))
                    .background(Color(0xFF1C1C20).copy(alpha = 0.96f))
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        onClick = {},
                    )
                    .navigationBarsPadding()
                    .padding(horizontal = 20.dp, vertical = 14.dp),
            ) {
                queueContent()
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 横屏双栏 (iOS NowPlayingView.regularLayout)
// ---------------------------------------------------------------------------

/**
 * 横屏播放页：左列封面/唱片 + 居中歌名/歌手 + 进度条 + 控制行，右列
 * 大字歌词常显（26/20，点行 seek）；左上收起、右上更多（评论/音源/
 * 音质/播放页模式都在更多菜单里，照 iOS RegularNowPlayingMenu）。
 * 无歌词且不在加载时右列收起、左列居中（iOS band 上限 1040 -> 560）；
 * 队列打开时右列换队列面板（照 iOS 评论占右列的做法）。
 *
 * 四模式差异：黑胶左列旋转唱片、点唱片播放/暂停（iOS regular 行为，
 * 开了点击封面打开专辑则进专辑）；沉浸封面白边；经典/简洁无白边、
 * 暂停缩小。控制行沉浸/黑胶大传输、经典小圆钮行（更多槽位换音量，
 * 更多已在右上）、简洁五槽传输；沉浸/黑胶的四圆钮（评论/漫游/音量/
 * 队列）横屏高度放不进左列，挪到右列歌词下方（无右列时回左列
 * 控制行下方）。爱心经典在控制行里，其余三模式在歌名行右侧。
 */
@Composable
private fun LandscapeLayout(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    queueContent: @Composable () -> Unit,
    maxWidthDp: Dp,
    maxHeightDp: Dp,
    onToggleQueue: () -> Unit,
) {
    val mode = state.settings.nowPlayingMode
    // iOS hasLyricsColumn：有歌词或还在加载就占右列（布局不跳），
    // 确认无歌词才收起右列。
    val hasLyricsColumn = state.lyrics.isNotEmpty() || state.lyricsLoading
    val showsRightColumn = hasLyricsColumn || state.showQueue
    val hasSecondaryRow = mode == NowPlayingMode.IMMERSIVE ||
        mode == NowPlayingMode.VINYL
    // iOS：横向 padding 48，高 < 500 时纵向 padding 24 否则 40；
    // 安卓横屏宽 < 720dp 时横向收 32，免得双列被挤没。
    val horizontalPadding = if (maxWidthDp < 720.dp) 32.dp else 48.dp
    val verticalPadding = if (maxHeightDp < 500.dp) 24.dp else 40.dp
    // 横屏封面点击：开专辑设置开时进专辑；黑胶照 iOS regular 点唱片
    // 播放/暂停；其余模式歌词已常显右列，点封面无动作。
    val artworkClick: (() -> Unit)? = when {
        state.settings.openAlbumOnArtworkClick -> callbacks.onArtworkClick
        mode == NowPlayingMode.VINYL -> callbacks.onTogglePlay
        else -> null
    }

    Box(modifier = Modifier.fillMaxSize()) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(
                    horizontal = horizontalPadding,
                    vertical = verticalPadding,
                ),
            contentAlignment = Alignment.Center,
        ) {
            Row(
                modifier = Modifier
                    .widthIn(max = if (showsRightColumn) 1040.dp else 560.dp)
                    .fillMaxWidth()
                    .fillMaxHeight(),
            ) {
                // 左列：封面/唱片 + 歌名/歌手 + 进度条 + 控制行
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .padding(end = if (showsRightColumn) 30.dp else 0.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    BoxWithConstraints(
                        modifier = Modifier
                            .fillMaxWidth()
                            .weight(1f),
                        contentAlignment = Alignment.Center,
                    ) {
                        // iOS 封面上限 340；再受左列宽与剩余高约束，
                        // 矮屏自动缩小而不是顶掉下面的控制行。
                        if (mode == NowPlayingMode.VINYL) {
                            // 唱片舞台高 = 宽 * 1.2584（VinylDisc）。
                            val discSize = minOf(
                                maxWidth,
                                maxHeight / 1.2584f,
                                340.dp,
                            )
                            Box(
                                modifier = Modifier
                                    .clickable(
                                        interactionSource = remember {
                                            MutableInteractionSource()
                                        },
                                        indication = null,
                                        onClick = artworkClick ?: {},
                                    )
                                    .semantics {
                                        contentDescription = if (
                                            state.settings
                                                .openAlbumOnArtworkClick
                                        ) {
                                            artworkClickLabel(state)
                                        } else if (state.isPlaying) {
                                            t("暂停")
                                        } else {
                                            t("播放")
                                        }
                                    },
                            ) {
                                VinylDisc(
                                    coverUrl = state.track.coverUrl,
                                    isPlaying = state.isPlaying,
                                    modifier = Modifier.width(discSize),
                                    trackKey = state.track.key,
                                )
                            }
                        } else {
                            BigCover(
                                coverUrl = state.track.coverUrl,
                                size = minOf(maxWidth, maxHeight, 340.dp),
                                whiteBorder = mode == NowPlayingMode.IMMERSIVE,
                                pausedScale = if (
                                    mode == NowPlayingMode.IMMERSIVE ||
                                    state.isPlaying
                                ) {
                                    1f
                                } else {
                                    0.95f
                                },
                                onClick = artworkClick,
                                clickLabel = artworkClickLabel(state),
                            )
                        }
                    }
                    Spacer(Modifier.height(14.dp))
                    // 歌名/歌手居中（iOS trackMetaView 21 / 13.5）；
                    // 经典爱心在控制行里，其余模式歌名行右侧爱心，
                    // 左侧同宽占位保持歌名居中。
                    Row(
                        modifier = Modifier
                            .widthIn(max = 400.dp)
                            .fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (mode != NowPlayingMode.CLASSIC) {
                            Spacer(Modifier.width(44.dp))
                        }
                        Column(
                            modifier = Modifier.weight(1f),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Text(
                                text = state.track.title.ifBlank {
                                    t("未知歌曲")
                                },
                                fontSize = 21.sp,
                                fontWeight = FontWeight.Bold,
                                color = Color.White,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                textAlign = TextAlign.Center,
                            )
                            Spacer(Modifier.height(5.dp))
                            Text(
                                text = state.track.artists.ifBlank {
                                    state.track.platform.displayName
                                },
                                fontSize = 13.5.sp,
                                color = Color.White.copy(alpha = 0.65f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                textAlign = TextAlign.Center,
                            )
                        }
                        if (mode != NowPlayingMode.CLASSIC) {
                            HeartButton(state = state, callbacks = callbacks)
                        }
                    }
                    Spacer(Modifier.height(12.dp))
                    PlayerScrubber(
                        positionMs = state.positionMs,
                        durationMs = state.durationMs,
                        onSeek = callbacks.onSeek,
                        modifier = Modifier
                            .widthIn(max = 380.dp)
                            .fillMaxWidth(),
                    )
                    Spacer(Modifier.height(10.dp))
                    Box(
                        modifier = Modifier
                            .widthIn(max = 420.dp)
                            .fillMaxWidth(),
                    ) {
                        when (mode) {
                            NowPlayingMode.IMMERSIVE,
                            NowPlayingMode.VINYL -> BigTransport(
                                state = state,
                                callbacks = callbacks,
                            )
                            NowPlayingMode.CLASSIC -> ClassicControls(
                                state = state,
                                callbacks = callbacks,
                                onToggleQueue = onToggleQueue,
                                showMore = false,
                            )
                            NowPlayingMode.MINIMAL -> MinimalTransport(
                                state = state,
                                callbacks = callbacks,
                                onToggleQueue = onToggleQueue,
                            )
                        }
                    }
                    if (hasSecondaryRow && !showsRightColumn) {
                        Spacer(Modifier.height(12.dp))
                        Box(
                            modifier = Modifier
                                .widthIn(max = 420.dp)
                                .fillMaxWidth(),
                        ) {
                            SecondaryControlsRow(
                                state = state,
                                callbacks = callbacks,
                                onToggleQueue = onToggleQueue,
                            )
                        }
                    }
                }
                // 右列：歌词常显，队列打开时换队列面板
                if (showsRightColumn) {
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight(),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f),
                        ) {
                            if (state.showQueue) {
                                Box(
                                    modifier = Modifier
                                        .fillMaxSize()
                                        .clip(RoundedCornerShape(18.dp))
                                        .background(
                                            Color.White.copy(alpha = 0.06f),
                                        )
                                        .padding(
                                            horizontal = 16.dp,
                                            vertical = 8.dp,
                                        ),
                                ) {
                                    queueContent()
                                }
                            } else {
                                FullLyricsColumn(
                                    state = state,
                                    callbacks = callbacks,
                                    activeSize = 26,
                                    inactiveSize = 20,
                                    lineSpacing = 26.dp,
                                    lineSeek = true,
                                    onTapBackground = null,
                                )
                            }
                        }
                        if (hasSecondaryRow) {
                            Spacer(Modifier.height(12.dp))
                            SecondaryControlsRow(
                                state = state,
                                callbacks = callbacks,
                                onToggleQueue = onToggleQueue,
                            )
                        }
                    }
                }
            }
        }
        // 横屏 chrome：左上收起、右上更多（36dp 白 12% 圆钮，iOS regular）
        ClassicChromeButton(
            label = t("收起播放页"),
            onClick = callbacks.onClose,
            modifier = Modifier
                .align(Alignment.TopStart)
                .statusBarsPadding()
                .padding(start = 20.dp, top = 12.dp),
        ) {
            PinelyIcon(
                glyph = PinelyGlyph.ChevronDown,
                color = Color.White.copy(alpha = 0.85f),
                size = 17.dp,
            )
        }
        ClassicChromeButton(
            label = t("更多操作"),
            onClick = callbacks.onMore,
            modifier = Modifier
                .align(Alignment.TopEnd)
                .statusBarsPadding()
                .padding(end = 20.dp, top = 12.dp),
        ) {
            PinelyIcon(
                glyph = PinelyGlyph.More,
                color = Color.White.copy(alpha = 0.88f),
                size = 18.dp,
            )
        }
    }
}

// ---------------------------------------------------------------------------
// 背景 / 拖拽条 / 头部 / 封面
// ---------------------------------------------------------------------------

@Composable
private fun PlayerBackdrop(primary: Color, secondary: Color, fluid: Boolean) {
    val top = if (fluid) primary else Color(0xFF2B2B30)
    val bottom = if (fluid) secondary else Color(0xFF161619)
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Brush.verticalGradient(listOf(top, bottom))),
    )
    if (fluid) {
        FluidBlobs(primary = primary, secondary = secondary)
    }
    // 左上白光 + 底部压暗（iOS backdrop 两层）
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(
                Brush.radialGradient(
                    colors = listOf(Color.White.copy(alpha = 0.12f), Color.Transparent),
                    center = Offset.Zero,
                    radius = 1400f,
                ),
            ),
    )
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    listOf(Color.Transparent, Color.Black.copy(alpha = 0.35f)),
                ),
            ),
    )
}

/** 流光：两团取色光晕 Lissajous 缓慢漂移（iOS FluidBackdropLayer，周期几十秒）。 */
@Composable
private fun FluidBlobs(primary: Color, secondary: Color) {
    val transition = rememberInfiniteTransition(label = "fluid")
    val phase by transition.animateFloat(
        initialValue = 0f,
        targetValue = (2.0 * Math.PI).toFloat(),
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 42_000, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "fluidPhase",
    )
    Canvas(modifier = Modifier.fillMaxSize()) {
        val amplitude = 130f
        fun blob(color: Color, anchorX: Float, anchorY: Float, diameter: Float, p: Float) {
            val dx = sin(phase * 2.4f + p) * amplitude
            val dy = cos(phase * 1.8f + p * 1.7f) * amplitude * 0.7f
            val center = Offset(size.width * anchorX + dx, size.height * anchorY + dy)
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(color.copy(alpha = 0.55f), Color.Transparent),
                    center = center,
                    radius = diameter / 2f,
                ),
                radius = diameter / 2f,
                center = center,
            )
        }
        blob(primary, 0.22f, 0.24f, size.width * 0.95f, 0f)
        blob(secondary, 0.85f, 0.78f, size.width * 1.1f, 2.4f)
    }
}

@Composable
private fun DragIndicator(onClose: () -> Unit, modifier: Modifier = Modifier) {
    var dragTotal by remember { mutableStateOf(0f) }
    Box(
        modifier = modifier
            .size(width = 180.dp, height = 44.dp)
            .pointerInput(onClose) {
                detectVerticalDragGestures(
                    onDragStart = { dragTotal = 0f },
                    onVerticalDrag = { _, amount -> dragTotal += amount },
                    onDragEnd = {
                        // iOS dismissDistance = 110pt
                        if (dragTotal > 110f * density) onClose()
                        dragTotal = 0f
                    },
                )
            }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onClose,
            )
            .semantics { contentDescription = t("下拉关闭播放页") },
        contentAlignment = Alignment.TopCenter,
    ) {
        Box(
            modifier = Modifier
                .padding(top = 1.dp)
                .size(width = 44.dp, height = 5.dp)
                .clip(RoundedCornerShape(50))
                .background(Color.White.copy(alpha = 0.38f)),
        )
    }
}

/**
 * 沉浸/黑胶头部：封面态只有左对齐歌名/歌手（小封面收起），歌词/队列态
 * 左边出现 62dp 小封面（点它回封面态）；右上爱心 + 三点始终在。
 */
@Composable
private fun CompactTrackHeader(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    expanded: Boolean,
    onTapArtwork: () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AnimatedVisibility(
            visible = !expanded,
            enter = fadeIn(tween(300)) + expandHorizontally(tween(380)),
            exit = fadeOut(tween(200)) + shrinkHorizontally(tween(300)),
        ) {
            Row {
                Box(
                    modifier = Modifier
                        .size(62.dp)
                        .shadow(elevation = 10.dp, shape = RoundedCornerShape(12.dp))
                        .clip(RoundedCornerShape(12.dp))
                        .background(Color.White)
                        .clickable(onClick = onTapArtwork)
                        .padding(2.dp)
                        .semantics { contentDescription = t("显示封面") },
                ) {
                    RemoteCover(
                        url = state.track.coverUrl,
                        modifier = Modifier.fillMaxSize(),
                        cornerRadius = 10.dp,
                        shadowElevation = 0.dp,
                    )
                }
                Spacer(Modifier.width(13.dp))
            }
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = state.track.title.ifBlank { t("未知歌曲") },
                fontSize = 17.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(4.dp))
            Text(
                text = state.track.artists.ifBlank { state.track.platform.displayName },
                fontSize = 15.sp,
                color = Color.White.copy(alpha = 0.62f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        HeartButton(state = state, callbacks = callbacks)
        MoreButton(callbacks = callbacks)
    }
}

@Composable
private fun HeartButton(state: PlayerUiState, callbacks: PlayerCallbacks) {
    Box(
        modifier = Modifier
            .size(44.dp)
            .clip(CircleShape)
            .clickable(onClick = callbacks.onToggleFavorite)
            .semantics {
                contentDescription = if (state.isFavorite) t("取消收藏") else t("收藏")
            },
        contentAlignment = Alignment.Center,
    ) {
        HeartIcon(favorite = state.isFavorite, size = 24.dp)
    }
}

@Composable
private fun MoreButton(callbacks: PlayerCallbacks) {
    Box(
        modifier = Modifier
            .size(44.dp)
            .clip(CircleShape)
            .clickable(onClick = callbacks.onMore)
            .semantics { contentDescription = t("更多操作") },
        contentAlignment = Alignment.Center,
    ) {
        PinelyIcon(
            glyph = PinelyGlyph.More,
            color = Color.White.copy(alpha = 0.88f),
            size = 24.dp,
        )
    }
}

/** 大封面：沉浸带白边（截图形态），经典/简洁无白边、暂停缩到 0.95（iOS）。 */
@Composable
private fun artworkClickLabel(state: PlayerUiState): String =
    if (state.settings.openAlbumOnArtworkClick) {
        "打开专辑：${state.track.album.ifBlank { state.track.title }}"
    } else {
        "显示歌词"
    }

@Composable
private fun BigCover(
    coverUrl: String?,
    size: Dp,
    whiteBorder: Boolean,
    pausedScale: Float = 1f,
    onClick: (() -> Unit)?,
    clickLabel: String = "显示歌词",
) {
    val shape = RoundedCornerShape(if (whiteBorder) 22.dp else 18.dp)
    var modifier = Modifier
        .size(size)
        .graphicsLayer {
            scaleX = pausedScale
            scaleY = pausedScale
        }
        .shadow(elevation = 28.dp, shape = shape, clip = false)
        .clip(shape)
    if (whiteBorder) {
        modifier = modifier.background(Color.White).padding(5.dp)
    }
    if (onClick != null) {
        modifier = modifier
            .clickable(onClick = onClick)
            .semantics { contentDescription = clickLabel }
    }
    Box(modifier = modifier) {
        RemoteCover(
            url = coverUrl,
            modifier = Modifier.fillMaxSize(),
            cornerRadius = if (whiteBorder) 17.dp else 18.dp,
            shadowElevation = 0.dp,
        )
    }
}

// ---------------------------------------------------------------------------
// 歌词：迷你两行 / 全屏列（逐字卡拉OK、翻译、上下渐隐、自动滚动）
// ---------------------------------------------------------------------------

/** 封面下两行：上一行灰、当前行白粗，居中；点开全屏歌词。无歌词留空占位。 */
@Composable
private fun MiniLyrics(
    state: PlayerUiState,
    modifier: Modifier = Modifier,
    onOpen: () -> Unit,
) {
    val showLyricsLabel = t("显示歌词")
    val lyrics = state.lyrics
    val index = state.activeIndex
    val previous = lyrics.getOrNull(index - 1)
    val current = lyrics.getOrNull(index) ?: lyrics.firstOrNull()
    Box(
        modifier = modifier
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onOpen,
            )
            .semantics { contentDescription = showLyricsLabel },
        contentAlignment = Alignment.Center,
    ) {
        if (current != null) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(
                    text = previous?.text?.takeIf { it.isNotBlank() } ?: " ",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium,
                    color = Color.White.copy(alpha = 0.45f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(horizontal = 28.dp),
                )
                val miniAnnotation = when (state.settings.lyricsAnnotation) {
                    LyricsAnnotation.OFF -> null
                    LyricsAnnotation.ROMAJI ->
                        LyricsReading.romajiLine(current.text)
                    LyricsAnnotation.FURIGANA ->
                        LyricsReading.kanaLine(current.text)
                }
                if (miniAnnotation != null) {
                    Spacer(Modifier.height(6.dp))
                    Text(
                        text = miniAnnotation,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                        color = Color.White.copy(alpha = 0.7f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 28.dp),
                    )
                }
                Spacer(Modifier.height(12.dp))
                Text(
                    text = current.text.ifBlank { " " },
                    fontSize = 17.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(horizontal = 28.dp),
                )
            }
        }
    }
}

@Composable
private fun FullLyricsColumn(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    activeSize: Int,
    inactiveSize: Int,
    lineSpacing: Dp,
    lineSeek: Boolean,
    onTapBackground: (() -> Unit)?,
) {
    val tapInteraction = remember { MutableInteractionSource() }
    if (state.lyrics.isEmpty()) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .then(
                    if (onTapBackground != null) {
                        Modifier.clickable(
                            interactionSource = tapInteraction,
                            indication = null,
                            onClick = onTapBackground,
                        )
                    } else {
                        Modifier
                    },
                ),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = if (state.lyricsLoading) {
                    t("歌词加载中…")
                } else {
                    t("暂无歌词")
                },
                fontSize = 15.sp,
                color = Color.White.copy(alpha = 0.6f),
            )
        }
        return
    }
    val listState = rememberLazyListState()
    // 当前行滚到列中部；用户正在手动滚动时不抢（下一行变化再跟上）。
    LaunchedEffect(state.activeIndex, state.track.key) {
        val index = state.activeIndex
        if (index >= 0 && !listState.isScrollInProgress) {
            val viewport = listState.layoutInfo.viewportSize.height
            val offset = if (viewport > 0) -(viewport / 2 - 60) else 0
            runCatching { listState.animateScrollToItem(index, offset) }
        }
    }
    var modifier = Modifier
        .fillMaxSize()
        .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        .drawWithContent {
            drawContent()
            // 上下渐隐（iOS edgeMask: 0 / 0.12 / 0.85 / 1）
            drawRect(
                brush = Brush.verticalGradient(
                    0f to Color.Transparent,
                    0.12f to Color.Black,
                    0.85f to Color.Black,
                    1f to Color.Transparent,
                ),
                blendMode = BlendMode.DstIn,
            )
        }
    if (onTapBackground != null) {
        modifier = modifier.clickable(
            interactionSource = tapInteraction,
            indication = null,
            onClick = onTapBackground,
        )
    }
    LazyColumn(
        state = listState,
        modifier = modifier,
        contentPadding = PaddingValues(vertical = 72.dp),
        verticalArrangement = Arrangement.spacedBy(lineSpacing),
    ) {
        itemsIndexed(
            state.lyrics,
            key = { index, line -> "lyric-$index-${line.timeMs}" },
        ) { index, line ->
            LyricLineRow(
                state = state,
                line = line,
                nextLine = state.lyrics.getOrNull(index + 1),
                isActive = index == state.activeIndex,
                activeSize = activeSize,
                inactiveSize = inactiveSize,
                onClick = if (lineSeek) {
                    { callbacks.onSeek(line.timeMs) }
                } else {
                    null
                },
            )
        }
    }
}

@Composable
private fun LyricLineRow(
    state: PlayerUiState,
    line: LyricLine,
    nextLine: LyricLine?,
    isActive: Boolean,
    activeSize: Int,
    inactiveSize: Int,
    onClick: (() -> Unit)?,
) {
    var modifier = Modifier.fillMaxWidth()
    if (onClick != null) {
        modifier = modifier.clickable(
            interactionSource = remember { MutableInteractionSource() },
            indication = null,
            onClick = onClick,
        )
    }
    Column(modifier = modifier.padding(horizontal = 4.dp)) {
        // 日文歌词读音 (iOS LyricsAnnotation): romaji on its own line
        // above the lyric; 汉字读音 shows the kana reading line above
        // (Android has no kanji-reading source — see LyricsReading).
        val annotation = when (state.settings.lyricsAnnotation) {
            LyricsAnnotation.OFF -> null
            LyricsAnnotation.ROMAJI -> LyricsReading.romajiLine(line.text)
            LyricsAnnotation.FURIGANA -> LyricsReading.kanaLine(line.text)
        }
        if (annotation != null) {
            Text(
                text = annotation,
                fontSize = if (isActive) 15.sp else 13.sp,
                fontWeight = FontWeight.Medium,
                color = Color.White.copy(alpha = if (isActive) 0.75f else 0.4f),
            )
            Spacer(Modifier.height(3.dp))
        }
        if (isActive && state.settings.verbatimLyrics && line.text.isNotEmpty()) {
            // 逐字卡拉OK：有真实逐字时间（网易云 yrc / 汽水逐字 / QQ
            // 内嵌标签）按字的时间戳高亮，当前字内再按进度擦过；没有
            // 逐字时间的行按行内进度近似（iOS spreadWords，行尾封顶
            // 6 秒，长间奏不拖字）。
            val sungStyle = SpanStyle(
                color = Color.White,
                fontWeight = FontWeight.Bold,
            )
            val unsungStyle = SpanStyle(
                color = Color.White.copy(alpha = 0.45f),
                fontWeight = FontWeight.SemiBold,
            )
            Text(
                text = buildAnnotatedString {
                    if (line.words.isNotEmpty()) {
                        for (word in line.words) {
                            val wordEnd = if (word.durationMs > 0) {
                                word.endMs
                            } else {
                                word.startMs
                            }
                            when {
                                state.positionMs >= wordEnd &&
                                    word.durationMs > 0 -> {
                                    withStyle(sungStyle) { append(word.text) }
                                }
                                state.positionMs <= word.startMs -> {
                                    withStyle(unsungStyle) { append(word.text) }
                                }
                                word.durationMs > 0 -> {
                                    val fraction = (
                                        (state.positionMs - word.startMs)
                                            .toFloat() / word.durationMs.toFloat()
                                        ).coerceIn(0f, 1f)
                                    val sungChars = (
                                        fraction * word.text.length
                                        ).roundToInt()
                                        .coerceIn(0, word.text.length)
                                    if (sungChars > 0) {
                                        withStyle(sungStyle) {
                                            append(word.text.substring(0, sungChars))
                                        }
                                    }
                                    if (sungChars < word.text.length) {
                                        withStyle(unsungStyle) {
                                            append(word.text.substring(sungChars))
                                        }
                                    }
                                }
                                else -> {
                                    withStyle(sungStyle) { append(word.text) }
                                }
                            }
                        }
                    } else {
                        val start = line.timeMs
                        val naturalEnd = line.endMs?.takeIf { it > start }
                            ?: nextLine?.timeMs?.takeIf { it > start }
                            ?: state.durationMs.takeIf { it > start }
                            ?: (start + 4_000L)
                        val end = minOf(naturalEnd, start + 6_000L)
                            .coerceAtLeast(start + 1L)
                        val fraction = (
                            (state.positionMs - start).toFloat() /
                                (end - start).toFloat()
                            ).coerceIn(0f, 1f)
                        val sung = (fraction * line.text.length).roundToInt()
                            .coerceIn(0, line.text.length)
                        if (sung > 0) {
                            withStyle(sungStyle) {
                                append(line.text.substring(0, sung))
                            }
                        }
                        if (sung < line.text.length) {
                            withStyle(unsungStyle) {
                                append(line.text.substring(sung))
                            }
                        }
                    }
                },
                fontSize = activeSize.sp,
                lineHeight = (activeSize * 1.35f).sp,
            )
        } else {
            Text(
                text = line.text.ifBlank { " " },
                fontSize = (if (isActive) activeSize else inactiveSize).sp,
                lineHeight = ((if (isActive) activeSize else inactiveSize) * 1.35f).sp,
                fontWeight = if (isActive) FontWeight.Bold else FontWeight.SemiBold,
                color = Color.White.copy(alpha = if (isActive) 1f else 0.45f),
            )
        }
        // 翻译：当前行下小字（设置开关控制）
        if (isActive && state.settings.showLyricsTranslation) {
            line.translation?.takeIf { it.isNotBlank() }?.let { translation ->
                Spacer(Modifier.height(5.dp))
                Text(
                    text = translation,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Medium,
                    color = Color.White.copy(alpha = 0.75f),
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 进度条（细白条可拖 seek，左右 m:ss）
// ---------------------------------------------------------------------------

@Composable
private fun PlayerScrubber(
    positionMs: Long,
    durationMs: Long,
    onSeek: (Long) -> Unit,
    modifier: Modifier = Modifier,
) {
    var dragFraction by remember { mutableStateOf<Float?>(null) }
    var widthPx by remember { mutableStateOf(0) }
    val density = LocalDensity.current
    val fraction = dragFraction ?: if (durationMs > 0) {
        (positionMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
    } else {
        0f
    }
    Column(modifier = modifier.fillMaxWidth()) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(14.dp)
                .onSizeChanged { widthPx = it.width }
                .pointerInput(durationMs) {
                    detectTapGestures { offset ->
                        if (durationMs > 0 && size.width > 0) {
                            val f = (offset.x / size.width).coerceIn(0f, 1f)
                            onSeek((f * durationMs).toLong())
                        }
                    }
                }
                .pointerInput(durationMs) {
                    detectHorizontalDragGestures(
                        onDragStart = { offset ->
                            if (size.width > 0) {
                                dragFraction =
                                    (offset.x / size.width).coerceIn(0f, 1f)
                            }
                        },
                        onHorizontalDrag = { change, _ ->
                            if (size.width > 0) {
                                dragFraction =
                                    (change.position.x / size.width).coerceIn(0f, 1f)
                            }
                        },
                        onDragEnd = {
                            val f = dragFraction
                            if (f != null && durationMs > 0) {
                                onSeek((f * durationMs).toLong())
                            }
                            dragFraction = null
                        },
                        onDragCancel = { dragFraction = null },
                    )
                }
                .semantics { contentDescription = t("播放进度") },
            contentAlignment = Alignment.CenterStart,
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(4.dp)
                    .clip(RoundedCornerShape(50))
                    .background(Color.White.copy(alpha = 0.25f)),
            )
            if (widthPx > 0) {
                val fillWidth = (widthPx * fraction).roundToInt()
                Box(
                    modifier = Modifier
                        .width(with(density) { fillWidth.toDp() }.coerceAtLeast(4.dp))
                        .height(4.dp)
                        .clip(RoundedCornerShape(50))
                        .background(Color.White),
                )
                if (dragFraction != null) {
                    Box(
                        modifier = Modifier
                            .offset(
                                x = with(density) {
                                    (fillWidth - 20).coerceAtLeast(0).toDp()
                                },
                            )
                            .size(13.dp)
                            .shadow(elevation = 3.dp, shape = CircleShape)
                            .clip(CircleShape)
                            .background(Color.White),
                    )
                }
            }
        }
        Spacer(Modifier.height(5.dp))
        Row(modifier = Modifier.fillMaxWidth()) {
            Text(
                text = formatDuration(
                    if (dragFraction != null) {
                        (fraction * durationMs).toLong()
                    } else {
                        positionMs.coerceAtLeast(0L)
                    },
                ),
                fontSize = 11.sp,
                color = Color.White.copy(alpha = 0.55f),
            )
            Spacer(Modifier.weight(1f))
            Text(
                text = formatDuration(durationMs),
                fontSize = 11.sp,
                color = Color.White.copy(alpha = 0.55f),
            )
        }
    }
}

// ---------------------------------------------------------------------------
// 控制区：沉浸/黑胶（大传输 + 四圆钮）/ 经典（小圆钮行）/ 简洁（五槽传输）
// ---------------------------------------------------------------------------

@Composable
private fun ImmersiveControls(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    onToggleQueue: () -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 14.dp, bottom = 10.dp),
        verticalArrangement = Arrangement.spacedBy(17.dp),
    ) {
        PlayerScrubber(
            positionMs = state.positionMs,
            durationMs = state.durationMs,
            onSeek = callbacks.onSeek,
        )
        BigTransport(state = state, callbacks = callbacks)
        SecondaryControlsRow(
            state = state,
            callbacks = callbacks,
            onToggleQueue = onToggleQueue,
        )
    }
}

/** 底部四圆钮：评论 / 漫游 / 音量 / 队列，激活蓝、其余白图标灰圆底。 */
@Composable
private fun SecondaryControlsRow(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    onToggleQueue: () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceEvenly,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        GlassCircleButton(
            label = t("歌曲评论"),
            active = state.commentsActive,
            onClick = callbacks.onOpenComments,
        ) { color ->
            CommentBubbleIcon(
                color = color,
                filled = state.commentsActive,
                size = 25.dp,
            )
        }
        GlassCircleButton(
            label = t("漫游"),
            active = false,
            onClick = callbacks.onOpenRoam,
        ) { color ->
            RoamIcon(color = color, size = 25.dp)
        }
        GlassCircleButton(
            label = t("音量"),
            active = state.volumeActive,
            onClick = callbacks.onVolume,
        ) { color ->
            VolumeIcon(color = color, size = 25.dp)
        }
        GlassCircleButton(
            label = if (state.showQueue) t("关闭播放队列") else t("显示播放队列"),
            active = state.showQueue,
            onClick = onToggleQueue,
        ) { color ->
            QueueListIcon(color = color, size = 25.dp)
        }
    }
}

@Composable
private fun BigTransport(state: PlayerUiState, callbacks: PlayerCallbacks) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TransportButton(
            label = t("上一首"),
            onClick = callbacks.onPrevious,
            modifier = Modifier.weight(1f),
        ) {
            PinelyIcon(glyph = PinelyGlyph.Prev, color = Color.White, size = 36.dp)
        }
        TransportButton(
            label = when {
                state.isResolving -> t("音源匹配中")
                state.isPlaying -> t("暂停")
                else -> t("播放")
            },
            onClick = callbacks.onTogglePlay,
            modifier = Modifier.weight(1f),
        ) {
            if (state.isResolving) {
                CircularProgressIndicator(
                    modifier = Modifier.size(34.dp),
                    strokeWidth = 3.dp,
                    color = Color.White,
                )
            } else {
                PinelyIcon(
                    glyph = if (state.isPlaying) {
                        PinelyGlyph.Pause
                    } else {
                        PinelyGlyph.Play
                    },
                    color = Color.White,
                    size = 46.dp,
                )
            }
        }
        TransportButton(
            label = t("下一首"),
            onClick = callbacks.onNext,
            modifier = Modifier.weight(1f),
        ) {
            PinelyIcon(glyph = PinelyGlyph.Next, color = Color.White, size = 36.dp)
        }
    }
}

@Composable
private fun TransportButton(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    Box(
        modifier = modifier
            .height(64.dp)
            .clip(RoundedCornerShape(16.dp))
            .clickable(onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        content()
    }
}

@Composable
private fun GlassCircleButton(
    label: String,
    active: Boolean,
    onClick: () -> Unit,
    icon: @Composable (Color) -> Unit,
) {
    val color = if (active) PinelyColors.SpecifiedBlue else Color.White.copy(alpha = 0.85f)
    Box(
        modifier = Modifier
            .size(54.dp)
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.10f))
            .border(0.7.dp, Color.White.copy(alpha = 0.08f), CircleShape)
            .clickable(onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        icon(color)
    }
}

@Composable
private fun ClassicControls(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    onToggleQueue: () -> Unit,
    // 横屏更多已在右上圆钮，控制行末槽位换音量（iOS regular 的
    // 路由/音量槽位），免得两个更多钮。
    showMore: Boolean = true,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ClassicCircleButton(
            label = if (state.isFavorite) "取消收藏" else "收藏",
            onClick = callbacks.onToggleFavorite,
            modifier = Modifier.weight(1f),
        ) {
            HeartIcon(favorite = state.isFavorite, size = 19.dp)
        }
        ClassicCircleButton(
            label = if (state.showQueue) t("关闭播放队列") else t("显示播放队列"),
            onClick = onToggleQueue,
            modifier = Modifier.weight(1f),
        ) {
            QueueListIcon(
                color = if (state.showQueue) {
                    PinelyColors.SpecifiedBlue
                } else {
                    Color.White.copy(alpha = 0.8f)
                },
                size = 19.dp,
            )
        }
        ClassicCircleButton(
            label = t("上一首"),
            onClick = callbacks.onPrevious,
            modifier = Modifier.weight(1f),
        ) {
            PinelyIcon(
                glyph = PinelyGlyph.Prev,
                color = Color.White.copy(alpha = 0.9f),
                size = 20.dp,
            )
        }
        Box(
            modifier = Modifier.weight(1f),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .size(58.dp)
                    .shadow(elevation = 12.dp, shape = CircleShape)
                    .clip(CircleShape)
                    .background(Color.White)
                    .clickable(onClick = callbacks.onTogglePlay)
                    .semantics {
                        contentDescription = when {
                            state.isResolving -> t("音源匹配中")
                            state.isPlaying -> t("暂停")
                            else -> t("播放")
                        }
                    },
                contentAlignment = Alignment.Center,
            ) {
                if (state.isResolving) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(24.dp),
                        strokeWidth = 2.5.dp,
                        color = Color.Black.copy(alpha = 0.85f),
                    )
                } else {
                    PinelyIcon(
                        glyph = if (state.isPlaying) {
                            PinelyGlyph.Pause
                        } else {
                            PinelyGlyph.Play
                        },
                        color = Color.Black.copy(alpha = 0.85f),
                        size = 26.dp,
                    )
                }
            }
        }
        ClassicCircleButton(
            label = t("下一首"),
            onClick = callbacks.onNext,
            modifier = Modifier.weight(1f),
        ) {
            PinelyIcon(
                glyph = PinelyGlyph.Next,
                color = Color.White.copy(alpha = 0.9f),
                size = 20.dp,
            )
        }
        if (showMore) {
            ClassicCircleButton(
                label = t("更多操作"),
                onClick = callbacks.onMore,
                modifier = Modifier.weight(1f),
            ) {
                PinelyIcon(
                    glyph = PinelyGlyph.More,
                    color = Color.White.copy(alpha = 0.8f),
                    size = 20.dp,
                )
            }
        } else {
            ClassicCircleButton(
                label = t("音量"),
                onClick = callbacks.onVolume,
                modifier = Modifier.weight(1f),
            ) {
                VolumeIcon(
                    color = if (state.volumeActive) {
                        PinelyColors.SpecifiedBlue
                    } else {
                        Color.White.copy(alpha = 0.8f)
                    },
                    size = 19.dp,
                )
            }
        }
    }
}

@Composable
private fun ClassicCircleButton(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    Box(
        modifier = modifier,
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(40.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.10f))
                .clickable(onClick = onClick)
                .semantics { contentDescription = label },
            contentAlignment = Alignment.Center,
        ) {
            content()
        }
    }
}

@Composable
private fun ClassicChromeButton(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    Box(
        modifier = modifier
            .size(36.dp)
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.12f))
            .clickable(onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        content()
    }
}

@Composable
private fun MinimalTransport(
    state: PlayerUiState,
    callbacks: PlayerCallbacks,
    onToggleQueue: () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TransportButton(
            label = t("播放列表"),
            onClick = onToggleQueue,
            modifier = Modifier.weight(1f),
        ) {
            QueueListIcon(
                color = if (state.showQueue) {
                    PinelyColors.SpecifiedBlue
                } else {
                    Color.White
                },
                size = 24.dp,
            )
        }
        TransportButton(
            label = t("上一首"),
            onClick = callbacks.onPrevious,
            modifier = Modifier.weight(1f),
        ) {
            PinelyIcon(glyph = PinelyGlyph.Prev, color = Color.White, size = 34.dp)
        }
        TransportButton(
            label = when {
                state.isResolving -> t("音源匹配中")
                state.isPlaying -> t("暂停")
                else -> t("播放")
            },
            onClick = callbacks.onTogglePlay,
            modifier = Modifier.weight(1f),
        ) {
            if (state.isResolving) {
                CircularProgressIndicator(
                    modifier = Modifier.size(34.dp),
                    strokeWidth = 3.dp,
                    color = Color.White,
                )
            } else {
                PinelyIcon(
                    glyph = if (state.isPlaying) {
                        PinelyGlyph.Pause
                    } else {
                        PinelyGlyph.Play
                    },
                    color = Color.White,
                    size = 46.dp,
                )
            }
        }
        TransportButton(
            label = t("下一首"),
            onClick = callbacks.onNext,
            modifier = Modifier.weight(1f),
        ) {
            PinelyIcon(glyph = PinelyGlyph.Next, color = Color.White, size = 34.dp)
        }
        TransportButton(
            label = t("漫游"),
            onClick = callbacks.onOpenRoam,
            modifier = Modifier.weight(1f),
        ) {
            RoamIcon(color = Color.White, size = 24.dp)
        }
    }
}

// ---------------------------------------------------------------------------
// 手绘图标（无图标库依赖，24x24 网格，与 Components.PinelyIcon 同风格）
// ---------------------------------------------------------------------------

/** 爱心：收藏红实心，未收藏白描边（截图形态）。 */
@Composable
private fun HeartIcon(favorite: Boolean, size: Dp) {
    Canvas(modifier = Modifier.size(size)) {
        val s = this.size.minDimension / 24f
        val w = 19f
        val h = w * 0.92f
        val cx = 12f
        val cy = 12.6f
        val path = Path().apply {
            moveTo(cx * s, (cy + h * 0.38f) * s)
            cubicTo(
                (cx - w * 0.62f) * s, (cy - h * 0.08f) * s,
                (cx - w * 0.30f) * s, (cy - h * 0.52f) * s,
                cx * s, (cy - h * 0.18f) * s,
            )
            cubicTo(
                (cx + w * 0.30f) * s, (cy - h * 0.52f) * s,
                (cx + w * 0.62f) * s, (cy - h * 0.08f) * s,
                cx * s, (cy + h * 0.38f) * s,
            )
            close()
        }
        if (favorite) {
            drawPath(path, PinelyColors.FavoriteRed)
        } else {
            drawPath(
                path,
                Color.White.copy(alpha = 0.88f),
                style = Stroke(width = 1.9f * s),
            )
        }
    }
}

/** 评论气泡：激活时蓝实心白点（截图），未激活白描边。 */
@Composable
private fun CommentBubbleIcon(color: Color, filled: Boolean, size: Dp) {
    Canvas(modifier = Modifier.size(size)) {
        val s = this.size.minDimension / 24f
        val bubble = Path().apply {
            moveTo(7f * s, 4f * s)
            lineTo(17f * s, 4f * s)
            cubicTo(19.8f * s, 4f * s, 21f * s, 5.6f * s, 21f * s, 8f * s)
            lineTo(21f * s, 12.5f * s)
            cubicTo(21f * s, 15.4f * s, 19.8f * s, 17f * s, 17f * s, 17f * s)
            lineTo(11f * s, 17f * s)
            lineTo(6.4f * s, 20.6f * s)
            lineTo(6.8f * s, 16.4f * s)
            cubicTo(4.4f * s, 15.6f * s, 3f * s, 14.4f * s, 3f * s, 12.5f * s)
            lineTo(3f * s, 8f * s)
            cubicTo(3f * s, 5.6f * s, 4.2f * s, 4f * s, 7f * s, 4f * s)
            close()
        }
        if (filled) {
            drawPath(bubble, color)
            listOf(8f, 12f, 16f).forEach { x ->
                drawCircle(
                    color = Color.White,
                    radius = 1.25f * s,
                    center = Offset(x * s, 10.5f * s),
                )
            }
        } else {
            drawPath(bubble, color, style = Stroke(width = 1.9f * s))
            listOf(8f, 12f, 16f).forEach { x ->
                drawCircle(
                    color = color,
                    radius = 1.15f * s,
                    center = Offset(x * s, 10.5f * s),
                )
            }
        }
    }
}

/** 漫游：底部三角 + 上方同心弧（截图 airplay 式形态）。 */
@Composable
private fun RoamIcon(color: Color, size: Dp) {
    Canvas(modifier = Modifier.size(size)) {
        val s = this.size.minDimension / 24f
        listOf(4.2f, 7.4f, 10.6f).forEach { r ->
            drawArc(
                color = color,
                startAngle = -148f,
                sweepAngle = 116f,
                useCenter = false,
                topLeft = Offset((12f - r) * s, (16.5f - r) * s),
                size = Size(2 * r * s, 2 * r * s),
                style = Stroke(width = 1.9f * s, cap = StrokeCap.Round),
            )
        }
        val triangle = Path().apply {
            moveTo(12f * s, 14.2f * s)
            lineTo(16.4f * s, 20.4f * s)
            lineTo(7.6f * s, 20.4f * s)
            close()
        }
        drawPath(triangle, color)
    }
}

/** 音量：喇叭 + 两道声波弧。 */
@Composable
private fun VolumeIcon(color: Color, size: Dp) {
    Canvas(modifier = Modifier.size(size)) {
        val s = this.size.minDimension / 24f
        val speaker = Path().apply {
            moveTo(3.6f * s, 9.6f * s)
            lineTo(7.4f * s, 9.6f * s)
            lineTo(13f * s, 5.2f * s)
            lineTo(13f * s, 18.8f * s)
            lineTo(7.4f * s, 14.4f * s)
            lineTo(3.6f * s, 14.4f * s)
            close()
        }
        drawPath(speaker, color)
        listOf(3.4f, 6.2f).forEach { r ->
            drawArc(
                color = color,
                startAngle = -52f,
                sweepAngle = 104f,
                useCenter = false,
                topLeft = Offset((14.6f - r) * s, (12f - r) * s),
                size = Size(2 * r * s, 2 * r * s),
                style = Stroke(width = 1.9f * s, cap = StrokeCap.Round),
            )
        }
    }
}

/** 队列：list.bullet（圆点 + 横线）。 */
@Composable
private fun QueueListIcon(color: Color, size: Dp) {
    Canvas(modifier = Modifier.size(size)) {
        val s = this.size.minDimension / 24f
        listOf(6.4f, 12f, 17.6f).forEach { y ->
            drawCircle(color, radius = 1.5f * s, center = Offset(5.2f * s, y * s))
            drawLine(
                color = color,
                start = Offset(9.6f * s, y * s),
                end = Offset(20.6f * s, y * s),
                strokeWidth = 2.1f * s,
                cap = StrokeCap.Round,
            )
        }
    }
}

// ---------------------------------------------------------------------------
// 封面取色（手工采样，无 Palette 依赖；算法照 iOS ArtworkPalette）
// ---------------------------------------------------------------------------

private val FallbackColors: Pair<Color, Color> =
    Color(0xFF292933) to Color(0xFF17171F)

private val coverColorCache = ConcurrentHashMap<String, Pair<Color, Color>>()

/**
 * 下载封面 → 缩到 10x10 采样 → HSB 饱和度加权（weight = s * (1 - |b - 0.55|)）
 * 圆均值色相 → primary（亮度钳 0.32..0.5，上浅）/ secondary（色相 +0.06、
 * 亮度钳 0.12..0.26，下深）。IO 线程执行，结果按 URL 缓存（上限 200 条整清，
 * 同 iOS）；取不到用深灰蓝 fallback。注意 RemoteCover 有自己的图片缓存，
 * 这里会为取色再下一次封面（已采样解码，开销小）；协调者若要省流量可把
 * 两处缓存合并后把 Bitmap 传进来。
 */
@Composable
private fun rememberCoverColors(coverUrl: String?): Pair<Color, Color> {
    var colors by remember(coverUrl) {
        mutableStateOf(coverUrl?.let { coverColorCache[it] } ?: FallbackColors)
    }
    LaunchedEffect(coverUrl) {
        val url = coverUrl?.takeIf { it.isNotBlank() } ?: return@LaunchedEffect
        if (coverColorCache.containsKey(url)) {
            colors = coverColorCache.getValue(url)
            return@LaunchedEffect
        }
        val extracted = withContext(Dispatchers.IO) { extractCoverColors(url) }
        if (extracted != null) {
            if (coverColorCache.size > 200) coverColorCache.clear()
            coverColorCache[url] = extracted
            colors = extracted
        }
    }
    return colors
}

private fun extractCoverColors(url: String): Pair<Color, Color>? {
    val bitmap = loadCoverBitmapForColor(url) ?: return null
    val tiny = try {
        Bitmap.createScaledBitmap(bitmap, 10, 10, true)
    } catch (error: Exception) {
        return null
    }
    var sinSum = 0.0
    var cosSum = 0.0
    var satSum = 0.0
    var brightSum = 0.0
    var weightSum = 0.0
    val hsv = FloatArray(3)
    for (y in 0 until 10) {
        for (x in 0 until 10) {
            val pixel = tiny.getPixel(x, y)
            if (android.graphics.Color.alpha(pixel) <= 25) continue
            android.graphics.Color.colorToHSV(pixel, hsv)
            val hue = hsv[0] / 360.0
            val saturation = hsv[1].toDouble()
            val brightness = hsv[2].toDouble()
            val weight = maxOf(saturation * (1.0 - abs(brightness - 0.55)), 0.01)
            val angle = hue * 2.0 * Math.PI
            sinSum += sin(angle) * weight
            cosSum += cos(angle) * weight
            satSum += saturation * weight
            brightSum += brightness * weight
            weightSum += weight
        }
    }
    if (weightSum <= 0.0) return null
    var hue = atan2(sinSum, cosSum) / (2.0 * Math.PI)
    if (hue < 0) hue += 1.0
    val saturation = minOf(satSum / weightSum * 1.15, 0.72)
    val brightness = brightSum / weightSum
    val primary = Color(
        android.graphics.Color.HSVToColor(
            floatArrayOf(
                (hue * 360.0).toFloat(),
                saturation.toFloat(),
                brightness.coerceIn(0.32, 0.5).toFloat(),
            ),
        ),
    )
    val secondary = Color(
        android.graphics.Color.HSVToColor(
            floatArrayOf(
                (((hue + 0.06) % 1.0) * 360.0).toFloat(),
                minOf(saturation * 1.1, 0.8).toFloat(),
                (brightness * 0.5).coerceIn(0.12, 0.26).toFloat(),
            ),
        ),
    )
    return primary to secondary
}

private fun loadCoverBitmapForColor(url: String): Bitmap? {
    if (!url.startsWith("http://") && !url.startsWith("https://")) {
        val path = url.removePrefix("file://")
        return runCatching {
            val options = BitmapFactory.Options().apply { inSampleSize = 8 }
            BitmapFactory.decodeFile(path, options)
        }.getOrNull()
    }
    var connection: HttpURLConnection? = null
    return try {
        connection = (URL(normalizeCoverUrl(url)).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 10_000
            readTimeout = 15_000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", "Pinely Android")
        }
        if (connection.responseCode !in 200..299) return null
        val bytes = connection.inputStream.use { it.readBytes() }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        var sampleSize = 1
        while (bounds.outWidth / (sampleSize * 2) >= 64 &&
            bounds.outHeight / (sampleSize * 2) >= 64
        ) {
            sampleSize *= 2
        }
        val options = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    } catch (error: Exception) {
        null
    } finally {
        connection?.disconnect()
    }
}

// ---------------------------------------------------------------------------
// 专辑页浮层（点击封面打开专辑；协调者给了 onOpenAlbum 时走外部导航，
// 没给时播放页内打开这一页，三平台都取原平台专辑曲目）
// ---------------------------------------------------------------------------

private data class AlbumPageData(
    val name: String,
    val coverUrl: String?,
    val tracks: List<Track>,
)

/**
 * Album tracks from the track's own platform. NetEase needs the album id
 * first (the shared [Track] model carries only the album name): song
 * detail → `al.id` → `/v1/album/<id>` (iOS `NeteaseAPI.album`). QQ uses
 * the cached albumMid (completed via song detail, then album search).
 * Soda has no unsigned album-detail endpoint; its client searches the
 * album title and keeps rows actually on it. Throws with a plain
 * sentence when the album cannot be opened.
 */
private suspend fun loadAlbumPage(
    context: android.content.Context,
    track: Track,
): AlbumPageData = withContext(Dispatchers.IO) {
    when (track.platform) {
        MusicPlatform.NETEASE -> {
            val id = track.id.toLongOrNull()
                ?: throw IllegalStateException("这首歌没有专辑信息")
            val web = NeteaseWebClient(context)
            val detail = web.weapi(
                "/v3/song/detail",
                mapOf("c" to "[{\"id\":$id}]"),
            )
            val song = detail.optJSONArray("songs")?.optJSONObject(0)
            val albumObj = song?.optJSONObject("al")
                ?: song?.optJSONObject("album")
            val albumId = albumObj?.optLong("id", 0L) ?: 0L
            if (albumId <= 0L) {
                throw IllegalStateException("这首歌没有专辑信息")
            }
            val response = web.weapi("/v1/album/$albumId")
            val album = response.optJSONObject("album")
            val tracks = NeteaseTrackJson.parseArray(
                response.optJSONArray("songs"),
            )
            if (tracks.isEmpty()) {
                throw IllegalStateException("专辑暂时打不开，请稍后再试")
            }
            AlbumPageData(
                name = album?.optString("name")?.takeIf { it.isNotBlank() }
                    ?: track.album,
                coverUrl = album?.optString("picUrl")
                    ?.takeIf { it.isNotBlank() } ?: track.coverUrl,
                tracks = tracks,
            )
        }
        MusicPlatform.QQ -> {
            val client = QQPlatformClientImpl(context)
            var albumMid = client.api.meta(track.id)?.albumMid
            if (albumMid.isNullOrBlank()) {
                runCatching { client.api.songDetail(track.id) }
                albumMid = client.api.meta(track.id)?.albumMid
            }
            if (albumMid.isNullOrBlank() && track.album.isNotBlank()) {
                albumMid = runCatching {
                    client.searchCategory(track.album, QQSearchCategory.ALBUMS).albums
                        .firstOrNull { it.name == track.album }
                        ?.id?.removePrefix("album:")
                }.getOrNull()
            }
            val mid = albumMid?.takeIf { it.isNotBlank() }
                ?: throw IllegalStateException("这首歌没有专辑信息")
            val detail = client.albumDetail(mid)
            if (detail.tracks.isEmpty()) {
                throw IllegalStateException("专辑暂时打不开，请稍后再试")
            }
            AlbumPageData(
                name = detail.playlist.name.ifBlank { track.album },
                coverUrl = detail.playlist.coverUrl ?: track.coverUrl,
                tracks = detail.tracks,
            )
        }
        MusicPlatform.SODA -> {
            val client = SodaPlatformClientImpl(context)
            val albumId = SodaTrackMeta.of(track.id).albumId
            val playlist = Playlist(
                id = albumId?.let { "album:$it" } ?: "album:search",
                platform = MusicPlatform.SODA,
                name = track.album,
                coverUrl = track.coverUrl,
            )
            val (summary, tracks) = client.playlistDetail(playlist)
            if (tracks.isEmpty()) {
                throw IllegalStateException("专辑暂时打不开，请稍后再试")
            }
            AlbumPageData(
                name = summary.name.ifBlank { track.album },
                coverUrl = summary.coverUrl ?: track.coverUrl,
                tracks = tracks,
            )
        }
    }
}

@Composable
private fun AlbumOverlay(
    albumTrack: Track,
    data: AlbumPageData?,
    loading: Boolean,
    error: String?,
    currentKey: String,
    onClose: () -> Unit,
    onPlayTrack: (List<Track>, Int) -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(Color(0xFF101014))
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(CircleShape)
                    .clickable(onClick = onClose)
                    .semantics { contentDescription = t("返回播放页") },
                contentAlignment = Alignment.Center,
            ) {
                PinelyIcon(
                    glyph = PinelyGlyph.ChevronLeft,
                    color = Color.White.copy(alpha = 0.9f),
                    size = 22.dp,
                )
            }
            Text(
                text = data?.name ?: albumTrack.album,
                fontSize = 17.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
        }
        when {
            loading -> Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentAlignment = Alignment.Center,
            ) {
                CircularProgressIndicator(
                    modifier = Modifier.size(30.dp),
                    strokeWidth = 3.dp,
                    color = Color.White.copy(alpha = 0.85f),
                )
            }
            error != null || data == null -> Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .padding(horizontal = 32.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = error ?: "专辑暂时打不开，请稍后再试",
                    fontSize = 15.sp,
                    color = Color.White.copy(alpha = 0.7f),
                    textAlign = TextAlign.Center,
                )
            }
            else -> LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentPadding = PaddingValues(bottom = 24.dp),
            ) {
                item {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 32.dp, vertical = 12.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        RemoteCover(
                            url = data.coverUrl,
                            modifier = Modifier.size(190.dp),
                            cornerRadius = 18.dp,
                            shadowElevation = 16.dp,
                        )
                        Spacer(Modifier.height(16.dp))
                        Text(
                            text = data.name,
                            fontSize = 20.sp,
                            fontWeight = FontWeight.Bold,
                            color = Color.White,
                            textAlign = TextAlign.Center,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Spacer(Modifier.height(5.dp))
                        Text(
                            text = listOf(
                                albumTrack.artists,
                                "${data.tracks.size} 首",
                            ).filter { it.isNotBlank() }.joinToString(" · "),
                            fontSize = 13.5.sp,
                            color = Color.White.copy(alpha = 0.62f),
                            textAlign = TextAlign.Center,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                itemsIndexed(
                    data.tracks,
                    key = { index, item -> "album-$index-${item.key}" },
                ) { index, item ->
                    val isCurrent = item.key == currentKey
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onPlayTrack(data.tracks, index) }
                            .padding(horizontal = 24.dp, vertical = 11.dp)
                            .semantics {
                                contentDescription =
                                    "播放${item.title.ifBlank { "未知歌曲" }}"
                            },
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(
                            modifier = Modifier.width(30.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            if (isCurrent) {
                                PinelyIcon(
                                    glyph = PinelyGlyph.MusicNote,
                                    color = Color.White,
                                    size = 17.dp,
                                )
                            } else {
                                Text(
                                    text = "${index + 1}",
                                    fontSize = 14.sp,
                                    color = Color.White.copy(alpha = 0.45f),
                                )
                            }
                        }
                        Spacer(Modifier.width(10.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = item.title.ifBlank { "未知歌曲" },
                                fontSize = 16.sp,
                                fontWeight = if (isCurrent) {
                                    FontWeight.Bold
                                } else {
                                    FontWeight.Medium
                                },
                                color = Color.White.copy(
                                    alpha = if (item.grey) 0.5f else 1f,
                                ),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (item.artists.isNotBlank()) {
                                Spacer(Modifier.height(2.dp))
                                Text(
                                    text = item.artists,
                                    fontSize = 13.sp,
                                    color = Color.White.copy(alpha = 0.55f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        if (item.durationMs > 0) {
                            Text(
                                text = formatDuration(item.durationMs),
                                fontSize = 12.5.sp,
                                color = Color.White.copy(alpha = 0.45f),
                            )
                        }
                    }
                }
            }
        }
    }
}
