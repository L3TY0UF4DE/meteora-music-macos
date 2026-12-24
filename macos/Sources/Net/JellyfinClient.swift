import Foundation

enum JellyfinError: LocalizedError {
    case invalidServerURL
    case unauthorized
    case sessionExpired
    case http(status: Int, message: String?)
    case transport(Error)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "That doesn't look like a valid server address."
        case .unauthorized:
            return "Wrong username or password."
        case .sessionExpired:
            return "Your session has expired. Sign out from the account menu and sign in again."
        case let .http(status, message):
            if let message, !message.isEmpty, message.count < 200 {
                return message
            }
            return "The server responded with status \(status)."
        case .transport:
            return "Couldn't reach the server. Check the address and your network."
        case .decoding:
            return "The server sent a response Meteora Music didn't understand."
        }
    }
}

struct JellyfinClient: Sendable {
    let baseURL: URL
    let token: String?
    let deviceID: String

    static let appName = "Meteora Music"
    static let appVersion = "1.0"

    private static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    var authorizationHeader: String {
        #if os(macOS)
        let deviceName = "Mac"
        #else
        let deviceName = "iPhone"
        #endif
        var fields = [
            "Client=\"\(Self.appName)\"",
            "Device=\"\(deviceName)\"",
            "DeviceId=\"\(deviceID)\"",
            "Version=\"\(Self.appVersion)\""
        ]
        if let token {
            fields.append("Token=\"\(token)\"")
        }
        return "MediaBrowser " + fields.joined(separator: ", ")
    }

    // MARK: - Authentication

    static func authenticate(
        serverURL: URL,
        username: String,
        password: String,
        deviceID: String
    ) async throws -> JellyfinSession {
        let client = JellyfinClient(baseURL: serverURL, token: nil, deviceID: deviceID)

        var request = URLRequest(url: serverURL.appendingPathComponent("Users/AuthenticateByName"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.authorizationHeader, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(["Username": username, "Pw": password])

        let (data, http) = try await send(request)
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 400 {
                throw JellyfinError.unauthorized
            }
            throw JellyfinError.http(status: http.statusCode, message: String(data: data, encoding: .utf8))
        }

        let auth: AuthResponse
        do {
            auth = try JSONDecoder.jellyfin.decode(AuthResponse.self, from: data)
        } catch {
            throw JellyfinError.decoding(error)
        }

        var serverName = serverURL.host ?? ""
        var serverVersion: String?
        if let info = try? await client.serverInfo() {
            serverName = info.serverName ?? serverName
            serverVersion = info.version
        }

        return JellyfinSession(
            serverURL: serverURL,
            accessToken: auth.accessToken,
            userID: auth.user.id,
            userName: auth.user.name,
            serverName: serverName,
            deviceID: deviceID,
            serverVersion: serverVersion
        )
    }

    // MARK: - Endpoints

    func serverInfo() async throws -> PublicServerInfo {
        try await get("System/Info/Public")
    }

    func albums(userID: String) async throws -> [MediaItem] {
        try await allItems(
            userID: userID,
            types: "MusicAlbum",
            sortBy: "SortName",
            fields: "ProductionYear,AlbumArtist"
        )
    }

    func recentAlbums(userID: String, limit: Int = 12) async throws -> [MediaItem] {
        let result: ItemQueryResult = try await get("Items", query: [
            URLQueryItem(name: "userId", value: userID),
            URLQueryItem(name: "IncludeItemTypes", value: "MusicAlbum"),
            URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "SortBy", value: "DateCreated,SortName"),
            URLQueryItem(name: "SortOrder", value: "Descending"),
            URLQueryItem(name: "Fields", value: "ProductionYear,AlbumArtist"),
            URLQueryItem(name: "ImageTypeLimit", value: "1"),
            URLQueryItem(name: "EnableImageTypes", value: "Primary"),
            URLQueryItem(name: "Limit", value: "\(limit)")
        ])
        return result.items
    }

