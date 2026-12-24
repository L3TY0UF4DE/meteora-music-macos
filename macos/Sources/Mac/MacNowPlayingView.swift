import SwiftUI

/// Full desktop player page, pushed inside the main window's navigation stack.
/// The sidebar and library remain underneath; the window's native Back button
/// returns to the exact album or artist the listener came from.
struct MacNowPlayingView: View {
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var downloads: DownloadStore

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ambientBackground

                if let track = player.currentItem {
                    HStack(alignment: .top, spacing: 28) {
                        leftColumn(for: track, size: proxy.size)
                            .frame(width: leftWidth(for: proxy.size))

                        rightPanel(for: track)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.horizontal, 32)
                    .padding(.top, 22)
                    .padding(.bottom, 24)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                } else {
                    emptyState
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onExitCommand {
            navigation.closeNowPlaying()
        }
    }

    private func leftWidth(for size: CGSize) -> CGFloat {
        min(470, max(380, size.width * 0.42))
    }

    private var upcomingCount: Int {
        max(0, player.queue.count - player.index - 1)
    }

    // MARK: - Ambient backdrop

    private var ambientBackground: some View {
        ZStack {
            Color.black

            if let track = player.currentItem,
               let url = client?.resolvedImageURL(itemID: track.artworkItemID, maxHeight: 300) {
                MacAmbientArtwork(url: url, maxPixelSize: 180)
            }

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.30), location: 0.0),
                    .init(color: .black.opacity(0.50), location: 0.40),
                    .init(color: .black.opacity(0.86), location: 0.78),
                    .init(color: .black.opacity(0.95), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [Theme.accent.opacity(0.17), .clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
    }

    private var client: JellyfinClient? {
        sessionStore.client()
    }

    // MARK: - Player column

    private func leftColumn(for track: MediaItem, size: CGSize) -> some View {
        let columnWidth = leftWidth(for: size)
        let artSize = min(428, max(220, size.height - 312), columnWidth)
        let artURL = client?.resolvedImageURL(itemID: track.artworkItemID, maxHeight: 1000)

        return VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)

            MacArtworkView(
                url: artURL,
                size: artSize,
                cornerRadius: 22,
                symbol: "music.note"
            )
            .shadow(color: .black.opacity(0.56), radius: 32, y: 16)
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.white.opacity(0.13), lineWidth: 0.9)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.bottom, 18)

            VStack(alignment: .leading, spacing: 3) {
                Text(track.name)
                    .font(.system(size: 25, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                Text(metadataLine(for: track))
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            MacNowPlayingScrubber()
                .padding(.top, 13)
                .padding(.bottom, 13)

            transport
                .padding(.bottom, 13)

            if let errorMessage = player.errorMessage {
                errorPanel(message: errorMessage)
            } else {
                MacQualityCard(stats: track.stats, expanded: true)
            }

            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func metadataLine(for track: MediaItem) -> String {
        let parts = [track.artistLine, track.album].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return parts.isEmpty ? "Unknown artist" : parts.joined(separator: " • ")
    }

    private var transport: some View {
        HStack(spacing: 16) {
            Spacer(minLength: 0)

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
            }
            .buttonStyle(MacIconButtonStyle(size: 36))
            .disabled(!player.hasPrevious)
            .opacity(player.hasPrevious ? 0.92 : 0.26)
            .help("Previous Track (⌘←)")
            .accessibilityLabel("Previous track")

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(.white)
                        .frame(width: 54, height: 54)
                        .shadow(color: .black.opacity(0.36), radius: 14, y: 7)
                    if player.isBuffering {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.black)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.black)
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(player.isPlaying ? "Pause (Space)" : "Play (Space)")
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
            }
            .buttonStyle(MacIconButtonStyle(size: 36))
            .disabled(!player.hasNext)
            .opacity(player.hasNext ? 0.92 : 0.26)
            .help("Next Track (⌘→)")
            .accessibilityLabel("Next track")

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    navigation.nowPlayingPanel = navigation.nowPlayingPanel == .lyrics
                        ? .queue
                        : .lyrics
                }
            } label: {
                Image(systemName: navigation.nowPlayingPanel == .lyrics
                    ? "quote.bubble.fill"
                    : "quote.bubble")
            }
            .buttonStyle(
                MacIconButtonStyle(
                    size: 36,
                    active: navigation.nowPlayingPanel == .lyrics
                )
            )
            .help(navigation.nowPlayingPanel == .lyrics ? "Show Up Next" : "Show Lyrics")
            .accessibilityLabel(
                navigation.nowPlayingPanel == .lyrics ? "Hide lyrics" : "Show lyrics"
            )

            if let track = player.currentItem, let client {
                let state = downloads.state(for: track.id)
                Button {
                    downloads.toggle(track, client: client)
                } label: {
                    MacDownloadGlyph(state: state, size: 15)
                }
                .buttonStyle(MacIconButtonStyle(size: 36, active: downloads.isDownloaded(track.id)))
                .help(state.helpText)
                .accessibilityLabel(state.actionLabel)
            }

            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
    }

    private func errorPanel(message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Couldn't Play This Track")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.58))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Try Again") {
                    player.retryCurrentTrack()
                }
                .buttonStyle(MacAccentButtonStyle(compact: true))

                Button("Dismiss") {
                    player.errorMessage = nil
                }
                .buttonStyle(MacSecondaryButtonStyle(compact: true))
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.085),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.8)
        }
    }

    // MARK: - Right panel

    private func rightPanel(for track: MediaItem) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Now Playing panel", selection: $navigation.nowPlayingPanel) {
                    ForEach(NowPlayingPanel.allCases) { panel in
                        Text(panel.title).tag(panel)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 208)

                Spacer(minLength: 0)

                Text(statusText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()
                .overlay(Theme.hairline)

            Group {
                switch navigation.nowPlayingPanel {
                case .lyrics:
                    MacLyricsPanel(track: track, client: client)
                case .queue:
                    MacQueuePanel(client: client)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            LinearGradient(
                colors: [
                    Color.white.opacity(0.075),
                    Color.white.opacity(0.032)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.105), lineWidth: 0.9)
        }
        .shadow(color: .black.opacity(0.24), radius: 24, y: 12)
    }

    private var statusText: String {
        switch navigation.nowPlayingPanel {
        case .lyrics:
            return "Jellyfin lyrics"
        case .queue:
            return upcomingCount == 0 ? "Queue" : "\(upcomingCount) up next"
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Theme.accent.opacity(0.35), Theme.accent.opacity(0.08), .clear],
                            center: .center,
                            startRadius: 6,
                            endRadius: 95
                        )
                    )
                    .frame(width: 190, height: 190)
                Circle()
                    .fill(.white.opacity(0.055))
                    .frame(width: 88, height: 88)
                Circle()
                    .strokeBorder(.white.opacity(0.11), lineWidth: 0.8)
                    .frame(width: 88, height: 88)
                Image(systemName: "music.note")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Theme.accentBright)
            }

            Text("Nothing Playing")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .padding(.top, 6)

            Text("Choose a song in Meteora Music to start listening.")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Theme.textSecondary)

            Button("Open Library") {
                navigation.closeNowPlaying()
            }
            .buttonStyle(MacAccentButtonStyle())
            .padding(.top, 10)
        }
    }
}

