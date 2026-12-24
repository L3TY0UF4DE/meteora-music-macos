import SwiftUI

/// Lyrics side of the Now Playing page. Loads only from the signed-in
/// Jellyfin server via the shared `LyricsService` (including its cache).
struct MacLyricsPanel: View {
    let track: MediaItem
    let client: JellyfinClient?

    @State private var state: State = .idle
    @State private var retryNonce = 0

    private enum State: Equatable {
        case idle
        case loading
        case loaded(LyricsDocument)
        case notFound
        case failed
    }

    private var taskID: String {
        "\(track.id)|\(retryNonce)"
    }

    var body: some View {
        Group {
            switch state {
            case .idle, .loading:
                centered {
                    MacLoadingView(title: "Loading lyrics…")
                }

            case .notFound:
                centered {
                    MacStateView(
                        symbol: "quote.bubble",
                        title: "Lyrics not found",
                        message: "Jellyfin doesn't have lyrics for this track."
                    )
                }

            case .failed:
                centered {
                    MacStateView(
                        symbol: "wifi.exclamationmark",
                        title: "Couldn't load lyrics",
                        message: "Check your connection and try again.",
                        actionTitle: "Try Again"
                    ) {
                        retryNonce += 1
                    }
                }

            case .loaded(let document):
                if document.isSynced {
                    MacSyncedLyricsView(document: document)
                } else {
                    MacPlainLyricsView(document: document)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: taskID) {
            await load()
        }
    }

    private func centered<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            content()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load() async {
        // Downloaded tracks keep their lyrics on disk, so the timed lines work
        // with no connection and without querying the server again.
        if let cached = DownloadStore.shared.lyricsDocument(for: track.id) {
            state = .loaded(cached)
            return
        }
        guard let client else {
            state = .failed
            return
        }
        state = .loading
        let result = await LyricsService.shared.result(for: track, client: client)
        guard !Task.isCancelled else { return }
        switch result {
        case .found(let document):
            state = .loaded(document)
        case .notFound:
            state = .notFound
        case .failed:
            state = .failed
        }
    }
}

// MARK: - Synced lyrics

private struct MacSyncedLyricsView: View {
    let document: LyricsDocument

    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var clock: PlaybackClock

    private var activeIndex: Int {
        let now = clock.currentTime + 0.12
        return document.lines.lastIndex(where: { $0.time <= now }) ?? -1
    }

    var body: some View {
        let active = activeIndex
        let activeID = document.lines.indices.contains(active)
            ? document.lines[active].id
            : -1

        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    Color.clear
                        .frame(height: 118)

                    ForEach(document.lines) { line in
                        MacSyncedLyricRow(
                            line: line,
                            isActive: line.id == activeID
                        ) {
                            player.seek(to: line.time)
                        }
                        .id(line.id)
                    }

                    Text(document.attribution)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.30))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 14)

                    Color.clear
                        .frame(height: 104)
                }
                .padding(.horizontal, 12)
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.10),
                        .init(color: .black, location: 0.90),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .onAppear {
                guard activeID >= 0 else { return }
                DispatchQueue.main.async {
                    proxy.scrollTo(activeID, anchor: .center)
                }
            }
            .onChange(of: activeIndex) { _, newIndex in
                guard document.lines.indices.contains(newIndex) else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(document.lines[newIndex].id, anchor: .center)
                }
            }
        }
    }
}

private struct MacSyncedLyricRow: View {
    let line: LyricLine
    let isActive: Bool
    let seek: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: seek) {
            Text(line.text)
                .font(.system(size: 21, weight: isActive ? .bold : .semibold))
                .foregroundStyle(
                    isActive
                        ? Color.white
                        : Color.white.opacity(hovering ? 0.66 : 0.36)
                )
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
                .padding(.horizontal, 8)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            isActive
                                ? Color.white.opacity(0.065)
                                : Color.white.opacity(hovering ? 0.040 : 0)
                        )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeInOut(duration: 0.16), value: isActive)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help("Seek to this part of the song")
        .accessibilityLabel(line.text)
        .accessibilityHint("Seeks to this part of the song")
    }
}

// MARK: - Plain lyrics

private struct MacPlainLyricsView: View {
    let document: LyricsDocument

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 15) {
                ForEach(document.lines) { line in
                    Text(line.text)
                        .font(.system(size: 19.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(document.attribution)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.30))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
            }
            .padding(.horizontal, 26)
            .padding(.top, 22)
            .padding(.bottom, 30)
        }
    }
}
