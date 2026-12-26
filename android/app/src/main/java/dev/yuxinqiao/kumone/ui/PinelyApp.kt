package dev.yuxinqiao.kumone.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.yuxinqiao.kumone.core.FfiPlaylistSummary
import dev.yuxinqiao.kumone.core.FfiSearchTrack
import dev.yuxinqiao.kumone.core.FfiUserProfile
import dev.yuxinqiao.kumone.data.AccountSlot
import dev.yuxinqiao.kumone.data.AppSettings
import dev.yuxinqiao.kumone.data.NowPlayingMode
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.AudioSourceItem
import dev.yuxinqiao.kumone.data.LocalStore
import dev.yuxinqiao.kumone.data.LyricLine
import dev.yuxinqiao.kumone.data.MembershipBadgeInfo
import dev.yuxinqiao.kumone.data.MembershipKind
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.AudioSources
import dev.yuxinqiao.kumone.data.NeteaseRepository
import dev.yuxinqiao.kumone.data.NoFullStreamException
import dev.yuxinqiao.kumone.data.NotConnectedException
import dev.yuxinqiao.kumone.data.PlatformClient
import dev.yuxinqiao.kumone.data.PlatformClients
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.QrLoginSession
import dev.yuxinqiao.kumone.data.Track
import dev.yuxinqiao.kumone.data.userFacingMessage
import dev.yuxinqiao.kumone.data.netease.NeteaseRoamingMode
import dev.yuxinqiao.kumone.data.netease.NeteaseToplist
import dev.yuxinqiao.kumone.data.netease.NeteaseRoamingProvider
import dev.yuxinqiao.kumone.data.netease.NeteaseTrackJson
import dev.yuxinqiao.kumone.data.netease.NeteaseWebClient
import dev.yuxinqiao.kumone.data.netease.RoamingBatchProvider
import dev.yuxinqiao.kumone.data.netease.RoamingEngine
import dev.yuxinqiao.kumone.data.netease.RoamingMode
import dev.yuxinqiao.kumone.data.plugins.AudioSourceScheduler
import dev.yuxinqiao.kumone.data.plugins.AudioSourceStore
import dev.yuxinqiao.kumone.data.plugins.LambdaGreySource
import dev.yuxinqiao.kumone.data.plugins.PluginAudioSources
import dev.yuxinqiao.kumone.data.plugins.PluginCapability
import dev.yuxinqiao.kumone.data.plugins.PluginManager
import dev.yuxinqiao.kumone.data.plugins.PluginQuality
import dev.yuxinqiao.kumone.data.plugins.PluginRuntime
import dev.yuxinqiao.kumone.data.qq.QQArtist
import dev.yuxinqiao.kumone.data.qq.QQMembership
import dev.yuxinqiao.kumone.data.qq.QQSearchCategory
import dev.yuxinqiao.kumone.data.qq.QQPlatformClientImpl
import dev.yuxinqiao.kumone.data.soda.SodaArtist
import dev.yuxinqiao.kumone.data.soda.SodaPlatformClientImpl
import dev.yuxinqiao.kumone.data.soda.SodaSearchCategory
import dev.yuxinqiao.kumone.playback.PlayerEngine
import dev.yuxinqiao.kumone.ui.pages.AccountsPage
import dev.yuxinqiao.kumone.ui.pages.AudioSourcesPage
import dev.yuxinqiao.kumone.ui.pages.CommentsPage
import dev.yuxinqiao.kumone.ui.pages.CrossPlatformPage
import dev.yuxinqiao.kumone.ui.pages.DownloadedPage
import dev.yuxinqiao.kumone.ui.pages.ImmersivePlayerScreen
import dev.yuxinqiao.kumone.ui.pages.LibraryData
import dev.yuxinqiao.kumone.ui.pages.LibraryPage
import dev.yuxinqiao.kumone.ui.pages.LikedSongsPage
import dev.yuxinqiao.kumone.ui.pages.ListeningReportPage
import dev.yuxinqiao.kumone.ui.pages.LocalMusicPage
import dev.yuxinqiao.kumone.ui.pages.LocalPlaylistsPage
import dev.yuxinqiao.kumone.ui.pages.OnboardingPage
import dev.yuxinqiao.kumone.ui.pages.PlayerInteractionBar
import dev.yuxinqiao.kumone.ui.pages.PlayerMoreMenu
import dev.yuxinqiao.kumone.ui.pages.PluginsPage
import dev.yuxinqiao.kumone.ui.pages.QQBrowsePage
import dev.yuxinqiao.kumone.ui.pages.RecentPlaysPage
import dev.yuxinqiao.kumone.ui.pages.SLEEP_TIMER_END_OF_TRACK
import dev.yuxinqiao.kumone.ui.pages.SettingsPage
import dev.yuxinqiao.kumone.ui.pages.SodaScenesPage
import dev.yuxinqiao.kumone.ui.pages.SourceSwitchBanner
import dev.yuxinqiao.kumone.ui.pages.VinylDisc
import dev.yuxinqiao.kumone.ui.pages.loadExploreCategories
import dev.yuxinqiao.kumone.ui.pages.loadExplorePlaylists
import dev.yuxinqiao.kumone.playback.RepeatMode
import java.util.Calendar
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * Pinely Android main UI, rebuilt against the iOS v0.1.7 screenshots:
 * four tabs （推荐/精选/漫游/我的） in a floating glass capsule, search as a
 * separate round button (not a tab), glass mini player floating above the
 * tab bar. Navigation is a local state machine (no navigation library).
 *
 * Playback/lyrics/search go through [PlatformClients] dispatch (original
 * platform first, never a preview); platforms whose data layer is still
 * landing throw [NotConnectedException] and the UI says so plainly instead
 * of faking success.
 */

/** Bottom space every scrollable page leaves for the floating glass bars. */
private val BottomBarSpace = 124.dp

private enum class PinelyTab(val label: String, val glyph: PinelyGlyph) {
    Recommend("推荐", PinelyGlyph.Home),
    Explore("精选", PinelyGlyph.Grid),
    Roam("漫游", PinelyGlyph.Roam),
    Mine("我的", PinelyGlyph.Person),
}

private enum class TrackListKind { Favorites, Daily, Recent, CrossPlatform }

private enum class SubPage {
    Settings, Accounts, Plugins, AudioSources, Downloaded, Library,
    LocalMusic, Report, LocalPlaylists, Recent, QQBrowse, SodaScenes,
    CrossPlatform,
}

private data class TrackListRoute(val title: String, val kind: TrackListKind)

/** 漫游模式 per platform, named the way each platform names them (iOS Roaming.swift). */
private fun roamModes(platform: MusicPlatform): List<String> = when (platform) {
    MusicPlatform.NETEASE -> listOf("默认模式", "熟悉模式", "探索模式")
    MusicPlatform.QQ -> listOf("默认模式") // QQ 无漫游，不会选中
    MusicPlatform.SODA -> listOf(
        "默认模式", "熟悉模式", "新鲜模式", "DJ模式", "深夜 EMO", "驾车",
        "抖音漫游", "Chill 放松", "助眠模式", "怀旧老歌", "失恋必听",
        "打游戏", "快乐时光", "洗澡", "通勤必听", "动感健身", "电音",
        "好运", "图书馆", "粤语", "躺平",
    )
}

/** Everything sub-screens need, rebuilt each recomposition with fresh values. */
private class PinelyEnv(
    val repository: NeteaseRepository,
    val clients: Map<MusicPlatform, PlatformClient>,
    val roamingEngine: RoamingEngine,
    val pluginManager: PluginManager,
    val pluginRuntime: PluginRuntime,
    val settings: AppSettings,
    val store: LocalStore,
    val engine: PlayerEngine,
    val loggedIn: Boolean,
    val profile: FfiUserProfile?,
    val accountSlots: List<AccountSlot>,
    val dailyTracks: List<Track>,
    val recommended: List<Playlist>,
    val personalized: List<Playlist>,
    val userPlaylists: List<Playlist>,
    val homeLoading: Boolean,
    val homeError: String?,
    val exploreError: String?,
    val favoriteKeys: Set<String>,
    val currentKey: String?,
    val loadingKey: String?,
    val commonPlatform: MusicPlatform,
    val roamPlatform: MusicPlatform,
    val roamMode: String,
    val setRoamPlatform: (MusicPlatform) -> Unit,
    val setRoamMode: (String) -> Unit,
    val play: (List<Track>, Int) -> Unit,
    val toggleFavorite: (Track) -> Unit,
    val openPlaylist: (Playlist) -> Unit,
    val openTrackList: (TrackListRoute) -> Unit,
    val openRoam: () -> Unit,
    val login: () -> Unit,
    val logout: () -> Unit,
    val message: (String) -> Unit,
    val openSettings: () -> Unit,
    val openAccounts: () -> Unit,
    val openSubPage: (SubPage) -> Unit,
    val openComments: (Track) -> Unit,
    val switchSource: (Track, MusicPlatform) -> Unit,
    val accountsChanged: () -> Unit,
    val commonPlatformChanged: () -> Unit,
    val refresh: () -> Unit,
)

private fun FfiSearchTrack.toTrack(): Track = Track(
    id = id.toString(),
    platform = MusicPlatform.NETEASE,
    title = name,
    artists = artistNames,
    album = albumName,
    coverUrl = albumPicUrl,
    durationMs = durationMs,
    subtitle = subtitle,
)

private fun FfiPlaylistSummary.toPlaylist(): Playlist = Playlist(
    id = id.toString(),
    platform = MusicPlatform.NETEASE,
    name = name,
    coverUrl = coverImgUrl,
    trackCount = trackCount,
    playCount = playCount,
)

/**
 * Turns any failure into a plain-language sentence for the screen.
 * The raw error (decoder text, HTTP codes) goes to the log only.
 */
private fun humanError(fallback: String, error: Throwable?): String {
    // Into RunLog, not just logcat: this is the funnel most UI failures
    // pass through （首页/搜索/歌单/登录）, and logcat-only meant the
    // 运行日志 page never saw them. Throttled by fallback text because
    // retry loops (QR-login polling) call this every 1.5 s.
    if (error != null) {
        RunLog.logThrottled(RunLog.Level.WARN, "ui", fallback, fallback, error)
    }
    return fallback
}

