import AppKit
import Combine
import SwiftUI

// MARK: - Level

private enum SantaGamePhase {
    case playing
    case won
}

private struct SantaPlatform {
    enum Kind {
        case ground
        case ledge
    }

    let x: CGFloat
    let top: CGFloat
    let width: CGFloat
    let height: CGFloat
    let kind: Kind
}

private struct SantaPresent: Identifiable {
    let id: Int
    let x: CGFloat
    let y: CGFloat
}

private struct SantaHazard {
    let x: CGFloat
}

private enum SantaGameLevel {
    static let width: CGFloat = 3000
    static let height: CGFloat = 540
    static let santaWidth: CGFloat = 34
    static let santaHeight: CGFloat = 58
    static let groundTop: CGFloat = 70
    static let startX: CGFloat = 90
    static let sleighX: CGFloat = 2810

    static let surfaces: [SantaPlatform] = [
        SantaPlatform(x: 0, top: 70, width: 760, height: 70, kind: .ground),
        SantaPlatform(x: 850, top: 70, width: 930, height: 70, kind: .ground),
        SantaPlatform(x: 1870, top: 70, width: 1130, height: 70, kind: .ground),
        SantaPlatform(x: 245, top: 140, width: 150, height: 22, kind: .ledge),
        SantaPlatform(x: 470, top: 235, width: 130, height: 22, kind: .ledge),
        SantaPlatform(x: 650, top: 330, width: 120, height: 22, kind: .ledge),
        SantaPlatform(x: 930, top: 140, width: 150, height: 22, kind: .ledge),
        SantaPlatform(x: 1160, top: 235, width: 130, height: 22, kind: .ledge),
        SantaPlatform(x: 1380, top: 150, width: 140, height: 22, kind: .ledge),
        SantaPlatform(x: 1590, top: 260, width: 120, height: 22, kind: .ledge),
        SantaPlatform(x: 1940, top: 140, width: 150, height: 22, kind: .ledge),
        SantaPlatform(x: 2160, top: 235, width: 130, height: 22, kind: .ledge),
        SantaPlatform(x: 2400, top: 150, width: 140, height: 22, kind: .ledge),
        SantaPlatform(x: 2600, top: 250, width: 120, height: 22, kind: .ledge),
    ]

    static let presents: [SantaPresent] = [
        SantaPresent(id: 0, x: 320, y: 158),
        SantaPresent(id: 1, x: 535, y: 253),
        SantaPresent(id: 2, x: 710, y: 348),
        SantaPresent(id: 3, x: 1225, y: 253),
        SantaPresent(id: 4, x: 1650, y: 278),
        SantaPresent(id: 5, x: 2225, y: 253),
    ]

    static let hazards: [SantaHazard] = [
        SantaHazard(x: 1120),
        SantaHazard(x: 1460),
        SantaHazard(x: 2350),
    ]

    static var totalPresents: Int { presents.count }

    static let sleighRect = CGRect(x: sleighX - 52, y: groundTop, width: 104, height: 90)

    static func checkpoint(for x: CGFloat) -> CGPoint {
        if x < 850 { return CGPoint(x: startX, y: groundTop) }
        if x < 1870 { return CGPoint(x: 910, y: groundTop) }
        return CGPoint(x: 1930, y: groundTop)
    }
}

// MARK: - Game state

private struct SantaGameSnapshot {
    var santaX: CGFloat = SantaGameLevel.startX
    var santaY: CGFloat = SantaGameLevel.groundTop
    var velocityX: CGFloat = 0
    var velocityY: CGFloat = 0
    var isGrounded = true
    var facingRight = true
    var rescued: Set<Int> = []
    var phase: SantaGamePhase = .playing
    var time: TimeInterval = 0
    var lastGroundedTime: TimeInterval = 0
    var invincibleUntil: TimeInterval = 0
    var hint = ""
    var hintUntil: TimeInterval = 0
}

private final class SantaGameModel: ObservableObject {
    @Published private(set) var snapshot = SantaGameSnapshot()

