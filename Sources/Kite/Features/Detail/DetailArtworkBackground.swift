import SwiftUI

/// Pure contrast helpers for the stage-3 detail artwork tint. The tint
/// itself is always a translucent wash over the window background, so
/// header text keeps the system `.primary`/`.secondary` colours; these
/// numbers only decide how strong the wash may be per appearance.
enum DetailTintMath {
    /// Wash opacity over the window background. Light mode gets a weaker
    /// wash because the extracted colours are clamped dark
    /// (`ArtworkPalette` primary brightness ≤ 0.5) and would otherwise
    /// fight dark text.
    static func washOpacity(isDark: Bool) -> Double {
        isDark ? 0.5 : 0.22
    }

    /// Relative luminance (WCAG) of an sRGB colour.
    static func luminance(red: Double, green: Double, blue: Double) -> Double {
        func linear(_ component: Double) -> Double {
            let clamped = min(max(component, 0), 1)
            return clamped <= 0.03928
                ? clamped / 12.92
                : pow((clamped + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio between two luminances, 1...21.
    static func contrastRatio(_ first: Double, _ second: Double) -> Double {
        let lighter = max(first, second)
        let darker = min(first, second)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Whether white text stays readable (≥ 4.5:1) on a colour.
    static func prefersWhiteText(red: Double, green: Double, blue: Double) -> Bool {
        contrastRatio(luminance(red: red, green: green, blue: blue), 1) >= 4.5
    }
}

/// 详情页封面取色背景 — a soft artwork-tinted wash behind the album /
/// playlist header, fading into the window background before the track
/// list. Colours come from the existing `ArtworkPalette`; applied on
/// iOS only (stage 3), the view itself compiles everywhere.
struct DetailArtworkBackground: View {
    let coverURLString: String?

    @Environment(\.colorScheme) private var colorScheme
    @State private var colors: ArtworkColors = .fallback

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: colors.primary.opacity(
                    DetailTintMath.washOpacity(isDark: colorScheme == .dark)),
                      location: 0),
                .init(color: colors.secondary.opacity(
                    DetailTintMath.washOpacity(isDark: colorScheme == .dark) * 0.6),
                      location: 0.45),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .frame(height: 420)
        .frame(maxWidth: .infinity, alignment: .top)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.6), value: colors)
        .task(id: coverURLString) {
            await load()
        }
    }

    private func load() async {
        guard let coverURLString,
              let url = coverURLString.resizedImageURL(384) else {
            colors = .fallback
            return
        }
        if let cached = ImageCache.shared.cachedImage(for: url) {
            apply(cached, key: coverURLString)
            return
        }
        let image = await ImageCache.shared.image(for: url) { preview in
            apply(preview, key: coverURLString)
        }
        if let image { apply(image, key: coverURLString) }
    }

    @MainActor
    private func apply(_ image: PlatformImage, key: String) {
        guard !Task.isCancelled, coverURLString == key else { return }
        colors = ArtworkPalette.extract(from: image, cacheKey: key)
    }
}

extension View {
    /// Stage-3 detail tint, iOS entry only; macOS keeps its plain
    /// background untouched.
    @ViewBuilder
    func detailArtworkBackground(coverURLString: String?) -> some View {
        #if os(iOS)
        background(alignment: .top) {
            DetailArtworkBackground(coverURLString: coverURLString)
        }
        #else
        self
        #endif
    }
}
