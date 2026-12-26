# Pinely 安卓第三阶段审计（子任务 E）

审计时间：2026-12-26（第三阶段并行子任务进行中，行号为审计时快照，
并行任务落码后行号会漂移；结论以文件+符号名为准）。
范围：`android/app/src/main/java` 全部 Kotlin + `app/build.gradle.kts`，
对照 iOS `Sources/Kite` 原文。只写本地，未推送、未构建。

## 1. 赞赏码打包（已落地）

- `app/build.gradle.kts` 新增 `copySupportQr`（照 `copyPinelyIcon` 形状）：
  构建时从仓库已有路径复制
  `../ios/KiteIOS/Assets.xcassets/SupportWeChat.imageset/support-wechat.jpg` 与
  `SupportUSDT.imageset/support-usdt-tron.jpg` 到
  `build/generated/pinelySupportAssets/`，`preBuild` 依赖它，
  `sourceSets.main.assets.directories` 注册该目录。二进制图片没有进
  `android/` 目录，连接器推送不受影响。
- 支持/赞赏页（`ui/pages/SettingsPage.kt` 的 `SupportAuthorPage`）按用户
  截图顺序：分段选择 微信 | 支付宝 | USDT（默认微信）→ 小字
  「Pinely 开源免费。如果它对你有帮助，欢迎自愿赞赏，支持后续开发。」→
  二维码大图白卡（300dp，圆角 12）→「保存到相册」按钮 → 渠道小字
  （微信「微信扫一扫赞赏，长按图片可保存到相册」/ USDT
  「USDT (TRON) 扫一扫，长按图片可保存到相册」，均为 iOS 原文）。
- 保存到相册走 MediaStore（`Pictures/Pinely`，API 29+ `IS_PENDING`，
  免权限）；长按图片弹菜单可保存/分享（分享走 FileProvider +
  `ACTION_SEND`，`file_paths.xml` 已有 cache-path）。USDT 收款地址 +
  复制地址 +「仅支持接收 TRON 资产」保留（iOS 原文）。
- 支付宝页不变：后端下发当前口令（`FeedbackBackend.fetchAlipayCode`）+
  「复制当前口令」+ 提交自己口令 + mailto 兜底。
- 资产缺失时卡片显示加载失败文案，不假造二维码。
- 注意：minSdk 26，API 26–28 保存到相册需要 `WRITE_EXTERNAL_STORAGE`
  （Manifest 未声明，只有 READ maxSdk 32），这部分机型保存会失败并提示
  长按分享后再保存；API 29+ 正常。要不要给 26–28 加权限声明请主任务定
  （Manifest 不在本子任务所有权内）。

## 2. 占位 / TODO / 未接通 / 假数据 / 假开关

### 2.1 TODO/FIXME
全仓 grep 无 TODO/FIXME。`placeholder` 命中均为输入框 hint 或封面渐变
占位（`Components.kt` placeholderGradients），非假数据。

### 2.2 未接通（诚实报错，非假成功；逐个列）
| 位置 | 内容 | 判断 |
|---|---|---|
| `data/qq/QQPlatformClientImpl.kt:180,185` | QQ 收藏写入/取消未接通（iOS 无此接口形状） | 待真机验证协议，保留 |
| `data/netease/Roaming.kt:434` + `RoamingMode.Qq`（约 93 行注释） | QQ 漫游 placeholder，provider 缺失抛 NotConnected | 漫游只有网易云/汽水两源（iOS 同），QQ 模式是死代码，建议删或接通 |
| `ui/PinelyApp.kt:408,543,1677,1684,2206,2214` | 平台 client 缺失时「%@暂未接通」兜底 | 防御性兜底，三平台 client 均已注册时不触发 |
| `ui/pages/LibraryPages.kt:187,3673` | 同上兜底 | 同上 |
| `data/FeedbackBackend.kt:36` | `DEFAULT_BASE_URL = https://pinely-feedback.example.workers.dev` 占位域名 | **真占位**：后端未部署前反馈/口令全走 mailto 兜底，支付宝当前口令取不到。部署后改真实域名 |
| ~~`ui/pages/PlayerExtras.kt`「插件音源切换待接通」~~ | 审计期间并行任务已接通，文案已消失 | 已解决 |
| `data/qq/QQPlayReporter.kt:254` 注释 | QIMEI not implemented（QIMEI36 空） | QQ 上报可能被风控，待真机验证 |
| `ui/pages/BrowsePages.kt` 头注释 | 数据层缺口：QQ 无歌单分类端点（用精选分类名走 QQ 搜索，真实数据）、汽水无场景歌单端点（搜索货架替代）、网易云无 topPlaylists（精选只有全部/推荐歌单） | 诚实降级非假数据，但与 iOS 精选/场景不完全一致 |

