import SwiftUI
import AppKit

/// Real macOS Settings scene (⌘,). Uses the native grouped Form, switches and
/// buttons rather than a mobile settings list.
struct MacSettingsView: View {
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var downloads: DownloadStore

    @AppStorage(SettingsKeys.autoOpenNowPlaying) private var autoOpenNowPlaying = false
    @AppStorage(SettingsKeys.showAudioDetails) private var showAudioDetails = true
    @AppStorage(SettingsKeys.automaticWhatsNew) private var automaticWhatsNew = true
    @AppStorage(SettingsKeys.circlePlayButton) private var circlePlayButton = false
    @AppStorage(DiscordPresenceSettings.enabledKey) private var discordEnabled = true
    @AppStorage(DiscordPresenceSettings.headerStyleKey) private var discordHeaderStyle = DiscordPresenceSettings.HeaderStyle.artist.rawValue
    @AppStorage(DiscordPresenceSettings.showAlbumKey) private var discordShowAlbum = true
    @AppStorage(DiscordPresenceSettings.showProgressKey) private var discordShowProgress = true
    @AppStorage(DiscordPresenceSettings.showPausedKey) private var discordShowPaused = false
    @ObservedObject private var discordPresence = DiscordPresenceController.shared
    @State private var showSignOutConfirmation = false
    @State private var showRemoveAllDownloadsConfirmation = false
    @State private var cacheWasCleared = false

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var session: JellyfinSession? {
        sessionStore.session
    }