    private var leftHeld = false
    private var rightHeld = false
    private var jumpBufferedUntil: TimeInterval = -1

    func restart() {
        leftHeld = false
        rightHeld = false
        jumpBufferedUntil = -1
        snapshot = SantaGameSnapshot()
    }

    func setLeft(_ held: Bool) { leftHeld = held }
    func setRight(_ held: Bool) { rightHeld = held }
    func pressJump() { jumpBufferedUntil = snapshot.time + 0.14 }

    func clearInputs() {
        leftHeld = false
        rightHeld = false
        jumpBufferedUntil = -1
    }

    func tick() {
        var s = snapshot
        let dt: TimeInterval = 1.0 / 60.0
        let cdt = CGFloat(dt)
        s.time += dt

        guard s.phase == .playing else {
            snapshot = s
            return
        }

        let direction: CGFloat = (rightHeld ? 1 : 0) - (leftHeld ? 1 : 0)
        if direction != 0 { s.facingRight = direction > 0 }

        let targetSpeed = direction * 285
        let responsiveness: CGFloat = direction == 0 ? 17 : 12
        s.velocityX += (targetSpeed - s.velocityX) * min(1, cdt * responsiveness)
        if direction == 0 && abs(s.velocityX) < 0.8 { s.velocityX = 0 }

        s.santaX += s.velocityX * cdt
        if s.santaX < 12 {
            s.santaX = 12
            s.velocityX = max(0, s.velocityX)
        } else if s.santaX > SantaGameLevel.width - SantaGameLevel.santaWidth - 12 {
            s.santaX = SantaGameLevel.width - SantaGameLevel.santaWidth - 12
            s.velocityX = min(0, s.velocityX)
        }

        if jumpBufferedUntil >= s.time &&
            (s.isGrounded || s.time - s.lastGroundedTime < 0.10) {
            s.velocityY = 730
            s.isGrounded = false
            s.lastGroundedTime = -100
            jumpBufferedUntil = -1
        }

        let previousY = s.santaY
        s.velocityY -= 1900 * cdt
        let nextY = s.santaY + s.velocityY * cdt
        var landingTop: CGFloat?

        if s.velocityY <= 0 {
            for platform in SantaGameLevel.surfaces {
                let overlapsHorizontally =
                    s.santaX + SantaGameLevel.santaWidth - 2 > platform.x &&
                    s.santaX + 2 < platform.x + platform.width
                let crossesTop = previousY >= platform.top - 0.5 && nextY <= platform.top
                if overlapsHorizontally && crossesTop {
                    if landingTop == nil || platform.top > landingTop! {
                        landingTop = platform.top
                    }
                }
            }
        }

        if let top = landingTop {
            s.santaY = top
            s.velocityY = 0
            s.isGrounded = true
            s.lastGroundedTime = s.time
        } else {
            s.santaY = nextY
            s.isGrounded = false
        }

        let body = CGRect(
            x: s.santaX + 3,
            y: s.santaY + 2,
            width: SantaGameLevel.santaWidth - 6,
            height: SantaGameLevel.santaHeight - 2
        )

        let rescuedBefore = s.rescued.count
        for present in SantaGameLevel.presents where !s.rescued.contains(present.id) {
            let presentRect = CGRect(
                x: present.x - 16,
                y: present.y - 16,
                width: 32,
                height: 32
            )
            if body.intersects(presentRect) {
                s.rescued.insert(present.id)
            }
        }
        if rescuedBefore < SantaGameLevel.totalPresents &&
            s.rescued.count == SantaGameLevel.totalPresents {
            s.hint = "All presents rescued — get to the sleigh!"
            s.hintUntil = s.time + 3.2
        }

        if s.santaY < -110 {
            respawn(&s, reason: "Whoops! Back to the last snowbank.")
            snapshot = s
            return
        }

        if s.time >= s.invincibleUntil {
            for hazard in SantaGameLevel.hazards {
                let hazardRect = CGRect(
                    x: hazard.x - 16,
                    y: SantaGameLevel.groundTop,
                    width: 32,
                    height: 54
                )
                if body.intersects(hazardRect) {
                    respawn(&s, reason: "Whoops! Watch out for the snowman.")
                    snapshot = s
                    return
                }
            }
        }

        if s.rescued.count == SantaGameLevel.totalPresents {
            if body.intersects(SantaGameLevel.sleighRect) {
                s.phase = .won
                s.hint = ""
                s.hintUntil = 0
            }
        } else if body.intersects(SantaGameLevel.sleighRect.insetBy(dx: -18, dy: -18)) &&
                    s.time > s.hintUntil {
            s.hint = "Rescue all \(SantaGameLevel.totalPresents) presents first!"
            s.hintUntil = s.time + 2
        }

        snapshot = s
    }