    func artists(userID: String) async throws -> [MediaItem] {
        try await allItems(userID: userID, types: "MusicArtist", sortBy: "SortName", fields: nil)
    }

    func songs(userID: String) async throws -> [MediaItem] {
        try await allItems(
            userID: userID,
            types: "Audio",
            sortBy: "SortName",
            fields: "MediaSources,MediaStreams,AlbumArtist,ProductionYear"
        )
    }

    func tracks(inAlbum albumID: String, userID: String) async throws -> [MediaItem] {
        let result: ItemQueryResult = try await get("Items", query: [
            URLQueryItem(name: "userId", value: userID),
            URLQueryItem(name: "ParentId", value: albumID),
            URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
            URLQueryItem(name: "SortBy", value: "ParentIndexNumber,IndexNumber,SortName"),
            URLQueryItem(name: "Fields", value: "MediaSources,MediaStreams,RunTimeTicks,AlbumArtist,ProductionYear"),
            URLQueryItem(name: "ImageTypeLimit", value: "1"),
            URLQueryItem(name: "EnableImageTypes", value: "Primary"),
            URLQueryItem(name: "Limit", value: "500")
        ])
        return result.items
    }

    /// Jellyfin 10.10+ returns embedded or sidecar lyrics from
    /// `/Audio/{itemId}/Lyrics`. A 404 (or 503 from an unconfigured provider)
    /// means the server simply has no lyrics for this track.
    func lyrics(for itemID: String) async throws -> JellyfinLyricsResponse? {
        do {
            let response: JellyfinLyricsResponse = try await get("Audio/\(itemID)/Lyrics")
            return response
        } catch JellyfinError.http(let status, _) where status == 404 || status == 503 {
            return nil
        }
    }

    func search(term: String, userID: String) async throws -> SearchResults {
        async let artists = searchItems(
            term: term, userID: userID, types: "MusicArtist", fields: nil, limit: 8
        )
        async let albums = searchItems(
            term: term, userID: userID, types: "MusicAlbum",
            fields: "ProductionYear,AlbumArtist", limit: 12
        )
        async let songs = searchItems(
            term: term, userID: userID, types: "Audio",
            fields: "MediaSources,MediaStreams,AlbumArtist,ProductionYear", limit: 20
        )
        return try await SearchResults(
            artists: artists, albums: albums, songs: songs
        )
    }

