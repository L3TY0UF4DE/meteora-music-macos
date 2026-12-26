import AVFoundation
import Combine
import Foundation
import MediaPlayer
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

@MainActor
final class AudioPlayer: ObservableObject {
    @Published private(set) var queue: [MediaItem] = []
    @Published private(set) var index: Int = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published var errorMessage: String?
    @Published private(set) var audioOutputDeviceUID: String?
    @Published var volume: Double = 1.0 {
        didSet {
            let clamped = min(max(volume, 0), 1)
            if clamped != volume {
                volume = clamped
                return
            }
            player.volume = Float(clamped)
            UserDefaults.standard.set(clamped, forKey: AudioPlayer.volumePreferenceKey)
        }
    }

    /// Playback position lives in a separate observable so list screens that
    /// only care about state changes don't redraw on every 0.25s time tick.
    let clock = PlaybackClock()

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var timeControlObservation: NSKeyValueObservation?
    private var itemStatusObservation: NSKeyValueObservation?

    private var streamURL: ((MediaItem) -> URL?)?
    private var imageURL: ((String, Int) -> URL?)?
    private let reporter = PlaybackReporter()
    private static let volumePreferenceKey = "meteora.volume"
    private static let audioOutputDeviceKey = "meteora.audioOutputDeviceUID"
    private var resumeCancellables: Set<AnyCancellable> = []
    private var pendingResumeSeek: Double?
    private var resumePersistenceSuspended = false

    var currentItem: MediaItem? {
        queue.indices.contains(index) ? queue[index] : nil
    }

    var hasNext: Bool { index + 1 < queue.count }
    var hasPrevious: Bool { index > 0 }

    var currentTime: Double { clock.currentTime }
    var duration: Double { clock.duration }

    var progress: Double {
        clock.progress
    }