    var body: some View {
        Form {
            accountSection
            playbackSection
            discordSection
            librarySection
            downloadsSection
            aboutSection
            signOutSection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(MacBackground())
        .confirmationDialog(
            "Sign out of Jellyfin?",
            isPresented: $showSignOutConfirmation,
            titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) {
                signOut()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Playback stops and the saved credentials are removed from your Mac's Keychain.")
        }
        .confirmationDialog(
            "Remove all downloads?",
            isPresented: $showRemoveAllDownloadsConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove All Downloads", role: .destructive) {
                downloads.removeAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All downloaded audio, artwork and lyrics stored on this Mac will be deleted. Your Jellyfin library is untouched.")
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var accountSection: some View {
        Section("Account") {
            if let session {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Theme.accentGradient)
                        Circle()
                            .strokeBorder(.white.opacity(0.18), lineWidth: 0.7)
                        Text(String(session.userName.prefix(1)).uppercased())
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 40, height: 40)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.userName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Signed in to \(session.displayServerName)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.vertical, 2)

                LabeledContent("Server address") {
                    Text(session.serverURL.absoluteString)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                }

                LabeledContent("Server version") {
                    Text(session.serverVersion ?? "Unknown")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }

                LabeledContent("Device") {
                    Text("Mac")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                Label("Not signed in", systemImage: "person.crop.circle.badge.exclamationmark")
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var playbackSection: some View {
        Section {
            Toggle(isOn: $autoOpenNowPlaying) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open full player on play")
                    Text("Show the Now Playing page when playback starts.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .toggleStyle(.switch)

            Toggle(isOn: $showAudioDetails) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Audio details in lists")
                    Text("Show bitrate and sample rate under album tracks.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .toggleStyle(.switch)

            Toggle(isOn: $circlePlayButton) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Circle play/pause button")
                    Text("Keep the button circular when paused too.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .toggleStyle(.switch)
        } header: {
            Text("Playback")
        } footer: {
            Text("The player bar stays at the bottom of the main window either way.")
        }
    }

    @ViewBuilder
    private var discordSection: some View {
        Section {
            Toggle(isOn: $discordEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share on Discord")
                    Text("Show what you're listening to in your Discord status.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .toggleStyle(.switch)

            if discordEnabled {
                Picker("Header", selection: $discordHeaderStyle) {
                    ForEach(DiscordPresenceSettings.HeaderStyle.allCases) { style in
                        Text(style.title).tag(style.rawValue)
                    }
                }
                .help("What appears after \"Listening to\" in Discord")

                Toggle("Show album", isOn: $discordShowAlbum)
                    .toggleStyle(.switch)

                Toggle("Show progress bar", isOn: $discordShowProgress)
                    .toggleStyle(.switch)

                Toggle("Keep paused tracks visible", isOn: $discordShowPaused)
                    .toggleStyle(.switch)

                LabeledContent("Connection") {
                    Text(discordPresence.stateDetail)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.trailing)
                }

                if let sharing = discordPresence.nowSharing {
                    LabeledContent("On Discord") {
                        Text(sharing)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
        } header: {
            Text("Discord")
        } footer: {
            Text("Uses the same shared Discord application as Meteora Presence. Discord desktop must be running. Keep Meteora Presence for Apple Music; while using Meteora Music, quit Presence or turn off its Jellyfin polling so the two don't both write your Discord activity.")
        }
    }

    @ViewBuilder
    private var librarySection: some View {
        Section {
            Button {
                NotificationCenter.default.post(name: .meteoraRefreshLibrary, object: nil)
            } label: {
                Label("Refresh Library", systemImage: "arrow.clockwise")
            }
            .help("Reload the collections already open in the main window")

            Button {
                ArtworkLoader.shared.clear()
                cacheWasCleared = true
            } label: {
                Label("Clear Artwork Cache", systemImage: "photo.on.rectangle.angled")
            }
        } header: {
            Text("Library")
        } footer: {
            Text(
                cacheWasCleared
                    ? "Artwork cache cleared. Covers download again when needed."
                    : "Covers are cached in memory and on disk; refreshing pulls new library data."
            )
        }
    }

    @ViewBuilder
    private var downloadsSection: some View {
        Section {
            if !downloads.pending.isEmpty {
                LabeledContent("Downloading") {
                    Text("\(downloads.pending.count) \(downloads.pending.count == 1 ? "track" : "tracks") in progress")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            LabeledContent("Downloaded tracks") {
                Text("\(downloads.records.count)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
            }

            LabeledContent("Storage used") {
                Text(downloads.records.isEmpty ? "Zero KB" : downloads.formattedTotalSize)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }

            Button {
                downloads.ensureStorage()
                NSWorkspace.shared.activateFileViewerSelecting([downloads.rootURL])
            } label: {
                Label("Show Downloads in Finder", systemImage: "folder")
            }
            .help("Reveal the folder with the downloaded audio, artwork and lyrics")

            Button(role: .destructive) {
                showRemoveAllDownloadsConfirmation = true
            } label: {
                Label("Remove All Downloads…", systemImage: "trash")
            }
            .disabled(downloads.records.isEmpty && downloads.pending.isEmpty)
            .help("Delete every downloaded track from this Mac")
        } header: {
            Text("Downloads")
        } footer: {
            Text("Downloads keep the original audio file, artwork and lyrics on this Mac, so downloaded tracks play with no connection.")
        }
    }

    @ViewBuilder
    private var aboutSection: some View {
        Section("About") {
            LabeledContent("Meteora Music") {
                Text("Version \(appVersion)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }

            LabeledContent("Audio playback") {
                Text("AVPlayer · original quality")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }

            Toggle(isOn: $automaticWhatsNew) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show release notes after updates")
                    Text("Automatically show the release-notes card once per new version.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .toggleStyle(.switch)
        }
    }

    @ViewBuilder
    private var signOutSection: some View {
        if session != nil {
            Section {
                Button(role: .destructive) {
                    showSignOutConfirmation = true
                } label: {
                    Label("Sign Out of Jellyfin…", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
    }

    // MARK: - Actions

    private func signOut() {
        player.stop()
        LyricsService.shared.clear()
        navigation.sidebar = .home
        navigation.searchText = ""
        navigation.nowPlayingPanel = nil
        navigation.returnToLibrary()
        sessionStore.signOut()
        DispatchQueue.main.async {
            for window in NSApp.windows
            where window.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" {
                window.close()
            }
        }
    }
}