### 2.3 假开关（设置项无消费方）
逐项核对 `AppSettings` 全部属性的消费方（审计期间并行任务已接通：
语言 I18n、锁屏歌词 PlayerEngine、横屏封面流 LibraryPages、主界面环境色
AmbientBackground、音频缓存上限 AudioCacheLimit）。仍无消费方的：
| 设置项 | UI 位置 | 状态 |
|---|---|---|
| 点击封面打开专辑 `openAlbumOnArtworkClick` | SettingsPage 外观区 | 只持久化，播放页封面点击不读它 → 假开关 |
| 日文歌词读音 `lyricsAnnotation`（罗马音/汉字读音） | SettingsPage 外观区 | 歌词渲染不读它，无读音生成 → 假开关 |
| 插件音源优先级 `pluginSourcePriority` | 无 UI（PluginsPage 只有未用 import:47） | 死代码；要么在插件/音源页加 UI 并让 AudioSourceScheduler 读，要么删。未用 import 只是警告 |
| `hasSeenOnboarding` | 无 UI | 新手引导不读它，首启不自动弹引导（与 iOS 行为差异待核） |

其余设置项（灰色解锁、常用音乐软件、主题、播放页模式、语言、会员标识、
流光背景、歌词翻译、逐字歌词、环境色+强度、自动检查更新、插件音源开关、
音频缓存开关/自动/上限、音质）均有真实消费方。

### 2.4 假数据
未发现编造的歌单/歌曲/榜单数据；货架与精选走真实接口（见 2.2
BrowsePages 缺口说明）。封面缺失用渐变占位、头像缺失用占位图，属正常
降级。`SodaPlatformClientImpl` 账号 profile placeholder、
`QQMusicApi` 头像 placeholder 为接口无数据时的兜底展示。

## 3. 错误提示英文原文外露

已小修（本子任务直接改）：
- `data/NeteaseRepository.kt`：`NetEase returned no …` /
  `No playable source found` / `Unable to build … request` /
  `Release check HTTP …` / `Unblock provider HTTP …` 全部改中文
  （保留 `HTTP $status` 子串，`execute()` 的重试判断靠它匹配
  `HTTP 408/429/5xx`）。网易云 HTTP 错误不再拼响应体原文。
- `data/plugins/PluginRuntime.kt`：`Plugin timed out` 等 10 处改中文
  （无字符串匹配依赖；`PluginPrelude.kt` JS 侧英文 Error 未改，
  它经插件错误通道上报，见下）。
- `data/soda/SodaHttp.kt:186,203`：不再拼 `e.message`（UnknownHost/
  timeout 英文原文），改「汽水音乐请求失败，请检查网络后重试」。

仍外露或可能外露（只报告，文件在并行任务手里或需主任务定）：
- `ui/pages/PluginsPage.kt:252`：插件导入失败 `errorMessage = it.message`
  直达界面，文件读取/解析异常可能是英文。建议映射人话。
- `ui/pages/LibraryPages.kt:2821`（审计时）：本地歌单导入
  `message(error.message ?: …)`，JSON 解析异常英文可能外露。
