import SwiftUI

/// Desktop album page: a side-by-side cover/metadata hero over ambient artwork,
/// with a full track table that includes real audio-detail subtitles.
struct MacAlbumDetailView: View {
    let album: MediaItem
    let client: JellyfinClient

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var downloads: DownloadStore

    @State private var tracks: [MediaItem] = []
    @State private var tracksState: LoadState = .idle
    @State private var showRemoveDownloadConfirmation = false

    private var artworkURL: URL? {
        client.resolvedImageURL(itemID: album.artworkItemID, maxHeight: 900)
    }

    private var downloadedCount: Int {
        tracks.filter { downloads.isDownloaded($0.id) }.count
    }

    private var downloadingCount: Int {
        tracks.filter {
            switch downloads.state(for: $0.id) {
            case .queued, .downloading: return true
            default: return false
            }
        }.count
    }

    private var totalDuration: Double {
        tracks.reduce(0) { $0 + $1.duration }
    }

    private var metaLine: String {
        var parts: [String] = []
        if let year = album.productionYear { parts.append(String(year)) }
        if !tracks.isEmpty {
            parts.append(tracks.count == 1 ? "1 track" : "\(tracks.count) tracks")
            parts.append(Fmt.time(totalDuration))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ZStack(alignment: .top) {
            MacBackground()

            MacAmbientArtwork(url: artworkURL, maxPixelSize: 150)
                .frame(height: 500)
                .opacity(0.58)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .black.opacity(0.70), location: 0.42),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)

            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    hero
                        .padding(.top, 26)

                    tracksSection
                }
                .padding(.horizontal, 36)
                .padding(.bottom, 38)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task { await loadTracks() }
        .confirmationDialog(
            "Remove downloaded album?",
            isPresented: $showRemoveDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove Download", role: .destructive) {
                downloads.remove(tracks)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The audio files, artwork and lyrics stored on this Mac for “\(album.name)” will be deleted. Your Jellyfin library is untouched.")
        }
    }

    // MARK: - Hero

    private var hero: some View {
        HStack(alignment: .bottom, spacing: 28) {
            MacArtworkView(
                url: artworkURL,
                size: 250,
                cornerRadius: 16,
                symbol: "opticaldisc.fill"
            )
            .shadow(color: .black.opacity(0.52), radius: 30, y: 16)
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(0.13), lineWidth: 0.9)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("ALBUM")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(Theme.accentBright)

                Text(album.name)
                    .font(.system(size: 31, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Text(album.artistLine ?? "Unknown artist")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.accentBright)
                    .lineLimit(1)

                if !metaLine.isEmpty {
                    Text(metaLine)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }

                if !album.stats.isEmpty {
                    Label(album.stats.summary, systemImage: "waveform")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.80))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 27)
                        .background(.white.opacity(0.065), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(.white.opacity(0.09), lineWidth: 0.7)
                        }
                        .padding(.top, 2)
                }

                HStack(spacing: 10) {
                    Button {
                        playCollection(shuffled: false)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                            .frame(width: 112)
                    }
                    .buttonStyle(MacAccentButtonStyle())
                    .disabled(tracks.isEmpty)
                    .opacity(tracks.isEmpty ? 0.45 : 1)
                    .help("Play this album")

                    Button {
                        playCollection(shuffled: true)
                    } label: {
                        Label("Shuffle", systemImage: "shuffle")
                            .frame(width: 118)
                    }
                    .buttonStyle(MacSecondaryButtonStyle())
                    .disabled(tracks.isEmpty)
                    .opacity(tracks.isEmpty ? 0.45 : 1)
                    .help("Shuffle this album")

                    downloadAlbumControl
                }
                .padding(.top, 10)
            }
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Offline download

    /// The album-level download control: "Download" (fetch missing tracks),
    /// a live progress state while downloading, or "Downloaded" (click offers
    /// to remove the album's files from this Mac).
    @ViewBuilder
    private var downloadAlbumControl: some View {
        if !tracks.isEmpty && downloadedCount == tracks.count {
            Button {
                showRemoveDownloadConfirmation = true
            } label: {
                Label("Downloaded", systemImage: "checkmark.circle.fill")
                    .frame(width: 136)
            }
            .buttonStyle(MacSecondaryButtonStyle())
            .help("Downloaded — click to remove this album's download")
            .accessibilityLabel("Downloaded")
            .accessibilityHint("Removes this album's downloaded files from this Mac")
        } else if downloadingCount > 0 {
            Button {
                for track in tracks { downloads.cancel(track.id) }
            } label: {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Downloading \(downloadedCount)/\(tracks.count)")
                        .monospacedDigit()
                }
                .frame(width: 148)
            }
            .buttonStyle(MacSecondaryButtonStyle())
            .help("Downloading — click to cancel active downloads")
            .accessibilityLabel("Cancel active downloads")
        } else {
            Button {
                downloads.download(tracks, client: client)
            } label: {
                Label(
                    downloadedCount > 0 ? "Download Rest" : "Download",
                    systemImage: "arrow.down.circle"
                )
                .frame(width: 136)
            }
            .buttonStyle(MacSecondaryButtonStyle())
            .disabled(tracks.isEmpty)
            .opacity(tracks.isEmpty ? 0.45 : 1)
            .help("Download this album for offline listening")
            .accessibilityLabel(downloadedCount > 0 ? "Download remaining tracks" : "Download album")
        }
    }

    // MARK: - Tracks

    @ViewBuilder
    private var tracksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            MacSectionHeader(
                title: "Tracks",
                detail: tracks.isEmpty ? nil : "\(tracks.count)"
            )

            switch tracksState {
            case .idle, .loading where tracks.isEmpty:
                MacLoadingView(title: "Loading tracks…")
                    .frame(minHeight: 180)

            case .failed(let message) where tracks.isEmpty:
                MacStateView(
                    symbol: "wifi.exclamationmark",
                    title: "Couldn't Load Tracks",
                    message: message,
                    actionTitle: "Try Again"
                ) {
                    Task { await loadTracks(force: true) }
                }
                .macPanel(radius: 18)

            case .loaded where tracks.isEmpty:
                MacStateView(
                    symbol: "music.note",
                    title: "No Tracks",
                    message: "This album doesn't have any playable tracks on your server."
                )
                .macPanel(radius: 18)

            default:
                if let refreshError = library.refreshError {
                    MacErrorBanner(message: refreshError) {
                        Task { await loadTracks(force: true) }
                    }
                }

                MacTablePanel {
                    VStack(spacing: 0) {
                        MacSongColumnsHeader(
                            artistWidth: nil,
                            albumWidth: nil,
                            showsDownloadColumn: true
                        )
                        Divider()
                            .overlay(Theme.hairline)
                            .padding(.horizontal, 10)

                        VStack(spacing: 1) {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                                MacSongRow(
                                    song: track,
                                    artworkURL: client.resolvedImageURL(
                                        itemID: track.artworkItemID,
                                        maxHeight: 160
                                    ),
                                    isCurrent: player.currentItem?.id == track.id,
                                    index: track.indexNumber ?? (index + 1),
                                    artistWidth: nil,
                                    albumWidth: nil,
                                    showsQualitySubtitle: true,
                                    downloadState: downloads.state(for: track.id),
                                    downloadAction: {
                                        downloads.toggle(track, client: client)
                                    }
                                ) {
                                    play(trackAt: index)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    // MARK: - Data and actions

    private func loadTracks(force: Bool = false) async {
        if tracksState == .loading { return }
        if tracksState == .loaded, !force { return }
        guard let userID = sessionStore.session?.userID else {
            tracksState = .failed("Your Jellyfin session is no longer available.")
            return
        }
        tracksState = .loading
        do {
            let loaded = try await client.tracks(inAlbum: album.id, userID: userID)
            guard !Task.isCancelled else { return }
            tracks = loaded
            tracksState = .loaded
        } catch {
            guard !Task.isCancelled else { return }
            tracksState = .failed(error.localizedDescription)
        }
    }

    private func play(trackAt index: Int) {
        guard tracks.indices.contains(index) else { return }
        if player.playFromUser(tracks, startingAt: index) {
            navigation.openNowPlaying()
        }
    }

    private func playCollection(shuffled: Bool) {
        guard !tracks.isEmpty else { return }
        let queue = shuffled ? tracks.shuffled() : tracks
        _ = player.playFromUser(queue, startingAt: 0)
        if SettingsKeys.shouldAutoOpenNowPlaying {
            navigation.openNowPlaying()
        }
    }
}
