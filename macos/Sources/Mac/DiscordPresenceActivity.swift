import Foundation

/// Settings and payload building for Meteora Music's Discord Rich Presence.
///
/// The payload follows the same layout as Meteora Presence's Discord
/// integration: Discord's `name` override is the header ("Listening to
/// <artist>"), `details` is the song, `state` is the album/artist line, and
/// the timestamps let Discord animate the progress bar locally.
enum DiscordPresenceSettings {
    static let enabledKey = "meteora.discordPresence.enabled"
    static let headerStyleKey = "meteora.discordPresence.headerStyle"
    static let showAlbumKey = "meteora.discordPresence.showAlbum"
    static let showProgressKey = "meteora.discordPresence.showProgress"
    static let showPausedKey = "meteora.discordPresence.showPaused"

    /// The shared application id Meteora Presence ships with. It is not a
    /// secret: it is visible in every presence payload.
    static let sharedClientID = "1578648500600569878"

    enum HeaderStyle: String, CaseIterable, Identifiable {
        case artist
        case track
        case app

        var id: String { rawValue }

        var title: String {
            switch self {
            case .artist: return "Artist name"
            case .track: return "Song title"
            case .app: return "App name"
            }
        }
    }

    static var isEnabled: Bool { bool(enabledKey, default: true) }

    static var headerStyle: HeaderStyle {
        guard let raw = UserDefaults.standard.string(forKey: headerStyleKey),
              let style = HeaderStyle(rawValue: raw) else { return .artist }
        return style
    }

    static var showAlbum: Bool { bool(showAlbumKey, default: true) }
    static var showProgress: Bool { bool(showProgressKey, default: true) }
    static var showPaused: Bool { bool(showPausedKey, default: false) }

    private static func bool(_ key: String, default fallback: Bool) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return fallback }
        return UserDefaults.standard.bool(forKey: key)
    }
}

/// A normalized snapshot of what Meteora Music is playing, in the same shape
/// Meteora Presence uses for its Discord activity builder.
struct DiscordPresenceTrack: Equatable {
    var title: String
    var artist: String?
    var album: String?
    var duration: Double?
    var position: Double?
    var isPlaying: Bool
    var artworkURL: String? = nil

    /// Identifies the track content, so a different song with the same title
    /// on another album still triggers an update.
    var identity: String {
        [title, artist ?? "", album ?? ""].joined(separator: "\u{1F}")
    }
}

/// Builds the `activity` object of a Discord `SET_ACTIVITY` payload exactly
/// like Meteora Presence's `ActivityBuilder`: type 2 (Listening), optional
/// artist header, details, state, progress timestamps and cover artwork.
enum DiscordPresenceActivity {
    static let maxFieldLength = 128
    static let appName = "Meteora Music"

    static func activity(
        for track: DiscordPresenceTrack,
        headerStyle: DiscordPresenceSettings.HeaderStyle,
        showAlbum: Bool,
        showProgress: Bool,
        now: Date = Date()
    ) -> [String: Any] {
        var activity: [String: Any] = ["type": 2]

        var headerText: String?
        var details: String
        var stateParts: [String] = []

        switch headerStyle {
        case .artist where !(track.artist ?? "").isEmpty:
            headerText = track.artist
            details = track.title
            if showAlbum, let album = usableAlbum(track) {
                stateParts = [album]
            }
        case .track:
            headerText = track.title
            details = track.artist ?? appName
            if showAlbum, let album = usableAlbum(track) {
                stateParts = [album]
            }
        default:
            details = track.title
            if let artist = track.artist, !artist.isEmpty {
                stateParts.append(artist)
            }
            if showAlbum, let album = usableAlbum(track) {
                stateParts.append(album)
            }
        }

        activity["details"] = clamp(details, fallback: appName)

        if stateParts.isEmpty {
            stateParts = [appName]
        }
        activity["state"] = clamp(stateParts.joined(separator: " • "), fallback: appName)

        if let headerText, !headerText.isEmpty {
            activity["name"] = clampName(headerText)
        }

        if showProgress, track.isPlaying,
           let duration = track.duration, duration > 0,
           let position = track.position, position >= 0 {
            let nowMs = Int(now.timeIntervalSince1970 * 1000)
            var start = nowMs - Int(position * 1000)
            var end = start + Int(duration * 1000)
            if end <= nowMs {
                // Guard against bogus position/duration pairs so Discord does
                // not render a finished progress bar.
                end = nowMs + 1000
                start = min(start, nowMs - 1000)
            }
            activity["timestamps"] = ["start": start, "end": end]
        }

        var assets: [String: Any] = [:]
        if let artwork = track.artworkURL, !artwork.isEmpty {
            assets["large_image"] = artwork
            if let tooltip = track.album ?? track.artist, !tooltip.isEmpty {
                assets["large_text"] = String(tooltip.prefix(maxFieldLength))
            }
        }
        if !assets.isEmpty {
            activity["assets"] = assets
        }

        return activity
    }

    /// The album is only useful in the body when it differs from the song
    /// title (title tracks would otherwise show the same text twice).
    private static func usableAlbum(_ track: DiscordPresenceTrack) -> String? {
        guard let album = track.album?.trimmingCharacters(in: .whitespacesAndNewlines),
              !album.isEmpty else { return nil }
        if album.compare(track.title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            return nil
        }
        return album
    }

    /// Discord requires `details`/`state` to be 2...128 characters.
    static func clamp(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var value = trimmed.isEmpty ? fallback : trimmed
        if value.count > maxFieldLength {
            value = String(value.prefix(maxFieldLength))
        }
        if value.count < 2 {
            value += " "
        }
        return value
    }

    /// The `name` override may be shorter than details/state.
    static func clampName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxFieldLength else { return trimmed }
        return String(trimmed.prefix(maxFieldLength))
    }
}