    private func searchItems(
        term: String,
        userID: String,
        types: String,
        fields: String?,
        limit: Int
    ) async throws -> [MediaItem] {
        var query = [
            URLQueryItem(name: "userId", value: userID),
            URLQueryItem(name: "IncludeItemTypes", value: types),
            URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "SearchTerm", value: term),
            URLQueryItem(name: "SortBy", value: "SortName"),
            URLQueryItem(name: "SortOrder", value: "Ascending"),
            URLQueryItem(name: "ImageTypeLimit", value: "1"),
            URLQueryItem(name: "EnableImageTypes", value: "Primary"),
            URLQueryItem(name: "Limit", value: "\(limit)")
        ]
        if let fields {
            query.append(URLQueryItem(name: "Fields", value: fields))
        }
        let result: ItemQueryResult = try await get("Items", query: query)
        return result.items
    }

    /// Fetches all pages so large libraries aren't silently truncated at the
    /// server's page size.
    private func allItems(
        userID: String,
        types: String,
        sortBy: String,
        fields: String?
    ) async throws -> [MediaItem] {
        let pageSize = 500
        var items: [MediaItem] = []

        while true {
            var query = [
                URLQueryItem(name: "userId", value: userID),
                URLQueryItem(name: "IncludeItemTypes", value: types),
                URLQueryItem(name: "Recursive", value: "true"),
                URLQueryItem(name: "SortBy", value: sortBy),
                URLQueryItem(name: "SortOrder", value: "Ascending"),
                URLQueryItem(name: "ImageTypeLimit", value: "1"),
                URLQueryItem(name: "EnableImageTypes", value: "Primary"),
                URLQueryItem(name: "StartIndex", value: "\(items.count)"),
                URLQueryItem(name: "Limit", value: "\(pageSize)")
            ]
            if let fields {
                query.append(URLQueryItem(name: "Fields", value: fields))
            }

            let result: ItemQueryResult = try await get("Items", query: query)
            guard !result.items.isEmpty else { break }
            items.append(contentsOf: result.items)

            if let total = result.totalRecordCount {
                if items.count >= total { break }
            } else if result.items.count < pageSize {
                break
            }
        }
        return items
    }

    // MARK: - URL building

    func imageURL(itemID: String, maxHeight: Int) -> URL? {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("Items/\(itemID)/Images/Primary"),
            resolvingAgainstBaseURL: false
        ) else { return nil }

        var items = [
            URLQueryItem(name: "maxHeight", value: "\(maxHeight)"),
            URLQueryItem(name: "quality", value: "85")
        ]
        if let token {
            items.append(URLQueryItem(name: "api_key", value: token))
        }
        components.queryItems = items
        return components.url
    }

    /// Original file, no transcoding — so the bitrate and sample rate we show
    /// are exactly what's playing.
    func streamURL(for item: MediaItem) -> URL? {
        var path = "Audio/\(item.id)/stream"
        if let container = item.streamContainer {
            path += ".\(container)"
        }

        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else { return nil }

        var items = [URLQueryItem(name: "static", value: "true")]
        if let token {
            items.append(URLQueryItem(name: "api_key", value: token))
        }
        components.queryItems = items
        return components.url
    }

    /// Jellyfin's own "Download" endpoint: serves the original file and (via
    /// Content-Disposition) the filename the server keeps it under. Used for
    /// offline downloads so files on this Mac carry their real names.
    func downloadURL(for item: MediaItem) -> URL? {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("Items/\(item.id)/Download"),
            resolvingAgainstBaseURL: false
        ) else { return nil }
        if let token {
            components.queryItems = [URLQueryItem(name: "api_key", value: token)]
        }
        return components.url
    }

    // MARK: - Session playback reporting

    func reportPlaybackStart(_ info: JellyfinPlaybackStartInfo) async throws {
        try await post("Sessions/Playing", body: info)
    }

    func reportPlaybackProgress(_ info: JellyfinPlaybackProgressInfo) async throws {
        try await post("Sessions/Playing/Progress", body: info)
    }

    func reportPlaybackStopped(_ info: JellyfinPlaybackStopInfo) async throws {
        try await post("Sessions/Playing/Stopped", body: info)
    }

    // MARK: - Transport

    private func post<Body: Encodable>(_ path: String, body: Body) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authorizationHeader, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder.jellyfin.encode(body)

        let (data, http) = try await Self.send(request)
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { throw JellyfinError.sessionExpired }
            throw JellyfinError.http(status: http.statusCode, message: String(data: data, encoding: .utf8))
        }
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else { throw JellyfinError.invalidServerURL }

        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw JellyfinError.invalidServerURL }

        var request = URLRequest(url: url)
        request.setValue(authorizationHeader, forHTTPHeaderField: "Authorization")

        let (data, http) = try await Self.send(request)

        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { throw JellyfinError.sessionExpired }
            throw JellyfinError.http(status: http.statusCode, message: String(data: data, encoding: .utf8))
        }

        do {
            return try JSONDecoder.jellyfin.decode(T.self, from: data)
        } catch {
            throw JellyfinError.decoding(error)
        }
    }

    private static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await sharedSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw JellyfinError.http(status: -1, message: nil)
            }
            return (data, http)
        } catch let error as JellyfinError {
            throw error
        } catch {
            throw JellyfinError.transport(error)
        }
    }
}
