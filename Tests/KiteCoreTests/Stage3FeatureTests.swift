import Foundation
import Testing
@testable import KiteCore

@Suite("Stage 3: cover flow, fluid backdrop, detail tint")
struct Stage3FeatureTests {

    // MARK: - Cover Flow geometry

    @Test func coverFlowIndexSnappingAndClamping() {
        // Stride is 0.62 of the cover size.
        #expect(CoverFlowMath.stride(coverSize: 200) == 124)
        #expect(CoverFlowMath.index(forOffset: 0, coverSize: 200, count: 5) == 0)
        #expect(CoverFlowMath.index(forOffset: 130, coverSize: 200, count: 5) == 1)
        #expect(CoverFlowMath.index(forOffset: 10_000, coverSize: 200, count: 5) == 4)
        #expect(CoverFlowMath.index(forOffset: -500, coverSize: 200, count: 5) == 0)
        #expect(CoverFlowMath.index(forOffset: 100, coverSize: 200, count: 0) == 0)
        #expect(CoverFlowMath.clampedIndex(9, count: 3) == 2)
        #expect(CoverFlowMath.clampedIndex(-1, count: 3) == 0)
    }

    @Test func coverFlowTransformsSaturate() {
        #expect(CoverFlowMath.rotationDegrees(forDistance: 0) == 0)
        // Right-hand covers turn their left edge toward the centre.
        #expect(CoverFlowMath.rotationDegrees(forDistance: 1) == -32)
        #expect(CoverFlowMath.rotationDegrees(forDistance: -1) == 32)
        #expect(CoverFlowMath.rotationDegrees(forDistance: 10)
                == CoverFlowMath.rotationDegrees(forDistance: 2))
        #expect(CoverFlowMath.scale(forDistance: 0) == 1)
        #expect(CoverFlowMath.scale(forDistance: 2) < CoverFlowMath.scale(forDistance: 1))
        #expect(CoverFlowMath.opacity(forDistance: 0) == 1)
        #expect(CoverFlowMath.opacity(forDistance: -3) > 0)
    }

    @Test func coverFlowRubberBanding() {
        #expect(CoverFlowMath.rubberBanded(position: 2, count: 5) == 2)
        #expect(CoverFlowMath.rubberBanded(position: -1, count: 5) == -0.35)
        #expect(abs(CoverFlowMath.rubberBanded(position: 5, count: 5) - 4.35) < 0.0001)
        #expect(CoverFlowMath.rubberBanded(position: 3, count: 0) == 0)
    }

    @Test func twoColumnGridMappingIsRowMajor() {
        #expect(CoverFlowMath.gridPosition(index: 0, columns: 2).row == 0)
        #expect(CoverFlowMath.gridPosition(index: 1, columns: 2).column == 1)
        #expect(CoverFlowMath.gridPosition(index: 2, columns: 2).row == 1)
        #expect(CoverFlowMath.gridPosition(index: 5, columns: 2).row == 2)
        #expect(CoverFlowMath.gridPosition(index: 5, columns: 2).column == 1)
        #expect(CoverFlowMath.gridRowCount(itemCount: 5, columns: 2) == 3)
        #expect(CoverFlowMath.gridRowCount(itemCount: 4, columns: 2) == 2)
        #expect(CoverFlowMath.gridRowCount(itemCount: 0, columns: 2) == 0)
    }

    // MARK: - Fluid backdrop

    @Test func fluidBackdropDriftIsBoundedAndPeriodic() {
        let amplitude = 46.0
        for time in stride(from: 0.0, through: 500.0, by: 37.0) {
            let offset = FluidBackdropMath.offset(time: time, phase: 2.4, amplitude: amplitude)
            #expect(abs(offset.x) <= amplitude)
            #expect(abs(offset.y) <= amplitude * 0.7)
        }
        let start = FluidBackdropMath.offset(time: 0, phase: 0, amplitude: amplitude)
        #expect(start.x == 0)
        #expect(abs(start.y - amplitude * 0.7) < 0.0001)
    }

    @Test func fluidBackdropRespectsMotionAndPowerSettings() {
        #expect(FluidBackdropMath.shouldAnimate(
            enabled: true, reduceMotion: false, lowPowerMode: false))
        #expect(!FluidBackdropMath.shouldAnimate(
            enabled: false, reduceMotion: false, lowPowerMode: false))
        #expect(!FluidBackdropMath.shouldAnimate(
            enabled: true, reduceMotion: true, lowPowerMode: false))
        #expect(!FluidBackdropMath.shouldAnimate(
            enabled: true, reduceMotion: false, lowPowerMode: true))
    }

    @Test func artworkSwipeClassification() {
        // Left swipe = next, right swipe = previous.
        #expect(FluidBackdropMath.swipeDirection(
            translationWidth: -90, translationHeight: 8, predictedWidth: -140) == 1)
        #expect(FluidBackdropMath.swipeDirection(
            translationWidth: 90, translationHeight: -6, predictedWidth: 120) == -1)
        // Too short, and mostly-vertical drags, never skip.
        #expect(FluidBackdropMath.swipeDirection(
            translationWidth: -30, translationHeight: 2, predictedWidth: -40) == 0)
        #expect(FluidBackdropMath.swipeDirection(
            translationWidth: -80, translationHeight: 120, predictedWidth: -160) == 0)
        // A flick can carry a short drag over the threshold.
        #expect(FluidBackdropMath.swipeDirection(
            translationWidth: -40, translationHeight: 4, predictedWidth: -220) == 1)
    }

    // MARK: - Detail tint contrast

    @Test func detailTintContrastMath() {
        #expect(DetailTintMath.luminance(red: 0, green: 0, blue: 0) == 0)
        #expect(abs(DetailTintMath.luminance(red: 1, green: 1, blue: 1) - 1) < 0.0001)
        #expect(abs(DetailTintMath.contrastRatio(0, 1) - 21) < 0.0001)
        #expect(DetailTintMath.contrastRatio(0.4, 0.4) == 1)
        // ArtworkPalette clamps primary brightness to ≤ 0.5, so white
        // text on the wash stays readable; a pale colour would not.
        #expect(DetailTintMath.prefersWhiteText(red: 0.2, green: 0.2, blue: 0.5))
        #expect(!DetailTintMath.prefersWhiteText(red: 0.95, green: 0.95, blue: 0.9))
        #expect(DetailTintMath.washOpacity(isDark: true)
                > DetailTintMath.washOpacity(isDark: false))
    }
}
