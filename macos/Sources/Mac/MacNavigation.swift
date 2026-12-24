import SwiftUI
import Combine

enum MacSidebarItem: String, CaseIterable, Identifiable, Hashable {
    case home, albums, artists, songs, downloads

    var id: String { rawValue }

    /// The streamed library, shown under the "Library" sidebar heading.
    /// Downloads gets its own "Offline" section.
    static let libraryItems: [MacSidebarItem] = [.home, .albums, .artists, .songs]

    var title: String {
        switch self {
        case .home: return "Home"
        case .albums: return "Albums"
        case .artists: return "Artists"
        case .songs: return "Songs"
        case .downloads: return "Downloads"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .albums: return "square.stack.fill"
        case .artists: return "music.mic"
        case .songs: return "music.note.list"
        case .downloads: return "arrow.down.circle.fill"
        }
    }
}

enum MacRoute: Hashable {
    case album(MediaItem)
    case artist(MediaItem)
    case nowPlaying
}

enum NowPlayingPanel: String, CaseIterable, Identifiable {
    case lyrics, queue

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lyrics: return "Lyrics"
        case .queue: return "Up Next"
        }
    }
}

/// Desktop navigation state shared by menus, toolbar search, the player bar
/// and the in-window Now Playing page.
@MainActor
final class MacNavigation: ObservableObject {
    @Published var sidebar: MacSidebarItem? = .home
    @Published var searchText = ""
    @Published var searchFocusRequest = 0
    @Published var nowPlayingPanel: NowPlayingPanel = .lyrics
    @Published var path: [MacRoute] = []

    var isShowingNowPlaying: Bool {
        path.last == .nowPlaying
    }

    func focusSearch() {
        searchFocusRequest += 1
    }

    /// Opens the full player as a page inside the main window (no second
    /// window), preserving the library stack underneath so Back returns to
    /// the album or artist the listener came from.
    func openNowPlaying(panel: NowPlayingPanel? = nil) {
        if let panel {
            nowPlayingPanel = panel
        }
        if path.last != .nowPlaying {
            path.append(.nowPlaying)
        }
    }

    func closeNowPlaying() {
        if path.last == .nowPlaying {
            path.removeLast()
        }
    }

    func push(_ route: MacRoute) {
        if route == .nowPlaying {
            openNowPlaying()
        } else {
            path.append(route)
        }
    }

    func goBack() {
        if !path.isEmpty {
            path.removeLast()
        }
    }

    func returnToLibrary() {
        path = []
    }
}

extension Notification.Name {
    static let meteoraRefreshLibrary = Notification.Name("meteora.mac.refreshLibrary")
}

extension View {
    /// Injects the app's long-lived objects into a macOS scene. Every window
    /// (main, Now Playing, Settings, menu bar) shares the same player and
    /// session so playback carries across windows.
    func macEnvironment(
        sessionStore: SessionStore,
        player: AudioPlayer,
        navigation: MacNavigation
    ) -> some View {
        self
            .environmentObject(sessionStore)
            .environmentObject(player)
            .environmentObject(player.clock)
            .environmentObject(navigation)
            .environmentObject(DownloadStore.shared)
            .preferredColorScheme(.dark)
            .tint(Theme.accentBright)
    }
}

/// Native menu bar commands for a desktop music player.
struct MacPlaybackCommands: Commands {
    @ObservedObject var player: AudioPlayer
    @ObservedObject var navigation: MacNavigation

    var body: some Commands {
        CommandMenu("Playback") {
            Button(player.isPlaying ? "Pause" : "Play") {
                player.togglePlayPause()
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(player.currentItem == nil)

            Divider()

            Button("Previous Track") {
                player.previous()
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command])
            .disabled(!player.hasPrevious)

            Button("Next Track") {
                player.next()
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command])
            .disabled(!player.hasNext)

            Divider()

            Button("Lyrics") {
                navigation.openNowPlaying(panel: .lyrics)
            }
            .disabled(player.currentItem == nil)

            Button("Up Next") {
                navigation.openNowPlaying(panel: .queue)
            }
            .disabled(player.currentItem == nil)

            Divider()

            Button("Show Now Playing") {
                navigation.openNowPlaying()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandMenu("Library") {
            Button("Search Library") {
                navigation.focusSearch()
            }
            .keyboardShortcut("f", modifiers: [.command])

            Button("Refresh Library") {
                NotificationCenter.default.post(name: .meteoraRefreshLibrary, object: nil)
            }
            .keyboardShortcut("r", modifiers: [.command])
        }
    }
}
