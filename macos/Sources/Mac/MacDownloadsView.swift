import AppKit
import SwiftUI

/// The desktop "Downloads" library: everything stored on this Mac for offline
/// listening, grouped by album, with play, remove and reveal-in-Finder
/// actions. It reads straight from `DownloadStore`, so it keeps working when
/// the Jellyfin server is unreachable.
struct MacDownloadsView: View {
    let client: JellyfinClient

    @EnvironmentObject private var downloads: DownloadStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var navigation: MacNavigation

    @State private var showRemoveAllConfirmation = false

    private struct AlbumGroup: Identifiable {
        let key: String
        let title: String
        let artist: String?
        let artworkID: String
        let tracks: [MediaItem]

        var id: String { key }

        var totalDuration: Double {
            tracks.reduce(0) { $0 + $1.duration }
        }
    }

    /// Downloaded tracks grouped under their album, in download order. Tracks
    /// within an album follow the album's own track order.
    private var groups: [AlbumGroup] {
        var order: [String] = []
        var buckets: [String: [MediaItem]] = [:]

        for record in downloads.records {
            let item = record.item
            let key = item.albumId ?? item.album ?? "singles"
            if buckets[key] == nil {
                buckets[key] = []
                order.append(key)
            }
            buckets[key]?.append(item)
        }

        return order.map { key in
            let tracks = (buckets[key] ?? []).sorted { lhs, rhs in
                let left = lhs.indexNumber ?? Int.max
                let right = rhs.indexNumber ?? Int.max
                if left == right { return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending }
                return left < right
            }
            let first = tracks.first
            return AlbumGroup(
                key: key,
                title: first?.album ?? "Singles",
                artist: first?.artistLine,
                artworkID: first?.artworkItemID ?? key,
                tracks: tracks
            )
        }
    }