@Composable
fun PinelyApp(settings: AppSettings) {
    // In-app language (iOS AppLanguage): follow the persisted choice;
    // t() reads I18n.current, so switching re-localizes in place.
    SideEffect { I18n.sync(settings) }
    val context = LocalContext.current
    val repository = remember { NeteaseRepository(context) }
    val store = remember { LocalStore(context) }
    // Process-wide engine: Activity recreation (rotation, dark-mode or
    // font-scale change — no configChanges in the manifest) must not
    // spawn a fresh engine with an empty queue while PlaybackService
    // keeps playing; that left currentTrack null and the mini player
    // gone mid-song. Reuse the live instance (release() clears it).
    val engine = remember { PlayerEngine.activeInstance ?: PlayerEngine(context) }
    val clients = remember { PlatformClients.create(context, repository) }
    // Plugin runtime (lx protocol, QuickJS): manager seeds the bundled
    // Pinely aggregate source on first run; rows sync into 查看音源 via LocalStore adapter.
    val pluginRuntimeRef = remember { arrayOfNulls<PluginRuntime>(1) }
    val pluginManager = remember {
        val adapter = object : AudioSourceStore {
            override fun audioSources(): List<AudioSourceItem> = store.audioSources()
            override fun saveAudioSources(items: List<AudioSourceItem>) =
                store.saveAudioSources(items)
        }
        PluginManager(
            context,
            onPluginsChanged = { plugins ->
                runCatching { PluginAudioSources.sync(adapter, plugins) }
                    .onFailure { RunLog.warn("plugin", "插件音源行同步失败", it) }
            },
            onInvalidate = { id -> pluginRuntimeRef[0]?.invalidate(id) },
            logger = { level, message -> RunLog.log(level, "plugin", message) },
        )
    }
    val pluginRuntime = remember {
        PluginRuntime(
            scriptProvider = { pluginManager.scriptSource(it) },
            logger = { level, message -> RunLog.log(level, "plugin", message) },
        ).also { pluginRuntimeRef[0] = it }
    }
    // The scheduler previously got no logger at all, so every 音源失败/
    // 试听跳过/超时/全部失败跳歌 record was dropped on the floor.
    val audioSourceScheduler = remember {
        AudioSourceScheduler(
            logger = { level, message -> RunLog.log(level, "source", message) },
        )
    }
    // Roaming: 网易云/汽水 only, 网易云 default (iOS screenshot default).
    val roamingEngine = remember {
        val web = NeteaseWebClient(context)
        val neteaseProvider = NeteaseRoamingProvider(web)
        val soda = clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
        RoamingEngine(
            providers = mapOf(
                MusicPlatform.NETEASE to neteaseProvider,
                MusicPlatform.SODA to RoamingBatchProvider { mode ->
                    val sodaMode = (mode as? RoamingMode.Soda)?.mode
                    if (soda == null || sodaMode == null) {
                        emptyList()
                    } else {
                        // data/soda has its own SodaRoamingMode enum; map by title.
                        val mapped = dev.yuxinqiao.kumone.data.soda.SodaRoamingMode.entries
                            .firstOrNull { it.title == sodaMode.title }
                        if (mapped == null) emptyList() else soda.roamingTracks(mapped)
                    }
                },
            ),
            neteaseTrash = neteaseProvider::trash,
        )
    }
    val scope = rememberCoroutineScope()
    // 漫游平台/模式 are UI state; persisted here until the data layer owns them.
    val uiPrefs = remember {
        context.applicationContext.getSharedPreferences("pinely-ui", 0)
    }

    var tab by remember { mutableStateOf(PinelyTab.Recommend) }
    var detailPlaylist by remember { mutableStateOf<Playlist?>(null) }
    var trackListRoute by remember { mutableStateOf<TrackListRoute?>(null) }
    var subPage by remember { mutableStateOf<SubPage?>(null) }
    var showSearch by remember { mutableStateOf(false) }
    var commentsTrack by remember { mutableStateOf<Track?>(null) }
    var sourceBanner by remember { mutableStateOf<String?>(null) }
    var sleepMinutes by remember { mutableIntStateOf(0) }
    var updateInfo by remember { mutableStateOf<Pair<String, String>?>(null) }
    // rememberSaveable：Manifest 没声明 configChanges，旋转会重建
    // Activity；普通 remember 会把播放页关掉、横屏播放页永远进不去
    // （只能先横屏再点迷你条）。存下来旋转后仍停在播放页。
    var playerExpanded by rememberSaveable { mutableStateOf(false) }
    var loginVisible by remember { mutableStateOf(false) }

    var loggedIn by remember { mutableStateOf(repository.isLoggedIn()) }
    var refreshVersion by remember { mutableIntStateOf(0) }
    var favoritesVersion by remember { mutableIntStateOf(0) }
    var accountsVersion by remember { mutableIntStateOf(0) }
    var commonVersion by remember { mutableIntStateOf(0) }
    var profile by remember { mutableStateOf<FfiUserProfile?>(null) }
    var dailyTracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var recommended by remember { mutableStateOf<List<Playlist>>(emptyList()) }
    var personalized by remember { mutableStateOf<List<Playlist>>(emptyList()) }
    var userPlaylists by remember { mutableStateOf<List<Playlist>>(emptyList()) }
    var homeLoading by remember { mutableStateOf(false) }
    var homeError by remember { mutableStateOf<String?>(null) }
    var exploreError by remember { mutableStateOf<String?>(null) }
    var loadingKey by remember { mutableStateOf<String?>(null) }
    var lyrics by remember { mutableStateOf<List<LyricLine>>(emptyList()) }
    var lyricsKey by remember { mutableStateOf<String?>(null) }
    var lyricsLoading by remember { mutableStateOf(false) }
    // First launch: full-screen onboarding until seen (iOS IOSMainWindow).
    var showOnboarding by remember {
        mutableStateOf(!settings.hasSeenOnboarding)
    }
    var banner by remember { mutableStateOf<String?>(null) }
    var roamPlatform by remember {
        mutableStateOf(
            runCatching {
                MusicPlatform.valueOf(
                    uiPrefs.getString("roam_platform", MusicPlatform.NETEASE.name)
                        ?: MusicPlatform.NETEASE.name,
                )
            }.getOrDefault(MusicPlatform.NETEASE).let {
                if (it == MusicPlatform.QQ) MusicPlatform.NETEASE else it
            },
        )
    }
    var roamMode by remember {
        mutableStateOf(uiPrefs.getString("roam_mode_${roamPlatform.name}", "默认模式") ?: "默认模式")
    }

    // PlayerEngine state may not be Compose-backed; a light tick keeps the
    // mini player / player page / current-row highlight in sync regardless.
    var tick by remember { mutableLongStateOf(0L) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(500L)
            tick += 1L
        }
    }
    // Reading tick subscribes this composition to the 500ms refresh above.
    val tickValue = tick
    if (tickValue < 0L) return

    // 主界面环境色 follows the exact current track's artwork.
    LaunchedEffect(engine.currentTrack?.coverUrl) {
        MainWindowAmbientState.coverUrl = engine.currentTrack?.coverUrl
    }

    fun showMessage(text: String) {
        banner = text
    }

    LaunchedEffect(banner) {
        if (banner != null) {
            delay(3_500L)
            banner = null
        }
    }

    SideEffect {
        engine.resolver = resolver@{ track ->
            // Local files and finished downloads play offline first.
            if (track.id.startsWith("content://") || track.id.startsWith("file://")) {
                RunLog.info("player", "本地文件播放：《${track.title}》")
                return@resolver track.id
            }
            if (settings.enableAudioCache) {
                LibraryData.downloads(context).localUri(track)?.let {
                    RunLog.info("player", "已下载文件播放：《${track.title}》")
                    return@resolver it.toString()
                }
            }
            val client = clients[track.platform]
            if (client == null) {
                RunLog.error(
                    "player",
                    "${track.platform.displayName}暂未接通，无法播放《${track.title}》",
                )
                throw NotConnectedException(t("%@暂未接通", t(track.platform.displayName)))
            }
            try {
                client.resolvePlayableUrl(track)
            } catch (originalError: Exception) {
                // Original platform exhausted (grey / no VIP / 风控）:
                // warn here, then the 查看音源 walk below logs each
                // source it tries and skips.
                RunLog.warn(
                    "source",
                    "原平台解析失败（${track.platform.displayName}）：《${track.title}》",
                    originalError,
                )
                // 原平台优先：only a confirmed no-full-stream verdict
                // （网易云各音质均试听/无链接） may leave the platform.
                // Network / login / 风控 failures stay on 网易云 and
                // surface as-is instead of乱切音源.
                if (track.platform == MusicPlatform.NETEASE &&
                    originalError !is NoFullStreamException
                ) {
                    RunLog.error(
                        "source",
                        "网易云取流失败（非确认无整曲），不切换音源：《${track.title}》",
                        originalError,
                    )
                    throw originalError
                }
                if (!settings.enableUnblock) {
                    RunLog.error(
                        "source",
                        "灰色歌曲解锁未开启，跳过歌曲《${track.title}》",
                    )
                    throw originalError
                }
                RunLog.info("source", "开始按查看音源顺序匹配：《${track.title}》")
                // Grey / no-VIP / original platform exhausted: walk the
                // 查看音源 order (plugins + other platforms), never preview.
                val providers = (if (settings.enablePluginAudioSources) {
                    AudioSourceScheduler.pluginProviders(pluginManager, pluginRuntime)
                } else {
                    emptyMap()
                }) + mapOf(
                    "builtin:qqmusic" to LambdaGreySource("builtin:qqmusic", "QQ音乐") { t, _ ->
                        if (t.platform == MusicPlatform.QQ) null
                        else runCatching {
                            val client = clients[MusicPlatform.QQ]
                            var url: String? = null
                            for (candidate in client?.search("${t.title} ${t.artists}")
                                ?.filter { it.title == t.title }?.take(3).orEmpty()) {
                                url = runCatching { client?.resolvePlayableUrl(candidate) }
                                    .getOrNull()
                                if (url != null) break
                            }
                            url
                        }.onFailure {
                            RunLog.warn("source", "QQ音乐同名匹配失败：《${t.title}》", it)
                        }.getOrNull()
                    },
                    "builtin:qishui" to LambdaGreySource("builtin:qishui", "汽水音乐") { t, _ ->
                        if (t.platform == MusicPlatform.SODA) null
                        else runCatching {
                            val client = clients[MusicPlatform.SODA]
                            var url: String? = null
                            for (candidate in client?.search("${t.title} ${t.artists}")
                                ?.filter { it.title == t.title }?.take(3).orEmpty()) {
                                url = runCatching { client?.resolvePlayableUrl(candidate) }
                                    .getOrNull()
                                if (url != null) break
                            }
                            url
                        }.onFailure {
                            RunLog.warn("source", "汽水音乐同名匹配失败：《${t.title}》", it)
                        }.getOrNull()
                    },
                    // pyncmd / 酷狗酷我 used to run serially inside the
                    // NetEase resolve (delaying this whole walk) while
                    // their 查看音源 rows had no provider here and were
                    // skipped by the scheduler. Now parallel legs.
                    "builtin:pyncmd" to LambdaGreySource("builtin:pyncmd", "pyncmd") { t, _ ->
                        repository.pyncmdUrl(t)
                    },
                    AudioSources.KUGOU_KUWO_ID to LambdaGreySource(
                        AudioSources.KUGOU_KUWO_ID, "酷狗 / 酷我",
                    ) { t, _ ->
                        repository.kugouKuwoUrl(t)
                    },
                )
                val resolved = try {
                    audioSourceScheduler.resolve(
                        track = track,
                        quality = PluginQuality.LOSSLESS,
                        order = store.audioSources(),
                        providers = providers,
                        onSourceSwitch = { row ->
                            sourceBanner = row.name
                            engine.notifySourceMatching(row.name)
                            RunLog.info("source", "已切换到${row.name}音源")
                        },
                    )
                } finally {
                    engine.notifySourceMatching(null)
                }
                if (resolved != null) {
                    engine.reportCurrentSource(resolved.displayName)
                }
                resolved?.url ?: throw originalError
            }
        }
        engine.onTrackStarted = { track ->
            RunLog.info("player", "播放：${track.title} - ${track.artists}（${track.platform.displayName}）")
            store.recordRecent(track)
            LibraryData.recent(context).record(track)
            if (track.durationMs > 0) {
                LibraryData.stats(context)
                    .record(track, (track.durationMs / 1000L).toInt().coerceAtLeast(1))
            }
            // Play reporting per original platform (iOS PlaybackReporter).
            scope.launch {
                runCatching {
                    when (val c = clients[track.platform]) {
                        is QQPlatformClientImpl -> c.reportPlayStart(track)
                        is SodaPlatformClientImpl -> c.reportPlayStart(track)
                        else -> Unit
                    }
                }.onFailure {
                    RunLog.warn(
                        "player",
                        "播放上报失败（${track.platform.displayName}）：《${track.title}》",
                        it,
                    )
                }
            }
            store.saveQueue(engine.queue, engine.currentIndex)
            lyrics = emptyList()
            lyricsKey = track.key
            lyricsLoading = true
            val client = clients[track.platform]
            if (client != null) {
                scope.launch {
                    // Original-platform lyrics only (iOS Beta36 rule).
                    val lines = runCatching { client.lyrics(track) }
                        .onFailure {
                            RunLog.warn(
                                "lyrics",
                                "歌词加载失败（${track.platform.displayName}）：《${track.title}》",
                                it,
                            )
                        }
                        .getOrDefault(emptyList())
                    if (lyricsKey == track.key) {
                        lyrics = lines
                        lyricsLoading = false
                    }
                }
            } else {
                lyricsLoading = false
            }
        }
        engine.onTrackFinished = { track, seconds ->
            // Duration+count settlement per original platform.
            // QQ/Soda reporters enqueue to a persistent outbox first,
            // so a failed upload retries on the next play instead of
            // being lost; failures surface as WARN, never silent.
            scope.launch {
                runCatching {
                    when (val c = clients[track.platform]) {
                        is QQPlatformClientImpl ->
                            c.reportPlayFinish(track, seconds)
                        is SodaPlatformClientImpl ->
                            c.reportPlayFinish(track, seconds)
                        else -> Unit
                    }
                }.onFailure {
                    RunLog.warn(
                        "player",
                        "播放时长上报失败（${track.platform.displayName}）：" +
                            "《${track.title}》${seconds}秒，已进重试队列",
                        it,
                    )
                }
            }
        }
        engine.onError = { text ->
            // No log here: PlayerEngine already records the failure
            // (with error code / skip target) in RunLog; logging again
            // in the callback would double every playback error.
            showMessage(t("这首歌暂时播不了，已为你跳过"))
        }
    }

    LaunchedEffect(refreshVersion) {
        homeLoading = true
        homeError = null
        exploreError = null
        if (loggedIn) {
            val accountResult = runCatching { repository.account() }
            profile = accountResult.getOrNull()
            if (accountResult.isFailure) {
                homeError = humanError(
                    t("账号信息加载失败，请稍后重试"),
                    accountResult.exceptionOrNull(),
                )
            }
            val dailyResult = runCatching { repository.dailySongs() }
            dailyTracks = dailyResult.getOrDefault(emptyList()).map { it.toTrack() }
            if (dailyResult.isFailure && homeError == null) {
                homeError = humanError(t("每日推荐加载失败，请稍后重试"), dailyResult.exceptionOrNull())
            }
            recommended = runCatching { repository.recommendedPlaylists() }
                .onFailure {
                    RunLog.warn("netease", "网易云推荐歌单加载失败，改用个性化推荐", it)
                }
                .getOrElse {
                    runCatching { repository.personalizedPlaylists() }
                        .onFailure {
                            RunLog.warn("netease", "网易云个性化推荐也加载失败", it)
                        }
                        .getOrDefault(emptyList())
                }
                .map { it.toPlaylist() }
            val uid = profile?.userId
            userPlaylists = if (uid != null && uid > 0) {
                runCatching { repository.userPlaylists(uid) }
                    .onFailure {
                        RunLog.warn("netease", "网易云我的歌单加载失败", it)
                    }
                    .getOrDefault(emptyList())
                    .map { it.toPlaylist() }
            } else {
                emptyList()
            }
        } else {
            profile = null
            dailyTracks = emptyList()
            userPlaylists = emptyList()
            val result = runCatching { repository.personalizedPlaylists() }
            recommended = result.getOrDefault(emptyList()).map { it.toPlaylist() }
            if (result.isFailure) {
                homeError = humanError(t("推荐歌单加载失败，请稍后重试"), result.exceptionOrNull())
            }
        }
        val exploreResult = runCatching { repository.personalizedPlaylists(limit = 24) }
        personalized = exploreResult.getOrDefault(emptyList()).map { it.toPlaylist() }
        if (exploreResult.isFailure) {
            exploreError = humanError(t("精选歌单加载失败，请稍后重试"), exploreResult.exceptionOrNull())
        }
        homeLoading = false
        RunLog.info(
            "netease",
            "首页加载完成：每日推荐 ${dailyTracks.size} 首，" +
                "推荐歌单 ${recommended.size} 个，我的歌单 ${userPlaylists.size} 个",
        )
    }

    fun playTracks(tracks: List<Track>, index: Int) {
        if (tracks.isEmpty() || index !in tracks.indices) return
        loadingKey = tracks[index].key
        scope.launch {
            try {
                engine.playQueue(tracks, index)
            } catch (error: Exception) {
                if (error is NotConnectedException) {
                    RunLog.warn("player", "播放失败：${error.message}", error)
                }
                showMessage(
                    if (error is NotConnectedException) {
                        error.message ?: t("该平台暂未接通")
                    } else {
                        humanError(t("播放失败，请稍后重试"), error)
                    },
                )
            } finally {
                loadingKey = null
            }
        }
    }

    fun handleLoginSuccess(nickname: String?, avatarUrl: String?) {
        loggedIn = true
        loginVisible = false
        scope.launch {
            val account = runCatching { repository.account() }
                .onFailure {
                    RunLog.warn("login", "网易云登录成功但账号信息获取失败", it)
                }
                .getOrNull()
            val slotId = account?.userId?.takeIf { it > 0 }?.toString() ?: "netease-main"
            val existing = store.accountSlots(MusicPlatform.NETEASE)
                .firstOrNull { it.id == slotId }
            store.upsertAccountSlot(
                AccountSlot(
                    id = slotId,
                    platform = MusicPlatform.NETEASE,
                    nickname = account?.nickname ?: nickname ?: t("网易云账号"),
                    avatarUrl = account?.avatarUrl ?: avatarUrl,
                    customNickname = existing?.customNickname,
                    customAvatarUri = existing?.customAvatarUri,
                    active = true,
                ),
            )
            store.setActiveAccount(slotId, MusicPlatform.NETEASE)
            accountsVersion += 1
            refreshVersion += 1
            RunLog.info("login", "网易云登录成功")
            showMessage(t("网易云登录成功"))
        }
    }

    fun clearSubPages() {
        detailPlaylist = null
        trackListRoute = null
        subPage = null
        showSearch = false
        commentsTrack = null
    }

    fun checkUpdate(manual: Boolean) {
        scope.launch {
            val latest = runCatching { repository.latestRelease() }
                .onFailure {
                    RunLog.logThrottled(
                        RunLog.Level.WARN, "app", "check-update", "检查更新失败", it,
                    )
                }
                .getOrNull()
            val version = latest?.version.orEmpty()
                .removePrefix("android-v").removePrefix("v")
            if (version.isNotBlank() && version != "0.1.1-Beta1" &&
                latest?.version.orEmpty().startsWith("android-v")
            ) {
                updateInfo = version to (latest?.url ?: "")
            } else if (manual) {
                showMessage(t("已是最新版本"))
            }
        }
    }

    LaunchedEffect(Unit) {
        // iOS: don't stack the update sheet over first-launch onboarding.
        if (settings.autoCheckUpdates && settings.hasSeenOnboarding) {
            checkUpdate(manual = false)
        }
    }
    LaunchedEffect(sourceBanner) {
        if (sourceBanner != null) {
            delay(3_000L)
            sourceBanner = null
        }
    }
    LaunchedEffect(sleepMinutes) {
        if (sleepMinutes > 0) {
            delay(sleepMinutes * 60_000L)
            if (engine.isPlaying) engine.toggle()
            sleepMinutes = 0
        }
    }

    val favoriteKeys = remember(favoritesVersion) {
        store.favorites().map { it.key }.toSet()
    }
    val accountSlots = remember(accountsVersion, refreshVersion) { store.accountSlots() }
    val commonPlatform = remember(commonVersion) { store.commonPlatform }
    val currentTrack = engine.currentTrack
    // No current track = nothing to expand: never let a restored
    // playerExpanded (rememberSaveable after process death) hide the
    // whole bottom row with no player page to show for it.
    LaunchedEffect(currentTrack == null) {
        if (currentTrack == null) playerExpanded = false
    }

    val env = PinelyEnv(
        repository = repository,
        clients = clients,
        roamingEngine = roamingEngine,
        pluginManager = pluginManager,
        pluginRuntime = pluginRuntime,
        settings = settings,
        store = store,
        engine = engine,
        loggedIn = loggedIn,
        profile = profile,
        accountSlots = accountSlots,
        dailyTracks = dailyTracks,
        recommended = recommended,
        personalized = personalized,
        userPlaylists = userPlaylists,
        homeLoading = homeLoading,
        homeError = homeError,
        exploreError = exploreError,
        favoriteKeys = favoriteKeys,
        currentKey = currentTrack?.key,
        loadingKey = loadingKey,
        commonPlatform = commonPlatform,
        roamPlatform = roamPlatform,
        roamMode = roamMode,
        setRoamPlatform = { platform ->
            roamPlatform = platform
            uiPrefs.edit().putString("roam_platform", platform.name).apply()
            // Each platform remembers its own mode (iOS behaviour).
            val saved = uiPrefs.getString("roam_mode_${platform.name}", "默认模式") ?: "默认模式"
            roamMode = if (saved in roamModes(platform)) saved else "默认模式"
        },
        setRoamMode = { mode ->
            roamMode = mode
            uiPrefs.edit().putString("roam_mode_${roamPlatform.name}", mode).apply()
        },
        play = ::playTracks,
        toggleFavorite = { track ->
            val nowFavorite = store.toggleFavorite(track)
            favoritesVersion += 1
            showMessage(if (nowFavorite) t("已加入我喜欢的音乐") else t("已取消收藏"))
        },
        openPlaylist = { playlist -> detailPlaylist = playlist },
        openTrackList = { route -> trackListRoute = route },
        openRoam = {
            clearSubPages()
            tab = PinelyTab.Roam
        },
        login = { loginVisible = true },
        logout = {
            RunLog.info("login", "网易云已退出登录")
            repository.logout()
            loggedIn = false
            store.accountSlots(MusicPlatform.NETEASE)
                .filter { it.active }
                .forEach { store.removeAccountSlot(it.id, it.platform) }
            accountsVersion += 1
            refreshVersion += 1
            showMessage(t("已退出网易云登录"))
        },
        message = ::showMessage,
        openSettings = { subPage = SubPage.Settings },
        openAccounts = { subPage = SubPage.Accounts },
        openSubPage = { page -> subPage = page },
        openComments = { track -> commentsTrack = track },
        switchSource = { track, platform ->
            scope.launch {
                val matched = runCatching {
                    clients[platform]?.search("${track.title} ${track.artists}")
                        ?.firstOrNull { it.title == track.title }
                }.getOrNull()
                if (matched == null) {
                    RunLog.warn(
                        "source",
                        "手动切换音源失败：${platform.displayName}没有同名歌曲《${track.title}》" +
                            "（或搜索失败）",
                    )
                    showMessage(t("%@没有这首歌", t(platform.displayName)))
                } else {
                    RunLog.info(
                        "source",
                        "手动切换到${platform.displayName}音源：《${track.title}》",
                    )
                    sourceBanner = t(platform.displayName)
                    playTracks(listOf(matched), 0)
                }
            }
        },
        accountsChanged = { accountsVersion += 1 },
        commonPlatformChanged = { commonVersion += 1 },
        refresh = { refreshVersion += 1 },
    )

    BackHandler(
        enabled = playerExpanded || detailPlaylist != null || trackListRoute != null ||
            subPage != null || showSearch || commentsTrack != null,
    ) {
        when {
            commentsTrack != null -> commentsTrack = null
            playerExpanded -> playerExpanded = false
            detailPlaylist != null -> detailPlaylist = null
            showSearch -> showSearch = false
            subPage != null -> subPage = null
            trackListRoute != null -> trackListRoute = null
        }
    }

    if (loginVisible) {
        NeteaseQrLoginDialog(
            repository = repository,
            onDismiss = { loginVisible = false },
            onAuthenticated = { nickname, avatarUrl -> handleLoginSuccess(nickname, avatarUrl) },
        )
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding(),
        ) {
            val detail = detailPlaylist
            val route = trackListRoute
            val comments = commentsTrack
            // Base page stays composed under the playlist detail so
            // opening a 歌单/专辑 from search or the library and
            // backing out returns to the same results/route instead
            // of a reset page (detail used to sit behind showSearch /
            // subPage in this when and never became visible at all).
            when {
                showSearch -> SearchScreen(env = env, onBack = { showSearch = false })
                subPage != null -> SubPageContent(
                    env = env,
                    page = subPage!!,
                    onBack = { subPage = null },
                    onCheckUpdate = { checkUpdate(manual = true) },
                )
                route != null -> TrackListScreen(
                    env = env,
                    route = route,
                    onBack = { trackListRoute = null },
                )
                else -> when (tab) {
                    PinelyTab.Recommend -> RecommendScreen(env)
                    PinelyTab.Explore -> ExploreScreen(env)
                    PinelyTab.Roam -> RoamScreen(env)
                    PinelyTab.Mine -> MineScreen(env)
                }
            }
            if (detail != null) {
                PlaylistDetailScreen(
                    env = env,
                    playlist = detail,
                    onBack = { detailPlaylist = null },
                )
            }
            if (comments != null) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(MaterialTheme.colorScheme.background)
                        .pointerInput(Unit) { detectTapGestures { } },
                ) {
                    CommentsPage(
                        track = comments,
                        clients = clients,
                        onBack = { commentsTrack = null },
                        message = ::showMessage,
                    )
                }
            }
        }

        // Floating glass mini player + tab capsule + round search button,
        // hovering over the content like iOS 26. 播放页打开时整排不组合
        // （横竖屏一致，照 iOS 播放页无底栏/迷你条；此前只是被全屏
        // 播放页盖住，空白处触摸还会穿透到底栏按钮）。
        // 设置页不显示底栏/迷你条（照 iOS 设置页无底栏）。
        if (subPage != SubPage.Settings &&
            (!playerExpanded || currentTrack == null)
        ) Column(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 12.dp)
                .padding(bottom = 4.dp),
        ) {
            if (currentTrack != null) {
                MiniPlayer(
                    track = currentTrack,
                    isPlaying = engine.isPlaying,
                    onExpand = { playerExpanded = true },
                    onPrevious = { engine.previous() },
                    onToggle = { engine.toggle() },
                    onNext = { engine.next() },
                )
                Spacer(Modifier.height(6.dp))
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                PinelyTabBar(
                    selected = if (showSearch) null else tab,
                    onSelect = { selected ->
                        tab = selected
                        clearSubPages()
                    },
                    modifier = Modifier.weight(1f),
                )
                Spacer(Modifier.width(8.dp))
                SearchRoundButton(
                    active = showSearch,
                    onClick = {
                        clearSubPages()
                        showSearch = true
                    },
                )
            }
        }

        if (playerExpanded && currentTrack != null) {
            FullPlayerScreen(
                env = env,
                track = currentTrack,
                lyrics = if (lyricsKey == currentTrack.key) lyrics else emptyList(),
                lyricsLoading = lyricsLoading && lyricsKey == currentTrack.key,
                sourceBanner = sourceBanner,
                onClose = { playerExpanded = false },
                onSleepTimer = { minutes ->
                    sleepMinutes = minutes
                },
            )
        }

        updateInfo?.let { (version, url) ->
            AlertDialog(
                onDismissRequest = { updateInfo = null },
                title = { Text(t("发现新版本 %@", version)) },
                text = { Text(t("下载 APK 安装更新，登录状态与设置保留。")) },
                confirmButton = {
                    TextButton(
                        onClick = {
                            updateInfo = null
                            if (url.isNotBlank()) {
                                runCatching {
                                    context.startActivity(
                                        android.content.Intent(
                                            android.content.Intent.ACTION_VIEW,
                                            android.net.Uri.parse(url),
                                        ),
                                    )
                                }
                            }
                        },
                    ) { Text(t("下载"), color = PinelyColors.SpecifiedBlue) }
                },
                dismissButton = {
                    TextButton(onClick = { updateInfo = null }) { Text(t("以后再说")) }
                },
            )
        }

        banner?.let { text ->
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                contentAlignment = Alignment.TopCenter,
            ) {
                Text(
                    text = text,
                    style = MaterialTheme.typography.labelLarge,
                    color = Color.White,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .shadow(elevation = 10.dp, shape = RoundedCornerShape(12.dp))
                        .clip(RoundedCornerShape(12.dp))
                        .background(Color.Black.copy(alpha = 0.82f))
                        .clickable { banner = null }
                        .padding(horizontal = 18.dp, vertical = 11.dp),
                )
            }
        }

        // 首启新手引导 (iOS fullScreenCover): finishing or skipping
        // sets hasSeenOnboarding inside OnboardingPage itself.
        if (showOnboarding) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(MaterialTheme.colorScheme.background)
                    .statusBarsPadding()
                    .navigationBarsPadding(),
            ) {
                OnboardingPage(settings = settings) {
                    showOnboarding = false
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Shared small pieces
// ---------------------------------------------------------------------------

/** iOS large title: bold, left aligned, no subtitle clutter. */
@Composable
private fun LargeTitleHeader(title: String) {
    Text(
        text = title,
        style = MaterialTheme.typography.displayMedium,
        fontSize = 25.sp,
        lineHeight = 30.sp,
        color = MaterialTheme.colorScheme.onBackground,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 6.dp),
    )
}

@Composable
private fun SubPageHeader(title: String, onBack: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 8.dp, end = 16.dp, top = 8.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(CircleShape)
                .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.75f))
                .border(
                    width = 0.7.dp,
                    color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f),
                    shape = CircleShape,
                )
                .clickable(onClick = onBack),
            contentAlignment = Alignment.Center,
        ) {
            PinelyIcon(
                glyph = PinelyGlyph.ChevronLeft,
                color = MaterialTheme.colorScheme.onSurface,
                size = 18.dp,
            )
        }
        Spacer(Modifier.width(12.dp))
        Text(
            text = title,
            fontSize = 21.sp,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** White grouped card on the pink-grey background (iOS grouped list). */
@Composable
private fun GroupedCard(content: @Composable () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp)
            .shadow(elevation = 2.dp, shape = RoundedCornerShape(16.dp), clip = false)
            .clip(RoundedCornerShape(16.dp))
            .background(MaterialTheme.colorScheme.surface),
    ) {
        content()
    }
}

