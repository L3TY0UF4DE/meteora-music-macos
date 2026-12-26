import SwiftUI
import AppKit

// MARK: - Backgrounds and surfaces

/// Deep aubergine canvas with two soft brand glows. It is a static layered
/// gradient, not a live blur, so desktop resizing and scrolling stay smooth.
struct MacBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.070, green: 0.046, blue: 0.130),
                    Color(red: 0.032, green: 0.026, blue: 0.055),
                    Color(red: 0.014, green: 0.012, blue: 0.026)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [Theme.accent.opacity(0.20), .clear],
                center: UnitPoint(x: 0.94, y: 0.02),
                startRadius: 10,
                endRadius: 560
            )

            RadialGradient(
                colors: [Theme.pink.opacity(0.055), .clear],
                center: UnitPoint(x: 0.02, y: 0.72),
                startRadius: 0,
                endRadius: 480
            )
        }
        .ignoresSafeArea()
    }
}

/// The sidebar is its own material column, slightly darker than the content.
struct MacSidebarBackground: View {
    var body: some View {
        ZStack {
            Color(red: 0.055, green: 0.040, blue: 0.100)
            LinearGradient(
                colors: [Theme.accent.opacity(0.14), .clear],
                startPoint: .top,
                endPoint: .center
            )
        }
        .ignoresSafeArea()
    }
}

/// Low-resolution cover art blurred into an ambient backdrop. The downsample
/// happens off-main in `ArtworkLoader`; the blur runs once on the GPU.
@MainActor
struct MacAmbientArtwork: View {
    let url: URL?
    var maxPixelSize = 160

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: PlatformImage?
    @State private var driftStart = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(driftStart)
            let xPhase = reduceMotion ? CGFloat.zero : CGFloat(sin(elapsed * 2 * .pi / 24))
            let yPhase = reduceMotion ? CGFloat.zero : CGFloat(sin(elapsed * 2 * .pi / 18))
            GeometryReader { proxy in
                ZStack {
                    Color(red: 0.16, green: 0.10, blue: 0.28)

                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .scaleEffect(1.55)
                            .blur(radius: 32, opaque: false)
                            .opacity(0.84)
                            .offset(x: xPhase * 34, y: yPhase * 26)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
            }
        }
        .task(id: url) {
            image = nil
            guard let url else { return }
            if let cached = ArtworkLoader.shared.cachedImage(for: url, maxPixelSize: maxPixelSize) {
                image = cached
                return
            }
            let loaded = await ArtworkLoader.shared.image(for: url, maxPixelSize: maxPixelSize)
            guard !Task.isCancelled else { return }
            image = loaded
        }
                .accessibilityHidden(true)
    }
}

private struct MacPanelModifier: ViewModifier {
    let radius: CGFloat
    let fill: Color

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill)
            )
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.white.opacity(0.085), lineWidth: 0.8)
            }
    }
}

extension View {
    /// A quiet glass card used for desktop surfaces. Kept lightweight (no live
    /// blur material) so big album grids stay responsive while resizing.
    func macPanel(
        radius: CGFloat = 16,
        fill: Color = Color.white.opacity(0.050)
    ) -> some View {
        modifier(MacPanelModifier(radius: radius, fill: fill))
    }
}

// MARK: - Buttons

/// Primary action: the brand's purple gradient pill, sized for a pointer.
struct MacAccentButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12.5 : 13.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 13 : 19)
            .frame(minHeight: compact ? 29 : 36)
            .background(Theme.accentGradient, in: Capsule())
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.7)
            }
            .shadow(
                color: Theme.accent.opacity(configuration.isPressed ? 0.0 : 0.32),
                radius: configuration.isPressed ? 4 : 12,
                y: 4
            )
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Secondary action: quiet glass capsule for shuffle, try again, etc.
struct MacSecondaryButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12.5 : 13.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, compact ? 13 : 18)
            .frame(minHeight: compact ? 29 : 36)
            .background(
                Color.white.opacity(configuration.isPressed ? 0.14 : 0.075),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 0.7)
            }
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Circular icon button used in player bars and toolbars.
struct MacIconButtonStyle: ButtonStyle {
    var size: CGFloat = 32
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.40, weight: .semibold))
            .foregroundStyle(
                active ? Color.white : Color.white.opacity(0.82)
            )
            .frame(width: size, height: size)
            .background {
                if active {
                    Circle().fill(Theme.accentGradient)
                } else {
                    Circle().fill(
                        Color.white.opacity(configuration.isPressed ? 0.12 : 0.06)
                    )
                }
            }
            .overlay {
                Circle().strokeBorder(
                    .white.opacity(active ? 0.24 : 0.085),
                    lineWidth: 0.7
                )
            }
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

/// Small labelled pill for the persistent player bar.
struct MacBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(0.86))
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(
                Color.white.opacity(configuration.isPressed ? 0.14 : 0.065),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.09), lineWidth: 0.7)
            }
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

/// Album/artist tiles respond to a pointer press without adding a bezel.
struct MacCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

