import SwiftUI

/// Column header for a desktop song table. Fixed-width columns line up with
/// `MacSongRow`; the title column takes the remaining width.
struct MacSongColumnsHeader: View {
    var artistWidth: CGFloat?
    var albumWidth: CGFloat?
    var showsDownloadColumn = false

    var body: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 24)
            Color.clear.frame(width: 38)

            Text("TITLE")
                .frame(maxWidth: .infinity, alignment: .leading)

            if let artistWidth {
                Text("ARTIST")
                    .frame(width: artistWidth, alignment: .leading)
            }
            if let albumWidth {
                Text("ALBUM")
                    .frame(width: albumWidth, alignment: .leading)
            }

            Text("TIME")
                .frame(width: 42, alignment: .trailing)

            if showsDownloadColumn {
                Color.clear.frame(width: 26)
            }
        }
        .font(.system(size: 9.5, weight: .semibold))
        .tracking(1.0)
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .accessibilityHidden(true)
    }
}

/// One clickable desktop track row. Optional Artist and Album columns let the
/// same component serve the Songs library, artist pages, and search results.
/// When a download state is supplied the row shows an offline control at the
/// right edge (download, progress, cancel, remove or retry).
struct MacSongRow: View {
    let song: MediaItem
    let artworkURL: URL?
    let isCurrent: Bool
    var index: Int?
    var artistWidth: CGFloat?
    var albumWidth: CGFloat?
    var showsQualitySubtitle = false
    /// Non-nil while the list is in selection mode: shows a checkbox in place
    /// of the track number and the row click toggles selection.
    var selectionState: Bool? = nil
    var downloadState: DownloadState? = nil
    var downloadAction: (() -> Void)? = nil
    let action: () -> Void

    @State private var hovering = false

    private var accessibilityText: String {
        var parts = [song.name]
        if let artist = song.artistLine { parts.append(artist) }
        if let album = song.album { parts.append(album) }
        parts.append(Fmt.time(song.duration))
        if let selectionState {
            parts.append(selectionState ? "selected" : "not selected")
        }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: action) {
                rowContent
            }
            .buttonStyle(.plain)
            .help(selectionState == nil ? "Play \(song.name)" : (selectionState == true ? "Deselect \(song.name)" : "Select \(song.name)"))
            .accessibilityLabel(accessibilityText)
            .accessibilityHint(selectionState == nil ? "Plays this song" : "Toggles selection")

            if let downloadState, let downloadAction {
                MacDownloadButton(state: downloadState, size: 15, action: downloadAction)
                    .opacity(hovering || downloadState != .notDownloaded ? 1 : 0.62)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isCurrent
                        ? Theme.accent.opacity(0.14)
                        : Color.white.opacity(hovering ? 0.050 : 0)
                )
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .contextMenu { MacQueueMenuItems(songs: [song]) }
    }

    private var rowContent: some View {
        HStack(spacing: 12) {
            ZStack {
                if let selectionState {
                    Image(systemName: selectionState ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(
                            selectionState ? Theme.accentBright : Color.white.opacity(0.42)
                        )
                } else if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(Theme.accentBright)
                } else if let index {
                    Text("\(index)")
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .font(.system(size: 11.5, weight: .semibold))
            .monospacedDigit()
            .frame(width: 24, alignment: .trailing)

            MacArtworkView(
                url: artworkURL,
                size: 38,
                cornerRadius: 6,
                symbol: "music.note"
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(song.name)
                    .font(.system(size: 13.5, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(isCurrent ? Theme.accentBright : Color.white)
                    .lineLimit(1)

                if showsQualitySubtitle {
                    Text(song.stats.summary)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let artistWidth {
                Text(song.artistLine ?? "Unknown artist")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .frame(width: artistWidth, alignment: .leading)
            }

            if let albumWidth {
                Text(song.album ?? "—")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .frame(width: albumWidth, alignment: .leading)
            }

            Text(Fmt.time(song.duration))
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 42, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Rounded glass container for a table of rows.
struct MacTablePanel<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.028))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.070), lineWidth: 0.8)
            }
    }
}

/// Section title in the desktop content column.
struct MacSectionHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 19, weight: .bold))
                .tracking(-0.2)
                .foregroundStyle(.white)
            if let detail {
                Text(detail)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 0)
        }
    }
}
