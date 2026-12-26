package dev.yuxinqiao.kumone.ui.pages

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.yuxinqiao.kumone.data.LocalStore
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.NeteaseRepository
import dev.yuxinqiao.kumone.data.PlatformClient
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.Track
import dev.yuxinqiao.kumone.data.qq.QQPlatformClientImpl
import dev.yuxinqiao.kumone.data.qq.QQToplist
import dev.yuxinqiao.kumone.data.soda.SodaPlatformClientImpl
import dev.yuxinqiao.kumone.data.soda.SodaScene
import dev.yuxinqiao.kumone.data.soda.SodaScenes
import dev.yuxinqiao.kumone.data.toPlaylist
import dev.yuxinqiao.kumone.ui.CenterLoading
import dev.yuxinqiao.kumone.ui.EmptyHint
import dev.yuxinqiao.kumone.ui.LoadErrorHint
import dev.yuxinqiao.kumone.ui.PinelyGlyph
import dev.yuxinqiao.kumone.ui.PinelyIcon
import dev.yuxinqiao.kumone.ui.PlaylistCard
import dev.yuxinqiao.kumone.ui.RemoteCover
import dev.yuxinqiao.kumone.ui.SectionHeader
import dev.yuxinqiao.kumone.ui.TrackRow
import dev.yuxinqiao.kumone.ui.t
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * 货架 / 精选真实数据页（第二阶段 E），对照 iOS：
 * - QQMusicBrowseView（QQBrowseAndScenes.swift）：搜索 QQ 歌单 + QQ音乐排行榜
 * - QishuiScenesView / QishuiSceneDetailView：汽水场景网格 + 场景歌单货架
 * - CrossPlatformFavoritesView（PlatformViews.swift）：跨平台收藏
 * - ExploreViewModel.categories：精选分类名与来源
 *
 * 配色黑白随深浅（MaterialTheme onSurface/surface），爱心红由 TrackRow
 * 的 FavoriteRed 负责，场景图标黑白。小字只用 iOS 原文。
 *
 * iOS 本身没有的接口不编造（第三阶段 D 核对）：
 * - QQ 无官方歌单分类端点，iOS QQ 页只有搜索歌单 + 排行榜，
 *   此处不拿分类名搜歌单冒充分类。
 * - 汽水无场景歌单端点，iOS 场景详情就是网易云分类货架
 *   （topPlaylists(scene.neteaseCategory)）+ QQ 货架
 *   （searchPlaylists(scene.qqKeyword)），此处照此接真实数据。
 * - 精选分类全部接 iOS ExploreViewModel 的真实来源，见
 *   loadExplorePlaylists。小字只用 iOS 原文。
 */

// ---------------------------------------------------------------------------
// Shared bits
// ---------------------------------------------------------------------------

/** Horizontal cover shelf with a section title (iOS playlistShelf). */
private fun LazyListScope.playlistShelf(
    title: String?,
    playlists: List<Playlist>,
    openPlaylist: (Playlist) -> Unit,
) {
    if (playlists.isEmpty()) return
    if (title != null) item { SectionHeader(title = title) }
    item {
        LazyRow(
            contentPadding = PaddingValues(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            items(playlists, key = { "${it.platform}-${it.id}" }) { playlist ->
                PlaylistCard(
                    playlist = playlist,
                    modifier = Modifier.width(136.dp),
                    showTrackCount = playlist.platform != MusicPlatform.NETEASE,
                    onClick = { openPlaylist(playlist) },
                )
            }
        }
    }
}

/** 「播放全部」row, monochrome (iOS CrossPlatformFavoritesView label). */
@Composable
private fun PlayAllRow(onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PinelyIcon(
            glyph = PinelyGlyph.Play,
            color = MaterialTheme.colorScheme.onSurface,
            size = 16.dp,
        )
        Spacer(Modifier.width(8.dp))
        Text(
            text = t("播放全部"),
            fontSize = 14.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurface,
        )
    }
}

// ---------------------------------------------------------------------------
// QQ音乐：搜索歌单 + 排行榜（榜单曲目页内可播；
// iOS 无官方歌单分类接口，不自加分类区）
// ---------------------------------------------------------------------------