// MARK: - Artwork

/// Cached, downsampled artwork backed by `ArtworkLoader` and NSImage on macOS.
@MainActor
struct MacArtworkView: View {
    let url: URL?
    let size: CGFloat
    var cornerRadius: CGFloat = 10
    var symbol: String = "music.note"

    @State private var image: PlatformImage?

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.24, green: 0.15, blue: 0.40),
                    Color(red: 0.075, green: 0.056, blue: 0.14)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Image(systemName: symbol)
                .font(.system(size: size * 0.25, weight: .semibold))
                .foregroundStyle(.white.opacity(0.20))

            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipped()
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 0.7)
        }
        .accessibilityHidden(true)
        .task(id: url) {
            image = nil
            guard let url else { return }
            let pixelSize = min(1200, max(180, Int(size * 2.5)))
            if let cached = ArtworkLoader.shared.cachedImage(for: url, maxPixelSize: pixelSize) {
                image = cached
                return
            }
            let loaded = await ArtworkLoader.shared.image(for: url, maxPixelSize: pixelSize)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}

// MARK: - State, errors, pills

struct MacLoadingView: View {
    var title = "Loading…"

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
                .tint(Theme.accentBright)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 42)
        .accessibilityElement(children: .combine)
    }
}

struct MacStateView: View {
    let symbol: String
    let title: String
    var message: String = ""
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill(.white.opacity(0.055))
                    .frame(width: 76, height: 76)
                Circle()
                    .strokeBorder(.white.opacity(0.09), lineWidth: 0.8)
                    .frame(width: 76, height: 76)
                Image(systemName: symbol)
                    .font(.system(size: 27, weight: .semibold))
                    .foregroundStyle(Theme.accentBright)
            }

            Text(title)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)

            if !message.isEmpty {
                Text(message)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                }
                .buttonStyle(MacAccentButtonStyle(compact: true))
                .padding(.top, 4)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}

struct MacErrorBanner: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let retry {
                Button("Try Again", action: retry)
                    .buttonStyle(MacSecondaryButtonStyle(compact: true))
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(
            Color.orange.opacity(0.085),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.8)
        }
    }
}

struct MacBadge: View {
    let text: String
    var systemImage: String?
    var tint: Color = Theme.accentBright

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.white.opacity(0.07), in: Capsule())
        .overlay {
            Capsule().strokeBorder(.white.opacity(0.095), lineWidth: 0.7)
        }
    }
}

/// Year capsule used over album artwork, matching the iPhone app's visual cue.
struct MacYearCapsule: View {
    let year: Int

    var body: some View {
        Text(String(year))
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.94))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.black.opacity(0.56), in: Capsule())
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.6)
            }
    }
}

/// The desktop audio-quality summary. Mirrors the iPhone fidelity card with
/// a little more breathing room for mouse and trackpad reading.
struct MacQualityCard: View {
    let stats: AudioStats
    var expanded = false

    private var headline: String {
        let parts = [stats.codecText ?? stats.containerText, stats.sampleRateText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "Audio quality unavailable" : parts.joined(separator: " · ")
    }

    private var detail: String {
        let parts = [stats.bitDepthText, stats.bitrateText, stats.channelsText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "No stream details from the server" : parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.accent.opacity(0.22))
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.7)
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accentBright)
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 3) {
                Text("AUDIO QUALITY")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(1.0)
                    .foregroundStyle(Theme.textTertiary)
                Text(headline)
                    .font(.system(size: expanded ? 15 : 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: expanded ? 13 : 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(expanded ? 2 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            Color.white.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 0.8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Audio quality: \(headline). \(detail)")
    }
}

// MARK: - Shared layout math

enum MacGridMetrics {
    /// Fits as many equal-width tiles as possible into the available width.
    static func fit(
        availableWidth: CGFloat,
        minimumTileWidth: CGFloat,
        spacing: CGFloat
    ) -> (columns: Int, tileWidth: CGFloat) {
        let usable = max(200, availableWidth)
        let columns = max(1, Int((usable + spacing) / (minimumTileWidth + spacing)))
        let tileWidth = floor((usable - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        return (columns, max(minimumTileWidth, tileWidth))
    }
}

struct MacAdaptiveGrid<Content: View>: View {
    let count: Int
    let availableWidth: CGFloat
    let minimumTileWidth: CGFloat
    let spacing: CGFloat
    let rowSpacing: CGFloat
    @ViewBuilder let content: (Int, CGFloat) -> Content

    var body: some View {
        let metrics = MacGridMetrics.fit(
            availableWidth: availableWidth,
            minimumTileWidth: minimumTileWidth,
            spacing: spacing
        )
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.fixed(metrics.tileWidth), spacing: spacing, alignment: .top),
                count: metrics.columns
            ),
            alignment: .leading,
            spacing: rowSpacing
        ) {
            ForEach(0..<count, id: \.self) { index in
                content(index, metrics.tileWidth)
            }
        }
    }
}