- `data/netease/Downloads.kt:193`：下载失败 `errorMessage = error.message`，
  网络异常英文可能进下载列表。
- `data/netease/Roaming.kt:450`：漫游 `errorMessage = lastError.message`。
- `data/soda/SodaPcLogin.kt:68`、`QQQRLogin.kt:73`：登录失败拼
  `e.message`，可能带英文。
- `data/plugins/PluginHostFetch.kt:54,213,232` 与 `PluginPrelude.kt`
  JS Error：回给插件脚本的错误通道，插件再上报时可能外露；属协议层，
  改动需谨慎，只报告。
- `playback/PlayerEngine.kt:113,137,277`：拼 ExoPlayer 英文 message，
  但消费方 `PinelyApp` onError 只打日志、界面显示固定中文
  「这首歌暂时播不了，已为你跳过」→ 不算外露。
- `ui/pages/AccountsLoginPages.kt:558,562`：`error("unreadable")` 内部
  哨兵，界面是中文提示 → 不算外露。
- `PinelyApp.humanError` 已把多数界面错误收敛为中文兜底，好。

## 4. 配色违规

规则：黑白随深浅；蓝只限例外（版本更新弹窗、底栏选中、我的页已下载/
资料库、漫游开始/暂停、账号切换添加账号、播放页底部互动激活、QQ 扫码
重试图标、去插件页安装）；爱心红；开关绿（0xFF34C759）。

- 开关：`PageKit.PageSwitchRow` 与 `PluginsPage.GreenSwitch` 均为绿轨
  白钮 ✓。全仓只有这两处 Switch 实现。
- 爱心：收藏爱心激活态均为 `FavoriteRed`（Components TrackRow、
  PlayerExtras、ImmersivePlayer HeartIcon、LibraryPages、PinelyApp
  我喜欢的音乐红字红心）✓；未激活灰/白描边正常。评论点赞数旁小爱心
  灰色（LibraryPages 约 2706 行）是计数图标非收藏态，可接受。
  账号页删除类红色用 FavoriteRed ✓（规则定红色）。
- 蓝例外逐处核对均合规：更新弹窗下载（PinelyApp）、漫游按钮
  （PinelyApp）、资料库/已下载图标（PinelyApp/LibraryPages）、底栏+
  搜索圆钮选中（PinelyApp）、添加账号（AccountsLoginPages）、
  去插件页安装（PluginsPage）、播放页歌词/队列激活
  （PlayerExtras/ImmersivePlayer）。
- **违规一处**：`ui/pages/LibraryPages.kt` 约 1885 行「本地歌单」badge
  蓝字蓝底（`SpecifiedBlue` + 0.12 alpha 底），不在蓝例外清单内，
  应改黑白（onSurfaceVariant + surfaceVariant 底，同文件 SourceBadge
  就是这个配色）。LibraryPages 在并行任务手里，只报告未改。
- 封面渐变占位（Components placeholderGradients，含紫/粉/蓝绿）是无
  封面时的装饰渐变，非 UI 强调色；漫游紫渐变、VIP 金为 iOS 原有
  品牌色。是否保留请主任务确认，审计不判违规。
- 删除类红色多处硬编码 `0xFFFF3B30`（SettingsPage/LibraryPages/
  RunLogPage）与 FavoriteRed（0xFFFF2D55）色值不统一，视觉接近；
  建议统一走主题 error 或 FavoriteRed，只报告。

## 5. 设置与 iOS 对齐

- iCloud：安卓设置无 iCloud section，新手引导 iCloud 页已删；
  grep `icloud` 只剩注释 ✓。同步类小字（设备间接续/同步登录）随
  iCloud 功能整体缺失，见第 6 节。