// MARK: - High-frequency scrubber

/// Observes only the playback clock, so the rest of the Now Playing page
/// doesn't re-render four times per second.
private struct MacNowPlayingScrubber: View {
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var clock: PlaybackClock

    @State private var scrubTime: Double = 0
    @State private var isScrubbing = false

    private var duration: Double { max(clock.duration, 0) }

    private var displayedTime: Double {
        isScrubbing ? scrubTime : min(clock.currentTime, max(duration, 0))
    }

    var body: some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubTime : min(clock.currentTime, max(duration, 1)) },
                    set: { scrubTime = $0 }
                ),
                in: 0...max(duration, 1),
                onEditingChanged: { editing in
                    if editing {
                        scrubTime = clock.currentTime
                        isScrubbing = true
                    } else {
                        player.seek(to: scrubTime)
                        isScrubbing = false
                    }
                }
            )
            .tint(.white)
            .disabled(duration <= 0)
            .accessibilityLabel("Playback position")

            HStack {
                Text(Fmt.time(displayedTime))
                Spacer()
                Text("-" + Fmt.time(max(duration - displayedTime, 0)))
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.54))
            .padding(.horizontal, 2)
        }
        .onChange(of: player.currentItem?.id) { _, _ in
            isScrubbing = false
            scrubTime = 0
        }
    }
}

// MARK: - Up Next queue

private struct MacQueuePanel: View {
    let client: JellyfinClient?

    @EnvironmentObject private var player: AudioPlayer

    private var upcoming: [(index: Int, item: MediaItem)] {
        guard !player.queue.isEmpty else { return [] }
        let start = min(player.queue.count, player.index + 1)
        guard start < player.queue.count else { return [] }
        return (start..<player.queue.count).map { ($0, player.queue[$0]) }
    }

    var body: some View {
        if upcoming.isEmpty {
            VStack(spacing: 4) {
                Spacer()
                MacStateView(
                    symbol: "text.line.last.and.arrowtriangle.forward",
                    title: "Nothing Up Next",
                    message: player.currentItem == nil
                        ? "Start a song to build a queue."
                        : "You're on the last track in this queue."
                )
                Spacer()
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(upcoming, id: \.item.id) { entry in
                        MacQueueRow(
                            item: entry.item,
                            number: entry.index + 1,
                            artworkURL: client?.resolvedImageURL(
                                itemID: entry.item.artworkItemID,
                                maxHeight: 160
                            )
                        ) {
                            player.jumpToQueueIndex(entry.index)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
        }
    }
}

private struct MacQueueRow: View {
    let item: MediaItem
    let number: Int
    let artworkURL: URL?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Text("\(number)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 24, alignment: .trailing)

                MacArtworkView(
                    url: artworkURL,
                    size: 40,
                    cornerRadius: 7,
                    symbol: "music.note"
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(item.artistAlbumLine ?? "Unknown artist")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(Fmt.time(item.duration))
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(hovering ? 0.065 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help("Play \(item.name) next")
        .accessibilityLabel("\(item.name), \(item.artistLine ?? "Unknown artist")")
        .accessibilityHint("Jumps to this track in the queue")
    }
}
