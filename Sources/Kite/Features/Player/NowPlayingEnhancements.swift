import SwiftUI

/// Pure motion math for the stage-3 fluid backdrop.
enum FluidBackdropMath {
    struct Offset: Equatable {
        var x: Double
        var y: Double
    }

    /// Slow Lissajous drift for one coloured blob. Periods are long
    /// (tens of seconds) so the movement reads as light, not animation.
    static func offset(time: Double, phase: Double, amplitude: Double) -> Offset {
        Offset(
            x: sin(time / 17 + phase) * amplitude,
            y: cos(time / 23 + phase * 1.7) * amplitude * 0.7
        )
    }

    /// Whether the fluid layer may move at all.
    static func shouldAnimate(
        enabled: Bool, reduceMotion: Bool, lowPowerMode: Bool
    ) -> Bool {
        enabled && !reduceMotion && !lowPowerMode
    }

    /// Horizontal swipe classification for artwork track skipping.
    /// Returns -1 (previous), 1 (next) or 0 (not a skip swipe).
    static func swipeDirection(
        translationWidth: Double, translationHeight: Double,
        predictedWidth: Double, threshold: Double = 56
    ) -> Int {
        guard abs(translationWidth) > abs(translationHeight) * 1.4 else { return 0 }
        let effective = abs(predictedWidth) > abs(translationWidth)
            ? predictedWidth : translationWidth
        guard abs(effective) >= threshold else { return 0 }
        return effective < 0 ? 1 : -1
    }
}

