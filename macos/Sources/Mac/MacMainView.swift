import SwiftUI
import AppKit

/// The main desktop window: native sidebar, one navigation stack in the detail
/// column, a toolbar search field, and the persistent playback strip.
struct MacMainView: View {
    let session: JellyfinSession
    let client: JellyfinClient

    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var downloads: DownloadStore
    @EnvironmentObject private var snow: SnowState

    @StateObject private var library: LibraryStore
    @FocusState private var searchFocused: Bool
    @Environment(\.openSettings) private var openSettings
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showSantaGame = false
    @State private var lastSnowLongPressAt = Date.distantPast

    init(session: JellyfinSession, client: JellyfinClient) {
        self.session = session
        self.client = client
        _library = StateObject(
            wrappedValue: LibraryStore(client: client, userID: session.userID)
        )
    }

    private var trimmedQuery: String {
        navigation.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var windowTitle: String {
        if navigation.isShowingNowPlaying { return "Now Playing" }
        if let route = navigation.path.last {
            switch route {
            case .album(let album): return album.name
            case .artist(let artist): return artist.name
            case .nowPlaying: return "Now Playing"
            }
        }
        if !trimmedQuery.isEmpty { return "Search" }
        return navigation.sidebar?.title ?? "Meteora Music"
    }

    private var sidebarSelection: Binding<MacSidebarItem?> {
        Binding(
            get: { navigation.sidebar ?? .home },
            set: { newValue in
                if let newValue {
                    navigation.sidebar = newValue
                }
            }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 290)
        } detail: {
            detailColumn
        }
        .navigationSplitViewStyle(.balanced)
        .searchable(
            text: $navigation.searchText,
            placement: .toolbar,
            prompt: "Search artists, albums, songs"
        )
        .searchFocused($searchFocused)
        .toolbar {
            if !navigation.path.isEmpty {
                ToolbarItem(placement: .navigation) {
                    Button {
                        navigation.goBack()
                    } label: {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .help("Back")
                    .accessibilityLabel("Back")
                }
            }
            if !navigation.isShowingNowPlaying {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        guard Date().timeIntervalSince(lastSnowLongPressAt) > 0.4 else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            snow.toggle()
                        }
                    } label: {
                        Image(systemName: "snowflake")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(snow.isEnabled ? Theme.accentBright : Color.primary)
                    }
                    .help(snow.isEnabled
                        ? "Turn off snow · Hold for a Christmas surprise"
                        : "Let it snow · Hold for a Christmas surprise")
                    .accessibilityLabel(snow.isEnabled ? "Turn off snow" : "Let it snow")
                    .accessibilityHint("Press and hold to open the Christmas surprise")
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.55)
                            .onEnded { _ in
                                lastSnowLongPressAt = Date()
                                showSantaGame = true
                            }
                    )
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        navigation.openNowPlaying()
                    } label: {
                        Image(systemName: "play.circle")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .help("Open Now Playing (⇧⌘N)")
                    .accessibilityLabel("Open Now Playing")
                }
            }
        }
        .toolbarVisibility(navigation.isShowingNowPlaying ? .hidden : .visible, for: .windowToolbar)
        .onAppear {
            columnVisibility = navigation.isShowingNowPlaying ? .detailOnly : .all
        }
        .onChange(of: navigation.isShowingNowPlaying) { _, isShowing in
            withAnimation(.easeInOut(duration: 0.20)) {
                columnVisibility = isShowing ? .detailOnly : .all
            }
        }
        .onChange(of: navigation.sidebar) { _, _ in
            navigation.returnToLibrary()
            if !navigation.searchText.isEmpty {
                navigation.searchText = ""
            }
        }
        .onChange(of: navigation.searchText) { _, _ in
            navigation.returnToLibrary()
        }
        .onChange(of: navigation.searchFocusRequest) { _, _ in
            searchFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .meteoraRefreshLibrary)) { _ in
            Task { await library.refreshLoaded() }
        }
        .sheet(isPresented: $showSantaGame) {
            MacSantaGameView()
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            brandHeader

            List(selection: sidebarSelection) {
                Section("Library") {
                    ForEach(MacSidebarItem.libraryItems) { item in
                        sidebarRow(item)
                            .tag(item)
                    }
                }
                Section("Offline") {
                    sidebarRow(.downloads)
                        .tag(MacSidebarItem.downloads)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Divider()
                .overlay(Theme.hairline)

            sidebarFooter
        }
        .background(MacSidebarBackground())
    }

    private var brandHeader: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 31, height: 31)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("Meteora")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Text("MUSIC FOR MAC")
                    .font(.system(size: 7.5, weight: .bold))
                    .tracking(1.45)
                    .foregroundStyle(Theme.textTertiary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func sidebarRow(_ item: MacSidebarItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.accentBright)
                .frame(width: 20, alignment: .center)
            Text(item.title)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white)
            Spacer(minLength: 0)
            if item == .downloads {
                if downloads.hasPendingDownloads {
                    // A live spinner here shows the queue is still moving even
                    // while another library page is on screen.
                    ProgressView()
                        .controlSize(.mini)
                } else if !downloads.records.isEmpty {
                    Text("\(downloads.records.count)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.accentBright)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Theme.accent.opacity(0.18),
                            in: Capsule()
                        )
                }
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityLabel(item.title)
    }

    private var sidebarFooter: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(Theme.accentGradient)
                Circle()
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.7)
                Text(String(session.userName.prefix(1)).uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(session.userName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green.opacity(0.9))
                        .frame(width: 5, height: 5)
                    Text(session.displayServerName)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape.fill")
            }
            .buttonStyle(MacIconButtonStyle(size: 28))
            .help("Settings (⌘,)")
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
    }

    // MARK: - Detail column

    private var detailColumn: some View {
        VStack(spacing: 0) {
            detailContent
                .environmentObject(library)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(windowTitle)

            if !navigation.isShowingNowPlaying {
                MacPlayerBar(client: client)
            }
        }
        .background {
            MacBackground()
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        if let route = navigation.path.last {
            switch route {
            case .album(let album):
                MacAlbumDetailView(album: album, client: client)
                    .environmentObject(library)
            case .artist(let artist):
                MacArtistDetailView(artist: artist, client: client)
                    .environmentObject(library)
            case .nowPlaying:
                MacNowPlayingView()
            }
        } else if trimmedQuery.isEmpty {
            rootContent
        } else {
            MacSearchResultsView(query: trimmedQuery, client: client)
        }
    }

    @ViewBuilder
    private var rootContent: some View {
        switch navigation.sidebar ?? .home {
        case .home:
            MacHomeView(client: client)
        case .albums:
            MacAlbumsView(client: client)
        case .artists:
            MacArtistsView(client: client)
        case .songs:
            MacSongsView(client: client)
        case .downloads:
            MacDownloadsView(client: client)
        }
    }
}