/**
 * Grouped-list row: bare glyph (no coloured tile, per screenshots),
 * title, optional subtitle, chevron. Divider is inset past the glyph.
 */
@Composable
private fun MenuRow(
    glyph: PinelyGlyph,
    title: String,
    subtitle: String? = null,
    glyphColor: Color = MaterialTheme.colorScheme.onSurface,
    titleColor: Color = MaterialTheme.colorScheme.onSurface,
    showDivider: Boolean = true,
    onClick: () -> Unit,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onClick)
                .padding(horizontal = 14.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            PinelyIcon(
                glyph = glyph,
                color = glyphColor,
                size = 20.dp,
                cutout = MaterialTheme.colorScheme.surface,
            )
            Spacer(Modifier.width(10.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    fontSize = 14.5.sp,
                    color = titleColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (subtitle != null) {
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = subtitle,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            PinelyIcon(
                glyph = PinelyGlyph.ChevronRight,
                color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.55f),
                size = 14.dp,
            )
        }
        if (showDivider) {
            HorizontalDivider(
                modifier = Modifier.padding(start = 44.dp, end = 14.dp),
                thickness = 0.5.dp,
                color = MaterialTheme.colorScheme.outlineVariant,
            )
        }
    }
}


/**
 * 紧凑分区标题（四 tab 页专用）：Components.SectionHeader 的小一号版
 * （20sp/上20下10 → 18sp/上14下7），配色文案不变。
 */
@Composable
private fun CompactSectionHeader(
    title: String,
    actionText: String? = null,
    onAction: (() -> Unit)? = null,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(
            text = title,
            fontSize = 18.sp,
            lineHeight = 22.sp,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurface,
        )
        if (actionText != null && onAction != null) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(onClick = onAction)
                    .padding(horizontal = 3.dp, vertical = 3.dp),
            ) {
                Text(
                    text = actionText,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                PinelyIcon(
                    glyph = PinelyGlyph.ChevronRight,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    size = 13.dp,
                )
            }
        }
    }
}

