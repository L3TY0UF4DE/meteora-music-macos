import SwiftUI

@main
struct MeteoraMusicMacApp: App {
    @StateObject private var sessionStore = SessionStore()
    @StateObject private var player = AudioPlayer()
    @StateObject private var navigation = MacNavigation()

    var body: some Scene {
        Window("Meteora Music", id: "main") {
            MacRootView()
                .macEnvironment(
                    sessionStore: sessionStore,
                    player: player,
                    navigation: navigation
                )
                .frame(minWidth: 1120, minHeight: 700)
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
                .frame(width: 580, height: 600)
        }

    }
}
