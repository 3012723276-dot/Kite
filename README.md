<div align="right">

**English** | [简体中文](README_CN.md)

</div>

<div align="center">

<img src="docs/icon.png" width="140" alt="Pinely" />

# Pinely

### Listen under the pine

**NetEase Cloud Music, QQ Music and Soda Music — one app for all three.**

Pinely is a native SwiftUI music client for iPhone and iPad. Sign in to all three platforms at once and keep your playlists, liked songs, search, roaming and listening report in a single place, instead of jumping between three apps to hear one song.

[![Platform](https://img.shields.io/badge/platform-iOS%2016%2B-blue?logo=apple)](#installation)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)](Package.swift)
[![License](https://img.shields.io/badge/license-LGPL--3.0--only-orange)](LICENSE)

</div>

---

## About the name

The icon is a single pine tree in thick black lines on cream. A pine stays green all year and asks for nothing; sit under it, put a song on, and the noise of the day goes quiet.

That is **Pinely**: listen under the pine.

Pinely was formerly called Kite.

## What it does

### Three accounts, one app

- NetEase Cloud Music, QQ Music and Soda Music signed in **at the same time**, without stepping on each other
- NetEase Cloud Music: QR sign-in / phone verification code
- QQ Music: QQ QR / WeChat QR
- Soda Music: Douyin QR / Soda QR / web sign-in
- Switch the current account from the top of the profile tab, with each platform's account and membership badge in view
- Sessions are stored separately in the system Keychain and never pass through a third-party server

### Find songs without switching apps

- Aggregate search across all three platforms, or search one platform only
- Every platform gets **All / Songs / Artists / Albums / Playlists** tabs, with artist, album and playlist shelves on the All page
- Plugin sources join the same search

### Playback sources and quality, on each platform's own terms

- Switch the **playback source** from the player: keep listening to the same song from another platform, and following tracks follow along
- Quality tiers use each platform's own ladder, not a borrowed template:
  - NetEase Cloud Music: Standard / Higher / ExHigh / Lossless / Hi-Res
  - QQ Music: Standard / NAC / HQ / SQ Lossless / 臻品音质 / 臻品全景声
  - Soda Music: its own tiers
- If the chosen quality won't play, Pinely steps down tier by tier on the current platform first and only switches source when every tier fails
- pyncmd and Kugou/Kuwo act as fallback sources; pyncmd mainly covers NetEase Cloud Music member tracks, which otherwise won't play without a NetEase membership
- Playback-source order can be rearranged in Settings

### Every playlist synced — plus your own

- **Created playlists, collected playlists and liked songs** from all three platforms sync into the library, badged by platform
- Recently played merges all three platforms
- **Local aggregate playlists**: gather tracks from all three platforms into one playlist with your own name, cover and description, manually ordered, stored only on-device
- Local playlists export to a `.kiteplaylist` backup and import back on another device

### Roaming that actually roams

- All Soda Music scene modes: Default / Familiar / Fresh / DJ / Late-night EMO / Driving / Douyin Roam / Chill / Sleep / Nostalgia / Breakup / Gaming / Happy / Shower / Commute / Workout / Electronic / Lucky / Library / Cantonese / Lying Flat
- Modes roam against your real Soda Music account — pick a mode, hear that mode
- NetEase Cloud Music Personal FM and Heartbeat Mode work as usual

### One listening report for all three

- Listening time, play counts, top songs and top artists from NetEase Cloud Music, QQ Music and Soda Music in one report
- NetEase Cloud Music shows platform-synced data; playing in Pinely increments your NetEase play count and listening time
- QQ Music and Soda Music show synced data plus on-device statistics, with the two parts broken out on the detail page
- On-device statistics export to a `.kitestats` backup (no account credentials inside) and merge on import without double-counting

### Interface details

- iPhone landscape Cover Flow: the playlist wall and the tracks inside a playlist become a flow of covers, with only the mini player pinned to the bottom
- The mini player collapses by itself when idle, after a configurable delay (2 / 3 / 4 / 5 seconds, or off)
- Song comments aggregated across all three platforms
- Line-synced lyrics with translation
- Local music and a plugin system
- Black-and-white styling that follows light and dark mode

## Installation

Pinely is an unofficial client. It is not on the App Store and has no TestFlight. The iOS build ships as an **unsigned IPA** (iOS 16+); sign it with your own Apple ID using a sideloading tool:

- [AltStore](https://altstore.io) / [SideStore](https://sidestore.io)
- [Sideloadly](https://sideloadly.io)
- Build and install it yourself with Xcode

To update, download the new IPA and reinstall with the same tool — sign-in state, playlists and statistics are kept.

Pinely is in fast-moving beta iteration, fixed round by round from on-device feedback. Issues are welcome.

## Building from source

Requires macOS and Xcode 26+ (Swift 6.2).

```bash
make configure        # default iOS configuration (CarPlay off, see below)
open ios/KiteIOS.xcworkspace
```

Then build and run an iPhone / iPad target in Xcode.

CarPlay code lives in the tree but is excluded from the default build: its entitlement needs separate Apple approval, and building with it unapproved fails signing. Once approved, `make configure-carplay` enables it and `make configure` switches back.

## Data and privacy

- No third-party API server: requests go from your device straight to each platform
- Sign-in credentials live only in the system Keychain
- Local aggregate playlists and on-device statistics stay on your device; exported backups contain no account credentials
- What you can play, and at what quality, depends on your own memberships and each platform's licensing

## Disclaimer

Pinely is not affiliated with NetEase Cloud Music, QQ Music, Soda Music or their parent companies. All music data and rights belong to the respective platforms. Platform APIs can change at any time; if a feature suddenly breaks, an endpoint probably moved — please file an issue.

## Upstream projects

Pinely is based on the following two upstream projects, refined and modified:

- [Wow-CaiCai/Coda](https://github.com/Wow-CaiCai/Coda)
- [missuo/kumone](https://github.com/missuo/kumone)

## Credits

Pinely is written natively in Swift. No code was copied from the projects below, but their design and implementation ideas were referenced:

- [YesPlayMusic](https://github.com/qier222/YesPlayMusic) (MIT) — NetEase feature and API behavior reference
- [kaset](https://github.com/sozercan/kaset) (MIT) — UI design and SwiftPM organization reference
- [UnblockNeteaseMusic/server](https://github.com/UnblockNeteaseMusic/server) (LGPL-3.0-only) — gray-track source matching reference
- [LyricsX](https://github.com/ddddxxx/LyricsX) (MPL-2.0) — desktop lyrics design reference

## License

Open source under [LGPL-3.0-only](LICENSE), with the [GPL-3.0](COPYING) text included. For learning and personal use only.

## Support Pinely

Pinely is open source and free. If it helps you, voluntary donations are welcome to support further development.

<p>
  <img src="docs/support-wechat.jpg" alt="WeChat appreciation code" width="260">
  <img src="docs/support-usdt-tron.jpg" alt="USDT (TRON) payment code" width="260">
</p>

WeChat scan · USDT (TRON) scan

USDT (TRON) address:

```
TXdSsrdn1dSqbfXipB8wwKUUtyJkyivbf3
```
