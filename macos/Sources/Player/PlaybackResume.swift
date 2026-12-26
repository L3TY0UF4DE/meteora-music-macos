import Foundation

/// A crash-safe snapshot of the last playback queue. The queue itself is
/// saved when it changes; its position is updated separately from the
/// playback clock so a large queue is never re-encoded on every tick.
struct PlaybackResumeSnapshot: Codable, Equatable {
    let queue: [MediaItem]
    let index: Int
    let position: Double
    let savedAt: Date

    var currentItem: MediaItem? {
        queue.indices.contains(index) ? queue[index] : nil
    }

    var upcomingCount: Int {
        guard queue.indices.contains(index) else { return 0 }
        return queue.count - index
    }
}

enum PlaybackResumeStore {
    private static let queueKey = "meteora.resume.queue.v1"
    private static let indexKey = "meteora.resume.index.v1"
    private static let positionKey = "meteora.resume.position.v1"
    private static let positionIndexKey = "meteora.resume.positionIndex.v1"
    private static let savedAtKey = "meteora.resume.savedAt.v1"

    /// Called when queue contents or the current index change.
    static func recordQueue(_ queue: [MediaItem], index: Int) {
        guard !queue.isEmpty, queue.indices.contains(index),
              let data = try? JSONEncoder().encode(queue) else { return }
        let defaults = UserDefaults.standard
        defaults.set(data, forKey: queueKey)
        defaults.set(index, forKey: indexKey)
        defaults.set(Date().timeIntervalSince1970, forKey: savedAtKey)
    }

    /// Called from the playback clock. This is intentionally tiny.
    static func recordPosition(_ seconds: Double, index: Int) {
        guard seconds.isFinite, seconds >= 0 else { return }
        let defaults = UserDefaults.standard
        defaults.set(seconds, forKey: positionKey)
        defaults.set(index, forKey: positionIndexKey)
        defaults.set(Date().timeIntervalSince1970, forKey: savedAtKey)
    }

    static func load() -> PlaybackResumeSnapshot? {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: queueKey),
              let queue = try? JSONDecoder().decode([MediaItem].self, from: data),
              !queue.isEmpty,
              let index = defaults.object(forKey: indexKey) as? Int,
              queue.indices.contains(index) else {
            return nil
        }

        let positionIndex = defaults.object(forKey: positionIndexKey) as? Int
        let rawPosition = positionIndex == index ? defaults.double(forKey: positionKey) : 0
        let duration = queue[index].duration
        let position: Double
        if duration > 0 {
            position = min(max(rawPosition, 0), duration)
        } else {
            position = max(rawPosition, 0)
        }
        return PlaybackResumeSnapshot(
            queue: queue,
            index: index,
            position: position,
            savedAt: Date(timeIntervalSince1970: defaults.double(forKey: savedAtKey))
        )
    }

    static func clear() {
        let defaults = UserDefaults.standard
        [queueKey, indexKey, positionKey, positionIndexKey, savedAtKey].forEach {
            defaults.removeObject(forKey: $0)
        }
    }
}
