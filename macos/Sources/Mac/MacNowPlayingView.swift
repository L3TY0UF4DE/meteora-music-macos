import AppKit
import SwiftUI

/// Full-window Now Playing for macOS. The hero state keeps the cover, metadata,
/// fidelity card and transport centered. The two floating buttons switch to a
/// focused two-column Lyrics or Up Next layout, similar in flow to Apple
/// Music's Now Playing window but made from Meteora's own glass controls.
struct MacNowPlayingView: View {
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var downloads: DownloadStore
    @EnvironmentObject private var snow: SnowState
    @AppStorage(SettingsKeys.circlePlayButton) private var circlePlayButton = false

    private var client: JellyfinClient? { sessionStore.client() }
    private var upcomingCount: Int { max(0, player.queue.count - player.index - 1) }

    @State private var isFullScreen = false
    @State private var showSantaGame = false
    @State private var lastSnowLongPressAt = Date.distantPast

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ambientBackground

                if let track = player.currentItem {
                    VStack(spacing: 0) {
                        topBar
                        Spacer(minLength: 6)

                        if navigation.nowPlayingPanel == nil {
                            hero(for: track, size: proxy.size)
                        } else {
                            split(for: track, size: proxy.size)
                        }
                    }
                    .padding(.horizontal, 30)
                    .padding(.top, 16)
                    .padding(.bottom, 66)

                    panelSwitcher
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.horizontal, 30)
                        .padding(.bottom, 22)
                } else {
                    emptyState
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onExitCommand { navigation.closeNowPlaying() }
        .onAppear { isFullScreen = activeWindow?.styleMask.contains(.fullScreen) ?? false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            isFullScreen = false
        }
        .animation(.easeInOut(duration: 0.22), value: navigation.nowPlayingPanel)
        .sheet(isPresented: $showSantaGame) {
            MacSantaGameView()
        }
    }

    // MARK: - Backdrop

    private var ambientBackground: some View {
        ZStack {
            Color.black

            if let track = player.currentItem,
               let url = client?.resolvedImageURL(itemID: track.artworkItemID, maxHeight: 300) {
                MacAmbientArtwork(url: url, maxPixelSize: 180)
            }

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.0), location: 0.0),
                    .init(color: .black.opacity(0.16), location: 0.40),
                    .init(color: .black.opacity(0.42), location: 0.78),
                    .init(color: .black.opacity(0.60), location: 1.0)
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

    // MARK: - Chrome

    private var topBar: some View {
        ZStack {
            Text("NOW PLAYING")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(1.5)
                .foregroundStyle(.white.opacity(0.52))

            HStack {
                Button {
                    navigation.closeNowPlaying()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(MacIconButtonStyle(size: 36))
                .help("Close Now Playing (Esc)")
                .accessibilityLabel("Close Now Playing")

                Spacer(minLength: 0)

                Button {
                    toggleWindowFullScreen()
                } label: {
                    Image(systemName: isFullScreen
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(MacIconButtonStyle(size: 36, active: isFullScreen))
                .help(isFullScreen ? "Exit Full Screen" : "Enter Full Screen")
                .accessibilityLabel(isFullScreen ? "Exit Full Screen" : "Enter Full Screen")
            }
        }
        .frame(height: 36)
    }

    private var activeWindow: NSWindow? {
        NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })
    }

    private func toggleWindowFullScreen() {
        activeWindow?.toggleFullScreen(nil)
    }

    private var panelSwitcher: some View {
        HStack(spacing: 8) {
            panelToggle(.lyrics, symbol: "quote.bubble", label: "Lyrics")
            panelToggle(.queue, symbol: "text.line.last.and.arrowtriangle.forward", label: "Up Next")
        }
    }

    private func panelToggle(_ target: NowPlayingPanel, symbol: String, label: String) -> some View {
        let isActive = navigation.nowPlayingPanel == target
        return Button {
            withAnimation(.easeInOut(duration: 0.20)) {
                navigation.nowPlayingPanel = isActive ? nil : target
            }
        } label: {
            Image(systemName: isActive && target == .lyrics ? "quote.bubble.fill" : symbol)
        }
        .buttonStyle(MacIconButtonStyle(size: 36, active: isActive))
        .help(isActive ? "Hide \(label)" : "Show \(label)")
        .accessibilityLabel(isActive ? "Hide \(label)" : "Show \(label)")
    }

    // MARK: - Hero and panel layouts

    private func hero(for track: MediaItem, size: CGSize) -> some View {
        let artSize = min(360, max(200, min(size.height - 430, size.width * 0.36)))

        return VStack(spacing: 0) {
            Spacer(minLength: 0)

            artwork(for: track, size: artSize)
                .padding(.bottom, 20)

            titleBlock(for: track, centered: true, titleSize: 28, metaSize: 14)

            fidelity(for: track)
                .frame(maxWidth: 390)
                .padding(.top, 12)

            MacNowPlayingScrubber()
                .frame(maxWidth: 470)
                .padding(.top, 12)
                .padding(.bottom, 10)

            transport(for: track)
                .frame(maxWidth: 360)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func split(for track: MediaItem, size: CGSize) -> some View {
        let columnWidth = min(420, max(300, size.width * 0.34))
        let artSize = min(columnWidth, max(180, size.height - 450))

        return HStack(alignment: .center, spacing: 28) {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)

                artwork(for: track, size: artSize)
                    .padding(.bottom, 18)

                titleBlock(for: track, centered: false, titleSize: 23, metaSize: 13.5)

                fidelity(for: track)
                    .padding(.top, 12)

                MacNowPlayingScrubber()
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                transport(for: track)

                Spacer(minLength: 0)
            }
            .frame(width: columnWidth)

            if navigation.nowPlayingPanel == .lyrics {
                // Lyrics float directly over the ambient artwork, with no
                // glass card or panel chrome around them.
                MacLyricsPanel(track: track, client: client)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 16)
            } else {
                panelSurface(for: track)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func artwork(for track: MediaItem, size: CGFloat, cornerRadius: CGFloat = 22) -> some View {
        MacArtworkView(
            url: client?.resolvedImageURL(itemID: track.artworkItemID, maxHeight: 1000),
            size: size,
            cornerRadius: cornerRadius,
            symbol: "music.note"
        )
        .shadow(color: .black.opacity(0.56), radius: 32, y: 16)
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.13), lineWidth: 0.9)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func titleBlock(
        for track: MediaItem,
        centered: Bool,
        titleSize: CGFloat,
        metaSize: CGFloat
    ) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 4) {
            Text(track.name)
                .font(.system(size: titleSize, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(centered ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text(metadataLine(for: track))
                .font(.system(size: metaSize, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }

    private func metadataLine(for track: MediaItem) -> String {
        let parts = [track.artistLine, track.album].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return parts.isEmpty ? "Unknown artist" : parts.joined(separator: " • ")
    }

    @ViewBuilder
    private func fidelity(for track: MediaItem) -> some View {
        if let message = player.errorMessage {
            errorPanel(message: message)
        } else {
            MacQualityCard(stats: track.stats, expanded: false)
        }
    }

    // MARK: - Transport

    private func transport(for track: MediaItem) -> some View {
        VStack(spacing: 12) {
        ZStack {
            HStack(spacing: 16) {
                Button {
                    guard Date().timeIntervalSince(lastSnowLongPressAt) > 0.4 else { return }
                    withAnimation(.easeInOut(duration: 0.35)) {
                        snow.toggle()
                    }
                } label: {
                    Image(systemName: "snowflake")
                }
                .buttonStyle(MacIconButtonStyle(size: 36, active: snow.isEnabled))
                .help(snow.isEnabled
                    ? "Turn off snow · Hold for a Christmas surprise"
                    : "Let it snow · Hold for a Christmas surprise")
                .accessibilityLabel(snow.isEnabled ? "Turn off snow" : "Let it snow")
                .accessibilityValue(snow.isEnabled ? "On" : "Off")
                .accessibilityHint("Press and hold to open the Christmas surprise")
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.55)
                        .onEnded { _ in
                            lastSnowLongPressAt = Date()
                            showSantaGame = true
                        }
                )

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
                        RoundedRectangle(cornerRadius: player.isPlaying || circlePlayButton ? 27 : 13, style: .continuous)
                            .fill(.white)
                            .frame(width: 54, height: 54)
                            .shadow(color: .black.opacity(0.36), radius: 14, y: 7)
                            .animation(.spring(response: 0.38, dampingFraction: 0.78), value: player.isPlaying)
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
                    .contentShape(Rectangle())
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
            }

            HStack {
                Spacer(minLength: 0)

                if let client {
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
            }
        }
        .foregroundStyle(.white)

        volumeControl
        }
    }

    private var volumeControl: some View {
        HStack(spacing: 9) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.42))
            Slider(value: $player.volume, in: 0...1)
                .tint(Theme.accentBright)
                .accessibilityLabel("Volume")
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.58))
            MacAudioOutputMenu()
        }
        .padding(.horizontal, 12)
        .frame(width: 430, height: 32)
        .background(.white.opacity(0.055), in: Capsule())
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

    // MARK: - Lyrics / Up Next right panel

    private func panelSurface(for track: MediaItem) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(navigation.nowPlayingPanel == .lyrics ? "Lyrics" : "Up Next")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)

                Spacer(minLength: 0)

                Text(panelStatusText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()
                .overlay(Theme.hairline)

            if let panel = navigation.nowPlayingPanel {
                switch panel {
                case .lyrics:
                    MacLyricsPanel(track: track, client: client)
                case .queue:
                    MacQueuePanel(client: client)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private var panelStatusText: String {
        guard let panel = navigation.nowPlayingPanel else { return "" }
        switch panel {
        case .lyrics: return "Jellyfin lyrics"
        case .queue: return upcomingCount == 0 ? "Queue" : "\(upcomingCount) up next"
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
