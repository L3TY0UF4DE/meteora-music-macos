import Foundation

/// Reports playback to Jellyfin's Sessions API so the server dashboard shows
/// this device as an active session with the current track, state and position.
/// Lifecycle reports are serialized so a late "stopped" can't overwrite the
/// next track's "started" state.
@MainActor
final class PlaybackReporter {
    private struct ActivePlayback {
        let itemId: String
        let mediaSourceId: String
        let audioStreamIndex: Int
        let playSessionId: String
        var lastReportedPosition: Double
        var lastSent: Date
        var wasPaused: Bool
    }

    private var client: JellyfinClient?
    private var active: ActivePlayback?
    private var queueTask: Task<Void, Never>?
    private var pendingCount = 0

    private static let heartbeatInterval: TimeInterval = 8

    func configure(client: JellyfinClient?) {
        self.client = client
    }

    /// Starts reporting a track, closing any previous report first.
    func start(item: MediaItem, position: Double, previousPosition: Double) {
        if active != nil {
            stop(position: previousPosition)
        }
        guard let client else { return }

        let mediaSourceId = item.audioSource?.id ?? item.id
        let audioIndex = item.audioStream?.index ?? 0
        let sessionId = UUID().uuidString.lowercased()
        let now = Date()

        active = ActivePlayback(
            itemId: item.id,
            mediaSourceId: mediaSourceId,
            audioStreamIndex: audioIndex,
            playSessionId: sessionId,
            lastReportedPosition: position,
            lastSent: now,
            wasPaused: false
        )

        let payload = JellyfinPlaybackStartInfo(
            canSeek: true,
            itemId: item.id,
            mediaSourceId: mediaSourceId,
            playSessionId: sessionId,
            audioStreamIndex: audioIndex,
            isPaused: false,
            isMuted: false,
            positionTicks: Self.ticks(from: position),
            playMethod: "DirectPlay",
            repeatMode: "RepeatNone",
            playbackOrder: "Default"
        )
        enqueue { try? await client.reportPlaybackStart(payload) }
    }

    /// Resumes reporting after a pause, or starts a fresh report if the
    /// previous playback ended.
    func resumeOrStart(item: MediaItem, position: Double) {
        if let current = active, current.itemId == item.id {
            progress(position: position, isPaused: false, force: true)
        } else {
            start(item: item, position: position, previousPosition: position)
        }
    }

    /// Sends a throttled progress report (at most every 8 seconds), plus
    /// immediate reports when paused state changes or the position is seeked.
    func progress(position: Double, isPaused: Bool, force: Bool = false) {
        guard var current = active, let client else { return }
        let now = Date()
        let elapsed = now.timeIntervalSince(current.lastSent)
        let pausedChanged = current.wasPaused != isPaused
        let delta = position - current.lastReportedPosition
        let expected = isPaused ? 0 : elapsed
        let jumped = abs(delta - expected) > 3

        guard force || pausedChanged || jumped || elapsed >= Self.heartbeatInterval else {
            return
        }
        guard pendingCount < 3 else { return }

        current.lastReportedPosition = position
        current.lastSent = now
        current.wasPaused = isPaused
        active = current

        let payload = JellyfinPlaybackProgressInfo(
            canSeek: true,
            itemId: current.itemId,
            mediaSourceId: current.mediaSourceId,
            playSessionId: current.playSessionId,
            audioStreamIndex: current.audioStreamIndex,
            isPaused: isPaused,
            isMuted: false,
            positionTicks: Self.ticks(from: position),
            playMethod: "DirectPlay",
            repeatMode: "RepeatNone",
            playbackOrder: "Default"
        )
        enqueue { try? await client.reportPlaybackProgress(payload) }
    }

    func stop(position: Double, failed: Bool = false) {
        guard let current = active, let client else { return }
        active = nil

        let payload = JellyfinPlaybackStopInfo(
            itemId: current.itemId,
            mediaSourceId: current.mediaSourceId,
            playSessionId: current.playSessionId,
            positionTicks: Self.ticks(from: position),
            failed: failed ? true : nil
        )
        enqueue { try? await client.reportPlaybackStopped(payload) }
    }

    private func enqueue(_ operation: @escaping @Sendable () async -> Void) {
        pendingCount += 1
        let previous = queueTask
        queueTask = Task { [weak self] in
            await previous?.value
            await operation()
            self?.pendingCount -= 1
        }
    }

    private static func ticks(from seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int64((seconds * 10_000_000).rounded())
    }
}
