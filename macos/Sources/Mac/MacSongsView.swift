import SwiftUI

struct MacSongsView: View {
    let client: JellyfinClient

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var downloads: DownloadStore

    @State private var isSelectingSongs = false
    @State private var selectedSongIDs: Set<String> = []
    @State private var showBatchDownloadConfirmation = false

    private struct IndexedSong: Identifiable {
        let index: Int
        let song: MediaItem
        var id: String { song.id }
    }

    private struct LetterSection: Identifiable {
        let letter: String
        var items: [IndexedSong]
        var id: String { letter }
    }

    private var sections: [LetterSection] {
        var buckets: [String: [IndexedSong]] = [:]
        for (index, song) in library.songs.enumerated() {
            buckets[firstLetter(of: song.name), default: []].append(
                IndexedSong(index: index, song: song)
            )
        }
        return buckets.keys
            .sorted { lhs, rhs in
                if lhs == "#" { return false }
                if rhs == "#" { return true }
                return lhs < rhs
            }
            .map { LetterSection(letter: $0, items: buckets[$0] ?? []) }
    }

    private func firstLetter(of name: String) -> String {
        guard let first = name.trimmingCharacters(in: .whitespacesAndNewlines).first else {
            return "#"
        }
        let upper = String(first).uppercased()
        return upper.range(of: "^[A-Z]$", options: .regularExpression) != nil ? upper : "#"
    }

    private var summaryText: String {
        if library.songsState == .loaded || !library.songs.isEmpty {
            let count = library.songs.count
            return "\(count) \(count == 1 ? "song" : "songs") · sorted by title"
        }
        if library.songsState == .loading {
            return "Fetching your songs…"
        }
        if case .failed = library.songsState {
            return "Songs in your library"
        }
        return "All songs in your library"
    }

