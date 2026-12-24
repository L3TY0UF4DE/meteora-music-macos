import AppKit
import SwiftUI

/// Owns the session → library transition for the main macOS window. Login,
/// the library, and the Now Playing page all live in that one window; Settings
/// is the standard macOS Settings scene and shares the same player and session.
struct MacRootView: View {
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var navigation: MacNavigation

    var body: some View {
        ZStack {
            MacBackground()

            if let session = sessionStore.session, let client = sessionStore.client() {
                MacMainView(session: session, client: client)
                    .id(session.userID + "|" + session.serverURL.absoluteString)
                    .transition(.opacity)
            } else {
                MacLoginView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: sessionStore.session?.accessToken)
        .onAppear {
            configurePlayer()
            DiscordPresenceController.shared.activate(player: player, sessionStore: sessionStore)
        }
        .onChange(of: sessionStore.session?.accessToken) { _, _ in
            configurePlayer()
            DiscordPresenceController.shared.sessionChanged()
            if sessionStore.session == nil {
                player.stop()
                LyricsService.shared.clear()
                navigation.sidebar = .home
                navigation.searchText = ""
                navigation.nowPlayingPanel = .lyrics
                navigation.returnToLibrary()
            }
        }
        .task(id: sessionStore.session?.accessToken) {
            await sessionStore.refreshServerInfo()
        }
        .task {
            await autoLoginIfConfigured()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            DiscordPresenceController.shared.shutdown()
        }
    }

    private func configurePlayer() {
        let client = sessionStore.client()
        player.configure(
            streamURL: { item in
                // Downloaded tracks always play from disk, so they keep
                // working with no connection (and use no bandwidth).
                if let local = DownloadStore.shared.localAudioURL(for: item) {
                    return local
                }
                return sessionStore.client()?.streamURL(for: item)
            },
            imageURL: { itemID, maxHeight in
                if let local = DownloadStore.shared.localArtworkURL(forArtworkID: itemID) {
                    return local
                }
                return sessionStore.client()?.imageURL(itemID: itemID, maxHeight: maxHeight)
            }
        )
        player.configureReporting(client: client)
    }

    /// Debug-only hook so local runs can be driven without typing credentials.
    /// Set METEORA_SERVER / METEORA_USER / METEORA_PASS.
    private func autoLoginIfConfigured() async {
        #if DEBUG
        guard sessionStore.session == nil else { return }
        let env = ProcessInfo.processInfo.environment
        guard let server = env["METEORA_SERVER"], !server.isEmpty,
              let user = env["METEORA_USER"], !user.isEmpty,
              let pass = env["METEORA_PASS"],
              let url = URL(string: server)
        else { return }

        if let session = try? await JellyfinClient.authenticate(
            serverURL: url,
            username: user,
            password: pass,
            deviceID: sessionStore.deviceID
        ) {
            sessionStore.signIn(session)
        }
        #endif
    }
}
