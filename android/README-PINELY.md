# Pinely Android

基于 iOS Pinely v0.1.7 正式版制作的安卓版。当前版本：**0.1.1-Beta1**（测试版）。

- applicationId：`sb.moe.pinely`（iOS 为 `sb.moe.kite`，故意区分；namespace 仍为上游 `dev.yuxinqiao.kumone`，勿改，UniFFI 绑定依赖它）
- 技术栈：Kotlin + Jetpack Compose + Media3，网易云协议走上游 Rust 核心（UniFFI）
- 构建：本地无 Java 时靠 GitHub Actions `android-release.yml`（手动触发，version 默认 `0.1.1-Beta1`），产物为 debug 签名 APK，发布到 `android-v<version>` Release

## Beta1 已实现

- 五 tab 界面（推荐/精选/漫游/搜索/我的）按 iOS 版复刻，深浅模式跟随系统，黑白强调、收藏红心、蓝色例外照 iOS 规则
- 迷你播放条 + 全屏播放页（封面/歌词高亮滚动/进度/循环随机/队列/音源徽章）
- 网易云：扫码登录、每日推荐、推荐/精选歌单、歌单详情、搜索、取链播放（含 pyncmd/酷我/酷狗解灰兜底）、歌词、我的歌单
- 播放核心：队列、切歌、后台播放、通知栏（MediaSession）、失败自动跳歌
- 本地状态：收藏、最近播放、队列快照、常用音乐软件、查看音源排序/开关、三平台账号槽位与长按编辑昵称（本地存储）

## Beta1 未接通（UI 内有明确标注，不假装可用）

- QQ音乐：扫码登录、搜索、取链、会员标识、听歌上报（`data/PlatformClients.kt` 的 `QQMusicClient` 为接口骨架）
- 汽水音乐：PC 扫码登录、搜索、整曲取链与 PlayAuth 解密、歌词、上报（`SodaMusicClient` 为接口骨架）
- 插件 JS 运行时（lx 协议）：查看音源只保留列表与本地开关/排序状态
- 漫游引擎、下载/离线、听歌报告、本地聚合歌单、评论、Cover Flow

后续 Beta 逐项移植，最终目标与 iOS v0.1.7 功能一致。