- 版本无小字：设置主页「Pinely + 版本号」行无 caption ✓。
  但关于页版本号下有小字「测试版功能可能不稳定，欢迎反馈问题；
  正式版版本号以应用内显示为准」（SettingsPage 约 1027 行）——这行是
  **iOS 原文**（`AboutView.swift:44`）。与「版本下小字已删」的说法
  冲突：按 iOS 小字一字不落应保留，按用户新规矩应删。只报告，请
  主任务向用户确认指的是设置主页（已无）还是关于页这行。
- 设置顺序/分组与 iOS SettingsView 对齐（播放/音源/外观/存储/更新/
  通用/关于/联系作者）；macOS 专属（AutoMix/桌面歌词/快捷键/输出
  设备）未假造开关 ✓。桌面歌词小字「在屏幕上悬浮显示当前歌词…」
  随功能缺失（iOS 该项在设置页，安卓无悬浮歌词实现，见 6 节）。
- 检查更新 caption 已适配 APK（见 6 节多余小字）。

## 6. iOS 小字逐页核对

方法：抽 iOS 全部 footer/caption/footnote/secondary 小字（72 条去重）
与安卓字符串比对（拼接字符串按合并后核对）；反向抽安卓
PageCaption/InCardCaption 与 iOS 比对。

### 6.1 安卓缺失的 iOS 小字（非平台专属，应补）
| iOS 原文 | iOS 位置 | 安卓现状 |
|---|---|---|
| 网易云 / QQ音乐 / 汽水音乐扫码登录 | AccountSwitcherView:337、LibraryView:186 | 账号页/我的页无此 caption |
| 长按拖动可以排序：遇到灰度歌曲时，会按这里排的顺序依次试每个音源能不能播放，排越前越先试 | AudioSourcesView:42 | PluginsPage 音源页故意删（安卓用上下按钮排序，长按文案不实）；但按新规矩一字不落——要么安卓改长按拖动排序，要么经用户确认适配文案。只报告 |
| 把这台设备上的本机听歌记录导出成备份文件，换设备后在新设备导入即可合并；重复导入同一文件不会重复计算。 | ListeningReportView:95 | 听歌报告导出/导入处无此 footer |
| 登录态只保存在本机钥匙串，不会上传，也不会提供给插件 | LoginCenterView:43 | 平台账号页无此 footer（钥匙串可适配为本机，但原文缺失） |
| 使用 QQ 扫码登录，用于解析会员歌曲；登录态只保存在本机钥匙串，不会上传，也不会提供给插件 | PlatformAccountsView:73 | QQ 扫码页只有「使用 QQ 扫码登录 QQ音乐」，缺后半句 |
| 还没有插件平台 | PlatformAccountsView:106 | 插件平台空态文案不同（「还没有插件」） |
| 还没有启用支持搜索的插件平台 | PlatformViews:353 | 聚合搜索插件平台空态缺失 |
| 探索海量华语流行与经典音乐 | SearchView:230 | 搜索页空态缺此小字 |
| 播放队列是空的 | IOSPlaybackQueueView:35 | 队列空态文案待核（grep 无此原文） |
| 歌词加载中… | Panels:93 | 歌词加载态无此原文 |
| 正在加载歌单，搜索结果会继续更新… / 歌单未完整加载，搜索结果可能不完整 | PlaylistDetailView:313,336 | 歌单详情加载态缺失（功能是否支持增量加载待核） |
| 正在同步QQ音乐歌单… / 正在同步汽水音乐歌单… | LocalPlaylistsView:279,310 | 同步状态小字缺失 |
| 还没有本地歌单，在下面新建一个 | LocalPlaylistsView:1499 | 本地歌单空态只有聚合歌单版文案 |

已确认保留原文的（抽查）：设置页全部 caption（无版权…/流光/罗马音/
自动检查更新）、音源页其余 4 条 caption、听歌报告时长估算 2 条
（LibraryPages 拼接保留）、本地聚合歌单空态、关于页 3 条、支持页
开源免费/微信/USDT/TRON/复制地址、存储空间 caption。

