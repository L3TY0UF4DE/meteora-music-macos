import Foundation

// MARK: - JSON decoding

/// Coding key that keeps any string, used by the custom key decoding strategy.
struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init(_ string: String) {
        self.stringValue = string
        self.intValue = nil
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

extension JSONDecoder {
    /// Jellyfin serialises PascalCase. Lowercasing the first letter maps
    /// `MediaSources` -> `mediaSources`, `Id` -> `id`, and so on.
    static var jellyfin: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .custom { keys in
            let raw = keys.last?.stringValue ?? ""
            guard let first = raw.first else { return AnyCodingKey(raw) }
            return AnyCodingKey(first.lowercased() + raw.dropFirst())
        }
        return decoder
    }
}

extension JSONEncoder {
    /// Jellyfin request bodies use PascalCase property names.
    static var jellyfin: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .custom { codingPath in
            let raw = codingPath.last?.stringValue ?? ""
            guard let first = raw.first else { return AnyCodingKey(raw) }
            return AnyCodingKey(first.uppercased() + String(raw.dropFirst()))
        }
        return encoder
    }
}

// MARK: - Session

struct JellyfinSession: Codable, Equatable {
    var serverURL: URL
    var accessToken: String
    var userID: String
    var userName: String
    var serverName: String
    var deviceID: String
    var serverVersion: String? = nil

    var displayServerName: String {
        serverName.isEmpty ? serverURL.host ?? serverURL.absoluteString : serverName
    }
}

struct AuthResponse: Decodable {
    let accessToken: String
    let serverId: String?
    let user: User

    struct User: Decodable {
        let id: String
        let name: String
    }
}

struct PublicServerInfo: Decodable {
    let serverName: String?
    let version: String?
}

// MARK: - Playback reporting

struct JellyfinPlaybackStartInfo: Encodable {
    let canSeek: Bool
    let itemId: String
    let mediaSourceId: String?
    let playSessionId: String
    let audioStreamIndex: Int?
    let isPaused: Bool
    let isMuted: Bool
    let positionTicks: Int64
    let playMethod: String
    let repeatMode: String
    let playbackOrder: String
}

struct JellyfinPlaybackProgressInfo: Encodable {
    let canSeek: Bool
    let itemId: String
    let mediaSourceId: String?
    let playSessionId: String
    let audioStreamIndex: Int?
    let isPaused: Bool
    let isMuted: Bool
    let positionTicks: Int64
    let playMethod: String
    let repeatMode: String
    let playbackOrder: String
}

struct JellyfinPlaybackStopInfo: Encodable {
    let itemId: String
    let mediaSourceId: String?
    let playSessionId: String
    let positionTicks: Int64
    let failed: Bool?
}

// MARK: - Media

struct MediaItem: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let type: String?
    let album: String?
    let albumId: String?
    let albumArtist: String?
    let artists: [String]?
    let indexNumber: Int?
    let parentIndexNumber: Int?
    let runTimeTicks: Int64?
    let productionYear: Int?
    let imageTags: [String: String]?
    /// Jellyfin's tag for the album's primary image (used to build a public
    /// artwork URL for Discord presence without an API key in the URL).
    let albumPrimaryImageTag: String?
    let mediaSources: [MediaSource]?
    let container: String?

    static func == (lhs: MediaItem, rhs: MediaItem) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Jellyfin reports durations in 100-nanosecond ticks.
    var duration: Double {
        Double(runTimeTicks ?? 0) / 10_000_000
    }

    var isAlbum: Bool {
        (type ?? "").caseInsensitiveCompare("MusicAlbum") == .orderedSame
    }

    /// Image tags may or may not be run through the key strategy depending on
    /// how Foundation decodes the dictionary, so accept either spelling.
    var primaryImageTag: String? {
        imageTags?["Primary"] ?? imageTags?["primary"]
    }

    var artistLine: String? {
        if let albumArtist, !albumArtist.isEmpty { return albumArtist }
        if let first = artists?.first, !first.isEmpty { return first }
        return nil
    }

    /// Container as a single token, ready for a stream URL or a label.
    var streamContainer: String? {
        AudioStats.preferredContainer(from: audioSource?.container ?? container)
    }

    /// Item id to request artwork with — tracks usually inherit the album's.
    var artworkItemID: String {
        primaryImageTag != nil ? id : (albumId ?? id)
    }

    var subtitle: String? {
        if isAlbum { return artistLine }
        return album ?? artistLine
    }

    /// "Artist — Album", used under song titles outside the Now Playing screen.
    var artistAlbumLine: String? {
        let parts = [artistLine, album].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return parts.isEmpty ? nil : parts.joined(separator: " — ")
    }

    /// Matches both album artists and credited track artists by name. Artist
    /// detail uses this against the library snapshot so it needs no extra call.
    func isByArtist(named name: String) -> Bool {
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return false }
        if let albumArtist, albumArtist.caseInsensitiveCompare(target) == .orderedSame {
            return true
        }
        return artists?.contains {
            $0.caseInsensitiveCompare(target) == .orderedSame
        } ?? false
    }
}

struct MediaSource: Codable, Hashable {
    let id: String?
    let name: String?
    let container: String?
    let bitrate: Int?
    let size: Int64?
    let runTimeTicks: Int64?
    let mediaStreams: [MediaStream]?
}

struct MediaStream: Codable, Hashable {
    let type: String?
    let index: Int?
    let codec: String?
    let bitRate: Int?
    let sampleRate: Int?
    let channels: Int?
    let bitDepth: Int?
    let channelLayout: String?
    let displayTitle: String?

    var isAudio: Bool {
        (type ?? "").caseInsensitiveCompare("Audio") == .orderedSame
    }
}

struct ItemQueryResult: Decodable {
    let items: [MediaItem]
    let totalRecordCount: Int?
}

struct SearchResults: Equatable {
    var artists: [MediaItem] = []
    var albums: [MediaItem] = []
    var songs: [MediaItem] = []

    var isEmpty: Bool {
        artists.isEmpty && albums.isEmpty && songs.isEmpty
    }
}

struct JellyfinLyricsResponse: Decodable {
    let metadata: Metadata?
    let lyrics: [Line]?

    struct Metadata: Decodable {
        let isSynced: Bool?
    }

    struct Line: Decodable {
        let text: String?
        let start: Int64?
    }
}
