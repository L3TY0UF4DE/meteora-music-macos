import Combine
import Foundation

/// High-frequency playback position shared only with views that display time
/// (the scrubber, lyric highlight and mini-player progress). Keeping it out of
/// AudioPlayer means library and list views don't re-render four times a second.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }
}
