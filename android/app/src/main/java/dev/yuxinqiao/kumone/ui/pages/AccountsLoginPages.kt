package dev.yuxinqiao.kumone.ui.pages

import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.annotation.SuppressLint
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import dev.yuxinqiao.kumone.data.AccountSlot
import dev.yuxinqiao.kumone.data.LocalStore
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.PlatformClient
import dev.yuxinqiao.kumone.data.plugins.PluginManager
import dev.yuxinqiao.kumone.ui.t
import dev.yuxinqiao.kumone.data.qq.QQPlatformClientImpl
import dev.yuxinqiao.kumone.data.qq.QQQRLogin
import dev.yuxinqiao.kumone.data.soda.SodaLoginCallback
import dev.yuxinqiao.kumone.data.soda.SodaPcLoginHelper
import dev.yuxinqiao.kumone.data.soda.SodaPlatformClientImpl
import dev.yuxinqiao.kumone.ui.AvatarImage
import dev.yuxinqiao.kumone.ui.PinelyColors
import dev.yuxinqiao.kumone.ui.PinelyGlyph
import dev.yuxinqiao.kumone.ui.PinelyIcon
import dev.yuxinqiao.kumone.ui.qrCodeBitmap
import java.io.File
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 平台账号 + QQ/汽水扫码登录 (second-stage port of iOS
 * PlatformAccountsView / LoginCenterView QQQRLoginView /
 * QishuiLoginView).
 *
 * Slot truth is split on Android: credentials live in each platform's
 * session store (QQSessionStore / SodaSessionStore, reached through
 * the clients map or a same-prefs instance), while [LocalStore] holds
 * the UI-facing slot list the「我的」page reads. Every mutation here
 * (switch / delete / local profile edit / fresh login) is applied to
 * both so the two never drift. Logging in never evicts another slot.
 *
 * Colour rules: monochrome emphasis, red only for delete, blue only
 * for the 添加账号 rows. Captions are iOS verbatim only. The iOS QQ
 * caption mentioning 本机钥匙串 is omitted on Android (no keychain;
 * rewriting it is not allowed) — see the stage report.
 */

// ---------------------------------------------------------------------------
// 平台账号
// ---------------------------------------------------------------------------

private enum class LoginSubPage { QQ, SODA }

