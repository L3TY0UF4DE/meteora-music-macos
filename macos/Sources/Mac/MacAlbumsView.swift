import SwiftUI

struct MacAlbumsView: View {
    let client: JellyfinClient

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var downloads: DownloadStore

    @State private var isSelectingAlbums = false
    @State private var selectedAlbumIDs: Set<String> = []
    @State private var isPreparingBatch = false
    @State private var preparedAlbumCount = 0
    @State private var preparedTracks: [MediaItem] = []
    @State private var showBatchDownloadConfirmation = false
    @State private var batchError: String?
    @State private var preparationTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { proxy in
            let contentWidth = max(320, proxy.size.width - 72)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summaryRow

                    if let batchError {
                        MacErrorBanner(message: batchError) {
                            prepareSelectedAlbums()
                        }
                    }

                    if let refreshError = library.refreshError, !library.albums.isEmpty {
                        MacErrorBanner(message: refreshError) {
                            Task { await library.loadAlbums(force: true) }
                        }
                    }

                    content(width: contentWidth)
                }
                .padding(.horizontal, 36)
                .padding(.top, 22)
                .padding(.bottom, 36)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear {
            Task { await library.loadAlbums() }
        }
        .confirmationDialog(
            "Download \(preparedTracks.count) \(preparedTracks.count == 1 ? "song" : "songs")?",
            isPresented: $showBatchDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Download") {
                startBatchDownload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(batchDownloadMessage)
        }
    }

    private var summaryRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.stack.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accentBright)

            if library.albumsState == .loaded {
                Text(summaryText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            } else if library.albumsState == .loading {
                Text("Loading albums…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Text("Your album collection")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer(minLength: 10)

            MacDownloadQueueStatus()

            if !library.albums.isEmpty {
                if isSelectingAlbums {
                    MacBulkSelectionBar(
                        selectedCount: selectedAlbumIDs.count,
                        selectAllTitle: allAlbumsSelected ? "Deselect All" : "Select All",
                        downloadTitle: isPreparingBatch
                            ? "Preparing \(preparedAlbumCount)/\(selectedAlbumIDs.count)…"
                            : "Download Selected (\(selectedAlbumIDs.count))",
                        downloadDisabled: selectedAlbumIDs.isEmpty || isPreparingBatch,
                        onSelectAll: toggleSelectAllAlbums,
                        onDownload: prepareSelectedAlbums,
                        onDone: exitAlbumSelection,
                        isPreparing: isPreparingBatch
                    )
                } else {
                    Button {
                        isSelectingAlbums = true
                        selectedAlbumIDs.removeAll()
                    } label: {
                        Label("Select", systemImage: "checklist")
                    }
                    .buttonStyle(MacSecondaryButtonStyle(compact: true))
                    .help("Pick albums and download every track in them together")

                    Button {
                        selectedAlbumIDs = Set(library.albums.map(\.id))
                        isSelectingAlbums = true
                        prepareSelectedAlbums()
                    } label: {
                        Label("Download All", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(MacSecondaryButtonStyle(compact: true))
                    .help("Download every album in your library, a few tracks at a time")
                    .accessibilityLabel("Download all albums")
                }
            }
        }
    }

    private var allAlbumsSelected: Bool {
        !library.albums.isEmpty && library.albums.allSatisfy { selectedAlbumIDs.contains($0.id) }
    }

    private var batchDownloadMessage: String {
        let bytes = DownloadStore.estimatedBytes(for: preparedTracks)
        let sizeText = bytes > 0
            ? "estimated " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            : "size unknown"
        var message = "Original-quality files will be saved to this Mac (\(sizeText)). They download three at a time and you can cancel them from the status in this header."
        if let free = DownloadStore.availableDiskSpace() {
            message += " Free space on this Mac: \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file))."
        }
        return message
    }

    // MARK: - Bulk album selection

    private func toggleAlbumSelection(_ id: String) {
        if selectedAlbumIDs.contains(id) {
            selectedAlbumIDs.remove(id)
        } else {
            selectedAlbumIDs.insert(id)
        }
    }

    private func toggleSelectAllAlbums() {
        guard !isPreparingBatch else { return }
        if allAlbumsSelected {
            selectedAlbumIDs.removeAll()
        } else {
            selectedAlbumIDs = Set(library.albums.map(\.id))
        }
    }

    private func exitAlbumSelection() {
        preparationTask?.cancel()
        preparationTask = nil
        isPreparingBatch = false
        preparedAlbumCount = 0
        isSelectingAlbums = false
        selectedAlbumIDs.removeAll()
        preparedTracks = []
        batchError = nil
    }

    /// Fetches every track in the selected albums (four albums at a time),
    /// skips what is already downloaded or queued, then asks for confirmation
    /// with the exact track count and estimated size before downloading.
    private func prepareSelectedAlbums() {
        let ids = selectedAlbumIDs
        let albums = library.albums.filter { ids.contains($0.id) }
        guard !albums.isEmpty else { return }
        guard let userID = sessionStore.session?.userID else {
            batchError = "Your Jellyfin session is no longer available."
            return
        }
        preparationTask?.cancel()
        batchError = nil
        isPreparingBatch = true
        preparedAlbumCount = 0
        preparationTask = Task { @MainActor in
            let tracks = await fetchTracks(for: albums, userID: userID)
            guard !Task.isCancelled else { return }
            isPreparingBatch = false
            preparationTask = nil
            let downloadable = tracks.filter { track in
                switch downloads.state(for: track.id) {
                case .notDownloaded, .failed: return true
                default: return false
                }
            }
            preparedTracks = downloadable
            if downloadable.isEmpty {
                batchError = tracks.isEmpty
                    ? "Couldn't load the tracks for those albums. Check your connection and try again."
                    : "Every track in the selected albums is already downloaded or in progress."
            } else {
                showBatchDownloadConfirmation = true
            }
        }
    }

    private func startBatchDownload() {
        let tracks = preparedTracks
        guard !tracks.isEmpty else { return }
        downloads.download(tracks, client: client)
        preparedTracks = []
        isSelectingAlbums = false
        selectedAlbumIDs.removeAll()
    }

    /// Loads tracks for many albums with a small concurrency limit so a
    /// library-wide selection doesn't open one request per album at once.
    /// Updates `preparedAlbumCount` as each album answers so the selection bar
    /// shows "Preparing 37/224…" instead of a silent wait.
    private func fetchTracks(
        for albums: [MediaItem],
        userID: String
    ) async -> [MediaItem] {
        let client = self.client
        return await withTaskGroup(of: (Int, [MediaItem]?).self) { group in
            var next = 0
            let maxInFlight = 8
            let firstBatch = min(maxInFlight, albums.count)
            for index in 0..<firstBatch {
                let album = albums[index]
                group.addTask {
                    let tracks = try? await client.tracks(inAlbum: album.id, userID: userID)
                    return (index, tracks)
                }
            }
            next = firstBatch
            var found: [Int: [MediaItem]] = [:]
            while let result = await group.next() {
                preparedAlbumCount += 1
                if let tracks = result.1 { found[result.0] = tracks }
                if next < albums.count, !Task.isCancelled {
                    let index = next
                    let album = albums[index]
                    group.addTask {
                        let tracks = try? await client.tracks(inAlbum: album.id, userID: userID)
                        return (index, tracks)
                    }
                    next += 1
                }
            }
            return found.keys.sorted().flatMap { found[$0] ?? [] }
        }
    }

    private var summaryText: String {
        library.albums.count == 1
            ? "1 album in your collection"
            : "\(library.albums.count) albums in your collection"
    }

    @ViewBuilder
    private func content(width: CGFloat) -> some View {
        if library.albums.isEmpty {
            switch library.albumsState {
            case .idle, .loading:
                MacLoadingView(title: "Fetching your albums…")
                    .frame(minHeight: 260)
            case .failed(let message):
                MacStateView(
                    symbol: "wifi.exclamationmark",
                    title: "Couldn't Load Albums",
                    message: message,
                    actionTitle: "Try Again"
                ) {
                    Task { await library.loadAlbums(force: true) }
                }
                .macPanel(radius: 20)
                .frame(minHeight: 270)
            case .loaded:
                MacStateView(
                    symbol: "square.stack.3d.up",
                    title: "No Albums Yet",
                    message: "Albums appear here once music has been added to your Jellyfin library.",
                    actionTitle: "Refresh"
                ) {
                    Task { await library.loadAlbums(force: true) }
                }
                .macPanel(radius: 20)
                .frame(minHeight: 270)
            }
        } else {
            MacAdaptiveGrid(
                count: library.albums.count,
                availableWidth: width,
                minimumTileWidth: 150,
                spacing: 24,
                rowSpacing: 26
            ) { index, tileWidth in
                let album = library.albums[index]
                let isSelected = selectedAlbumIDs.contains(album.id)
                Button {
                    if isSelectingAlbums {
                        if !isPreparingBatch {
                            toggleAlbumSelection(album.id)
                        }
                    } else {
                        navigation.push(.album(album))
                    }
                } label: {
                    MacAlbumCard(
                        album: album,
                        client: client,
                        width: tileWidth
                    )
                    .overlay(alignment: .topTrailing) {
                        if isSelectingAlbums {
                            MacSelectionMarker(isSelected: isSelected)
                        }
                    }
                    .overlay {
                        if isSelectingAlbums && isSelected {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Theme.accentBright.opacity(0.85), lineWidth: 2)
                                .padding(-4)
                        }
                    }
                }
                .buttonStyle(MacCardPressStyle())
                .help(isSelectingAlbums
                      ? (isSelected ? "Deselect \(album.name)" : "Select \(album.name)")
                      : "Open \(album.name)")
            }
        }
    }
}