### 6.2 平台专属已适配/删除（合规）
- TrollStore/IPA/文件 App 相关 5 条（IOSUpdater、SettingsView:282）：
  安卓改 APK caption（见 6.3），合规。
- iCloud 同步 3 条（SyncSettingsSection、SyncedLoginButtons）：功能
  整体删除，合规。
- AutoMix 4 条（AutoMixSettingsSection）：macOS/iOS 专属功能安卓未做，
  随功能缺失；若安卓要做 AutoMix 需连小字一起补。
- 桌面歌词「在屏幕上悬浮显示当前歌词，可拖动调整位置」
  （SettingsView:211）：安卓无悬浮歌词，属功能缺失非文案问题。
- AirPlay 小字（RoutePickerButton:206）：平台专属，删除合规。
- 「iPhone 横屏时在资料库以封面流浏览歌单」→ 安卓「横屏时在资料库
  以封面流浏览歌单」（删 iPhone），适配合规。
- 「使用网易云音乐 App 扫码登录」→ 安卓「用网易云音乐 App 扫码
  登录」，一字之差，建议改回原文。
- 支付宝 footer「口令会通过免费后端转发到作者邮箱…」→ 安卓「口令会
  通过 Pinely 后端转发到作者邮箱…」（后端已换自建），适配合理，
  但与一字不落冲突，标注待用户确认。
- Bug 反馈 .ips footer（SupportAuthorView:351）：安卓故意删
  （.ips 是 iOS 分析日志），平台专属删除合规；但后半句「提交时将
  自动附带手机型号…绝不包含密码、令牌或聊天隐私」安卓只保留了
  自加的「提交时自动带上，不用手填。」隐私承诺小字丢失，建议补回
  适配版。

### 6.3 安卓自加小字（iOS 没有）
| 安卓小字 | 位置 | 判断 |
|---|---|---|
| 有新版本时可下载 APK 安装更新，登录状态与设置保留 | SettingsPage 约 545 行 | 替代 TrollStore caption 的平台适配，保留 |
| 提交时自动带上，不用手填。 | SettingsPage 约 1766 行 | 自加；且替代了 iOS 隐私承诺句（见 6.2），建议换回适配版原文 |
| 邮件兜底带不了附件，已选的附件请在邮箱里手动添加。 | SettingsPage 约 1996 行 | 安卓 mailto 兜底专属说明，功能性文案，保留待确认 |
| 赞赏码图片加载失败… / 保存失败… / 分享失败…（本子任务新增） | SettingsPage 支持页 | 错误提示非 caption，保留 |
| 其余 PageCaption/InCardCaption（27 条） | 全仓 | 均能在 iOS 找到原文 ✓ |

错误 toast/空态文案大量为安卓自拟（如「没搜到，换个关键词试试」），
不属 caption 口径，未逐条列；如需一字不落扩到全部 UI 文案需另开任务。

## 7. 编译风险

- 本子任务改动：`app/build.gradle.kts`（Copy 任务 + assets 注册，
  形状同已验证的 copyPinelyIcon；风险：CI 仓库布局必须含
  `ios/KiteIOS/Assets.xcassets/...` 两图，本地已确认存在；
  Copy 源缺失时 Gradle 会静默产出空目录而非报错，届时支持页走
  加载失败文案——建议主任务构建后核对 APK 内 assets 有两图）、
  `SettingsPage.kt` 支持页（新增 import 均为标准库/AndroidX core，
  FileProvider 已是 core-ktx 依赖；`t()` 为普通函数非 @Composable，
  非组合作用域调用合法；combinedClickable 需
  ExperimentalFoundationApi，已 OptIn）、
  `NeteaseRepository.kt`/`PluginRuntime.kt`/`SodaHttp.kt` 纯字符串
  替换，无签名变化。
- 未构建验证（任务要求只写本地不构建）；并行子任务同时改
  SettingsPage/PinelyApp/LibraryPages 等，合并后必须完整构建一次。
- 已知警告级：PluginsPage 未用 import PluginSourcePriority。
