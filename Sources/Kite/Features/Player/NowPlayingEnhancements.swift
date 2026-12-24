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
struct NowPlayingQualityMenu: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        Menu {
            ForEach(AudioQuality.allCases) { quality in
                Button {
                    settings.audioQuality = quality
                } label: {
                    if quality == settings.audioQuality {
                        Label(quality.displayName, systemImage: "checkmark")
                    } else {
                        Text(quality.displayName)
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
                    NowPlayingQualityMenu()
                    Button {
                        withAnimation(AppAnimation.standard) {
                            showComments.toggle()
                        }
                    } label: {
                        Label("歌曲评论", systemImage: "text.bubble")
                    }
                    SleepTimerMenu(player: player)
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