    init() {
        let savedVolume = UserDefaults.standard.object(forKey: Self.volumePreferenceKey) as? Double ?? 1.0
        let initialVolume = min(max(savedVolume, 0), 1)
        player.volume = Float(initialVolume)
        volume = initialVolume
        if let savedDevice = UserDefaults.standard.string(forKey: Self.audioOutputDeviceKey) {
            audioOutputDeviceUID = savedDevice
            player.audioOutputDeviceUniqueID = savedDevice
        }
        configureAudioSession()
        addPeriodicTimeObserver()
        observeTimeControlStatus()
        observeEndOfTrack()
        observePlaybackFailures()
        registerRemoteCommands()
        observeResumeState()
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeControlObservation?.invalidate()
        itemStatusObservation?.invalidate()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
        }
    }

    // MARK: - Wiring

    func configure(
        streamURL: @escaping (MediaItem) -> URL?,
        imageURL: @escaping (String, Int) -> URL?
    ) {
        self.streamURL = streamURL
        self.imageURL = imageURL
    }

    /// Supplies the Jellyfin client used for dashboard playback reporting.
    func configureReporting(client: JellyfinClient?) {
        reporter.configure(client: client)
    }

    /// Artwork URL for an item id, using the same credentials as playback.
    func artworkURL(itemID: String, maxHeight: Int = 1200) -> URL? {
        imageURL?(itemID, maxHeight)
    }

    // MARK: - Transport

    func play(_ items: [MediaItem], startingAt startIndex: Int) {
        guard !items.isEmpty else { return }
        resumePersistenceSuspended = false
        queue = items
        index = min(max(0, startIndex), items.count - 1)
        loadCurrentTrack(autoplay: true)
    }

    /// Starts user-selected items. Returns whether the UI should open its Now
    /// Playing surface: only when playback was idle and the preference is on.
    @discardableResult
    func playFromUser(_ items: [MediaItem], startingAt startIndex: Int) -> Bool {
        guard !items.isEmpty else { return false }
        let wasIdle = currentItem == nil
        play(items, startingAt: startIndex)
        return wasIdle && SettingsKeys.shouldAutoOpenNowPlaying
    }

    /// Insert items immediately after the current track. If playback is idle,
    /// this starts them instead. Returns true only when the idle auto-open
    /// setting says the UI should present Now Playing.
    @discardableResult
    func playNext(_ items: [MediaItem]) -> Bool {
        guard !items.isEmpty else { return false }
        guard queue.indices.contains(index) else { return playFromUser(items, startingAt: 0) }
        let insertAt = index + 1
        queue = Array(queue.prefix(insertAt)) + items + Array(queue.dropFirst(insertAt))
        return false
    }

    /// Insert items after the rest of the current album in the queue. If the
    /// queue has no more tracks from that album, this falls back to inserting
    /// immediately after the current track.
    @discardableResult
    func playAfterCurrentAlbum(_ items: [MediaItem]) -> Bool {
        guard !items.isEmpty else { return false }
        guard queue.indices.contains(index) else { return playFromUser(items, startingAt: 0) }

        let playing = queue[index]
        var insertAt = index + 1
        while insertAt < queue.count {
            let candidate = queue[insertAt]
            let sameAlbum: Bool
            if let albumID = playing.albumId, !albumID.isEmpty {
                sameAlbum = candidate.albumId == albumID
            } else if let album = playing.album, !album.isEmpty {
                sameAlbum = candidate.album == album
            } else {
                sameAlbum = false
            }
            if !sameAlbum { break }
            insertAt += 1
        }
        queue = Array(queue.prefix(insertAt)) + items + Array(queue.dropFirst(insertAt))
        return false
    }

    /// Append to the very end of the queue, or start when playback is idle.
    @discardableResult
    func addToQueue(_ items: [MediaItem]) -> Bool {
        guard !items.isEmpty else { return false }
        guard queue.indices.contains(index) else { return playFromUser(items, startingAt: 0) }
        queue.append(contentsOf: items)
        return false
    }

    func togglePlayPause() {
        guard let item = currentItem else { return }
        if player.currentItem?.status == .failed {
            loadCurrentTrack(autoplay: true)
            return
        }
        if isPlaying {
            player.pause()
            updateNowPlayingPlaybackState()
            reporter.progress(position: currentTime, isPaused: true, force: true)
        } else {
            resumePersistenceSuspended = false
            if currentItem != nil {
                PlaybackResumeStore.recordQueue(queue, index: index)
                PlaybackResumeStore.recordPosition(currentTime, index: index)
            }
            activateAudioSession()
            reporter.resumeOrStart(item: item, position: currentTime)
            player.play()
            updateNowPlayingPlaybackState()
        }
    }

    func next() {
        jump(by: 1)
    }

    func previous() {
        jump(by: -1)
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, duration > 0 ? duration : seconds))
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        clock.currentTime = clamped
        updateNowPlayingPlaybackState()
        reporter.progress(position: clamped, isPaused: player.timeControlStatus == .paused, force: true)
    }

    func stop() {
        resumePersistenceSuspended = true
        pendingResumeSeek = nil
        PlaybackResumeStore.clear()
        reporter.stop(position: currentTime)
        player.pause()
        player.replaceCurrentItem(with: nil)
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        queue = []
        index = 0
        clock.currentTime = 0
        clock.duration = 0
        isPlaying = false
        errorMessage = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    /// macOS lets each AVPlayer pick its own CoreAudio output device. `nil`
    /// follows the system output.
    func setAudioOutputDevice(_ uid: String?) {
        let value = uid?.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = (value?.isEmpty ?? true) ? nil : value
        audioOutputDeviceUID = selected
        player.audioOutputDeviceUniqueID = selected
        if let selected {
            UserDefaults.standard.set(selected, forKey: Self.audioOutputDeviceKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.audioOutputDeviceKey)
        }
    }

    /// Retry the current track after a stream or network failure.
    func retryCurrentTrack() {
        guard currentItem != nil else { return }
        loadCurrentTrack(autoplay: true)
    }

    /// Jumps to an existing queue entry (used by the desktop Up Next panel).
    func jumpToQueueIndex(_ target: Int) {
        guard queue.indices.contains(target), target != index else { return }
        index = target
        loadCurrentTrack(autoplay: true)
    }

    /// Puts the complete previous queue back, paused exactly where it was when
    /// the previous app process ended. The caller opens Now Playing.
    func restoreResume(_ snapshot: PlaybackResumeSnapshot) {
        guard !snapshot.queue.isEmpty, snapshot.queue.indices.contains(snapshot.index) else {
            PlaybackResumeStore.clear()
            return
        }
        resumePersistenceSuspended = false
        queue = snapshot.queue
        index = snapshot.index
        loadCurrentTrack(autoplay: false)
        pendingResumeSeek = snapshot.position
        clock.currentTime = snapshot.position
        updateNowPlayingPlaybackState()
    }

    // MARK: - Private

    private func jump(by delta: Int) {
        let target = index + delta
        guard queue.indices.contains(target) else { return }
        index = target
        loadCurrentTrack(autoplay: true)
    }

    private func loadCurrentTrack(autoplay: Bool) {
        guard let item = currentItem else { return }
        pendingResumeSeek = nil
        resumePersistenceSuspended = false
        let previousPosition = currentTime
        guard let url = streamURL?(item) else {
            reporter.stop(position: previousPosition, failed: true)
            errorMessage = "This track can't be streamed."
            return
        }

        errorMessage = nil
        clock.currentTime = 0
        clock.duration = item.duration

        itemStatusObservation?.invalidate()
        let playerItem = AVPlayerItem(url: url)
        itemStatusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            if item.status == .failed {
                Task { @MainActor in
                    guard let self, self.player.currentItem === item else { return }
                    self.failPlayback(item.error)
                }
            } else if item.status == .readyToPlay {
                Task { @MainActor in
                    self?.applyPendingResumeSeek(for: item)
                }
            }
        }
        player.replaceCurrentItem(with: playerItem)

        if autoplay {
            activateAudioSession()
            reporter.start(item: item, position: 0, previousPosition: previousPosition)
            player.play()
        }

        updateNowPlayingMetadata(for: item)
    }

    private func failPlayback(_ error: Error?) {
        guard errorMessage == nil, let item = currentItem else { return }
        errorMessage = "Couldn't play “\(item.name)”. Check your connection; if it keeps failing, this audio format may not be supported."
        reporter.stop(position: currentTime, failed: true)
        updateNowPlayingPlaybackState()
    }

    private func advanceAfterCompletion() {
        if hasNext {
            jump(by: 1)
        } else {
            resumePersistenceSuspended = true
            PlaybackResumeStore.clear()
            reporter.stop(position: duration)
            player.pause()
            seek(to: 0)
        }
    }

    private func applyPendingResumeSeek(for item: AVPlayerItem) {
        guard let target = pendingResumeSeek, player.currentItem === item else { return }
        pendingResumeSeek = nil
        let seconds = item.duration.seconds
        let position = seconds.isFinite && seconds > 0
            ? min(max(target, 0), seconds)
            : max(target, 0)
        player.seek(
            to: CMTime(seconds: position, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
        clock.currentTime = position
        updateNowPlayingPlaybackState()
    }

    private func observeResumeState() {
        $queue.combineLatest($index)
            .sink { [weak self] queue, index in
                guard let self, !self.resumePersistenceSuspended,
                      !queue.isEmpty, queue.indices.contains(index) else { return }
                PlaybackResumeStore.recordQueue(queue, index: index)
            }
            .store(in: &resumeCancellables)

        clock.$currentTime
            .sink { [weak self] seconds in
                guard let self, !self.resumePersistenceSuspended,
                      !self.queue.isEmpty, self.queue.indices.contains(self.index) else { return }
                PlaybackResumeStore.recordPosition(seconds, index: self.index)
            }
            .store(in: &resumeCancellables)
    }

    private func configureAudioSession() {
        #if canImport(UIKit)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
        } catch {
            // Playback usually still works; don't block the app on this.
        }
        #endif
    }

    /// AVPlayer activates the system audio device on its own on macOS; the
    /// AVAudioSession category setup only exists on iOS.
    private func activateAudioSession() {
        #if canImport(UIKit)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    private func addPeriodicTimeObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor in
                guard let self else { return }
                if seconds.isFinite, seconds >= 0 {
                    self.clock.currentTime = seconds
                }
                let itemDuration = self.player.currentItem?.duration.seconds ?? 0
                if itemDuration.isFinite, itemDuration > 0, abs(itemDuration - self.clock.duration) > 0.5 {
                    self.clock.duration = itemDuration
                }
                if seconds.isFinite, seconds >= 0 {
                    self.reporter.progress(
                        position: seconds,
                        isPaused: self.player.timeControlStatus == .paused
                    )
                }
            }
        }
    }

    private func observeTimeControlStatus() {
        timeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] observed, _ in
            let status = observed.timeControlStatus
            Task { @MainActor in
                guard let self else { return }
                let wasPlaying = self.isPlaying
                self.isPlaying = status == .playing
                self.isBuffering = status == .waitingToPlayAtSpecifiedRate
                if wasPlaying != self.isPlaying, self.currentItem != nil {
                    self.updateNowPlayingPlaybackState()
                    self.reporter.progress(
                        position: self.currentTime,
                        isPaused: status == .paused,
                        force: true
                    )
                }
            }
        }
    }

    private func observeEndOfTrack() {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let endedItem = notification.object as? AVPlayerItem
            Task { @MainActor in
                guard let self, let endedItem,
                      self.player.currentItem === endedItem else { return }
                self.advanceAfterCompletion()
            }
        }
    }

    private func observePlaybackFailures() {
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let detail = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let failedItem = notification.object as? AVPlayerItem
            Task { @MainActor in
                guard let self, let failedItem, self.player.currentItem === failedItem else { return }
                self.failPlayback(detail ?? failedItem.error)
            }
        }
    }

    // MARK: - Now Playing / remote control

    private func registerRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPlaying else { return }
                self.togglePlayPause()
            }
            return .success
        }

        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.togglePlayPause()
            }
            return .success
        }

        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.togglePlayPause()
            }
            return .success
        }

        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.next()
            }
            return .success
        }

        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.previous()
            }
            return .success
        }

        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in
                self?.seek(to: position)
            }
            return .success
        }
    }

    private func updateNowPlayingMetadata(for item: MediaItem) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.name,
            MPMediaItemPropertyPlaybackDuration: item.duration
        ]
        if let artist = item.artistLine {
            info[MPMediaItemPropertyArtist] = artist
        }
        if let album = item.album {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = 0
        info[MPNowPlayingInfoPropertyPlaybackRate] = 1.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = .playing

        guard let artworkURL = imageURL?(item.artworkItemID, 600) else { return }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: artworkURL),
                  let artwork = Self.makeNowPlayingArtwork(from: data) else { return }
            await MainActor.run {
                guard let self, self.currentItem?.id == item.id else { return }
                var current = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                current[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = current
            }
        }
    }

    private nonisolated static func makeNowPlayingArtwork(from data: Data) -> MPMediaItemArtwork? {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        #else
        guard let image = NSImage(data: data) else { return nil }
        #endif
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func updateNowPlayingPlaybackState() {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }
}
