import SwiftUI

private enum MacQueuePlacement {
    case playNext
    case afterCurrentAlbum
    case addToQueue
}

/// Context-menu actions shared by album cards and song rows. An album's full
/// track list is fetched before changing the queue, so Play Next enqueues the
/// whole album in its normal order.
struct MacQueueMenuItems: View {
    var album: MediaItem? = nil
    var songs: [MediaItem] = []

    @EnvironmentObject private var player: AudioPlayer
    @EnvironmentObject private var navigation: MacNavigation
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var toasts: ToastCenter

    var body: some View {
        Button { perform(.playNext) } label: {
            Label("Play Next", systemImage: "arrow.right.to.line")
        }
        Button { perform(.afterCurrentAlbum) } label: {
            Label("Play After Current Album", systemImage: "arrow.down.to.line")
        }
        Button { perform(.addToQueue) } label: {
            Label("Add to Queue", systemImage: "plus")
        }
    }

    private func perform(_ placement: MacQueuePlacement) {
        Task { @MainActor in
            var items = songs
            if items.isEmpty, let album, let client = sessionStore.client(),
               let userID = sessionStore.session?.userID {
                items = (try? await client.tracks(inAlbum: album.id, userID: userID)) ?? []
            }
            guard !items.isEmpty else {
                toasts.show("Couldn't load album tracks", symbol: "exclamationmark.triangle.fill")
                return
            }

            let wasIdle = player.currentItem == nil
            let openNowPlaying: Bool
            switch placement {
            case .playNext:
                openNowPlaying = player.playNext(items)
            case .afterCurrentAlbum:
                openNowPlaying = player.playAfterCurrentAlbum(items)
            case .addToQueue:
                openNowPlaying = player.addToQueue(items)
            }
            if openNowPlaying { navigation.openNowPlaying() }

            let confirmation: String
            switch placement {
            case .playNext:
                confirmation = wasIdle ? "Playing now" : "Playing next"
            case .afterCurrentAlbum:
                confirmation = wasIdle ? "Playing now" : "Playing after this album"
            case .addToQueue:
                if wasIdle {
                    confirmation = "Added — playing now"
                } else if items.count == 1 {
                    confirmation = "Added to queue"
                } else {
                    confirmation = "Added \(items.count) tracks to queue"
                }
            }
            toasts.show(confirmation)
        }
    }
}