@Composable
fun AccountsPage(
    store: LocalStore,
    clients: Map<MusicPlatform, PlatformClient>,
    onBack: () -> Unit,
    onLoginNetease: () -> Unit,
    onAccountsChanged: () -> Unit,
    message: (String) -> Unit,
    pluginManager: PluginManager? = null,
    onOpenPlugins: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    val qqClient = remember(clients) {
        clients[MusicPlatform.QQ] as? QQPlatformClientImpl
            ?: QQPlatformClientImpl(context)
    }
    val sodaClient = remember(clients) {
        clients[MusicPlatform.SODA] as? SodaPlatformClientImpl
            ?: SodaPlatformClientImpl(context)
    }

    var subPage by remember { mutableStateOf<LoginSubPage?>(null) }
    var version by remember { mutableIntStateOf(0) }
    var editing by remember { mutableStateOf<AccountSlot?>(null) }
    var pendingDeletion by remember { mutableStateOf<AccountSlot?>(null) }

    // Merge platform-store slots (credentials) into the UI slot list so
    // an account logged in elsewhere still shows here, preserving any
    // local-only custom nickname/avatar already recorded.
    val slots = remember(version) {
        val platformSlots = qqClient.accountSlots() + sodaClient.accountSlots()
        val local = store.accountSlots()
        platformSlots.forEach { slot ->
            val existing = local.firstOrNull {
                it.id == slot.id && it.platform == slot.platform
            }
            store.upsertAccountSlot(
                slot.copy(
                    customNickname = slot.customNickname ?: existing?.customNickname,
                    customAvatarUri = slot.customAvatarUri ?: existing?.customAvatarUri,
                ),
            )
        }
        // Active flags follow the platform stores for QQ/汽水.
        platformSlots.forEach { slot ->
            if (slot.active) store.setActiveAccount(slot.id, slot.platform)
        }
        store.accountSlots()
    }

    fun reload() {
        version += 1
        onAccountsChanged()
    }

    fun select(slot: AccountSlot) {
        when (slot.platform) {
            MusicPlatform.QQ -> qqClient.switchAccount(slot.id)
            MusicPlatform.SODA -> sodaClient.sessionStore.setActiveAccount(slot.id)
            MusicPlatform.NETEASE -> Unit // credential lives in the Rust core
        }
        store.setActiveAccount(slot.id, slot.platform)
        reload()
    }

    fun delete(slot: AccountSlot) {
        when (slot.platform) {
            MusicPlatform.QQ -> qqClient.removeAccount(slot.id)
            MusicPlatform.SODA -> sodaClient.sessionStore.removeAccount(slot.id)
            MusicPlatform.NETEASE -> Unit
        }
        store.removeAccountSlot(slot.id, slot.platform)
        // If the deleted slot was active, the platform store promoted
        // the next one; mirror that into the UI list.
        val promoted = when (slot.platform) {
            MusicPlatform.QQ -> qqClient.accountSlots().firstOrNull { it.active }
            MusicPlatform.SODA -> sodaClient.accountSlots().firstOrNull { it.active }
            MusicPlatform.NETEASE -> null
        }
        if (promoted != null) store.setActiveAccount(promoted.id, promoted.platform)
        message("已删除${slot.platform.displayName}账号")
        reload()
    }

    when (subPage) {
        LoginSubPage.QQ -> {
            QQLoginPage(
                store = store,
                onBack = { subPage = null },
                onSuccess = {
                    subPage = null
                    reload()
                },
                message = message,
            )
            return
        }
        LoginSubPage.SODA -> {
            SodaLoginPage(
                store = store,
                onBack = { subPage = null },
                onSuccess = {
                    subPage = null
                    reload()
                },
                message = message,
            )
            return
        }
        null -> Unit
    }

    editing?.let { slot ->
        AccountProfileEditDialog(
            slot = slot,
            onDismiss = { editing = null },
            onSave = { nickname, avatarPath, clearAvatar ->
                // Local-only edit, applied to both stores.
                when (slot.platform) {
                    MusicPlatform.QQ -> qqClient.setCustomProfile(
                        slot.id,
                        nickname,
                        if (clearAvatar) null else avatarPath ?: slot.customAvatarUri,
                    )
                    MusicPlatform.SODA -> sodaClient.sessionStore.setCustomProfile(
                        slot.id,
                        nickname,
                        if (clearAvatar) null else avatarPath ?: slot.customAvatarUri,
                    )
                    MusicPlatform.NETEASE -> Unit
                }
                if (clearAvatar) {
                    // LocalStore.editAccountProfile cannot clear the
                    // avatar (null keeps it), so upsert directly.
                    val current = store.accountSlots(slot.platform)
                        .firstOrNull { it.id == slot.id } ?: slot
                    store.upsertAccountSlot(
                        current.copy(
                            customNickname = nickname,
                            customAvatarUri = null,
                        ),
                    )
                } else {
                    store.editAccountProfile(
                        id = slot.id,
                        platform = slot.platform,
                        nickname = nickname,
                        avatarUri = avatarPath,
                    )
                }
                editing = null
                reload()
            },
            message = message,
        )
    }

    pendingDeletion?.let { slot ->
        AlertDialog(
            onDismissRequest = { pendingDeletion = null },
            title = {
                Text("删除${slot.platform.displayName}账号「${slot.displayName}」？")
            },
            text = {
                Text(t("删除后将退出该平台账号，需要重新登录才能恢复；本地歌单和下载不受影响。"))
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        pendingDeletion = null
                        delete(slot)
                    },
                ) {
                    Text(t("删除账号"), color = PinelyColors.FavoriteRed)
                }
            },
            dismissButton = {
                TextButton(onClick = { pendingDeletion = null }) { Text(t("取消")) }
            },
        )
    }

    PageScaffold(title = t("平台账号"), onBack = onBack) {
        item {
            // iOS Beta34: hint sits directly under the title.
            PageCaption(
                "长按任意账号可以编辑资料（头像和昵称），只在本机生效，不会上传到平台；「我的」里的账号同步显示。",
            )
            PageCaption(t("网易云 / QQ音乐 / 汽水音乐扫码登录"))
        }
        MusicPlatform.entries.forEach { platform ->
            val platformSlots = slots.filter { it.platform == platform }
            item(key = "accounts-header-${platform.name}") {
                PageSectionHeader(platform.displayName)
            }
            item(key = "accounts-card-${platform.name}") {
                PageCard {
                    platformSlots.forEachIndexed { index, slot ->
                        AccountRow(
                            slot = slot,
                            showDivider = index < platformSlots.lastIndex,
                            onClick = { select(slot) },
                            onLongPress = { editing = slot },
                            onDelete = { pendingDeletion = slot },
                        )
                    }
                    AddAccountRow(
                        label = when {
                            platformSlots.isNotEmpty() -> t("添加账号")
                            platform == MusicPlatform.NETEASE -> t("登录音乐账号")
                            platform == MusicPlatform.QQ -> t("QQ音乐扫码登录")
                            else -> t("汽水音乐登录")
                        },
                        glyph = when (platform) {
                            MusicPlatform.NETEASE -> PinelyGlyph.Person
                            MusicPlatform.QQ -> PinelyGlyph.Search
                            MusicPlatform.SODA -> PinelyGlyph.Droplet
                        },
                        showDivider = false,
                        onClick = {
                            when (platform) {
                                MusicPlatform.NETEASE -> onLoginNetease()
                                MusicPlatform.QQ -> subPage = LoginSubPage.QQ
                                MusicPlatform.SODA -> subPage = LoginSubPage.SODA
                            }
                        },
                    )
                }
                if (platform == MusicPlatform.SODA && platformSlots.isEmpty()) {
                    PageCaption(t("汽水扫码登录"))
                }
                if (platform == MusicPlatform.QQ && platformSlots.isEmpty()) {
                    // iOS caption, 钥匙串 adapted to 本机 on Android.
                    PageCaption(
                        t(
                            "使用 QQ 扫码登录，用于解析会员歌曲；" +
                                "登录态只保存在本机，不会上传，也不会提供给插件",
                        ),
                    )
                }
            }
        }
        // 插件平台 (iOS PlatformAccountsView last section).
        item { PageSectionHeader(t("插件平台")) }
        item {
            val plugins = pluginManager?.plugins?.value.orEmpty()
            PageCard {
                if (plugins.isEmpty()) {
                    Column(
                        modifier = Modifier.padding(
                            horizontal = 20.dp,
                            vertical = 14.dp,
                        ),
                    ) {
                        Text(
                            text = t("还没有插件平台"),
                            fontSize = 14.sp,
                            color = MaterialTheme.colorScheme
                                .onSurfaceVariant,
                        )
                        if (onOpenPlugins != null) {
                            Spacer(Modifier.height(8.dp))
                            Text(
                                text = t("去插件页安装"),
                                fontSize = 14.sp,
                                color = PinelyColors.SpecifiedBlue,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable { onOpenPlugins() }
                                    .padding(vertical = 4.dp),
                            )
                        }
                    }
                } else {
                    plugins.forEachIndexed { index, plugin ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            PinelyIcon(
                                glyph = PinelyGlyph.Layers,
                                color = if (plugin.isEnabled) {
                                    MaterialTheme.colorScheme.onSurface
                                } else {
                                    MaterialTheme.colorScheme
                                        .onSurfaceVariant
                                },
                                size = 20.dp,
                            )
                            Spacer(Modifier.width(12.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = plugin.manifest.name,
                                    fontSize = 14.sp,
                                    color = MaterialTheme.colorScheme.onSurface,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = if (plugin.isEnabled) {
                                        t("已启用")
                                    } else {
                                        t("未启用")
                                    },
                                    fontSize = 11.5.sp,
                                    color = MaterialTheme.colorScheme
                                        .onSurfaceVariant,
                                )
                            }
                            Text(
                                text = plugin.manifest.capabilities
                                    .joinToString(" · ") { it.displayName },
                                fontSize = 11.5.sp,
                                color = MaterialTheme.colorScheme
                                    .onSurfaceVariant.copy(alpha = 0.7f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (index != plugins.lastIndex ||
                            onOpenPlugins != null
                        ) {
                            PageDivider(startIndent = 54)
                        }
                    }
                    if (onOpenPlugins != null) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onOpenPlugins() }
                                .padding(horizontal = 16.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = t("管理插件"),
                                fontSize = 14.sp,
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                        }
                    }
                }
            }
            // iOS LoginCenterView footer, 钥匙串 adapted to 本机.
            PageCaption(t("登录态只保存在本机，不会上传，也不会提供给插件"))
        }
    }
}

