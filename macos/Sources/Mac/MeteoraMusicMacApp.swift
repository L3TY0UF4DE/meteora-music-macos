import SwiftUI

@main
struct MeteoraMusicMacApp: App {
    @StateObject private var sessionStore = SessionStore()
    @StateObject private var player = AudioPlayer()
    @StateObject private var navigation = MacNavigation()
    @StateObject private var launchExperience = MacLaunchExperience()
    @StateObject private var toasts = ToastCenter()
    @StateObject private var snow = SnowState()
    @StateObject private var updater = MacUpdateController()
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
                        scheduleWhatsNewAfterLaunch()
                    }
                    .transition(.opacity)
                    .zIndex(30)
                }
                if let whatsNew = updater.whatsNew {
                    MacWhatsNewView(
                        info: whatsNew,
                        onDismiss: { updater.dismissWhatsNew() },
                        onDisable: { updater.disableAutomaticWhatsNew() }
                    )
                    .transition(.opacity)
                    .zIndex(35)
                }
                MacUpdateActivityView()
                    .zIndex(40)
            }
            .environmentObject(toasts)
            .environmentObject(snow)
            .environmentObject(updater)
            .alert(item: $updater.prompt) { prompt in
                switch prompt.kind {
                case .available(let update):
                    return Alert(
                        title: Text("Update Available"),
                        message: Text(
                            "Meteora Music \(update.version) is available — you're on \(updater.currentVersion).\n\nWould you like to update now?"
                        ),
                        primaryButton: .default(Text("Update Now")) {
                            updater.install(update)
                        },
                        secondaryButton: .cancel(Text("Later")) {
                            updater.deferUpdate(update)
                        }
                    )
                case .message(let title, let body):
                    return Alert(
                        title: Text(title),
                        message: Text(body),
                        dismissButton: .default(Text("OK")) {
                            updater.dismissPrompt()
                        }
                    )
                }
            }
            .frame(minWidth: 1120, minHeight: 700)
            .onAppear { launchExperience.start() }
            .onChange(of: launchExperience.isPresented) { _, isPresented in
                if !isPresented {
                    presentHolidayGreetingIfNeeded()
                    updater.checkForUpdatesAutomatically()
                    scheduleWhatsNewAfterLaunch()
                }
            }
        }
        .defaultSize(width: 1320, height: 830)
        .windowResizability(.contentMinSize)
        .commands {
            MacPlaybackCommands(player: player, navigation: navigation)
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    updater.checkForUpdates(manual: true)
                }
                .disabled(updater.isBusy)
                Button("What's New…") {
                    updater.showWhatsNew()
                }
                .disabled(updater.isBusy || updater.whatsNew != nil)
            }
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

    private func scheduleWhatsNewAfterLaunch() {
        Task { @MainActor in
            // Let the splash fade, and never stack this on top of the
            // Christmas note — its dismiss closure schedules this again.
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !showHolidayMessage else { return }
            updater.presentWhatsNewIfNeededAfterLaunch()
        }
    }
}
