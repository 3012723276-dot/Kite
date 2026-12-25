<div align="right">

[English](README.md) | **简体中文**

</div>

<div align="center">

<img src="docs/icon.png" width="140" alt="Pinely" />

# Pinely

### 松下听歌

**网易云音乐、QQ音乐、汽水音乐，一个软件听完。**

Pinely 是为 iPhone 和 iPad 写的原生 SwiftUI 音乐客户端。三个平台的账号可以同时登录，歌单、我喜欢的音乐、搜索、漫游和听歌报告都收在一起——不用再为了听一首歌，在三个软件之间来回跳。

[![Platform](https://img.shields.io/badge/platform-iOS%2016%2B-blue?logo=apple)](#安装)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)](Package.swift)
[![License](https://img.shields.io/badge/license-LGPL--3.0--only-orange)](LICENSE)

</div>

---

## 名字由来

图标是米白底上的一棵松树，黑色粗线条，一笔一笔勾出来。松树四季常青，不吵不闹；坐在树下放一首歌，一天的烦躁就慢慢安静下来。

**Pinely** 就是这个意思：松下听歌。

Pinely 原名 Kite。

## 它能做什么

### 三个账号，一个软件

- 网易云音乐、QQ音乐、汽水音乐**同时登录**，互不干扰
- 网易云音乐：扫码登录 / 手机验证码
- QQ音乐：QQ 扫码 / 微信扫码
- 汽水音乐：抖音扫码 / 汽水扫码 / 网页登录
- 「我的」页顶部可切换当前账号，各平台账号和会员标识一目了然
- 登录态分开存在系统钥匙串里，不经过任何第三方服务器

### 找歌不用换软件

- 聚合搜索一次搜遍三个平台，也可以只搜某一个平台
- 三个平台都有**综合 / 单曲 / 歌手 / 专辑 / 歌单**分类，综合页带歌手、专辑、歌单货架
- 插件音源也能一起搜

### 播放源和音质，按平台自己的规矩来

- 播放页可切换**播放源**：同一首歌，换个平台继续听，后续歌曲也跟着走
- 音质用各平台自己的档位，不套模板：
  - 网易云音乐：标准 / 较高 / 极高 / 无损 / Hi-Res
  - QQ音乐：标准 / NAC / HQ / SQ无损 / 臻品音质 / 臻品全景声
  - 汽水音乐：按其自身档位
- 选的音质放不了时，先在当前平台逐档降音质，全部不行才切音源，不会一言不合就跳到别的平台
- pyncmd、酷狗/酷我音乐作为兜底音源：pyncmd 主要补网易云音乐会员歌曲——没有它，没开会员时这类歌在网易云音乐里听不了
- 播放源顺序可在设置里拖拽调整

### 歌单全部同步，还能自己攒

- 三个平台**创建的歌单、收藏的歌单、我喜欢的音乐**全部同步进资料库，带平台标识
- 最近播放三平台合并显示
- **本地聚合歌单**：把三个平台的歌攒进同一个歌单，自己起名、换封面、写简介、手动排序，只存在本机
- 本地歌单可导出 `.kiteplaylist` 备份，换设备导入恢复

### 漫游，选哪个模式就听哪个模式

- 汽水音乐全场景模式：默认 / 熟悉 / 新鲜 / DJ / 深夜 EMO / 驾车 / 抖音漫游 / Chill 放松 / 助眠 / 怀旧老歌 / 失恋 / 打游戏 / 快乐 / 洗澡 / 通勤 / 健身 / 电音 / 好运 / 图书馆 / 粤语 / 躺平
- 模式是实实在在连着你的汽水音乐账号漫游的，不是拿歌单糊弄
- 网易云音乐私人漫游、心动模式照常可用

### 听歌报告，三家算在一起

- 网易云音乐、QQ音乐、汽水音乐的听歌时长、次数、常听歌曲和歌手聚合显示
- 网易云音乐显示平台同步数据；在 Pinely 里播放会同步增加网易云音乐的播放次数和时长
- QQ音乐、汽水音乐为「平台同步 + 本机统计」相加，详情页拆开标注每一部分
- 本机统计可导出 `.kitestats` 备份（不含账号凭据），换设备导入时合并去重，不重复计数

### 界面细节

- iPhone 横屏 Cover Flow：歌单墙和歌单里的歌曲都变成一张张封面，横屏时只留播放条贴在最下面
- 底部播放条闲置自动收起，时间可在设置里选（2 / 3 / 4 / 5 秒或关闭）
- 歌曲评论三平台聚合
- 逐行同步歌词 + 翻译
- 本地音乐、插件系统
- 黑白配色随深色 / 浅色模式自动变换

## 安装

Pinely 是非官方客户端，不上架 App Store，也没有 TestFlight。iOS 版以**未签名 IPA** 形式发布（iOS 16+），用自己的 Apple ID 通过侧载工具签名安装：

- [AltStore](https://altstore.io) / [SideStore](https://sidestore.io)
- [Sideloadly](https://sideloadly.io)
- Xcode 自行构建安装

更新时下载新 IPA 用同一工具重装即可，登录态、歌单和统计都会保留。

当前处于测试版快速迭代阶段，功能以真机反馈为准逐轮修复，欢迎提 Issue。

## 从源码构建

需要 macOS 与 Xcode 26+（Swift 6.2）。

```bash
make configure        # 默认 iOS 配置（CarPlay 关闭，见下）
open ios/KiteIOS.xcworkspace
```

在 Xcode 里选 iPhone / iPad 目标构建运行即可。

CarPlay 代码在仓库里，但默认构建不包含：它的 entitlement 需要 Apple 单独批准，未获批的账号带上会签名失败。拿到授权后运行 `make configure-carplay` 开启，`make configure` 切回默认。

## 数据与隐私

- 不设第三方 API 服务器：请求从你的设备直连各平台接口
- 登录凭据只存在系统钥匙串
- 本地聚合歌单和本机听歌统计只存在本机，导出备份文件不含账号凭据
- 能听什么歌、什么音质，取决于你自己各平台账号的会员与版权状态

## 说明

Pinely 与网易云音乐、QQ音乐、汽水音乐及其所属公司无任何关联。音乐数据与版权归各平台所有。平台接口随时可能变化，某个功能突然失效时，通常是接口变了，提个 Issue 就好。

## 上游项目

Pinely 是基于以下两个上游项目做完善和修改的：

- [Wow-CaiCai/Coda](https://github.com/Wow-CaiCai/Coda)
- [missuo/kumone](https://github.com/missuo/kumone)

## 致谢

Pinely 以 Swift 原生编写，未复制以下项目代码，但参考了它们的设计与实现思路：

- [YesPlayMusic](https://github.com/qier222/YesPlayMusic)（MIT）— 网易云音乐功能与接口行为参考
- [kaset](https://github.com/sozercan/kaset)（MIT）— UI 设计与 SwiftPM 组织参考
- [UnblockNeteaseMusic/server](https://github.com/UnblockNeteaseMusic/server)（LGPL-3.0-only）— 灰色歌曲音源匹配思路参考
- [LyricsX](https://github.com/ddddxxx/LyricsX)（MPL-2.0）— 桌面歌词设计参考

## 协议

[LGPL-3.0-only](LICENSE) 开源，随附 [GPL-3.0](COPYING) 文本。仅供学习与个人使用。

## 支持 Pinely

Pinely 开源免费。如果它对你有帮助，欢迎自愿捐赠，支持后续开发。

<p>
  <img src="docs/support-wechat.jpg" alt="微信赞赏码" width="260">
  <img src="docs/support-usdt-tron.jpg" alt="USDT (TRON) 收款码" width="260">
</p>

微信扫一扫 · USDT (TRON) 扫一扫

USDT (TRON) 收款地址：

```
TXdSsrdn1dSqbfXipB8wwKUUtyJkyivbf3
```