/** Blue 添加账号 row — the one blue exception on this page. */
@Composable
private fun AddAccountRow(
    label: String,
    glyph: PinelyGlyph,
    showDivider: Boolean,
    onClick: () -> Unit,
) {
    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable { onClick() }
                .padding(horizontal = 16.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            PinelyIcon(
                glyph = glyph,
                color = PinelyColors.SpecifiedBlue,
                size = 21.dp,
            )
            Spacer(Modifier.width(14.dp))
            Text(
                text = label,
                fontSize = 15.5.sp,
                color = PinelyColors.SpecifiedBlue,
            )
        }
        if (showDivider) PageDivider(startIndent = 58)
    }
}

/**
 * Account row: tap switches the active account, long-press edits the
 * local profile, swipe-left reveals the red 删除 button (iOS Beta29;
 * tapping it still asks for confirmation). Hand-rolled swipe instead
 * of SwipeToDismissBox for API stability.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun AccountRow(
    slot: AccountSlot,
    showDivider: Boolean,
    onClick: () -> Unit,
    onLongPress: () -> Unit,
    onDelete: () -> Unit,
) {
    val density = LocalDensity.current
    val deleteWidthPx = with(density) { 88.dp.toPx() }
    var offsetX by remember(slot.id, slot.platform) { mutableFloatStateOf(0f) }

    Column {
        Box(modifier = Modifier.fillMaxWidth()) {
            // Red delete action revealed behind the row.
            Box(
                modifier = Modifier
                    .align(Alignment.CenterEnd)
                    .width(88.dp)
                    .height(72.dp)
                    .background(PinelyColors.FavoriteRed)
                    .clickable {
                        offsetX = 0f
                        onDelete()
                    },
                contentAlignment = Alignment.Center,
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    PinelyIcon(
                        glyph = PinelyGlyph.Trash,
                        color = Color.White,
                        size = 18.dp,
                    )
                    Text(text = t("删除"), color = Color.White, fontSize = 11.5.sp)
                }
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .offset { IntOffset(offsetX.roundToInt(), 0) }
                    .background(MaterialTheme.colorScheme.surface)
                    .combinedClickable(
                        onClick = {
                            if (offsetX != 0f) offsetX = 0f else onClick()
                        },
                        onLongClick = onLongPress,
                    )
                    .pointerInput(slot.id, slot.platform) {
                        detectHorizontalDragGestures(
                            onDragEnd = {
                                offsetX =
                                    if (offsetX < -deleteWidthPx / 2) -deleteWidthPx else 0f
                            },
                            onDragCancel = { offsetX = 0f },
                        ) { _, dragAmount ->
                            offsetX = (offsetX + dragAmount)
                                .coerceIn(-deleteWidthPx, 0f)
                        }
                    }
                    .padding(horizontal = 16.dp, vertical = 11.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                AccountAvatar(slot = slot, sizeDp = 38)
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = slot.displayName,
                        fontSize = 15.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = accountSubtitle(slot),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (slot.active) {
                    Text(
                        text = t("当前"),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        if (showDivider) PageDivider(startIndent = 76)
    }
}

private fun accountSubtitle(slot: AccountSlot): String =
    if (slot.platform == MusicPlatform.QQ && slot.id.all { it.isDigit() }) {
        "QQ号 ${slot.id}"
    } else {
        "已登录"
    }

/** Custom avatar is a local file; AvatarImage only loads http covers. */
@Composable
private fun AccountAvatar(slot: AccountSlot, sizeDp: Int) {
    val localBitmap = rememberLocalAvatar(slot.customAvatarUri)
    if (localBitmap != null) {
        Image(
            bitmap = localBitmap,
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier
                .size(sizeDp.dp)
                .clip(CircleShape),
        )
    } else {
        AvatarImage(url = slot.avatarUrl, size = sizeDp.dp)
    }
}

