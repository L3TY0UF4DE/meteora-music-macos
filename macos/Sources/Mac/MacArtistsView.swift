import SwiftUI

struct MacArtistsView: View {
    let client: JellyfinClient

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var navigation: MacNavigation

    private var albumCountsByArtist: [String: Int] {
        guard library.albumsState == .loaded else { return [:] }
        var counts: [String: Int] = [:]
        for album in library.albums {
            guard let artist = album.artistLine?.lowercased(), !artist.isEmpty else { continue }
            counts[artist, default: 0] += 1
        }
        return counts
    }

    private var summaryText: String {
        if library.artistsState == .loaded {
            return library.artists.count == 1
                ? "1 artist in your library"
                : "\(library.artists.count) artists in your library"
        }
        return "Artists in your library"
    }

    private var inlineError: String? {
        if let refreshError = library.refreshError, !library.artists.isEmpty {
            return refreshError
        }
        if !library.artists.isEmpty, case .failed(let message) = library.albumsState {
            return "Album counts unavailable — \(message)"
        }
        return nil
    }

    var body: some View {
        GeometryReader { proxy in
            let contentWidth = max(320, proxy.size.width - 72)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 8) {
                        Image(systemName: "music.mic")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.accentBright)
                        Text(summaryText)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                    }
                    .frame(height: 22)

                    if let inlineError {
                        MacErrorBanner(message: inlineError) {
                            Task { await reloadAll(force: true) }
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
            Task {
                async let artists: Void = library.loadArtists()
                async let albums: Void = library.loadAlbums()
                _ = await (artists, albums)
            }
        }
    }

    private func reloadAll(force: Bool) async {
        async let artists: Void = library.loadArtists(force: force)
        async let albums: Void = library.loadAlbums(force: force)
        _ = await (artists, albums)
    }

    @ViewBuilder
    private func content(width: CGFloat) -> some View {
        if library.artists.isEmpty {
            switch library.artistsState {
            case .idle, .loading:
                MacLoadingView(title: "Fetching your artists…")
                    .frame(minHeight: 260)
            case .failed(let message):
                MacStateView(
                    symbol: "wifi.exclamationmark",
                    title: "Couldn't Load Artists",
                    message: message,
                    actionTitle: "Try Again"
                ) {
                    Task { await library.loadArtists(force: true) }
                }
                .macPanel(radius: 20)
                .frame(minHeight: 270)
            case .loaded:
                MacStateView(
                    symbol: "music.mic",
                    title: "No Artists Yet",
                    message: "Artists appear here once music has been added to your Jellyfin library.",
                    actionTitle: "Refresh"
                ) {
                    Task { await reloadAll(force: true) }
                }
                .macPanel(radius: 20)
                .frame(minHeight: 270)
            }
        } else {
            let counts = albumCountsByArtist
            MacAdaptiveGrid(
                count: library.artists.count,
                availableWidth: width,
                minimumTileWidth: 150,
                spacing: 20,
                rowSpacing: 20
            ) { index, tileWidth in
                let artist = library.artists[index]
                Button {
                    navigation.push(.artist(artist))
                } label: {
                    MacArtistCard(
                        artist: artist,
                        client: client,
                        width: tileWidth,
                        albumCount: counts[artist.name.lowercased()]
                    )
                }
                .buttonStyle(MacCardPressStyle())
            }
        }
    }
}
