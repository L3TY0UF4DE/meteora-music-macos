import SwiftUI

/// Persistent desktop playback strip. Lives at the bottom of the content
/// column while the sidebar and library stay available. The whole left block
/// opens the full Now Playing page in the same window.
struct MacPlayerBar: View {
    let client: JellyfinClient

    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var clock: PlaybackClock
    @EnvironmentObject private var navigation: MacNavigation

    @State private var scrubTime: Double = 0
    @State private var isScrubbing = false

    private var track: MediaItem? { player.currentItem }

    private var artworkURL: URL? {
        guard let track else { return nil }
        return client.resolvedImageURL(itemID: track.artworkItemID, maxHeight: 180)
    }

    private var duration: Double { max(clock.duration, 0) }

    private var displayedTime: Double {
        isScrubbing ? scrubTime : min(clock.currentTime, max(duration, 0))
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { isScrubbing ? scrubTime : min(clock.currentTime, max(duration, 1)) },
            set: { scrubTime = $0 }
        )
    }

    var body: some View {
        HStack(spacing: 16) {
            trackIdentity
                .frame(maxWidth: .infinity, alignment: .leading)

            playbackCenter
                .frame(width: 372)

            trailingControls
                .frame(width: 196, alignment: .trailing)
        }
        .padding(.horizontal, 22)
        .frame(height: 78)
        .background {
            LinearGradient(
                colors: [
                    Color(red: 0.080, green: 0.061, blue: 0.145),
                    Color(red: 0.042, green: 0.035, blue: 0.082)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(.white.opacity(0.09))
                .frame(height: 0.8)
        }
        .shadow(color: .black.opacity(0.30), radius: 18, y: -4)
        .onChange(of: track?.id) { _, _ in
            isScrubbing = false
            scrubTime = 0
        }
    }

    // MARK: - Left identity block

    private var trackIdentity: some View {
        Button {
            navigation.openNowPlaying()
        } label: {
            HStack(spacing: 11) {
                MacArtworkView(
                    url: artworkURL,
                    size: 46,
                    cornerRadius: 8,
                    symbol: "music.note"
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(track?.name ?? "Nothing Playing")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(track?.artistLine ?? (track == nil ? "Pick a song to start listening" : "Unknown artist"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(track == nil)
        .help("Open Now Playing")
        .accessibilityLabel(track.map { "Now Playing: \($0.name)" } ?? "Nothing Playing")
    }

    // MARK: - Transport and scrubber

    private var playbackCenter: some View {
        VStack(spacing: 4) {
            HStack(spacing: 14) {
                Button {
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!player.hasPrevious)
                .opacity(player.hasPrevious ? 0.86 : 0.25)
                .help("Previous Track (⌘←)")
                .accessibilityLabel("Previous track")

                Button {
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(.white)
                            .frame(width: 34, height: 34)
                        if player.isBuffering {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.black)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.black)
                                .offset(x: player.isPlaying ? 0 : 1)
                        }
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(track == nil)
                .opacity(track == nil ? 0.35 : 1)
                .help(player.isPlaying ? "Pause (Space)" : "Play (Space)")
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!player.hasNext)
                .opacity(player.hasNext ? 0.86 : 0.25)
                .help("Next Track (⌘→)")
                .accessibilityLabel("Next track")
            }
            .foregroundStyle(.white)

            HStack(spacing: 8) {
                Text(Fmt.time(displayedTime))
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 34, alignment: .trailing)

                Slider(
                    value: sliderBinding,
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
                .tint(Theme.accentBright)
                .controlSize(.mini)
                .disabled(track == nil || duration <= 0)
                .accessibilityLabel("Playback position")

                Text(Fmt.time(duration))
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 34, alignment: .leading)
            }
        }
    }

    // MARK: - Right actions

    private var trailingControls: some View {
        HStack(spacing: 8) {
            Button {
                navigation.openNowPlaying(panel: .lyrics)
            } label: {
                Label("Lyrics", systemImage: "quote.bubble")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(MacBarButtonStyle())
            .disabled(track == nil)
            .opacity(track == nil ? 0.4 : 1)
            .help("Show lyrics in Now Playing")
            .accessibilityLabel("Lyrics")

            Button {
                navigation.openNowPlaying()
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(MacIconButtonStyle(size: 30))
            .help("Show the full player (⇧⌘N)")
            .accessibilityLabel("Open Now Playing")
        }
    }
}