@Composable
private fun rememberLocalAvatar(path: String?): ImageBitmap? {
    var bitmap by remember(path) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(path) {
        bitmap = if (path.isNullOrBlank()) {
            null
        } else {
            withContext(Dispatchers.IO) {
                runCatching {
                    val file = File(path.removePrefix("file://"))
                    if (file.exists()) {
                        BitmapFactory.decodeFile(file.absolutePath)?.asImageBitmap()
                    } else {
                        null
                    }
                }.getOrNull()
            }
        }
    }
    return bitmap
}

// ---------------------------------------------------------------------------
// 编辑资料 (long-press, local-only)
// ---------------------------------------------------------------------------

@Composable
private fun AccountProfileEditDialog(
    slot: AccountSlot,
    onDismiss: () -> Unit,
    onSave: (nickname: String?, avatarPath: String?, clearAvatar: Boolean) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var nickname by remember(slot.id, slot.platform) {
        mutableStateOf(slot.customNickname ?: slot.nickname)
    }
    var pickedAvatarPath by remember(slot.id, slot.platform) {
        mutableStateOf<String?>(null)
    }
    var clearAvatar by remember(slot.id, slot.platform) { mutableStateOf(false) }

    val picker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.GetContent(),
    ) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val path = withContext(Dispatchers.IO) {
                runCatching {
                    val dir = File(context.filesDir, "account-avatars")
                        .apply { mkdirs() }
                    val target = File(
                        dir,
                        "${slot.platform.name}-${slot.id}-" +
                            "${System.currentTimeMillis()}.img",
                    )
                    context.contentResolver.openInputStream(uri)?.use { input ->
                        target.outputStream().use { output -> input.copyTo(output) }
                    } ?: error("unreadable")
                    // Validate it decodes before keeping it.
                    if (BitmapFactory.decodeFile(target.absolutePath) == null) {
                        target.delete()
                        error("undecodable")
                    }
                    target.absolutePath
                }.getOrNull()
            }
            if (path == null) {
                message(t("这张图片读不了，换一张试试"))
            } else {
                pickedAvatarPath = path
                clearAvatar = false
            }
        }
    }

    val previewSlot = slot.copy(
        customAvatarUri = when {
            clearAvatar -> null
            pickedAvatarPath != null -> pickedAvatarPath
            else -> slot.customAvatarUri
        },
    )

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(t("编辑资料")) },
        text = {
            Column {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .clickable { picker.launch("image/*") }
                        .padding(vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    AccountAvatar(slot = previewSlot, sizeDp = 38)
                    Spacer(Modifier.width(12.dp))
                    Text(
                        text = t("更换头像"),
                        fontSize = 15.5.sp,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
                if (slot.customAvatarUri != null && !clearAvatar) {
                    TextButton(
                        onClick = {
                            clearAvatar = true
                            pickedAvatarPath = null
                        },
                    ) {
                        Text(t("恢复默认头像"), color = PinelyColors.FavoriteRed)
                    }
                }
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = nickname,
                    onValueChange = { nickname = it },
                    singleLine = true,
                    label = { Text(t("昵称")) },
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(Modifier.height(10.dp))
                Text(
                    text = t("只在本机保存和显示，不会上传到平台；「我的」里的账号同步更新。"),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        confirmButton = {
            TextButton(
                onClick = {
                    onSave(
                        nickname.trim().takeIf {
                            it.isNotBlank() && it != slot.nickname
                        },
                        pickedAvatarPath,
                        clearAvatar,
                    )
                },
            ) { Text(t("保存")) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(t("取消")) }
        },
    )
}

// ---------------------------------------------------------------------------
// QQ音乐扫码登录 (QQ / 微信双通道)
// ---------------------------------------------------------------------------

@Composable
fun QQLoginPage(
    store: LocalStore,
    onBack: () -> Unit,
    onSuccess: (AccountSlot) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val client = remember { QQPlatformClientImpl(context) }
    var channel by remember { mutableStateOf(QQQRLogin.Channel.QQ) }
    var attempt by remember { mutableIntStateOf(0) }
    var state by remember { mutableStateOf<QQQRLogin.State?>(null) }
    var qrBitmap by remember { mutableStateOf<ImageBitmap?>(null) }
    var finished by remember { mutableStateOf(false) }

    LaunchedEffect(channel, attempt) {
        state = null
        qrBitmap = null
        finished = false
        client.loginFlow(channel).collect { next ->
            state = next
            when (next) {
                is QQQRLogin.State.QrReady -> {
                    qrBitmap = withContext(Dispatchers.IO) {
                        runCatching {
                            BitmapFactory.decodeByteArray(
                                next.imageBytes, 0, next.imageBytes.size,
                            )?.asImageBitmap()
                        }.getOrNull()
                    }
                }
                is QQQRLogin.State.Success -> {
                    if (!finished) {
                        finished = true
                        val slot = next.slot
                        val existing = store.accountSlots(MusicPlatform.QQ)
                            .firstOrNull { it.id == slot.id }
                        val merged = slot.copy(
                            customNickname =
                                slot.customNickname ?: existing?.customNickname,
                            customAvatarUri =
                                slot.customAvatarUri ?: existing?.customAvatarUri,
                            active = true,
                        )
                        store.upsertAccountSlot(merged)
                        store.setActiveAccount(merged.id, MusicPlatform.QQ)
                        message(t("登录成功！"))
                        onSuccess(merged)
                    }
                }
                else -> Unit
            }
        }
    }

    val appName = if (channel == QQQRLogin.Channel.QQ) "QQ" else "微信"
    val expired = state is QQQRLogin.State.Expired
    val scanned = state as? QQQRLogin.State.Scanned
    val failed = state as? QQQRLogin.State.Failed

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background),
    ) {
        PageHeader(title = t("QQ音乐扫码登录"), onBack = onBack)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // Segmented QQ扫码 / 微信扫码, monochrome.
            Row(
                modifier = Modifier
                    .padding(horizontal = 20.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(MaterialTheme.colorScheme.surfaceVariant)
                    .padding(2.dp),
            ) {
                listOf(
                    QQQRLogin.Channel.QQ to t("QQ扫码"),
                    QQQRLogin.Channel.WECHAT to t("微信扫码"),
                ).forEach { (item, label) ->
                    val selected = channel == item
                    Text(
                        text = label,
                        fontSize = 13.5.sp,
                        fontWeight = if (selected) {
                            FontWeight.SemiBold
                        } else {
                            FontWeight.Normal
                        },
                        color = MaterialTheme.colorScheme.onSurface,
                        textAlign = TextAlign.Center,
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(8.dp))
                            .background(
                                if (selected) {
                                    MaterialTheme.colorScheme.surface
                                } else {
                                    Color.Transparent
                                },
                            )
                            .clickable { channel = item }
                            .padding(vertical = 7.dp),
                    )
                }
            }

            Text(
                text = if (channel == QQQRLogin.Channel.QQ) {
                    t(
                        "使用 QQ 扫码登录，用于解析会员歌曲；" +
                            "登录态只保存在本机，不会上传，也不会提供给插件",
                    )
                } else {
                    t("使用微信扫码登录 QQ音乐")
                },
                fontSize = 12.5.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(horizontal = 24.dp),
            )

            Box(
                modifier = Modifier
                    .size(208.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color.White)
                    .clickable(enabled = expired) { attempt += 1 },
                contentAlignment = Alignment.Center,
            ) {
                val bitmap = qrBitmap
                if (bitmap != null) {
                    Image(
                        bitmap = bitmap,
                        contentDescription = null,
                        modifier = Modifier
                            .size(180.dp)
                            .alpha(if (expired || scanned != null) 0.25f else 1f),
                    )
                } else {
                    CircularProgressIndicator(
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
                when {
                    expired -> Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = t("二维码已失效"),
                            fontSize = 11.5.sp,
                            fontWeight = FontWeight.Medium,
                            color = Color.Black,
                        )
                        MonochromeButton(label = t("刷新")) { attempt += 1 }
                    }
                    scanned != null -> Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier.padding(12.dp),
                    ) {
                        PinelyIcon(
                            glyph = PinelyGlyph.Check,
                            color = Color(0xFF34C759),
                            size = 29.dp,
                        )
                        Text(
                            text = t("已扫码"),
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = Color.Black,
                        )
                        Text(
                            text = scanned.nickname?.let {
                                "$it，请在 $appName 上确认"
                            } ?: "请在 $appName 上确认",
                            fontSize = 10.5.sp,
                            color = Color.DarkGray,
                            textAlign = TextAlign.Center,
                        )
                    }
                    else -> Unit
                }
            }

            when {
                failed != null -> Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.padding(horizontal = 20.dp),
                ) {
                    Text(
                        text = failed.message,
                        fontSize = 11.5.sp,
                        color = PinelyColors.FavoriteRed,
                        textAlign = TextAlign.Center,
                    )
                    MonochromeButton(label = t("重试")) { attempt += 1 }
                }
                state == null -> StatusText("正在获取二维码…")
                state is QQQRLogin.State.Waiting ||
                    state is QQQRLogin.State.QrReady ->
                    StatusText("打开 $appName，扫一扫登录")
                scanned != null -> StatusText("等待 $appName 确认…")
                expired -> StatusText("二维码已失效，请刷新")
                state is QQQRLogin.State.Success -> StatusText("登录成功！")
                else -> StatusText("正在完成登录…")
            }

            Text(
                text = "只有一台设备？截图二维码，到 $appName 的扫一扫里选择相册识别，然后回到这里即可",
                fontSize = 10.5.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(horizontal = 20.dp),
            )
        }
    }
}

