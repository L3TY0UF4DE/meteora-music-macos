import AVFoundation
import SwiftUI

/// Owns the one-time macOS launch moment: starts the synthesized startup
/// chime, holds the animated splash briefly, then fades it away. Calling
/// `start()` again (for example when a window returns) is a no-op.
@MainActor
final class MacLaunchExperience: ObservableObject {
    @Published private(set) var isPresented = true

    private var soundPlayer: AVAudioPlayer?
    private var hasStarted = false

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        playStartupSound()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_620_000_000)
            guard let self, self.isPresented else { return }
            withAnimation(.easeInOut(duration: 0.30)) {
                self.isPresented = false
            }
            self.soundPlayer = nil
        }
    }

    private func playStartupSound() {
        guard let url = Bundle.main.url(forResource: "meteora-startup", withExtension: "wav") else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = 0.84
            player.prepareToPlay()
            player.play()
            soundPlayer = player
        } catch {
            // A missing/unplayable launch sound must never block startup.
        }
    }
}

/// The same short, modern logo reveal as iOS: deep-purple backdrop, a softly
/// breathing aura, one orbit arc and the Meteora logo rising out of blur.
struct MacLaunchSplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    @State private var orbit = false
    @State private var breathe = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.125, green: 0.075, blue: 0.235),
                    Color(red: 0.045, green: 0.032, blue: 0.088),
                    Color(red: 0.10, green: 0.06, blue: 0.19)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(
                    RadialGradient(
                        colors: [Theme.accent.opacity(0.34), Theme.accent.opacity(0.08), .clear],
                        center: .center,
                        startRadius: 10,
                        endRadius: 220
                    )
                )
                .frame(width: 430, height: 430)
                .scaleEffect(breathe ? 1.10 : 0.92)
                .opacity(revealed ? 1 : 0)

            // A quiet full ring with a bright satellite — the steady orbit from
            // the Linux splash.
            Circle()
                .stroke(.white.opacity(0.16), lineWidth: 1)
                .frame(width: 272, height: 272)
                .opacity(revealed ? 1 : 0)

            ZStack {
                Circle()
                    .fill(Color.white)
                    .frame(width: 7, height: 7)
                    .shadow(color: Theme.accentBright.opacity(0.85), radius: 7)
                    .offset(y: -136)
            }
            .frame(width: 272, height: 272)
            .rotationEffect(.degrees(orbit ? 360 : 0))
            .opacity(revealed ? 1 : 0)

            VStack(spacing: 18) {
                Image("MeteoraMusicLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 190)
                    .scaleEffect(revealed ? 1 : 0.86)
                    .opacity(revealed ? 1 : 0)
                    .blur(radius: revealed ? 0 : 7)
                    .accessibilityHidden(true)

                Text("METEORA MUSIC")
                    .font(.system(size: 11.5, weight: .semibold))
                    .tracking(3.2)
                    .foregroundStyle(.white.opacity(revealed ? 0.56 : 0))
            }
            .offset(y: -6)

            VStack {
                Spacer()
                Text("Your Jellyfin library, beautifully yours.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(revealed ? 0.42 : 0))
                    .padding(.bottom, 30)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            if reduceMotion {
                withAnimation(.easeOut(duration: 0.30)) { revealed = true }
            } else {
                withAnimation(.easeOut(duration: 0.90)) { revealed = true }
                withAnimation(.easeInOut(duration: 1.25).repeatForever(autoreverses: true)) {
                    breathe = true
                }
                withAnimation(.linear(duration: 5.0).repeatForever(autoreverses: false)) {
                    orbit = true
                }
            }
        }
    }
}
