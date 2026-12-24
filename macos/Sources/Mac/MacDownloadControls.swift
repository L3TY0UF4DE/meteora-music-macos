import SwiftUI

/// Small visual for one track's offline state — used in rows, the album page,
/// the Now Playing transport and the Downloads library.
struct MacDownloadGlyph: View {
    let state: DownloadState
    var size: CGFloat = 15

    var body: some View {
        Group {
            switch state {
            case .notDownloaded:
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(.white.opacity(0.52))
            case .queued:
                Image(systemName: "clock")
                    .font(.system(size: size - 1, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            case .downloading(let progress):
                ZStack {
                    Circle()
                        .stroke(.white.opacity(0.18), lineWidth: 1.6)
                    if let progress {
                        Circle()
                            .trim(from: 0, to: max(0.04, min(1, progress)))
                            .stroke(
                                Theme.accentBright,
                                style: StrokeStyle(lineWidth: 2, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                    } else {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.68)
                    }
                }
                .frame(width: size, height: size)
            case .downloaded:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(Theme.accentBright)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: size - 1, weight: .medium))
                    .foregroundStyle(.orange)
            }
        }
        .frame(width: size + 2, height: size + 2)
        .animation(.easeOut(duration: 0.15), value: state)
    }
}

/// The clickable row-sized download control. Clicking downloads, cancels,
/// retries or removes according to the current state; help and accessibility
/// labels spell out which.
struct MacDownloadButton: View {
    let state: DownloadState
    var size: CGFloat = 15
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            MacDownloadGlyph(state: state, size: size)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(state.helpText)
        .accessibilityLabel(state.actionLabel)
    }
}

/// Compact live status for a bulk download queue: "Downloading 3 · 12 queued"
/// plus a Cancel All action. Hidden while nothing is queued or in progress.
struct MacDownloadQueueStatus: View {
    @EnvironmentObject private var downloads: DownloadStore

    var body: some View {
        if downloads.hasPendingDownloads {
            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.mini)
                Text(statusText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                Button("Cancel All") {
                    downloads.cancelAllPending()
                }
                .buttonStyle(MacSecondaryButtonStyle(compact: true))
                .help("Cancel all active and queued downloads")
                .accessibilityLabel("Cancel all downloads")
            }
        }
    }

    private var statusText: String {
        let active = downloads.activeDownloadCount
        let queued = downloads.queuedDownloadCount
        var parts: [String] = []
        parts.append(active > 0 ? "Downloading \(active)" : "Preparing downloads")
        if queued > 0 { parts.append("\(queued) queued") }
        return parts.joined(separator: " · ")
    }
}

/// Circular selection marker shown on album tiles while choosing albums to
/// download in bulk.
struct MacSelectionMarker: View {
    let isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(isSelected ? Theme.accentBright : Color.white.opacity(0.92))
            .shadow(color: .black.opacity(0.60), radius: 4, y: 1)
            .padding(8)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}

/// Selection action bar shared by the Songs and Albums library pages while a
/// bulk download selection is active.
struct MacBulkSelectionBar: View {
    let selectedCount: Int
    let selectAllTitle: String
    let downloadTitle: String
    let downloadDisabled: Bool
    let onSelectAll: () -> Void
    let onDownload: () -> Void
    let onDone: () -> Void
    var isPreparing = false

    var body: some View {
        HStack(spacing: 8) {
            Text("\(selectedCount) selected")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selectedCount == 0 ? Theme.textTertiary : Theme.accentBright)
                .monospacedDigit()
                .accessibilityLabel("\(selectedCount) selected")

            Button(selectAllTitle, action: onSelectAll)
                .buttonStyle(MacSecondaryButtonStyle(compact: true))
                .help(selectAllTitle == "Deselect All"
                      ? "Clear the selection"
                      : "Select everything in the list")

            if isPreparing {
                ProgressView()
                    .controlSize(.mini)
            }

            Button(action: onDownload) {
                Label(downloadTitle, systemImage: "arrow.down.circle")
            }
            .buttonStyle(MacAccentButtonStyle(compact: true))
            .disabled(downloadDisabled)
            .help("Download the selected items for offline listening")

            Button("Done", action: onDone)
                .buttonStyle(MacSecondaryButtonStyle(compact: true))
                .help("Leave selection mode")
        }
    }
}
