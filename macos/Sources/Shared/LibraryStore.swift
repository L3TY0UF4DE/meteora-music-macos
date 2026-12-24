import Combine
import Foundation

enum LoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

/// In-memory library snapshot shared by the tabs. Each collection loads on
/// demand and is reused when switching tabs, avoiding repeat network requests
/// while keeping launch light for large libraries.
@MainActor
final class LibraryStore: ObservableObject {
    let client: JellyfinClient
    let userID: String

    @Published private(set) var albums: [MediaItem] = []
    @Published private(set) var recentAlbums: [MediaItem] = []
    @Published private(set) var artists: [MediaItem] = []
    @Published private(set) var songs: [MediaItem] = []

    @Published private(set) var albumsState: LoadState = .idle
    @Published private(set) var recentAlbumsState: LoadState = .idle
    @Published private(set) var artistsState: LoadState = .idle
    @Published private(set) var songsState: LoadState = .idle
    @Published var refreshError: String?

    init(client: JellyfinClient, userID: String) {
        self.client = client
        self.userID = userID
    }

    func loadAlbums(force: Bool = false) async {
        if albumsState == .loading { return }
        if albumsState == .loaded, !force { return }
        if force { refreshError = nil }
        albumsState = .loading
        do {
            let loaded = try await client.albums(userID: userID)
            albums = loaded
            albumsState = .loaded
        } catch {
            finishWithError(error, hasData: !albums.isEmpty) { albumsState = $0 }
        }
    }

    func loadRecentAlbums(force: Bool = false) async {
        if recentAlbumsState == .loading { return }
        if recentAlbumsState == .loaded, !force { return }
        recentAlbumsState = .loading
        do {
            let loaded = try await client.recentAlbums(userID: userID)
            recentAlbums = loaded
            recentAlbumsState = .loaded
        } catch {
            finishWithError(error, hasData: !recentAlbums.isEmpty) { recentAlbumsState = $0 }
        }
    }

    func loadArtists(force: Bool = false) async {
        if artistsState == .loading { return }
        if artistsState == .loaded, !force { return }
        artistsState = .loading
        do {
            let loaded = try await client.artists(userID: userID)
            artists = loaded
            artistsState = .loaded
        } catch {
            finishWithError(error, hasData: !artists.isEmpty) { artistsState = $0 }
        }
    }

    func loadSongs(force: Bool = false) async {
        if songsState == .loading { return }
        if songsState == .loaded, !force { return }
        songsState = .loading
        do {
            let loaded = try await client.songs(userID: userID)
            songs = loaded.sorted { lhs, rhs in
                let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if order == .orderedSame { return lhs.id < rhs.id }
                return order == .orderedAscending
            }
            songsState = .loaded
        } catch {
            finishWithError(error, hasData: !songs.isEmpty) { songsState = $0 }
        }
    }

    /// Pull-to-refresh and Settings → Refresh Library. Only collections the
    /// user has already opened are reloaded.
    func refreshLoaded() async {
        let reloadAlbums = albumsState != .idle
        let reloadRecent = recentAlbumsState != .idle
        let reloadArtists = artistsState != .idle
        let reloadSongs = songsState != .idle
        refreshError = nil

        await withTaskGroup(of: Void.self) { group in
            if reloadAlbums {
                group.addTask { await self.loadAlbums(force: true) }
            }
            if reloadRecent {
                group.addTask { await self.loadRecentAlbums(force: true) }
            }
            if reloadArtists {
                group.addTask { await self.loadArtists(force: true) }
            }
            if reloadSongs {
                group.addTask { await self.loadSongs(force: true) }
            }
        }
    }

    func refreshHome() async {
        refreshError = nil
        await loadRecentAlbums(force: true)
    }

    private func finishWithError(
        _ error: Error,
        hasData: Bool,
        setState: (LoadState) -> Void
    ) {
        if Task.isCancelled {
            setState(hasData ? .loaded : .idle)
            return
        }
        if hasData {
            setState(.loaded)
            refreshError = error.localizedDescription
        } else {
            setState(.failed(error.localizedDescription))
        }
    }
}
