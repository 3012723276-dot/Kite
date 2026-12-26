# Changelog

每个版本必须在此记录变更；发布流程会提取对应版本的段落，作为 GitHub Release
正文并渲染进 Sparkle appcast 的更新说明。段落格式：`## iOS <版本号> - <日期>`（0.1.62 之前的版本为 `## <版本号> - <日期>`，提取脚本两种都识别），条目必须写成单行。

每个版本先写完整的**英文**部分（`### Added` / `### Fixed` / `### Improved`），再用一条
`---` 分隔，随后是完整的**中文**部分（`### 新增` / `### 修复` / `### 改进`）。英文块与中文块
的条目一一对应、顺序一致。（0.3.19 起采用此双语分块格式；更早的版本沿用旧的中英交替格式。）

## iOS 0.1.7-Beta36 - 2026-12-26

### Fixed
- Soda Music lyrics now come from Soda Music itself. The Soda client had no lyric path at all, so every Soda track fell through to the cross-platform fallback, which searched QQ Music by title and showed QQ Music lyrics under a Soda song (log: 歌词来自QQ音乐）. Lyrics are read from the PC track detail (`pc/track_v2` `lyric.content`, with `lang_translations`), converting Soda's word-timed format to LRC plus verbatim word timing so the karaoke wipe keeps Soda's own per-word times; the log now reads 歌词来自汽水音乐. The cross-platform lyric fallback is deleted entirely: each track takes lyrics from its own platform （网易云/QQ音乐/汽水音乐/插件）, and a platform with no lyric shows none instead of another platform's.

---

### 修复
- 汽水音乐歌词现在从汽水音乐自己取。之前汽水客户端根本没有取歌词的路，每首汽水歌都掉进跨平台兜底，按歌名去 QQ音乐搜、把 QQ音乐的歌词显示在汽水歌下面（日志写着「歌词来自QQ音乐」）。现在从 PC 曲目详情读歌词（`pc/track_v2` 的 `lyric.content`，带 `lang_translations` 翻译），把汽水逐字格式转成 LRC 加逐字时间，卡拉 OK 高亮用汽水自己的逐字时间；日志改成「歌词来自汽水音乐」。跨平台歌词兜底整条删掉：每首歌只从它对应的软件取歌词（网易云/QQ音乐/汽水音乐/插件），原平台没有歌词就不显示，不拿别的平台的凑。

## iOS 0.1.7-Beta35 - 2026-12-26

### Fixed
- Soda Music listening duration and play count now actually get reported. Beta34 only wrote recently-played history (`{track_ids:[id]}`), which lands but carries neither seconds nor a count, so the Soda app's 听歌时长/次数 never moved. Play start now also sends the applog `audio_play` event and the `pc/action` play action; play finish sends applog `audio_over` + `audio_finish` + `player_metrics(finish)` with the actual played milliseconds, in an identity envelope (account user_id + the same PC device_id). The applog channel is unsigned; `pc/action` officially needs the PC signer Pinely does not have and answers 200 even anonymous, so its log line says sent, not counted — whether Soda credits duration/count is verified in the Soda app, not claimed here.
- Run log levels for Soda Music: successes （整曲取链成功/已解密/最近播放上报成功/已注册/票据续期） are info now, not warnings. One helper hardcoded warning for every Soda line, so a healthy log read as all failures. The recently-played outbox also stops retrying a track that never lands after 3 attempts (one track re-logged 未生效 on every play), and failure lines now include the server's `status_info` message instead of field names only.

---

### 修复
- 汽水音乐听歌时长和播放次数现在真的上报了。Beta34 只写最近播放历史（`{track_ids:[id]}`），能落地但不带秒数也不带计数，所以汽水音乐 App 里的听歌时长/次数一直不动。开播现在同时发 applog `audio_play` 事件和 `pc/action` 播放动作；播完发 applog `audio_over` + `audio_finish` + `player_metrics(finish)`，带实际播放毫秒数，信封里带账号 user_id 和与业务请求同一份 PC device_id。applog 通道不用签名；`pc/action` 官方需要 PC 签名器、Pinely 没有，而且匿名也回 200，所以日志只写已发送、不写已计数——汽水到底计不计时长/次数去汽水音乐 App 里核对，不在这里吹。
- 汽水音乐运行日志级别：成功类（整曲取链成功/已解密/最近播放上报成功/已注册/票据续期）改成信息，不再是警告。之前一个函数把汽水所有日志写死警告，正常的日志看起来全是失败。最近播放 outbox 里一直不落地的曲目重试 3 次后放弃（之前有一首每次播放都刷一条未生效），失败日志也带上服务器 `status_info` 原文，不再只有字段名。

## iOS 0.1.7-Beta34 - 2026-12-26

### Fixed
- Soda Music full-track key extraction now reads the PC player-info PlayAuth shape the device actually returns (log: head=11, length 52): a 2-char "11" tag and plaintext "1" + 32 hex key + "1". Beta32/33 only accepted a base36 key-length prefix or an exact 32/64 hex run, so this 34-char all-hex plaintext never yielded a key, every leg answered preview-only, and the track only played via another source. The V2 transform also subtracts the correct rolling previous byte now. This was a code bug in extraction, not the PC route: login and the full-track encrypted stream were already arriving.
- The long-press profile-editing hint on the platform-accounts page moves from the very bottom to directly under the 平台账号 title, above 网易云音乐.

---

### 修复
- 汽水音乐整曲密钥提取改认 PC player-info 实际返回的 PlayAuth 形状（日志 head=11、长度 52）：2 字符「11」标签，明文是「1」+ 32 位 hex 密钥 +「1」。Beta32/33 只认 base36 密钥长度前缀或正好 32/64 位的 hex 段，这段 34 位全 hex 的明文永远解不出密钥，每条路都只回试听，最后靠别的音源才出声。V2 变换减的滚动前一字节也改对了。这是提取代码写错，不是 PC 这条路行不通：登录和整曲加密流本来就已经拿到了。
- 平台账号页长按编辑资料的小字提示从页面最底下挪到「平台账号」标题正下方、网易云音乐上面。

## iOS 0.1.7-Beta33 - 2026-12-26

### Added
- 设置 → 常用音乐软件 (NetEase Cloud Music / QQ Music / Soda Music), a menu picker in the same shape as the language picker. It is display only: 我喜欢的音乐 opens on the chosen platform and 我的歌单 shows that platform's section first. It never influences audio-source playback order, which stays with the 查看音源 list; it starts from the old 播放源顺序 head platform so the default tab does not jump.

### Removed
- 设置 → 播放源顺序 is deleted. Cross-platform fallback and the player source menu now derive their order from the 查看音源 list (pyncmd stands in for NetEase, plugin sources collapse to the single 插件 source), so there is one sortable list instead of two.

### Fixed
- Soda Music full-track decryption now understands the V2 PlayAuth (spade) layout (head app_v2/web_v2: swapped byte pairs, previous-byte transform). Beta32 only knew V1, so device logs showed PlayAuth解不出密钥, every fallback leg answered the same 60-second preview, and the track only played after the gray-source chain found it elsewhere. The key is also validated before downloading the ciphertext.
- Soda Music playback is faster and no longer shows the car channel for catalog tracks: PC login has no car ticket and car mget is risk-gated preview-only, so that leg is gone; the four serial h5 legs collapse to one, and a preview-only catalog track skips the (currently empty) same-name search and goes straight to the 查看音源 chain. Car stays for non-track entities and roaming.

---

### 新增
- 设置里加「常用音乐软件」（网易云 / QQ音乐 / 汽水音乐），做成和语言一样的菜单选择格式。这个选项只管显示：点「我喜欢的歌」优先打开选的这个平台，「我的歌单」优先显示这个平台的歌单区；它不干预音源播放顺序，播放顺序还是「查看音源」那份排序。默认值接旧「播放源顺序」排第一的平台，升级后默认页不跳。

### 删除
- 设置里的「播放源顺序」删了。跨平台兜底和播放页播放源菜单的顺序改从「查看音源」列表推导（pyncmd 代表网易云、插件音源合并成一个「插件」源），只剩一份能排序的列表，不再两份打架。

### 修复
- 汽水音乐整曲解密补上 V2 版 PlayAuth（spade）布局（head 为 app_v2/web_v2：相邻字节对交换、变换多减前一字节）。Beta32 只认 V1，真机日志报 PlayAuth解不出密钥，后面每条兜底路都只回同一个 60 秒试听，最后靠灰度音源链在别处找到才出声。密钥也改成下载密文之前先验证。
- 汽水音乐播放提速，目录曲目不再显示车机：PC 登录没有车机票据、车机 mget 被风控且只有试听，这条路删掉；四条串行 h5 路并成一条；只有试听的目录曲目跳过当前返回空的同名搜索，直接进「查看音源」链。车机保留给非 track 实体和漫游。

## iOS 0.1.7-Beta32 - 2026-12-26

### Added
- Imported plugin sources sync into 设置 → 查看音源 automatically: importing a plugin source adds its row there with its own switch, sortable in the same list, and gray tracks try it in that order. Plugins imported before this sync join on launch, deleting a plugin removes its row, and a hint under the list says so.
- Long-press profile editing (avatar + nickname) now works for every account on all three platforms, not just Soda Music, with a hint at the bottom of the platform-accounts page. Edits are stored per account on this device only, never uploaded, and show in sync in the「我的」account header and switcher; deleting an account clears its local edits. Existing Soda custom avatar/nickname carry over.

### Removed
- Soda Music web sign-in is gone: the 网页登录 tab, its web view, and the Save Login State flow are deleted now that PC QR sign-in works. Soda sign-in is the PC client QR only.
- The 洛雪独家音源 and 独家音源V5 plugin sources are deleted: both threw TypeError on load (they were byte-identical scripts). Existing installs purge the seeded copies on launch, and their rows leave 查看音源; the other six bundled sources stay.

### Fixed
- No VIP means gray, never a preview: a NetEase trial clip or a Soda Music preview-only answer is no longer played (or downloaded) — the track is treated as gray and the 查看音源 sources are tried one by one in the user's order, QQ Music / Soda Music tracks included after their own platform is exhausted (their own source is skipped in the list, pyncmd matches the NetEase version first instead of using a synthetic id). The track is skipped only when every enabled source fails too.
- Soda Music full tracks actually play: the PC full-track stream is CENC-encrypted MP4, and Beta31 handed the ciphertext straight to the player after resolving it (log: pc/track整曲）, so nothing sounded while plain previews had always worked. The PlayInfo entry's PlayAuth is now decoded to the AES key, the stream is downloaded and CENC AES-CTR decrypted on device to a local file (enca patched back to mp4a/fLaC), and that file plays. Downloads of Soda tracks save the decrypted file too.
- Soda Music play reporting shape: the recently-played write is exactly `{track_ids:[id]}` sent at play start with the PC client identity and verified by native readback. Beta31 sent invented duration fields at finish with an empty-device web identity and the write landed nowhere (no status_code, no readback row). Listening-duration applog / play-count pc/action still need the official signer and are not faked.

---

### 新增
- 导入的插件音源会自动同步到设置里的「查看音源」：导入后那里就多一行，有自己的开关，可以在同一个列表里排序，灰度歌曲按排的顺序试它。之前导入的插件启动时也会同步进去，删掉插件那行也跟着没，列表下面有小字提示。
- 长按编辑资料（头像和昵称）三平台所有账号都能用了，不再只有汽水音乐，平台账号页底下加了小字提示。编辑按账号只存在本机、不会上传，「我的」账号栏和切换列表同步显示；删账号时清掉它的本机编辑。汽水原有的自定义头像/昵称保留。

### 删除
- 汽水音乐网页登录删了：PC 扫码能登录后，「网页登录」分段、网页和「保存登录态」整套去掉，汽水只剩 PC 客户端扫码登录。
- 洛雪独家音源和独家音源V5 两个插件音源删了：俩一加载就报 TypeError（本来就是同一份脚本）。已装的会在启动时清掉种下的副本，「查看音源」里也不再有这两行；其余六个内置音源保留。

### 修复
- 没 VIP 就是灰度歌曲，绝不播试听：网易云的试听片段、汽水音乐只有试听的回答都不再播放（下载也不下试听），歌曲按灰度处理，按「查看音源」排的顺序依次试每个音源；QQ音乐/汽水音乐的歌在原平台走完后也进音源链（列表里跳过它自己的那个源，pyncmd 先匹配网易云同名版本再取链，不拿假 id 乱查）。所有开启的音源都播不了，才跳过这首。
- 汽水音乐整曲能播了：PC 整曲流是 CENC 加密的 MP4，Beta31 取到链后把密文直接塞给播放器（日志显示 pc/track整曲），所以没声音，明文试听以前一直能播。现在把 PlayInfo 里的 PlayAuth 解成 AES 密钥，下载后在本机做 CENC AES-CTR 解密成本地文件（enca 改回 mp4a/fLaC）再播放。下载汽水歌曲存的也是解密后的文件。
- 汽水音乐播放上报形状修正：最近播放写入就是 `{track_ids:[id]}`，开播时以 PC 客户端身份发送、原生回读验证。Beta31 在播完时塞自创的时长字段、用空设备网页身份发，写入没落地（无 status_code、回读无此曲）。听歌时长 applog 和播放次数 pc/action 还需要官方签名器，不假装已同步。

## iOS 0.1.7-Beta31 - 2026-12-26

### Fixed
- Soda Music sign-in is the PC client again, done properly: the QR flow now runs inside an isolated web view loading the official security SDK (ttwid + bdms), because manual HTTP polling answered error_code=7 after every scan (Beta27-30, PC and Android alike). The QR encodes the dedicated scan_login entry with the token from qrcode_index_url while polling keeps the response token — the two tickets are no longer mixed up, and the generic SDK URL is no longer shown. Playback tries the PC client identity first again.

### Added
- 查看音源 is one reorderable list: long-press and drag to sort every source, including the three locked ones (QQ音乐 / 汽水音乐 / pyncmd stay always on and cannot be switched off, but they can move). Switches turn on and off normally, and gray tracks try enabled sources one by one in exactly the order shown, with a hint under 音源 explaining that the order decides which source is tried first.
- 运行日志 gains a share button that exports the log as a text file, so it can be saved to Files or sent on.

---

### 修复
- 汽水音乐登录改回 PC 客户端接口，这次做对：扫码流程放进隔离网页里加载官方安全 SDK（ttwid + bdms），因为手工 HTTP 轮询每次扫完都回 error_code=7（Beta27-30，PC 和安卓机都一样）。二维码编码的是专用 scan_login 入口、带 qrcode_index_url 里的票据，轮询用响应里的另一个票据，两个票据不再混，通用 SDK 链接也不再拿来当二维码。播放取链也先走 PC 客户端身份。

### 新增
- 查看音源改成一个可排序列表：长按拖动就能给所有音源排序，包括锁定的三个（QQ音乐 / 汽水音乐 / pyncmd 固定开启、不能关，但可以挪位置）。开关可以正常打开关闭，灰度歌曲按列表排的顺序依次试每个音源能不能播放，音源下面有小字提示说明排序决定先试哪个。
- 运行日志加了分享按钮，日志导出成文本文件，可以保存到文件或发出去。

## iOS 0.1.7-Beta30 - 2026-12-25

### Changed
- Soda Music sign-in and playback now present as an Android device (com.luna.music) instead of the PC client, the same bypass QQ Music uses for its Android channel: Android device registration, passport QR with Android parameters, and the first playback leg tries the Android identity (/luna/track and h5/track_v2 with Android client parameters and the session) before PC/h5/car. The PC QR still scanned to error_code=7 on device and the account's free_vip entitlement is a mobile one.
- Account swipe-delete button is red on the platform accounts page and the account switcher.

---

### 变更
- 汽水音乐登录和播放改成安卓机身份（com.luna.music），和 QQ音乐走安卓通道绕一下同理，不再用 PC 客户端：安卓设备注册、带安卓参数的 passport 取码/轮询，播放取链先走安卓身份（带安卓客户端参数和登录态的 /luna/track 与 h5/track_v2），再走 PC/h5/车机。PC 码真机扫了还是 error_code=7，而且账号的 free_vip 权益本来就是移动端的。
- 平台账号页和账号切换的左滑删除按钮改红色。

## iOS 0.1.7-Beta29 - 2026-12-25

### Fixed
- SettingsManager init: the Beta28 default-on migration mutated `enablePluginAudioSources` / `enabledAudioSourceIDs` before the remaining stored properties were initialized (self access during partial initialization, build error around line 571). Values are now computed into locals and assigned once.

### Changed
- Platform accounts page lists every signed-in account per platform (not just one "signed in" row): QQ Music shows avatar + nickname with QQ号 underneath, Soda Music shows 抖音号 underneath when the profile reports it. The bottom logout buttons are gone — swipe left on an account, tap Delete, then confirm in the final dialog to delete exactly that account. Tapping an account makes it current.
- Soda Music long-press 编辑资料: edit avatar and nickname locally on this device only; the Soda account under「我的」updates in sync and refresh never overwrites it.

---

### 修复
- SettingsManager 初始化：Beta28 默认开启迁移在剩余存储属性初始化前就改 `enablePluginAudioSources` / `enabledAudioSourceIDs`，部分初始化阶段访问 self，构建在 571 行附近报错。改成先算到局部变量再一次性赋值。

### 变更
- 平台账号页把每个平台登录的账号全部列出来（不再只显示一个「已登录」）：QQ音乐显示头像和昵称、底下附 QQ号，汽水音乐底下附抖音号（资料里有才显示）。底下的退出登录按钮删了，改成左滑账号点删除、再在最终确认弹窗点确定，才删掉那一个账号。点账号可设为当前。
- 汽水音乐长按编辑资料：头像和昵称只在本机编辑保存，「我的」里的汽水账号同步更新，刷新不会冲掉。

## iOS 0.1.7-Beta28 - 2026-12-25

### Fixed
- Soda Music PC QR sign-in: the QR now encodes `qrcode_index_url` verbatim — decoding the official passport response's own QR image showed that is its exact content. Beta27 rendered an invented `scan_login` deep link instead; scanning it invalidated the token and polling answered `error_code=7` with no reaction in the app. A dead token (error 7) now auto-refreshes the QR instead of polling forever.

### Changed
- The eight bundled plugin audio sources and 酷狗/酷我音乐 now default ON (one-time flip for existing installs); turn any of them off manually in 查看音源 and it stays off.

### 修复
- 汽水音乐 PC 扫码登录：二维码改为编码 `qrcode_index_url` 原链接——把官方 passport 响应自带的二维码图解码后确认，里面就是这个链接。Beta27 自己拼了个 `scan_login` 专用链接，扫完 token 就废了，轮询一直回 `error_code=7`、App 里没反应。token 废了（error 7）现在自动刷新二维码，不再死等。

### 变更
- 新加的八个插件音源和酷狗/酷我音乐默认开启（老安装一次性打开）；在查看音源里手动关掉后保持关闭。

## iOS 0.1.7-Beta27 - 2026-12-25

### Fixed

- Soda Music sign-in QR is now the PC client code: the car OAuth QR (Douyin scan, ticket-guard credential) is replaced by the official SodaMusic PC login flow — desktop device registration, passport QR with PC client parameters, and the scan_login deep link scanned with the Soda Music app, yielding a real PC session. Playback tries the PC client identity first (/luna/track and /luna/pc/track_v2 with the PC session and client parameters) before the h5 and car legs, since the car channel stayed risk-gated with preview-only results for this account.

---

### 修复

- 汽水音乐扫码换成 PC 客户端的码：删掉车机 OAuth 二维码（抖音扫码、票据凭证），换官方汽水音乐 PC 登录流程——桌面设备注册、带 PC 客户端参数的 passport 取码、汽水音乐 App 扫 scan_login 专用码，拿到真正的 PC 登录态。播放取链先走 PC 客户端身份（带 PC 登录态和客户端参数的 /luna/track 与 /luna/pc/track_v2），再走 h5 和车机垫底，因为车机通道对这个账号一直被风控挡着、只有试听。

## iOS 0.1.7-Beta26 - 2026-12-25

### Fixed

- Soda Music full track: the h5 leg mistook the GetPlayInfo API URL itself (its query carries stream_type=eaudio) for an audio stream and returned it as success, so the web-login cookie never actually got to ask for the full song and only the car-channel 60-second preview played. The playable-URL parser no longer accepts GetPlayInfo endpoints, h5 with the web login now goes first (anonymous h5, then car channel after), preview markers (only_vip_playable / preview entity / video_model_type=2) classify previews alongside duration, every leg logs its outcome, and the anonymous retry is truly cookie-free.
- Plugin artist pages searched Soda Music by fallthrough; they now search their own plugin.

### Added

- Long-press menu on QQ Music / Soda Music / plugin / aggregate search songs now matches NetEase search: Play, Download (into local music), Play Next, Add to Liked, Collect to Playlist, Add to Local Playlist, View Album, View Artist, Copy Link where the platform has a share URL.
- Eight bundled lx custom sources (洛雪独家音源, 全豆要聚合音源, 星澜聚合音源, 星海音乐源, 独家音源V5, 念心音源, 墨澜音乐源, 长青SVIP音源) seeded disabled, each with its own switch; Settings audio sources collapse behind a View Audio Sources button with switches and hints inside, Kugou/Kuwo last. Local playlist rows show a source badge; NetEase gets a sign-out button matching QQ Music / Soda Music.

### Improved

- Support page and README WeChat / USDT (TRON) QR codes replaced with the new white-background versions (same accounts).

---

### 修复

- 汽水音乐整曲：h5 那条路把 GetPlayInfo 接口地址本身（查询里带 stream_type=eaudio）误认成音频流当成功返回，网页登录 cookie 从没真正去要过整曲，最后只能播车机通道的 60 秒试听。现在播放地址解析不再接受 GetPlayInfo 接口，带网页登录的 h5 优先（然后匿名 h5、车机通道垫底），试听判定加上 only_vip_playable/试听实体/video_model_type=2 标记，每条路都记日志，匿名重试真免 cookie。
- 插件平台歌手页此前误走汽水音乐搜索，现在搜自己的插件。

### 新增

- QQ音乐/汽水音乐/插件平台/聚合搜索歌曲长按菜单与网易云搜索一致：播放、下载（到本地音乐）、下一首播放、添加到「我喜欢」、收藏到歌单…、添加到本地歌单…、查看专辑、查看歌手、有分享链接的平台可复制链接。
- 内置导入 8 个 lx 音源（洛雪独家音源、全豆要聚合音源、星澜聚合音源、星海音乐源、独家音源V5、念心音源、墨澜音乐源、长青SVIP音源），默认关闭、各自独立开关；设置音源收进「查看音源」按钮，开关和提示移到点开后的界面，酷狗/酷我音乐放最下面。本地歌单歌曲标注音源徽章；网易云音乐加退出登录按钮，与 QQ音乐/汽水音乐一致。

### 改进

- 支持页与 README 的微信/USDT (TRON) 收款码换成新的白底版（同一账号）。

## iOS 0.1.7-Beta25 - 2026-12-25

### Fixed

- Soda Music full-track routes: pure ticket-signed media/mget and search answered err_no=28001003 on device even right after a fresh Soda QR sign-in, while signed /me/info/ works — the public media endpoints reject the ticket as access-token. Those attempts now keep the public client_token and attach the ticket-guard proof alongside (hybrid signing), open_id joins the account-id candidates, search refusals log their err_no, and the log now carries is_vip/vip_stage plus media_state/commerce_info flags so a non-VIP preview-only answer can be told apart from a signing refusal.
- QQ Music / Soda Music playlist and liked lists, cross-platform favorites, and local playlist detail rows floated apart on default List insets and looked bigger than NetEase's: row insets are zeroed to NetEase's 64pt compact row pitch (48pt cover + 6pt padding), and the heart-to-duration gap matches NetEase's 8pt.

---

### 修复

- 汽水音乐整曲取链：纯票据签名 media/mget 和搜索在真机回 err_no=28001003，刚重新汽水扫码也一样，而签名 /me/info/ 是通的——公开媒体接口不认票据当 access-token。这两条路改为保留公开 client_token、旁边附上票据 guard 证明（混合签名），open_id 加入账号 id 候选，搜索被拒记录 err_no，日志新增 is_vip/vip_stage 和 media_state/commerce_info 标志，非会员只有试听和签名被拒能分清。
- QQ音乐/汽水音乐歌单与我喜欢、跨平台收藏、本地歌单详情的行被默认 List 行距撑得太开、显得比网易云大：行距清零对齐网易云 64pt 紧凑行高（48 封面 + 6 内边距），爱心到时长的间距对齐网易云的 8pt。

## iOS 0.1.7-Beta24 - 2026-12-25

### Fixed

- Soda Music played only a 1-minute preview: Beta23's search-direct accepted the preview variant's plaintext address as success. Full and preview are now kept apart everywhere — only the full variant's plaintext, or a GetPlayInfo stream whose Duration matches the track length, counts as the song; a preview is collected as a last resort while other routes keep trying. Routes per account id candidate: client_token media/mget, ticket-guard-signed media/mget (access-token=ticket plus guard signature headers, account identity carried in full), client_token search, ticket-signed search, then anonymous mget+search (the anonymous catalogue read issued the full track in the 2026-12-25 probe, while an account treated as non-VIP may be issued preview only), and finally the h5/pc web-login routes before any preview is accepted. The run log records which route issued the full track and each stream's duration.

### Improved

- QQ Music / Soda Music playlist and liked lists, cross-platform favorites, and local playlist detail now mirror NetEase's playlist page: no large title duplicating the header, 120pt header cover, 48pt row covers, callout titles, footnote artists, heart before a fixed-width duration, no platform badge and no row separators. Aggregate search and artist pages keep the platform badge where platforms mix.

---

### 修复

- 汽水音乐只能播 1 分钟试听：Beta23 搜索直取把 preview 试听片段的明文地址当成功直接播了。现在整曲和试听全程分开——只有 full 变体的明文、或 GetPlayInfo 时长与曲目时长对得上的流才算整曲；试听只收集作最后兜底，继续试其他路。每个账号 id 候选依次试：client_token media/mget、票据签名 media/mget（access-token=ticket 加 guard 签名头，账号身份带全）、client_token 搜索、票据签名搜索，最后匿名 mget+搜索（2026-12-25 实测匿名曲库读给整曲，账号被当非会员时反而可能只给试听），试听被接受前 h5/pc 网页登录路也先走完。运行日志记录哪条路拿到的整曲和每条流的时长。

### 改进

- QQ音乐/汽水音乐歌单与我喜欢、跨平台收藏、本地歌单详情统一成网易云歌单页样式：去掉与头图重复的大标题，头图封面 120，行封面 48，标题 callout，歌手 footnote，爱心在固定宽度时长前面，无平台徽章、无行分隔线。聚合搜索和歌手页平台混排，徽章保留。

## iOS 0.1.7-Beta23 - 2026-12-25

### Fixed

- Soda Music search-direct playback never actually hit: the car search response's video_model main_url is encrypted (cenc-aes-ctr), and the plaintext address lives behind the same track's url_player_info (GetPlayInfo), which Beta22 never followed. A matched search track now follows url_player_info and plays its plaintext MainPlayUrl (verified anonymously 2026-12-25). Matching also reads the artist from related_info.artist_links (artist_name is usually absent, so same-title tracks by other artists could win), prefers the playlist track's own id, and tries title then title+artist, account user_id then anonymous. Search outcomes are recorded in the run log.
- Removed the「网易云音乐第三方客户端 · 数据来自网易云音乐」line from Settings → 关于.

---

### 修复

- 汽水音乐搜索直取一直没真命中：车机搜索响应里 video_model 的 main_url 是加密的（cenc-aes-ctr），明文地址在同曲目的 url_player_info（GetPlayInfo）里，Beta22 从没跟这个链接。现在搜索命中后跟 url_player_info 播明文 MainPlayUrl（2026-12-25 匿名实测可播）。匹配改读 related_info.artist_links 里的歌手（artist_name 通常没有，此前同名不同歌手可能抢先），优先歌单曲目自己的 id，依次试歌名、歌名+歌手，账号 user_id 后匿名再试。搜索结果记入运行日志。
- 删掉设置→关于里的「网易云音乐第三方客户端 · 数据来自网易云音乐」一行。

## iOS 0.1.7-Beta22 - 2026-12-25

### Fixed

- Soda Music car user_id was 36 characters and non-numeric on device and media/mget still issued no player_info: all id-shaped fields in my_info are now collected as candidates (numeric uid/user_id first, the 36-character id kept) and each is tried against mget and car search in turn; whichever the server accepts is persisted. The car search response itself carries player_info, so a matched track's plaintext address is now used directly. Car requests also move to a cookie-free ephemeral session — URLSession.shared was silently attaching the web-login cookies the car channel was supposed to exclude. Run log records my_info key shapes (no values).
- Music sometimes went silent after switching to the background: the audio session was only activated once at launch, interruptions without shouldResume never resumed, and buffer stalls were unhandled. The session is now re-activated before every audible start, interruption-end resumes whenever playback was on, stalls re-activate and resume immediately, and a new output route re-activates while playing.

---

### 修复

- 汽水音乐车机 user_id 真机是 36 位非纯数字，media/mget 仍不下发 player_info：现在把 my_info 里所有 id 形状字段收成候选（纯数字 uid/user_id 优先，36 位 id 保留），逐个试 mget 和车机搜索，服务器认哪个就持久化哪个。车机搜索响应本身带 player_info，匹配曲目的明文地址现在直接使用。车机请求改走无 cookie 的 ephemeral 会话——此前 URLSession.shared 会悄悄附上网页登录 cookie，清 Cookie 头根本挡不住。运行日志记录 my_info 键名形状（不记值）。
- 切后台后音乐有时候没声音：音频会话此前只在启动时激活一次，打断结束没给 shouldResume 就不恢复，缓冲 stall 也没人管。现在每次出声前重激活会话，打断前在播就恢复，stall 时重激活立即续播，换输出设备时播放中也重激活。

## iOS 0.1.7-Beta21 - 2026-12-25

### Fixed

- Soda Music car playback aligned item-by-item with qishui-music-api: media/mget is a public client_token read with common_params.user_id (no ticket signing), user_id is re-read from data.my_info.id exactly and the credential is renewed (access/code/refresh + new ticket) when it has expired, the car device id is a valid 19-digit number, and if a playlist id issues no player_info the car catalogue is searched by title+artist for the car-native id.
- Soda Music roaming: car feed first when a car ticket is stored (client_token + luna_user_id, car-native track ids that resolve directly; the feed previously sent luna_open_id as user_id), PC feed with the web login as fallback, anonymous car feed last. Web login is not separated from playback.
- Soda sign-in tips spell out each mode: Soda QR is the car ticket playback relies on, web sign-in syncs playlists and its login state also takes part in playback stream resolution.
- QQ Music listening report no longer adds local statistics on top of platform sync (Pinely plays already report back); only Soda Music still adds local.

### Improved

- Douyin QR sign-in mode deleted; Soda sign-in is now Soda QR (car ticket) and web sign-in only.
- Landscape local playlist tracks use Cover Flow like Liked/platform playlists, and the Cover Flow labels move up a touch so the platform badge capsule is not swallowed by the bottom edge.

---

### 修复

- 汽水音乐车机播放对照 qishui-music-api 逐项对齐：media/mget 是 client_token 公开读 + common_params.user_id（不带票据签名），user_id 精确取 data.my_info.id 并在播放前刷新，票据过期走 access/code/refresh 续期，车机 device_id 改合法 19 位，歌单 id 拿不到播放信息时按歌名+歌手搜车机曲库换车机 id 重试。
- 汽水音乐漫游：有车机票据时车机 feed 优先（client_token + luna_user_id，车机原生曲目 id 可直接取链；此前拿 luna_open_id 当 user_id），PC feed 带网页登录态兜底，无票据时匿名车机 feed 垫底。网页登录不与播放分离。
- 汽水音乐登录提示写明两种方式：汽水扫码是播放靠的车机票据，网页登录同步歌单且登录态也会参与播放取链。
- QQ音乐听歌报告平台同步时不再加本机统计（Pinely 播放已上报回 QQ音乐）；只有汽水音乐还加本机。

### 改进

- 删掉抖音扫码登录模式；汽水音乐登录只剩汽水扫码（车机票据）和网页登录。
- 横屏本地歌单内歌曲改 Cover Flow，和我喜欢/平台歌单一致；封面流底下小字整体上移一点，平台徽章椭圆不再被底边吞掉。

## iOS 0.1.7-Beta20 - 2026-12-25

### Fixed

- Soda Music car playback still found no playable address even with the ticket and user_id present: media/mget is now tried with client_token and with ticket-guard signing, with the user_id as both string and number, and the parser decodes base64 main_url, backup_url entries and url_player_info nested inside stringified video_model. Failed attempts log a structural summary (keys and counts only) so the cause is visible in the run log.
- Douyin QR sign-in no longer offers the Fanqie channel (it scanned as 番茄作家， not Douyin/Soda Music); only Douyin and Soda Music channels remain.

### Improved

- The roaming page's pause/continue button is blue, matching Start Roaming.

---

### 修复

- 汽水音乐车机播放有票据有 user_id 还是拿不到播放地址：media/mget 现在依次用 client_token 和票据签名两种身份、user_id 字符串和数字两种写法重试，解析补上 base64 的 main_url、backup_url 备用地址，以及藏在字符串化 video_model 里的 url_player_info。失败时日志会写清回包结构（只有键名和计数），下次能直接看出卡在哪。
- 抖音扫码删掉番茄通道（扫出来是番茄作家，不是抖音/汽水音乐），只剩抖音和汽水音乐通道。

### 改进

- 漫游页的暂停/继续按钮改蓝色，和「开始漫游」一致。

## iOS 0.1.7-Beta19 - 2026-12-25

### Fixed

- Soda Music tracks could not play at all for web-login accounts: the car playback channel never completed the ticket-guard authorization (P-256 key + CSR exchanged for ticket/cert, then /me/info/ for the account user_id), so media/mget issued no player_info, and the parser could not see into the stringified video_model either. Car QR sign-in now stores the full credential per account, playback sends common_params.user_id with no cookie attached, video_model is parsed with truthy encryption checks, url_player_info is followed cookie-free, and h5 paths retry anonymously when a stale web cookie poisons the response. Web-login-only accounts are told to re-scan once for the ticket.
- Tapping a QQ Music account in the switcher still showed the NetEase account on top: the stored selection is a full account id but resolution compared it against the bare platform id and fell back to the first account. It now matches the exact slot first (legacy bare platform values still resolve), and the choice persists across launches.

### Improved

- Landscape Cover Flow caption order is now title / artist / source badge (artist above the playback-source badge).
- The account switcher rows no longer show a trailing checkmark.

---

### 修复

- 网页登录的汽水音乐账号一首歌都放不了：车机播放通道从没走完票据授权（P-256 密钥+CSR 换 ticket/证书，再 /me/info/ 拿账号 user_id），media/mget 不下发播放信息，解析也看不进字符串化的 video_model。汽水扫码现在按账号保存完整票据，播放带 common_params.user_id 且不带 cookie，video_model 按真值加密判定解析，url_player_info 免 cookie 跟进，h5 路径在网页 cookie 污染响应时匿名重试。仅网页登录的账号会提示重新扫码一次拿票据。
- 账号切换里点了 QQ音乐账号顶部还是显示网易云账号：存的是完整账号 id，解析却拿它和裸平台 id 比、永远对不上回退第一个。现在先精确匹配被点选的槽位（旧裸平台值仍可解析），选择重启保留。

### 改进

- 横屏 Cover Flow 标题顺序改为歌名 / 歌手 / 播放源徽章（歌手在播放源上面）。
- 账号切换列表每行后面的勾删掉了。

## iOS 0.1.7-Beta18 - 2026-12-25

### Added

- Multiple accounts per platform can stay signed in at once （网易云音乐/QQ音乐/汽水音乐）: signing in another account adds it instead of kicking the previous one out, the account switcher lists every account, tapping one makes it that platform's active login, and deleting one leaves the others untouched.
- Soda Music avatar can be customised (long-press the Soda Music account row in the switcher → 更换汽水头像； name stays as the platform reports); the server avatar envelope (url_avatar) is now parsed too instead of the default note.
- The player menu gains a 播放页模式 submenu (all four modes, current checked), sharing the same setting as Settings → Appearance; switching takes effect immediately.
- QQ Music and Soda Music playlists (including Liked Songs) gain 在歌单内查找 like NetEase: the top-right button becomes the same three-dot menu, with search-in-playlist first and 导入到本地歌单 moved inside it.

### Fixed

- Feedback Bug and Alipay red-packet submissions never reached the author's mailbox: requests now carry a Referer, disable the captcha and use the ajax endpoint, and only a JSON success response counts as submitted — failures show the server message instead of pretending success. The first real submission still needs the author's one-time activation click.
- Douyin QR sign-in scanned but never reacted: the Douyin channel's status polling is risk-blocked (4031), so the Fanqie channel (whose polling answers normally) is tried first and a blocked channel auto-switches with a new code; risk/failure states are now prominent red text and polling errors are logged and shown instead of silently retrying.
- Some tracks in 抖音收藏的音乐 could not play: those are Douyin-side originals/clips not in the Soda Music catalogue. media_type is now preserved and used when fetching the stream, and on failure Soda Music searches a same-name version in its own catalogue first, with a clear no-corresponding-version message when there is none.
- Tracks from a platform playlist kept jumping to another platform's source (Soda Music playlists playing via QQ Music): the original platform is now always tried first and exhausted (retry, same-name fallback inside that platform) before any other source is considered; only when the original platform truly has no playable version does it fall back, with a toast naming the source used.

- QQ Music membership badge never showed: the profile path returned before any membership query and the parser guessed field names. It now queries VipLogin vip_login_base and maps svip/HugeVip/vip + level to SVIP/豪华绿钻/绿钻， logging the flag values.
- QQ Music listening duration never counted: the old imusic_tj payload was an invented web shape and HTTP 200 was taken as success. It now sends the Android listening pipeline (stat6, cmd=1, timekey, session uid/sid, vkey) and only a code==0 body counts; count and duration stages no longer block each other.
- Soda Music tracks could still jump to QQ Music on any failure: cross-platform fallback is now gated on the original platform confirming no corresponding version, platform tracks no longer enter the unblock chain (QQ first), a manual source pin is cleared on a new queue, and fallback keeps the original track identity.

### Improved

- Landscape Cover Flow no longer shows the mini player bar at the bottom (it covered the covers); portrait and other pages keep it. Liked Songs and Library in landscape now drop the whole bottom row too, and the 网易云音乐/QQ音乐/汽水音乐 switcher moves to the top navigation bar in landscape so it stays tappable above the covers.
- The mini-player idle auto-collapse setting and behaviour are removed; the bar stays in its full form.
- Removed the stray checkmark beside 网易云音乐 in Playback Source Order and the duplicated chevrons on the Feedback Bug / Support rows in Settings.
- Existing-playlist rows in Add Songs now show each playlist's real cover instead of a generic icon (icon only when a playlist has no cover); the doubled bottom separator line in My Playlists and platform playlist lists is removed.
- Listening Report no longer mixes Chinese into other languages: period names, platform names, durations and share-card labels now follow the in-app language instead of the system language.

---

### 新增

- 三个平台都可同时登录多个账号（网易云音乐/QQ音乐/汽水音乐）：再登录一个账号是新增、不会把原来的挤下去；账号切换列表显示全部账号，点哪个哪个成为该平台当前登录，删一个不影响其他账号。
- 汽水音乐头像可自定义（账号切换列表长按汽水音乐行→更换汽水头像；名字不自定义），服务器头像信封 url_avatar 也能解析，不再默认音符。
- 播放页菜单新增「播放页模式」子菜单（四种模式全列、当前打勾），与设置→外观共用同一设置，切换即时生效。
- QQ音乐和汽水音乐歌单（包括我喜欢的音乐）也加上「在歌单内查找」：右上角改为网易云同款三个点菜单，第一项在歌单内查找，原来的「导入到本地歌单」放进菜单里。

### 修复

- 反馈 Bug 与支付宝红包口令提交后邮箱收不到：请求补 Referer、关验证码、改走 ajax 端点，且只有响应 JSON 成功才算提交成功，失败显示服务端原因，不再假成功。首次真提交仍需作者在邮箱点一次激活。
- 抖音扫码扫了没反应：抖音通道状态轮询被风控（4031），改先走轮询正常的番茄通道，被拦自动换通道重新出码；风控/失败提示改醒目红字，轮询出错记日志并显示，不再静默重试。
- 抖音收藏的音乐有些无法播放：那是抖音侧原声/剪辑、汽水音乐曲库没有。现保留 media_type 并按真实类型取链，失败先在汽水音乐内搜同名版本兜底，实在没有明确提示无对应版本。
- 平台歌单的歌老跳到别的平台音源（汽水音乐歌单跳 QQ音乐）：现一律原平台优先并坚持到底（重试、原平台内同名兜底），原平台实在没有能播的版本才兜底其他源，并弹窗说明用了哪个音源。

- QQ音乐会员标识不显示：资料路径提前返回、从没查会员接口且字段是猜的。现补查 VipLogin vip_login_base，按 svip/HugeVip/vip+等级映射 SVIP/豪华绿钻/绿钻，并打日志标志值。
- QQ音乐听歌时长不计：旧 imusic_tj 是自创网页形状且 HTTP 200 就当成功。现改 Android 听歌流水（stat6、cmd=1、timekey、session uid/sid、vkey），只有包体 code==0 才算成功；次数与时长两阶段互不阻挡。
- 汽水音乐的歌失败仍可能跳 QQ音乐：跨平台兜底现只在原平台确认无对应版本时才允许，平台曲目不再进解灰链（QQ 第一），手动钉选新队列清除，兜底保持原曲身份。

### 改进

- 横屏封面流底部不再显示播放条（太挡封面）；竖屏和其他页面保留。「我喜欢」和资料库横屏同样删掉底下整排，网易云音乐/QQ音乐/汽水音乐切换条横屏挪到顶部导航栏，点击切换不被封面挡住。
- 删除播放条闲置自动收起设置与功能，播放条恢复常显全形。
- 删除播放源顺序里网易云音乐旁多余的勾，以及设置里反馈 Bug / 支持赞赏两行重复的箭头。
- 添加歌曲页「已有歌单」每行改为显示歌单真实封面，不再是通用图标（没封面才回退图标）；「我的歌单」和平台歌单列表最下面多余的第二根横线删掉。
- 听歌报告翻译补全：周期名、平台名、时长和分享卡标签改跟随应用内语言，不再英文界面里混中文。

## iOS 0.1.7-Beta17 - 2026-12-25

### Added

- The app is now called Pinely （松下听歌）: new pine-tree icon on cream, display name and About/onboarding copy updated, and the README introduction rewritten from scratch in both English and Simplified Chinese for the multi-platform client (the old NetEase-only macOS introduction, upstream download links and screenshots are gone). Internal identifiers, bundle id, on-device data paths and backup file formats are unchanged, so sign-in state, playlists and statistics carry over.
- QQ Music and Soda Music search now have the same category tabs as NetEase （综合/单曲/歌手/专辑/歌单）: 综合 shows track preview plus artist/album/playlist shelves, each tab pages its own kind, and tapping an artist opens their page. Verified live 2026-12-25 (QQ search_type 0/1/2/3; Soda search/all + artist/album/playlist). Aggregate and plugin search stay grouped. Soda album/artist pages read the artist/album tracks from search, filtered to that artist/album, since no unsigned detail endpoint answers.
- The bottom mini player now collapses to the small inline bar by itself after a configurable idle time with no tap on it (Settings → Appearance → 播放条自动收起， between 显示会员标识 and 点击封面打开专辑： 2s/3s/4s/5s/关闭， default 5s), instead of only shrinking on scroll down. Tapping the collapsed bar expands it again. Note: iOS offers no API to minimise the system tab bar itself programmatically, so in portrait the tab bar stays expanded and only the player bar shrinks.
- iPhone landscape playlist detail (NetEase/QQ Music/Soda Music, liked lists included) now shows its tracks as a Cover Flow, same wall as the playlist flow: swipe through track covers, tap a side cover to centre it, tap the centred cover to play from that track. Portrait keeps the list; local playlist detail is unchanged.
- On-device listening statistics can now be exported as a .kitestats backup file from the listening report and imported on another device; import merges by event id, so importing the same file twice does not double-count.
- Listening report: QQ Music and Soda Music with synced data now also add Kite's on-device statistics on top, labelled 平台同步 + 本机统计； NetEase shows synced data only, since Kite playback already increments its play count and duration (verified on device), so adding local would double-count. the platform detail page breaks the total into its synced and on-device parts and notes that on-device plays which already synced may be counted twice (the synced aggregate has no per-play timestamps to deduplicate against). Platforms without sync still show on-device statistics only.

- Settings cleanup: the audio-quality picker is gone from Settings (quality is still switchable from the player menu), pyncmd is now locked on like QQ Music/Soda Music with a short note explaining it supplies NetEase VIP tracks so non-VIP accounts can still play them, and the Japanese/Korean/Traditional Chinese translations are completed (80 missing strings each, now matching English). The old Settings account section (current account / sign out) was already removed in Beta15 and stays gone.

- Settings → 联系作者 gains 反馈 Bug and 支持 / 赞赏 after Email: support is a 微信/支付宝/USDT segmented page (WeChat and USDT QR codes long-press to save to Photos, USDT address copyable, Alipay takes a red-packet code + note form), and the bug form auto-detects the user's device model and system version (read-only) with contact, description and up to 6 screenshot/file attachments. Both submit through the free FormSubmit relay to the author's mailbox — no server of our own; the first submission needs the author's one-time activation click in that mailbox.

### Fixed

- QQ/Soda play counts and duration never synced to the platforms (NetEase does, via its weblog scrobble): QQ musicu writes now carry the full comm + authst identity (the stripped comm read fine but writes were silently dropped) and are verified by reading listenCnt back before counting as done, the listening-time XML now carries the real uid; Soda reporting drops the pc/action catch-all (200 with no status_code even anonymous) for the real auth-gated POST me/recently-played, checks status_code, logs every outcome, verifies via recently-played read-back, and retries from an outbox instead of swallowing failures.
- QQ Music created playlists (Kite, 凛江劍起雪, …) still missing from Library's created section on Beta16: the homepage creator fields are encrypted uins, and extracting their digits to compare with the account uin demoted every mydiss row to collected. mydiss rows are now created unconditionally (the homepage is queried with the account's own userid), GetPlaylistByUin tries its documented request-shape variants, and the run log records payload keys/counts and each playlist's classification basis.
- Soda Music sign-in switcher moved under the title as a segmented picker （抖音扫码/汽水扫码/网页登录）, matching NetEase 扫码登录/手机验证码； the bottom「改用…」buttons are gone.
- The「我的」tab no longer lists created playlists (the section and its new-playlist button are gone); Library keeps its aggregated created-playlists section unchanged.
- Soda Music Douyin QR sign-in failed to fetch a QR code: aid 386088 now answers error_code 4031 (version gate) on every host, so passport QR generation tries Douyin web (aid 6383) and Fanqie same-origin passport (aid 2503) first, with the passport_jssdk parameters those endpoints require; a 4031 poll answer now surfaces a risk-control hint instead of waiting forever.
- QQ/WeChat QR channel switch used the iOS 17 zero-parameter onChange form against the iOS 16 target; it now takes the value parameter, so the workflow no longer needs the deployment-target override.
- Local playlist detail showed two horizontal lines under the last track; the bottom one (the player-clearance spacer row's list separator) is now hidden, the track row separator stays.
- iPhone landscape Cover Flow (the「我的」playlist wall and playlist tracks) no longer shows the bottom tab row at all — 推荐/精选/漫游/我的 and search are gone there, only the mini player stays pinned to the very bottom; rotating back to portrait restores the tab bar.

---

### 新增

- 软件改名 Pinely（松下听歌）：新图标为米白底黑色松树，显示名与关于/新手引导文案更新，README 简介中英双版推倒重写、按多平台客户端重新介绍（旧的网易云单平台 Mac 简介、上游下载链接和截图全部删除）。内部标识、Bundle ID、本机数据路径与备份文件格式不变，登录态、歌单和统计不受影响。
- QQ音乐和汽水音乐搜索现在和网易云一样有综合/单曲/歌手/专辑/歌单分类：综合是单曲预览加歌手/专辑/歌单货架，各分类页单独翻页，点歌手进歌手页。2026-12-25 实测接口（QQ search_type 0/1/2/3；汽水 search/all 与 artist/album/playlist）。聚合和插件搜索保持分组。汽水专辑/歌手页因无免签名详情接口，用搜索里该歌手/专辑的歌曲过滤显示。
- 底部播放条不点它、闲置一段时间后自动收起成小条，不再只靠下滑才变小；时间在设置→外观→播放条自动收起（显示会员标识和点击封面打开专辑中间）可选 2秒/3秒/4秒/5秒/关闭，默认 5秒。点收起的小条可展开。注：iOS 没给程序触发系统底栏收起的接口，所以竖屏底栏本身不收，只收播放条。
- iPhone 横屏点开歌单（网易云/QQ音乐/汽水音乐，含我喜欢）时，里面的歌曲也显示成 Cover Flow，同歌单墙样式：滑动翻歌曲封面，点旁边封面居中，点中间封面从那首开始播放。竖屏保持列表；本地歌单详情不变。
- 本机听歌统计可在听歌报告页导出成 .kitestats 备份文件，换设备后导入合并；按记录 id 去重，重复导入同一文件不会重复计算。
- 听歌报告：QQ音乐和汽水音乐有平台同步时再加上 Kite 本机统计，标签为「平台同步 + 本机统计」；网易云音乐只显示平台同步，因为 Kite 播放已实测会同步增加其播放次数和时长，再加本机统计会重复计算。点进平台详情能看到平台同步与本机统计各自的时长和次数，并注明本机播放若已同步到平台可能重复计算（平台同步是聚合数、没有逐次时间，无法去重）。同步不到的平台仍只显示本机统计。

- 设置清理：设置里的音质选择删除（播放页菜单里仍可切换音质）；pyncmd 同 QQ音乐/汽水音乐锁定开启、不能关，并加了简单解释（它是补网易云会员歌曲的，没开通会员靠它才能听会员歌）；日文/韩文/繁体中文翻译补全（各缺 80 条，现与英文对齐）。设置里旧的账号栏（当前账号/退出登录）Beta15 已删除，保持没有。

- 设置→联系作者在 Email 后新增反馈 Bug 和支持 / 赞赏：赞赏页是微信/支付宝/USDT 三段切换（微信与 USDT 收款码长按保存到相册、USDT 地址可复制、支付宝是红包口令+备注填表），反馈表单自动识别使用者设备型号与系统版本（不可改），含联系方式、详细描述和最多 6 个截图/文件附件。两者都走免费 FormSubmit 后端转发到作者邮箱、无自有服务器；首次提交需作者在该邮箱点一次激活确认。

### 修复

- QQ音乐/汽水音乐播放次数和时长一直同步不到平台（网易云靠 weblog 打卡能同步）：QQ musicu 写请求改带完整 comm + authst 身份（剥过的 comm 能读不能写、写了被静默丢弃），写完回读 listenCnt 验证生效才算完成，时长 XML 带上真实 uid；汽水上报删掉 pc/action 假接口（匿名也回 200 无 status_code），改走真接口 POST me/recently-played，查 status_code、每次记日志、回读最近播放验证、失败进队列重试，不再吞错。
- QQ音乐创建的歌单（Kite、凛江劍起雪等）Beta16 仍没进资料库创建区：主页 creator 字段是加密 uin，抽出其中数字和本人 uin 比对，把 mydiss 全部降成了收藏。现在 mydiss 无条件算创建（主页本就按本人 userid 查询），GetPlaylistByUin 依次试其文档形状变体，运行日志记回包字段/条数和每个歌单的分类依据。
- 汽水音乐登录切换移到标题下分段式（抖音扫码/汽水扫码/网页登录），同网易云扫码/手机验证码样式；底部「改用…」按钮删除。
- 「我的」页不再显示创建的歌单区（整区和新建歌单按钮删除）；资料库的创建歌单聚合区保留不变。
- 汽水音乐抖音扫码二维码获取失败：aid 386088 在所有 host 都回 error_code 4031（版本门），passport 二维码改先试抖音网页版（aid 6383）和番茄同源 passport（aid 2503），并带上接口要求的 passport_jssdk 参数；轮询回 4031 时显示风控提示，不再干等。
- QQ/微信扫码切换用了 iOS 17 零参 onChange，项目目标是 iOS 16；改成带参数写法，workflow 不用再硬抬部署目标。
- 本地歌单详情最后一首歌下面有两条横线；删掉最下面那条（底部留白行的列表分隔线），歌曲行下面那条保留。
- iPhone 横屏 Cover Flow（「我的」歌单墙和歌单内歌曲）不再显示底下那排推荐/精选/漫游/我的和搜索，只留正在播放的播放条在最下面；转回竖屏底栏恢复。

## iOS 0.1.7-Beta16 - 2026-12-24

### Added

- QQ Music sign-in now offers WeChat QR alongside QQ QR (segmented switch on the login page, hints follow the channel); the WeChat code trades via music.login.LoginServer/Login (tmeLoginType=1) into the same Keychain credential.

### Fixed

- QQ Music Hi-Res tracks fell back to Kugou/Kuwo: playback now downgrades quality step by step (Hi-Res, lossless, exhigh, higher, standard) before any source switch; Kugou/Kuwo sources are kept as last resort.
- QQ Music created playlists now all show in Library (mydiss.list is the created list; Beta15 creator-uin split never matched).
- Soda Music login now uses the passport QR flow that yields a real sessionid, so liked/created playlists can sync.
- QQ play count/duration reporting no longer fails silently when a playlist track lacks its numeric song id; it resolves the id and logs every outcome.
- Landscape Cover Flow now includes QQ Music and Soda Music playlists and liked lists with platform badges.
- Soda Music playback now tries the unsigned h5 shapes first (h5/track_v2, h5/seo_track player-info) before the signature-gated pc/track_v2; playlist detail follows next_cursor pagination so big playlists import in full, and user-playlist sync uses the real me/playlist + me/collection/mixed endpoints (404 candidates pruned).

---

### 新增

- QQ音乐登录加微信扫码（登录页 QQ扫码/微信扫码切换开关，提示文案随通道改）；微信 code 走 music.login.LoginServer/Login（tmeLoginType=1）换同一份钥匙串凭证。

### 修复

- QQ音乐 Hi-Res 放不了跳酷狗/酷我：先逐档降音质（Hi-Res、无损、极高、较高、标准），全部失败才切音源；酷狗酷我保留兜底。
- QQ音乐创建的歌单全部进资料库（mydiss.list 本身就是自建列表）。
- 汽水音乐登录改 passport 扫码流直接出 sessionid，我喜欢/歌单可同步。
- QQ次数时长上报不再因缺数字 songID 静默失败，自动补全并记日志。
- 横屏 Cover Flow 加入 QQ音乐、汽水音乐歌单和收藏，带平台标签。
- 汽水播放先走免签名 h5 通道（h5/track_v2、h5/seo_track 的 player-info），再试要签名的 pc/track_v2；歌单详情跟 next_cursor 翻页，大歌单导入不再截断；歌单同步改用真实接口 me/playlist + me/collection/mixed，删掉 404 的候选。

## iOS 0.1.7-Beta15 - 2026-12-24

### Fixed

- QQ Music VIP tracks still fell back to Kuwo despite membership: the vkey request now uses a persistent random guid (QQ binds the issued vkey to it; a shared constant is risk-flagged), the web-player comm shape (cv 0, authst in both param and comm), and an extra C400 m4a filename rung; when purl comes back empty the run log now records the module code and per-song result (e.g. 104003) plus which credentials were present, so the next failure says why.
- Playlists created in QQ Music (Kite, 凛江剑起雪, …) were labelled collected and never reached Library: profile-homepage puts user-created playlists in mydiss.list next to collected ones, so they are now split by creator uin == own uin and all created playlists show in Library's 创建区.
- Soda Music scan login stored only the car access_code, which account endpoints reject (1000016): login now trades it for a real Luna session (sessionid) immediately, playlist sync retries the trade for existing logins, and each candidate's HTTP/status_code and harvested cookie names are logged.
- QQ Music listening time now reports through the imusic_tj statistics gateway (gzip XML with authst and played seconds, result logged) alongside the recent-play count write, so time played in Kite can move the account total.
- Settings no longer shows the 账号 section （当前账号 / 退出登录）.

---
### 修复

- QQ音乐 VIP 歌有会员仍走酷我：取链改用持久随机 guid（QQ 把 vkey 绑 guid，写死常量会被风控）、网页播放器 comm 形状（cv 0，authst 同时进 param 与 comm），并加 C400 m4a 文件名档；purl 为空时运行日志记录 module code 与每首 result（如 104003）及凭证是否齐全，下次失败能直接定位。
- 在 QQ音乐创建的歌单（Kite、凛江剑起雪等）此前被标成收藏、进不了资料库：个人主页接口把自建歌单放在 mydiss.list 与收藏混排，现按创建者 uin 等于本人拆分，全部创建歌单进资料库创建区。
- 汽水音乐扫码登录只存了车机 access_code，账号接口不认（1000016）：登录后立即换正式 Luna 会话（sessionid），歌单同步时对旧登录态重试换取，每条候选的 HTTP/status_code 与拿到的 cookie 名都记日志。
- QQ音乐听歌时长现在走 imusic_tj 统计通道上报（gzip XML，带 authst 与实际播放秒数，结果记运行日志），与最近播放次数写入一起发，在 Kite 里听的时长能同步到账号。
- 设置里删掉账号一栏（当前账号 / 退出登录）。

## iOS 0.1.7-Beta14 - 2026-12-24

### Added

- Listening report syncs QQ Music play counts for real: week/month/year from the official ListenReport rank, all-time from the recent-play window listenCnt; duration stays labelled as plays × track length estimate. NetEase (week/all only) and Soda (recent list carries no counts) keep local statistics for periods they cannot answer — nothing is faked.
- Every platform playlist detail page (QQ Music, Soda Music, plugins — liked pages included) now uses the NetEase playlist layout: cover header, title and track count, play-all capsule, download and collect buttons, NetEase-style song rows; local playlist detail keeps its own layout.
- Library「创建的歌单」now aggregates local playlists plus created playlists from NetEase, QQ Music and Soda Music, each row badged with its source and opening its detail page; collected playlists stay out of the section, and a platform that cannot sync simply shows no rows.
- Recent plays merge NetEase, QQ Music (PlayRecentlyRead / weekly ListenReport rank) and Soda Music (me/recently-played) with platform labels and counts where the platform gives them — Soda rows without counts show none; play-all keeps each track on its own platform.
- Add-songs「已有歌单」now lists local, NetEase, QQ Music and Soda Music playlists with source badges — tap one to pick songs from it; the playlist being added to is never shown as a source.
- Inside an add-songs liked/playlist source (NetEase, QQ Music or Soda Music), a search-in-playlist field filters that playlist's songs by title or artist; tapping a row plays it on its own platform, and the plus still adds it to the target playlist.

### Fixed

- Lyrics no longer overlap/flicker when switching tracks: each lyrics column is keyed by track so the old scroll layout is discarded, track-change state resets without animation, and mini-lyrics line identity includes the track.
- QQ Music VIP tracks could not play despite membership: the vkey request sent comm uin 0 and no authst, so QQ treated it as anonymous; it now sends the real uin/g_tk and the musickey credential, and the QQ-first audio-source order keeps Kugou/Kuwo from pre-empting it.

- QQ Music play reporting wrote to a musicu module/method that does not exist on the wire, so counts never moved; it now writes ReportPlayRecentlyInfo with listenCnt read back and incremented. QQ listening duration is a separate statistics gateway bound to the stream vkey and is not yet reported.
- Soda Music playlist/liked sync tries the published account paths (non-pc me/playlist candidates, pc/me/collection/playlist, then pc/me → pc/user/playlist), logs each answer status_code and cookie names for diagnosis, and the web JS channel re-injects the current session instead of a stale cached one. Soda recent plays read the real non-pc me/recently-played table.
- Settings audio-source switches for QQ Music and Soda Music no longer show a lock icon; they stay fixed on and cannot be tapped off.

### Improved

- Audio sources are ordered QQ Music, Soda Music, pyncmd, then Kugou/Kuwo — both the Settings switch list and the stream-URL fallback priority follow this fixed order.
- Local playlist detail's play-all and add-songs buttons shrink to NetEase playlist capsule size (13pt label, capsule background) instead of the large system bordered buttons.

---

### 新增

- 听歌报告同步 QQ音乐真实播放次数：本周/本月/今年走官方听歌报告排行，全部走最近播放窗口的 listenCnt；时长仍标注为次数 × 歌曲长度估算。网易云（只有本周/全部）与汽水音乐（最近播放不带次数）答不了的周期继续显示本机统计，不冒充平台数据。
- 所有平台歌单详情页（QQ音乐、汽水音乐、插件，含我喜欢页）改成网易云同款：头图、标题与首数、播放全部胶囊、下载与收藏按钮、网易云式歌曲行；本地歌单详情保持原样。
- 资料库「创建的歌单」聚合本地歌单与网易云、QQ音乐、汽水音乐创建的歌单，每行带来源标签、点进详情；收藏歌单不混入创建区，同步不到的平台不显示、不造假。
- 最近播放合并网易云、QQ音乐（PlayRecentlyRead／本周听歌报告排行）与汽水音乐（me/recently-played），带平台标签与平台给出的次数，汽水无次数不编；播放全部保源。
- 添加歌曲「已有歌单」加入本地、网易云、QQ音乐、汽水音乐歌单并带来源标签，点进选歌添加；当前正在添加到的目标歌单本身不显示。
- 添加歌曲点进网易云、QQ音乐或汽水音乐的我喜欢/某个歌单后，可在歌单内按歌名或歌手搜索过滤；点歌曲行保源播放，右侧加号仍是添加到目标歌单。

### 修复

- 切歌时歌词不再重叠闪烁：歌词列按歌曲换身份丢弃旧滚动布局，切歌状态无动画清零，迷你歌词行身份带歌曲。
- QQ音乐有会员却放不了 VIP 歌：取链请求 comm 里 uin 写死 0 且没带 authst，QQ 按匿名处理；现带真实 uin/g_tk 与 musickey 凭证，音源 QQ 优先不被酷狗/酷我抢。

- QQ音乐播放上报此前写的是线上不存在的 musicu module/method，次数一直不涨；现改走 ReportPlayRecentlyInfo，先回读 listenCnt 再 +1 写入。QQ听歌时长是另一条绑播放 vkey 的统计通道，尚未上报。
- 汽水音乐歌单/我喜欢同步改试公开资料的账号路径（非 pc 的 me/playlist 候选、pc/me/collection/playlist，再 pc/me → pc/user/playlist），日志记录每条回包 status_code 与 cookie 名便于定位；网页 JS 通道每次重新注入当前登录态，不再用缓存的旧会话。汽水最近播放改读非 pc 的 me/recently-played 真表。
- 设置音源里 QQ音乐、汽水音乐开关去掉锁图标，仍固定开启、点不动。

### 改进

- 音源顺序改为 QQ音乐、汽水音乐、pyncmd、酷狗/酷我音乐：设置开关排列与取链兜底优先级都按这个固定顺序。
- 本地歌单详情的「播放全部」和「添加歌曲」按钮做小，改成和网易云歌单胶囊差不多大（13 号字、胶囊底），不再用系统大号按钮。

## iOS 0.1.7-Beta13 - 2026-12-24

### Added

- Soda Music sign-in is now a native QR code in Kite (scan with the Soda Music app on a second device, status polled in-app), with web sign-in kept as a fallback; the old qishui.com page is a download landing page and can no longer sign in.
- Settings → Audio Sources gains QQ Music and Soda Music switches, locked on: when a stream URL cannot be resolved, both are tried as fallbacks in playback source order.
- Aggregate search includes NetEase Cloud Music again, grouped in playback source order, with native playback and playlist navigation.

### Fixed

- QQ Music QR sign-in exchange used the wrong musicu module/method pairing, so it never received the qm_keyst session and playlists/liked songs answered code 1000; it now trades the QQ Connect code through QQConnectLogin.LoginServer/QQLogin and stores the full credential set.
- QQ Music search returns full results again (cover, duration, album, playlists) through the web player's encrypted ag-1 channel — the plaintext channel risk-filters search empty with or without a cookie — and search results play: missing media_mid and friends are batch-filled from track detail before resolving.
- Soda Music playback tries the Luna open-platform (car) channel for a plain stream URL before the signature-gated track_v2, and failures now say why (signing required or sign-in expired) instead of a generic unavailable.

---

### 新增

- 汽水音乐登录改成 Kite 内原生二维码（用另一台设备的汽水音乐 App 扫码，状态在 App 内轮询），网页端登录保留为备选；原来的 qishui.com 已是下载落地页，登不了。
- 设置音源新增 QQ音乐、汽水音乐两个开关，锁定打开：播放取链失败时按播放源顺序用这两家找替代链接兜底。
- 聚合搜索重新包含网易云音乐，按播放源顺序分组，播放与歌单跳转走原生路径。

### 修复

- QQ音乐扫码换证的 musicu module/method 配对写错，一直拿不到 qm_keyst 登录态，歌单/我喜欢因此报 code 1000；现改走 QQConnectLogin.LoginServer/QQLogin 换证并保存完整凭证。
- QQ音乐搜索恢复完整结果（封面、时长、专辑、歌单）：明文通道对搜索做风控过滤（带不带 cookie 都空），改走网页播放器的 ag-1 加密通道；搜索结果点播放也修好，缺失的 media_mid 等字段播放前批量查详情补全。
- 汽水音乐播放先走 Luna 开放平台（车机）通道拿明文播放地址，再试需要签名的 track_v2；失败时明确说明原因（需要签名或登录态失效），不再只报无法播放。

## iOS 0.1.7-Beta12 - 2026-12-24

### Fixed

- QQ Music search works again: the legacy search endpoints now answer HTTP 500 / code -3003 unsigned, so search moved to musicu's desktop search module with the signed-in cookie attached, falling back to the smartbox suggestions when the result list is filtered empty. QQ QR sign-in exchange is hardened (relative authorize redirects, a GET authorize retry, both req/req_1 QQConnectLogin envelopes) so it can reach the full qm_keyst session the playlist/profile endpoints accept instead of the p_skey-only fallback; the run log records cookie names and API/HTTP codes (never values) so a failure says exactly where it broke.
- Soda Music sign-in opens the official Luna web client (www.qishui.com) for the Soda desktop QR instead of sso.douyin.com, whose session died quickly; the saved qishui.com session is refreshed against the web client and merged back before playlist sync retries pc/me → pc/user/playlist.
- Search source switching no longer shows the previous source's content under the newly selected tab, stutters, or flashes a cancellation error: results are cached per query and source set, sources load concurrently with a per-source timeout so one hung platform cannot stall the others, and superseded loads are dropped silently.
- Soda Music search covers load again: Luna image envelopes carry a bare CDN prefix plus uri/template, and the full cover URL is now assembled from them (verified live) instead of using the prefix alone.

---

### 修复

- QQ音乐搜索恢复：旧搜索接口无签名时已返回 HTTP 500 / code -3003，搜索改走 musicu 桌面搜索模块并带已登录 cookie，结果被过滤为空时用智能提示兜底。QQ扫码换证加固（authorize 相对重定向、GET 重试、QQConnectLogin 的 req/req_1 两种信封都试），尽量拿到歌单/资料接口认的完整 qm_keyst 登录态，而不是只有 p_skey 的回退态；运行日志只记 cookie 名与接口/HTTP code（不记值），失败能定位到具体一步。
- 汽水音乐登录改打开官方 Luna 网页客户端（www.qishui.com）出汽水桌面端二维码，不再用活不久的 sso.douyin.com 登录态；歌单同步前会先向网页客户端刷新已存登录态并合并回钥匙串，再重试 pc/me → pc/user/playlist。
- 搜索来源切换不再出现选中与内容错位、卡顿或「已取消」报错：结果按关键词与来源组合缓存，各来源并发加载并带单来源超时，一个平台卡住不拖其他来源，被取代的加载静默丢弃。
- 汽水音乐搜索封面恢复：Luna 图片字段是 CDN 前缀加 uri/模板，现按实测形状拼出完整封面地址，不再只用前缀。

## iOS 0.1.7-Beta11 - 2026-12-24

### Added

- Liked Songs gains a platform switcher on iPhone/iPad (NetEase Cloud Music / QQ Music / Soda Music): each tab shows that platform's liked playlist — QQ's「我喜欢」from the signed-in profile playlists, Soda's from the synced user playlists — with a sign-in prompt when that platform is signed out and an explicit not-found state instead of guessing another playlist. The default tab follows the first entry of Settings → Playback Source Order (plugin first falls through to the first of the three music platforms).
- Local playlists gain an Add Songs page beside Play All (whose label is now centered): search NetEase Cloud Music / QQ Music / Soda Music, or pick from Liked Songs and existing playlists, adding with the plus button while tracks already in the playlist show as added.
- Soda playlist share-link import: paste a Soda Music playlist share link in My Playlists (Soda section) to import it into a local playlist without signing in. Soda playback resolution and playlist sync also retry through a hidden web-view JS channel (same-origin on api.qishui.com with the saved login cookies) when the native request answers empty; the official Soda page loads no signing component and the API grants no CORS to it, so if the empty body is pure signature gating this channel degrades to the native request and an explicit error instead of fake data.

### Fixed

- QQ Music QR sign-in no longer stalls at check_sig after a successful scan: the check_sig request now stops at its 302 and reads uin/p_skey off that first response instead of following into the landing page that can overwrite them, Set-Cookie headers are parsed manually (URLSession comma-joins them and the system parser drops expiring cookies such as p_skey), ptlogin requests carry the xlogin referer, and uin falls back to p_uin/pt2gguin or the check_sig URL. Failures now name the exact stage (check_sig: no p_skey / no uin / HTTP status / network).
- Soda Music search works again and returns playlists too: search/track answers with an empty body without request signing, so search now uses the unsigned search/all and search/playlist endpoints (verified live), and playlist results are parsed from the result groups. Soda playlist sync uses the real pc/me + pc/user/playlist endpoints instead of guessed paths that all 404. Soda sign-in now opens the official passport page with Luna's aid and api.qishui.com as service — the Soda desktop login QR, scanned with the Soda Music app on a second device (not Douyin) — and qishui.com cookies are kept with the saved session.

### Improved

- Pull-to-refresh in song comments no longer reports a CancellationError load failure or wipes the comments already on screen: a cancelled refresh is ignored silently and existing comments stay until the new page lands.
- The QQ QR sign-in Retry label is monochrome black/white following the color scheme instead of blue.
- Deleting a local playlist always asks for final confirmation first: swipe-to-delete now opens a confirmation naming the playlist (full swipe no longer triggers it), multi-select delete keeps its count confirmation, and every delete button — swipe action, multi-select bar and the confirmation's delete action — is red instead of the monochrome accent. Synced platform playlists remain undeletable in Kite.

---

### 新增

- 「我喜欢的音乐」在 iPhone/iPad 上新增平台切换（网易云音乐 / QQ音乐 / 汽水音乐）：每个标签显示对应平台我喜欢的音乐——QQ 取登录账号歌单里的「我喜欢」，汽水取同步歌单里的我喜欢歌单；未登录对应平台时提示去登录，找不到时明确提示、不拿别的歌单冒充。默认打开的平台与设置里播放源顺序的第一位一致（插件排第一时取顺序中第一个三平台之一）。
- 本地歌单在「播放全部」旁新增「添加歌曲」（播放全部文字居中）：可搜索网易云音乐 / QQ音乐 / 汽水音乐添加，也可从我喜欢的音乐和已有歌单里选择添加，点加号添加、已在歌单的显示已添加。
- 汽水歌单分享链接导入：在「我的歌单」汽水区粘贴汽水音乐歌单分享链接，不用登录即可导入到本地歌单。汽水播放取链与歌单同步在原生请求返回空响应时，还会通过隐藏网页 JS 通道重试（api.qishui.com 同源页面+已存登录 cookie）；官方汽水页不加载签名组件、接口也不给它 CORS 放行，若空响应纯属签名拦截，该通道会降级回原生请求并明确报错，不造假数据。

### 修复

- QQ音乐扫码成功后不再卡在 check_sig：check_sig 请求停在它的 302 上、直接从第一跳响应读取 uin/p_skey，不再跟进可能覆盖这些 cookie 的落地页；Set-Cookie 改为手动解析（URLSession 会把多个 Set-Cookie 逗号拼接，系统解析器会丢掉带过期时间的 p_skey 等 cookie）；ptlogin 请求改带 xlogin 来源页；uin 可从 p_uin/pt2gguin 或 check_sig 链接兜底。失败会标明具体阶段（check_sig 无 p_skey / 无 uin / HTTP 状态 / 网络）。
- 汽水音乐搜索恢复并能搜到歌单：search/track 无签名时返回空响应，搜索改走无需签名的 search/all 与 search/playlist 接口（已实测），歌单结果从结果分组中解析。汽水歌单同步改用真实的 pc/me + pc/user/playlist 接口，不再猜测全部 404 的路径。汽水登录改打开带 Luna aid 与 api.qishui.com 回调的官方 passport 页——即汽水桌面端登录二维码，用另一台设备的汽水音乐 App 扫码（不是抖音扫）；保存登录态时一并保留 qishui.com 的 cookie。

### 改进

- 评论区下拉刷新不再报 CancellationError 加载失败、也不再清空已显示的评论：被取消的刷新静默忽略，新一页到达前保留原有评论。
- QQ扫码登录页「重试」文字改为黑白随深浅模式变换，不再是蓝色。
- 删除本地歌单前一律先弹最终确认：左滑删除改为弹出带歌单名的确认（长滑不再直接触发），多选删除保留带数量的确认；左滑删除按钮、多选删除按钮和确认弹窗的删除动作都改为红色，不再跟随黑白强调色。平台同步歌单仍不可在 Kite 里删除。

## iOS 0.1.7-Beta10 - 2026-12-24

### Fixed

- QQ Music QR sign-in shows the QR code again: Beta9's hand-made cookie jar never surfaced the ptqrshow qrsig, so the fetch failed before the code appeared. The login session is back on the ephemeral configuration's own jar, qrsig is read straight from the ptqrshow Set-Cookie header, and every redirect hop's cookies (check_sig's uin/p_skey) are harvested manually for the exchange chain. QR fetch failures now say which stage broke (network / HTTP status / missing qrsig / non-image response). The Soda sign-in web view pairs its desktop user agent with desktop content mode and no longer cancels subframe or redirect navigations, so the Douyin web page renders instead of a blank page; load failures are shown instead of silence. Soda sign-in now opens Douyin's main-site passport login page (sso.douyin.com) instead of the www front page, which client-side redirects to the Jingxuan feed whose login demanded an unscannable QR second verification after SMS sign-in. The sign-in page now simply asks the user to prepare two devices and scan the QR code with Douyin on the other device (the login QR cannot be recognised from a screenshot), then tap Save Login State; there is no native password/SMS switch.

- Track changes stop the previous song immediately: switching songs used to leave the old item in the player while the new song's source was still resolving (playback-source matching can take seconds), so the previous song kept playing under the new song's UI, and its end-of-item event could even skip past the song just picked. The outgoing item is now paused, removed and released the moment a switch starts — including roaming next/trash and source/mode switches, whose batch fetch could also leave the old song playing — and concurrent roaming advances settle on the last tap instead of whichever fetch finishes last.

### Added

- Two-source roaming: the Roaming page gains a source switch at the far right of the title bar (NetEase Cloud Music ⇄ Soda Music, roaming's only two sources) and a mode switch beside it. Each platform keeps its own native modes — NetEase 默认模式 / 熟悉模式 / 探索模式 (sent as the `mode` parameter of the personal-FM request) and Soda 默认模式 / 熟悉模式 / 新鲜模式 (sent as the `mode` parameter of the Luna feed request) — remembered separately per platform, so switching source shows that source's mode. Switching source or mode while roaming drops the upcoming batch and the next song comes from the new source/mode; Soda roaming tracks keep their Soda playback link, and the trash button simply skips on Soda (no trash endpoint). When Soda's feed returns nothing usable, roaming says so plainly instead of inventing songs.

### Improved

- Specified blue exceptions on iPhone/iPad: the version-update sheet (download icon, primary button, download link), the bottom tab bar's selected item, the My tab's Downloaded and Library row icons, the account switcher's Add Account row, the Start Roaming button's icon, the QQ QR sign-in Retry button, the Soda sign-in Save button, and the now-playing bottom controls (lyrics / AirPlay / volume / queue) while active are blue again. Everything else keeps the Beta9 monochrome black/white accent and red favorite hearts.

---

### 修复

- QQ音乐扫码登录二维码恢复显示：Beta9 手工创建的 cookie 存储读不回 ptqrshow 的 qrsig，二维码还没出现就获取失败。登录会话改回临时配置自带的 cookie 存储，qrsig 直接从 ptqrshow 的 Set-Cookie 响应头读取，每一跳重定向的 cookie（check_sig 的 uin/p_skey）手动收割供换证链使用。获取二维码失败会标明卡在哪一步（网络 / HTTP 状态 / 无 qrsig / 非图片响应）。汽水登录网页的桌面 UA 配上桌面内容模式，且不再拦截子框架与重定向导航，抖音网页版不再一片空白；加载失败会显示原因不再静默。汽水登录改打开抖音主站登录页（sso.douyin.com），不再打开会跳转抖音精选的 www 首页——精选的登录在验证码后要求扫二维码二次验证，一台手机扫不了。登录页顶部改为精炼提示：请自备两台设备，用另一台设备的抖音扫码登录（登录二维码不能截图用相册识别），登录后点右上角「保存登录态」；不再提供原生密码/验证码切换。

- 切歌立即停掉上一首：此前切歌后要等新歌的播放源解析完才换掉播放器里的旧歌曲（播放源匹配可能要几秒），这期间上一首还在响、界面已经是新歌，旧歌播完的事件甚至可能把刚选的歌跳过去。现在一切换就立刻暂停、移除并释放旧歌曲——漫游的下一首/垃圾桶、切换漫游源或模式同样如此（此前等漫游批次拉取时旧歌也会继续响）——并发的漫游推进以最后一次点击为准，不再看哪个请求先回来。

### 新增

- 漫游双源：漫游页标题栏最右边新增播放源切换（网易云音乐 ⇄ 汽水音乐，漫游只有这两个源），旁边新增模式切换。两个平台各用自己的原生模式——网易云默认模式 / 熟悉模式 / 探索模式（以 `mode` 参数随私人漫游请求发送）、汽水默认模式 / 熟悉模式 / 新鲜模式（以 `mode` 参数随汽水推荐流请求发送）——模式按平台分别记住，切换源时显示该源的模式。漫游中切换源或模式会丢弃待播批次，下一首即来自新源/新模式；汽水漫游歌曲保留汽水播放链接，汽水下垃圾桶按钮只是跳过（无垃圾桶接口）。汽水推荐流无可用数据时明确提示，不造假歌曲。

### 改进

- iPhone/iPad 指定蓝色例外：版本更新弹窗（下载图标、主按钮、下载链接）、底部互动栏选中项、「我的」页已下载与资料库行前图标、账号切换展开列表的「添加账号」行、漫游页「开始漫游」按钮图标、QQ扫码登录页「重试」按钮、汽水登录页「保存登录态」按钮、播放页底部四个按钮（歌词/投送/音量/播放列表）激活时改回蓝色。其余保持 Beta9 黑白动态强调色与红色收藏爱心。

## iOS 0.1.7-Beta9 - 2026-12-24

### Fixed

- QQ Music QR sign-in now completes: the login session keeps its cookies in an explicit jar (the ephemeral session silently dropped the check_sig uin/p_skey, so every scan ended in an incomplete-login error), then performs the QQ Connect authorize POST signed with g_tk and trades the returned code via musicu QQConnectLogin for the qm_keyst session key, falling back to the uin+p_skey cookie when the trade fails. Failures now name the stage that broke. QQ requests derive g_tk from the stored session key instead of the signed-out constant.
- Soda Music sign-in no longer opens the download landing page: it loads the Douyin web front page with a desktop user agent, where the top-right sign-in offers Douyin QR / SMS login for the shared Soda account, blocks app-download jumps, and detects the session cookie automatically. QQ and Soda sign-in titles are centered.

### Improved

- Monochrome accent on iPhone/iPad: blue accents become black in light mode and white in dark mode everywhere (player menu icons, tab selection, chips, filled buttons with inverted labels, the woven-knot My Playlists icon), while liked/favorite hearts stay red. This also covers the multi-platform shelf card icons (QQ Music, Soda scenes, Cross-Platform Favorites, Platform Accounts, Plugins) and all eight Soda scene icons.
- Aggregated song comments: the same song is matched on NetEase, QQ Music and Soda Music and their comments merge into one list, each row tagged with its source platform at the bottom-right. A Hot / Latest switch at the top sorts by likes (default) or by time; pagination merges the next page from every platform, and a platform with no match or a failed request simply contributes nothing.
- Faster track changes: playback-source matching now searches all earlier sources concurrently under a 3-second budget and caches results (30 min hits / 5 min misses) instead of one serial search per source; the next song's match and stream URL are prefetched while the current song plays, so a sequential next skips the search and URL round trips; rapid skips cancel the superseded track's requests; gray-track unblock sources and QQ's quality ladder are asked concurrently in priority order; the spectrum probe no longer delays audible playback by up to 2 seconds, and QQ/Soda requests time out sooner.
- Three-platform listening report: the report now aggregates NetEase, QQ Music and Soda Music — the headline card is the combined total, each platform row shows its own listening time and play count, and tapping a platform opens its most-played tracks (with counts, tap to play) and artists. Signed-in platforms sync their account listening data when available (NetEase play ranking; QQ/Soda recent plays with counts), with duration estimated as plays × track length and labelled as such; platforms that cannot sync fall back to Kite's on-device statistics, now recorded per platform, and are labelled accordingly. Signed-out platforms offer sign-in from the report. The share card includes the per-platform breakdown. In My and Library, the Liked Songs heart and title are red while every other row icon (Library, Downloaded, My Playlists knot, Daily, Recents, Collections, Cloud, Listening Report, Local Music, Cross-Platform Favorites) is monochrome black/white following the color scheme.

---

### 修复

- QQ音乐扫码登录现在能走完：登录会话改用显式 cookie 存储（此前临时会话把 check_sig 下发的 uin/p_skey 静默丢掉，每次扫码都报未拿到完整登录态），随后带 g_tk 签名走 QQ 互联 authorize 授权，再用 musicu 的 QQConnectLogin 把 code 换成 qm_keyst 登录态；换证失败时回退到 uin+p_skey 登录态。失败提示会标明卡在哪一步。QQ 请求的 g_tk 改为由已存登录态推导，不再用未登录的常量。
- 汽水音乐登录不再打开下载落地页：改用桌面 UA 打开抖音网页版，点右上角「登录」即可用抖音扫码或手机号验证码登录同一账号，并拦截下载跳转、自动检测登录态。QQ 与汽水登录页标题居中显示。

### 改进

- iPhone/iPad 强调色改黑白动态：蓝色元素在浅色模式变黑、深色模式变白（播放页菜单图标、底部选中态、标签、填充按钮及反色文字、「我的歌单」编织结图标），收藏爱心保持红色。
- 歌曲评论三平台聚合：同一首歌在网易云、QQ音乐、汽水音乐逐个匹配，三家评论合并为一个列表，每条右下角小字标注来源平台；顶部新增「热门 / 最新」切换，默认按点赞数排序，最新按时间倒序；加载更多会合并各平台下一页，某平台没匹配到或请求失败不影响其他平台。
- 听歌报告三平台聚合：报告直接同步聚合网易云、QQ音乐、汽水音乐，顶部卡片为三平台合计，下面分别显示每个平台听了多久、播放多少次，点进平台可查看该平台常听歌曲（带次数、可点播）与常听歌手。已登录平台优先同步账号听歌数据（网易云听歌排行；QQ/汽水带次数的最近播放），时长按播放次数 × 歌曲长度估算并标注；同步不到的平台显示 Kite 本机统计（现已按平台拆分记录）并标注来源，未登录平台可从报告里去登录。分享卡同步带上各平台时长。「我的」页与资料库页里「我喜欢的音乐」爱心和文字都为红色，其他行前图标（资料库、已下载、我的歌单编织结、每日推荐、最近播放、我的收藏、音乐云盘、听歌报告、本地音乐、跨平台收藏）全部黑白随深浅模式变换。

## iOS 0.1.7-Beta8 - 2026-12-24

### Added

- Multi-platform account switcher in the My tab: the header account now has a chevron-down switch mark after the nickname. Tapping it lists every signed-in platform account (NetEase, QQ Music, Soda Music) with avatar, nickname and a small platform caption at the right edge, plus an Add Account row into the sign-in center. Tap an account to make it the header account (persisted across relaunch; the header never shows the platform name), or swipe right on an account to delete it after a final confirmation — deleting signs out of that platform only and leaves local playlists and downloads untouched, and deleting the displayed account falls back to another signed-in account.
- Membership badges synced from each account (NetEase Vinyl VIP/SVIP with level, QQ Music Green Diamond / Luxury Green Diamond / SVIP with level, Soda membership), drawn to echo each platform's own VIP mark. Badges are hidden by default: turn on Settings → Appearance → Show Membership Badge (between Language and Open Album on Artwork Tap) to show the current membership level after the nickname in My and in the switcher list. A platform that reports no membership data shows no badge — levels are never fabricated.
- Playback source switching: the player menu gains a Playback Source entry between Song Comments and Quality, listing NetEase Music, QQ Music, Soda Music and plugins (when a search-capable plugin is enabled). The source in use sits on top with a checkmark, the rest follow your source order; each source is matched against the current song (title, artist, duration) and greyed out when that platform has no such song. Tapping a source restarts the song from that platform and pins it for the following songs (falling back down the order on a miss) until the next manual switch. Quality tiers and names follow the current source (QQ Music: Standard / High Quality / SQ Lossless / Hi-Res; NetEase: Standard / Higher / Exhigh / Lossless / Hi-Res) in both the player menu and Settings. Settings → Playback gains Playback Source Order (after the gray-song unlock note): drag to reorder, and playback then prefers the first source that has each song — except songs with an explicit platform link in a local aggregate playlist, which always play from their own platform.

---

### 新增

- 「我的」多平台账号切换：顶部账号昵称后新增向下切换标志，点击展开所有已登录平台账号（网易云、QQ音乐、汽水音乐），每行显示头像、昵称，最右边小字标注平台名，列表最后有「添加账号」进入登录中心继续添加。点击账号即切换为顶部显示账号并持久保存（顶部不显示平台名）；右划账号可删除，删除前有最后确认，删除只退出该平台账号，本地歌单与下载不受影响，删掉当前显示账号会自动切到另一个已登录账号。
- 会员标识同步各账号真实等级（网易云黑胶VIP/SVIP等级、QQ音乐绿钻/豪华绿钻/SVIP等级、汽水会员），样式尽量还原各应用原始 VIP 标识。标识默认不显示：在设置 → 外观 →「显示会员标识」（位于「语言」与「点击封面打开专辑」之间）手动打开后，「我的」账号昵称后与切换列表中才显示当前会员等级。平台未返回会员数据时不显示标识，不假造等级。
- 播放源切换：播放页菜单在「歌曲评论」与「音质」之间新增「播放源」，列出网易云音乐、QQ音乐、汽水音乐与插件（有可用搜索插件时显示）。当前使用的播放源置顶并打勾，其余按播放源顺序排列；打开时逐个平台匹配当前歌曲（歌名、歌手、时长），没有这首歌的平台灰色不可点。点击切换后当前歌曲从该平台重新播放，并持续用于后续歌曲（找不到时按顺序回退），直至下次手动切换。音质档位与称呼随当前播放源变化（QQ音乐：标准/高品质/SQ无损/Hi-Res；网易云：标准/较高/极高/无损/Hi-Res），播放页菜单与设置里同步。设置 → 播放新增「播放源顺序」（在灰色歌曲解锁说明之后）：可拖拽排序，放歌默认优先用排在前面的播放源匹配，找不到依次用下一个；本地聚合歌单里带平台链接的歌曲始终用其对应平台播放，不被顺序改走。

## iOS 0.1.7-Beta7 - 2026-12-24

### Added

- Local aggregate playlists ("My Playlists" between Liked Songs and Daily Recommendations after sign-in, with a woven-knot icon): build your own playlists with a custom name, photo cover and description, mixing NetEase, QQ Music, Soda Music and plugin-platform songs in one queue. Add songs by long-pressing them in search, playlist pages or the player menu. Playlists live only on this device, support drag-to-reorder, and can be exported to a `.kiteplaylist` backup file and imported back after reinstalling the app (order and cover included).
- "My Playlists" now also syncs the playlists on your signed-in accounts, grouped by platform with badges: NetEase created/saved playlists, QQ Music created/saved playlists (via the QR sign-in), and Soda Music playlists when its endpoint answers (otherwise an explicit unavailable note with retry, never fake data). Pull to refresh re-syncs. Synced platform playlists are read-only in Kite — view, play, or long-press to import a copy into a local aggregate playlist for backup; they cannot be deleted from Kite (no swipe delete, not part of multi-select, no delete entry in detail). Only local playlists can be deleted. Plugin platforms have no user-playlist capability yet, so no plugin group is shown.
- Play reporting now routes by platform: NetEase plays keep counting via the existing scrobble, and QQ Music / Soda Music plays are reported back to the signed-in account (recent plays and actual listening seconds, once per play session) so they count toward that platform's play count and listening time. Reporting is best-effort and silent on failure; local files and plugin-platform songs report nowhere.
- Unified music account sign-in: the Library entry is now "Sign in to a music account" and opens a sign-in center with NetEase, QQ Music QR sign-in (scan with QQ), and 汽水音乐 sign-in via its web page (Douyin account). QQ cookie paste import is removed; login states stay in the device keychain. 汽水 sign-in currently preserves the login state only — scene playlists still come from the existing shelves. Search gains a Soda Music source (also included in aggregate results) with playback through the platform queue; when the Soda endpoint returns no data, the group shows an explicit error with retry instead of fake results. The plugin install button and plugin accents are now blue.

### Improved

- The iPhone/iPad accent color is now blue everywhere, including player menus and the comments button.
- Kugou and Kuwo audio sources now share one switch in Settings.
- Onboarding icons are now white and the Continue button is blue; the About page icon, multi-platform shelf icons, QQ Music badges and Play All, the selected category chip, and the Library login icon changed from red to blue.

---

### 新增

- 本地聚合歌单（登录后「我喜欢的音乐」与「每日推荐」之间的「我的歌单」，编织结图标）：自建歌单可自命名、选相册封面、写简介，把网易云、QQ音乐、汽水音乐与插件平台歌曲聚合进同一歌单混排播放；在搜索、歌单页或播放页菜单长按/点菜单即可加歌。歌单仅保存在本机不上云，支持拖拽排序，可导出 `.kiteplaylist` 备份文件，删 App 后导入即可恢复（顺序与封面一并恢复）。
- 「我的歌单」新增各平台账号歌单同步，按平台分组带徽标：网易云创建/收藏的歌单、QQ音乐创建/收藏的歌单（走扫码登录态）、汽水音乐歌单（接口可用时显示，不可用时明确提示暂无法同步并可重试，不展示假数据）；下拉刷新重新同步。同步过来的平台歌单在 Kite 里只读——可查看、播放，长按可导入一份副本到本地聚合歌单备份；不能在 Kite 里删除（无左滑删除、不进多选、详情页无删除入口），只有本地创建的歌单可以删除。插件平台暂无用户歌单能力，不显示插件分组。
- 播放上报按平台路由：网易云播放继续走原有上报计入次数与时长，QQ音乐、汽水音乐的播放也会回传到已登录账号（最近播放与实际播放秒数，每首歌每次播放只上报一次），同步增加对应平台的播放次数与听歌时长。上报为尽力而为、失败静默不影响播放；本地文件与插件平台歌曲不上报。
- 统一音乐账号登录：资料库入口改为「登录音乐账号」，点开是登录中心，可选网易云、QQ音乐扫码登录（用 QQ 扫一扫）和汽水音乐网页登录（抖音账号）。删除 QQ Cookie 粘贴导入；登录态只保存在本机钥匙串。汽水登录目前仅保存登录态，场景歌单仍来自现有货架。搜索新增汽水音乐来源（聚合结果也包含汽水分组），可通过平台队列播放；汽水接口无数据时显示明确错误与重试，不展示假结果。「去插件页安装」按钮与插件强调色改为蓝色。

### 改进

- iPhone/iPad 全局强调色改为蓝色，包括播放页菜单与评论按钮。
- 设置里酷狗与酷我音源合并为一个开关。
- 新手引导图标改为白色、「继续」按钮改为蓝色；关于页图标、多平台货架图标、QQ 音乐徽标与「播放全部」、精选页选中分类、资料库登录图标由红色改为蓝色。

## iOS 0.1.7-Beta6 - 2026-12-24

### Added

- Test build for iPhone/iPad only, adding a large set of new screens on top of Beta5 while keeping Kite's existing design.
- About page, run log viewer (local only, no credentials recorded), first-launch onboarding, a standalone Library page and a Liked Songs page.
- Song comments: hot and latest comments with paging and pull-to-refresh, shown beside the player on iPad and as a sheet on iPhone (read-only for now).
- Listening report: weekly/monthly/yearly/all-time totals, most-played songs and artists, and a shareable card image; statistics are stored per account on device.
- Local music: import audio files into a separate local library with tag reading, play-all and swipe-to-delete.
- Cover Flow: rotating to landscape on iPhone turns My Music and Library into a reflective cover flow (can be turned off in Settings).
- Now Playing enhancements: fluid artwork-tinted backdrop, swipe the artwork to skip tracks, in-player quality switching (applies from the next track), a full overflow menu in the wide layout, and comments beside the lyrics in landscape.
- Playlist and album pages get an artwork-tinted backdrop; playlist tracks use two columns at regular width on iPad.
- Plugin system: import `.js` plugins and lx-music style custom source scripts from Settings → General → Plugins, enable or disable each one, and choose whether built-in unblock sources or plugin sources are tried first. Plugin audio sources are off by default and only join playback after you turn on the master switch and enable a plugin; plugins run in a sandbox with no access to your accounts or cookies.
- Multi-platform: aggregate search across NetEase, QQ Music and plugin platforms, a multi-platform shelf on Home and Explore, QQ Music browsing (charts and playlists), scene playlists, a platform accounts page, cross-platform favorites, and comments routed by the current track's platform.
- QQ Music account via cookie import: the cookie is stored only in the Keychain on this device and is only sent with QQ Music requests; it never enters logs or the plugin sandbox.

---

### 新增

- iPhone/iPad 专属测试版：在 Beta5 基础上新增大量界面，保留 Kite 原有设计元素。
- 关于页、运行日志（仅存本机、不记录凭据）、首次启动新手引导、独立资料库页与「我喜欢的音乐」页。
- 歌曲评论：热门与最新评论、分页与下拉刷新，iPad 在播放页旁并排显示，iPhone 以弹窗打开（暂时只读）。
- 听歌报告：周/月/年/全部统计、常听歌曲与歌手、可分享的卡片图片；统计按账号隔离存本机。
- 本地音乐：导入音频文件到独立本地库，读取标签，支持播放全部与左滑删除。
- Cover Flow：iPhone 横屏时「我的」与资料库变为带倒影的封面流（可在设置中关闭）。
- 播放页增强：封面取色流光背景、滑动封面切歌、播放页内音质切换（对下一首生效）、宽屏布局补齐更多菜单、横屏时评论与歌词并排。
- 歌单与专辑详情页新增封面取色背景；iPad 宽屏下歌单曲目双列显示。
- 插件系统：在 设置 → 通用 → 插件 导入 `.js` 插件与 lx-music 风格自定义音源脚本，逐个启停，并可选择内置解灰音源与插件音源的优先顺序。插件音源默认关闭，需手动打开总开关并启用插件后才参与播放；插件运行在沙箱中，无法访问你的账号与 Cookie。
- 多平台：聚合搜索（网易云/QQ 音乐/插件平台）、首页与探索页多平台入口、QQ 音乐浏览（榜单与歌单）、汽水场景歌单、平台账号页、跨平台收藏，以及按当前曲目平台路由的评论。
- QQ 音乐账号采用 Cookie 导入：Cookie 仅存于本机钥匙串，只随 QQ 音乐请求发送，不进日志、不进插件沙箱。

## iOS 0.1.7-Beta5 - 2026-10-28

### Fixed

- Lock Screen Lyrics switch lines more promptly: the current position is now interpolated between the player's position updates and the line is re-derived five times a second, removing the remaining fraction-of-a-second lag behind the in-app lyrics.

---

### 修复

- 锁屏歌词换行更及时：现在会在播放器两次位置更新之间对当前位置做插值，并以每秒五次的频率重新计算歌词行，消除了此前相对应用内歌词剩余的零点几秒延迟。

## iOS 0.1.7-Beta4 - 2026-10-28

### Fixed

- Lock Screen Lyrics now stay in sync with the lyrics shown in the app: the line is derived from the playback position (the same source the in-app lyrics use) and refreshed on every position update, fixing a constant lag and the wrong line shown after scrubbing the progress bar.

---

### 修复

- 锁屏歌词现在与应用内歌词保持同步：歌词行改为按播放位置计算（与应用内歌词同一数据源），并在每次位置更新时刷新，修复了固有延迟以及拖动进度条后歌词对不上的问题。

## iOS 0.1.7-Beta3 - 2026-10-28

### Added

- Lock Screen Lyrics: while a song with lyrics plays, the system player's card on the Lock Screen and in Control Center shows the current lyric line under the "Song — Artist" title, advancing line by line with playback. Toggle it in Settings → Appearance → Lock Screen Lyrics (on by default).

---

### 新增

- 锁屏歌词：播放有歌词的歌曲时，锁屏和控制中心的系统播放器卡片会在「歌名 — 歌手」下方显示当前歌词行，并随播放逐行推进。开关在 设置 → 外观 → 锁屏歌词（默认开启）。

## iOS 0.1.7-Beta2 - 2026-10-27

### Added

- Lock Screen Lyrics: Kite now provides a song's lyrics to the system player, so they appear in the lyrics view of the iOS player on the Lock Screen and in Control Center (open the player to read them). Toggle it in Settings → Appearance → Lock Screen Lyrics (on by default).

---

### 新增

- 锁屏歌词：Kite 现在会把歌词提供给系统播放器，在锁屏和控制中心的 iOS 播放器中展开即可查看歌词。开关在 设置 → 外观 → 锁屏歌词（默认开启）。

## iOS 0.1.62 - 2026-10-27

### Added

- **iOS**: Korean (한국어) joins the in-app languages — Settings → Language now offers 简体中文 / 繁體中文 / English / 日本語 / 한국어, with the full interface translated.
- **iOS**: a setting to stop the now-playing artwork from opening the album when clicked — Settings → Click Artwork to Open Album, on by default.
- **iOS**: word-by-word lyrics now run for every song — when NetEase has no verbatim timing for a track, the line's time is spread across its characters, so the karaoke wipe no longer falls back to plain line highlighting. Punctuation and spaces light up with the character before them instead of taking singing time of their own.

### Fixed

- **iOS**: translations and romaji line up with verbatim lyrics that start a few hundred milliseconds off the plain lyric grid, and a song that ships verbatim lyrics without a plain body shows its lyrics instead of none.
- **iOS**: the English settings page no longer shows untranslated labels for the now-playing mode, ambient colour, desktop lyrics and update options.

---

### 新增

- **iOS**：应用内语言新增韩文（한국어）——设置 → 语言现在可选简体中文 / 繁體中文 / English / 日本語 / 한국어，界面文案已完整翻译。
- **iOS**：新增「点击封面打开专辑」开关（设置 → 外观），默认开启；关闭后播放页点击封面不再跳转到专辑。
- **iOS**：逐字歌词覆盖所有歌曲——网易云没有提供逐字时间轴的歌曲，把每行时长按字分摊，卡拉OK 式逐字点亮不再退回整行高亮；标点和空格不再占用演唱时间，跟随前一个字点亮。

### 修复

- **iOS**：逐字歌词与普通歌词时间轴相差几百毫秒时，翻译和罗马音不再丢失；只有逐字歌词、没有普通歌词的歌曲也能正常显示歌词。
- **iOS**：英文界面的设置页补齐了播放页模式、环境色、桌面歌词、更新等选项的翻译。

## 0.1.61-Beta7 - 2026-10-27

### Improved

- **iOS + macOS**: the "Click Artwork to Open Album" toggle in Settings now sits directly under Language, and its switch is green when on, matching the other settings toggles.

---

### 改进

- **iOS + macOS**：设置页「点击封面打开专辑」开关移到「语言」行下方，开关打开时为绿色，与其他设置开关保持一致。

## 0.1.61-Beta6 - 2026-10-27

### Added

- **iOS + macOS**: a setting to stop the now-playing artwork from opening the album when clicked — Settings → 点击封面打开专辑, on by default. Synced from upstream Kumone 0.3.22 (#144).
- **iOS + macOS**: word-by-word lyrics now run for every song — when NetEase has no verbatim timing for a track, the line's time is spread across its characters, so the karaoke wipe no longer falls back to plain line highlighting. Punctuation and spaces light up with the character before them instead of taking singing time of their own. Synced from upstream Kumone 0.3.22.

### Fixed

- **macOS**: the collapse chevron on the immersive now-playing page is clickable again — the hidden toolbar's sidebar-toggle slot was swallowing the click, so the page only answered to Escape. Synced from upstream Kumone 0.3.22.
- **iOS + macOS**: translations and romaji line up with verbatim lyrics that start a few hundred milliseconds off the plain lyric grid, and a song that ships verbatim lyrics without a plain body shows its lyrics instead of none. Synced from upstream Kumone 0.3.22.
- **iOS + macOS**: the English settings page no longer shows untranslated labels for the now-playing mode, ambient colour, desktop lyrics and update options. Synced from upstream Kumone 0.3.22 (#145).

---

### 新增

- **iOS + macOS**：新增「点击封面打开专辑」开关（设置 → 外观），默认开启；关闭后播放页点击封面不再跳转到专辑。同步自上游 Kumone 0.3.22（#144）。
- **iOS + macOS**：逐字歌词覆盖所有歌曲——网易云没有提供逐字时间轴的歌曲，把每行时长按字分摊，卡拉OK 式逐字点亮不再退回整行高亮；标点和空格不再占用演唱时间，跟随前一个字点亮。同步自上游 Kumone 0.3.22。

### 修复

- **macOS**：沉浸式播放页左上角的收起按钮恢复可点击——此前被隐藏工具栏中侧边栏开关的占位区域挡住，只能按 Esc 关闭。同步自上游 Kumone 0.3.22。
- **iOS + macOS**：逐字歌词与普通歌词时间轴相差几百毫秒时，翻译和罗马音不再丢失；只有逐字歌词、没有普通歌词的歌曲也能正常显示歌词。同步自上游 Kumone 0.3.22。
- **iOS + macOS**：英文界面的设置页补齐了播放页模式、环境色、桌面歌词、更新等选项的翻译。同步自上游 Kumone 0.3.22（#145）。

## 0.1.61 - 2026-10-26

### **Added**

· In the setting appearance column, a new language switching option has been added.
· Japanese, the fourth language, has been added.

### **Fixed.**

· Solved some known problems.

### **Improved.**

· Change the red of the bottom UI activity to blue.
· The color style of some local fonts and icons in the settings has been changed.
· Deleted the WeChat contact information in the column of contacting the author.
· The contact information of the mailbox in the contact author column has been changed.

The above is only an introduction to the general content of this update. Please focus on the actual software update for specific software updates.

---

### **新增**

·在设置外观一栏中，新增加了语言切换选项
·新增第四种语言日文。

### **修复**

·解决了一些已知问题。

### **改进**

·将底部UI活动的红色更改为蓝色。
·更改了设置内等一些地方字体以及图标的颜色样式。
·删除了联系作者一栏中微信的联系方式。
·更改了联系作者一栏中邮箱的联系方式。

以上仅作为本次更新的大致内容的介绍，具体软件的更新请以实际软件内的更新为主。

## 0.3.21 - 2026-10-19

### Added

- **iOS + macOS**: offline downloads — download songs and whole playlists for offline listening, with a 「已下载」 library and a storage page to see usage and manage space. Thanks @xyspg (#111).
- **macOS**: customizable keyboard shortcuts for playback actions, plus optional system-wide (global) hotkeys — set them under Settings → 快捷键. Global hotkeys are off by default. Thanks @WillowBranch127 (#125, closes #122).
- **iOS + macOS**: iCloud sync (off by default) — continue playback where another device left off, keep settings in sync, and optionally share your sign-in between devices through iCloud Drive or a folder you choose. Shared sign-ins are encrypted with a sync password you set, and signing out revokes the session once no other device is using it. Thanks @yamakze (#138).

### Fixed

- **iOS + macOS**: NetEase audio now retries on the twin CDN host when one host is unreachable — fixing playback that occasionally stalled mid-queue (progress kept running) or wouldn't replay a just-played song on a poor network. Thanks @xyspg (#115, closes #106).
- **macOS**: AutoMix no longer jumps the playhead backward (misaligning the progress bar and lyrics) when you pause and then resume. Thanks @WillowBranch127 (#126).
- **macOS**: AutoMix no longer drops out briefly when you resume after a pause. Thanks @XerWandeRer (#140, closes #136).
- **macOS**: scrolling the lyrics with a trackpad or mouse wheel no longer snaps back to the current line, and lines stay unblurred while you scroll. Thanks @xyspg (#139).
- **macOS**: the window buttons stay in place on the immersive now-playing page. Thanks @yxxbc (#130, closes #128).
- **macOS**: the Settings sub-pages (存储空间, 快捷键) have a back button that no longer overlaps the window controls, and Settings reopens on its main page. Thanks @yamakze (#135).

### Improved

- **iOS + macOS**: the now-playing page uses far less CPU — on macOS about 5% of a core while playing instead of about 50% — and frees its memory while the window is minimised. Thanks @yxxbc (#129, closes #131).
- **macOS**: large playlists such as Liked Songs (1,000+ songs) scroll and load much more smoothly, artwork is decoded at the size it is shown, and the sidebar animates with less work. After updating, each cached song is downloaded once more on its next play. Thanks @morefreefg (#127).
- **macOS**: Settings is tidier — AutoMix shows its options only when it is on, keyboard shortcuts switch between in-app and global with a segmented control, and clearing the song cache now runs right away without a confirmation. Thanks @yamakze (#135).
- **macOS**: on macOS 26 and later the app now uses the current system window style. Thanks @yxxbc (#130).

---

### 新增

- **iOS + macOS**：离线下载——可下载单曲和整个歌单离线收听,新增「已下载」库和存储用量 / 管理页。感谢 @xyspg（#111）。
- **macOS**：可自定义播放等操作的键盘快捷键,并支持可选的全局(系统级)快捷键——在 设置 → 快捷键 里设置,全局快捷键默认关闭。感谢 @WillowBranch127（#125，关闭 #122）。
- **iOS + macOS**：iCloud 同步(默认关闭)——在另一台设备上接续播放、同步设置,并可通过 iCloud 云盘或自选文件夹在设备间共享登录。共享的登录信息以你设置的同步密码加密,退出登录时若已没有其他设备在用该会话,会一并注销。感谢 @yamakze（#138）。

### 修复

- **iOS + macOS**：网易云音频在某个 CDN 主机不可达时会自动重试其孪生主机——修复了弱网下偶发的「队列中途卡住(进度还在走)」和「刚听过的歌无法重播」。感谢 @xyspg（#115，关闭 #106）。
- **macOS**：AutoMix 暂停后恢复播放时,播放头不再往回跳(导致进度条和歌词错位)。感谢 @WillowBranch127（#126）。
- **macOS**：AutoMix 暂停后恢复播放时不再短暂断音。感谢 @XerWandeRer（#140，关闭 #136）。
- **macOS**：用触控板或鼠标滚轮翻看歌词时不再被拉回当前句,滚动期间歌词也不再模糊。感谢 @xyspg（#139）。
- **macOS**：沉浸式播放页上的窗口按钮不再错位。感谢 @yxxbc（#130，关闭 #128）。
- **macOS**：设置的二级页面(存储空间、快捷键)返回按钮不再与窗口控件重叠,重新打开设置时回到首页。感谢 @yamakze（#135）。

### 改进

- **iOS + macOS**：播放页的 CPU 占用大幅降低——macOS 上播放时约占 5% 个核心,此前约 50%——窗口最小化时还会释放内存。感谢 @yxxbc（#129，关闭 #131）。
- **macOS**：「我喜欢的音乐」等大歌单(1000 首以上)加载和滚动更流畅,封面按显示尺寸解码,侧边栏动画开销更小。更新后,已缓存的歌曲下次播放时会重新下载一次。感谢 @morefreefg（#127）。
- **macOS**：设置更简洁——AutoMix 仅在开启后显示子选项,快捷键用分段控件切换应用内 / 全局,清除歌曲缓存改为直接执行,不再弹出确认。感谢 @yamakze（#135）。
- **macOS**：在 macOS 26 及以上版本,应用改用当前的系统窗口样式。感谢 @yxxbc（#130）。

## 0.3.20 - 2026-10-03

### Added

- **macOS** (experimental): AutoMix — an Apple-Music-style continuous-playback mode with beat-matched transitions, optional stem separation, loudness compensation and an output-device picker, on a new dual-deck AVAudioEngine backend. Off by default; turn it on in Settings. Thanks @XerWandeRer (#102).
- **iOS**: search and sort within the Liked Songs playlist. Thanks @yamakze (#121).
- **Release**: every release now also ships an AltStore / SideStore source (`altstore.json`) for one-tap sideload updates. Thanks @vancez (#112).

### Fixed

- **iOS + macOS**: home-page loading placeholders and the 新碟上架 album cards stay within the content width instead of overflowing it. Thanks @sld272 (#119).

---

### 新增

- **macOS**（实验性）：AutoMix——类 Apple Music 的连续播放模式,支持节拍对齐的过渡、可选的人声 / 伴奏分离、响度补偿与输出设备选择,基于全新的双 deck AVAudioEngine 后端。默认关闭,可在设置里开启。感谢 @XerWandeRer（#102）。
- **iOS**：「我喜欢的音乐」歌单内支持搜索与排序。感谢 @yamakze（#121）。
- **发布**：每次发布额外提供 AltStore / SideStore 源（`altstore.json`),可在 AltStore 里一键更新侧载。感谢 @vancez（#112）。

### 修复

- **iOS + macOS**：首页加载占位与「新碟上架」专辑卡片不再超出内容宽度。感谢 @sld272（#119）。

## 0.3.19 - 2026-09-23

### Added

- **iOS + macOS**: an optional on-disk song cache (on by default, 100–1000 MB) — recently played tracks play from local storage, so replays work offline and rapid track switching is smoother; adjust the size or clear it in Settings. Thanks @yamakze (#109, part of #106).
- **iOS + macOS**: per-source control for grey (unavailable) tracks — enable or disable each fallback audio source (酷狗 / 酷我 / …) in Settings, plus stricter title/artist/duration match validation so a wrong song is no longer substituted. Thanks @yamakze (#104, addresses #77).

### Fixed

- **macOS**: the Settings 「播放页模式」 picker now offers only the two layouts macOS actually renders (黑胶 / 经典) instead of four. (#105)
- **macOS**: the now-playing page slides in more smoothly — the titlebar and ambient tint fade out as the page rises, the arrow cursor no longer leaks from the sidebar divider onto the page, and the artwork cross-fades in. Thanks @sld272 (#100).
- **iOS**: tapping a track's cover in a list now plays it directly instead of opening the album, and the now-playing volume control moved into a compact popover. Thanks @yamakze (#108, part of #106).

---

### 新增

- **iOS + macOS**：可选的本地歌曲缓存(默认开启,100–1000 MB)——最近听过的歌从本地播放,断网也能重播、快速切歌更顺;可在设置里调整大小或清除。感谢 @yamakze（#109，#106 的一部分）。
- **iOS + macOS**：灰色(无版权)歌曲的音源可逐个开关——在设置里启用 / 禁用每个备用音源(酷狗 / 酷我 / …),并加入更严格的标题 / 歌手 / 时长匹配校验,不再匹配到错误的歌曲。感谢 @yamakze（#104，缓解 #77）。

### 修复

- **macOS**：设置里的「播放页模式」现在只提供 macOS 实际支持的两种(黑胶 / 经典),不再显示四种。（#105）
- **macOS**：进入播放页的动画更顺滑——标题栏与环境色随页面升起淡出,侧栏分隔条的箭头光标不再渗到播放页上,封面淡入。感谢 @sld272（#100）。
- **iOS**：列表里点击歌曲封面现在直接播放,而不是进入专辑,播放页音量改为紧凑的弹出条。感谢 @yamakze（#108，#106 的一部分）。

## 0.3.18 - 2026-09-16

### Added / 新增

- **iOS + macOS**: a sleep timer — stop playback after a set duration or at the end of the current track, from the 播放 menu (macOS) or the now-playing more-actions menu (iOS). Thanks @yamakze (#98, closes #96).
- **iOS + macOS**：新增睡眠定时——可在设定时长后、或当前歌曲播完后停止播放,入口在「播放」菜单(macOS)或播放页的更多菜单(iOS)。感谢 @yamakze（#98，关闭 #96）。
- **iOS + macOS**: jump from a playing track to its artist or album page (and play from there) via the artwork / track menu. Thanks @yamakze (#95, closes #80).
- **iOS + macOS**：可从正在播放的歌曲跳转到其歌手或专辑页并从那里播放(通过封面 / 歌曲菜单)。感谢 @yamakze（#95，关闭 #80）。
- **macOS**: an ambient background behind the main window derived from the current track's artwork — a soft color wash plus a subtle titlebar tint that follows the playing song. On by default; toggle it off or adjust the intensity in Settings. Thanks @yamakze (#86).
- **macOS**：主窗口新增取自当前封面的氛围背景——柔和的色彩铺底 + 淡淡的标题栏染色，随播放歌曲变化。默认开启,可在设置里关闭或调节强度。感谢 @yamakze（#86）。
- **iOS**: the artwork ambient background is now available on iOS too, with the same toggle + intensity slider in Settings. Thanks @yamakze (#99).
- **iOS**：封面氛围背景现在 iOS 也支持,设置里同样有开关与强度滑块。感谢 @yamakze（#99）。

### Fixed / 修复

- **macOS**: the now-playing artwork no longer snaps out of place during the open/close transition when the image finishes loading mid-animation. Thanks @Perfect9s (#92).
- **macOS**：进入 / 退出播放页时,封面即使在动画途中才加载完也不再错位跳动。感谢 @Perfect9s（#92）。
- **macOS**: the main-window titlebar ambient tint now matches the app's light/dark appearance instead of lagging a step behind it. Thanks @yamakze (#93).
- **macOS**：主窗口标题栏的氛围染色现在会正确匹配 App 的浅色 / 深色外观,不再慢一拍。感谢 @yamakze（#93）。
- **macOS**: switching a fixed theme (Light/Dark) back to "follow system" now updates the native titlebars of both the main and Settings windows immediately, via `NSApp.appearance`. (#94)
- **macOS**：把固定主题(浅色 / 深色)切回「跟随系统」时,主窗口与设置窗口的原生标题栏现在会通过 `NSApp.appearance` 立即同步。（#94）

- **macOS**: the toolbar search field and the floating player bar now keep more clearance from the window's rounded corners, so their capsules no longer nearly touch the window edges and the inner/outer corner radii stop visually merging. (#88)
- **macOS**：工具栏搜索框与悬浮播放条现在与窗口圆角保持更多间距,不再几乎贴住窗口边缘,内外圆角也不再互相干扰。（#88）
- **macOS**: the album artwork in the player bar and the immersive now-playing page no longer shows a stray blue focus ring (macOS 27 drew the system focus ring on those decorative artwork buttons). (#97)
- **macOS**：播放条与沉浸播放页的专辑封面不再出现多余的蓝色聚焦边框（macOS 27 会在这些装饰性封面按钮上绘制系统聚焦环）。（#97）

## 0.3.17 - 2026-09-10

### Added / 新增

- **macOS**: a 「减少推荐」 (reduce recommendation) right-click action on un-liked songs in 每日推荐 and 私人雷达 lists — it asks NetEase to swap the song out and replaces it in place. Thanks @yamakze (#84, closes #74).
- **macOS**：每日推荐 / 私人雷达 列表里,未收藏歌曲的右键菜单新增「减少推荐」——会请求网易云替换该歌曲并就地替换。感谢 @yamakze（#84，关闭 #74）。

### Fixed / 修复

- **iOS**: the lock screen and Dynamic Island Now Playing controls show previous/next track again instead of back-15s/forward-15s. Registering the ±15s skip commands (added for CarPlay in 0.3.15) made iOS pick the podcast-style skip layout system-wide and hid the track buttons; those commands are removed, so previous/next are the media buttons everywhere (CarPlay included). (#83, #87)
- **iOS**：锁屏与灵动岛的「正在播放」控制重新显示上一首 / 下一首，而不是后退 15 秒 / 前进 15 秒。此前为 CarPlay 注册的 ±15 秒快进快退命令（0.3.15 引入）让 iOS 在全局采用了播客式布局、把切歌按钮挤掉了；现已移除这两个命令，上一首 / 下一首恢复为各处（含 CarPlay）的系统媒体按钮。（#83、#87）
- **macOS**: the search results page no longer shows a second, empty system search box on top of the toolbar search field — the page's `.searchable` bar is now iOS-only. Thanks @yamakze (#90, closes #89).
- **macOS**：搜索结果页不再在工具栏搜索框之外多出一个空的系统搜索框——结果页的 `.searchable` 搜索栏改为仅 iOS 使用。感谢 @yamakze（#90，关闭 #89）。

## 0.3.16 - 2026-09-03

### Added / 新增

- **iOS**: CarPlay Now Playing gains a working Up Next button — tapping it pushes the live playback queue (current track pinned on top, up to 300 upcoming rows), and picking a row jumps straight to that track. Outside FM mode the button row also gains 随机 and 循环 controls whose icons track `shuffleEnabled` / `repeatMode`, and the album-artist button opens the current track's album (falling back to its first artist for cloud-disk tracks with no album). Thanks @MikeChongCan (#54).
- **iOS**：CarPlay Now Playing 的「播放队列」按钮现在可用——点击弹出实时播放队列（当前曲目置顶，最多 300 条待播），点任意一行直接跳转播放。非 FM 模式下按钮区新增 随机 / 循环 控件，图标跟随 `shuffleEnabled` 与 `repeatMode` 变化；专辑歌手按钮可跳转当前曲目的专辑（云盘歌曲等无专辑信息时回退到第一位歌手）。感谢 @MikeChongCan（#54）。
- **Build**: `make configure` / `make configure-carplay` select which capabilities the iOS build ships with, plus `make build` / `test` / `app` / `project` wrappers. Run `make` for the list. (#54)
- **Build**：新增 `make configure` / `make configure-carplay` 切换 iOS 构建包含的能力，另有 `make build` / `test` / `app` / `project` 等封装。执行 `make` 查看全部目标。（#54）

### Changed / 变更

- **iOS**: CarPlay is now excluded from the default build entirely, not just left unsigned — `UISupportsCarPlay` and the `CPTemplateApplicationSceneSessionRoleApplication` scene declaration have moved out of `ios/Config/Info.plist` and are injected, together with the `com.apple.developer.carplay-audio` entitlement, only by `make configure-carplay`. The overlay is written to untracked files and never touches the Xcode project, so enabling CarPlay leaves the working tree clean. Replaces the previous "uncomment `KiteIOS.entitlements.example` by hand" flow. (#54)
- **iOS**：CarPlay 现在从默认构建中完全移除，而不只是不签名——`UISupportsCarPlay` 与 `CPTemplateApplicationSceneSessionRoleApplication` scene 声明已移出 `ios/Config/Info.plist`，与 `com.apple.developer.carplay-audio` entitlement 一起，仅由 `make configure-carplay` 注入。覆盖文件均不纳入 git 且完全不改动 Xcode 工程，开启 CarPlay 后工作区依然干净。取代原先手动取消注释 `KiteIOS.entitlements.example` 的流程。（#54）

### Fixed / 修复

- **iOS**: the in-app updater now saves the downloaded IPA into the app's Documents folder — findable in the Files app under On My iPhone ▸ Kite (the app now enables file sharing) — and opens a share sheet so it can be saved or handed straight to a signing tool (全能签 / ESign / AltStore …), instead of only offering an export dialog that left users unable to locate the file. (#73, #50)
- **iOS**：应用内更新现在会把下载的 IPA 保存到 App 的 Documents 目录——可在「文件」App ▸ 我的 iPhone ▸ Kite 里找到（已开启文件共享）——并弹出分享面板，可保存或直接导入签名工具（全能签 / ESign / AltStore 等），不再是之前那种让人找不到文件的导出弹窗。（#73，#50）

## 0.3.15 - 2026-09-03

### Added / 新增

- **iOS**: CarPlay support — strict 4-tab mirror of the App's main UI (推荐 / 精选 / 漫游 / 我的): 推荐 tab exposes 每日推荐 / 推荐歌单 / 雷达歌单 / 排行榜 / 新碟上架 / 推荐歌手; 精选 tab exposes 精品 / 热门 / 排行榜 / 官方 / 华语; 漫游 tab is a single start/skip row; 我的 tab exposes 我的音乐 (with 每日推荐 / 最近播放 / 音乐云盘 / 我喜欢的音乐) + 创建的歌单 + 收藏的歌单. Now Playing gains a 喜欢 button (always on) and a 不喜欢 / trash button (FM mode only, matching the App's FMView); ±15s skip, shuffle, and repeat commands also route through CarPlay's Now Playing buttons. CarPlay is opt-in and off by default (the audio entitlement stays commented until Apple approval). Thanks @zlfyuan (#69).
- **iOS**：新增 CarPlay 支持——严格对齐 App 主界面的 4 个 Tab（推荐 / 精选 / 漫游 / 我的）：推荐 tab 含 每日推荐 / 推荐歌单 / 雷达歌单 / 排行榜 / 新碟上架 / 推荐歌手；精选 tab 含 精品 / 热门 / 排行榜 / 官方 / 华语；漫游 tab 单按钮开始/换一首；我的 tab 含 我的音乐（含每日推荐 / 最近播放 / 音乐云盘 / 我喜欢的音乐）+ 创建的歌单 + 收藏的歌单。Now Playing 新增 喜欢按钮（始终可用）和 trash / 不喜欢按钮（仅在 FM 模式显示，对齐 App FMView）；±15秒快进快退、随机、循环按钮均已接通。CarPlay 默认关闭、需手动启用（音频授权在获批前保持注释）。感谢 @zlfyuan（#69）。

### Fixed / 修复

- **iOS**: CarPlay 漫游 tab now reflects the live playback state — a "正在漫游" row surfaces the currently playing track while FM is on, the action button toggles 换一首 / 继续漫游 with the actual isPlaying value, and the tab no longer restarts FM when paused. The CarPlay connector now subscribes to both `$isFMMode` and `$isPlaying` so the FM template refreshes whenever playback state changes.
- **iOS**：CarPlay 漫游 tab 现在会同步播放状态：FM 模式下显示"正在漫游"行（当前曲目），操作按钮随 `isPlaying` 在"换一首 / 继续漫游"之间切换，FM 暂停时点击按钮是继续而不是重启 FM。CarPlay 连接器同时订阅 `$isFMMode` 和 `$isPlaying`，播放状态变化时刷新 FM 模板。
- **iOS**: the `com.apple.developer.carplay-audio` entitlement is now left commented in `ios/Config/KiteIOS.entitlements` by default, and a ready-to-copy template is added at `ios/Config/KiteIOS.entitlements.example`. CarPlay activation requires the [Apple CarPlay audio capability](https://developer.apple.com/contact/carplay/) which most developer accounts are not granted; leaving the entitlement on without approval breaks real-device builds with `Entitlement ... not found and could not be included in profile`. CarPlay code and Info.plist scene configuration remain in place — once Apple approval lands, just uncomment and re-sign. README updated with the enable steps.
- **iOS**：`com.apple.developer.carplay-audio` 在 `ios/Config/KiteIOS.entitlements` 中默认改为注释状态，并新增模板文件 `ios/Config/KiteIOS.entitlements.example`。CarPlay 激活需要 [Apple CarPlay 音频能力](https://developer.apple.com/contact/carplay/)，多数开发者账号不会被授予；未授权时打开会导致真机签名失败（`Entitlement ... not found and could not be included in profile`）。CarPlay 实现代码与 Info.plist scene 配置保持不变——拿到 Apple 授权后取消注释重新签名即可。README 同步更新启用步骤。
- **iOS**: fixed the app launching in letterboxed compatibility mode (black bars, oversized UI) on some devices such as iPhone 15 Pro Max — the launch screen was emitted as a malformed nested `UILaunchScreen`; it is now declared flat and correctly, so the app renders at native full-screen resolution. (#71)
- **iOS**：修复部分设备（如 iPhone 15 Pro Max）以信箱模式（黑边、界面放大）启动的问题——此前 `UILaunchScreen` 被生成为嵌套的错误结构，现改为正确的扁平声明，应用按原生全屏分辨率渲染。（#71）
- **iOS**: playlist cover cards on 推荐 / 精选 no longer misalign vertically when titles wrap to two lines — the play-count badge and hover button are now overlays that don't affect the cover's layout size. Thanks @sld272 (#68).
- **iOS**：推荐 / 精选 的歌单封面卡片在标题换行时不再上下错位——播放量徽标与悬浮按钮改为不参与封面尺寸计算的 overlay。感谢 @sld272（#68）。
- **iPadOS**: Settings and Search are now reachable on iPad — gear + magnifier entries in the sidebar footer. The iPad layout previously had no Settings entry (so audio quality etc. couldn't be changed) and no working search. (#67, #59)
- **iPadOS**：iPad 现在可以打开设置和搜索——侧栏底部新增齿轮与放大镜入口。此前 iPad 布局没有设置入口（音质等无法切换）、也没有可用的搜索。（#67，#59）
- **iPadOS**: the landscape now-playing page no longer stretches its two columns edge-to-edge (cramped on the left, a wide blank gutter on the right) — the content band is capped and centred. (#62)
- **iPadOS**：横屏播放页不再把两栏铺满整个宽度（左侧拥挤、右侧大片留白）——内容区域现在限制最大宽度并居中。（#62）
- **macOS**: closing the main window (Cmd+W / red button) now hides it instead of destroying the scene, so the Dock icon always brings it back; also covers reopening after minimize and fronting the window when it is hidden behind others. Regression from the #52 single-window change. (#60, #63, #66, #70)
- **macOS**：用 Cmd+W / 红灯关闭主窗口时改为隐藏而非销毁场景，点击 Dock 图标始终能重新唤出；同时覆盖最小化后重开、以及窗口被其他窗口盖住时的前置。此为 #52 单窗口改动引入的回归。（#60、#63、#66、#70）

### Improved / 改进

- **iOS**: in the immersive now-playing page, tapping the small top-left cover while lyrics (or the queue) are shown collapses back to the full artwork — matching Apple Music. (#50)
- **iOS**：沉浸播放页在显示歌词（或队列）时，点击左上角的小封面即可收起、回到大封面视图，与 Apple Music 一致。（#50）
- **iOS**: detail-page loading skeletons unified, the FM (漫游) page scales responsively on small/landscape screens, immersive-lyrics scroll & scale are smoother, and floating player-bar / tab-bar clearance is computed more accurately. Thanks @fanyuexiang (#65).
- **iOS**：详情页加载骨架统一、FM（漫游）页在小屏/横屏自适应缩放、沉浸歌词滚动与缩放更顺滑、底部播放条 / tab bar 留白计算更准确。感谢 @fanyuexiang（#65）。

## 0.3.14 - 2026-08-29

### Added / 新增

- **iOS + macOS**: a retro vinyl record-player now-playing mode (黑胶模式) — programmatic vinyl + tonearm with swipe-to-switch. Opt in from Settings (the default stays 沉浸模式). Thanks @MikeChongCan (#55).
- **iOS + macOS**：新增黑胶唱片播放页模式（黑胶模式）——矢量唱片 + 唱臂，可滑动切换。默认仍是沉浸模式，可在设置中选择。感谢 @MikeChongCan（#55）。
- **macOS**: a "桌面歌词水平居中" toggle that locks the floating lyric capsule to the horizontal centre of the screen (vertical drag still works). (#48)
- **macOS**：新增「桌面歌词水平居中」开关，可把悬浮歌词锁定在屏幕水平中央（仍可上下拖动）。（#48）

### Fixed / 修复

- **macOS**: the desktop-lyrics button in the player bar now reflects its on/off state — it read the setting directly and never re-rendered when toggled. (#48)
- **macOS**：播放条上的桌面歌词按钮现在会正确反映开/关状态——之前直接读取设置、切换后不重绘，颜色卡住。（#48）

## 0.3.13 - 2026-08-29

### Added / 新增

- **iOS + macOS**: furigana (振假名) shown over the kanji in Japanese lyrics, composing with the karaoke wipe; romaji sokuon and some dictionary readings corrected; a 3-way 歌词注音 setting (无 / 罗马音 / 振假名). Desktop lyrics now show the annotation too (closes #45). Thanks @xyspg (#53, follow-up on #25).
- **iOS + macOS**：日文歌词汉字上方显示振假名（与逐字高亮叠加）；修正罗马音促音与部分词典读音；歌词注音改为三档设置（无 / 罗马音 / 振假名）；桌面歌词也会显示注音（修复 #45）。感谢 @xyspg（#53，#25 的后续）。

### Fixed / 修复

- **macOS**: the app launches a single main window instead of two overlapping ones, and reopens correctly from the Dock — the scene is now a single-instance `Window`. Thanks @baisensenseng (#52, fixes #58).
- **macOS**：应用启动只创建单个主窗口（不再出现两个重叠窗口），并能正确从 Dock 重开——场景改为单实例 `Window`。感谢 @baisensenseng（#52，修复 #58）。
- **iOS**: the mini-player cover no longer reloads/flashes each time you switch tabs — `CachedAsyncImage` seeds from the in-memory cache synchronously. (#46)
- **iOS**：切换 TabBar 时底部播放栏封面不再重新加载/闪烁——图片会同步从内存缓存取用。（#46）
- **iOS**: the now-playing zoom transition anchors on the mini player again instead of the screen centre (a regression from the #35 idle-platter fix). (#57)
- **iOS**：进入/退出播放页的 zoom 转场重新以迷你播放器为锚点（此前退化为屏幕中央，是 #35 修复引入的回归）。（#57）

### Improved / 改进

- **iOS**: the 精选 / 搜索 / 收藏 card lists now show two columns on iPhone (like 推荐), instead of one. (#47)
- **iOS**：精选 / 搜索 / 收藏 的卡片列表在 iPhone 上改为两列显示（与推荐一致），不再是单列。（#47）

## 0.3.12 - 2026-08-27

### Improved / 改进

- **iOS + macOS**: stronger contrast for karaoke (逐字) lyrics — unsung characters are dimmer, so the word-by-word highlight is more obvious. Only songs that have NetEase verbatim (`yrc`) lyrics show it; others keep line-level highlighting.
- **iOS + macOS**：逐字歌词（卡拉OK）对比度加强——未唱的字更暗，逐字高亮更明显。仅对有网易云逐字歌词（`yrc`）的歌曲生效，其余保持整行高亮。

## 0.3.11 - 2026-08-27

### Added / 新增

- Karaoke (word-by-word) lyrics: when a song has NetEase verbatim (`yrc`) lyrics, the active line highlights character by character — sung characters bright, the current one fading in, the rest dim — synced live to playback. Songs without verbatim lyrics keep line-level highlighting. New setting 逐字歌词（卡拉OK）, on by default.
- 逐字歌词（卡拉OK）：当歌曲有网易云的逐字歌词（`yrc`）时，当前行会逐字高亮——已唱的字亮、正在唱的字渐亮、未唱的字暗——实时跟随播放。没有逐字歌词的歌曲保持整行高亮。设置新增「逐字歌词（卡拉OK）」，默认开启。

### Fixed / 修复

- iOS: turning off "启动时自动检查更新" now actually stops the launch update sheet — the 0.3.9 toggle's iOS gate had silently not been applied. (#42)
- iOS：关闭「启动时自动检查更新」现在真的会停掉启动时的更新弹窗——0.3.9 那个开关的 iOS 侧判断此前未生效。（#42）

## 0.3.10 - 2026-08-27

### Added / 新增

- iOS: an opt-in concise now-playing mode (简洁模式) alongside classic and immersive — focused artwork/lyrics/controls, tap-to-switch, draggable lyrics with seek, a half-screen queue, and an AirPlay entry. Default is unchanged (immersive). Thanks @AL-Pinecore (#41).
- iOS：新增可选的「简洁模式」播放页（与经典/沉浸并列）——聚焦的封面/歌词/控制、点击切换、可拖动歌词并跳转、半屏队列、AirPlay 入口。默认仍是沉浸模式。感谢 @AL-Pinecore（#41）。
- The four playing-indicator bars are now driven by the real audio spectrum (via MTAudioProcessingTap, with per-band adaptive windows); sources without a tappable stream keep the previous sine-wave animation. Thanks @XerWandeRer (#39, revisits #14).
- 「正在播放」那一行的四根柱子现在由真实音频频谱驱动（MTAudioProcessingTap，每频段自适应窗口）；无法挂载 tap 的音源保持原有的正弦波动画。感谢 @XerWandeRer（#39，重启 #14）。

### Fixed / 修复

- iOS 26: an empty translucent block no longer appears above the tab bar when nothing is playing — the mini-player accessory was always attached; it is now attached only when there is a current track. (#35)
- iOS 26：无歌曲播放时，Tab Bar 上方不再出现一个空的半透明块——迷你播放器的系统配件此前一直挂载，现在仅在有当前歌曲时才挂载。（#35）

## 0.3.9 - 2026-08-27

### Added / 新增

- Settings → 更新: a "启动时自动检查更新" toggle. Off suppresses the launch update sheet on iOS and disables Sparkle's scheduled checks on macOS; manual check still works. (#42)
- 设置 → 更新：新增「启动时自动检查更新」开关。关闭后 iOS 启动不再自动弹更新提示、macOS 停用 Sparkle 定时检查；仍可手动检查。（#42）

### Fixed / 修复

- macOS: clicking the Dock icon reopens the main window after it was closed (e.g. while desktop lyrics keeps the app running). Thanks @kitiho (#34, fixes #30).
- macOS：主窗口关闭后（例如桌面歌词让 App 常驻时）点击 Dock 图标可重新打开主窗口。感谢 @kitiho（#34，修复 #30）。
- iOS #31: the bottom mini-player text no longer turns white/unreadable after entering search — the accessory's colour scheme is pinned to the app appearance.
- iOS #31：进入搜索后底部迷你播放条文字不再变白看不清——已把该控件的配色方案固定为 App 外观。
- iOS #37: the volume slider in the now-playing page works again — a nested GeometryReader was silently swallowing the drag.
- iOS #37：播放页的音量滑轨恢复可用——此前一个嵌套的 GeometryReader 把拖动吞掉了。
- 最近播放（最近一周）now records plays: the client was sending only the `play` weblog and never the `startplay` one that writes the recent-plays list. Thanks @fanyuexiang for the root cause (#33).
- 最近播放（最近一周）现在能记录了：客户端此前只发了 `play` 打卡、从未发写入「最近播放」列表的 `startplay`。感谢 @fanyuexiang 的根因分析（#33）。
- Gray-track unblock tries 酷狗 before 酷我 — 酷我 increasingly returns a "请在酷我音乐APP播放" promo clip instead of the song, so it is now the last resort. (#44)
- 灰色歌曲解锁改为先试酷狗再试酷我——酷我越来越多返回「请在酷我音乐APP播放」的提示音而非歌曲，现降为最后备选。（#44）

### Improved / 改进

- Performance: an idle, loaded home page no longer burns ~16% CPU. MarqueeText now animates a render-server CATextLayer instead of a forever SwiftUI animation; the active lyric line is computed once and published only on change; shelves use LazyHStack. Thanks @XerWandeRer (#38).
- 性能：静止的首页不再持续占用约 16% CPU。跑马灯改为在 render server 侧的 CATextLayer 上做动画（不再是永不停止的 SwiftUI 动画）；当前歌词行集中计算、仅在换行时广播；货架改用 LazyHStack。感谢 @XerWandeRer（#38）。
- iOS: best-effort now-playing hardening (declare the media session as audio) for the "can't tap back into the app from the system Now Playing / Dynamic Island" reports, which otherwise look like an iOS 26/27-beta issue. (#36, #40)
- iOS：对「无法从系统正在播放 / 灵动岛点回 App」的问题做了尽力而为的加固（声明媒体会话为音频）；该问题很可能是 iOS 26/27 beta 的系统问题。（#36、#40）
- CI: releases can auto-bump the Homebrew cask (guarded so a missing token can't fail a release). Thanks @Goooler (#43).
- CI：发布可自动提交 Homebrew cask 版本更新（已加保护，缺 token 也不会让发布失败）。感谢 @Goooler（#43）。

## 0.3.8 - 2026-08-25

### Fixed / 修复

- macOS / iPad: after opening a card from the Home page (每日推荐, a playlist, album or artist), the sidebar looked stuck — tapping another section did nothing until you pressed Back. Those cards used closure-based `NavigationLink`s, whose pushes live in the stack's internal state rather than the bound `NavigationPath`, so the sidebar's path reset couldn't pop them (and an `.id()` reset does not work inside `NavigationSplitView` — verified on device). The Home cards now use value-based navigation, which the existing sidebar-switch reset clears correctly. (#29)
- macOS / iPad：从推荐页打开卡片（每日推荐、歌单、专辑、歌手）后，侧边栏看起来卡住——点其他分区没反应，必须先点返回。这些卡片用的是闭包式 `NavigationLink`，其压栈存在于导航栈内部状态、而非绑定的 `NavigationPath`，所以侧边栏的 path 重置弹不掉它们（而 `.id()` 重置在 `NavigationSplitView` 里无效——已在真机验证）。推荐页卡片改为值驱动导航，配合现有的侧边栏切换重置即可正确清空。（#29）

## 0.3.7 - 2026-08-25

### Fixed / 修复

- iOS 16/17: tapping the mini player did nothing — the full-screen Now Playing page never appeared. The pre-iOS-18 presentation matched the page's geometry to the mini player bar (`matchedGeometryEffect(.frame, isSource: false)`), which shrank the whole page to bar size. It now presents full-screen with a bottom slide-up (matching the pull-down-to-dismiss); iOS 18+ keeps its zoom transition. (#28, regression from #27)
- iOS 16/17：点击迷你播放条没有任何反应——全屏播放页始终弹不出来。iOS 18 以下的呈现用 `matchedGeometryEffect(.frame, isSource: false)` 把播放页的尺寸匹配到了迷你播放条，导致整页被压缩成播放条大小。现在改为全屏呈现 + 底部上滑动画（与下拉关闭方向一致）；iOS 18+ 仍保留 zoom 转场。（#28，#27 引入的回归）

## 0.3.6 - 2026-08-25

### Added / 新增

- iOS: immersive iPhone Now Playing — compact track header, synced lyrics, artwork and queue, with pull-to-dismiss and a spatial transition from the mini player (zoom on iOS 18+, matched-geometry below). A new Settings → Appearance toggle switches between the immersive and classic layouts (immersive by default). macOS is unchanged. Thanks @miloquinn (#27).
- iOS：iPhone 沉浸式播放页——紧凑信息栏、同步歌词、封面与播放队列，支持下拉关闭以及从迷你播放器进入的空间转场（iOS 18+ 用 zoom，更低版本用 matched-geometry）。设置 → 外观新增开关可在沉浸式与经典布局间切换（默认沉浸式）。macOS 不变。感谢 @miloquinn（#27）。
- iOS 26: a Liquid Glass mini player rendered as the system `tabViewBottomAccessory` — it collapses into an inline layout together with the tab bar when the list scrolls down; iOS 16–25 keep the existing custom glass bar. Thanks @miloquinn (#27).
- iOS 26：迷你播放器改用系统 `tabViewBottomAccessory` 的液态玻璃样式——列表下滑时随 Tab Bar 收纳为行内样式；iOS 16–25 继续使用现有的自定义玻璃条。感谢 @miloquinn（#27）。

### Improved / 改进

- iOS: refined the compact track list — larger artwork and row height, clearer title/artist/duration hierarchy, track numbers hidden in compact layouts, and playback state shown over the artwork; Dynamic Type preserved. Thanks @miloquinn (#27).
- iOS：精修紧凑歌曲列表——更大的封面与行高、更清晰的标题/歌手/时长层级、紧凑布局隐藏序号、封面上显示播放状态；保留动态字体适配。感谢 @miloquinn（#27）。

## 0.3.5 - 2026-08-25

### Added / 新增

- Dock menu (right-click the Dock icon): play/pause, next, previous, shuffle, a repeat submenu, and the last six places playback started from — playlists, albums, artists, daily recommendations, cloud disk, the play-record list, heartbeat mode and personal FM. Picking one reloads it and plays; heartbeat mode and personal FM are regenerated rather than resumed, since neither is a fixed list. Thanks @XerWandeRer (#24).
- Dock 菜单（右键 Dock 图标）：播放/暂停、下一首、上一首、随机播放、循环模式子菜单，以及最近播放过的 6 个来源——歌单、专辑、歌手、每日推荐、音乐云盘、最近播放、心动模式、私人漫游。点击即重新载入并播放；心动模式与私人漫游会重新生成而非恢复原队列，因为它们本就不是固定歌单。感谢 @XerWandeRer（#24）。
- Romaji above Japanese lyrics (romaji / original / translation) on the full-screen now-playing lyrics and the side lyrics panel. Netease's hand-checked `romalrc` is used when present, otherwise an offline system transcription fills the gaps; Japanese-only, off by default (Settings → Appearance). Thanks @XerWandeRer (#25).
- 日文歌词上方显示罗马音（罗马音 / 原文 / 翻译），覆盖全屏播放页大歌词与右侧歌词面板。有网易云人工校对的 `romalrc` 时优先使用，缺失时用系统离线转写兜底；仅日文歌触发，默认关闭（设置 → 外观）。感谢 @XerWandeRer（#25）。

### Fixed / 修复

- macOS: the window no longer grows by the sidebar's width every time the immersive now-playing page is dismissed. The window minimum was a SwiftUI content constraint, so while the now-playing page collapsed the sidebar the whole 1020pt minimum landed on the detail column; restoring the sidebar then forced the window to 1248pt. The minimum is now reduced by the sidebar width while it is collapsed. Thanks @XerWandeRer (#23, the real fix for #19).
- macOS：退出沉浸式播放页时窗口不再每次都变宽一个侧边栏的宽度。窗口最小宽度原本是 SwiftUI 内容约束，播放页折叠侧边栏时 1020pt 下限全落在详情列上，恢复侧边栏后被撑到 1248pt；现在折叠期间会减去侧边栏宽度。感谢 @XerWandeRer（#23，真正修复 #19）。
- macOS: the immersive now-playing page no longer leaves a toolbar's worth of empty space at the top — the toolbar is hidden there but SwiftUI kept reserving its safe area, pushing the close button ~68pt down. The button insets are also even now (20pt both edges). Thanks @XerWandeRer (#24).
- macOS：沉浸式播放页顶部不再多出一个工具栏高度的空白——该页隐藏了工具栏，但 SwiftUI 仍为其保留安全区域，把收起按钮推到距顶部约 68pt；按钮四边间距也统一为 20pt。感谢 @XerWandeRer（#24）。

## 0.3.4 - 2026-08-25

### Fixed / 修复

- Now Playing screen was misaligned on iPhone whenever a track was playing — content and the top-right lyrics button spilled off the right edge. The transport-control row was a fixed-width `HStack`; with the like button present it summed to ~430pt, wider than any iPhone, so it overflowed and stretched the whole layout (and its corner overlays) past the screen edge. Controls now lay out in equal-width slots that fit any device, and the page is pinned to the screen width. (#22)
- 播放界面在有歌曲播放时于 iPhone 上错位——内容和右上角歌词按钮溢出到屏幕右侧之外。底部控制条原本是固定宽度的 `HStack`，加上「喜欢」按钮后总宽约 430pt、比任何 iPhone 都宽，于是溢出并把整个布局（含四角浮层）撑到屏幕之外。现在控制按钮按等宽均分排布，可适配任意机型，并将页面钉定到屏幕宽度。（#22）

## 0.3.3 - 2026-08-25

### Improved / 改进

- iOS 16–25 glass tab bar rebuilt to match Telegram's Liquid Glass bar 1:1 (studied from telegram-ios `TabBarComponent` / `LiquidLensView`): the selection is a bar-height capsule using Telegram's own faint tint — a subtle darkening in light, a subtle lightening in dark — instead of a bright chip, and unselected items use an 80%-black filled icon + 10pt label. The pill is now **interactive**: drag it and it tracks your finger, switching tabs live and settling with a spring on release; a tap slides it there.
- iOS 16–25 玻璃 Tab Bar 按 Telegram 的 Liquid Glass 栏 1:1 重制（参照 telegram-ios 的 `TabBarComponent` / `LiquidLensView`）：选中块改为与栏等高的胶囊、采用 Telegram 同款的淡淡着色（浅色下轻微压暗、深色下轻微提亮），不再是过亮的方块；未选中项用 80% 黑的填充图标 + 10pt 文字。选中滑块现在**可交互**：拖动它会跟随手指在标签间滑动、实时切换页面，松手后以弹簧动画归位；点按则滑动过去。

## 0.3.2 - 2026-08-25

### Fixed / 修复

- iOS in-app update no longer tries to "detect" TrollStore. The previous detection (via `canOpenURL` / `LSApplicationProxy`) gave false negatives — reporting "TrollStore not detected" on devices that clearly had it and had URL schemes enabled. Following Dopamine, the update sheet now always offers a one-tap **自动安装（TrollStore）** that fires `apple-magnifier://install?url=…` directly (`open` needs no scheme whitelisting), with a manual **下载 IPA** fallback for other sideloaders.
- iOS 应用内更新不再「检测」TrollStore。之前用 `canOpenURL` / `LSApplicationProxy` 检测会误判——明明装了巨魔、也开了 URL Scheme，却提示「未检测到 TrollStore」。参照 Dopamine，更新弹窗现在始终提供一键 **自动安装（TrollStore）**，直接唤起 `apple-magnifier://install?url=…`（`open` 无需 scheme 白名单），并保留 **下载 IPA** 手动侧载入口。

### Improved / 改进

- iOS 16–25 glass tab bar now matches the iOS 26 native Liquid Glass bar 1:1: a near-full-width frosted capsule, filled primary-colour icons (accent on the selected tab), and a subtle sliding lighter-glass pill — replacing the earlier bright, oversized chip and washed-out grey icons.
- iOS 16–25 玻璃 Tab Bar 现在与 iOS 26 原生 Liquid Glass 栏 1:1 对齐：接近满宽的磨砂胶囊、填充的主色图标（选中项为强调色）、低调滑动的浅玻璃选中块——取代之前过亮过大的方块与灰扁的图标。

## 0.3.1 - 2026-08-25

### Fixed / 修复

- iOS 16–25: removed the duplicate system tab bar that was showing behind the glass tab bar. The pre-26 layout no longer hosts a `TabView` (each tab is a persistent `NavigationStack` shown/hidden in place), so there is now exactly one tab bar.
- iOS 16–25：修复玻璃 Tab Bar 背后还叠着一个系统原生 Tab Bar 的问题。26 以下的布局不再使用 `TabView`（每个标签为常驻的 `NavigationStack`，就地显隐），现在只有一个 Tab Bar。

### Improved / 改进

- iOS 16–25 glass tab bar: the selected tab now sits on a brighter, dimensional glass chip — a Telegram-style continuous-rounded squircle with a specular highlight, hairline rim, and soft shadow — that clearly lifts off the bar, instead of the previous flat wash.
- iOS 16–25 玻璃 Tab Bar：选中项改为更明亮、有立体感的玻璃方块——Telegram 风格的连续圆角方块，带高光、细描边与柔和投影——明显浮于栏面，不再是之前扁平的一层。

## 0.2.8 - 2026-08-25

### Added / 新增

- AirPlay: the now-playing page (and the macOS player bar) gain a system route picker for sending audio to AirPlay / Bluetooth devices; playback is audio-only, so it routes sound instead of mirroring the screen (#20)
- AirPlay：播放页（及 macOS 播放条）新增系统输出设备选择器，可将音频投送到 AirPlay / 蓝牙设备；由于是纯音频播放，只路由声音而非镜像屏幕（#20）

## 0.3.0 - 2026-08-25

### Added / 新增

- iOS 16 support: the minimum iOS version is lowered from 17 to 16 (iPhone 8 / X and later). The Observation-based state layer was rewritten to classic `ObservableObject`, with the high-frequency playback position split into its own `PlaybackClock` so only the scrubbers and lyrics re-render per tick — everything else is unaffected. macOS behavior is unchanged.
- Liquid Glass tab bar on iOS: iOS 26+ uses the native glass tab bar; iOS 16–25 gets a Telegram-style simulated glass bar (blurred material capsule with an edge highlight, hairline rim, and soft shadow).
- iOS 16 支持：最低 iOS 版本从 17 降到 16（iPhone 8 / X 及之后机型）。基于 Observation 的状态层重写为经典 `ObservableObject`，并把高频播放进度拆到独立的 `PlaybackClock`，每秒跳动只重绘进度条与歌词，其余视图不受影响；macOS 行为不变。
- iOS 玻璃 Tab Bar：iOS 26+ 使用系统原生玻璃 Tab Bar；iOS 16–25 使用 Telegram 风格的仿制玻璃（材质模糊胶囊 + 边缘高光 + 细描边 + 柔和投影）。

### Improved / 改进

- Redesigned the phone-code login form (rounded card-style input rows) and added a notice that SMS login may be blocked by NetEase's risk control — QR sign-in is recommended.
- 重新设计手机验证码登录表单（圆角卡片式输入行），并提示短信登录可能被网易云风控拦截、推荐使用扫码登录。

## 0.2.7 - 2026-08-25

### Added / 新增

- iOS in-app auto-update for TrollStore devices (Dopamine-style): checks GitHub on launch and from Settings → About → Check for Updates, shows a circular download-progress ring, and hands the IPA to TrollStore via `apple-magnifier://install?url=` for one-tap install; plain sideloads fall back to opening the release page (README documents the TrollStore requirement)
- iOS 应用内自动更新（针对 TrollStore / 巨魔设备，参考 Dopamine）：启动时与「设置 → 关于 → 检查更新」查询 GitHub，带圆环下载进度，并通过 `apple-magnifier://install?url=` 移交 TrollStore 一键安装；普通侧载则降级为打开发布页（README 已注明仅限 TrollStore）

## 0.2.6 - 2026-08-25

### Fixed / 修复

- SMS login called endpoints that do not exist (`/sms/sendcode`, `/login/cellphone`); now uses the real ones from upstream — `/api/sms/captcha/sent` and `/api/w/login/cellphone` — with the required fields
- iOS: opening an album/artist from Collections misrouted (went back to Collections, showed the target only after going back) — library navigation is now fully value-based (#13)
- Gray-track unblocking was fully broken on iOS: the App Transport Security cleartext exception was set via a nonexistent build setting and never shipped, so the HTTP third-party sources were blocked; ATS now ships correctly and Kuwo/Kugou use HTTPS where possible (#15)
- The now-playing page merged shuffle and repeat into one button, making it impossible to turn shuffle on; they are now separate controls (#18)
- macOS: Home/Explore content no longer widens after closing the now-playing page (#19, contributed by @baisensenseng)
- 短信登录调用了不存在的接口（`/sms/sendcode`、`/login/cellphone`）；现改为上游实际使用的 `/api/sms/captcha/sent` 与 `/api/w/login/cellphone`，并带上必需字段
- iOS：从「我的收藏」点开专辑/歌手会路由错乱（先回到收藏页、返回后才显示目标）—— 音乐库导航现已全部改为值式路由（#13）
- iOS 灰色歌曲解锁完全失效：App Transport Security 明文例外被写成了不存在的构建设置、从未生效，导致 HTTP 第三方音源被拦；现 ATS 正确打包，酷我 / 酷狗尽量走 HTTPS（#15）
- 播放页把随机和循环合并成了一个按钮，导致无法开启随机播放；现拆为两个独立控制（#18）
- macOS：关闭播放页后首页/精选内容不再变宽（#19，由 @baisensenseng 贡献）

## 0.2.5 - 2026-08-23

### Added / 新增

- Phone number + SMS code login, alongside QR (single-device iOS users no longer need a second phone) (#10)
- QR login survives app switching: polling tolerates background network errors and resumes when you return — screenshot the QR, scan it from your photo library in the NetEase app, come back (#10)
- iOS: Settings → About → Check for Updates looks up the latest GitHub release and links to it; README documents sideload install and update (#9)
- 手机号 + 短信验证码登录，与扫码并列（iOS 单设备用户不再需要第二台手机）（#10）
- 扫码登录支持切换 App：轮询容忍后台断网并在回到前台时续上 —— 截图二维码、去网易云 App 相册识别、再回来即可（#10）
- iOS：设置 → 关于 → 检查更新 会查询 GitHub 最新版本并给出下载链接；README 补充侧载安装与更新说明（#9）

### Fixed / 修复

- The last song of a list (e.g. Daily Recommendations) could be hidden behind the player bar; pages now reserve the clearance explicitly instead of relying on safe-area padding, which was unreliable inside navigation stacks (#12)
- Hovering the feature cards / shelf cards on Home no longer clips the enlarged card at the top and bottom (#11)
- 列表最后一首（如每日推荐）可能被播放条遮住的问题；页面改为显式预留净空，不再依赖导航栈内不可靠的安全区内边距（#12）
- 首页功能卡片 / 货架卡片 hover 放大时上下不再被裁切（#11）

## 0.2.4 - 2026-08-23

### Improved / 改进

- The iOS deployment target is lowered from 18.0 to 17.0 (iPhone XS and later); iOS 18-only APIs now have iOS 17 fallbacks. iOS 16 is not feasible — the app's state layer is built on the Observation framework, which requires iOS 17
- iOS 最低系统要求从 18.0 降至 17.0（iPhone XS 及之后机型均可安装）；iOS 18 专属 API 已补 iOS 17 回退。iOS 16 不可行 —— 应用状态层基于 Observation 框架，其最低要求即 iOS 17

## 0.2.3 - 2026-08-22

### Fixed / 修复

- iOS playback now resumes automatically after audio interruptions (phone calls, WeChat voice messages) end; playback also pauses when headphones are unplugged
- The artwork was clipped in iPhone landscape on the now-playing page; it now scales to the display height
- Lock-screen artwork is now served at 1024px so the tap-to-fullscreen presentation engages
- iOS 音频被打断（来电、微信语音等）结束后现在会自动恢复播放；拔出耳机时自动暂停
- iPhone 横屏下播放页封面显示不全的问题；封面现随屏幕高度自适应缩放
- 锁屏封面改为 1024px 高清图，点按全屏展示可正常触发

### Added / 新增

- The compact now-playing page fills the gap between the artwork and the controls with three auto-scrolling synced lyric lines; tap them (or the top-right button) for the full lyrics page
- 紧凑播放页在封面与控制键之间新增三行自动滚动的同步歌词，点击歌词（或右上角按钮）进入全屏歌词页

## 0.2.2 - 2026-08-22

### Fixed / 修复

- The iOS app icon never showed — the icon set contained no image; the gold-spiral icon is now rendered from the shared artwork with the same composition as macOS
- The iOS Home Screen name showed "KiteIOS" (`PRODUCT_DISPLAY_NAME` is not a real build setting); it now displays "Kite" via `CFBundleDisplayName`
- iOS 图标一直不显示的问题（图标集里没有任何图片）；现从共享素材按 macOS 相同构图渲染金色旋涡图标
- iOS 主屏名称显示为「KiteIOS」的问题（`PRODUCT_DISPLAY_NAME` 并非有效构建设置）；现通过 `CFBundleDisplayName` 显示为「Kite」

### Improved / 改进

- The iOS bundle identifier is now `sb.moe.Kite`, distinct from the macOS app (`im.missuo.Kite` stays unchanged so Sparkle updates keep working)
- iOS 的 bundle ID 改为 `sb.moe.Kite`，与 macOS 区分（macOS 保持 `im.missuo.Kite` 不变，确保 Sparkle 升级不受影响）

## 0.2.1 - 2026-08-22

### Added / 新增

- Now Playing gains a like command: the hearted state syncs with the app and can be toggled from CarPlay / Control Center contexts
- 系统 Now Playing 接入「喜欢」：红心状态与 App 内双向同步，可在 CarPlay / 控制中心相关场景切换

### Fixed / 修复

- iOS audio stopped when the app left the foreground: `INFOPLIST_KEY_UIBackgroundModes` is not a real build setting and was silently ignored, so the built Info.plist had no background-audio declaration; it now comes from a partial Info.plist merged into the generated one
- iOS 应用退到后台后音频停止的问题：`INFOPLIST_KEY_UIBackgroundModes` 并非有效构建设置、被静默忽略，构建产物缺少后台音频声明；现改由部分 Info.plist 与自动生成内容合并提供

## 0.2.0 - 2026-08-21

### Added / 新增

- iOS and iPadOS support: cross-platform core (KiteCore), adaptive layouts for compact and regular widths, and an `ios/` app workspace (#5, contributed by @MikeChongCan)
- Every release now ships an unsigned iOS IPA alongside the macOS build (sideload with your own signing)
- The macOS build is now Universal 2 — Intel Macs are supported (#7)
- iOS 与 iPadOS 支持：跨平台核心（KiteCore）、紧凑/常规宽度自适应布局，以及 `ios/` 应用工程（#5，由 @MikeChongCan 贡献）
- 每次发版现在会同时附带无签名的 iOS IPA（自行签名侧载）
- macOS 构建改为 Universal 2，支持 Intel Mac（#7）

### Fixed / 修复

- Toolbar availability check missed the iOS clause, breaking the iOS build against the iOS 18 target
- Player bar's bottom fade no longer bleeds over the sidebar's corner
- The iOS app-shell Xcode project was silently excluded by .gitignore; it is now reconstructed via XcodeGen (`ios/project.yml`) and checked in, with the missing launch-screen key added so the app no longer letterboxes
- The sidebar divider's resize cursor no longer leaks onto the immersive now-playing page (#6)
- 工具栏可用性判断缺少 iOS 条件，导致 iOS 18 目标编译失败的问题
- 播放条底部渐变不再溢出覆盖侧边栏底角
- iOS app 壳工程曾被 .gitignore 静默排除；现改由 XcodeGen（`ios/project.yml`）生成并入库，并补上缺失的启动屏声明，App 不再上下黑边
- 侧边栏分隔条的拖拽光标不再泄漏到沉浸播放页上（#6）

### Improved / 改进

- Player chrome clearance is now derived from shared layout constants instead of scattered magic numbers
- The Home page no longer shows a sign-in card for anonymous users; the login entry lives only in the sidebar / 我的 tab
- 播放条净空高度改由共享布局常量推导，替代分散的魔数
- 未登录时首页不再显示登录卡片，登录入口仅保留在侧边栏 / 「我的」中

## 0.1.9 - 2026-08-17

### Fixed / 修复

- Scrolling long playlists could loop endlessly around the middle and never reach the bottom — caused by nested lazy stacks fighting over height estimation; list pages now use a plain outer container with lazy rows and fixed row heights (#3)
- The player bar and lyrics/queue panels now persist across page navigation instead of re-attaching per page (#4, contributed by @sld272)
- 长歌单滚动到中部时可能无限循环、无法到达底部的问题 —— 嵌套懒加载容器的高度估算互相干扰所致；列表页改为普通外层容器 + 懒加载行 + 固定行高（#3）
- 播放条与歌词/队列面板改为跨页面持久化，不再随页面切换重新挂载（#4，由 @sld272 贡献）

## 0.1.8 - 2026-08-17

### Added / 新增

- Desktop lyrics (LyricsX-style): a floating, always-on-top lyric line with translation, toggled from the player bar or Settings; draggable with center snapping, position persisted, excluded from screenshots, visible across all Spaces and full-screen apps
- 桌面歌词（LyricsX 风格）：悬浮置顶显示当前歌词与翻译，播放条或设置中开关；可拖动（带中线磁吸）、位置持久化、不出现在截图中、所有空间与全屏应用上可见

## 0.1.7 - 2026-08-16

### Fixed / 修复

- The like button in the player bar never actually rendered — the marquee title column pushed it out of the fixed-width section; it now always shows whenever a track is loaded
- 播放条的红心按钮此前从未真正显示（跑马灯标题列把它挤出了固定宽度区域）；现在只要有歌曲加载就始终显示

### Improved / 改进

- Release notes are now structured by change category with English and Chinese stacked under each section (GitHub Releases and Sparkle update notes)
- 更新说明改为按变更分类组织，每节内英文在上、中文在下（GitHub Release 与 Sparkle 更新弹窗同步生效）

## 0.1.6 - 2026-10-25
### Added / 新增
- Added Traditional Chinese localization
- 新增繁体中文界面
  
## 0.1.5 - 2026-08-16

### Added / 新增

- Radar Playlists section on Home (Personal Radar / Chinese / Western / Japanese — personalized per account)
- English localization; the app follows the system language
- 首页「雷达歌单」专区（私人雷达 / 华语 / 欧美 / 日系，按账号个性化生成）
- 英文界面，App 跟随系统语言

### Fixed / 修复

- Cloud Disk always showed "no songs" — the real API nests song data under `privateCloud`/`simpleSong` and serves numeric quota fields, which broke decoding
- 音乐云盘始终显示「没有歌曲」的问题（真实接口把歌曲数据嵌在 `privateCloud`/`simpleSong` 里、容量字段为数字，导致解码失败）

## 0.1.4 - 2026-08-16

### Fixed / 修复

- New accounts (or accounts with little listening history) got a raw decoding error on the Daily Recommendations page because the API returns `data: null`; related endpoints (Personal FM, Heartbeat Mode, Cloud Disk) hardened the same way
- 新账号或听歌历史不足时，每日推荐接口返回空数据（`data: null`）导致页面报「数据解析失败」的问题；相关接口（私人漫游、心动模式、云盘）同步加固

### Improved / 改进

- Daily Recommendations now shows a friendly empty state, and decoding errors no longer surface raw error details to the user
- 每日推荐无数据时显示友好的空状态提示；解析错误不再向用户展示原始错误详情

## 0.1.3 - 2026-08-16

### Fixed / 修复

- "Play All" on a playlist failed silently (and the player bar never appeared) when every track was gray; it now matches the track list behavior and keeps gray tracks when unblocking is enabled (#1)
- 歌单「播放全部」在整单灰色歌曲时静默失败、播放条不出现的问题（现在与列表行为一致，解锁开启时保留灰色歌曲）（#1）

### Improved / 改进

- The player bar is now always visible with a placeholder idle state, removing the first-play layout jump (#1)
- 播放条改为常驻：未播放时显示占位状态，消除首次播放时的布局跳动，也不再遮挡列表底部（#1）

## 0.1.2 - 2026-08-16

### Improved / 改进

- The window toolbar (sidebar toggle, page title, search field) is hidden while the immersive now-playing page is open
- Tightened the sidebar's leading insets for a more compact navigation and playlist list
- 沉浸播放页打开时隐藏窗口工具栏（侧边栏折叠按钮、页面标题与搜索框不再露出）
- 收紧侧边栏行的左侧留白，导航与歌单列表更紧凑

## 0.1.1 - 2026-08-16

### Fixed / 修复

- Switching back to Home from other pages jittered the sidebar and flashed skeletons (Home and Explore page state is now kept across sidebar switches, no reloading)
- 从每日推荐等页面切回推荐时，侧边栏抖动、首页闪骨架屏的问题（首页与精选的页面状态现在跨切换保留，不再重复加载）

## 0.1.0 - 2026-08-16

### Added / 新增

- First public release
- QR code login with locally persisted, auto-refreshed cookies
- Home: daily recommendations, Personal FM, Heartbeat Mode, recommended playlists, charts, new albums, recommended artists
- Explore: category playlists with infinite scrolling
- Playback: Standard to Hi-Res quality, shuffle / repeat, play queue, gray track detection with third-party source unblocking
- Immersive now-playing page: artwork-tinted gradient backdrop with large synced lyrics
- Library: liked songs, playlists, albums, artists, recently played, cloud disk
- Search: aggregate / songs / artists / albums / playlists
- System integration: media keys, Control Center Now Playing, scrobbling
- Built-in Sparkle automatic updates
- 首个公开版本
- 扫码登录，Cookie 本地持久化、自动续期
- 推荐页：每日推荐、私人漫游、心动模式、推荐歌单、排行榜、新碟上架、推荐歌手
- 精选页：分类歌单无限滚动
- 播放：标准 ~ Hi-Res 音质、随机 / 循环、播放队列、灰色歌曲识别与第三方音源解锁
- 沉浸播放页：封面取色渐变背景、大字同步歌词
- 音乐库：喜欢的音乐、歌单、专辑、歌手、最近播放、音乐云盘
- 搜索：综合 / 单曲 / 歌手 / 专辑 / 歌单
- 系统集成：媒体键、控制中心 Now Playing、听歌打卡
- 内置 Sparkle 自动更新
