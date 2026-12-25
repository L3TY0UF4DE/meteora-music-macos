import SwiftUI
import Foundation

/// Session-only switch for the Christmas snowfall. The splash always shows
/// snow; this lets you bring it back from Now Playing afterwards.
@MainActor
final class SnowState: ObservableObject {
    @Published var isEnabled = false

    func toggle() {
        isEnabled.toggle()
    }
}

/// Lightweight, self-contained snowfall drawn with SwiftUI Canvas. No image
/// assets, no external packages and no views per snowflake.
struct SnowfallView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                draw(in: &context, size: size, time: timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        let travel = height + 96
        let time = CGFloat(time)
        let scale = max(0.78, min(1.5, min(width / 393, height / 852)))

        for particle in SnowfallField.particles {
            let y = (particle.y * travel + time * particle.fallSpeed)
                .truncatingRemainder(dividingBy: travel) - 48
            let sway = CGFloat(sin(
                Double(time) * Double(particle.swayFrequency) + Double(particle.phase)
            ))
            let x = particle.x * width + sway * particle.swayAmplitude
            let radius = particle.radius * scale

            if particle.isFlake {
                var path = Path()
                let rotation = time * particle.spin + particle.phase
                for arm in 0..<3 {
                    let angle = rotation + CGFloat(arm) * .pi / 3
                    let dx = cos(angle) * radius
                    let dy = sin(angle) * radius
                    path.move(to: CGPoint(x: x - dx, y: y - dy))
                    path.addLine(to: CGPoint(x: x + dx, y: y + dy))
                }
                context.stroke(
                    path,
                    with: .color(.white.opacity(particle.opacity)),
                    style: StrokeStyle(lineWidth: 1.05 * scale, lineCap: .round)
                )
                let heart = radius * 0.24
                context.fill(
                    Path(ellipseIn: CGRect(x: x - heart, y: y - heart, width: heart * 2, height: heart * 2)),
                    with: .color(.white.opacity(particle.opacity))
                )
            } else {
                let halo = radius * 2.5
                context.fill(
                    Path(ellipseIn: CGRect(x: x - halo / 2, y: y - halo / 2, width: halo, height: halo)),
                    with: .color(.white.opacity(particle.opacity * 0.15))
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(.white.opacity(particle.opacity))
                )
            }
        }
    }
}

private enum SnowfallField {
    struct Particle {
        let x: CGFloat
        let y: CGFloat
        let radius: CGFloat
        let fallSpeed: CGFloat
        let swayAmplitude: CGFloat
        let swayFrequency: CGFloat
        let phase: CGFloat
        let opacity: Double
        let spin: CGFloat
        let isFlake: Bool
    }

    static let particles: [Particle] = (0..<64).map { index in
        func fraction(_ salt: Double) -> Double {
            let value = sin(Double(index) * 12.9898 + salt * 78.233) * 43758.5453
            return value - floor(value)
        }

        let isFlake = index % 6 == 0
        let baseRadius = 0.9 + pow(fraction(1.0), 1.6) * 2.0
        return Particle(
            x: CGFloat(fraction(2.0)),
            y: CGFloat(fraction(3.0)),
            radius: isFlake ? baseRadius + 1.0 : baseRadius,
            fallSpeed: CGFloat(15 + fraction(4.0) * 30),
            swayAmplitude: CGFloat(8 + fraction(5.0) * 22),
            swayFrequency: CGFloat(0.35 + fraction(6.0) * 0.75),
            phase: CGFloat(fraction(7.0) * Double.pi * 2),
            opacity: 0.38 + fraction(8.0) * 0.5,
            spin: CGFloat((fraction(9.0) - 0.5) * 0.5),
            isFlake: isFlake
        )
    }
}
