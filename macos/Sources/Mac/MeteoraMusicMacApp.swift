import SwiftUI

@main
struct MeteoraMusicMacApp: App {
    @StateObject private var sessionStore = SessionStore()
    @StateObject private var player = AudioPlayer()
    @StateObject private var navigation = MacNavigation()
    @StateObject private var launchExperience = MacLaunchExperience()
    @StateObject private var toasts = ToastCenter()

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
                if launchExperience.isPresented {
                    MacLaunchSplashView()
                        .transition(.opacity)
                        .zIndex(20)
                }
            }
            .environmentObject(toasts)
            .frame(minWidth: 1120, minHeight: 700)
            .onAppear { launchExperience.start() }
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
}