@Composable
private fun StatusText(text: String) {
    Text(
        text = text,
        fontSize = 11.5.sp,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        textAlign = TextAlign.Center,
        modifier = Modifier.padding(horizontal = 20.dp),
    )
}

/** Filled monochrome button (black in light / white in dark). */
@Composable
private fun MonochromeButton(label: String, onClick: () -> Unit) {
    Text(
        text = label,
        fontSize = 13.5.sp,
        fontWeight = FontWeight.SemiBold,
        color = MaterialTheme.colorScheme.background,
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(MaterialTheme.colorScheme.onSurface)
            .clickable { onClick() }
            .padding(horizontal = 22.dp, vertical = 8.dp),
    )
}

// ---------------------------------------------------------------------------
// 汽水音乐登录 (isolated WebView PC scan, via SodaPcLoginHelper)
// ---------------------------------------------------------------------------

@Composable
fun SodaLoginPage(
    store: LocalStore,
    onBack: () -> Unit,
    onSuccess: (AccountSlot) -> Unit,
    message: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val client = remember { SodaPlatformClientImpl(context) }
    val mainHandler = remember { Handler(Looper.getMainLooper()) }

    var session by remember { mutableIntStateOf(0) }
    var qrUrl by remember { mutableStateOf<String?>(null) }
    var status by remember { mutableStateOf("") }
    var statusIsError by remember { mutableStateOf(false) }
    var finished by remember { mutableStateOf(false) }
    // 2046: QR is dead, offer the clean-isolation + fresh-PC-device
    // retry instead of leaving a scannable-looking dead code up.
    var challenge2046 by remember { mutableStateOf(false) }
    var pendingResetDevice by remember { mutableStateOf(false) }
    // 2046 verify page (when passport offered one): shown in a
    // second WebView sharing the same cookie jar, while the hidden
    // login WebView keeps polling check_qrconnect — verification
    // flips it to confirmed on the same token.
    var challengeUrl by remember { mutableStateOf<String?>(null) }

    val qrBitmap = remember(qrUrl) {
        qrUrl?.let { runCatching { qrCodeBitmap(it) }.getOrNull() }
    }

    fun restart(resetDevice: Boolean = false) {
        qrUrl = null
        status = ""
        statusIsError = false
        finished = false
        challenge2046 = false
        challengeUrl = null
        pendingResetDevice = resetDevice
        session += 1
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background),
    ) {
        PageHeader(title = t("汽水音乐登录"), onBack = onBack)

        // Invisible isolated WebView driving the official SDK QR flow;
        // SodaPcLoginHelper clears cookies/cache/storage, sets the
        // desktop UA and harvests sessionid on confirmation. The
        // native UI renders the QR it posts back.
        key(session) {
            var webViewRef by remember { mutableStateOf<WebView?>(null) }
            // Snapshot for this session only; a later plain refresh
            // resets pendingResetDevice before bumping the session.
            val resetDevice = remember(session) { pendingResetDevice }
            AndroidView(
                factory = { ctx ->
                    WebView(ctx).also { webView ->
                        webViewRef = webView
                        client.loginHelper.start(
                            webView,
                            object : SodaLoginCallback {
                                override fun onQr(url: String) {
                                    mainHandler.post {
                                        qrUrl = url
                                        status = ""
                                        statusIsError = false
                                        challenge2046 = false
                                    }
                                }

                                override fun onStatus(
                                    text: String,
                                    isError: Boolean,
                                ) {
                                    mainHandler.post {
                                        status = text
                                        statusIsError = isError
                                    }
                                }

                                override fun onConfirmed(cookieHeader: String) {
                                    mainHandler.post {
                                        if (finished) return@post
                                        finished = true
                                        status = t("已确认，正在保存登录态…")
                                        statusIsError = false
                                        scope.launch {
                                            val slot = runCatching {
                                                val id = client.saveLogin(cookieHeader)
                                                client.accountSlots()
                                                    .firstOrNull { it.id == id }
                                            }.getOrNull()
                                            if (slot == null) {
                                                finished = false
                                                status =
                                                    "扫码成功但保存登录态失败，请刷新二维码重试"
                                                statusIsError = true
                                            } else {
                                                val existing = store
                                                    .accountSlots(MusicPlatform.SODA)
                                                    .firstOrNull { it.id == slot.id }
                                                val merged = slot.copy(
                                                    customNickname = slot.customNickname
                                                        ?: existing?.customNickname,
                                                    customAvatarUri = slot.customAvatarUri
                                                        ?: existing?.customAvatarUri,
                                                    active = true,
                                                )
                                                store.upsertAccountSlot(merged)
                                                store.setActiveAccount(
                                                    merged.id, MusicPlatform.SODA,
                                                )
                                                message(t("汽水PC客户端扫码已确认，登录态已保存"))
                                                onSuccess(merged)
                                            }
                                        }
                                    }
                                }

                                override fun onError(errorMessage: String) {
                                    mainHandler.post {
                                        status = errorMessage
                                        statusIsError = true
                                    }
                                }

                                override fun onChallenge2046(
                                    stage: String,
                                    description: String?,
                                    verifyUrl: String?,
                                    shape: String?,
                                ) {
                                    mainHandler.post {
                                        // QR taken down (cannot be
                                        // rescanned); polling continues
                                        // in the hidden WebView while
                                        // the user verifies.
                                        qrUrl = null
                                        challenge2046 = true
                                        challengeUrl = verifyUrl
                                        status = if (verifyUrl != null) {
                                            "汽水要求身份验证，请在下方完成验证，" +
                                                "完成后会自动继续登录"
                                        } else {
                                            SodaPcLoginHelper
                                                .challenge2046Message(stage)
                                        }
                                        statusIsError = true
                                    }
                                }
                            },
                            resetPcDevice = resetDevice,
                        )
                    }
                },
                modifier = Modifier
                    .size(1.dp)
                    .alpha(0.01f),
            )
            DisposableEffect(session) {
                onDispose {
                    webViewRef?.let { webView ->
                        client.loginHelper.detach(webView)
                        webView.destroy()
                    }
                    webViewRef = null
                }
            }
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            if (qrBitmap != null) {
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(14.dp))
                        .background(Color.White)
                        .padding(12.dp),
                ) {
                    Image(
                        bitmap = qrBitmap,
                        contentDescription = null,
                        modifier = Modifier.size(220.dp),
                    )
                }
            } else if (challengeUrl != null) {
                // Challenge page replaces the QR box; no spinner —
                // the user is verifying, polling runs behind it.
                ChallengeWebView(
                    url = challengeUrl!!,
                    onDone = { challengeUrl = null },
                )
            } else {
                Box(
                    modifier = Modifier.size(220.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    if (challenge2046 || statusIsError) {
                        // Terminal/challenge state: stop spinning.
                        Text(
                            text = "⚠",
                            fontSize = 44.sp,
                            color = PinelyColors.FavoriteRed,
                        )
                    } else {
                        CircularProgressIndicator(
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                    }
                }
            }
            Text(
                text = t("汽水扫码：请自备两台设备，用另一台设备的汽水音乐 App 扫码（PC客户端登录，播放和歌单同步都靠它）。"),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurface,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(top = 16.dp, start = 32.dp, end = 32.dp),
            )
            if (status.isNotEmpty()) {
                Text(
                    text = status,
                    fontSize = if (statusIsError) 15.sp else 12.sp,
                    fontWeight = if (statusIsError) {
                        FontWeight.SemiBold
                    } else {
                        FontWeight.Normal
                    },
                    color = if (statusIsError) {
                        PinelyColors.FavoriteRed
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    },
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(top = 8.dp, start = 32.dp, end = 32.dp),
                )
            }
            Spacer(Modifier.height(16.dp))
            if (challenge2046) {
                // 2046 retry: fresh isolation (every restart wipes
                // cookies/storage/cache) PLUS a newly registered PC
                // device, in case the challenge is bound to the
                // persisted device_id. Plain refresh keeps the device.
                Text(
                    text = t("清隔离并换新PC设备重试"),
                    fontSize = 15.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable { restart(resetDevice = true) }
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                )
            }
            Text(
                text = t("刷新二维码"),
                fontSize = 15.5.sp,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable { restart() }
                    .padding(horizontal = 16.dp, vertical = 8.dp),
            )
        }
    }
}


/**
 * 2046 identity-verification page. Shares the process cookie jar
 * with the hidden login WebView (never wiped here), so completing
 * verification is visible to the still-polling check_qrconnect.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun ChallengeWebView(url: String, onDone: () -> Unit) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        AndroidView(
            factory = { ctx ->
                WebView(ctx).apply {
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = true
                    settings.userAgentString =
                        dev.yuxinqiao.kumone.data.soda.SodaHttp.PC_USER_AGENT
                    webViewClient = WebViewClient()
                    loadUrl(url)
                }
            },
            modifier = Modifier
                .fillMaxWidth()
                .height(420.dp)
                .padding(horizontal = 16.dp)
                .clip(RoundedCornerShape(14.dp)),
        )
        Text(
            text = t("已完成验证"),
            fontSize = 15.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier
                .clip(RoundedCornerShape(8.dp))
                .clickable { onDone() }
                .padding(horizontal = 16.dp, vertical = 8.dp),
        )
    }
}