    private func respawn(_ s: inout SantaGameSnapshot, reason: String) {
        let checkpoint = SantaGameLevel.checkpoint(for: s.santaX)
        s.santaX = checkpoint.x
        s.santaY = checkpoint.y
        s.velocityX = 0
        s.velocityY = 0
        s.isGrounded = true
        s.lastGroundedTime = s.time
        s.invincibleUntil = s.time + 1.5
        s.hint = reason
        s.hintUntil = s.time + 2.2
    }
}

// MARK: - Game view

struct MacSantaGameView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var game = SantaGameModel()
    @State private var keyMonitor: Any?
    @State private var spriteCache = SantaSpriteCache()

    private let ticker = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            header

            ZStack(alignment: .bottom) {
                Canvas { context, size in
                    drawWorld(context: context, size: size)
                }

                SnowfallView()
                    .opacity(0.62)

                hintBanner
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            controls
        }
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.070, green: 0.060, blue: 0.170),
                    Color(red: 0.035, green: 0.035, blue: 0.090)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .frame(width: 1040, height: 700)
        .overlay {
            if game.snapshot.phase == .won {
                winOverlay
            }
        }
        .onAppear {
            game.restart()
            installKeyboard()
        }
        .onDisappear {
            removeKeyboard()
            game.clearInputs()
        }
        .onReceive(ticker) { _ in
            // Pause while the app is in the background and stop once the
            // ending card is up. The snow layer handles its own display-link
            // scheduling.
            if NSApp.isActive, game.snapshot.phase == .playing {
                game.tick()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            game.clearInputs()
        }
        .onExitCommand { dismiss() }
    }

    // MARK: Header / footer

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.26))
                Image(systemName: "snowflake")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.accentBright)
            }
            .frame(width: 38, height: 38)
            .overlay {
                Circle().strokeBorder(.white.opacity(0.15), lineWidth: 0.8)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("SANTA'S PRESENT RESCUE")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .tracking(0.5)
                Text("Rescue six presents, then reach the sleigh.")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.52))
            }

            Spacer(minLength: 10)

            HStack(spacing: 6) {
                Text("🎁")
                Text("\(game.snapshot.rescued.count) / \(SantaGameLevel.totalPresents)")
                    .monospacedDigit()
            }
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .padding(.horizontal, 13)
            .frame(height: 31)
            .background(.white.opacity(0.08), in: Capsule())
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.13), lineWidth: 0.7)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(game.snapshot.rescued.count) of \(SantaGameLevel.totalPresents) presents rescued")

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(MacIconButtonStyle(size: 30))
            .help("Close Santa's Present Rescue")
            .accessibilityLabel("Close Santa's Present Rescue")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 11)
        .background(Color.black.opacity(0.24))
    }

    private var controls: some View {
        HStack(spacing: 10) {
            SantaGameHoldButton(
                label: "",
                symbol: "arrow.left",
                width: 42,
                help: "Run left (← or A)",
                press: { game.setLeft(true) },
                release: { game.setLeft(false) }
            )
            SantaGameHoldButton(
                label: "",
                symbol: "arrow.right",
                width: 42,
                help: "Run right (→ or D)",
                press: { game.setRight(true) },
                release: { game.setRight(false) }
            )

            Spacer(minLength: 8)

            VStack(spacing: 2) {
                Text("← → / A D   run")
                Text("Space / ↑ / W   jump")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.42))

            Spacer(minLength: 8)

            SantaGameHoldButton(
                label: "JUMP",
                symbol: "arrow.up",
                width: 88,
                help: "Jump (Space, ↑, or W)",
                press: { game.pressJump() },
                release: {}
            )

            Button("Restart") {
                game.restart()
            }
            .buttonStyle(MacSecondaryButtonStyle(compact: true))
            .help("Start the run over")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.24))
    }

    @ViewBuilder
    private var hintBanner: some View {
        if game.snapshot.hintUntil > game.snapshot.time, !game.snapshot.hint.isEmpty {
            Text(game.snapshot.hint)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(.black.opacity(0.66), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.17), lineWidth: 0.7)
                }
                .padding(.bottom, 14)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    private var winOverlay: some View {
        ZStack {
            Color.black.opacity(0.62).ignoresSafeArea()

            VStack(spacing: 14) {
                Text("🎄")
                    .font(.system(size: 52))

                Text("You saved Christmas!")
                    .font(.system(size: 29, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                Text("All six presents are back aboard the sleigh.")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.70))
                    .multilineTextAlignment(.center)

                HStack(spacing: 10) {
                    Button("Play Again") {
                        game.restart()
                    }
                    .buttonStyle(MacAccentButtonStyle())

                    Button("Close") {
                        dismiss()
                    }
                    .buttonStyle(MacSecondaryButtonStyle())
                }
                .padding(.top, 5)
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 27)
            .frame(maxWidth: 440)
            .background(
                LinearGradient(
                    colors: [
                        Color(red: 0.20, green: 0.13, blue: 0.36),
                        Color(red: 0.08, green: 0.05, blue: 0.15)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 26, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
            .padding(24)
        }
        .transition(.opacity)
        .zIndex(10)
    }

    // MARK: World rendering

    private func drawWorld(context input: GraphicsContext, size: CGSize) {
        var context = input
        let snapshot = game.snapshot
        let scale = max(0.1, size.height / SantaGameLevel.height)
        spriteCache.prepare(in: context, scale: scale)
        let visibleWidth = size.width / scale
        let cameraX = max(
            0,
            min(
                SantaGameLevel.width - visibleWidth,
                snapshot.santaX - visibleWidth * 0.33
            )
        )
        let leftEdge = cameraX - 40
        let rightEdge = cameraX + visibleWidth + 40

        func x(_ value: CGFloat) -> CGFloat {
            (value - cameraX) * scale
        }

        func y(_ value: CGFloat) -> CGFloat {
            size.height - value * scale
        }

        func worldRect(_ xValue: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: x(xValue), y: y(top), width: width * scale, height: height * scale)
        }

        // Stars and moon.
        for index in 0..<58 {
            let fx = CGFloat((index * 73 + 19) % 997) / 997
            let fy = CGFloat((index * 47 + 11) % 541) / 541
            let radius = CGFloat(0.7 + Double(index % 4) * 0.45)
            let center = CGPoint(x: fx * size.width, y: fy * size.height * 0.58)
            context.fill(
                Path(ellipseIn: CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )),
                with: .color(.white.opacity(0.15 + CGFloat(index % 3) * 0.07))
            )
        }

        let moonCenter = CGPoint(x: size.width - 112 * scale, y: 88 * scale)
        let moonRadius = 39 * scale
        context.fill(
            Path(ellipseIn: CGRect(
                x: moonCenter.x - moonRadius,
                y: moonCenter.y - moonRadius,
                width: moonRadius * 2,
                height: moonRadius * 2
            )),
            with: .color(Color(red: 0.97, green: 0.93, blue: 0.82).opacity(0.85))
        )

        // Distant snowy mountains, in two slightly parallaxed layers.
        for layer in 0..<2 {
            let parallax = CGFloat(layer == 0 ? 0.16 : 0.30)
            let spacing = CGFloat(layer == 0 ? 520 : 410)
            let amplitude = CGFloat(layer == 0 ? 210 : 150)
            let baseY = y(SantaGameLevel.groundTop)
            let color = layer == 0
                ? Color(red: 0.09, green: 0.09, blue: 0.22).opacity(0.82)
                : Color(red: 0.09, green: 0.14, blue: 0.27).opacity(0.92)

            for index in -2..<10 {
                let peakX = (CGFloat(index) * spacing + CGFloat(layer == 0 ? 70 : 235) - cameraX * parallax) * scale
                let halfWidth = spacing * 0.56 * scale
                let peakY = baseY - amplitude * scale
                guard peakX + halfWidth > -20, peakX - halfWidth < size.width + 20 else { continue }

                var mountain = Path()
                mountain.move(to: CGPoint(x: peakX - halfWidth, y: baseY))
                mountain.addLine(to: CGPoint(x: peakX, y: peakY))
                mountain.addLine(to: CGPoint(x: peakX + halfWidth, y: baseY))
                mountain.closeSubpath()
                context.fill(mountain, with: .color(color))

                var cap = Path()
                cap.move(to: CGPoint(x: peakX - halfWidth * 0.29, y: baseY - amplitude * 0.64 * scale))
                cap.addLine(to: CGPoint(x: peakX, y: peakY))
                cap.addLine(to: CGPoint(x: peakX + halfWidth * 0.29, y: baseY - amplitude * 0.64 * scale))
                cap.closeSubpath()
                context.fill(cap, with: .color(.white.opacity(layer == 0 ? 0.055 : 0.11)))
            }
        }

        // Ground and platform ledges.
        for platform in SantaGameLevel.surfaces
        where platform.x + platform.width > leftEdge && platform.x < rightEdge {
            let rect = worldRect(platform.x, platform.top, platform.width, platform.height)
            let radius = (platform.kind == .ground ? 14 : 11) * scale
            let baseColor = platform.kind == .ground
                ? Color(red: 0.16, green: 0.10, blue: 0.29)
                : Color(red: 0.23, green: 0.17, blue: 0.43)

            context.fill(
                Path(roundedRect: rect, cornerRadius: radius),
                with: .color(baseColor)
            )

            let capHeight = min(rect.height, (platform.kind == .ground ? 13 : 9) * scale)
            let capRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: capHeight)
            context.fill(
                Path(roundedRect: capRect, cornerRadius: radius * 0.72),
                with: .color(.white.opacity(0.93))
            )
        }

        // Snowmen along the ground.
        for hazard in SantaGameLevel.hazards where hazard.x > leftEdge && hazard.x < rightEdge {
            let point = CGPoint(x: x(hazard.x), y: y(SantaGameLevel.groundTop) + 3 * scale)
            if let snowman = spriteCache.snowman {
                context.draw(snowman, at: point, anchor: .bottom)
            }
        }

        // The goal sleigh, with a soft pulse once every present is aboard.
        let allPresents = snapshot.rescued.count == SantaGameLevel.totalPresents
        let sleighPoint = CGPoint(
            x: x(SantaGameLevel.sleighX),
            y: y(SantaGameLevel.groundTop) + 4 * scale
        )
        if allPresents {
            let pulse = 0.62 + 0.17 * sin(snapshot.time * 4.0)
            let glowRadius = 66 * scale
            let glowRect = CGRect(
                x: sleighPoint.x - glowRadius,
                y: sleighPoint.y - glowRadius * 1.3,
                width: glowRadius * 2,
                height: glowRadius * 2
            )
            context.fill(Path(ellipseIn: glowRect), with: .color(Color.yellow.opacity(pulse * 0.20)))
        }
        if let sleigh = spriteCache.sleigh {
            context.draw(sleigh, at: sleighPoint, anchor: .bottom)
        }

        // Unrescued presents gently bob on their platforms.
        for present in SantaGameLevel.presents
        where present.x > leftEdge && present.x < rightEdge && !snapshot.rescued.contains(present.id) {
            let bob = CGFloat(sin(snapshot.time * 2.4 + Double(present.id) * 1.35)) * 3.5
            let point = CGPoint(x: x(present.x), y: y(present.y) + bob * scale)
            let haloRadius = 27 * scale
            context.fill(
                Path(ellipseIn: CGRect(
                    x: point.x - haloRadius,
                    y: point.y - haloRadius,
                    width: haloRadius * 2,
                    height: haloRadius * 2
                )),
                with: .color(Color.yellow.opacity(0.075))
            )
            if let present = spriteCache.present {
                context.draw(present, at: point, anchor: .center)
            }
        }

        // Santa, with a small shadow and a brief blink after a respawn.
        let santaPoint = CGPoint(
            x: x(snapshot.santaX + SantaGameLevel.santaWidth / 2),
            y: y(snapshot.santaY) + 3 * scale
        )
        let shadowRect = CGRect(
            x: x(snapshot.santaX - 3),
            y: y(snapshot.santaY) - 1 * scale,
            width: 40 * scale,
            height: 11 * scale
        )
        context.fill(Path(ellipseIn: shadowRect), with: .color(.black.opacity(0.26)))

        if snapshot.time >= snapshot.invincibleUntil || Int(snapshot.time * 14) % 2 == 0 {
            if let santa = spriteCache.santa {
                context.draw(santa, at: santaPoint, anchor: .bottom)
            }
        }
    }

    // MARK: Keyboard

    private func installKeyboard() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                return event
            }

            let isDown = event.type == .keyDown
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

            if event.keyCode == 123 || key == "a" {
                game.setLeft(isDown)
                return nil
            }
            if event.keyCode == 124 || key == "d" {
                game.setRight(isDown)
                return nil
            }
            if event.keyCode == 49 || event.keyCode == 126 || key == "w" {
                if isDown && !event.isARepeat {
                    game.pressJump()
                }
                return nil
            }
            return event
        }
    }

    private func removeKeyboard() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

