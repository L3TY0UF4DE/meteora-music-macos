import SwiftUI

/// Global toolbar search results. The search field lives in the window toolbar;
/// this view replaces the current detail root until the query is cleared or a
/// result is opened.
struct MacSearchResultsView: View {
    let query: String
    let client: JellyfinClient

    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var downloads: DownloadStore

    @State private var results = SearchResults()
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?
    @State private var retryNonce = 0

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var taskID: String {
        "\(trimmedQuery)|\(retryNonce)"
    }

    var body: some View {
        GeometryReader { proxy in
            let contentWidth = max(320, proxy.size.width - 72)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    content(width: contentWidth)
                }
                .padding(.horizontal, 36)
                .padding(.top, 22)
                .padding(.bottom, 38)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: taskID) {
            await search()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accentBright)

            Text(trimmedQuery.isEmpty ? "Search" : "Results for “\(trimmedQuery)”")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)

            Spacer()

            if !trimmedQuery.isEmpty {
                Button {
                    navigation.searchText = ""
                } label: {
                    Label("Clear Search", systemImage: "xmark")
                }
                .buttonStyle(MacSecondaryButtonStyle(compact: true))
                .help("Clear the search and return to the library")
            }
        }
        .frame(minHeight: 29)
    }

    @ViewBuilder
    private func content(width: CGFloat) -> some View {
        if trimmedQuery.count < 2 {
            MacStateView(
                symbol: "magnifyingglass",
                title: "Find Your Next Favorite",
                message: trimmedQuery.isEmpty
                    ? "Search for an artist, album, or song from the toolbar."
                    : "Keep typing to search your Jellyfin library."
            )
            .padding(.top, 58)
        } else if isSearching && !hasSearched && errorMessage == nil {
            MacLoadingView(title: "Searching your library…")
                .frame(minHeight: 280)
        } else if let errorMessage {
            MacStateView(
                symbol: "wifi.exclamationmark",
                title: "Search Failed",
                message: errorMessage,
                actionTitle: "Try Again"
            ) {
                retryNonce += 1
            }
            .macPanel(radius: 20)
            .padding(.top, 38)
        } else if hasSearched && results.isEmpty {
            MacStateView(
                symbol: "magnifyingglass",
                title: "No Results for “\(trimmedQuery)”",
                message: "Try a different spelling, or search for another artist, album, or song."
            )
            .macPanel(radius: 20)
            .padding(.top, 38)
        } else if hasSearched {
            resultSections(width: width)
        } else {
            MacLoadingView(title: "Searching your library…")
                .frame(minHeight: 280)
        }
    }

    @ViewBuilder
    private func resultSections(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            if !results.artists.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    MacSectionHeader(title: "Artists", detail: "\(results.artists.count)")

                    MacAdaptiveGrid(
                        count: results.artists.count,
                        availableWidth: width,
                        minimumTileWidth: 150,
                        spacing: 20,
                        rowSpacing: 20
                    ) { index, tileWidth in
                        Button {
                            navigation.push(.artist(results.artists[index]))
                        } label: {
                            MacArtistCard(
                                artist: results.artists[index],
                                client: client,
                                width: tileWidth
                            )
                        }
                        .buttonStyle(MacCardPressStyle())
                    }
                }
            }

            if !results.albums.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    MacSectionHeader(title: "Albums", detail: "\(results.albums.count)")

                    MacAdaptiveGrid(
                        count: results.albums.count,
                        availableWidth: width,
                        minimumTileWidth: 150,
                        spacing: 24,
                        rowSpacing: 26
                    ) { index, tileWidth in
                        Button {
                            navigation.push(.album(results.albums[index]))
                        } label: {
                            MacAlbumCard(
                                album: results.albums[index],
                                client: client,
                                width: tileWidth
                            )
                        }
                        .buttonStyle(MacCardPressStyle())
                    }
                }
            }

            if !results.songs.isEmpty {
                songResults(width: width)
            }
        }
    }

    private func songResults(width: CGFloat) -> some View {
        let showArtist = width >= 700
        let showAlbum = width >= 900
        let artistWidth: CGFloat? = showArtist ? (showAlbum ? 168 : 150) : nil
        let albumWidth: CGFloat? = showAlbum ? min(228, max(170, width * 0.22)) : nil

        return VStack(alignment: .leading, spacing: 14) {
            MacSectionHeader(title: "Songs", detail: "\(results.songs.count)")

            MacTablePanel {
                VStack(spacing: 0) {
                    MacSongColumnsHeader(
                        artistWidth: artistWidth,
                        albumWidth: albumWidth,
                        showsDownloadColumn: true
                    )
                    Divider()
                        .overlay(Theme.hairline)
                        .padding(.horizontal, 10)

                    VStack(spacing: 1) {
                        ForEach(Array(results.songs.enumerated()), id: \.element.id) { index, song in
                            MacSongRow(
                                song: song,
                                artworkURL: client.resolvedImageURL(
                                    itemID: song.artworkItemID,
                                    maxHeight: 160
                                ),
                                isCurrent: player.currentItem?.id == song.id,
                                index: index + 1,
                                artistWidth: artistWidth,
                                albumWidth: albumWidth,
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

    // MARK: - Search and playback

    private func play(songAt index: Int) {
        guard results.songs.indices.contains(index) else { return }
        if player.playFromUser(results.songs, startingAt: index) {
            navigation.openNowPlaying()
        }
    }

    private func search() async {
        let term = trimmedQuery
        guard term.count >= 2, let userID = sessionStore.session?.userID else {
            results = SearchResults()
            isSearching = false
            hasSearched = false
            errorMessage = nil
            return
        }

        isSearching = true
        hasSearched = false
        errorMessage = nil
        results = SearchResults()

        do {
            try await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            let found = try await client.search(term: term, userID: userID)
            guard !Task.isCancelled else { return }
            results = found
            hasSearched = true
            isSearching = false
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
            hasSearched = true
            isSearching = false
        }
    }
}
