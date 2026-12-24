import AppKit
import Combine
import Foundation

/// Keeps Discord's local Rich Presence in sync with the Mac app's player.
///
/// This is the same mechanism Meteora Presence uses: DiscordIPC handles the
/// unix-socket handshake/reconnect, and this controller feeds it an activity
/// payload built by `DiscordPresenceActivity` whenever the track, play state,
/// seek position or relevant setting changes.
@MainActor
final class DiscordPresenceController: ObservableObject {
    static let shared = DiscordPresenceController()

    @Published private(set) var state: DiscordIPC.State = .idle
    @Published private(set) var stateDetail: String = "Not connected yet"
    /// "Song — Artist" while an activity is being shown, nil otherwise.
    @Published private(set) var nowSharing: String?

    private var player: AudioPlayer?
    private var sessionStore: SessionStore?
    private var discord: DiscordIPC?
    private var cancellables = Set<AnyCancellable>()
    private var defaultsObserver: NSObjectProtocol?
    private var activated = false

    private struct SentPresence {
        let itemID: String
        let identity: String
        let isPlaying: Bool
        let artworkURL: String?
        let headerStyle: DiscordPresenceSettings.HeaderStyle
        let showAlbum: Bool
        let showProgress: Bool
        let positionAtSend: Double
        let duration: Double
        let sentAt: Date
    }

    private var lastSent: SentPresence?

    private init() {}

    // MARK: - Lifecycle

    /// Call once when the main window appears. Observations stay alive for
    /// the rest of the app's lifetime, even when the window is closed.
    func activate(player: AudioPlayer, sessionStore: SessionStore) {
        self.player = player
        self.sessionStore = sessionStore
        guard !activated else {
            updatePresence(force: true)
            return
        }
        activated = true

        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.settingsDidChange()
            }
        }

        // Track / play-state changes always warrant an immediate update.
        Publishers.CombineLatest4(
            player.$queue,
            player.$index,
            player.$isPlaying,
            player.$isBuffering
        )
        .sink { [weak self] _, _, _, _ in
            Task { @MainActor [weak self] in
                self?.updatePresence(force: true)
            }
        }
        .store(in: &cancellables)

        // The clock ticks four times a second. That's only used to notice a
        // seek (or a duration correction); ordinary playback needs no updates
        // because Discord animates the progress bar from the timestamps.
        player.clock.$currentTime
            .merge(with: player.clock.$duration)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updatePresence()
                }
            }
            .store(in: &cancellables)

        if DiscordPresenceSettings.isEnabled {
            ensureDiscordStarted()
        }
        updatePresence(force: true)
    }

    /// Called when the session changes (sign in/out), since the public
    /// artwork URL is derived from the server address.
    func sessionChanged() {
        updatePresence(force: true)
    }

    /// Clears the Discord status and closes the socket on app termination.
    func shutdown() {
        discord?.shutdown()
        lastSent = nil
        nowSharing = nil
    }

    // MARK: - Updates

    private func settingsDidChange() {
        if DiscordPresenceSettings.isEnabled {
            ensureDiscordStarted()
        }
        updatePresence(force: true)
    }

    /// Recomputes the desired activity and sends it only when something
    /// meaningful changed. Safe to call often (it runs on every clock tick).
    func updatePresence(force: Bool = false) {
        guard DiscordPresenceSettings.isEnabled else {
            clearPresence()
            return
        }
        ensureDiscordStarted()

        guard let player, let item = player.currentItem else {
            clearPresence()
            return
        }
        let isPlaying = player.isPlaying
        guard isPlaying || DiscordPresenceSettings.showPaused else {
            clearPresence()
            return
        }

        let duration = max(player.clock.duration, item.duration)
        let position = max(0, player.clock.currentTime)
        let artworkURL = discordArtworkURL(for: item)
        let track = DiscordPresenceTrack(
            title: item.name,
            artist: item.artistLine,
            album: item.album,
            duration: duration > 0 ? duration : nil,
            position: position,
            isPlaying: isPlaying,
            artworkURL: artworkURL
        )

        let style = DiscordPresenceSettings.headerStyle
        let showAlbum = DiscordPresenceSettings.showAlbum
        let showProgress = DiscordPresenceSettings.showProgress
        let now = Date()

        let shouldSend: Bool
        if force {
            shouldSend = true
        } else if let sent = lastSent {
            if sent.itemID != item.id
                || sent.identity != track.identity
                || sent.isPlaying != isPlaying
                || sent.artworkURL != artworkURL
                || sent.headerStyle != style
                || sent.showAlbum != showAlbum
                || sent.showProgress != showProgress {
                shouldSend = true
            } else if isPlaying {
                let expected = sent.positionAtSend + now.timeIntervalSince(sent.sentAt)
                shouldSend = abs(position - expected) > 2.5
                    || abs(duration - sent.duration) > 0.75
            } else {
                shouldSend = false
            }
        } else {
            shouldSend = true
        }

        guard shouldSend else { return }

        let activity = DiscordPresenceActivity.activity(
            for: track,
            headerStyle: style,
            showAlbum: showAlbum,
            showProgress: showProgress,
            now: now
        )
        discord?.setActivity(activity)
        lastSent = SentPresence(
            itemID: item.id,
            identity: track.identity,
            isPlaying: isPlaying,
            artworkURL: artworkURL,
            headerStyle: style,
            showAlbum: showAlbum,
            showProgress: showProgress,
            positionAtSend: position,
            duration: duration,
            sentAt: now
        )
        nowSharing = [item.name, item.artistLine].compactMap { $0 }.joined(separator: " — ")
    }

    private func clearPresence() {
        if lastSent != nil || nowSharing != nil {
            discord?.setActivity(nil)
        }
        lastSent = nil
        nowSharing = nil
    }

    // MARK: - Discord connection

    private func ensureDiscordStarted() {
        guard discord == nil else { return }
        let client = DiscordIPC(clientID: DiscordPresenceSettings.sharedClientID)
        client.onStateChange = { [weak self] newState, detail in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.state = newState
                self.stateDetail = detail
                if newState == .connected {
                    self.updatePresence(force: true)
                }
            }
        }
        discord = client
        client.start()
    }

    // MARK: - Artwork

    /// The public Jellyfin image URL Discord's media proxy should fetch. It
    /// uses the image tag (no API key in the URL), exactly like Meteora
    /// Presence's Jellyfin integration. Local-only servers just show text.
    private func discordArtworkURL(for item: MediaItem) -> String? {
        guard let serverURL = sessionStore?.session?.serverURL else { return nil }
        let base = serverURL.appendingPathComponent("Items/\(item.artworkItemID)/Images/Primary")
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var query = [URLQueryItem(name: "maxWidth", value: "600")]
        if let tag = item.primaryImageTag ?? item.albumPrimaryImageTag, !tag.isEmpty {
            query.append(URLQueryItem(name: "tag", value: tag))
        }
        components.queryItems = query
        guard let url = components.url?.absoluteString, url.count <= 300 else { return nil }
        return url
    }
}