#if os(iOS)
/// 流光背景 — two blurred artwork-coloured blobs drifting slowly over
/// the existing gradient backdrop. Static (but still tinted) under
/// Reduce Motion / Low Power Mode; absent when the setting is off.
struct FluidBackdropLayer: View {
    let colors: ArtworkColors

    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animates: Bool {
        FluidBackdropMath.shouldAnimate(
            enabled: settings.fluidNowPlayingBackground,
            reduceMotion: reduceMotion,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    var body: some View {
        if settings.fluidNowPlayingBackground {
            TimelineView(.animation(minimumInterval: 1 / 20, paused: !animates)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                GeometryReader { geo in
                    ZStack {
                        blob(color: colors.primary, time: time, phase: 0,
                             diameter: geo.size.width * 0.95,
                             anchor: CGPoint(x: geo.size.width * 0.22,
                                             y: geo.size.height * 0.24))
                        blob(color: colors.secondary, time: time, phase: 2.4,
                             diameter: geo.size.width * 1.1,
                             anchor: CGPoint(x: geo.size.width * 0.85,
                                             y: geo.size.height * 0.78))
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func blob(
        color: Color, time: Double, phase: Double,
        diameter: CGFloat, anchor: CGPoint
    ) -> some View {
        let drift = animates
            ? FluidBackdropMath.offset(time: time, phase: phase, amplitude: 46)
            : FluidBackdropMath.Offset(x: 0, y: 0)
        return Circle()
            .fill(color.opacity(0.55))
            .frame(width: diameter, height: diameter)
            .blur(radius: 90)
            .position(x: anchor.x + drift.x, y: anchor.y + drift.y)
    }
}

/// 音质切换菜单项 — shared by the compact and regular more-menus.
/// Changing quality re-resolves the *next* track and prefetch; the
/// current track keeps playing untouched (SettingsManager semantics).
/// Beta8: tiers and names follow the current 播放源 (QQ says
/// 高品质/SQ无损， NetEase 极高/无损…).
struct NowPlayingQualityMenu: View {
    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var player: PlayerService

    private var source: PlaybackSourceID {
        player.currentPlaybackSource ?? settings.effectivePlaybackSource
    }

    var body: some View {
        Menu {
            ForEach(source.qualityTiers) { quality in
                Button {
                    settings.audioQuality = quality
                } label: {
                    if quality == source.selectedTier(
                        for: settings.audioQuality) {
                        Label(source.qualityName(quality),
                              systemImage: "checkmark")
                    } else {
                        Text(source.qualityName(quality))
                    }
                }
            }
            Divider()
            Text("切换音质后对下一首与预取生效，当前歌曲不中断")
        } label: {
            Label("音质", systemImage: "waveform")
        }
    }
}

/// Beta18: 播放页模式切换 in the more menu — same storage as
/// Settings → 外观 → 播放页模式 (`settings.nowPlayingMode`), so
/// switching here and there stay in sync. All modes listed, the
/// current one checkmarked (same pattern as 音质 above).
struct NowPlayingModeMenu: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        Menu {
            ForEach(NowPlayingMode.allCases) { mode in
                Button {
                    settings.nowPlayingMode = mode
                } label: {
                    if mode == settings.nowPlayingMode {
                        Label(mode.displayName, systemImage: "checkmark")
                    } else {
                        Text(mode.displayName)
                    }
                }
            }
        } label: {
            Label("播放页模式", systemImage: "rectangle.stack")
        }
    }
}

/// Beta8: 播放源切换 — between 歌曲评论 and 音质 in the more menu.
/// The source in use sits on top with a checkmark; the rest follow
/// the 查看音源-derived order. Each source is matched against the current
/// song when the track changes: no match greys the row out, and
/// while matching it shows a loading state instead of guessing.
/// Tapping a source pins it and restarts the song from that
/// platform's copy.
struct NowPlayingSourceMenu: View {
    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var player: PlayerService

    /// Matched track per source; a missing key means still matching,
    /// a nil value means that platform has no such song.
    @State private var matches: [PlaybackSourceID: Track?] = [:]
    @State private var matchedTrackID: Int?

    private var current: PlaybackSourceID? {
        player.currentPlaybackSource
    }

    private var orderedSources: [PlaybackSourceID] {
        PlaybackSourceID.menuOrder(
            current: current, order: settings.playbackSourceOrder)
            .filter {
                $0 != .plugin
                    || PlaybackSourceMatcher.pluginSourceAvailable
            }
    }

    var body: some View {
        Menu {
            ForEach(orderedSources) { source in
                sourceRow(source)
            }
        } label: {
            Label("播放源", systemImage: "antenna.radiowaves.left.and.right")
        }
        .task(id: player.currentTrack?.id) {
            await loadMatches()
        }
    }

    @ViewBuilder
    private func sourceRow(_ source: PlaybackSourceID) -> some View {
        if source == current {
            Button {} label: {
                Label(source.displayName, systemImage: "checkmark")
            }
            .disabled(true)
        } else if let matched = matches[source] {
            if let matched {
                Button {
                    player.switchPlaybackSource(to: source,
                                                matchedTrack: matched)
                } label: {
                    Text(source.displayName)
                }
            } else {
                Button {} label: {
                    Text(source.displayName)
                }
                .disabled(true)
            }
        } else {
            Button {} label: {
                Label {
                    Text(source.displayName)
                } icon: {
                    ProgressView()
                }
            }
            .disabled(true)
        }
    }

    private func loadMatches() async {
        guard let track = player.currentTrack, !track.isLocal else {
            matches = [:]
            matchedTrackID = nil
            return
        }
        guard matchedTrackID != track.id else { return }
        matchedTrackID = track.id
        matches = [:]
        // Beta9: match every source concurrently (results are
        // cached in the matcher) instead of one serial search per
        // row, so the menu settles in the slowest source's time,
        // not the sum of all of them.
        let sources = orderedSources.filter { $0 != current }
        await withTaskGroup(of: (PlaybackSourceID, Track?).self) { group in
            for source in sources {
                group.addTask {
                    (source, await PlaybackSourceMatcher.match(
                        track, on: source))
                }
            }
            for await (source, matched) in group {
                guard matchedTrackID == track.id else {
                    group.cancelAll()
                    return
                }
                matches[source] = matched
            }
        }
    }
}

/// Regular-layout (iPad / iPhone landscape) more menu. The compact
/// layouts already had one; the regular page had none, so 加入歌单,
/// 音质 and 评论 were unreachable there.
struct RegularNowPlayingMenu: View {
    @Binding var showComments: Bool

    @EnvironmentObject private var player: PlayerService
    @State private var showAddToPlaylist = false

    var body: some View {
        Group {
            if let track = player.currentTrack {
                Menu {
                    Button {
                        showAddToPlaylist = true
                    } label: {
                        Label("加入歌单…", systemImage: "music.note.list")
                    }
                    Button {
                        player.addToPlayNext(track)
                    } label: {
                        Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    Divider()
                    Button {
                        withAnimation(AppAnimation.standard) {
                            showComments.toggle()
                        }
                    } label: {
                        Label("歌曲评论", systemImage: "text.bubble")
                    }
                    NowPlayingSourceMenu()
                    NowPlayingQualityMenu()
                    SleepTimerMenu(player: player)
                    NowPlayingModeMenu()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: 36, height: 36)
                        .background(.white.opacity(0.12), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("更多操作")
                .accessibilityIdentifier("regularMoreMenu")
                .sheet(isPresented: $showAddToPlaylist) {
                    AddToPlaylistSheet(track: track)
                }
            }
        }
    }
}

extension View {
    /// 封面左右滑动切歌 — simultaneous so taps (open album / toggle
    /// lyrics) keep working; only a clearly horizontal swipe skips.
    func artworkSwipeToSkip(player: PlayerService) -> some View {
        simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    switch FluidBackdropMath.swipeDirection(
                        translationWidth: Double(value.translation.width),
                        translationHeight: Double(value.translation.height),
                        predictedWidth: Double(value.predictedEndTranslation.width)
                    ) {
                    case 1: player.next()
                    case -1: player.previous()
                    default: break
                    }
                }
        )
    }
}
#endif
