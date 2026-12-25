import SwiftUI

@main
struct MeteoraMusicMacApp: App {
    @StateObject private var sessionStore = SessionStore()
    @StateObject private var player = AudioPlayer()
    @StateObject private var navigation = MacNavigation()
    @StateObject private var launchExperience = MacLaunchExperience()
    @StateObject private var toasts = ToastCenter()
    @StateObject private var snow = SnowState()
    @AppStorage("hasSeenHolidayMessage2026") private var hasSeenHolidayMessage = false
    @State private var showHolidayMessage = false

    var body: some Scene {
        Window("Meteora Music", id: "main") {
            ZStack(alignment: .top) {
                MacRootView()
                    .macEnvironment(
                        sessionStore: sessionStore,
                        player: player,
                        navigation: navigation
                    )
                ToastHost()
                if snow.isEnabled {
                    SnowfallView()
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .transition(.opacity)
                        .zIndex(15)
                }
                if launchExperience.isPresented {
                    MacLaunchSplashView()
                        .transition(.opacity)
                        .zIndex(20)
                }
                if showHolidayMessage {
                    MacHolidayGreetingView {
                        hasSeenHolidayMessage = true
                        withAnimation(.easeInOut(duration: 0.25)) {
                            showHolidayMessage = false
                        }
                    }
                    .transition(.opacity)
                    .zIndex(30)
                }
            }
            .environmentObject(toasts)
            .environmentObject(snow)
            .frame(minWidth: 1120, minHeight: 700)
            .onAppear { launchExperience.start() }
            .onChange(of: launchExperience.isPresented) { _, isPresented in
                if !isPresented { presentHolidayGreetingIfNeeded() }
            }
        }
        .defaultSize(width: 1320, height: 830)
        .windowResizability(.contentMinSize)
        .commands {
            MacPlaybackCommands(player: player, navigation: navigation)
        }

        Settings {
            MacSettingsView()
                .macEnvironment(
                    sessionStore: sessionStore,
                    player: player,
                    navigation: navigation
                )
                .environmentObject(toasts)
                .frame(width: 580, height: 600)
        }

    }

    private func presentHolidayGreetingIfNeeded() {
        guard !hasSeenHolidayMessage, !showHolidayMessage else { return }
        Task { @MainActor in
            // Let the splash finish fading before the note arrives.
            try? await Task.sleep(nanoseconds: 360_000_000)
            guard !hasSeenHolidayMessage, !showHolidayMessage else { return }
            withAnimation(.easeInOut(duration: 0.35)) {
                showHolidayMessage = true
            }
        }
    }
}
