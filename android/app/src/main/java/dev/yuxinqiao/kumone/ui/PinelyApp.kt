package dev.yuxinqiao.kumone.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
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
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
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
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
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
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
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
import dev.yuxinqiao.kumone.data.AudioSourceItem
import dev.yuxinqiao.kumone.data.LocalStore
import dev.yuxinqiao.kumone.data.LyricLine
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.NeteaseRepository
import dev.yuxinqiao.kumone.data.NotConnectedException
import dev.yuxinqiao.kumone.data.PlatformClient
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.QQMusicClient
import dev.yuxinqiao.kumone.data.SodaMusicClient
import dev.yuxinqiao.kumone.data.QrLoginSession
import dev.yuxinqiao.kumone.data.Track
import dev.yuxinqiao.kumone.playback.PlayerEngine
import dev.yuxinqiao.kumone.playback.RepeatMode
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Pinely Android Beta1 main UI. Five tabs mirror iOS （推荐/精选/漫游/搜索/我的）.
 * Navigation is a local state machine (no navigation library). Playback goes
 * through playback.PlayerEngine; NetEase is the only wired platform in Beta1,
 * QQ音乐/汽水音乐 surfaces say 「Beta1 未接通」instead of faking success.
 */

private enum class PinelyTab(val label: String, val glyph: String) {
    Recommend("推荐", "⌂"),
    Explore("精选", "▦"),
    Roam("漫游", "◎"),
    Search("搜索", "⌕"),
    Mine("我的", "◉"),
}

private enum class TrackListKind { Favorites, Daily, Recent }

private data class TrackListRoute(val title: String, val kind: TrackListKind)