    var body: some View {
        GeometryReader { proxy in
            let contentWidth = max(320, proxy.size.width - 72)
            let showArtist = contentWidth >= 700
            let showAlbum = contentWidth >= 900
            let artistWidth: CGFloat? = showArtist ? (showAlbum ? 170 : 150) : nil
            let albumWidth: CGFloat? = showAlbum ? min(230, max(170, contentWidth * 0.23)) : nil

            VStack(alignment: .leading, spacing: 0) {
                header

                if let refreshError = library.refreshError, !library.songs.isEmpty {
                    MacErrorBanner(message: refreshError) {
                        Task { await library.loadSongs(force: true) }
                    }
                    .padding(.horizontal, 36)
                    .padding(.bottom, 10)
                }

                if library.songs.isEmpty {
                    emptyState
                } else {
                    MacSongColumnsHeader(
                        artistWidth: artistWidth,
                        albumWidth: albumWidth,
                        showsDownloadColumn: true
                    )
                        .padding(.horizontal, 36)

                    Divider()
                        .overlay(Theme.hairline)
                        .padding(.horizontal, 36)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(sections) { section in
                                HStack(spacing: 10) {
                                    Text(section.letter)
                                        .font(.system(size: 11, weight: .bold))
                                        .tracking(1.1)
                                        .foregroundStyle(Theme.accentBright)
                                    Rectangle()
                                        .fill(Theme.hairline)
                                        .frame(height: 1)
                                }
                                .padding(.horizontal, 46)
                                .padding(.top, 16)
                                .padding(.bottom, 5)

                                ForEach(section.items) { item in
                                    MacSongRow(
                                        song: item.song,
                                        artworkURL: client.resolvedImageURL(
                                            itemID: item.song.artworkItemID,
                                            maxHeight: 160
                                        ),
                                        isCurrent: player.currentItem?.id == item.song.id,
                                        index: item.index + 1,
                                        artistWidth: artistWidth,
                                        albumWidth: albumWidth,
                                        selectionState: isSelectingSongs
                                            ? selectedSongIDs.contains(item.song.id)
                                            : nil,
                                        downloadState: isSelectingSongs
                                            ? nil
                                            : downloads.state(for: item.song.id),
                                        downloadAction: isSelectingSongs
                                            ? nil
                                            : { downloads.toggle(item.song, client: client) }
                                    ) {
                                        if isSelectingSongs {
                                            toggleSongSelection(item.song.id)
                                        } else {
                                            play(songAt: item.index)
                                        }
                                    }
                                    .padding(.horizontal, 36)
                                }
                            }
                        }
                        .padding(.bottom, 30)
                    }
                }
            }
        }
        .onAppear {
            Task { await library.loadSongs() }
        }
        .confirmationDialog(
            "Download \(songsToDownload.count) \(songsToDownload.count == 1 ? "song" : "songs")?",
            isPresented: $showBatchDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Download") {
                startSelectedDownload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(batchDownloadMessage)
        }
    }

    // MARK: - Header and bulk selection

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "music.note.list")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accentBright)
            Text(summaryText)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)

            Spacer(minLength: 10)

            MacDownloadQueueStatus()

            if !library.songs.isEmpty {
                if isSelectingSongs {
                    MacBulkSelectionBar(
                        selectedCount: selectedSongIDs.count,
                        selectAllTitle: allSongsSelected ? "Deselect All" : "Select All",
                        downloadTitle: "Download Selected (\(songsToDownload.count))",
                        downloadDisabled: songsToDownload.isEmpty,
                        onSelectAll: toggleSelectAllSongs,
                        onDownload: { showBatchDownloadConfirmation = true },
                        onDone: {
                            isSelectingSongs = false
                            selectedSongIDs.removeAll()
                        }
                    )
                } else {
                    Button {
                        isSelectingSongs = true
                        selectedSongIDs.removeAll()
                    } label: {
                        Label("Select", systemImage: "checklist")
                    }
                    .buttonStyle(MacSecondaryButtonStyle(compact: true))
                    .help("Pick songs and download them together")

                    Button {
                        selectedSongIDs = Set(library.songs.map(\.id))
                        showBatchDownloadConfirmation = true
                    } label: {
                        Label("Download All", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(MacSecondaryButtonStyle(compact: true))
                    .help("Download every song in your library, a few at a time")
                    .accessibilityLabel("Download all songs")
                }
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 22)
        .padding(.bottom, 12)
    }

    /// Selected songs that still need downloading (finished ones are skipped).
    private var songsToDownload: [MediaItem] {
        library.songs.filter { song in
            guard selectedSongIDs.contains(song.id) else { return false }
            switch downloads.state(for: song.id) {
            case .notDownloaded, .failed: return true
            default: return false
            }
        }
    }

    private var allSongsSelected: Bool {
        !library.songs.isEmpty && library.songs.allSatisfy { selectedSongIDs.contains($0.id) }
    }

    private var batchDownloadMessage: String {
        let songs = songsToDownload
        let bytes = DownloadStore.estimatedBytes(for: songs)
        let sizeText = bytes > 0
            ? "estimated " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            : "size unknown"
        var message = "Original-quality files will be saved to this Mac (\(sizeText)). They download three at a time and you can cancel them from the status in this header."
        if let free = DownloadStore.availableDiskSpace() {
            message += " Free space on this Mac: \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file))."
        }
        let skipped = selectedSongIDs.count - songs.count
        if skipped > 0 {
            message += " \(skipped) already downloaded or in progress will be skipped."
        }
        return message
    }

    private func toggleSongSelection(_ id: String) {
        if selectedSongIDs.contains(id) {
            selectedSongIDs.remove(id)
        } else {
            selectedSongIDs.insert(id)
        }
    }

    private func toggleSelectAllSongs() {
        if allSongsSelected {
            selectedSongIDs.removeAll()
        } else {
            selectedSongIDs = Set(library.songs.map(\.id))
        }
    }

    private func startSelectedDownload() {
        let songs = songsToDownload
        guard !songs.isEmpty else { return }
        downloads.download(songs, client: client)
        isSelectingSongs = false
        selectedSongIDs.removeAll()
    }

    @ViewBuilder
    private var emptyState: some View {
        switch library.songsState {
        case .idle, .loading:
            MacLoadingView(title: "Loading your songs…")
                .frame(maxHeight: .infinity, alignment: .center)
        case .failed(let message):
            MacStateView(
                symbol: "wifi.exclamationmark",
                title: "Couldn't Load Songs",
                message: message,
                actionTitle: "Try Again"
            ) {
                Task { await library.loadSongs(force: true) }
            }
            .macPanel(radius: 20)
            .padding(.horizontal, 36)
            .padding(.top, 12)
            Spacer(minLength: 0)
        case .loaded:
            MacStateView(
                symbol: "music.note",
                title: "No Songs Yet",
                message: "No tracks were found in your Jellyfin music library.",
                actionTitle: "Refresh"
            ) {
                Task { await library.loadSongs(force: true) }
            }
            .macPanel(radius: 20)
            .padding(.horizontal, 36)
            .padding(.top, 12)
            Spacer(minLength: 0)
        }
    }

    private func play(songAt index: Int) {
        guard library.songs.indices.contains(index) else { return }
        if player.playFromUser(library.songs, startingAt: index) {
            navigation.openNowPlaying()
        }
    }
}