/// Emoji text is surprisingly expensive to reshape. Resolving the four
/// sprites once per scale keeps the per-frame Canvas cost to image blits.
private final class SantaSpriteCache {
    private var scale: CGFloat = 0
    var santa: GraphicsContext.ResolvedText?
    var present: GraphicsContext.ResolvedText?
    var snowman: GraphicsContext.ResolvedText?
    var sleigh: GraphicsContext.ResolvedText?

    func prepare(in context: GraphicsContext, scale: CGFloat) {
        guard abs(self.scale - scale) > 0.0001 || santa == nil else { return }
        self.scale = scale
        santa = context.resolve(Text("🎅").font(.system(size: 63 * scale)))
        present = context.resolve(Text("🎁").font(.system(size: 38 * scale)))
        snowman = context.resolve(Text("⛄️").font(.system(size: 48 * scale)))
        sleigh = context.resolve(Text("🛷").font(.system(size: 72 * scale)))
    }
}

// MARK: - Hold-to-move button

private struct SantaGameHoldButton: View {
    let label: String
    let symbol: String
    let width: CGFloat
    let help: String
    let press: () -> Void
    let release: () -> Void

    @State private var isHeld = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
            if !label.isEmpty {
                Text(label)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
        }
        .foregroundStyle(.white)
        .frame(width: width, height: 40)
        .background(
            Color.white.opacity(isHeld ? 0.19 : 0.075),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(isHeld ? 0.28 : 0.13), lineWidth: 0.8)
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isHeld {
                        isHeld = true
                        press()
                    }
                }
                .onEnded { _ in
                    endHold()
                }
        )
        .onDisappear { endHold() }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(.isButton)
    }

    private func endHold() {
        guard isHeld else { return }
        isHeld = false
        release()
    }
}
