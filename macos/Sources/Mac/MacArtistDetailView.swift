import SwiftUI

/// Native desktop artist page: a horizontal identity hero followed by an
/// adaptive album grid and a song table that reuses the shared library data.
struct MacArtistDetailView: View {
    let artist: MediaItem
    let client: JellyfinClient

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var downloads: DownloadStore

    private var albums: [MediaItem] {
        library.albums.filter {
            $0.artistLine?.caseInsensitiveCompare(artist.name) == .orderedSame
        }
    }

    private var songs: [MediaItem] {
        library.songs.filter { $0.isByArtist(named: artist.name) }
    }

    private var isLoading: Bool {
        let albumsEmpty = albums.isEmpty
        let songsEmpty = songs.isEmpty
        guard albumsEmpty, songsEmpty else { return false }
        let albumsPending = library.albumsState == .idle || library.albumsState == .loading
        let songsPending = library.songsState == .idle || library.songsState == .loading
        return albumsPending || songsPending
    }

    private var failedMessage: String? {
        guard albums.isEmpty, songs.isEmpty else { return nil }
        if case .failed(let message) = library.albumsState { return message }
        if case .failed(let message) = library.songsState { return message }
        return nil
    }

    private var inlineError: String? {
        guard !albums.isEmpty || !songs.isEmpty else { return nil }
        if let refreshError = library.refreshError { return refreshError }
        if case .failed(let message) = library.albumsState { return message }
        if case .failed(let message) = library.songsState { return message }
        return nil
    }

    var body: some View {
        GeometryReader { proxy in
            let contentWidth = max(360, proxy.size.width - 72)

            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    hero

                    if let inlineError {
                        MacErrorBanner(message: inlineError) {
                            Task { await reload() }
                        }
                    }

                    if isLoading {
                        MacLoadingView(title: "Loading \(artist.name)…")
                            .frame(minHeight: 190)
                    } else if let failedMessage {
                        MacStateView(
                            symbol: "wifi.exclamationmark",
                            title: "Couldn't Load Artist",
                            message: failedMessage,
                            actionTitle: "Try Again"
                        ) {
                            Task { await reload() }
                        }
                        .macPanel(radius: 20)
                        .frame(minHeight: 240)
                    } else if albums.isEmpty && songs.isEmpty {
                        MacStateView(
                            symbol: "music.note",
                            title: "No Music Yet",
                            message: "No albums or songs were found for \(artist.name)."
                        )
                        .macPanel(radius: 20)
                        .frame(minHeight: 240)
                    } else {
                        if !albums.isEmpty {
                            albumsSection(width: contentWidth)
                        }
                        if !songs.isEmpty {
                            songsSection(width: contentWidth)
                        }
                    }
                }
                .padding(.horizontal, 36)
                .padding(.top, 24)
                .padding(.bottom, 38)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task { await reload() }
    }

    // MARK: - Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 26) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Theme.accent.opacity(0.36),
                                Theme.accent.opacity(0.10),
                                .clear
                            ],
                            center: .center,
                            startRadius: 12,
                            endRadius: 130
                        )
                    )
                    .frame(width: 204, height: 204)

                MacArtworkView(
                    url: client.resolvedImageURL(itemID: artist.id, maxHeight: 480),
                    size: 146,
                    cornerRadius: 73,
                    symbol: "music.mic"
                )
                .shadow(color: .black.opacity(0.42), radius: 22, y: 10)
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1)
                }
            }
            .frame(width: 192, height: 176)

            VStack(alignment: .leading, spacing: 6) {
                Text("ARTIST")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(Theme.accentBright)

                Text(artist.name)
                    .font(.system(size: 33, weight: .bold))
                    .tracking(-0.7)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !albums.isEmpty || !songs.isEmpty {
                    Text(statsLine)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                } else if isLoading {
                    Text("Loading discography…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }

                if !songs.isEmpty {
                    Button {
                        playAll()
                    } label: {
                        Label("Play", systemImage: "play.fill")
                    }
                    .buttonStyle(MacAccentButtonStyle())
                    .padding(.top, 8)
                    .help("Play \(artist.name)'s songs")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statsLine: String {
        let albumPart = albums.count == 1 ? "1 album" : "\(albums.count) albums"
        let songPart = songs.count == 1 ? "1 song" : "\(songs.count) songs"
        return "\(albumPart) · \(songPart)"
    }

    // MARK: - Sections

    private func albumsSection(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            MacSectionHeader(title: "Albums", detail: "\(albums.count)")

            MacAdaptiveGrid(
                count: albums.count,
                availableWidth: width,
                minimumTileWidth: 150,
                spacing: 24,
                rowSpacing: 26
            ) { index, tileWidth in
                Button {
                    navigation.push(.album(albums[index]))
                } label: {
                    MacAlbumCard(
                        album: albums[index],
                        client: client,
                        width: tileWidth
                    )
                }
                .buttonStyle(MacCardPressStyle())
            }
        }
    }

    private func songsSection(width: CGFloat) -> some View {
        let albumColumnWidth: CGFloat? = width >= 780 ? min(240, width * 0.28) : nil

        return VStack(alignment: .leading, spacing: 12) {
            MacSectionHeader(title: "Songs", detail: "\(songs.count)")

            MacTablePanel {
                VStack(spacing: 0) {
                    MacSongColumnsHeader(
                        artistWidth: nil,
                        albumWidth: albumColumnWidth,
                        showsDownloadColumn: true
                    )
                    Divider()
                        .overlay(Theme.hairline)
                        .padding(.horizontal, 10)

                    VStack(spacing: 1) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                            MacSongRow(
                                song: song,
                                artworkURL: client.resolvedImageURL(
                                    itemID: song.artworkItemID,
                                    maxHeight: 160
                                ),
                                isCurrent: player.currentItem?.id == song.id,
                                index: index + 1,
                                artistWidth: nil,
                                albumWidth: albumColumnWidth,
                                downloadState: downloads.state(for: song.id),
                                downloadAction: {
                                    downloads.toggle(song, client: client)
                                }
                            ) {
                                play(songAt: index)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - Data and actions

    private func reload() async {
        async let loadedAlbums: Void = library.loadAlbums()
        async let loadedSongs: Void = library.loadSongs()
        _ = await (loadedAlbums, loadedSongs)
    }

    private func playAll() {
        _ = player.playFromUser(songs, startingAt: 0)
        if SettingsKeys.shouldAutoOpenNowPlaying {
            navigation.openNowPlaying()
        }
    }

    private func play(songAt index: Int) {
        guard songs.indices.contains(index) else { return }
        if player.playFromUser(songs, startingAt: index) {
            navigation.openNowPlaying()
        }
    }
}