    var body: some View {
        ZStack {
            MacBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    header

                    if downloads.hasPendingDownloads {
                        downloadActivityPanel
                    }

                    if downloads.records.isEmpty {
                        if downloads.hasPendingDownloads {
                            Text("Finished tracks will appear here as each one completes.")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.textTertiary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 10)
                        } else {
                            emptyState
                                .frame(maxWidth: .infinity)
                                .padding(.top, 56)
                        }
                    } else {
                        ForEach(groups) { group in
                            groupSection(group)
                        }
                    }
                }
                .padding(.horizontal, 36)
                .padding(.top, 26)
                .padding(.bottom, 38)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .confirmationDialog(
            "Remove all downloads?",
            isPresented: $showRemoveAllConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove All Downloads", role: .destructive) {
                downloads.removeAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All downloaded audio, artwork and lyrics stored on this Mac will be deleted. Your Jellyfin library is untouched.")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .bottom, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Downloads")
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)

                Text(summary)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer(minLength: 0)

            if !downloads.records.isEmpty {
                Button {
                    showRemoveAllConfirmation = true
                } label: {
                    Label("Remove All", systemImage: "trash")
                }
                .buttonStyle(MacSecondaryButtonStyle(compact: true))
                .help("Delete every downloaded track from this Mac")
            }

            Button {
                revealInFinder()
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            .buttonStyle(MacSecondaryButtonStyle(compact: true))
            .help("Show the downloads folder in Finder")
        }
    }

    private var summary: String {
        if downloads.hasPendingDownloads {
            return "\(downloads.batchCompletedCount) of \(downloads.batchTotalCount) tracks finished in this queue · saved to this Mac as they complete"
        }
        guard !downloads.records.isEmpty else {
            return "Nothing downloaded yet"
        }
        let count = downloads.records.count
        let trackPart = count == 1 ? "1 track" : "\(count) tracks"
        return "\(trackPart) · \(downloads.formattedTotalSize) stored on this Mac · plays without a connection"
    }

    // MARK: - Live download activity

    /// Pinned at the top of the Downloads tab while anything is queued or in
    /// progress: overall progress bar, percentage and the tracks currently
    /// transferring. Reads live DownloadStore state, which lives outside this
    /// view, so switching tabs never interrupts or hides the queue.
    private var downloadActivityPanel: some View {
        let progress = downloads.overallDownloadProgress
        let percent = Int((progress * 100).rounded())
        let active = downloads.activeItems
        let queuedCount = downloads.queuedDownloadCount
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Theme.accent.opacity(0.20))
                        .frame(width: 36, height: 36)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.accentBright)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(activityTitle)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(activitySubtitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 10)

                Text("\(percent)%")
                    .font(.system(size: 19, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .accessibilityLabel("\(percent) percent complete")

                Button("Cancel All") {
                    downloads.cancelAllPending()
                }
                .buttonStyle(MacSecondaryButtonStyle(compact: true))
                .help("Cancel every active and queued download")
                .accessibilityLabel("Cancel all downloads")
            }

            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(Theme.accentBright)
                .accessibilityLabel("Overall download progress")
                .accessibilityValue("\(percent) percent")

            if !active.isEmpty {
                VStack(spacing: 8) {
                    ForEach(active, id: \.id) { item in
                        activeDownloadRow(item)
                    }
                }
                .padding(.top, 2)
            }

            if queuedCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                    Text("\(queuedCount) more queued — downloads keep going while you switch tabs.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(.top, 1)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.accent.opacity(0.16), Color.white.opacity(0.035)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.accentBright.opacity(0.28), lineWidth: 0.9)
        }
    }

    private var activityTitle: String {
        let active = downloads.activeDownloadCount
        let total = downloads.batchTotalCount
        if active > 0 {
            return "Downloading \(active) of \(total) tracks"
        }
        return "Preparing \(total) tracks…"
    }

    private var activitySubtitle: String {
        let total = downloads.batchTotalCount
        let done = downloads.batchCompletedCount
        let queued = downloads.queuedDownloadCount
        var parts: [String] = ["\(done) of \(total) done"]
        if queued > 0 { parts.append("\(queued) queued") }
        let remaining = max(0, downloads.batchPlannedBytes - downloads.batchCompletedBytes)
        if remaining > 0 {
            parts.append("about " + ByteCountFormatter.string(fromByteCount: remaining, countStyle: .file) + " to go")
        }
        return parts.joined(separator: " · ")
    }

    private func activeDownloadRow(_ item: MediaItem) -> some View {
        let fraction = downloads.activeProgress[item.id] ?? 0
        let percent = Int((fraction * 100).rounded())
        return HStack(spacing: 10) {
            MacArtworkView(
                url: downloads.localArtworkURL(forArtworkID: item.artworkItemID)
                    ?? client.resolvedImageURL(itemID: item.artworkItemID, maxHeight: 120),
                size: 30,
                cornerRadius: 6,
                symbol: "music.note"
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(item.artistLine ?? "Unknown artist")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(percent)%")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.accentBright)
                }

                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(Theme.accentBright)
                    .controlSize(.mini)
                    .accessibilityLabel("\(item.name) download progress")
                    .accessibilityValue("\(percent) percent")
            }
        }
    }

    private var emptyState: some View {
        MacStateView(
            symbol: "arrow.down.circle",
            title: "No Downloads Yet",
            message: "Open an album and choose Download (or click the download arrow on any track) to keep the original audio, artwork and lyrics on this Mac. Downloaded music plays with no connection.",
            actionTitle: "Browse Albums"
        ) {
            navigation.sidebar = .albums
        }
    }

    // MARK: - Album group

    private func groupSection(_ group: AlbumGroup) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                MacArtworkView(
                    url: downloads.localArtworkURL(forArtworkID: group.artworkID)
                        ?? client.resolvedImageURL(itemID: group.artworkID, maxHeight: 180),
                    size: 56,
                    cornerRadius: 10,
                    symbol: "opticaldisc.fill"
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(metaLine(for: group))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Button {
                    play(group.tracks, startingAt: 0)
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(MacAccentButtonStyle(compact: true))
                .help("Play the downloaded tracks of \(group.title)")

                Button(role: .destructive) {
                    downloads.remove(group.tracks)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(MacIconButtonStyle(size: 30))
                .help("Remove this album's download")
                .accessibilityLabel("Remove downloaded album \(group.title)")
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
                        ForEach(Array(group.tracks.enumerated()), id: \.element.id) { index, track in
                            MacSongRow(
                                song: track,
                                artworkURL: downloads.localArtworkURL(forArtworkID: track.artworkItemID)
                                    ?? client.resolvedImageURL(itemID: track.artworkItemID, maxHeight: 160),
                                isCurrent: player.currentItem?.id == track.id,
                                index: track.indexNumber ?? (index + 1),
                                artistWidth: nil,
                                albumWidth: nil,
                                showsQualitySubtitle: !track.stats.isEmpty,
                                downloadState: downloads.state(for: track.id),
                                downloadAction: {
                                    downloads.toggle(track, client: client)
                                }
                            ) {
                                play(group.tracks, startingAt: index)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func metaLine(for group: AlbumGroup) -> String {
        var parts: [String] = []
        if let artist = group.artist, !artist.isEmpty { parts.append(artist) }
        parts.append(group.tracks.count == 1 ? "1 track" : "\(group.tracks.count) tracks")
        parts.append(Fmt.time(group.totalDuration))
        return parts.joined(separator: " · ")
    }

    // MARK: - Actions

    private func play(_ tracks: [MediaItem], startingAt index: Int) {
        guard tracks.indices.contains(index) else { return }
        _ = player.playFromUser(tracks, startingAt: index)
        if SettingsKeys.shouldAutoOpenNowPlaying {
            navigation.openNowPlaying()
        }
    }

    private func revealInFinder() {
        downloads.ensureStorage()
        NSWorkspace.shared.activateFileViewerSelecting([downloads.rootURL])
    }
}