/** 紧凑多平台货架卡：内边距14/图标26/标题15 → 11·10/22/13.5。 */
@Composable
private fun CompactShelfCard(
    glyph: PinelyGlyph,
    title: String,
    subtitle: String,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .clickable(onClick = onClick)
            .padding(horizontal = 11.dp, vertical = 10.dp),
    ) {
        PinelyIcon(
            glyph = glyph,
            color = MaterialTheme.colorScheme.onSurface,
            size = 22.dp,
            cutout = MaterialTheme.colorScheme.surfaceVariant,
        )
        Spacer(Modifier.height(7.dp))
        Text(
            text = title,
            fontSize = 13.5.sp,
            lineHeight = 17.sp,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.height(2.dp))
        Text(
            text = subtitle,
            fontSize = 12.sp,
            lineHeight = 15.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** 紧凑歌单封面卡：标题13.5/间距7 → 12.5/5，封面圆角12 → 10。 */
@Composable
private fun CompactPlaylistCard(
    playlist: Playlist,
    modifier: Modifier = Modifier,
    showTrackCount: Boolean = false,
    subtitle: String? = null,
    onClick: () -> Unit,
) {
    Column(modifier = modifier.clickable(onClick = onClick)) {
        Box {
            RemoteCover(
                url = playlist.coverUrl,
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(1f),
                cornerRadius = 10.dp,
                shadowElevation = 3.dp,
            )
            PlayCountBadge(
                playCount = playlist.playCount,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(6.dp),
            )
        }
        Spacer(Modifier.height(5.dp))
        Text(
            text = playlist.name.ifBlank { "未命名歌单" },
            fontSize = 12.5.sp,
            fontWeight = FontWeight.Medium,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            lineHeight = 16.sp,
        )
        val coverSubtitle = subtitle?.takeIf { it.isNotBlank() }
            ?: if (showTrackCount && playlist.trackCount > 0) {
                "${playlist.trackCount} 首"
            } else {
                null
            }
        if (coverSubtitle != null) {
            Spacer(Modifier.height(1.dp))
            Text(
                text = coverSubtitle,
                fontSize = 11.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/** 紧凑分类胶囊：内边距14×7/字13.5 → 11×5/12.5。 */
@Composable
private fun CompactCategoryChip(label: String, selected: Boolean, onClick: () -> Unit) {
    val container = if (selected) {
        MaterialTheme.colorScheme.onSurface
    } else {
        MaterialTheme.colorScheme.surfaceVariant
    }
    val content = if (selected) {
        MaterialTheme.colorScheme.surface
    } else {
        MaterialTheme.colorScheme.onSurface
    }
    Text(
        text = label,
        fontSize = 12.5.sp,
        lineHeight = 16.sp,
        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
        color = content,
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(container)
            .clickable(onClick = onClick)
            .padding(horizontal = 11.dp, vertical = 5.dp),
        maxLines = 1,
    )
}

/** 多平台货架， shared by 推荐 and 精选 exactly as in the screenshots. */
@Composable
private fun PlatformShelf(env: PinelyEnv) {
    CompactSectionHeader(title = t("多平台"))
    LazyRow(
        contentPadding = PaddingValues(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            CompactShelfCard(
                glyph = PinelyGlyph.MusicNote,
                title = t("QQ音乐"),
                subtitle = t("排行榜与歌单"),
                modifier = Modifier.width(132.dp),
                onClick = {
                    env.openSubPage(SubPage.QQBrowse)
                },
            )
        }
        item {
            CompactShelfCard(
                glyph = PinelyGlyph.Droplet,
                title = t("汽水场景"),
                subtitle = t("按场景听歌"),
                modifier = Modifier.width(132.dp),
                onClick = { env.openSubPage(SubPage.SodaScenes) },
            )
        }
        item {
            CompactShelfCard(
                glyph = PinelyGlyph.HeartCircle,
                title = t("跨平台收藏"),
                subtitle = t("各平台喜欢的歌"),
                modifier = Modifier.width(132.dp),
                onClick = {
                    env.openSubPage(SubPage.CrossPlatform)
                },
            )
        }
    }
}

// ---------------------------------------------------------------------------
// 推荐
// ---------------------------------------------------------------------------

@Composable
private fun RecommendScreen(env: PinelyEnv) {
    val dayOfMonth = remember { Calendar.getInstance().get(Calendar.DAY_OF_MONTH) }
    LazyColumn(modifier = Modifier.fillMaxSize()) {
        item { LargeTitleHeader(title = t("推荐")) }
        item {
            Spacer(Modifier.height(10.dp))
            // 横滑大卡：每日推荐（日期角标）+ 私人漫游紫卡。
            LazyRow(
                contentPadding = PaddingValues(horizontal = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                item {
                    Box(
                        modifier = Modifier
                            .width(232.dp)
                            .height(124.dp)
                            .shadow(elevation = 8.dp, shape = RoundedCornerShape(16.dp), clip = false)
                            .clip(RoundedCornerShape(16.dp))
                            .clickable {
                                if (env.loggedIn) {
                                    env.openTrackList(
                                        TrackListRoute("每日推荐", TrackListKind.Daily),
                                    )
                                } else {
                                    env.login()
                                }
                            },
                    ) {
                        val cover = env.dailyTracks.firstOrNull()?.coverUrl
                            ?: env.recommended.firstOrNull()?.coverUrl
                        RemoteCover(
                            url = cover,
                            modifier = Modifier.fillMaxSize(),
                            cornerRadius = 16.dp,
                            shadowElevation = 0.dp,
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(
                                    Brush.verticalGradient(
                                        listOf(
                                            Color.Black.copy(alpha = 0.05f),
                                            Color.Black.copy(alpha = 0.62f),
                                        ),
                                    ),
                                ),
                        )
                        // 日期角标
                        Column(
                            modifier = Modifier
                                .align(Alignment.TopStart)
                                .padding(12.dp)
                                .clip(RoundedCornerShape(7.dp))
                                .background(Color.White.copy(alpha = 0.92f))
                                .padding(horizontal = 7.dp, vertical = 3.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                                repeat(3) {
                                    Box(
                                        modifier = Modifier
                                            .size(3.dp)
                                            .clip(CircleShape)
                                            .background(Color.Black.copy(alpha = 0.55f)),
                                    )
                                }
                            }
                            Text(
                                text = dayOfMonth.toString(),
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.Bold,
                                color = Color.Black,
                                lineHeight = 15.sp,
                            )
                        }
                        Column(
                            modifier = Modifier
                                .align(Alignment.BottomStart)
                                .padding(14.dp),
                        ) {
                            Text(
                                text = t("每日推荐"),
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Bold,
                                color = Color.White,
                            )
                            Spacer(Modifier.height(3.dp))
                            Text(
                                text = if (env.loggedIn) t("根据你的口味生成") else t("登录后根据你的口味生成"),
                                fontSize = 12.sp,
                                lineHeight = 15.sp,
                                color = Color.White.copy(alpha = 0.85f),
                            )
                        }
                    }
                }
                item {
                    Box(
                        modifier = Modifier
                            .width(204.dp)
                            .height(124.dp)
                            .shadow(elevation = 8.dp, shape = RoundedCornerShape(16.dp), clip = false)
                            .clip(RoundedCornerShape(16.dp))
                            .background(
                                Brush.linearGradient(
                                    listOf(PinelyColors.RoamPurpleStart, PinelyColors.RoamPurpleEnd),
                                ),
                            )
                            .clickable { env.openRoam() },
                    ) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopStart)
                                .padding(12.dp)
                                .size(32.dp)
                                .clip(CircleShape)
                                .background(Color.White.copy(alpha = 0.92f)),
                            contentAlignment = Alignment.Center,
                        ) {
                            PinelyIcon(
                                glyph = PinelyGlyph.Wave,
                                color = PinelyColors.RoamPurpleEnd,
                                size = 17.dp,
                            )
                        }
                        Column(
                            modifier = Modifier
                                .align(Alignment.BottomStart)
                                .padding(14.dp),
                        ) {
                            Text(
                                text = t("私人漫游"),
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Bold,
                                color = Color.White,
                            )
                            Spacer(Modifier.height(3.dp))
                            Text(
                                text = t("从喜欢的歌开始漫游"),
                                fontSize = 12.sp,
                                lineHeight = 15.sp,
                                color = Color.White.copy(alpha = 0.85f),
                            )
                        }
                    }
                }
            }
        }
        item { PlatformShelf(env) }
        val homeError = env.homeError
        if (homeError != null && env.recommended.isEmpty() && env.dailyTracks.isEmpty()) {
            item {
                LoadErrorHint(text = homeError, onRetry = env.refresh)
            }
        }
        if (env.homeLoading && env.dailyTracks.isEmpty() && env.recommended.isEmpty()) {
            item { CenterLoading() }
        }
        if (env.recommended.isNotEmpty()) {
            item { CompactSectionHeader(title = t("推荐歌单")) }
            item {
                LazyRow(
                    contentPadding = PaddingValues(horizontal = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    items(env.recommended, key = { "rec-${it.platform}-${it.id}" }) { playlist ->
                        CompactPlaylistCard(
                            playlist = playlist,
                            modifier = Modifier.width(128.dp),
                            onClick = { env.openPlaylist(playlist) },
                        )
                    }
                }
            }
        }
        if (env.loggedIn && env.dailyTracks.isNotEmpty()) {
            item {
                CompactSectionHeader(
                    title = t("今日歌曲"),
                    actionText = t("查看全部"),
                    onAction = {
                        env.openTrackList(TrackListRoute("每日推荐", TrackListKind.Daily))
                    },
                )
            }
            itemsIndexed(
                env.dailyTracks.take(6),
                key = { _, track -> "daily-${track.key}" },
            ) { index, track ->
                TrackRow(
                    track = track,
                    isCurrent = env.currentKey == track.key,
                    isFavorite = track.key in env.favoriteKeys,
                    loading = env.loadingKey == track.key,
                    onClick = { env.play(env.dailyTracks, index) },
                    onFavorite = { env.toggleFavorite(track) },
                )
            }
        }
        if (!env.loggedIn) {
            item {
                Spacer(Modifier.height(12.dp))
                GroupedCard {
                    Column(modifier = Modifier.padding(13.dp)) {
                        Text(
                            text = t("登录网易云音乐"),
                            style = MaterialTheme.typography.titleMedium,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = t("扫码登录后可听每日推荐、同步我的歌单。QQ音乐与汽水音乐在账号页登录。"),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Spacer(Modifier.height(12.dp))
                        Button(
                            onClick = env.login,
                            shape = RoundedCornerShape(50),
                            colors = ButtonDefaults.buttonColors(
                                containerColor = MaterialTheme.colorScheme.primary,
                                contentColor = MaterialTheme.colorScheme.onPrimary,
                            ),
                            modifier = Modifier.fillMaxWidth().height(40.dp),
                        ) {
                            Text(t("网易云扫码登录"), style = MaterialTheme.typography.labelLarge)
                        }
                    }
                }
            }
        }
        item { Spacer(Modifier.height(BottomBarSpace)) }
    }
}

// ---------------------------------------------------------------------------
// 精选
// ---------------------------------------------------------------------------

private val exploreCategories = listOf(
    "全部", "推荐歌单", "精品歌单", "排行榜", "官方",
    "华语", "流行", "摇滚", "民谣", "电子", "轻音乐", "说唱", "爵士", "古典",
    "影视原声", "ACG", "古风", "怀旧", "治愈", "放松", "伤感", "快乐",
    "学习", "工作", "运动", "驾车", "夜晚",
)

@Composable
private fun ExploreScreen(env: PinelyEnv) {
    var category by remember { mutableStateOf("全部") }
    // iOS ExploreViewModel.categories in full — every category shows.
    var categories by remember { mutableStateOf(exploreCategories) }
    var playlists by remember { mutableStateOf<List<Playlist>>(emptyList()) }
    var toplists by remember { mutableStateOf<List<NeteaseToplist>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) {
        categories = runCatching { loadExploreCategories(env.repository) }
            .getOrDefault(categories)
            .ifEmpty { exploreCategories }
    }
    LaunchedEffect(category, env.personalized, env.recommended) {
        loading = true
        error = null
        if (category == "排行榜") {
            // Keep the toplist shape so rows can show the iOS preview
            // tracks (ToplistGrid), not just playlist cards.
            val result = runCatching { env.repository.toplists() }
            toplists = result.getOrDefault(emptyList())
            playlists = toplists.map { it.toPlaylist() }
            if (result.isFailure && playlists.isEmpty()) {
                error = humanError(
                    t("精选歌单加载失败，请稍后重试"),
                    result.exceptionOrNull(),
                )
            }
        } else {
            toplists = emptyList()
            val result = runCatching {
                loadExplorePlaylists(env.repository, category)
            }
            playlists = result.getOrDefault(emptyList())
                .ifEmpty {
                    if (category == "全部") env.personalized else env.recommended
                }
            if (result.isFailure && playlists.isEmpty()) {
                error = humanError(
                    t("精选歌单加载失败，请稍后重试"),
                    result.exceptionOrNull(),
                )
            }
        }
        loading = false
    }
    LazyColumn(modifier = Modifier.fillMaxSize()) {
        item { LargeTitleHeader(title = t("精选")) }
        item { PlatformShelf(env) }
        item {
            Spacer(Modifier.height(10.dp))
            LazyRow(
                contentPadding = PaddingValues(horizontal = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                items(categories, key = { it }) { item ->
                    CompactCategoryChip(
                        label = t(item),
                        selected = item == category,
                        onClick = { category = item },
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
        }
        if (loading && playlists.isEmpty()) {
            item { CenterLoading() }
        } else if (playlists.isEmpty()) {
            item {
                val exploreError = error ?: env.exploreError
                if (exploreError != null) {
                    LoadErrorHint(text = exploreError, onRetry = env.refresh)
                } else {
                    EmptyHint(t("「%@」暂时没有歌单，换个分类看看", t(category)))
                }
            }
        } else if (category == "排行榜" && toplists.isNotEmpty()) {
            items(toplists, key = { "toplist-${it.id}" }) { toplist ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp)
                        .clip(RoundedCornerShape(16.dp))
                        .background(
                            MaterialTheme.colorScheme.onSurface
                                .copy(alpha = 0.04f),
                        )
                        .clickable { env.openPlaylist(toplist.toPlaylist()) }
                        .padding(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    RemoteCover(
                        url = toplist.coverUrl,
                        modifier = Modifier.size(80.dp),
                        cornerRadius = 10.dp,
                        shadowElevation = 0.dp,
                    )
                    Spacer(Modifier.width(11.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = toplist.name,
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        toplist.updateFrequency
                            ?.takeIf { it.isNotBlank() }
                            ?.let { frequency ->
                                Spacer(Modifier.height(2.dp))
                                Text(
                                    text = frequency,
                                    fontSize = 10.5.sp,
                                    color = MaterialTheme.colorScheme
                                        .onSurfaceVariant.copy(alpha = 0.7f),
                                    maxLines = 1,
                                )
                            }
                        toplist.preview.take(3)
                            .forEachIndexed { index, preview ->
                                Spacer(Modifier.height(3.dp))
                                Text(
                                    text = "${index + 1}. ${preview.first}" +
                                        " - ${preview.second}",
                                    fontSize = 10.5.sp,
                                    color = MaterialTheme.colorScheme
                                        .onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                    }
                }
                Spacer(Modifier.height(10.dp))
            }
        } else {
            items(
                playlists.chunked(2),
                key = { row -> "explore-row-" + row.joinToString("-") { "${it.platform}-${it.id}" } },
            ) { row ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    row.forEach { playlist ->
                        CompactPlaylistCard(
                            playlist = playlist,
                            modifier = Modifier.weight(1f),
                            onClick = { env.openPlaylist(playlist) },
                        )
                    }
                    if (row.size == 1) {
                        Spacer(Modifier.weight(1f))
                    }
                }
                Spacer(Modifier.height(12.dp))
            }
        }
        item { Spacer(Modifier.height(BottomBarSpace)) }
    }
}

// ---------------------------------------------------------------------------
// 漫游
// ---------------------------------------------------------------------------

@Composable
private fun RoamScreen(env: PinelyEnv) {
    var modeMenuOpen by remember { mutableStateOf(false) }
    var platformMenuOpen by remember { mutableStateOf(false) }
    var starting by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val modes = roamModes(env.roamPlatform)
    val currentTrack = env.engine.currentTrack
    val roaming = currentTrack != null && env.engine.isPlaying

    fun startRoaming() {
        if (starting) return
        starting = true
        scope.launch {
            try {
                val mode: RoamingMode = when (env.roamPlatform) {
                    MusicPlatform.NETEASE -> RoamingMode.Netease(
                        NeteaseRoamingMode.entries.firstOrNull { it.title == env.roamMode }
                            ?: NeteaseRoamingMode.DEFAULT,
                    )
                    MusicPlatform.QQ -> RoamingMode.Netease(NeteaseRoamingMode.DEFAULT)
                    MusicPlatform.SODA -> RoamingMode.Soda(
                        dev.yuxinqiao.kumone.data.netease.SodaRoamingMode.entries
                            .firstOrNull { it.title == env.roamMode }
                            ?: dev.yuxinqiao.kumone.data.netease.SodaRoamingMode.DEFAULT,
                    )
                }
                val first = env.roamingEngine.start(env.roamPlatform, mode)
                val queue = buildList {
                    if (first != null) add(first)
                    addAll(env.roamingEngine.nextBatch())
                }.distinctBy { it.key }
                if (queue.isEmpty()) {
                    // RoamingEngine already logged the fetch failure
                    // (per attempt + final ERROR); only prompt here.
                    env.message(t("漫游暂时取不到歌，先登录对应平台再试"))
                } else {
                    env.message(t("已按%@ · %@开始漫游", t(env.roamPlatform.displayName), t(env.roamMode)))
                    env.play(queue, 0)
                }
            } catch (error: Exception) {
                env.message(t("漫游启动失败，请稍后重试"))
                RunLog.error(
                    "roaming",
                    "漫游启动失败（${env.roamPlatform.displayName} · ${env.roamMode}）",
                    error,
                )
            } finally {
                starting = false
            }
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        // 顶部右侧胶囊：模式下拉 + 平台切换。
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 16.dp, top = 6.dp),
            horizontalArrangement = Arrangement.End,
        ) {
            GlassPill(cornerRadius = 50.dp) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.padding(horizontal = 5.dp, vertical = 3.dp),
                ) {
                    Box {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier
                                .clip(RoundedCornerShape(50))
                                .clickable { modeMenuOpen = true }
                                .padding(horizontal = 11.dp, vertical = 5.dp),
                        ) {
                            Text(
                                text = t(env.roamMode),
                                fontSize = 13.5.sp,
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                            Spacer(Modifier.width(4.dp))
                            PinelyIcon(
                                glyph = PinelyGlyph.ChevronDown,
                                color = MaterialTheme.colorScheme.onSurface,
                                size = 14.dp,
                            )
                        }
                        DropdownMenu(
                            expanded = modeMenuOpen,
                            onDismissRequest = { modeMenuOpen = false },
                        ) {
                            modes.forEach { mode ->
                                DropdownMenuItem(
                                    text = { Text(t(mode)) },
                                    trailingIcon = if (mode == env.roamMode) {
                                        {
                                            PinelyIcon(
                                                glyph = PinelyGlyph.Check,
                                                color = MaterialTheme.colorScheme.onSurface,
                                                size = 15.dp,
                                            )
                                        }
                                    } else {
                                        null
                                    },
                                    onClick = {
                                        env.setRoamMode(mode)
                                        modeMenuOpen = false
                                    },
                                )
                            }
                        }
                    }
                    Box {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier
                                .clip(RoundedCornerShape(50))
                                .clickable { platformMenuOpen = true }
                                .padding(horizontal = 11.dp, vertical = 5.dp),
                        ) {
                            Text(
                                text = t(env.roamPlatform.displayName),
                                fontSize = 13.5.sp,
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                            Spacer(Modifier.width(5.dp))
                            PinelyIcon(
                                glyph = PinelyGlyph.Swap,
                                color = MaterialTheme.colorScheme.onSurface,
                                size = 15.dp,
                            )
                        }
                        DropdownMenu(
                            expanded = platformMenuOpen,
                            onDismissRequest = { platformMenuOpen = false },
                        ) {
                            listOf(MusicPlatform.NETEASE, MusicPlatform.SODA).forEach { platform ->
                                DropdownMenuItem(
                                    text = { Text(t(platform.displayName)) },
                                    trailingIcon = if (platform == env.roamPlatform) {
                                        {
                                            PinelyIcon(
                                                glyph = PinelyGlyph.Check,
                                                color = MaterialTheme.colorScheme.onSurface,
                                                size = 15.dp,
                                            )
                                        }
                                    } else {
                                        null
                                    },
                                    onClick = {
                                        env.setRoamPlatform(platform)
                                        platformMenuOpen = false
                                    },
                                )
                            }
                        }
                    }
                }
            }
        }

        LargeTitleHeader(title = t("漫游"))

        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            // 中央大灰圆角卡：正在漫游时显示当前封面，否则漫游图标。
            Box(
                modifier = Modifier
                    .fillMaxWidth(0.60f)
                    .aspectRatio(1f)
                    .clip(RoundedCornerShape(20.dp))
                    .background(MaterialTheme.colorScheme.surfaceVariant),
                contentAlignment = Alignment.Center,
            ) {
                val roamCoverUrl = currentTrack?.coverUrl
                if (roamCoverUrl != null) {
                    RemoteCover(
                        url = roamCoverUrl,
                        modifier = Modifier.fillMaxSize(),
                        cornerRadius = 20.dp,
                        shadowElevation = 0.dp,
                    )
                } else {
                    PinelyIcon(
                        glyph = PinelyGlyph.RoamOutline,
                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.65f),
                        size = 60.dp,
                    )
                }
            }
            Spacer(Modifier.height(12.dp))
            Text(
                text = currentTrack?.title?.takeIf { roaming } ?: t("私人漫游"),
                fontSize = 20.sp,
                fontWeight = FontWeight.Bold,
                color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(5.dp))
            Text(
                text = if (roaming) {
                    currentTrack?.artists?.ifBlank { t("正在漫游") } ?: t("正在漫游")
                } else {
                    t("根据你的口味漫游好音乐")
                },
                fontSize = 13.5.sp,
                lineHeight = 17.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(12.dp))
            // 蓝色例外：漫游开始/暂停按钮。
            Button(
                onClick = {
                    if (roaming) env.engine.toggle() else startRoaming()
                },
                shape = RoundedCornerShape(50),
                colors = ButtonDefaults.buttonColors(
                    containerColor = PinelyColors.SpecifiedBlue,
                    contentColor = Color.White,
                ),
                modifier = Modifier
                    .width(156.dp)
                    .height(42.dp)
                    .shadow(
                        elevation = 12.dp,
                        shape = RoundedCornerShape(50),
                        clip = false,
                    ),
            ) {
                PinelyIcon(
                    glyph = if (roaming) PinelyGlyph.Pause else PinelyGlyph.Wave,
                    color = Color.White,
                    size = 18.dp,
                )
                Spacer(Modifier.width(6.dp))
                Text(
                    text = when {
                        starting -> t("正在准备…")
                        roaming -> t("暂停漫游")
                        currentTrack != null -> t("继续漫游")
                        else -> t("开始漫游")
                    },
                    fontSize = 14.5.sp,
                    fontWeight = FontWeight.SemiBold,
                )
            }
        }
        Spacer(Modifier.height(BottomBarSpace - 24.dp))
    }
}

// ---------------------------------------------------------------------------
// 搜索（圆钮进入，不是 tab）
// ---------------------------------------------------------------------------

/** 搜索分类，照 iOS PlatformSearchCategory / SearchViewModel.Tab 五档。 */
private enum class SearchCategory(val label: String) {
    ALL("综合"),
    SONGS("单曲"),
    ARTISTS("歌手"),
    ALBUMS("专辑"),
    PLAYLISTS("歌单"),
}

private data class SearchArtist(
    val id: String,
    val name: String,
    val avatarUrl: String? = null,
)

private data class CategorizedSearchResults(
    val tracks: List<Track> = emptyList(),
    val artists: List<SearchArtist> = emptyList(),
    val albums: List<Playlist> = emptyList(),
    val playlists: List<Playlist> = emptyList(),
) {
    /** Empty means the bucket this tab shows; 综合 needs all four empty. */
    fun isEmptyFor(category: SearchCategory): Boolean = when (category) {
        SearchCategory.ALL ->
            tracks.isEmpty() && artists.isEmpty() &&
                albums.isEmpty() && playlists.isEmpty()
        SearchCategory.SONGS -> tracks.isEmpty()
        SearchCategory.ARTISTS -> artists.isEmpty()
        SearchCategory.ALBUMS -> albums.isEmpty()
        SearchCategory.PLAYLISTS -> playlists.isEmpty()
    }
}

/**
 * One categorized search on one platform. QQ/汽水 go through their
 * data-layer searchCategory (risk-filter retry / smartbox / status
 * checks live there and throw plain-language errors); 网易云 has no
 * category entry in the data layer, so 歌手/专辑/歌单 read the same
 * /cloudsearch/pc iOS NeteaseAPI.search uses (type 100/10/1000),
 * while 单曲 keeps the proven client.search chain.
 */
private suspend fun fetchCategorizedSearch(
    env: PinelyEnv,
    neteaseWeb: NeteaseWebClient,
    platform: MusicPlatform,
    category: SearchCategory,
    keyword: String,
): CategorizedSearchResults {
    val client = env.clients[platform]
        ?: throw NotConnectedException(t("%@搜索暂未接通", t(platform.displayName)))
    return when (platform) {
        MusicPlatform.QQ -> {
            val qq = client as? QQPlatformClientImpl
                ?: throw NotConnectedException(t("%@搜索暂未接通", t(platform.displayName)))
            val result = qq.searchCategory(
                keyword,
                when (category) {
                    SearchCategory.ALL -> QQSearchCategory.ALL
                    SearchCategory.SONGS -> QQSearchCategory.SONGS
                    SearchCategory.ARTISTS -> QQSearchCategory.ARTISTS
                    SearchCategory.ALBUMS -> QQSearchCategory.ALBUMS
                    SearchCategory.PLAYLISTS -> QQSearchCategory.PLAYLISTS
                },
            )
            CategorizedSearchResults(
                tracks = result.tracks,
                artists = result.artists.map {
                    SearchArtist(id = it.mid, name = it.name, avatarUrl = it.avatarUrl)
                },
                albums = result.albums,
                playlists = result.playlists,
            )
        }
        MusicPlatform.SODA -> {
            val soda = client as? SodaPlatformClientImpl
                ?: throw NotConnectedException(t("%@搜索暂未接通", t(platform.displayName)))
            val result = soda.searchCategory(
                keyword,
                when (category) {
                    SearchCategory.ALL -> SodaSearchCategory.ALL
                    SearchCategory.SONGS -> SodaSearchCategory.SONGS
                    SearchCategory.ARTISTS -> SodaSearchCategory.ARTISTS
                    SearchCategory.ALBUMS -> SodaSearchCategory.ALBUMS
                    SearchCategory.PLAYLISTS -> SodaSearchCategory.PLAYLISTS
                },
            )
            CategorizedSearchResults(
                tracks = result.tracks,
                artists = result.artists.map {
                    SearchArtist(id = it.id, name = it.name, avatarUrl = it.avatarUrl)
                },
                albums = result.albums,
                playlists = result.playlists,
            )
        }
        MusicPlatform.NETEASE -> when (category) {
            SearchCategory.SONGS ->
                CategorizedSearchResults(tracks = client.search(keyword))
            SearchCategory.ARTISTS -> CategorizedSearchResults(
                artists = parseNeteaseSearchArtists(
                    neteaseCloudSearch(neteaseWeb, keyword, type = 100, limit = 50),
                ),
            )
            SearchCategory.ALBUMS -> CategorizedSearchResults(
                albums = parseNeteaseSearchAlbums(
                    neteaseCloudSearch(neteaseWeb, keyword, type = 10, limit = 50),
                ),
            )
            SearchCategory.PLAYLISTS -> CategorizedSearchResults(
                playlists = parseNeteaseSearchPlaylists(
                    neteaseCloudSearch(neteaseWeb, keyword, type = 1000, limit = 50),
                ),
            )
            // 综合 fans out like iOS (单曲12/歌手10/专辑10/歌单10);
            // one dead part degrades to an empty shelf, all four dead
            // is a real error, never a fake 没有找到.
            SearchCategory.ALL -> coroutineScope {
                val songs = async { runCatching { client.search(keyword).take(12) } }
                val artists = async {
                    runCatching {
                        parseNeteaseSearchArtists(
                            neteaseCloudSearch(neteaseWeb, keyword, type = 100, limit = 10),
                        )
                    }
                }
                val albums = async {
                    runCatching {
                        parseNeteaseSearchAlbums(
                            neteaseCloudSearch(neteaseWeb, keyword, type = 10, limit = 10),
                        )
                    }
                }
                val playlists = async {
                    runCatching {
                        parseNeteaseSearchPlaylists(
                            neteaseCloudSearch(neteaseWeb, keyword, type = 1000, limit = 10),
                        )
                    }
                }
                val songResult = songs.await()
                val artistResult = artists.await()
                val albumResult = albums.await()
                val playlistResult = playlists.await()
                val failures = listOf(
                    songResult.exceptionOrNull(),
                    artistResult.exceptionOrNull(),
                    albumResult.exceptionOrNull(),
                    playlistResult.exceptionOrNull(),
                ).filterNotNull()
                if (failures.size == 4) throw failures.first()
                failures.forEach {
                    RunLog.warn("search", "网易云综合搜索分项失败，该分项暂空", it)
                }
                CategorizedSearchResults(
                    tracks = songResult.getOrDefault(emptyList()),
                    artists = artistResult.getOrDefault(emptyList()),
                    albums = albumResult.getOrDefault(emptyList()),
                    playlists = playlistResult.getOrDefault(emptyList()),
                )
            }
        }
    }
}

/** iOS NeteaseAPI.search: eapi /cloudsearch/pc, returns the result object. */
private suspend fun neteaseCloudSearch(
    web: NeteaseWebClient,
    keyword: String,
    type: Int,
    limit: Int,
): JSONObject = web.eapi(
    "/cloudsearch/pc",
    mapOf(
        "s" to keyword,
        "type" to type,
        "limit" to limit,
        "offset" to 0,
        "total" to true,
    ),
).optJSONObject("result") ?: JSONObject()

private fun parseNeteaseSearchArtists(result: JSONObject): List<SearchArtist> {
    val array = result.optJSONArray("artists") ?: return emptyList()
    return buildList {
        for (i in 0 until array.length()) {
            val item = array.optJSONObject(i) ?: continue
            val id = item.optLong("id", 0L)
            val name = item.optString("name")
            if (id <= 0L || name.isBlank()) continue
            add(
                SearchArtist(
                    id = id.toString(),
                    name = name,
                    avatarUrl = item.optString("picUrl").takeIf { it.isNotBlank() }
                        ?: item.optString("img1v1Url").takeIf { it.isNotBlank() },
                ),
            )
        }
    }
}

private fun parseNeteaseSearchAlbums(result: JSONObject): List<Playlist> {
    val array = result.optJSONArray("albums") ?: return emptyList()
    return buildList {
        for (i in 0 until array.length()) {
            val item = array.optJSONObject(i) ?: continue
            val id = item.optLong("id", 0L)
            if (id <= 0L) continue
            val artistName = item.optJSONObject("artist")?.optString("name")
                ?.takeIf { it.isNotBlank() }
                ?: item.optJSONArray("artists")?.optJSONObject(0)
                    ?.optString("name")?.takeIf { it.isNotBlank() }
            add(
                Playlist(
                    // Same "album:<id>" ride-along as QQ/汽水 (iOS).
                    id = "album:$id",
                    platform = MusicPlatform.NETEASE,
                    name = item.optString("name"),
                    coverUrl = item.optString("picUrl").takeIf { it.isNotBlank() }
                        ?: item.optString("blurPicUrl").takeIf { it.isNotBlank() },
                    trackCount = item.optLong("size", 0L),
                    description = artistName,
                ),
            )
        }
    }
}

private fun parseNeteaseSearchPlaylists(result: JSONObject): List<Playlist> {
    val array = result.optJSONArray("playlists") ?: return emptyList()
    return buildList {
        for (i in 0 until array.length()) {
            val item = array.optJSONObject(i) ?: continue
            val id = item.optLong("id", 0L)
            if (id <= 0L) continue
            add(
                Playlist(
                    id = id.toString(),
                    platform = MusicPlatform.NETEASE,
                    name = item.optString("name"),
                    coverUrl = item.optString("coverImgUrl").takeIf { it.isNotBlank() }
                        ?: item.optString("picUrl").takeIf { it.isNotBlank() },
                    trackCount = item.optLong("trackCount", 0L),
                    playCount = item.optLong("playCount", 0L),
                    description = item.optString("description")
                        .takeIf { it.isNotBlank() },
                ),
            )
        }
    }
}

/** Artist tap: that artist's tracks on the same platform (iOS artist page). */
private suspend fun fetchArtistTracks(
    env: PinelyEnv,
    platform: MusicPlatform,
    artist: SearchArtist,
): List<Track> {
    val client = env.clients[platform]
        ?: throw NotConnectedException(t("%@搜索暂未接通", t(platform.displayName)))
    return when (platform) {
        MusicPlatform.QQ -> {
            val qq = client as? QQPlatformClientImpl
                ?: throw NotConnectedException(t("%@搜索暂未接通", t(platform.displayName)))
            qq.artistTracks(
                QQArtist(mid = artist.id, name = artist.name, avatarUrl = artist.avatarUrl),
            )
        }
        MusicPlatform.SODA -> {
            val soda = client as? SodaPlatformClientImpl
                ?: throw NotConnectedException(t("%@搜索暂未接通", t(platform.displayName)))
            soda.artistTracks(
                SodaArtist(id = artist.id, name = artist.name, avatarUrl = artist.avatarUrl),
            )
        }
        MusicPlatform.NETEASE -> {
            val tracks = client.search(artist.name)
            val mine = tracks.filter {
                it.artists.contains(artist.name, ignoreCase = true)
            }
            mine.ifEmpty { tracks }
        }
    }
}

/** 紧凑分区标题：标题+右箭头整行可点（iOS SectionHeader），18sp→16sp。 */
@Composable
private fun SearchSectionHeader(title: String, onSeeAll: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onSeeAll)
            .padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = title,
            fontSize = 16.sp,
            lineHeight = 20.sp,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurface,
        )
        Spacer(Modifier.width(3.dp))
        PinelyIcon(
            glyph = PinelyGlyph.ChevronRight,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            size = 13.dp,
        )
    }
}

/** 紧凑歌手卡：圆头像+名字（iOS 128 圆图 → 72，名字 13→12.5）。 */
@Composable
private fun SearchArtistCard(
    artist: SearchArtist,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Column(
        modifier = modifier
            .clickable(onClick = onClick)
            .padding(vertical = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        AvatarImage(url = artist.avatarUrl, size = 72.dp)
        Spacer(Modifier.height(5.dp))
        Text(
            text = artist.name,
            fontSize = 12.5.sp,
            lineHeight = 16.sp,
            fontWeight = FontWeight.Medium,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@Composable
private fun SearchScreen(env: PinelyEnv, onBack: () -> Unit) {
    val context = LocalContext.current
    val neteaseWeb = remember { NeteaseWebClient(context) }
    var query by remember { mutableStateOf("") }
    var platform by remember { mutableStateOf(env.commonPlatform) }
    var category by remember { mutableStateOf(SearchCategory.ALL) }
    var results by remember { mutableStateOf<CategorizedSearchResults?>(null) }
    var searching by remember { mutableStateOf(false) }
    var searchError by remember { mutableStateOf<String?>(null) }
    var searchedKeyword by remember { mutableStateOf<String?>(null) }
    var artistView by remember { mutableStateOf<SearchArtist?>(null) }
    var artistTracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var artistLoading by remember { mutableStateOf(false) }
    var artistError by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    // Non-empty results per 平台+分类+关键词 (iOS cache): switching
    // back is instant; errors and empties are never cached, so a
    // retry or a platform switch always re-asks the platform.
    val cache = remember { mutableMapOf<String, CategorizedSearchResults>() }
    var generation by remember { mutableIntStateOf(0) }
    var artistGeneration by remember { mutableIntStateOf(0) }

    fun runSearch(
        targetPlatform: MusicPlatform = platform,
        targetCategory: SearchCategory = category,
    ) {
        artistView = null
        artistGeneration += 1
        artistLoading = false
        val keyword = query.trim()
        if (keyword.isEmpty()) return
        val ticket = ++generation
        val cacheKey = "${targetPlatform.name}|${targetCategory.name}|$keyword"
        cache[cacheKey]?.let { cached ->
            RunLog.info(
                "search",
                "搜索命中缓存（${targetPlatform.displayName} · ${targetCategory.label}）：$keyword",
            )
            results = cached
            searchError = null
            searchedKeyword = keyword
            searching = false
            return
        }
        searching = true
        searchError = null
        searchedKeyword = keyword
        RunLog.info(
            "search",
            "搜索开始（${targetPlatform.displayName} · ${targetCategory.label}）：$keyword",
        )
        scope.launch {
            runCatching {
                fetchCategorizedSearch(
                    env, neteaseWeb, targetPlatform, targetCategory, keyword,
                )
            }.onSuccess { fetched ->
                if (ticket != generation) return@onSuccess
                RunLog.info(
                    "search",
                    "搜索完成（${targetPlatform.displayName} · ${targetCategory.label}）：$keyword，" +
                        "单曲 ${fetched.tracks.size} / 歌手 ${fetched.artists.size} / " +
                        "专辑 ${fetched.albums.size} / 歌单 ${fetched.playlists.size}",
                )
                results = fetched
                if (!fetched.isEmptyFor(targetCategory)) {
                    cache[cacheKey] = fetched
                }
            }.onFailure { error ->
                if (ticket != generation) return@onFailure
                results = null
                // Explicit warn with platform/category/keyword context;
                // the screen text below stays plain-language (data
                // layer throws 风控/状态码人话， userFacingMessage lets
                // that through and hides English internals).
                RunLog.warn(
                    "search",
                    "搜索失败（${targetPlatform.displayName} · ${targetCategory.label}）：$keyword",
                    error,
                )
                searchError = if (error is NotConnectedException) {
                    error.message ?: t("%@搜索暂未接通", t(targetPlatform.displayName))
                } else {
                    userFacingMessage(error, t("搜索失败，请稍后重试"))
                }
            }
            if (ticket == generation) searching = false
        }
    }

    fun openArtist(artist: SearchArtist) {
        val ticket = ++artistGeneration
        artistView = artist
        artistTracks = emptyList()
        artistError = null
        artistLoading = true
        val artistPlatform = platform
        RunLog.info(
            "search",
            "歌手歌曲加载开始（${artistPlatform.displayName}）：${artist.name}",
        )
        scope.launch {
            runCatching { fetchArtistTracks(env, artistPlatform, artist) }
                .onSuccess { tracks ->
                    if (ticket != artistGeneration) return@onSuccess
                    RunLog.info(
                        "search",
                        "歌手歌曲加载完成（${artistPlatform.displayName}）：${artist.name}，" +
                            "${tracks.size} 首",
                    )
                    artistTracks = tracks
                }
                .onFailure { error ->
                    if (ticket != artistGeneration) return@onFailure
                    RunLog.warn(
                        "search",
                        "歌手歌曲加载失败（${artistPlatform.displayName}）：${artist.name}",
                        error,
                    )
                    artistError = userFacingMessage(error, t("搜索失败，请稍后重试"))
                }
            if (ticket == artistGeneration) artistLoading = false
        }
    }

    BackHandler(enabled = artistView != null) {
        artistView = null
        artistGeneration += 1
        artistLoading = false
    }

    Column(modifier = Modifier.fillMaxSize()) {
        SubPageHeader(title = t("搜索"), onBack = onBack)
        Spacer(Modifier.height(10.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .clip(RoundedCornerShape(50))
                .background(MaterialTheme.colorScheme.surfaceVariant)
                .padding(horizontal = 18.dp, vertical = 13.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            PinelyIcon(
                glyph = PinelyGlyph.Search,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                size = 18.dp,
            )
            Spacer(Modifier.width(10.dp))
            Box(modifier = Modifier.weight(1f)) {
                if (query.isEmpty()) {
                    Text(
                        text = t("搜索歌曲、歌手、专辑、歌单"),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                BasicTextField(
                    value = query,
                    onValueChange = { query = it },
                    singleLine = true,
                    textStyle = MaterialTheme.typography.bodyLarge.copy(
                        color = MaterialTheme.colorScheme.onSurface,
                    ),
                    cursorBrush = SolidColor(MaterialTheme.colorScheme.onSurface),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { runSearch() }),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (query.isNotEmpty()) {
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable {
                            query = ""
                            generation += 1
                            artistGeneration += 1
                            searching = false
                            results = null
                            searchError = null
                            searchedKeyword = null
                            artistView = null
                            artistLoading = false
                        }
                        .padding(4.dp),
                ) {
                    PinelyIcon(
                        glyph = PinelyGlyph.Close,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        size = 15.dp,
                    )
                }
            }
        }
        Spacer(Modifier.height(14.dp))
        // 平台分段选择：选中白胶囊。切平台立刻用当前关键词重搜，
        // 不再清空成空屏让用户误判搜索坏了。
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .clip(RoundedCornerShape(50))
                .background(MaterialTheme.colorScheme.surfaceVariant)
                .padding(4.dp),
        ) {
            MusicPlatform.entries.forEach { item ->
                val isSelected = item == platform
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(50))
                        .background(
                            if (isSelected) {
                                MaterialTheme.colorScheme.surface
                            } else {
                                Color.Transparent
                            },
                        )
                        .clickable {
                            if (item != platform) {
                                platform = item
                                runSearch(targetPlatform = item)
                            }
                        }
                        .padding(vertical = 9.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = t(item.displayName),
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
        }
        Spacer(Modifier.height(10.dp))
        // 分类分段：综合/单曲/歌手/专辑/歌单（iOS 五档），紧凑一号。
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .clip(RoundedCornerShape(50))
                .background(MaterialTheme.colorScheme.surfaceVariant)
                .padding(4.dp),
        ) {
            SearchCategory.entries.forEach { item ->
                val isSelected = item == category
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(50))
                        .background(
                            if (isSelected) {
                                MaterialTheme.colorScheme.surface
                            } else {
                                Color.Transparent
                            },
                        )
                        .clickable {
                            if (item != category) {
                                category = item
                                runSearch(targetCategory = item)
                            }
                        }
                        .padding(vertical = 7.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = t(item.label),
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
        }
        val currentArtist = artistView
        val currentResults = results
        when {
            currentArtist != null -> {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 8.dp, end = 16.dp, top = 10.dp, bottom = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        modifier = Modifier
                            .size(30.dp)
                            .clip(CircleShape)
                            .background(MaterialTheme.colorScheme.surfaceVariant)
                            .clickable {
                                artistView = null
                                artistGeneration += 1
                                artistLoading = false
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        PinelyIcon(
                            glyph = PinelyGlyph.ChevronLeft,
                            color = MaterialTheme.colorScheme.onSurface,
                            size = 16.dp,
                        )
                    }
                    Spacer(Modifier.width(10.dp))
                    AvatarImage(url = currentArtist.avatarUrl, size = 34.dp)
                    Spacer(Modifier.width(9.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = currentArtist.name,
                            fontSize = 15.sp,
                            lineHeight = 19.sp,
                            fontWeight = FontWeight.Bold,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (artistTracks.isNotEmpty()) {
                            Text(
                                text = t("%lld 首", artistTracks.size),
                                style = MaterialTheme.typography.labelMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
                when {
                    artistLoading -> CenterLoading()
                    artistError != null -> LoadErrorHint(
                        text = artistError ?: t("搜索失败，请稍后重试"),
                        onRetry = { openArtist(currentArtist) },
                    )
                    artistTracks.isEmpty() -> EmptyHint(t("没有找到相关结果"))
                    else -> LazyColumn(modifier = Modifier.fillMaxSize()) {
                        itemsIndexed(
                            artistTracks,
                            key = { _, track -> "artist-${track.key}" },
                        ) { index, track ->
                            TrackRow(
                                track = track,
                                isCurrent = env.currentKey == track.key,
                                isFavorite = track.key in env.favoriteKeys,
                                loading = env.loadingKey == track.key,
                                onClick = { env.play(artistTracks, index) },
                                onFavorite = { env.toggleFavorite(track) },
                            )
                        }
                        item { Spacer(Modifier.height(BottomBarSpace)) }
                    }
                }
            }
            searching -> CenterLoading()
            searchError != null -> LoadErrorHint(
                text = searchError ?: t("搜索失败，请稍后重试"),
                onRetry = { runSearch() },
            )
            currentResults != null &&
                !currentResults.isEmptyFor(category) -> {
                LazyColumn(modifier = Modifier.fillMaxSize()) {
                    when (category) {
                        SearchCategory.ALL -> {
                            if (currentResults.tracks.isNotEmpty()) {
                                item {
                                    SearchSectionHeader(t("单曲")) {
                                        category = SearchCategory.SONGS
                                        runSearch(targetCategory = SearchCategory.SONGS)
                                    }
                                }
                                itemsIndexed(
                                    currentResults.tracks.take(6),
                                    key = { _, track -> "search-${track.key}" },
                                ) { index, track ->
                                    TrackRow(
                                        track = track,
                                        isCurrent = env.currentKey == track.key,
                                        isFavorite = track.key in env.favoriteKeys,
                                        loading = env.loadingKey == track.key,
                                        onClick = {
                                            env.play(currentResults.tracks, index)
                                        },
                                        onFavorite = { env.toggleFavorite(track) },
                                    )
                                }
                            }
                            if (currentResults.artists.isNotEmpty()) {
                                item {
                                    SearchSectionHeader(t("歌手")) {
                                        category = SearchCategory.ARTISTS
                                        runSearch(targetCategory = SearchCategory.ARTISTS)
                                    }
                                }
                                item {
                                    LazyRow(
                                        contentPadding = PaddingValues(horizontal = 16.dp),
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        items(
                                            currentResults.artists.take(8),
                                            key = { "artist-${it.id}" },
                                        ) { artist ->
                                            SearchArtistCard(
                                                artist = artist,
                                                modifier = Modifier.width(84.dp),
                                                onClick = { openArtist(artist) },
                                            )
                                        }
                                    }
                                }
                            }
                            if (currentResults.albums.isNotEmpty()) {
                                item {
                                    SearchSectionHeader(t("专辑")) {
                                        category = SearchCategory.ALBUMS
                                        runSearch(targetCategory = SearchCategory.ALBUMS)
                                    }
                                }
                                item {
                                    LazyRow(
                                        contentPadding = PaddingValues(horizontal = 16.dp),
                                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                                    ) {
                                        items(
                                            currentResults.albums.take(8),
                                            key = { "album-${it.platform}-${it.id}" },
                                        ) { album ->
                                            CompactPlaylistCard(
                                                playlist = album,
                                                modifier = Modifier.width(128.dp),
                                                showTrackCount = true,
                                                subtitle = album.description,
                                                onClick = { env.openPlaylist(album) },
                                            )
                                        }
                                    }
                                }
                            }
                            if (currentResults.playlists.isNotEmpty()) {
                                item {
                                    SearchSectionHeader(t("歌单")) {
                                        category = SearchCategory.PLAYLISTS
                                        runSearch(targetCategory = SearchCategory.PLAYLISTS)
                                    }
                                }
                                item {
                                    LazyRow(
                                        contentPadding = PaddingValues(horizontal = 16.dp),
                                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                                    ) {
                                        items(
                                            currentResults.playlists.take(8),
                                            key = { "playlist-${it.platform}-${it.id}" },
                                        ) { playlist ->
                                            CompactPlaylistCard(
                                                playlist = playlist,
                                                modifier = Modifier.width(128.dp),
                                                showTrackCount = true,
                                                onClick = { env.openPlaylist(playlist) },
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        SearchCategory.SONGS -> {
                            item {
                                Text(
                                    text = t("%lld 首", currentResults.tracks.size),
                                    style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(
                                        start = 20.dp, top = 14.dp, bottom = 6.dp,
                                    ),
                                )
                            }
                            itemsIndexed(
                                currentResults.tracks,
                                key = { _, track -> "search-${track.key}" },
                            ) { index, track ->
                                TrackRow(
                                    track = track,
                                    isCurrent = env.currentKey == track.key,
                                    isFavorite = track.key in env.favoriteKeys,
                                    loading = env.loadingKey == track.key,
                                    onClick = { env.play(currentResults.tracks, index) },
                                    onFavorite = { env.toggleFavorite(track) },
                                )
                            }
                        }
                        SearchCategory.ARTISTS -> {
                            item { Spacer(Modifier.height(10.dp)) }
                            itemsIndexed(
                                currentResults.artists.chunked(3),
                                key = { index, _ -> "artists-row-$index" },
                            ) { _, rowArtists ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 16.dp, vertical = 4.dp),
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    rowArtists.forEach { artist ->
                                        SearchArtistCard(
                                            artist = artist,
                                            modifier = Modifier.weight(1f),
                                            onClick = { openArtist(artist) },
                                        )
                                    }
                                    for (i in rowArtists.size until 3) {
                                        Spacer(Modifier.weight(1f))
                                    }
                                }
                            }
                        }
                        SearchCategory.ALBUMS, SearchCategory.PLAYLISTS -> {
                            val covers = if (category == SearchCategory.ALBUMS) {
                                currentResults.albums
                            } else {
                                currentResults.playlists
                            }
                            item { Spacer(Modifier.height(10.dp)) }
                            itemsIndexed(
                                covers.chunked(3),
                                key = { index, _ -> "covers-row-$index" },
                            ) { _, rowCovers ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 16.dp, vertical = 5.dp),
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    rowCovers.forEach { cover ->
                                        CompactPlaylistCard(
                                            playlist = cover,
                                            modifier = Modifier.weight(1f),
                                            showTrackCount = true,
                                            subtitle = if (
                                                category == SearchCategory.ALBUMS
                                            ) {
                                                cover.description
                                            } else {
                                                null
                                            },
                                            onClick = { env.openPlaylist(cover) },
                                        )
                                    }
                                    for (i in rowCovers.size until 3) {
                                        Spacer(Modifier.weight(1f))
                                    }
                                }
                            }
                        }
                    }
                    item { Spacer(Modifier.height(BottomBarSpace)) }
                }
            }
            searchedKeyword != null -> EmptyHint(t("没有找到相关结果"))
            else -> Column {
                EmptyHint(t("探索海量华语流行与经典音乐"))
                Text(
                    text = t("输入歌曲名称、歌手名或歌单关键字开始搜索"),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 24.dp),
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 我的
// ---------------------------------------------------------------------------

@Composable
private fun MineScreen(env: PinelyEnv) {
    val activeSlot = env.accountSlots.firstOrNull {
        it.platform == env.commonPlatform && it.active
    } ?: env.accountSlots.firstOrNull { it.active }
    val favoritesCount = env.favoriteKeys.size
    val recent = remember(env.currentKey) { env.store.recentPlays() }
    val nickname = activeSlot?.displayName ?: env.profile?.nickname
    val avatarUrl = activeSlot?.customAvatarUri ?: activeSlot?.avatarUrl ?: env.profile?.avatarUrl
    // Membership badge for the displayed account (iOS: badge follows the
    // header account, gated by 设置 → 显示会员标识）. Level comes from the
    // platform (NetEase vip/info redVipLevel, QQ vip_login_base, Soda
    // profile); profile vipType alone only proves 黑胶VIP/SVIP, no level).
    var membership by remember(activeSlot?.platform, activeSlot?.id, env.profile?.userId) {
        mutableStateOf<MembershipBadgeInfo?>(
            when (activeSlot?.platform) {
                MusicPlatform.QQ -> (env.clients[MusicPlatform.QQ] as? QQPlatformClientImpl)
                    ?.membership()?.let { qq ->
                        MembershipBadgeInfo(
                            when (qq.kind) {
                                QQMembership.SVIP -> MembershipKind.QQ_SVIP
                                QQMembership.LUXURY_GREEN_DIAMOND ->
                                    MembershipKind.QQ_LUXURY_GREEN_DIAMOND
                                QQMembership.GREEN_DIAMOND -> MembershipKind.QQ_GREEN_DIAMOND
                            },
                            qq.level,
                        )
                    }
                MusicPlatform.SODA -> null
                else -> MembershipBadgeInfo.netease(env.profile?.vipType ?: 0L)
            },
        )
    }
    LaunchedEffect(activeSlot?.platform, activeSlot?.id, env.profile?.userId) {
        when (activeSlot?.platform) {
            MusicPlatform.QQ -> {
                val qq = env.clients[MusicPlatform.QQ] as? QQPlatformClientImpl
                if (membership == null && qq != null) {
                    runCatching { qq.refreshProfile() }.getOrNull()?.membership?.let { info ->
                        membership = MembershipBadgeInfo(
                            when (info.kind) {
                                QQMembership.SVIP -> MembershipKind.QQ_SVIP
                                QQMembership.LUXURY_GREEN_DIAMOND ->
                                    MembershipKind.QQ_LUXURY_GREEN_DIAMOND
                                QQMembership.GREEN_DIAMOND -> MembershipKind.QQ_GREEN_DIAMOND
                            },
                            info.level,
                        )
                    }
                }
            }
            MusicPlatform.SODA -> {
                val soda = env.clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
                runCatching { soda?.accountProfile() }.getOrNull()?.let { profile ->
                    if (profile.isVip || (profile.vipLevel ?: 0) > 0) {
                        membership = MembershipBadgeInfo(
                            MembershipKind.SODA_VIP, profile.vipLevel,
                        )
                    }
                }
            }
            else -> {
                // NetEase (or no slot but a NetEase profile): level from
                // vip/info; keep the vipType fallback when it has no answer.
                if (env.profile != null) {
                    env.repository.vipMembership()?.let { membership = it }
                }
            }
        }
    }
    // 我的歌单 follows 常用音乐软件 (display only, iOS rule).
    var platformPlaylists by remember(env.commonPlatform) {
        mutableStateOf<List<Playlist>>(emptyList())
    }
    var platformPlaylistsLoading by remember(env.commonPlatform) {
        mutableStateOf(false)
    }
    LaunchedEffect(env.commonPlatform, env.accountSlots) {
        platformPlaylistsLoading =
            env.commonPlatform != MusicPlatform.NETEASE
        platformPlaylists = when (env.commonPlatform) {
            MusicPlatform.NETEASE -> emptyList()
            MusicPlatform.QQ -> runCatching {
                (env.clients[MusicPlatform.QQ] as? QQPlatformClientImpl)
                    ?.userPlaylists()?.let { it.created + it.subscribed }
            }.getOrNull() ?: emptyList()
            MusicPlatform.SODA -> runCatching {
                (env.clients[MusicPlatform.SODA] as? SodaPlatformClientImpl)
                    ?.userPlaylists()
            }.getOrNull() ?: emptyList()
        }
        platformPlaylistsLoading = false
    }
    val shownPlaylists = if (env.commonPlatform == MusicPlatform.NETEASE) {
        env.userPlaylists
    } else {
        platformPlaylists
    }

    LazyColumn(modifier = Modifier.fillMaxSize()) {
        item {
            // 设置齿轮必须在右上角（截图位置），在大标题上方。
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 16.dp, end = 16.dp, top = 6.dp),
                horizontalArrangement = Arrangement.End,
            ) {
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .shadow(elevation = 6.dp, shape = CircleShape, clip = false)
                        .clip(CircleShape)
                        .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.85f))
                        .border(
                            width = 0.7.dp,
                            color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f),
                            shape = CircleShape,
                        )
                        .clickable(onClick = env.openSettings),
                    contentAlignment = Alignment.Center,
                ) {
                    PinelyIcon(
                        glyph = PinelyGlyph.Gear,
                        color = MaterialTheme.colorScheme.onSurface,
                        size = 19.dp,
                    )
                }
            }
            LargeTitleHeader(title = t("我的"))
        }
        item {
            Spacer(Modifier.height(10.dp))
            // 账号大卡：圆头像 + 昵称 + SVIP 金徽章 + 下拉箭头。
            GroupedCard {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(onClick = env.openAccounts)
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    AvatarImage(url = avatarUrl, size = 44.dp)
                    Spacer(Modifier.width(10.dp))
                    if (nickname != null) {
                      Row(
                        modifier = Modifier.weight(1f),
                        verticalAlignment = Alignment.CenterVertically,
                      ) {
                        Text(
                            text = nickname,
                            fontSize = 15.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        val badge = membership
                        if (badge != null && env.settings.showMembershipBadge) {
                            Spacer(Modifier.width(6.dp))
                            MembershipBadge(info = badge)
                        }
                      }
                        Spacer(Modifier.width(8.dp))
                        PinelyIcon(
                            glyph = PinelyGlyph.ChevronDown,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            size = 15.dp,
                        )
                    } else {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = t("未登录"),
                                fontSize = 15.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                            Spacer(Modifier.height(2.dp))
                            Text(
                                text = t("网易云 / QQ音乐 / 汽水音乐扫码登录"),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme
                                    .onSurfaceVariant,
                            )
                        }
                        PinelyIcon(
                            glyph = PinelyGlyph.ChevronRight,
                            color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.55f),
                            size = 15.dp,
                        )
                    }
                }
            }
        }
        item {
            Spacer(Modifier.height(10.dp))
            // 资料库 / 已下载：白卡蓝图标（蓝色例外）。
            GroupedCard {
                MenuRow(
                    glyph = PinelyGlyph.Layers,
                    glyphColor = PinelyColors.SpecifiedBlue,
                    title = t("资料库"),
                    onClick = {
                        env.openSubPage(SubPage.Library)
                    },
                )
                MenuRow(
                    glyph = PinelyGlyph.DownloadCircle,
                    glyphColor = PinelyColors.SpecifiedBlue,
                    title = t("已下载"),
                    showDivider = false,
                    onClick = {
                        env.openSubPage(SubPage.Downloaded)
                    },
                )
            }
        }
        item {
            Text(
                text = t("我的音乐"),
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(start = 18.dp, top = 14.dp, bottom = 6.dp),
            )
            GroupedCard {
                MenuRow(
                    glyph = PinelyGlyph.Heart,
                    glyphColor = PinelyColors.FavoriteRed,
                    title = t("我喜欢的音乐"),
                    titleColor = PinelyColors.FavoriteRed,
                    subtitle = if (favoritesCount > 0) t("%lld 首", favoritesCount) else null,
                    onClick = {
                        env.openTrackList(
                            TrackListRoute("我喜欢的音乐", TrackListKind.Favorites),
                        )
                    },
                )
                MenuRow(
                    glyph = PinelyGlyph.Weave,
                    title = t("我的歌单"),
                    onClick = {
                        env.openSubPage(SubPage.LocalPlaylists)
                    },
                )
                MenuRow(
                    glyph = PinelyGlyph.Calendar,
                    title = t("每日推荐"),
                    onClick = {
                        if (env.loggedIn) {
                            env.openTrackList(
                                TrackListRoute("每日推荐", TrackListKind.Daily),
                            )
                        } else {
                            env.login()
                        }
                    },
                )
                MenuRow(
                    glyph = PinelyGlyph.Clock,
                    title = t("最近播放"),
                    subtitle = if (recent.isNotEmpty()) t("%lld 首", recent.size) else null,
                    onClick = { env.openSubPage(SubPage.Recent) },
                )
                MenuRow(
                    glyph = PinelyGlyph.Star,
                    title = t("我的收藏"),
                    showDivider = false,
                    onClick = { env.openSubPage(SubPage.CrossPlatform) },
                )
            }
        }
        item { CompactSectionHeader(title = t("我的歌单 · %@", t(env.commonPlatform.displayName))) }
        if (shownPlaylists.isEmpty()) {
            item {
                when {
                    platformPlaylistsLoading &&
                        env.commonPlatform == MusicPlatform.QQ ->
                        EmptyHint(t("正在同步QQ音乐歌单…"))
                    platformPlaylistsLoading &&
                        env.commonPlatform == MusicPlatform.SODA ->
                        EmptyHint(t("正在同步汽水音乐歌单…"))
                    env.homeLoading -> CenterLoading()
                    else -> EmptyHint(t("这个账号下还没有歌单"))
                }
            }
        } else {
            items(shownPlaylists, key = { "mine-${it.platform}-${it.id}" }) { playlist ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { env.openPlaylist(playlist) }
                        .padding(horizontal = 16.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    RemoteCover(
                        url = playlist.coverUrl,
                        modifier = Modifier.size(42.dp),
                        cornerRadius = 9.dp,
                        shadowElevation = 3.dp,
                    )
                    Spacer(Modifier.width(11.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = playlist.name,
                            fontSize = 13.sp,
                            lineHeight = 16.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = t("%lld 首 · 播放 %@", playlist.trackCount, formatPlayCount(playlist.playCount)),
                            fontSize = 11.5.sp,
                            lineHeight = 14.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    PinelyIcon(
                        glyph = PinelyGlyph.ChevronRight,
                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.55f),
                        size = 14.dp,
                    )
                }
            }
        }
        item { Spacer(Modifier.height(BottomBarSpace)) }
    }
}

// ---------------------------------------------------------------------------
// 曲目列表页（收藏 / 每日推荐 / 最近播放 / 跨平台收藏）
// ---------------------------------------------------------------------------

@Composable
private fun TrackListScreen(env: PinelyEnv, route: TrackListRoute, onBack: () -> Unit) {
    // 我喜欢的音乐 is the three-platform liked-playlist page (iOS
    // LikedSongsView), not the device-local favorites list — a signed-in
    // account with no local hearts yet must still see its platform list.
    if (route.kind == TrackListKind.Favorites) {
        LikedSongsPage(
            store = env.store,
            onBack = onBack,
            play = env.play,
            message = env.message,
        )
        return
    }
    val favorites = remember(env.favoriteKeys) { env.store.favorites() }
    val recent = remember(env.currentKey) { env.store.recentPlays() }
    val tracks = when (route.kind) {
        TrackListKind.Favorites, TrackListKind.CrossPlatform -> favorites
        TrackListKind.Daily -> env.dailyTracks
        TrackListKind.Recent -> recent
    }
    Column(modifier = Modifier.fillMaxSize()) {
        SubPageHeader(title = t(route.title), onBack = onBack)
        if (tracks.isEmpty()) {
            EmptyHint(
                when (route.kind) {
                    TrackListKind.Favorites -> t("还没有收藏，点歌曲右边的爱心收藏")
                    TrackListKind.CrossPlatform -> t("还没有跨平台收藏，各平台喜欢的歌会出现在这里")
                    TrackListKind.Daily -> t("每日推荐还没加载出来，下拉刷新试试")
                    TrackListKind.Recent -> t("还没有播放记录")
                },
            )
            if (route.kind == TrackListKind.Daily) {
                Box(
                    modifier = Modifier.fillMaxWidth(),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = t("重新加载"),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier
                            .clip(RoundedCornerShape(50))
                            .background(MaterialTheme.colorScheme.surfaceVariant)
                            .clickable(onClick = env.refresh)
                            .padding(horizontal = 16.dp, vertical = 7.dp),
                    )
                }
            }
        } else {
            Row(
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Button(
                    onClick = { env.play(tracks, 0) },
                    shape = RoundedCornerShape(50),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = MaterialTheme.colorScheme.primary,
                        contentColor = MaterialTheme.colorScheme.onPrimary,
                    ),
                    modifier = Modifier.height(44.dp),
                ) {
                    PinelyIcon(
                        glyph = PinelyGlyph.Play,
                        color = MaterialTheme.colorScheme.onPrimary,
                        size = 15.dp,
                    )
                    Spacer(Modifier.width(7.dp))
                    Text(t("播放全部"))
                }
                Spacer(Modifier.width(14.dp))
                Text(
                    text = t("%lld 首", tracks.size),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            LazyColumn(modifier = Modifier.fillMaxSize()) {
                itemsIndexed(tracks, key = { _, track -> "list-${track.key}" }) { index, track ->
                    TrackRow(
                        track = track,
                        isCurrent = env.currentKey == track.key,
                        isFavorite = track.key in env.favoriteKeys,
                        loading = env.loadingKey == track.key,
                        onClick = { env.play(tracks, index) },
                        onFavorite = { env.toggleFavorite(track) },
                    )
                }
                item { Spacer(Modifier.height(BottomBarSpace)) }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 歌单详情
// ---------------------------------------------------------------------------

@Composable
private fun PlaylistDetailScreen(env: PinelyEnv, playlist: Playlist, onBack: () -> Unit) {
    val context = LocalContext.current
    var tracks by remember(playlist.id, playlist.platform) {
        mutableStateOf<List<Track>>(emptyList())
    }
    var detailName by remember(playlist.id) { mutableStateOf(playlist.name) }
    var detailCover by remember(playlist.id) { mutableStateOf(playlist.coverUrl) }
    var loading by remember(playlist.id) { mutableStateOf(false) }
    var error by remember(playlist.id) { mutableStateOf<String?>(null) }
    var playlistQuery by remember(playlist.id) { mutableStateOf("") }
    val shownTracks = if (playlistQuery.isBlank()) {
        tracks
    } else {
        val keyword = playlistQuery.trim()
        tracks.filter {
            it.title.contains(keyword, ignoreCase = true) ||
                it.artists.contains(keyword, ignoreCase = true) ||
                it.album.contains(keyword, ignoreCase = true)
        }
    }

    LaunchedEffect(playlist.id, playlist.platform) {
        loading = true
        error = null
        runCatching {
            when (playlist.platform) {
                MusicPlatform.NETEASE -> {
                    if (playlist.id.startsWith("album:")) {
                        // Search 专辑 ride as "album:<id>" (iOS); the
                        // album page reads /v1/album/<id> like the
                        // player's album page.
                        val albumId = playlist.id.removePrefix("album:")
                            .toLongOrNull()
                            ?: error(t("这个歌单暂时打不开"))
                        val response = NeteaseWebClient(context)
                            .weapi("/v1/album/$albumId")
                        val album = response.optJSONObject("album")
                        detailName = album?.optString("name")
                            ?.takeIf { it.isNotBlank() } ?: detailName
                        detailCover = album?.optString("picUrl")
                            ?.takeIf { it.isNotBlank() } ?: detailCover
                        NeteaseTrackJson.parseArray(
                            response.optJSONArray("songs"),
                        )
                    } else {
                        val id = playlist.id.toLongOrNull()
                            ?: error(t("这个歌单暂时打不开"))
                        val detail = env.repository.playlistDetail(id)
                        detailName = detail.summary.name
                        detailCover = detail.summary.coverImgUrl ?: detailCover
                        detail.tracks.map { it.toTrack() }
                    }
                }
                MusicPlatform.QQ -> {
                    val qq = env.clients[MusicPlatform.QQ] as? QQPlatformClientImpl
                        ?: error(t("QQ音乐暂未接通"))
                    val detail = qq.playlistDetail(playlist.id)
                    detailName = detail.playlist.name
                    detailCover = detail.playlist.coverUrl ?: detailCover
                    detail.tracks
                }
                MusicPlatform.SODA -> {
                    val soda = env.clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
                        ?: error(t("汽水音乐暂未接通"))
                    val (summary, sodaTracks) = soda.playlistDetail(playlist)
                    detailName = summary.name
                    detailCover = summary.coverUrl ?: detailCover
                    sodaTracks
                }
            }
        }.onSuccess { loaded ->
            RunLog.info(
                "playlist",
                "歌单加载成功（${playlist.platform.displayName}）：《$detailName》，" +
                    "${loaded.size} 首",
            )
            tracks = loaded
        }
            .onFailure { failure ->
                RunLog.warn(
                    "playlist",
                    "歌单加载失败（${playlist.platform.displayName}）：《${playlist.name}》" +
                        " id=${playlist.id}",
                    failure,
                )
                error = t("歌单加载失败，请稍后重试")
            }
        loading = false
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
            .pointerInput(Unit) { detectTapGestures { } },
    ) {
        SubPageHeader(title = t("歌单"), onBack = onBack)
        LazyColumn(modifier = Modifier.fillMaxSize()) {
            item {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Spacer(Modifier.height(12.dp))
                    Box {
                        RemoteCover(
                            url = detailCover,
                            modifier = Modifier.size(192.dp),
                            cornerRadius = 16.dp,
                            shadowElevation = 12.dp,
                        )
                        PlayCountBadge(
                            playCount = playlist.playCount,
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .padding(10.dp),
                        )
                    }
                    Spacer(Modifier.height(20.dp))
                    Text(
                        text = detailName,
                        style = MaterialTheme.typography.headlineSmall,
                        color = MaterialTheme.colorScheme.onSurface,
                        textAlign = TextAlign.Center,
                    )
                    Spacer(Modifier.height(8.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        SourceBadge(playlist.platform)
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = buildString {
                                if (playlist.trackCount > 0) append(t("%lld 首", playlist.trackCount))
                                if (playlist.playCount > 0) {
                                    if (isNotEmpty()) append(" · ")
                                    append(t("播放 %@", formatPlayCount(playlist.playCount)))
                                }
                            }.ifBlank { t("%@歌单", t(playlist.platform.displayName)) },
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    playlist.description?.takeIf { it.isNotBlank() }?.let { description ->
                        Spacer(Modifier.height(10.dp))
                        Text(
                            text = description,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            textAlign = TextAlign.Center,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Spacer(Modifier.height(20.dp))
                    Row(modifier = Modifier.fillMaxWidth()) {
                        Button(
                            onClick = { if (tracks.isNotEmpty()) env.play(tracks, 0) },
                            enabled = tracks.isNotEmpty(),
                            shape = RoundedCornerShape(50),
                            colors = ButtonDefaults.buttonColors(
                                containerColor = MaterialTheme.colorScheme.primary,
                                contentColor = MaterialTheme.colorScheme.onPrimary,
                            ),
                            modifier = Modifier.weight(1f).height(46.dp),
                        ) {
                            PinelyIcon(
                                glyph = PinelyGlyph.Play,
                                color = MaterialTheme.colorScheme.onPrimary,
                                size = 15.dp,
                            )
                            Spacer(Modifier.width(7.dp))
                            Text(t("播放全部"), style = MaterialTheme.typography.titleSmall)
                        }
                        Spacer(Modifier.width(12.dp))
                        Button(
                            onClick = {
                                if (tracks.isNotEmpty()) {
                                    if (!env.engine.shuffle) env.engine.toggleShuffle()
                                    env.play(tracks, tracks.indices.random())
                                }
                            },
                            enabled = tracks.isNotEmpty(),
                            shape = RoundedCornerShape(50),
                            colors = ButtonDefaults.buttonColors(
                                containerColor = MaterialTheme.colorScheme.surfaceVariant,
                                contentColor = MaterialTheme.colorScheme.onSurface,
                            ),
                            modifier = Modifier.weight(1f).height(46.dp),
                        ) {
                            PinelyIcon(
                                glyph = PinelyGlyph.Shuffle,
                                color = MaterialTheme.colorScheme.onSurface,
                                size = 17.dp,
                            )
                            Spacer(Modifier.width(7.dp))
                            Text(t("随机播放"), style = MaterialTheme.typography.titleSmall)
                        }
                    }
                    Spacer(Modifier.height(16.dp))
                    // 歌单内搜索 (iOS supportsPlaylistSearch).
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(50))
                            .background(
                                MaterialTheme.colorScheme.surfaceVariant,
                            )
                            .padding(horizontal = 16.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        PinelyIcon(
                            glyph = PinelyGlyph.Search,
                            color = MaterialTheme.colorScheme
                                .onSurfaceVariant,
                            size = 16.dp,
                        )
                        Spacer(Modifier.width(8.dp))
                        Box(modifier = Modifier.weight(1f)) {
                            if (playlistQuery.isEmpty()) {
                                Text(
                                    text = t("搜索歌曲、歌手"),
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme
                                        .onSurfaceVariant,
                                )
                            }
                            BasicTextField(
                                value = playlistQuery,
                                onValueChange = { playlistQuery = it },
                                singleLine = true,
                                textStyle = MaterialTheme.typography
                                    .bodyMedium.copy(
                                        color = MaterialTheme.colorScheme
                                            .onSurface,
                                    ),
                                cursorBrush = SolidColor(
                                    MaterialTheme.colorScheme.onSurface,
                                ),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        if (playlistQuery.isNotEmpty()) {
                            Box(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .clickable { playlistQuery = "" }
                                    .padding(4.dp),
                            ) {
                                PinelyIcon(
                                    glyph = PinelyGlyph.Close,
                                    color = MaterialTheme.colorScheme
                                        .onSurfaceVariant,
                                    size = 14.dp,
                                )
                            }
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                }
            }
            if (loading) {
                item {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 18.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        CenterLoading()
                        Text(
                            text = t("正在加载歌单，搜索结果会继续更新…"),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme
                                .onSurfaceVariant,
                        )
                    }
                }
            }
            error?.let { text ->
                item {
                    Column {
                        if (playlist.trackCount > 0 &&
                            tracks.size < playlist.trackCount
                        ) {
                            Text(
                                text = t("歌单未完整加载，搜索结果可能不完整"),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme
                                    .onSurfaceVariant,
                                textAlign = TextAlign.Center,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 24.dp, vertical = 6.dp),
                            )
                        }
                        LoadErrorHint(text = text, onRetry = env.refresh)
                    }
                }
            }
            itemsIndexed(
                shownTracks,
                key = { _, track -> "detail-${track.key}" },
            ) { index, track ->
                TrackRow(
                    track = track,
                    isCurrent = env.currentKey == track.key,
                    isFavorite = track.key in env.favoriteKeys,
                    loading = env.loadingKey == track.key,
                    onClick = { env.play(shownTracks, index) },
                    onFavorite = { env.toggleFavorite(track) },
                )
            }
            item { Spacer(Modifier.height(BottomBarSpace)) }
        }
    }
}

// ---------------------------------------------------------------------------
// 第二阶段子页面分发（设置/账号/插件/资料库/货架等独立文件页面）
// ---------------------------------------------------------------------------

@Composable
private fun SubPageContent(
    env: PinelyEnv,
    page: SubPage,
    onBack: () -> Unit,
    onCheckUpdate: () -> Unit,
) {
    when (page) {
        SubPage.Settings -> SettingsPage(
            settings = env.settings,
            store = env.store,
            pluginManager = env.pluginManager,
            versionName = "0.1.1-Beta1",
            onBack = onBack,
            onOpenAccounts = { env.openSubPage(SubPage.Accounts) },
            onOpenPlugins = { env.openSubPage(SubPage.Plugins) },
            onOpenAudioSources = { env.openSubPage(SubPage.AudioSources) },
            onCheckUpdate = onCheckUpdate,
            onCommonPlatformChanged = env.commonPlatformChanged,
            message = env.message,
        )
        SubPage.Accounts -> AccountsPage(
            store = env.store,
            clients = env.clients,
            onBack = onBack,
            onLoginNetease = env.login,
            onAccountsChanged = env.accountsChanged,
            message = env.message,
            pluginManager = env.pluginManager,
            onOpenPlugins = { env.openSubPage(SubPage.Plugins) },
        )
        SubPage.Plugins -> PluginsPage(
            pluginManager = env.pluginManager,
            store = env.store,
            onBack = onBack,
            message = env.message,
            settings = env.settings,
            runtime = env.pluginRuntime,
        )
        SubPage.AudioSources -> AudioSourcesPage(
            store = env.store,
            pluginManager = env.pluginManager,
            onBack = onBack,
            onOpenPlugins = { env.openSubPage(SubPage.Plugins) },
            message = env.message,
        )
        SubPage.Downloaded -> DownloadedPage(
            onBack = onBack, play = env.play, message = env.message,
        )
        SubPage.Library -> LibraryPage(
            store = env.store,
            onBack = onBack,
            play = env.play,
            openPlaylist = env.openPlaylist,
            message = env.message,
        )
        SubPage.LocalMusic -> LocalMusicPage(
            onBack = onBack, play = env.play, message = env.message,
        )
        SubPage.Report -> ListeningReportPage(
            clients = env.clients, onBack = onBack, message = env.message,
        )
        SubPage.LocalPlaylists -> LocalPlaylistsPage(
            store = env.store, onBack = onBack, play = env.play, message = env.message,
            openPlatformPlaylist = env.openPlaylist,
        )
        SubPage.Recent -> RecentPlaysPage(
            store = env.store,
            clients = env.clients,
            onBack = onBack,
            play = env.play,
            message = env.message,
        )
        SubPage.QQBrowse -> QQBrowsePage(
            clients = env.clients,
            onBack = onBack,
            openPlaylist = env.openPlaylist,
            play = env.play,
            message = env.message,
        )
        SubPage.SodaScenes -> SodaScenesPage(
            clients = env.clients,
            onBack = onBack,
            openPlaylist = env.openPlaylist,
            play = env.play,
            message = env.message,
        )
        SubPage.CrossPlatform -> CrossPlatformPage(
            store = env.store,
            clients = env.clients,
            onBack = onBack,
            openPlaylist = env.openPlaylist,
            play = env.play,
            message = env.message,
        )
    }
}

// ---------------------------------------------------------------------------
// 网易云扫码登录
// ---------------------------------------------------------------------------

@Composable
private fun NeteaseQrLoginDialog(
    repository: NeteaseRepository,
    onDismiss: () -> Unit,
    onAuthenticated: (nickname: String?, avatarUrl: String?) -> Unit,
) {
    var attempt by remember { mutableIntStateOf(0) }
    var session by remember { mutableStateOf<QrLoginSession?>(null) }
    var status by remember { mutableStateOf(t("正在生成登录二维码…")) }
    var error by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(attempt) {
        session = null
        error = null
        status = t("正在生成登录二维码…")
        RunLog.info("login", "网易云扫码登录：开始生成二维码")
        runCatching { repository.beginQrLogin() }
            .onSuccess {
                RunLog.info("login", "网易云扫码登录：二维码已生成，等待扫码")
                session = it
                status = t("使用网易云音乐 App 扫码登录")
            }
            .onFailure {
                error = humanError(t("二维码生成失败，请稍后重试"), it)
                status = t("二维码生成失败")
            }
    }

    LaunchedEffect(session?.key) {
        val key = session?.key ?: return@LaunchedEffect
        var transientFailures = 0
        var polls = 0
        var lastState: String? = null
        while (true) {
            delay(1_500L)
            polls += 1
            if (polls > 120) {
                RunLog.warn("login", "网易云扫码登录：二维码超时未扫码")
                status = t("二维码已超时，请生成新二维码")
                return@LaunchedEffect
            }
            val result = runCatching { repository.checkQrLogin(key) }
            if (result.isFailure) {
                transientFailures += 1
                error = if (transientFailures >= 3) {
                    t("网络或网易云风控暂时不可用，请稍后重试")
                } else {
                    humanError(t("登录状态查询失败，正在重试"), result.exceptionOrNull())
                }
                continue
            }
            transientFailures = 0
            val login = result.getOrThrow()
            // Stage transitions only — the poll itself runs every
            // 1.5 s and must not fill the log.
            if (login.state != lastState) {
                when (login.state) {
                    "scanned" -> RunLog.info(
                        "login", "网易云扫码登录：已扫码，等待确认",
                    )
                    "expired" -> RunLog.warn(
                        "login", "网易云扫码登录：二维码已过期",
                    )
                    else -> Unit
                }
                lastState = login.state
            }
            if (login.code == -462L || login.code == -460L) {
                RunLog.logThrottled(
                    RunLog.Level.WARN,
                    "login",
                    "netease-qr-verify",
                    "网易云扫码登录被风控拦截，要求完成验证（code=${login.code}）",
                )
            }
            status = when {
                login.state == "waiting" -> t("等待扫码…")
                login.state == "scanned" -> t("已扫码，请在网易云里确认登录")
                login.state == "success" -> t("登录成功")
                login.state == "expired" -> t("二维码已过期，点「新二维码」")
                login.code == -462L || login.code == -460L -> t("网易云要求完成验证，请稍后重试")
                else -> t("等待网易云确认…")
            }
            when (login.state) {
                "success" -> {
                    onAuthenticated(login.nickname, login.avatarUrl)
                    return@LaunchedEffect
                }
                "expired" -> return@LaunchedEffect
            }
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(t("网易云扫码登录")) },
        text = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                session?.url?.let { value ->
                    val bitmap = remember(value) { qrCodeBitmap(value) }
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(14.dp))
                            .background(Color.White)
                            .padding(12.dp),
                    ) {
                        Image(
                            bitmap = bitmap,
                            contentDescription = t("网易云登录二维码"),
                            modifier = Modifier.size(224.dp),
                        )
                    }
                    Spacer(Modifier.height(14.dp))
                }
                Text(
                    text = status,
                    style = MaterialTheme.typography.bodyMedium,
                    textAlign = TextAlign.Center,
                )
                error?.let { text ->
                    Spacer(Modifier.height(6.dp))
                    Text(
                        text = text,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { attempt += 1 }) { Text(t("新二维码")) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(t("取消")) }
        },
    )
}

// ---------------------------------------------------------------------------
// 毛玻璃迷你播放条 + 胶囊底栏 + 独立搜索圆钮
// ---------------------------------------------------------------------------

@Composable
private fun MiniPlayer(
    track: Track,
    isPlaying: Boolean,
    onExpand: () -> Unit,
    onPrevious: () -> Unit,
    onToggle: () -> Unit,
    onNext: () -> Unit,
) {
    GlassPill(modifier = Modifier.fillMaxWidth(), cornerRadius = 50.dp) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onExpand)
                .padding(start = 6.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RemoteCover(
                url = track.coverUrl,
                modifier = Modifier.size(34.dp),
                cornerRadius = 8.dp,
                shadowElevation = 2.dp,
            )
            Spacer(Modifier.width(8.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = track.title.ifBlank { t("未知歌曲") },
                    fontSize = 12.5.sp,
                    lineHeight = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(1.dp))
                Text(
                    text = track.artists.ifBlank { t(track.platform.displayName) },
                    fontSize = 11.sp,
                    lineHeight = 13.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            MiniControl(glyph = PinelyGlyph.Prev, size = 19.dp, onClick = onPrevious)
            MiniControl(
                glyph = if (isPlaying) PinelyGlyph.Pause else PinelyGlyph.Play,
                size = 21.dp,
                dark = true,
                onClick = onToggle,
            )
            MiniControl(glyph = PinelyGlyph.Next, size = 19.dp, onClick = onNext)
        }
    }
}

@Composable
private fun MiniControl(
    glyph: PinelyGlyph,
    size: androidx.compose.ui.unit.Dp,
    dark: Boolean = false,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .clip(CircleShape)
            .clickable(onClick = onClick)
            .padding(horizontal = 6.dp, vertical = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        PinelyIcon(
            glyph = glyph,
            color = if (dark) {
                MaterialTheme.colorScheme.onSurface
            } else {
                MaterialTheme.colorScheme.onSurfaceVariant
            },
            size = size,
        )
    }
}

@Composable
private fun PinelyTabBar(
    selected: PinelyTab?,
    onSelect: (PinelyTab) -> Unit,
    modifier: Modifier = Modifier,
) {
    GlassPill(modifier = modifier, cornerRadius = 50.dp) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(3.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            PinelyTab.entries.forEach { tab ->
                val isSelected = tab == selected
                // 蓝色例外：底栏选中态（蓝图标蓝字 + 灰胶囊底）。
                val color = if (isSelected) {
                    PinelyColors.SpecifiedBlue
                } else {
                    MaterialTheme.colorScheme.onSurface
                }
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(50))
                        .background(
                            if (isSelected) {
                                MaterialTheme.colorScheme.onSurface.copy(alpha = 0.09f)
                            } else {
                                Color.Transparent
                            },
                        )
                        .clickable { onSelect(tab) }
                        .padding(top = 4.dp, bottom = 3.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    PinelyIcon(
                        glyph = tab.glyph,
                        color = color,
                        size = 20.dp,
                        cutout = MaterialTheme.colorScheme.surface,
                    )
                    Spacer(Modifier.height(1.dp))
                    Text(
                        text = t(tab.label),
                        fontSize = 10.sp,
                        lineHeight = 12.sp,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                        color = color,
                        // 界面大小拉到 200% 时每格只剩约 24dp，长译文
                        // 单行省略，别把胶囊撑高或挤重叠。
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

@Composable
private fun SearchRoundButton(active: Boolean, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .size(46.dp)
            .shadow(elevation = 14.dp, shape = CircleShape, clip = false)
            .clip(CircleShape)
            .background(
                if (active) {
                    MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.95f)
                } else {
                    MaterialTheme.colorScheme.surface.copy(alpha = 0.82f)
                },
            )
            .border(
                width = 0.7.dp,
                color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f),
                shape = CircleShape,
            )
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        PinelyIcon(
            glyph = PinelyGlyph.Search,
            color = if (active) {
                PinelyColors.SpecifiedBlue
            } else {
                MaterialTheme.colorScheme.onSurface
            },
            size = 20.dp,
        )
    }
}

// ---------------------------------------------------------------------------
// 全屏播放页
// ---------------------------------------------------------------------------

@Composable
private fun FullPlayerScreen(
    env: PinelyEnv,
    track: Track,
    lyrics: List<LyricLine>,
    lyricsLoading: Boolean = false,
    sourceBanner: String?,
    onClose: () -> Unit,
    onSleepTimer: (Int) -> Unit,
) {
    val engine = env.engine
    val context = LocalContext.current
    var showMenu by remember { mutableStateOf(false) }
    val durationMs = if (engine.durationMs > 0) engine.durationMs else track.durationMs
    val isFavorite = track.key in env.favoriteKeys

    Box(modifier = Modifier.fillMaxSize()) {
        ImmersivePlayerScreen(
            track = track,
            lyrics = lyrics,
            lyricsLoading = lyricsLoading,
            isPlaying = engine.isPlaying,
            positionMs = engine.positionMs.coerceAtLeast(0L),
            durationMs = durationMs,
            isFavorite = isFavorite,
            settings = env.settings,
            queueContent = { PlayerQueueList(env = env) },
            onClose = onClose,
            onTogglePlay = { engine.toggle() },
            onPrevious = { engine.previous() },
            onNext = { engine.next() },
            onSeek = { engine.seekTo(it) },
            onToggleFavorite = { env.toggleFavorite(track) },
            onMore = { showMenu = true },
            onOpenComments = { env.openComments(track) },
            onOpenRoam = {
                onClose()
                env.openRoam()
            },
            onVolume = {
                val audio = context.getSystemService(
                    android.content.Context.AUDIO_SERVICE,
                ) as? android.media.AudioManager
                audio?.adjustStreamVolume(
                    android.media.AudioManager.STREAM_MUSIC,
                    android.media.AudioManager.ADJUST_SAME,
                    android.media.AudioManager.FLAG_SHOW_UI,
                )
            },
        )
        if (showMenu) {
            PlayerMoreMenu(
                track = track,
                settings = env.settings,
                isFavorite = isFavorite,
                onDismiss = { showMenu = false },
                onToggleFavorite = { env.toggleFavorite(track) },
                onSwitchSource = { platform ->
                    showMenu = false
                    env.switchSource(track, platform)
                },
                onOpenComments = { env.openComments(track) },
                onDownload = {
                    LibraryData.downloads(context)
                        .enqueue(track, env.settings.audioQuality.neteaseLevel)
                    env.message(t("已加入下载"))
                },
                onSleepTimer = onSleepTimer,
                message = env.message,
            )
        }
        SourceSwitchBanner(
            sourceName = sourceBanner,
            modifier = Modifier
                .align(Alignment.TopCenter)
                .statusBarsPadding()
                .padding(top = 56.dp),
        )
    }
}

@Composable
private fun PlayerBottomItem(
    glyph: PinelyGlyph,
    label: String,
    active: Boolean,
    activeColor: Color,
    onClick: () -> Unit,
) {
    val color = if (active) activeColor else Color.White.copy(alpha = 0.75f)
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .clip(RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 6.dp),
    ) {
        PinelyIcon(glyph = glyph, color = color, size = 20.dp)
        Spacer(Modifier.height(3.dp))
        Text(text = label, style = MaterialTheme.typography.labelSmall, color = color)
    }
}

@Composable
private fun PlayerLyricsList(
    lyrics: List<LyricLine>,
    activeIndex: Int,
    showTranslation: Boolean = true,
) {
    val listState = rememberLazyListState()
    LaunchedEffect(activeIndex) {
        if (activeIndex >= 0) {
            listState.animateScrollToItem((activeIndex - 2).coerceAtLeast(0))
        }
    }
    LazyColumn(
        state = listState,
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(vertical = 18.dp),
    ) {
        itemsIndexed(lyrics, key = { index, line -> "lyric-$index-${line.timeMs}" }) { index, line ->
            val isActive = index == activeIndex
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = if (isActive) 9.dp else 6.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    text = line.text,
                    style = if (isActive) {
                        MaterialTheme.typography.titleLarge
                    } else {
                        MaterialTheme.typography.bodyLarge
                    },
                    fontWeight = if (isActive) FontWeight.Bold else FontWeight.Normal,
                    color = Color.White.copy(alpha = if (isActive) 1f else 0.45f),
                    textAlign = TextAlign.Center,
                )
                line.translation?.takeIf { showTranslation && it.isNotBlank() }?.let { translation ->
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = translation,
                        style = MaterialTheme.typography.bodySmall,
                        color = Color.White.copy(alpha = if (isActive) 0.8f else 0.35f),
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }
    }
}

@Composable
private fun PlayerQueueList(env: PinelyEnv) {
    val queue = env.engine.queue
    val currentIndex = env.engine.currentIndex
    val listState = rememberLazyListState()
    LaunchedEffect(Unit) {
        if (currentIndex in queue.indices) {
            listState.scrollToItem((currentIndex - 2).coerceAtLeast(0))
        }
    }
    Column(modifier = Modifier.fillMaxSize()) {
        if (queue.isEmpty()) {
            Box(
                modifier = Modifier.fillMaxSize(),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = t("播放队列是空的"),
                    style = MaterialTheme.typography.bodyMedium,
                    color = Color.White.copy(alpha = 0.6f),
                )
            }
            return@Column
        }
        Text(
            text = t("播放队列 · %lld 首", queue.size),
            style = MaterialTheme.typography.labelLarge,
            color = Color.White.copy(alpha = 0.85f),
            modifier = Modifier.padding(vertical = 10.dp),
        )
        LazyColumn(state = listState, modifier = Modifier.fillMaxSize()) {
            itemsIndexed(queue, key = { index, item -> "queue-$index-${item.key}" }) { index, item ->
                val isCurrent = index == currentIndex
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(
                            if (isCurrent) Color.White.copy(alpha = 0.14f) else Color.Transparent,
                        )
                        .clickable { env.play(queue, index) }
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (isCurrent) {
                        PinelyIcon(
                            glyph = PinelyGlyph.Wave,
                            color = Color.White,
                            size = 15.dp,
                            modifier = Modifier.width(24.dp),
                        )
                    } else {
                        Spacer(Modifier.width(24.dp))
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = item.title.ifBlank { t("未知歌曲") },
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = if (isCurrent) FontWeight.Bold else FontWeight.Normal,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Spacer(Modifier.height(1.dp))
                        Text(
                            text = item.artists.ifBlank { t(item.platform.displayName) },
                            style = MaterialTheme.typography.bodySmall,
                            color = Color.White.copy(alpha = 0.65f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (item.durationMs > 0) {
                        Text(
                            text = formatDuration(item.durationMs),
                            style = MaterialTheme.typography.labelSmall,
                            color = Color.White.copy(alpha = 0.6f),
                        )
                    }
                }
            }
        }
    }
}
