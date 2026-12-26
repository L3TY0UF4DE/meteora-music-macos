import SwiftUI

/// Desktop home: a wide personalised banner followed by a responsive grid of
/// recently-added album artwork. The sidebar is the primary navigation, so
/// there are no stretched phone shortcut tiles here.
struct MacHomeView: View {
    let client: JellyfinClient

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var player: AudioPlayer
    @State private var resumeSnapshot: PlaybackResumeSnapshot?

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var userName: String {
        sessionStore.session?.userName ?? "there"
    }

    var body: some View {
        GeometryReader { proxy in
            let contentWidth = max(320, proxy.size.width - 72)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    heroCard
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 26)

                    if let resume = resumeSnapshot, player.currentItem == nil {
                        restoreQueueCard(resume)
                    }

                    recentSection(width: contentWidth)
                }
                .padding(.horizontal, 36)
                .padding(.bottom, 36)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
        }
        .onAppear {
            Task { await library.loadRecentAlbums() }
            resumeSnapshot = PlaybackResumeStore.load()
        }
    }

    private func restoreQueueCard(_ snapshot: PlaybackResumeSnapshot) -> some View {
        Button {
            player.restoreResume(snapshot)
            resumeSnapshot = nil
            navigation.openNowPlaying()
        } label: {
            HStack(spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Theme.accentGradient)
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 46, height: 46)

                VStack(alignment: .leading, spacing: 2) {
                    Text("RESTORE QUEUE")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(1.3)
                        .foregroundStyle(Theme.accentBright)
                    Text(snapshot.currentItem?.name ?? "Previous queue")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("Resume at \(Fmt.time(snapshot.position)) · \(snapshot.upcomingCount) \(snapshot.upcomingCount == 1 ? "track" : "tracks")")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }

                Spacer(minLength: 8)

                Image(systemName: "play.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Theme.accent.opacity(0.25), in: Circle())
            }
            .padding(14)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Restore queue, \(snapshot.currentItem?.name ?? "previous track"), at \(Fmt.time(snapshot.position))")
    }

    // MARK: - Hero

    private var heroCard: some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [
                    Color(red: 0.285, green: 0.165, blue: 0.545),
                    Color(red: 0.120, green: 0.083, blue: 0.255),
                    Color(red: 0.085, green: 0.065, blue: 0.165)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(
                    RadialGradient(
                        colors: [Theme.accentBright.opacity(0.24), .clear],
                        center: .center,
                        startRadius: 4,
                        endRadius: 230
                    )
                )
                .frame(width: 470, height: 470)
                .offset(x: 420, y: -80)

            HStack {
                Spacer(minLength: 0)
                Image(systemName: "waveform")
                    .font(.system(size: 228, weight: .regular))
                    .foregroundStyle(.white.opacity(0.075))
                    .offset(x: 36)
            }
            .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 7) {
                Text("\(greeting), \(userName)")
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text("Here's what's new in your library.")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))

                HStack(spacing: 8) {
                    if let session = sessionStore.session {
                        Label(session.displayServerName, systemImage: "server.rack")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                            .padding(.horizontal, 11)
                            .frame(height: 27)
                            .background(.white.opacity(0.12), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.7)
                            }
                    }

                    if library.recentAlbumsState == .loaded, !library.recentAlbums.isEmpty {
                        Text("\(library.recentAlbums.count) new albums")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.74))
                            .padding(.horizontal, 11)
                            .frame(height: 27)
                            .background(.black.opacity(0.16), in: Capsule())
                    }
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 28)
        }
        .frame(maxWidth: .infinity, minHeight: 192, maxHeight: 208, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.9)
        }
        .shadow(color: .black.opacity(0.28), radius: 24, y: 12)
    }

    // MARK: - Recently Added

    private func recentSection(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Recently Added")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(.white)

                Spacer()

                if library.recentAlbumsState == .loaded, !library.recentAlbums.isEmpty {
                    Text("\(library.recentAlbums.count) albums")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }
            }

            if let refreshError = library.refreshError, !library.recentAlbums.isEmpty {
                MacErrorBanner(message: refreshError) {
                    Task { await library.loadRecentAlbums(force: true) }
                }
            }

            recentContent(width: width)
        }
    }

    @ViewBuilder
    private func recentContent(width: CGFloat) -> some View {
        switch library.recentAlbumsState {
        case .idle, .loading where library.recentAlbums.isEmpty:
            MacLoadingView(title: "Loading your library…")
                .frame(minHeight: 230)

        case .failed(let message) where library.recentAlbums.isEmpty:
            MacStateView(
                symbol: "wifi.exclamationmark",
                title: "Couldn't Load Your Library",
                message: message,
                actionTitle: "Try Again"
            ) {
                Task { await library.loadRecentAlbums(force: true) }
            }
            .macPanel(radius: 20)
            .frame(minHeight: 250)

        default:
            if library.recentAlbums.isEmpty {
                MacStateView(
                    symbol: "music.note.list",
                    title: "No Albums Yet",
                    message: "Add music to your Jellyfin library and refresh to see it here.",
                    actionTitle: "Refresh"
                ) {
                    Task { await library.loadRecentAlbums(force: true) }
                }
                .macPanel(radius: 20)
                .frame(minHeight: 250)
            } else {
                MacAdaptiveGrid(
                    count: library.recentAlbums.count,
                    availableWidth: width,
                    minimumTileWidth: 154,
                    spacing: 24,
                    rowSpacing: 26
                ) { index, tileWidth in
                    Button {
                        navigation.push(.album(library.recentAlbums[index]))
                    } label: {
                        MacAlbumCard(
                            album: library.recentAlbums[index],
                            client: client,
                            width: tileWidth
                        )
                    }
                    .buttonStyle(MacCardPressStyle())
                }
            }
        }
    }
}