@Composable
fun QQBrowsePage(
    clients: Map<MusicPlatform, PlatformClient>,
    onBack: () -> Unit,
    openPlaylist: (Playlist) -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
) {
    val qq = clients[MusicPlatform.QQ] as? QQPlatformClientImpl
    var selectedToplist by remember { mutableStateOf<QQToplist?>(null) }

    val toplist = selectedToplist
    if (toplist != null && qq != null) {
        QQToplistDetailPage(
            qq = qq,
            toplist = toplist,
            onBack = { selectedToplist = null },
            play = play,
        )
        return
    }

    var toplists by remember { mutableStateOf<List<QQToplist>>(emptyList()) }
    var toplistsLoading by remember { mutableStateOf(false) }
    var toplistsFailed by remember { mutableStateOf(false) }
    var toplistReload by remember { mutableIntStateOf(0) }

    LaunchedEffect(qq, toplistReload) {
        if (qq == null) return@LaunchedEffect
        toplistsLoading = true
        toplistsFailed = false
        try {
            toplists = qq.toplists()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            toplistsFailed = true
        } finally {
            toplistsLoading = false
        }
    }

    var searchText by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(false) }
    var searchResults by remember { mutableStateOf<List<Playlist>>(emptyList()) }
    val scope = rememberCoroutineScope()

    PageScaffold(title = t("QQ音乐"), onBack = onBack) {
        if (qq == null) {
            item { EmptyHint(t("暂无排行榜数据")) }
            return@PageScaffold
        }

        // 搜索QQ音乐歌单 (iOS searchSection)
        item {
            OutlinedTextField(
                value = searchText,
                onValueChange = { searchText = it },
                placeholder = { Text(t("搜索QQ音乐歌单"), fontSize = 14.sp) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(
                    onSearch = {
                        val keyword = searchText.trim()
                        if (keyword.isEmpty() || searching) return@KeyboardActions
                        searching = true
                        scope.launch {
                            try {
                                searchResults = qq.searchPlaylists(keyword)
                            } catch (e: CancellationException) {
                                throw e
                            } catch (_: Exception) {
                                // iOS search() swallows failure into an
                                // empty result list; no invented toast.
                                searchResults = emptyList()
                            } finally {
                                searching = false
                            }
                        }
                    },
                ),
                shape = RoundedCornerShape(11.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 5.dp),
            )
        }
        if (searching) {
            item { CenterLoading() }
        } else if (searchResults.isNotEmpty()) {
            // iOS searchSection shows the shelf with no section title.
            playlistShelf(
                title = null,
                playlists = searchResults,
                openPlaylist = openPlaylist,
            )
        }

        // QQ音乐排行榜 (iOS toplistSection)
        item { SectionHeader(title = t("QQ音乐排行榜")) }
        when {
            toplistsLoading && toplists.isEmpty() -> item { CenterLoading() }
            toplistsFailed && toplists.isEmpty() -> item {
                LoadErrorHint(
                    text = t("排行榜加载失败"),
                    onRetry = { toplistReload++ },
                )
            }
            toplists.isEmpty() -> item { EmptyHint(t("暂无排行榜数据")) }
            else -> items(toplists, key = { "qq-top-${it.id}" }) { item ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 6.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(MaterialTheme.colorScheme.surfaceVariant)
                        .clickable { selectedToplist = item }
                        .padding(9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    RemoteCover(
                        url = item.coverUrl,
                        modifier = Modifier.size(76.dp),
                        cornerRadius = 10.dp,
                        shadowElevation = 3.dp,
                    )
                    Spacer(Modifier.width(12.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = t(item.title),
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        item.preview.forEachIndexed { index, line ->
                            Spacer(Modifier.height(2.dp))
                            Text(
                                text = "${index + 1}. $line",
                                style = MaterialTheme.typography.bodySmall,
                                fontSize = 11.5.sp,
                                lineHeight = 14.5.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }
    }
}

/** 榜单曲目页：playlistDetail("top:<id>") 真实曲目，点行播放。 */
@Composable
private fun QQToplistDetailPage(
    qq: QQPlatformClientImpl,
    toplist: QQToplist,
    onBack: () -> Unit,
    play: (List<Track>, Int) -> Unit,
) {
    var tracks by remember(toplist.id) { mutableStateOf<List<Track>>(emptyList()) }
    var loading by remember(toplist.id) { mutableStateOf(false) }
    var failed by remember(toplist.id) { mutableStateOf(false) }
    var reload by remember(toplist.id) { mutableIntStateOf(0) }

    LaunchedEffect(toplist.id, reload) {
        loading = true
        failed = false
        try {
            tracks = qq.playlistDetail("top:${toplist.id}").tracks
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            failed = true
        } finally {
            loading = false
        }
    }

    PageScaffold(title = toplist.title, onBack = onBack) {
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                RemoteCover(
                    url = toplist.coverUrl,
                    modifier = Modifier.size(76.dp),
                    cornerRadius = 10.dp,
                    shadowElevation = 3.dp,
                )
                Spacer(Modifier.width(12.dp))
                Text(
                    text = toplist.title,
                    fontSize = 17.sp,
                    fontWeight = FontWeight.Bold,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        when {
            loading && tracks.isEmpty() -> item { CenterLoading() }
            failed && tracks.isEmpty() -> item {
                LoadErrorHint(
                    text = t("排行榜加载失败"),
                    onRetry = { reload++ },
                )
            }
            tracks.isEmpty() -> item { EmptyHint(t("暂无排行榜数据")) }
            else -> {
                item { PlayAllRow { play(tracks, 0) } }
                itemsIndexed(tracks, key = { _, track -> track.key }) { index, track ->
                    TrackRow(
                        track = track,
                        onClick = { play(tracks, index) },
                    )
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 汽水场景：场景网格（图标黑白）+ 场景歌单/曲目
// ---------------------------------------------------------------------------

/** iOS QishuiScene systemImage → PinelyGlyph（无对应字形时取近义，黑白）。 */
private fun sceneGlyph(sceneId: String): PinelyGlyph = when (sceneId) {
    "focus" -> PinelyGlyph.Wave
    "workout" -> PinelyGlyph.Play
    "sleep" -> PinelyGlyph.Clock
    "relax" -> PinelyGlyph.Droplet
    "drive" -> PinelyGlyph.Roam
    "work" -> PinelyGlyph.Layers
    "heal" -> PinelyGlyph.Heart
    "happy" -> PinelyGlyph.Star
    else -> PinelyGlyph.MusicNote
}

@Composable
fun SodaScenesPage(
    clients: Map<MusicPlatform, PlatformClient>,
    onBack: () -> Unit,
    openPlaylist: (Playlist) -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
) {
    val soda = clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
    val qq = clients[MusicPlatform.QQ] as? QQPlatformClientImpl
    var selected by remember { mutableStateOf<SodaScene?>(null) }

    val scene = selected
    if (scene != null) {
        SodaSceneDetailPage(
            scene = scene,
            qq = qq,
            onBack = { selected = null },
            openPlaylist = openPlaylist,
            play = play,
        )
        return
    }

    val scenes = soda?.scenes() ?: SodaScenes.all
    PageScaffold(title = t("汽水场景"), onBack = onBack) {
        item { SectionHeader(title = t("按场景听歌")) }
        items(scenes.chunked(2), key = { row -> "scene-" + row.joinToString("-") { it.id } }) { row ->
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                row.forEach { item ->
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(14.dp))
                            .background(MaterialTheme.colorScheme.surfaceVariant)
                            .clickable { selected = item }
                            .padding(12.dp),
                    ) {
                        PinelyIcon(
                            glyph = sceneGlyph(item.id),
                            color = MaterialTheme.colorScheme.onSurface,
                            size = 21.dp,
                            cutout = MaterialTheme.colorScheme.surfaceVariant,
                        )
                        Spacer(Modifier.height(7.dp))
                        Text(
                            text = t(item.title),
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = t(item.subtitle),
                            style = MaterialTheme.typography.bodySmall,
                            fontSize = 11.5.sp,
                            lineHeight = 14.5.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (row.size == 1) Spacer(Modifier.weight(1f))
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

/**
 * 场景详情，照 iOS QishuiSceneDetailView：网易云分类货架
 * （topPlaylists(scene.neteaseCategory)）+ QQ 货架
 * （searchPlaylists(scene.qqKeyword)）。汽水本身没有场景歌单端点，
 * iOS 也不展示汽水货架，此处不自加。空/失败小字为 iOS 原文。
 */
@Composable
private fun SodaSceneDetailPage(
    scene: SodaScene,
    qq: QQPlatformClientImpl?,
    onBack: () -> Unit,
    openPlaylist: (Playlist) -> Unit,
    play: (List<Track>, Int) -> Unit,
) {
    val context = LocalContext.current
    val repository = remember(context) { NeteaseRepository(context) }
    var neteasePlaylists by remember(scene.id) {
        mutableStateOf<List<Playlist>>(emptyList())
    }
    var qqPlaylists by remember(scene.id) { mutableStateOf<List<Playlist>>(emptyList()) }
    var loading by remember(scene.id) { mutableStateOf(false) }
    var failed by remember(scene.id) { mutableStateOf(false) }
    var reload by remember(scene.id) { mutableIntStateOf(0) }

    LaunchedEffect(scene.id, reload) {
        loading = true
        failed = false
        // iOS load(): both sources best-effort, failure only shows when
        // both shelves end up empty.
        neteasePlaylists = try {
            repository.topPlaylists(scene.neteaseCategory).playlists
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            emptyList()
        }
        qqPlaylists = if (qq == null) {
            emptyList()
        } else {
            try {
                qq.searchPlaylists(scene.qqKeyword)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                emptyList()
            }
        }
        failed = neteasePlaylists.isEmpty() && qqPlaylists.isEmpty()
        loading = false
    }

    val isEmpty = neteasePlaylists.isEmpty() && qqPlaylists.isEmpty()
    PageScaffold(title = scene.title, onBack = onBack) {
        when {
            loading && isEmpty -> item { CenterLoading() }
            isEmpty -> item {
                LoadErrorHint(
                    text = (if (failed) t("场景歌单加载失败") else t("这个场景暂时没有歌单")) +
                        "\n可以稍后重试，或去探索页看看其他分类",
                    onRetry = { reload++ },
                )
            }
            else -> {
                playlistShelf(
                    title = t("网易云音乐"),
                    playlists = neteasePlaylists,
                    openPlaylist = openPlaylist,
                )
                playlistShelf(
                    title = t("QQ音乐"),
                    playlists = qqPlaylists,
                    openPlaylist = openPlaylist,
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 跨平台收藏：各平台喜欢的歌分组显示，可播，爱心红可取消
// ---------------------------------------------------------------------------

@Composable
fun CrossPlatformPage(
    store: LocalStore,
    clients: Map<MusicPlatform, PlatformClient>,
    onBack: () -> Unit,
    openPlaylist: (Playlist) -> Unit,
    play: (List<Track>, Int) -> Unit,
    message: (String) -> Unit,
) {
    // 收藏的唯一数据源是 LocalStore（PinelyApp 的 favoriteKeys 同源）；
    // CrossPlatformFavoritesStore 需 Context 构造、签名未给，且与
    // LocalStore 双写会分叉，此处不用。clients/openPlaylist 本页无入口：
    // iOS 跨平台收藏页也只有曲目列表，没有歌单跳转。
    var favorites by remember { mutableStateOf(store.favorites()) }
    val grouped = MusicPlatform.entries
        .map { platform -> platform to favorites.filter { it.platform == platform } }
        .filter { it.second.isNotEmpty() }
    val queue = grouped.flatMap { it.second }

    PageScaffold(title = t("跨平台收藏"), onBack = onBack) {
        if (queue.isEmpty()) {
            item {
                EmptyHint(
                    "还没有跨平台收藏\n" +
                        "在聚合搜索或平台歌单里点爱心收藏 QQ音乐与插件平台的歌曲",
                )
            }
            return@PageScaffold
        }
        item { PlayAllRow { play(queue, 0) } }
        grouped.forEach { (platform, tracks) ->
            item(key = "cross-header-${platform.name}") {
                SectionHeader(title = platform.displayName)
            }
            itemsIndexed(
                tracks,
                key = { _, track -> track.key },
            ) { _, track ->
                TrackRow(
                    track = track,
                    isFavorite = true,
                    onClick = { play(queue, queue.indexOf(track)) },
                    onFavorite = {
                        store.toggleFavorite(track)
                        favorites = store.favorites()
                    },
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 精选分类（ExploreViewModel 对照）
// ---------------------------------------------------------------------------

/**
 * iOS ExploreViewModel.categories 原文顺序。分类名本身是 iOS 写死的
 * 列表（非接口返回），此处原样提供；每类的数据来源见
 * [loadExplorePlaylists]，全部为真实接口。
 */
suspend fun loadExploreCategories(repository: NeteaseRepository): List<String> = listOf(
    "全部", "推荐歌单", "精品歌单", "排行榜", "官方",
    "华语", "流行", "摇滚", "民谣", "电子", "轻音乐", "说唱", "爵士", "古典",
    "影视原声", "ACG", "古风", "怀旧", "治愈", "放松", "伤感", "快乐",
    "学习", "工作", "运动", "驾车", "夜晚",
)

/**
 * 精选分类歌单，照 iOS ExploreViewModel.loadMore 的来源逐项接通：
 * - 「推荐歌单」= personalizedPlaylists(limit: 100)
 * - 「精品歌单」= highQualityPlaylists()（/playlist/highquality/list）
 * - 「排行榜」= toplists()（eapi /toplist）；榜单 id 即歌单 id，
 *   点开走正常歌单详情。iOS 的 ToplistGrid 还展示前三预览，
 *   安卓精选网格只有 Playlist 形状，预览行此处不展示。
 * - 「全部」「官方」及华语/流行/… = topPlaylists(category:)
 *   （/playlist/list，分类名原文传入）
 * 第一页 50 条，与 iOS loadMore 首屏一致；分页加载 UI 不在此签名内。
 */
suspend fun loadExplorePlaylists(
    repository: NeteaseRepository,
    category: String,
): List<Playlist> = when (category) {
    "推荐歌单" -> repository.personalizedPlaylists(limit = 100)
        .map { it.toPlaylist() }
    "精品歌单" -> repository.highQualityPlaylists().playlists
    "排行榜" -> repository.toplists().map { it.toPlaylist() }
    else -> repository.topPlaylists(category).playlists
}