/** Everything sub-screens need, rebuilt each recomposition with fresh values. */
private class PinelyEnv(
    val repository: NeteaseRepository,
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
    val play: (List<Track>, Int) -> Unit,
    val toggleFavorite: (Track) -> Unit,
    val openPlaylist: (Playlist) -> Unit,
    val openTrackList: (TrackListRoute) -> Unit,
    val login: () -> Unit,
    val logout: () -> Unit,
    val message: (String) -> Unit,
    val openSettings: () -> Unit,
    val openAccounts: () -> Unit,
    val openPlaceholder: (String, String) -> Unit,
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

@Composable
fun PinelyApp() {
    val context = LocalContext.current
    val repository = remember { NeteaseRepository(context) }
    val store = remember { LocalStore(context) }
    val engine = remember { PlayerEngine(context) }
    val scope = rememberCoroutineScope()

    var tab by remember { mutableStateOf(PinelyTab.Recommend) }
    var detailPlaylist by remember { mutableStateOf<Playlist?>(null) }
    var trackListRoute by remember { mutableStateOf<TrackListRoute?>(null) }
    var showSettings by remember { mutableStateOf(false) }
    var showAccounts by remember { mutableStateOf(false) }
    var placeholder by remember { mutableStateOf<Pair<String, String>?>(null) }
    var playerExpanded by remember { mutableStateOf(false) }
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
    var banner by remember { mutableStateOf<String?>(null) }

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
        engine.resolver = { track ->
            when (track.platform) {
                MusicPlatform.NETEASE -> {
                    val id = track.id.toLongOrNull()
                        ?: throw IllegalStateException("网易云歌曲 id 无效：${track.id}")
                    repository.resolvePlayback(id).url
                }
                MusicPlatform.QQ, MusicPlatform.SODA ->
                    throw NotConnectedException("${track.platform.displayName} Beta1 未接通")
            }
        }
        engine.onTrackStarted = { track ->
            store.recordRecent(track)
            store.saveQueue(engine.queue, engine.currentIndex)
            lyrics = emptyList()
            lyricsKey = track.key
            if (track.platform == MusicPlatform.NETEASE) {
                val id = track.id.toLongOrNull()
                if (id != null) {
                    scope.launch {
                        val lines = runCatching { repository.lyrics(id) }
                            .getOrNull()
                            ?.lines
                            ?.map { LyricLine(it.timeMs, it.text, it.translation) }
                            .orEmpty()
                        if (lyricsKey == track.key) {
                            lyrics = lines
                        }
                    }
                }
            }
        }
        engine.onError = { text -> showMessage(text) }
    }

    LaunchedEffect(refreshVersion) {
        homeLoading = true
        homeError = null
        exploreError = null
        if (loggedIn) {
            val accountResult = runCatching { repository.account() }
            profile = accountResult.getOrNull()
            if (accountResult.isFailure) {
                homeError = "账号信息加载失败：${accountResult.exceptionOrNull()?.message ?: "网络不可用"}"
            }
            val dailyResult = runCatching { repository.dailySongs() }
            dailyTracks = dailyResult.getOrDefault(emptyList()).map { it.toTrack() }
            if (dailyResult.isFailure && homeError == null) {
                homeError = "每日推荐加载失败：${dailyResult.exceptionOrNull()?.message ?: "网络不可用"}"
            }
            recommended = runCatching { repository.recommendedPlaylists() }
                .getOrElse { runCatching { repository.personalizedPlaylists() }.getOrDefault(emptyList()) }
                .map { it.toPlaylist() }
            val uid = profile?.userId
            userPlaylists = if (uid != null && uid > 0) {
                runCatching { repository.userPlaylists(uid) }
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
                homeError = "推荐歌单加载失败：${result.exceptionOrNull()?.message ?: "网络不可用"}"
            }
        }
        val exploreResult = runCatching { repository.personalizedPlaylists(limit = 24) }
        personalized = exploreResult.getOrDefault(emptyList()).map { it.toPlaylist() }
        if (exploreResult.isFailure) {
            exploreError = "精选歌单加载失败：${exploreResult.exceptionOrNull()?.message ?: "网络不可用"}"
        }
        homeLoading = false
    }

    fun playTracks(tracks: List<Track>, index: Int) {
        if (tracks.isEmpty() || index !in tracks.indices) return
        loadingKey = tracks[index].key
        scope.launch {
            try {
                engine.playQueue(tracks, index)
            } catch (error: Exception) {
                showMessage(error.message ?: "播放失败")
            } finally {
                loadingKey = null
            }
        }
    }

    fun handleLoginSuccess(nickname: String?, avatarUrl: String?) {
        loggedIn = true
        loginVisible = false
        scope.launch {
            val account = runCatching { repository.account() }.getOrNull()
            val slotId = account?.userId?.takeIf { it > 0 }?.toString() ?: "netease-main"
            val existing = store.accountSlots(MusicPlatform.NETEASE)
                .firstOrNull { it.id == slotId }
            store.upsertAccountSlot(
                AccountSlot(
                    id = slotId,
                    platform = MusicPlatform.NETEASE,
                    nickname = account?.nickname ?: nickname ?: "网易云账号",
                    avatarUrl = account?.avatarUrl ?: avatarUrl,
                    customNickname = existing?.customNickname,
                    customAvatarUri = existing?.customAvatarUri,
                    active = true,
                ),
            )
            store.setActiveAccount(slotId, MusicPlatform.NETEASE)
            accountsVersion += 1
            refreshVersion += 1
            showMessage("网易云登录成功")
        }
    }

    val favoriteKeys = remember(favoritesVersion) {
        store.favorites().map { it.key }.toSet()
    }
    val accountSlots = remember(accountsVersion, refreshVersion) { store.accountSlots() }
    val commonPlatform = remember(commonVersion) { store.commonPlatform }
    val currentTrack = engine.currentTrack

    val env = PinelyEnv(
        repository = repository,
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
        play = ::playTracks,
        toggleFavorite = { track ->
            val nowFavorite = store.toggleFavorite(track)
            favoritesVersion += 1
            showMessage(if (nowFavorite) "已加入我喜欢的音乐" else "已取消收藏")
        },
        openPlaylist = { playlist -> detailPlaylist = playlist },
        openTrackList = { route -> trackListRoute = route },
        login = { loginVisible = true },
        logout = {
            repository.logout()
            loggedIn = false
            store.accountSlots(MusicPlatform.NETEASE)
                .filter { it.active }
                .forEach { store.removeAccountSlot(it.id, it.platform) }
            accountsVersion += 1
            refreshVersion += 1
            showMessage("已退出网易云登录")
        },
        message = ::showMessage,
        openSettings = { showSettings = true },
        openAccounts = { showAccounts = true },
        openPlaceholder = { title, hint -> placeholder = title to hint },
        accountsChanged = { accountsVersion += 1 },
        commonPlatformChanged = { commonVersion += 1 },
        refresh = { refreshVersion += 1 },
    )

    BackHandler(
        enabled = playerExpanded || detailPlaylist != null || trackListRoute != null ||
            showSettings || showAccounts || placeholder != null,
    ) {
        when {
            playerExpanded -> playerExpanded = false
            placeholder != null -> placeholder = null
            showAccounts -> showAccounts = false
            showSettings -> showSettings = false
            trackListRoute != null -> trackListRoute = null
            detailPlaylist != null -> detailPlaylist = null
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
        Scaffold(
            containerColor = MaterialTheme.colorScheme.background,
            bottomBar = {
                Column(
                    modifier = Modifier.background(
                        MaterialTheme.colorScheme.surface.copy(alpha = 0.94f),
                    ),
                ) {
                    if (currentTrack != null) {
                        MiniPlayer(
                            track = currentTrack,
                            isPlaying = engine.isPlaying,
                            positionMs = engine.positionMs,
                            durationMs = engine.durationMs,
                            onExpand = { playerExpanded = true },
                            onToggle = { engine.toggle() },
                            onNext = { engine.next() },
                        )
                    }
                    PinelyTabBar(
                        selected = tab,
                        onSelect = { selected ->
                            tab = selected
                            detailPlaylist = null
                            trackListRoute = null
                            showSettings = false
                            showAccounts = false
                            placeholder = null
                        },
                    )
                }
            },
        ) { innerPadding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(innerPadding)
                    .statusBarsPadding(),
            ) {
                val detail = detailPlaylist
                val route = trackListRoute
                val placeholderPage = placeholder
                when {
                    placeholderPage != null -> PlaceholderScreen(
                        title = placeholderPage.first,
                        hint = placeholderPage.second,
                        onBack = { placeholder = null },
                    )
                    showAccounts -> AccountsScreen(env = env, onBack = { showAccounts = false })
                    showSettings -> SettingsScreen(env = env, onBack = { showSettings = false })
                    route != null -> TrackListScreen(
                        env = env,
                        route = route,
                        onBack = { trackListRoute = null },
                    )
                    detail != null -> PlaylistDetailScreen(
                        env = env,
                        playlist = detail,
                        onBack = { detailPlaylist = null },
                    )
                    else -> when (tab) {
                        PinelyTab.Recommend -> RecommendScreen(env)
                        PinelyTab.Explore -> ExploreScreen(env)
                        PinelyTab.Roam -> RoamScreen(env)
                        PinelyTab.Search -> SearchScreen(env)
                        PinelyTab.Mine -> MineScreen(env)
                    }
                }
            }
        }

        if (playerExpanded && currentTrack != null) {
            FullPlayerScreen(
                env = env,
                track = currentTrack,
                lyrics = if (lyricsKey == currentTrack.key) lyrics else emptyList(),
                onClose = { playerExpanded = false },
            )
        }

        banner?.let { text ->
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .padding(horizontal = 24.dp, vertical = 10.dp),
                contentAlignment = Alignment.TopCenter,
            ) {
                Text(
                    text = text,
                    style = MaterialTheme.typography.labelLarge,
                    color = Color.White,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .shadow(elevation = 10.dp, shape = RoundedCornerShape(14.dp))
                        .clip(RoundedCornerShape(14.dp))
                        .background(Color.Black.copy(alpha = 0.82f))
                        .clickable { banner = null }
                        .padding(horizontal = 18.dp, vertical = 11.dp),
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Shared small pieces
// ---------------------------------------------------------------------------

@Composable
private fun LargeTitleHeader(title: String, subtitle: String? = null) {
    Column(modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 14.dp)) {
        Text(
            text = title,
            style = MaterialTheme.typography.displayMedium,
            color = MaterialTheme.colorScheme.onBackground,
        )
        if (subtitle != null) {
            Spacer(Modifier.height(3.dp))
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun SubPageHeader(title: String, onBack: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 8.dp, end = 20.dp, top = 8.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = "‹",
            fontSize = 30.sp,
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier
                .clip(CircleShape)
                .clickable(onClick = onBack)
                .padding(horizontal = 12.dp, vertical = 2.dp),
        )
        Text(
            text = title,
            style = MaterialTheme.typography.titleLarge,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun ErrorHint(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.error,
        modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
    )
}

@Composable
private fun GroupedCard(content: @Composable () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp)
            .shadow(elevation = 2.dp, shape = RoundedCornerShape(16.dp))
            .clip(RoundedCornerShape(16.dp))
            .background(MaterialTheme.colorScheme.surface),
    ) {
        content()
    }
}

@Composable
private fun MenuRow(
    glyph: String,
    glyphBackground: Color,
    title: String,
    subtitle: String? = null,
    titleColor: Color = MaterialTheme.colorScheme.onSurface,
    showDivider: Boolean = true,
    onClick: () -> Unit,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onClick)
                .padding(horizontal = 16.dp, vertical = 13.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = Modifier
                    .size(32.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(glyphBackground),
                contentAlignment = Alignment.Center,
            ) {
                Text(text = glyph, color = Color.White, fontSize = 16.sp)
            }
            Spacer(Modifier.width(13.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    style = MaterialTheme.typography.bodyLarge,
                    color = titleColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (subtitle != null) {
                    Text(
                        text = subtitle,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Text(
                text = "›",
                fontSize = 20.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
            )
        }
        if (showDivider) {
            HorizontalDivider(
                modifier = Modifier.padding(start = 61.dp),
                thickness = 0.5.dp,
                color = MaterialTheme.colorScheme.outlineVariant,
            )
        }
    }
}

// ---------------------------------------------------------------------------
// 推荐
// ---------------------------------------------------------------------------

@Composable
private fun RecommendScreen(env: PinelyEnv) {
    LazyColumn(modifier = Modifier.fillMaxSize()) {
        item {
            LargeTitleHeader(
                title = "推荐",
                subtitle = if (env.loggedIn) {
                    env.profile?.nickname?.let { "晚上好，$it" } ?: "为你挑的歌"
                } else {
                    "登录后同步你的歌单与每日推荐"
                },
            )
        }
        if (!env.loggedIn) {
            item {
                Spacer(Modifier.height(18.dp))
                GroupedCard {
                    Column(modifier = Modifier.padding(20.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(text = "♪", fontSize = 26.sp, color = MaterialTheme.colorScheme.onSurface)
                            Spacer(Modifier.width(10.dp))
                            Text(
                                text = "登录网易云音乐",
                                style = MaterialTheme.typography.titleMedium,
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                        }
                        Spacer(Modifier.height(8.dp))
                        Text(
                            text = "扫码登录后可听每日推荐、同步我的歌单。QQ音乐与汽水音乐登录 Beta1 未接通。",
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Spacer(Modifier.height(16.dp))
                        Button(
                            onClick = env.login,
                            shape = RoundedCornerShape(12.dp),
                            colors = ButtonDefaults.buttonColors(
                                containerColor = MaterialTheme.colorScheme.primary,
                                contentColor = MaterialTheme.colorScheme.onPrimary,
                            ),
                            modifier = Modifier.fillMaxWidth().height(46.dp),
                        ) {
                            Text("网易云扫码登录", style = MaterialTheme.typography.labelLarge)
                        }
                    }
                }
            }
        }
        env.homeError?.let { error ->
            item { ErrorHint(error) }
        }
        if (env.homeLoading && env.dailyTracks.isEmpty() && env.recommended.isEmpty()) {
            item { CenterLoading() }
        }
        if (env.loggedIn && env.dailyTracks.isNotEmpty()) {
            item {
                SectionHeader(
                    title = "每日推荐",
                    actionText = "查看全部 ›",
                    onAction = {
                        env.openTrackList(TrackListRoute("每日推荐", TrackListKind.Daily))
                    },
                )
            }
            itemsIndexed(env.dailyTracks.take(6), key = { _, track -> "daily-${track.key}" }) { index, track ->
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
        if (env.recommended.isNotEmpty()) {
            item { SectionHeader(title = if (env.loggedIn) "为你推荐" else "热门歌单") }
            item {
                LazyRow(
                    contentPadding = PaddingValues(horizontal = 20.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    items(env.recommended, key = { "rec-${it.platform}-${it.id}" }) { playlist ->
                        PlaylistCard(
                            playlist = playlist,
                            modifier = Modifier.width(152.dp),
                            onClick = { env.openPlaylist(playlist) },
                        )
                    }
                }
            }
        }
        if (!env.homeLoading && env.recommended.isEmpty() && env.dailyTracks.isEmpty()) {
            item { EmptyHint("暂时没有推荐内容，检查网络后下拉重试") }
            item {
                Box(
                    modifier = Modifier.fillMaxWidth(),
                    contentAlignment = Alignment.Center,
                ) {
                    TextButton(onClick = env.refresh) { Text("重新加载") }
                }
            }
        }
        item { Spacer(Modifier.height(28.dp)) }
    }
}

// ---------------------------------------------------------------------------
// 精选
// ---------------------------------------------------------------------------

@Composable
private fun ExploreScreen(env: PinelyEnv) {
    Column(modifier = Modifier.fillMaxSize()) {
        LargeTitleHeader(title = "精选", subtitle = "网易云精选歌单")
        env.exploreError?.let { ErrorHint(it) }
        if (env.homeLoading && env.personalized.isEmpty()) {
            CenterLoading()
        } else if (env.personalized.isEmpty()) {
            EmptyHint("精选歌单加载不到，检查网络后再试")
            Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                TextButton(onClick = env.refresh) { Text("重新加载") }
            }
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(2),
                contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 16.dp, bottom = 28.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalArrangement = Arrangement.spacedBy(22.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                gridItems(env.personalized, key = { "explore-${it.platform}-${it.id}" }) { playlist ->
                    PlaylistCard(
                        playlist = playlist,
                        onClick = { env.openPlaylist(playlist) },
                    )
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 漫游
// ---------------------------------------------------------------------------

private data class RoamScene(val name: String, val glyph: String, val start: Color, val end: Color)

private val roamScenes = listOf(
    RoamScene("通勤", "⇶", Color(0xFF0A84FF), Color(0xFF003A75)),
    RoamScene("夜晚", "☾", Color(0xFF5E5CE6), Color(0xFF1C1C54)),
    RoamScene("运动", "⚡", Color(0xFF30D158), Color(0xFF0B4D24)),
    RoamScene("专注", "◎", Color(0xFF64D2FF), Color(0xFF0B3D5C)),
    RoamScene("咖啡馆", "♨", Color(0xFFAC8E68), Color(0xFF4A3A22)),
    RoamScene("雨天", "☂", Color(0xFF8E8E93), Color(0xFF2C2C2E)),
    RoamScene("海边", "≈", Color(0xFF40C8E0), Color(0xFF0A4A5C)),
    RoamScene("公路", "➤", Color(0xFFFF9F0A), Color(0xFF6B3A00)),
    RoamScene("睡前", "☁", Color(0xFFBF5AF2), Color(0xFF3D1454)),
    RoamScene("派对", "✦", Color(0xFFFF375F), Color(0xFF6E0E28)),
    RoamScene("怀旧", "◐", Color(0xFFFFD60A), Color(0xFF6B5200)),
    RoamScene("随机", "⇄", Color(0xFF3A3A3C), Color(0xFF000000)),
)

@Composable
private fun RoamScreen(env: PinelyEnv) {
    var selected by remember { mutableStateOf(roamScenes.first()) }
    Column(modifier = Modifier.fillMaxSize()) {
        LargeTitleHeader(title = "漫游", subtitle = "选个场景，随缘听歌")
        LazyVerticalGrid(
            columns = GridCells.Fixed(3),
            contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
            modifier = Modifier.weight(1f),
        ) {
            gridItems(roamScenes, key = { it.name }) { scene ->
                val isSelected = scene == selected
                Box(
                    modifier = Modifier
                        .aspectRatio(0.92f)
                        .shadow(elevation = if (isSelected) 8.dp else 3.dp, shape = RoundedCornerShape(16.dp))
                        .clip(RoundedCornerShape(16.dp))
                        .background(Brush.linearGradient(listOf(scene.start, scene.end)))
                        .clickable { selected = scene }
                        .padding(12.dp),
                ) {
                    Column(modifier = Modifier.fillMaxSize()) {
                        Text(text = scene.glyph, fontSize = 22.sp, color = Color.White)
                        Spacer(Modifier.weight(1f))
                        Text(
                            text = scene.name,
                            style = MaterialTheme.typography.titleSmall,
                            color = Color.White,
                        )
                        if (isSelected) {
                            Text(
                                text = "已选",
                                style = MaterialTheme.typography.labelSmall,
                                color = Color.White.copy(alpha = 0.85f),
                            )
                        }
                    }
                }
            }
        }
        Column(modifier = Modifier.padding(horizontal = 20.dp)) {
            Text(
                text = "漫游引擎（汽水场景电台）Beta1 未接通，场景先摆在这儿，点了也不会假装播放。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.height(12.dp))
            Button(
                onClick = { env.message("「${selected.name}」漫游 Beta1 未接通，漫游引擎还没移植") },
                shape = RoundedCornerShape(14.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = PinelyColors.SpecifiedBlue,
                    contentColor = Color.White,
                ),
                modifier = Modifier.fillMaxWidth().height(52.dp),
            ) {
                Text("开始漫游", style = MaterialTheme.typography.titleSmall)
            }
            Spacer(Modifier.height(20.dp))
        }
    }
}

// ---------------------------------------------------------------------------
// 搜索
// ---------------------------------------------------------------------------

@Composable
private fun SearchScreen(env: PinelyEnv) {
    var query by remember { mutableStateOf("") }
    var platform by remember { mutableStateOf(MusicPlatform.NETEASE) }
    var results by remember { mutableStateOf<List<Track>>(emptyList()) }
    var total by remember { mutableLongStateOf(0L) }
    var searching by remember { mutableStateOf(false) }
    var searchError by remember { mutableStateOf<String?>(null) }
    var searched by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val qqClient = remember { QQMusicClient(context) }
    val sodaClient = remember { SodaMusicClient(context) }

    fun runSearch() {
        val keyword = query.trim()
        if (keyword.isEmpty() || searching) return
        scope.launch {
            searching = true
            searchError = null
            searched = true
            if (platform == MusicPlatform.NETEASE) {
                runCatching { env.repository.searchSongs(keyword) }
                    .onSuccess { page ->
                        results = page.songs.map { it.toTrack() }
                        total = page.total
                    }
                    .onFailure { error ->
                        results = emptyList()
                        searchError = "搜索失败：${error.message ?: "网络不可用"}"
                    }
            } else {
                // Beta1 skeleton clients: search throws NotConnectedException,
                // which we surface verbatim instead of faking results.
                val client: PlatformClient =
                    if (platform == MusicPlatform.QQ) qqClient else sodaClient
                runCatching { client.search(keyword) }
                    .onSuccess { tracks ->
                        results = tracks
                        total = tracks.size.toLong()
                    }
                    .onFailure { error ->
                        results = emptyList()
                        searchError = if (error is NotConnectedException) {
                            error.message ?: "${platform.displayName}搜索 Beta1 未接通"
                        } else {
                            "搜索失败：${error.message ?: "网络不可用"}"
                        }
                    }
            }
            searching = false
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        LargeTitleHeader(title = "搜索")
        Spacer(Modifier.height(14.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(MaterialTheme.colorScheme.surfaceVariant)
                .padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = "⌕",
                fontSize = 18.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.width(8.dp))
            Box(modifier = Modifier.weight(1f)) {
                if (query.isEmpty()) {
                    Text(
                        text = "搜索歌曲、歌手",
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
                Text(
                    text = "✕",
                    fontSize = 14.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { query = "" }
                        .padding(4.dp),
                )
            }
        }
        Spacer(Modifier.height(12.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(MaterialTheme.colorScheme.surfaceVariant)
                .padding(3.dp),
        ) {
            MusicPlatform.entries.forEach { item ->
                val isSelected = item == platform
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(8.dp))
                        .background(
                            if (isSelected) MaterialTheme.colorScheme.surface else Color.Transparent,
                        )
                        .clickable {
                            platform = item
                            results = emptyList()
                            searchError = null
                            searched = false
                        }
                        .padding(vertical = 7.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = item.displayName,
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
        }
        run {
            searchError?.let { ErrorHint(it) }
            if (searching) {
                CenterLoading()
            } else if (results.isNotEmpty()) {
                Text(
                    text = "共 $total 首",
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(start = 20.dp, top = 14.dp, bottom = 4.dp),
                )
                LazyColumn(modifier = Modifier.fillMaxSize()) {
                    itemsIndexed(results, key = { _, track -> "search-${track.key}" }) { index, track ->
                        TrackRow(
                            track = track,
                            isCurrent = env.currentKey == track.key,
                            isFavorite = track.key in env.favoriteKeys,
                            loading = env.loadingKey == track.key,
                            onClick = { env.play(results, index) },
                            onFavorite = { env.toggleFavorite(track) },
                        )
                    }
                    item { Spacer(Modifier.height(24.dp)) }
                }
            } else if (platform != MusicPlatform.NETEASE) {
                EmptyHint("${platform.displayName}搜索 Beta1 未接通\n接口骨架已建，登录与搜索还没移植")
            } else if (searched && searchError == null) {
                EmptyHint("没搜到，换个关键词试试")
            } else {
                EmptyHint("输入关键词，点键盘上的搜索")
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

    LazyColumn(modifier = Modifier.fillMaxSize()) {
        item { LargeTitleHeader(title = "我的") }
        item {
            Spacer(Modifier.height(16.dp))
            GroupedCard {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(onClick = env.openAccounts)
                        .padding(16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    RemoteCover(
                        url = activeSlot?.avatarUrl ?: env.profile?.avatarUrl,
                        modifier = Modifier.size(58.dp),
                        cornerRadius = 29.dp,
                    )
                    Spacer(Modifier.width(14.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = activeSlot?.displayName
                                ?: env.profile?.nickname
                                ?: "未登录",
                            style = MaterialTheme.typography.titleMedium,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = when {
                                env.loggedIn -> "网易云音乐 · 已登录"
                                activeSlot != null -> "${activeSlot.platform.displayName}账号"
                                else -> "点这里登录账号"
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    Text(
                        text = "›",
                        fontSize = 20.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
                    )
                }
            }
        }
        item {
            Spacer(Modifier.height(18.dp))
            GroupedCard {
                MenuRow(
                    glyph = "♥",
                    glyphBackground = PinelyColors.FavoriteRed,
                    title = "我喜欢的音乐",
                    subtitle = if (favoritesCount > 0) "$favoritesCount 首" else "还没有收藏",
                    onClick = {
                        env.openTrackList(TrackListRoute("我喜欢的音乐", TrackListKind.Favorites))
                    },
                )
                MenuRow(
                    glyph = "↓",
                    glyphBackground = PinelyColors.SpecifiedBlue,
                    title = "已下载",
                    subtitle = "Beta1 未接通下载",
                    onClick = {
                        env.openPlaceholder("已下载", "下载功能 Beta1 未接通，先在线听")
                    },
                )
                MenuRow(
                    glyph = "♫",
                    glyphBackground = PinelyColors.SpecifiedBlue,
                    title = "资料库",
                    subtitle = "Beta1 未接通",
                    onClick = {
                        env.openPlaceholder("资料库", "资料库 Beta1 未接通")
                    },
                )
                MenuRow(
                    glyph = "↺",
                    glyphBackground = Color(0xFF8E8E93),
                    title = "最近播放",
                    subtitle = if (recent.isNotEmpty()) "${recent.size} 首" else "还没有播放记录",
                    showDivider = false,
                    onClick = {
                        env.openTrackList(TrackListRoute("最近播放", TrackListKind.Recent))
                    },
                )
            }
        }
        item {
            SectionHeader(title = "我的歌单 · ${env.commonPlatform.displayName}")
        }
        if (env.commonPlatform != MusicPlatform.NETEASE) {
            item {
                GroupedCard {
                    Column(modifier = Modifier.padding(18.dp)) {
                        Text(
                            text = "${env.commonPlatform.displayName}歌单 Beta1 未接通",
                            style = MaterialTheme.typography.titleSmall,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = "常用音乐软件设成了${env.commonPlatform.displayName}，但它的登录与歌单还没移植。下方先显示网易云歌单。",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
        if (!env.loggedIn) {
            item {
                GroupedCard {
                    Column(modifier = Modifier.padding(18.dp)) {
                        Text(
                            text = "登录网易云后同步你的歌单",
                            style = MaterialTheme.typography.titleSmall,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                        Spacer(Modifier.height(12.dp))
                        Button(
                            onClick = env.login,
                            shape = RoundedCornerShape(12.dp),
                            colors = ButtonDefaults.buttonColors(
                                containerColor = MaterialTheme.colorScheme.primary,
                                contentColor = MaterialTheme.colorScheme.onPrimary,
                            ),
                            modifier = Modifier.fillMaxWidth().height(44.dp),
                        ) {
                            Text("网易云扫码登录")
                        }
                    }
                }
            }
        } else if (env.userPlaylists.isEmpty()) {
            item {
                if (env.homeLoading) {
                    CenterLoading()
                } else {
                    EmptyHint("这个账号下还没有歌单")
                }
            }
        } else {
            items(env.userPlaylists, key = { "mine-${it.platform}-${it.id}" }) { playlist ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { env.openPlaylist(playlist) }
                        .padding(horizontal = 20.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    RemoteCover(
                        url = playlist.coverUrl,
                        modifier = Modifier.size(54.dp),
                        cornerRadius = 10.dp,
                    )
                    Spacer(Modifier.width(14.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = playlist.name,
                            style = MaterialTheme.typography.titleSmall,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = "${playlist.trackCount} 首 · 播放 ${formatPlayCount(playlist.playCount)}",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    Text(
                        text = "›",
                        fontSize = 20.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
                    )
                }
            }
        }
        item {
            Spacer(Modifier.height(18.dp))
            GroupedCard {
                MenuRow(
                    glyph = "⚙",
                    glyphBackground = Color(0xFF8E8E93),
                    title = "设置",
                    subtitle = "常用音乐软件 · 查看音源",
                    onClick = env.openSettings,
                )
                MenuRow(
                    glyph = "◉",
                    glyphBackground = Color(0xFF3A3A3C),
                    title = "账号管理",
                    subtitle = "三平台多账号",
                    showDivider = false,
                    onClick = env.openAccounts,
                )
            }
            Spacer(Modifier.height(28.dp))
        }
    }
}

// ---------------------------------------------------------------------------
// 曲目列表页（收藏 / 每日推荐 / 最近播放）
// ---------------------------------------------------------------------------

@Composable
private fun TrackListScreen(env: PinelyEnv, route: TrackListRoute, onBack: () -> Unit) {
    val favorites = remember(env.favoriteKeys) { env.store.favorites() }
    val recent = remember(env.currentKey) { env.store.recentPlays() }
    val tracks = when (route.kind) {
        TrackListKind.Favorites -> favorites
        TrackListKind.Daily -> env.dailyTracks
        TrackListKind.Recent -> recent
    }
    Column(modifier = Modifier.fillMaxSize()) {
        SubPageHeader(title = route.title, onBack = onBack)
        if (tracks.isEmpty()) {
            EmptyHint(
                when (route.kind) {
                    TrackListKind.Favorites -> "还没有收藏，点歌曲右边的 ♡ 收藏"
                    TrackListKind.Daily -> "每日推荐还没加载出来"
                    TrackListKind.Recent -> "还没有播放记录"
                },
            )
        } else {
            Row(
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Button(
                    onClick = { env.play(tracks, 0) },
                    shape = RoundedCornerShape(12.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = MaterialTheme.colorScheme.primary,
                        contentColor = MaterialTheme.colorScheme.onPrimary,
                    ),
                    modifier = Modifier.height(42.dp),
                ) {
                    Text("▶  播放全部")
                }
                Spacer(Modifier.width(12.dp))
                Text(
                    text = "${tracks.size} 首",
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
                item { Spacer(Modifier.height(24.dp)) }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 歌单详情
// ---------------------------------------------------------------------------

@Composable
private fun PlaylistDetailScreen(env: PinelyEnv, playlist: Playlist, onBack: () -> Unit) {
    var tracks by remember(playlist.id, playlist.platform) { mutableStateOf<List<Track>>(emptyList()) }
    var detailName by remember(playlist.id) { mutableStateOf(playlist.name) }
    var detailCover by remember(playlist.id) { mutableStateOf(playlist.coverUrl) }
    var loading by remember(playlist.id) { mutableStateOf(false) }
    var error by remember(playlist.id) { mutableStateOf<String?>(null) }

    LaunchedEffect(playlist.id, playlist.platform) {
        if (playlist.platform != MusicPlatform.NETEASE) {
            error = "${playlist.platform.displayName}歌单 Beta1 未接通"
            return@LaunchedEffect
        }
        val id = playlist.id.toLongOrNull()
        if (id == null) {
            error = "歌单 id 无效"
            return@LaunchedEffect
        }
        loading = true
        error = null
        runCatching { env.repository.playlistDetail(id) }
            .onSuccess { detail ->
                tracks = detail.tracks.map { it.toTrack() }
                detailName = detail.summary.name
                detailCover = detail.summary.coverImgUrl ?: detailCover
            }
            .onFailure { failure ->
                error = "歌单加载失败：${failure.message ?: "网络不可用"}"
            }
        loading = false
    }

    Column(modifier = Modifier.fillMaxSize()) {
        SubPageHeader(title = "歌单", onBack = onBack)
        LazyColumn(modifier = Modifier.fillMaxSize()) {
            item {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 20.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Spacer(Modifier.height(10.dp))
                    RemoteCover(
                        url = detailCover,
                        modifier = Modifier.size(212.dp),
                        cornerRadius = 18.dp,
                    )
                    Spacer(Modifier.height(18.dp))
                    Text(
                        text = detailName,
                        style = MaterialTheme.typography.headlineSmall,
                        color = MaterialTheme.colorScheme.onSurface,
                        textAlign = TextAlign.Center,
                    )
                    Spacer(Modifier.height(6.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        SourceBadge(playlist.platform)
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = buildString {
                                if (playlist.trackCount > 0) append("${playlist.trackCount} 首")
                                if (playlist.playCount > 0) {
                                    if (isNotEmpty()) append(" · ")
                                    append("播放 ${formatPlayCount(playlist.playCount)}")
                                }
                            }.ifBlank { "网易云歌单" },
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    playlist.description?.takeIf { it.isNotBlank() }?.let { description ->
                        Spacer(Modifier.height(8.dp))
                        Text(
                            text = description,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            textAlign = TextAlign.Center,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Spacer(Modifier.height(18.dp))
                    Row(modifier = Modifier.fillMaxWidth()) {
                        Button(
                            onClick = { if (tracks.isNotEmpty()) env.play(tracks, 0) },
                            enabled = tracks.isNotEmpty(),
                            shape = RoundedCornerShape(13.dp),
                            colors = ButtonDefaults.buttonColors(
                                containerColor = MaterialTheme.colorScheme.primary,
                                contentColor = MaterialTheme.colorScheme.onPrimary,
                            ),
                            modifier = Modifier.weight(1f).height(48.dp),
                        ) {
                            Text("▶  播放全部", style = MaterialTheme.typography.titleSmall)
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
                            shape = RoundedCornerShape(13.dp),
                            colors = ButtonDefaults.buttonColors(
                                containerColor = MaterialTheme.colorScheme.surfaceVariant,
                                contentColor = MaterialTheme.colorScheme.onSurface,
                            ),
                            modifier = Modifier.weight(1f).height(48.dp),
                        ) {
                            Text("⇄  随机播放", style = MaterialTheme.typography.titleSmall)
                        }
                    }
                    Spacer(Modifier.height(14.dp))
                }
            }
            if (loading && tracks.isEmpty()) {
                item { CenterLoading() }
            }
            error?.let { text ->
                item { ErrorHint(text) }
            }
            itemsIndexed(tracks, key = { _, track -> "detail-${track.key}" }) { index, track ->
                TrackRow(
                    track = track,
                    isCurrent = env.currentKey == track.key,
                    isFavorite = track.key in env.favoriteKeys,
                    loading = env.loadingKey == track.key,
                    onClick = { env.play(tracks, index) },
                    onFavorite = { env.toggleFavorite(track) },
                )
            }
            item { Spacer(Modifier.height(28.dp)) }
        }
    }
}

// ---------------------------------------------------------------------------
// 占位页
// ---------------------------------------------------------------------------

@Composable
private fun PlaceholderScreen(title: String, hint: String, onBack: () -> Unit) {
    Column(modifier = Modifier.fillMaxSize()) {
        SubPageHeader(title = title, onBack = onBack)
        EmptyHint(hint)
    }
}

// ---------------------------------------------------------------------------
// 设置
// ---------------------------------------------------------------------------

@Composable
private fun SettingsScreen(env: PinelyEnv, onBack: () -> Unit) {
    var common by remember { mutableStateOf(env.store.commonPlatform) }
    var sources by remember { mutableStateOf(env.store.audioSources()) }

    fun persistSources(updated: List<AudioSourceItem>) {
        sources = updated
        env.store.saveAudioSources(updated)
    }

    LazyColumn(modifier = Modifier.fillMaxSize()) {
        item { SubPageHeader(title = "设置", onBack = onBack) }
        item { SectionHeader(title = "常用音乐软件") }
        item {
            GroupedCard {
                MusicPlatform.entries.forEachIndexed { index, platform ->
                    Column {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    common = platform
                                    env.store.commonPlatform = platform
                                    env.commonPlatformChanged()
                                }
                                .padding(horizontal = 16.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = platform.displayName,
                                style = MaterialTheme.typography.bodyLarge,
                                color = MaterialTheme.colorScheme.onSurface,
                                modifier = Modifier.weight(1f),
                            )
                            if (platform == common) {
                                Text(
                                    text = "✓",
                                    fontSize = 17.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = MaterialTheme.colorScheme.onSurface,
                                )
                            }
                        }
                        if (index < MusicPlatform.entries.lastIndex) {
                            HorizontalDivider(
                                modifier = Modifier.padding(start = 16.dp),
                                thickness = 0.5.dp,
                                color = MaterialTheme.colorScheme.outlineVariant,
                            )
                        }
                    }
                }
            }
            Text(
                text = "只影响「我喜欢的歌」「我的歌单」优先显示哪个平台，不干预音源播放顺序。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 10.dp),
            )
        }
        item { SectionHeader(title = "查看音源") }
        item {
            GroupedCard {
                sources.forEachIndexed { index, source ->
                    Column {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = source.name,
                                    style = MaterialTheme.typography.bodyLarge,
                                    color = MaterialTheme.colorScheme.onSurface,
                                )
                                source.note?.let { note ->
                                    Text(
                                        text = note,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                            }
                            Text(
                                text = "↑",
                                fontSize = 17.sp,
                                color = if (index == 0) {
                                    MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.3f)
                                } else {
                                    MaterialTheme.colorScheme.onSurface
                                },
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .clickable(enabled = index > 0) {
                                        val updated = sources.toMutableList()
                                        val item = updated.removeAt(index)
                                        updated.add(index - 1, item)
                                        persistSources(updated)
                                    }
                                    .padding(7.dp),
                            )
                            Text(
                                text = "↓",
                                fontSize = 17.sp,
                                color = if (index == sources.lastIndex) {
                                    MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.3f)
                                } else {
                                    MaterialTheme.colorScheme.onSurface
                                },
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .clickable(enabled = index < sources.lastIndex) {
                                        val updated = sources.toMutableList()
                                        val item = updated.removeAt(index)
                                        updated.add(index + 1, item)
                                        persistSources(updated)
                                    }
                                    .padding(7.dp),
                            )
                            Spacer(Modifier.width(4.dp))
                            Switch(
                                checked = source.enabled,
                                onCheckedChange = { checked ->
                                    persistSources(
                                        sources.map {
                                            if (it.id == source.id) it.copy(enabled = checked) else it
                                        },
                                    )
                                },
                                enabled = !source.locked,
                                colors = SwitchDefaults.colors(
                                    checkedThumbColor = MaterialTheme.colorScheme.onPrimary,
                                    checkedTrackColor = MaterialTheme.colorScheme.primary,
                                    uncheckedThumbColor = MaterialTheme.colorScheme.surface,
                                    uncheckedTrackColor = MaterialTheme.colorScheme.surfaceVariant,
                                    uncheckedBorderColor = MaterialTheme.colorScheme.outline,
                                ),
                            )
                        }
                        if (index < sources.lastIndex) {
                            HorizontalDivider(
                                modifier = Modifier.padding(start = 16.dp),
                                thickness = 0.5.dp,
                                color = MaterialTheme.colorScheme.outlineVariant,
                            )
                        }
                    }
                }
            }
            Text(
                text = "灰色歌曲（无 VIP）按此顺序依次试音源；音源给的也是试听就跳过该源，全部播不了才跳过这首。锁定音源不能关，只能排序。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 10.dp),
            )
        }
        item { SectionHeader(title = "外观") }
        item {
            GroupedCard {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "深色模式",
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = "跟随系统",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        item { SectionHeader(title = "关于") }
        item {
            GroupedCard {
                Column(modifier = Modifier.padding(16.dp)) {
                    Text(
                        text = "Pinely 0.1.1-Beta1",
                        style = MaterialTheme.typography.titleSmall,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = "安卓版，基于 iOS v0.1.7。松下听歌。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            Spacer(Modifier.height(28.dp))
        }
    }
}

// ---------------------------------------------------------------------------
// 账号管理
// ---------------------------------------------------------------------------

@Composable
private fun AccountsScreen(env: PinelyEnv, onBack: () -> Unit) {
    var slotsVersion by remember { mutableIntStateOf(0) }
    val slots = remember(slotsVersion, env.accountSlots) { env.store.accountSlots() }
    var editing by remember { mutableStateOf<AccountSlot?>(null) }
    var editName by remember { mutableStateOf("") }

    fun reload() {
        slotsVersion += 1
        env.accountsChanged()
    }

    editing?.let { slot ->
        AlertDialog(
            onDismissRequest = { editing = null },
            title = { Text("编辑昵称") },
            text = {
                Column {
                    OutlinedTextField(
                        value = editName,
                        onValueChange = { editName = it },
                        singleLine = true,
                        label = { Text("昵称") },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Spacer(Modifier.height(8.dp))
                    Text(
                        text = "只存本机，不上传到${slot.platform.displayName}，同步显示在「我的」页。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        env.store.editAccountProfile(
                            id = slot.id,
                            platform = slot.platform,
                            nickname = editName.trim().ifBlank { null },
                            avatarUri = null,
                        )
                        editing = null
                        reload()
                    },
                ) { Text("保存") }
            },
            dismissButton = {
                TextButton(onClick = { editing = null }) { Text("取消") }
            },
        )
    }

    LazyColumn(modifier = Modifier.fillMaxSize()) {
        item { SubPageHeader(title = "账号管理", onBack = onBack) }
        MusicPlatform.entries.forEach { platform ->
            item(key = "accounts-header-${platform.name}") {
                SectionHeader(title = platform.displayName)
            }
            val platformSlots = slots.filter { it.platform == platform }
            if (platformSlots.isEmpty()) {
                item(key = "accounts-empty-${platform.name}") {
                    Text(
                        text = "还没有${platform.displayName}账号",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 20.dp, vertical = 4.dp),
                    )
                }
            } else {
                item(key = "accounts-card-${platform.name}") {
                    GroupedCard {
                        platformSlots.forEachIndexed { index, slot ->
                            Column {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable {
                                            env.store.setActiveAccount(slot.id, slot.platform)
                                            reload()
                                        }
                                        .padding(horizontal = 16.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    RemoteCover(
                                        url = slot.avatarUrl,
                                        modifier = Modifier.size(44.dp),
                                        cornerRadius = 22.dp,
                                    )
                                    Spacer(Modifier.width(12.dp))
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = slot.displayName,
                                            style = MaterialTheme.typography.titleSmall,
                                            color = MaterialTheme.colorScheme.onSurface,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = if (slot.active) "当前活跃账号" else "点按设为活跃",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                    }
                                    if (slot.active) {
                                        Text(
                                            text = "✓",
                                            fontSize = 16.sp,
                                            fontWeight = FontWeight.Bold,
                                            color = MaterialTheme.colorScheme.onSurface,
                                        )
                                        Spacer(Modifier.width(6.dp))
                                    }
                                    TextButton(
                                        onClick = {
                                            editing = slot
                                            editName = slot.customNickname ?: slot.nickname
                                        },
                                    ) { Text("编辑") }
                                    TextButton(
                                        onClick = {
                                            env.store.removeAccountSlot(slot.id, slot.platform)
                                            reload()
                                            env.message("已删除该账号记录")
                                        },
                                    ) {
                                        Text("删除", color = PinelyColors.FavoriteRed)
                                    }
                                }
                                if (index < platformSlots.lastIndex) {
                                    HorizontalDivider(
                                        modifier = Modifier.padding(start = 72.dp),
                                        thickness = 0.5.dp,
                                        color = MaterialTheme.colorScheme.outlineVariant,
                                    )
                                }
                            }
                        }
                    }
                }
            }
            item(key = "accounts-add-${platform.name}") {
                Text(
                    text = "＋ 添加账号",
                    style = MaterialTheme.typography.labelLarge,
                    color = PinelyColors.SpecifiedBlue,
                    modifier = Modifier
                        .padding(horizontal = 20.dp, vertical = 12.dp)
                        .clickable {
                            if (platform == MusicPlatform.NETEASE) {
                                env.login()
                            } else {
                                env.message("${platform.displayName}扫码登录 Beta1 未接通")
                            }
                        }
                        .padding(vertical = 4.dp),
                )
            }
        }
        if (env.loggedIn) {
            item {
                Spacer(Modifier.height(10.dp))
                GroupedCard {
                    Text(
                        text = "退出网易云登录",
                        style = MaterialTheme.typography.bodyLarge,
                        color = PinelyColors.FavoriteRed,
                        textAlign = TextAlign.Center,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { env.logout() }
                            .padding(vertical = 15.dp),
                    )
                }
            }
        }
        item {
            Text(
                text = "三平台可同时登录多个账号，登一个不会挤掉另一个。自定义昵称只存本机。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 14.dp),
            )
            Spacer(Modifier.height(20.dp))
        }
    }
}

// ---------------------------------------------------------------------------
// 网易云扫码登录（逻辑参照旧 KiteApp.QrLoginDialog 重写）
// ---------------------------------------------------------------------------

@Composable
private fun NeteaseQrLoginDialog(
    repository: NeteaseRepository,
    onDismiss: () -> Unit,
    onAuthenticated: (nickname: String?, avatarUrl: String?) -> Unit,
) {
    var attempt by remember { mutableIntStateOf(0) }
    var session by remember { mutableStateOf<QrLoginSession?>(null) }
    var status by remember { mutableStateOf("正在生成登录二维码…") }
    var error by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(attempt) {
        session = null
        error = null
        status = "正在生成登录二维码…"
        runCatching { repository.beginQrLogin() }
            .onSuccess {
                session = it
                status = "用网易云音乐 App 扫码登录"
            }
            .onFailure {
                error = it.message ?: "二维码生成失败"
                status = "二维码生成失败"
            }
    }

    LaunchedEffect(session?.key) {
        val key = session?.key ?: return@LaunchedEffect
        var transientFailures = 0
        var polls = 0
        while (true) {
            delay(1_500L)
            polls += 1
            if (polls > 120) {
                status = "二维码轮询已超时，请生成新二维码"
                return@LaunchedEffect
            }
            val result = runCatching { repository.checkQrLogin(key) }
            if (result.isFailure) {
                transientFailures += 1
                error = if (transientFailures >= 3) {
                    "网络或网易云风控暂时不可用，请稍后重试"
                } else {
                    result.exceptionOrNull()?.message ?: "登录状态查询失败"
                }
                continue
            }
            transientFailures = 0
            val login = result.getOrThrow()
            status = when {
                login.state == "waiting" -> "等待扫码…"
                login.state == "scanned" -> "已扫码，请在网易云里确认登录"
                login.state == "success" -> "登录成功"
                login.state == "expired" -> "二维码已过期，点「新二维码」"
                login.code == -462L || login.code == -460L -> "网易云要求完成验证，请稍后重试"
                else -> login.message ?: "网易云状态 ${login.code}"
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
        title = { Text("网易云扫码登录") },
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
                            contentDescription = "网易云登录二维码",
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
            TextButton(onClick = { attempt += 1 }) { Text("新二维码") }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("取消") }
        },
    )
}

// ---------------------------------------------------------------------------
// 迷你播放条 + 五 tab 栏
// ---------------------------------------------------------------------------

@Composable
private fun MiniPlayer(
    track: Track,
    isPlaying: Boolean,
    positionMs: Long,
    durationMs: Long,
    onExpand: () -> Unit,
    onToggle: () -> Unit,
    onNext: () -> Unit,
) {
    val total = if (durationMs > 0) durationMs else track.durationMs
    val fraction = if (total > 0) {
        (positionMs.toFloat() / total.toFloat()).coerceIn(0f, 1f)
    } else {
        0f
    }
    Column {
        HorizontalDivider(
            thickness = 0.5.dp,
            color = MaterialTheme.colorScheme.outlineVariant,
        )
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onExpand)
                .padding(horizontal = 16.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RemoteCover(
                url = track.coverUrl,
                modifier = Modifier.size(46.dp),
                cornerRadius = 9.dp,
            )
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = track.title.ifBlank { "未知歌曲" },
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = track.artists.ifBlank { track.platform.displayName },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(
                text = if (isPlaying) "❙❙" else "▶",
                fontSize = 21.sp,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable(onClick = onToggle)
                    .padding(horizontal = 12.dp, vertical = 8.dp),
            )
            Text(
                text = "▶▶",
                fontSize = 15.sp,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable(onClick = onNext)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
            )
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(2.dp)
                .background(MaterialTheme.colorScheme.outlineVariant),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(fraction)
                    .fillMaxHeight()
                    .background(MaterialTheme.colorScheme.onSurface),
            )
        }
    }
}

@Composable
private fun PinelyTabBar(selected: PinelyTab, onSelect: (PinelyTab) -> Unit) {
    Column {
        HorizontalDivider(
            thickness = 0.5.dp,
            color = MaterialTheme.colorScheme.outlineVariant,
        )
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(top = 6.dp, bottom = 4.dp),
        ) {
            PinelyTab.entries.forEach { tab ->
                val isSelected = tab == selected
                val color = if (isSelected) {
                    PinelyColors.SpecifiedBlue
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                }
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clickable { onSelect(tab) }
                        .padding(vertical = 3.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(text = tab.glyph, fontSize = 21.sp, color = color)
                    Spacer(Modifier.height(1.dp))
                    Text(
                        text = tab.label,
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                        color = color,
                    )
                }
            }
        }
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
    onClose: () -> Unit,
) {
    val engine = env.engine
    var showLyrics by remember { mutableStateOf(true) }
    var showQueue by remember { mutableStateOf(false) }
    var dragFraction by remember(track.key) { mutableStateOf<Float?>(null) }

    val durationMs = if (engine.durationMs > 0) engine.durationMs else track.durationMs
    val positionMs = engine.positionMs.coerceAtLeast(0L)
    val sliderFraction = dragFraction ?: if (durationMs > 0) {
        (positionMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
    } else {
        0f
    }
    val isFavorite = track.key in env.favoriteKeys
    val activeLyricIndex = remember(lyrics, positionMs) {
        lyrics.indexOfLast { it.timeMs <= positionMs }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black),
    ) {
        // Blurred-feel backdrop: oversized cover under a dark scrim (no blur API).
        RemoteCover(
            url = track.coverUrl,
            modifier = Modifier.fillMaxSize(),
            cornerRadius = 0.dp,
        )
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.58f)),
        )
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        listOf(Color.Transparent, Color.Black.copy(alpha = 0.55f)),
                    ),
                ),
        )

        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 24.dp),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "⌄",
                    fontSize = 26.sp,
                    color = Color.White,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable(onClick = onClose)
                        .padding(horizontal = 10.dp, vertical = 4.dp),
                )
                Spacer(Modifier.weight(1f))
                Text(
                    text = track.platform.badge,
                    style = MaterialTheme.typography.labelMedium,
                    color = Color.White,
                    modifier = Modifier
                        .clip(RoundedCornerShape(7.dp))
                        .background(Color.White.copy(alpha = 0.18f))
                        .padding(horizontal = 9.dp, vertical = 4.dp),
                )
                Spacer(Modifier.weight(1f))
                Text(
                    text = "···",
                    fontSize = 20.sp,
                    color = Color.White,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { env.message("更多操作 Beta1 未接通") }
                        .padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }

            Spacer(Modifier.height(18.dp))
            Box(
                modifier = Modifier.fillMaxWidth(),
                contentAlignment = Alignment.Center,
            ) {
                RemoteCover(
                    url = track.coverUrl,
                    modifier = Modifier.size(if (showQueue) 168.dp else 238.dp),
                    cornerRadius = 20.dp,
                )
            }
            Spacer(Modifier.height(22.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = track.title.ifBlank { "未知歌曲" },
                        style = MaterialTheme.typography.headlineSmall,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(3.dp))
                    Text(
                        text = listOf(track.artists, track.album)
                            .filter { it.isNotBlank() }
                            .joinToString(" · ")
                            .ifBlank { track.platform.displayName },
                        style = MaterialTheme.typography.bodyMedium,
                        color = Color.White.copy(alpha = 0.72f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Text(
                    text = if (isFavorite) "♥" else "♡",
                    fontSize = 25.sp,
                    color = if (isFavorite) {
                        PinelyColors.FavoriteRed
                    } else {
                        Color.White.copy(alpha = 0.85f)
                    },
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { env.toggleFavorite(track) }
                        .padding(8.dp),
                )
            }

            Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                when {
                    showQueue -> PlayerQueueList(env = env)
                    showLyrics && lyrics.isNotEmpty() -> PlayerLyricsList(
                        lyrics = lyrics,
                        activeIndex = activeLyricIndex,
                    )
                    showLyrics -> Box(
                        modifier = Modifier.fillMaxSize(),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = if (track.platform == MusicPlatform.NETEASE) {
                                "暂无歌词"
                            } else {
                                "${track.platform.displayName}歌词 Beta1 未接通"
                            },
                            style = MaterialTheme.typography.bodyMedium,
                            color = Color.White.copy(alpha = 0.6f),
                        )
                    }
                    else -> Spacer(Modifier.fillMaxSize())
                }
            }

            Slider(
                value = sliderFraction,
                onValueChange = { dragFraction = it },
                onValueChangeFinished = {
                    val fraction = dragFraction
                    if (fraction != null && durationMs > 0) {
                        engine.seekTo((fraction * durationMs).toLong())
                    }
                    dragFraction = null
                },
                colors = SliderDefaults.colors(
                    thumbColor = Color.White,
                    activeTrackColor = Color.White,
                    inactiveTrackColor = Color.White.copy(alpha = 0.3f),
                ),
                modifier = Modifier.fillMaxWidth(),
            )
            Row(modifier = Modifier.fillMaxWidth()) {
                Text(
                    text = formatDuration(
                        if (dragFraction != null) {
                            (sliderFraction * durationMs).toLong()
                        } else {
                            positionMs
                        },
                    ),
                    style = MaterialTheme.typography.labelMedium,
                    color = Color.White.copy(alpha = 0.75f),
                )
                Spacer(Modifier.weight(1f))
                Text(
                    text = "-" + formatDuration((durationMs - positionMs).coerceAtLeast(0L)),
                    style = MaterialTheme.typography.labelMedium,
                    color = Color.White.copy(alpha = 0.75f),
                )
            }

            Spacer(Modifier.height(10.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                val repeatActive = engine.repeatMode != RepeatMode.OFF
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .clickable { engine.cycleRepeatMode() }
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                ) {
                    Text(
                        text = if (engine.repeatMode == RepeatMode.ONE) "↻¹" else "↻",
                        fontSize = 20.sp,
                        color = if (repeatActive) Color.White else Color.White.copy(alpha = 0.45f),
                    )
                    Text(
                        text = when (engine.repeatMode) {
                            RepeatMode.OFF -> "顺序"
                            RepeatMode.ALL -> "循环"
                            RepeatMode.ONE -> "单曲"
                        },
                        style = MaterialTheme.typography.labelSmall,
                        color = Color.White.copy(alpha = if (repeatActive) 0.9f else 0.45f),
                    )
                }
                Text(
                    text = "◀◀",
                    fontSize = 21.sp,
                    color = Color.White,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { engine.previous() }
                        .padding(12.dp),
                )
                Box(
                    modifier = Modifier
                        .size(68.dp)
                        .shadow(elevation = 12.dp, shape = CircleShape)
                        .clip(CircleShape)
                        .background(Color.White)
                        .clickable { engine.toggle() },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = if (engine.isPlaying) "❙❙" else "▶",
                        fontSize = 26.sp,
                        color = Color.Black,
                    )
                }
                Text(
                    text = "▶▶",
                    fontSize = 21.sp,
                    color = Color.White,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { engine.next() }
                        .padding(12.dp),
                )
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .clickable { engine.toggleShuffle() }
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                ) {
                    Text(
                        text = "⇄",
                        fontSize = 20.sp,
                        color = if (engine.shuffle) Color.White else Color.White.copy(alpha = 0.45f),
                    )
                    Text(
                        text = "随机",
                        style = MaterialTheme.typography.labelSmall,
                        color = Color.White.copy(alpha = if (engine.shuffle) 0.9f else 0.45f),
                    )
                }
            }

            Spacer(Modifier.height(14.dp))
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 16.dp),
                horizontalArrangement = Arrangement.SpaceEvenly,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                PlayerBottomItem(
                    glyph = if (isFavorite) "♥" else "♡",
                    label = "收藏",
                    active = isFavorite,
                    activeColor = PinelyColors.FavoriteRed,
                    onClick = { env.toggleFavorite(track) },
                )
                PlayerBottomItem(
                    glyph = "♪",
                    label = "歌词",
                    active = showLyrics && !showQueue,
                    activeColor = PinelyColors.SpecifiedBlue,
                    onClick = {
                        showLyrics = !showLyrics
                        if (showLyrics) showQueue = false
                    },
                )
                PlayerBottomItem(
                    glyph = "☰",
                    label = "队列",
                    active = showQueue,
                    activeColor = PinelyColors.SpecifiedBlue,
                    onClick = { showQueue = !showQueue },
                )
            }
        }
    }
}

@Composable
private fun PlayerBottomItem(
    glyph: String,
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
            .padding(horizontal = 18.dp, vertical = 6.dp),
    ) {
        Text(text = glyph, fontSize = 20.sp, color = color)
        Spacer(Modifier.height(2.dp))
        Text(text = label, style = MaterialTheme.typography.labelSmall, color = color)
    }
}

@Composable
private fun PlayerLyricsList(lyrics: List<LyricLine>, activeIndex: Int) {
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
                line.translation?.takeIf { it.isNotBlank() }?.let { translation ->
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
        Text(
            text = "播放队列 · ${queue.size} 首",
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
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (isCurrent) {
                        Text(
                            text = "▶",
                            fontSize = 12.sp,
                            color = Color.White,
                            modifier = Modifier.width(22.dp),
                        )
                    } else {
                        Spacer(Modifier.width(22.dp))
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = item.title.ifBlank { "未知歌曲" },
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = if (isCurrent) FontWeight.Bold else FontWeight.Normal,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = item.artists.ifBlank { item.platform.displayName },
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
