import AppKit
import Combine
import Foundation

// MARK: - State

/// Where a track is in the offline-download lifecycle.
enum DownloadState: Equatable {
    case notDownloaded
    case queued
    case downloading(Double?)
    case downloaded
    case failed(String)
}

extension DownloadState {
    var actionLabel: String {
        switch self {
        case .notDownloaded: return "Download"
        case .queued, .downloading: return "Cancel download"
        case .downloaded: return "Remove download"
        case .failed: return "Retry download"
        }
    }

    var helpText: String {
        switch self {
        case .notDownloaded: return "Download for offline listening"
        case .queued: return "Waiting to download — click to cancel"
        case .downloading: return "Downloading — click to cancel"
        case .downloaded: return "Downloaded for offline listening — click to remove"
        case .failed(let message): return "Download failed: \(message) — click to retry"
        }
    }
}

/// Lyrics persisted next to a downloaded track, so the timed lyrics keep
/// working with no connection (and no server round trip).
struct StoredLyrics: Codable, Equatable {
    struct Line: Codable, Equatable {
        let time: Double
        let text: String
    }

    let lines: [Line]
    let isSynced: Bool

    init(document: LyricsDocument) {
        lines = document.lines.map { Line(time: $0.time, text: $0.text) }
        isSynced = document.isSynced
    }

    var document: LyricsDocument {
        LyricsDocument(
            lines: lines.enumerated().map { index, line in
                LyricLine(id: index, time: line.time, text: line.text)
            },
            isSynced: isSynced,
            attribution: "Lyrics from Jellyfin"
        )
    }
}

/// One locally stored track: its original audio file, the Jellyfin metadata
/// needed to rebuild the queue, and the saved lyrics.
struct DownloadRecord: Codable, Identifiable, Equatable {
    let item: MediaItem
    let audioFile: String
    let lyrics: StoredLyrics?
    let bytes: Int64
    let downloadedAt: Date
    var id: String { item.id }
}

private struct DownloadIndex: Codable {
    var version: Int
    var records: [DownloadRecord]
}

enum DownloadError: LocalizedError {
    case invalidURL
    case server(Int)
    case emptyFile

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "The server didn't provide a download address for this track."
        case .server(let code):
            return "The server refused this download (HTTP \(code))."
        case .emptyFile:
            return "The downloaded file was empty."
        }
    }
}

// MARK: - Store

/// Offline downloads for the macOS app. Keeps the original audio, artwork and
/// lyrics under Application Support so downloaded tracks play with no network
/// and no server round trip. The index is a JSON manifest that survives app
/// relaunches; in-flight downloads are tracked in memory.
@MainActor
final class DownloadStore: ObservableObject {
    static let shared = DownloadStore()

    /// Completed downloads, in the order they finished.
    @Published private(set) var records: [DownloadRecord] = []
    /// Fraction complete for tracks currently receiving bytes (0...1).
    @Published private(set) var activeProgress: [String: Double] = [:]
    /// Tracks queued or waiting for their audio transfer to begin.
    @Published private(set) var pending: Set<String> = []
    /// User-visible error for the last failed attempt of a track.
    @Published private(set) var failures: [String: String] = [:]

    /// Progress for the current queue run (reset whenever the queue starts
    /// from idle). Shown as the overall progress bar in the Downloads tab.
    @Published private(set) var batchCompletedCount = 0
    @Published private(set) var batchTotalCount = 0
    @Published private(set) var batchCompletedBytes: Int64 = 0
    @Published private(set) var batchPlannedBytes: Int64 = 0

    let rootURL: URL
    /// Audio folders live directly in Downloads: `<Artist>/<Album>/<file>`.
    /// (`audioDirectory` is the same URL as `rootURL`; the separate name
    /// keeps every path helper reading clearly.)
    private let audioDirectory: URL
    /// Hidden bookkeeping: `.Meteora/index.json` and `.Meteora/artwork/`.
    private let metadataDirectory: URL
    private let artworkDirectory: URL
    private let indexURL: URL

    /// How many tracks may transfer at once. Keeps a big selection from
    /// opening hundreds of connections (or hammering the server) while still
    /// using more than one stream.
    private let maxConcurrentDownloads = 3

    private struct QueuedDownload {
        let item: MediaItem
        let client: JellyfinClient
    }

    private var recordByID: [String: DownloadRecord] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var tokens: [String: UUID] = [:]
    private var queue: [QueuedDownload] = []
    /// Track metadata for everything queued or transferring right now.
    private var pendingItemByID: [String: MediaItem] = [:]
    /// Ids of the tracks currently receiving bytes, in start order.
    private var activeIDs: [String] = []

    private init() {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        // METEORA_DOWNLOADS_DIR lets automated checks point the store at an
        // isolated folder so they don't touch the user's real downloads.
        let environment = ProcessInfo.processInfo.environment
        let root: URL
        if let override = environment["METEORA_DOWNLOADS_DIR"], !override.isEmpty {
            root = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            root = support
                .appendingPathComponent("Meteora Music", isDirectory: true)
                .appendingPathComponent("Downloads", isDirectory: true)
        }
        rootURL = root
        audioDirectory = root
        metadataDirectory = root.appendingPathComponent(".Meteora", isDirectory: true)
        artworkDirectory = metadataDirectory.appendingPathComponent("artwork", isDirectory: true)
        indexURL = metadataDirectory.appendingPathComponent("index.json")
        loadIndex()
    }

    // MARK: Queries

    func state(for itemID: String) -> DownloadState {
        if recordByID[itemID] != nil { return .downloaded }
        if let progress = activeProgress[itemID] { return .downloading(progress) }
        if pending.contains(itemID) { return .queued }
        if let message = failures[itemID] { return .failed(message) }
        return .notDownloaded
    }

    func isDownloaded(_ itemID: String) -> Bool {
        recordByID[itemID] != nil
    }

    var totalBytes: Int64 {
        records.reduce(0) { $0 + $1.bytes }
    }

    var formattedTotalSize: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    /// Tracks currently receiving bytes.
    var activeDownloadCount: Int { activeProgress.count }

    /// Tracks waiting in the queue for a free transfer slot.
    var queuedDownloadCount: Int {
        max(0, pending.count - activeProgress.count)
    }

    /// True while any download is queued, starting or in progress.
    var hasPendingDownloads: Bool { !pending.isEmpty }

    /// Tracks currently receiving bytes (in start order), for the Downloads
    /// tab's live list.
    var activeItems: [MediaItem] {
        activeIDs.compactMap { pendingItemByID[$0] }
    }

    /// Tracks waiting for a transfer slot, in queue order.
    var queuedItems: [MediaItem] {
        queue.map(\.item)
    }

    /// 0...1 progress over the whole current queue run: the bytes of finished
    /// files plus each in-flight file's reported fraction weighted by its
    /// estimated size. Falls back to a track-count ratio when sizes are
    /// unknown. Stays at the last value when the queue drains.
    var overallDownloadProgress: Double {
        guard batchTotalCount > 0 else { return 0 }
        if batchPlannedBytes > 0 {
            var transferred = Double(batchCompletedBytes)
            for (id, fraction) in activeProgress {
                guard let item = pendingItemByID[id] else { continue }
                transferred += Double(Self.estimatedBytes(for: item)) * max(0, min(1, fraction))
            }
            return max(0, min(1, transferred / Double(batchPlannedBytes)))
        }
        return max(0, min(1, Double(batchCompletedCount) / Double(batchTotalCount)))
    }

    /// A rough size for a bulk download: the media source's exact size when
    /// the server supplied it, otherwise bitrate × duration.
    static func estimatedBytes(for item: MediaItem) -> Int64 {
        if let size = item.audioSource?.size, size > 0 { return size }
        if let bitrate = item.stats.bitrate, bitrate > 0, item.duration > 0 {
            return Int64(Double(bitrate) * item.duration / 8.0)
        }
        return 0
    }

    static func estimatedBytes(for items: [MediaItem]) -> Int64 {
        items.reduce(0) { $0 + estimatedBytes(for: $1) }
    }

    /// Free space on the volume that holds the Downloads folder, for warning
    /// before a bulk download that might not fit.
    static func availableDiskSpace() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        ) else { return nil }
        return values.volumeAvailableCapacityForImportantUsage
    }

    /// The local audio file for a track, if it has been downloaded.
    func localAudioURL(for item: MediaItem) -> URL? {
        guard let record = recordByID[item.id] else { return nil }
        let url = audioFileURL(record.audioFile)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// A downloaded artwork file for an item id (albums/artists/tracks all use
    /// the same artwork id convention as the Jellyfin image endpoint).
    func localArtworkURL(forArtworkID id: String) -> URL? {
        let url = artworkFileURL(id)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Offline lyrics for a downloaded track.
    func lyricsDocument(for itemID: String) -> LyricsDocument? {
        recordByID[itemID]?.lyrics?.document
    }

    // MARK: Actions

    /// Adds a track to the download queue (or starts it straight away when a
    /// transfer slot is free). Tracks already downloaded or already queued are
    /// ignored, so a bulk "select all" is safe to repeat.
    func download(_ item: MediaItem, client: JellyfinClient) {
        guard recordByID[item.id] == nil,
              !pending.contains(item.id),
              tasks[item.id] == nil
        else { return }
        // A fresh queue run gets fresh progress counters.
        if pending.isEmpty {
            batchCompletedCount = 0
            batchTotalCount = 0
            batchCompletedBytes = 0
            batchPlannedBytes = 0
        }
        failures[item.id] = nil
        pending.insert(item.id)
        pendingItemByID[item.id] = item
        batchTotalCount += 1
        batchPlannedBytes += Self.estimatedBytes(for: item)
        queue.append(QueuedDownload(item: item, client: client))
        pumpQueue()
    }

    func download(_ items: [MediaItem], client: JellyfinClient) {
        for item in items {
            download(item, client: client)
        }
    }

    /// Starts queued downloads until every transfer slot is busy. Called when
    /// new tracks are queued and whenever one finishes, fails or is cancelled.
    private func pumpQueue() {
        while activeProgress.count < maxConcurrentDownloads, !queue.isEmpty {
            let next = queue.removeFirst()
            guard recordByID[next.item.id] == nil,
                  pending.contains(next.item.id),
                  tasks[next.item.id] == nil
            else { continue }
            let token = UUID()
            tokens[next.item.id] = token
            // Starting a transfer is reported as "downloading at 0%" so the
            // row switches to a progress ring before the first byte arrives.
            activeProgress[next.item.id] = 0
            activeIDs.append(next.item.id)
            tasks[next.item.id] = Task { [weak self] in
                await self?.performDownload(of: next.item, client: next.client, token: token)
            }
        }
    }

    /// Clicking a row's download glyph: download, cancel, retry or remove
    /// depending on where the track currently is.
    func toggle(_ item: MediaItem, client: JellyfinClient) {
        switch state(for: item.id) {
        case .downloaded:
            remove(item.id)
        case .queued, .downloading:
            cancel(item.id)
        case .failed:
            failures[item.id] = nil
            download(item, client: client)
        case .notDownloaded:
            download(item, client: client)
        }
    }

    func cancel(_ itemID: String) {
        queue.removeAll { $0.item.id == itemID }
        tasks[itemID]?.cancel()
        tasks[itemID] = nil
        tokens[itemID] = nil
        if let item = pendingItemByID[itemID] {
            // Removing something that never finished shrinks this queue run
            // so the overall progress bar doesn't stall short of the end.
            batchTotalCount = max(0, batchTotalCount - 1)
            batchPlannedBytes = max(0, batchPlannedBytes - Self.estimatedBytes(for: item))
        }
        pendingItemByID[itemID] = nil
        pending.remove(itemID)
        activeProgress[itemID] = nil
        activeIDs.removeAll { $0 == itemID }
        pumpQueue()
    }

    /// Cancels every queued and in-progress download, leaving finished
    /// downloads on disk untouched. Failed rows go back to "not downloaded".
    func cancelAllPending() {
        queue.removeAll()
        for (id, task) in tasks {
            task.cancel()
            tokens[id] = nil
        }
        tasks.removeAll()
        tokens.removeAll()
        pending.removeAll()
        pendingItemByID.removeAll()
        activeIDs.removeAll()
        activeProgress.removeAll()
        failures.removeAll()
        batchCompletedCount = 0
        batchTotalCount = 0
        batchCompletedBytes = 0
        batchPlannedBytes = 0
    }

    func remove(_ itemID: String) {
        cancel(itemID)
        failures[itemID] = nil
        guard let record = recordByID.removeValue(forKey: itemID) else { return }
        try? FileManager.default.removeItem(at: audioFileURL(record.audioFile))
        removeEmptyFolder(ifEmptyFor: record.audioFile)
        records.removeAll { $0.id == itemID }
        pruneArtwork(referencedBy: record.item)
        persistIndex()
    }

    func remove(_ items: [MediaItem]) {
        for item in items {
            remove(item.id)
        }
    }

    func removeAll() {
        queue.removeAll()
        for (id, task) in tasks {
            task.cancel()
            tokens[id] = nil
        }
        tasks.removeAll()
        tokens.removeAll()
        pending.removeAll()
        pendingItemByID.removeAll()
        activeIDs.removeAll()
        activeProgress.removeAll()
        failures.removeAll()
        batchCompletedCount = 0
        batchTotalCount = 0
        batchCompletedBytes = 0
        batchPlannedBytes = 0
        records.removeAll()
        recordByID.removeAll()
        let manager = FileManager.default
        try? manager.removeItem(at: audioDirectory)
        try? manager.removeItem(at: artworkDirectory)
        try? manager.removeItem(at: indexURL)
    }

    /// Ensures the on-disk download folders exist (used before revealing in
    /// Finder, even while the list is empty).
    func ensureStorage() {
        try? ensureDirectories()
    }

    // MARK: Downloading

    private func performDownload(
        of item: MediaItem,
        client: JellyfinClient,
        token: UUID
    ) async {
        defer {
            if tokens[item.id] == token {
                // Failed tracks never become records: shrink the run so the
                // overall bar still reaches the end after an error.
                if recordByID[item.id] == nil, let pendingItem = pendingItemByID[item.id] {
                    batchTotalCount = max(0, batchTotalCount - 1)
                    batchPlannedBytes = max(0, batchPlannedBytes - Self.estimatedBytes(for: pendingItem))
                }
                tokens[item.id] = nil
                tasks[item.id] = nil
                pending.remove(item.id)
                pendingItemByID[item.id] = nil
                activeProgress[item.id] = nil
                activeIDs.removeAll { $0 == item.id }
            }
            // The slot this track used is free now: start the next queued one.
            pumpQueue()
        }

        do {
            try ensureDirectories()

            // Prefer Jellyfin's own Download endpoint (original file, real
            // filename in Content-Disposition); fall back to the static stream
            // URL if that endpoint is unavailable on this server.
            let candidates = [client.downloadURL(for: item), client.streamURL(for: item)]
                .compactMap { $0 }
            guard !candidates.isEmpty else { throw DownloadError.invalidURL }

            let staging = metadataDirectory.appendingPathComponent(".incoming-\(safeFileName(item.id))")
            defer { try? FileManager.default.removeItem(at: staging) }

            let progress: @Sendable (Double) -> Void = { [weak self] fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.tokens[item.id] == token else { return }
                    self.activeProgress[item.id] = fraction
                }
            }

            var size: Int64 = 0
            var fetched = false
            var suggestedFilename: String?
            var lastError: Error = DownloadError.invalidURL

            for url in candidates {
                activeProgress[item.id] = 0
                var request = URLRequest(url: url)
                request.timeoutInterval = 60
                let downloader = FileDownloader(destination: staging, onProgress: progress)
                do {
                    size = try await downloader.run(request)
                    suggestedFilename = downloader.suggestedFilename
                    fetched = true
                    break
                } catch {
                    if Self.isCancellation(error) { return }
                    lastError = error
                }
            }
            guard fetched else { throw lastError }
            guard !Task.isCancelled, tokens[item.id] == token else { return }

            // Name the local file the same as Jellyfin's file (from the
            // Content-Disposition header); fall back to the track title when
            // the server doesn't send one. Collisions get " (2)" etc.
            let split = suggestedFilename.flatMap(Self.splitSuggestedFilename)
            let fallbackStem = item.name.isEmpty ? "Track \(item.id)" : item.name
            let stem = Self.sanitizedFileStem(split?.stem ?? fallbackStem, fallback: "Track \(item.id)")
            let ext = Self.fileExtension(for: item, suggested: split?.ext)
            // Sort into one folder per album: "<Artist> ---- <Album>".
            let folder = Self.folderPath(for: item)
            let folderURL = audioFileURL(folder)
            try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            let audioName = uniqueAudioRelativePath(
                folder: folder,
                base: stem,
                ext: ext,
                existingNames: Set(records.map { $0.audioFile.lowercased() })
            )
            let destination = audioFileURL(audioName)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: staging, to: destination)

            // Artwork and lyrics are best-effort extras: the audio is the
            // download, and a cover or lyric failure must not fail the track.
            await cacheArtwork(for: item, client: client)
            let lyrics = await fetchLyrics(for: item, client: client)

            guard !Task.isCancelled, tokens[item.id] == token else {
                try? FileManager.default.removeItem(at: destination)
                removeEmptyFolder(ifEmptyFor: audioName)
                return
            }

            let record = DownloadRecord(
                item: item,
                audioFile: audioName,
                lyrics: lyrics,
                bytes: size,
                downloadedAt: Date()
            )
            recordByID[record.id] = record
            records.append(record)
            batchCompletedCount += 1
            batchCompletedBytes += size
            persistIndex()
        } catch {
            if Self.isCancellation(error) { return }
            failures[item.id] = Self.message(for: error)
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    private static func message(for error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }

    private func cacheArtwork(for item: MediaItem, client: JellyfinClient) async {
        for artworkID in artworkIDs(for: item) {
            let destination = artworkFileURL(artworkID)
            if FileManager.default.fileExists(atPath: destination.path) { continue }
            guard let url = client.imageURL(itemID: artworkID, maxHeight: 900) else { continue }
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty
            else { continue }
            try? ensureDirectories()
            try? data.write(to: destination, options: .atomic)
        }
    }

    private func fetchLyrics(for item: MediaItem, client: JellyfinClient) async -> StoredLyrics? {
        guard let response = try? await client.lyrics(for: item.id),
              let document = LyricsService.makeDocument(from: response)
        else { return nil }
        return StoredLyrics(document: document)
    }

    // MARK: Files

    private func ensureDirectories() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        try manager.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
    }

    /// Artwork ids worth caching for an item: its own artwork id plus the album
    /// id, so album cards and the album hero still have art offline.
    private func artworkIDs(for item: MediaItem) -> Set<String> {
        var ids: Set<String> = [item.artworkItemID]
        if let albumID = item.albumId, !albumID.isEmpty {
            ids.insert(albumID)
        }
        return ids
    }

    private func artworkFileURL(_ artworkID: String) -> URL {
        artworkDirectory.appendingPathComponent("\(safeFileName(artworkID)).img")
    }

    private func pruneArtwork(referencedBy item: MediaItem) {
        let candidates = artworkIDs(for: item)
        let stillUsed = Set(records.flatMap { artworkIDs(for: $0.item) })
        for id in candidates where !stillUsed.contains(id) {
            try? FileManager.default.removeItem(at: artworkFileURL(id))
        }
    }

    private func safeFileName(_ value: String) -> String {
        String(value.map { character in
            character.isLetter || character.isNumber || character == "-" || character == "_"
                ? character
                : "_"
        })
    }

    private static func fileExtension(for item: MediaItem, suggested: String? = nil) -> String {
        if let suggested = suggested?.lowercased(),
           !suggested.isEmpty,
           suggested.count <= 8,
           suggested.allSatisfy({ $0.isLetter || $0.isNumber }) {
            return suggested
        }
        if let container = item.streamContainer?.lowercased(),
           !container.isEmpty,
           container.allSatisfy({ $0.isLetter || $0.isNumber }) {
            return container
        }
        return "audio"
    }

    /// Splits "Aurora (I).flac" (or a server path ending in it) into its stem
    /// and extension. Returns nil when there is no usable name.
    private static func splitSuggestedFilename(_ suggested: String) -> (stem: String, ext: String?)? {
        let name = (suggested as NSString).lastPathComponent
        guard !name.isEmpty, !name.hasPrefix(".") else { return nil }
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        guard !stem.isEmpty else { return nil }
        return (stem, ext.isEmpty ? nil : ext)
    }

    /// Makes a server filename safe for the local Downloads folder while
    /// keeping its words (including accents and symbols) intact. Length is
    /// capped by UTF-8 bytes so it always fits the filesystem's name limit.
    private static func sanitizedFileStem(
        _ raw: String,
        fallback: String,
        maxUTF8Bytes: Int = 180
    ) -> String {
        var cleaned = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .components(separatedBy: .controlCharacters)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        if cleaned.isEmpty { cleaned = fallback }
        if cleaned.utf8.count > maxUTF8Bytes {
            var result = ""
            for character in cleaned {
                if result.utf8.count + character.utf8.count > maxUTF8Bytes { break }
                result.append(character)
            }
            cleaned = result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return cleaned.isEmpty ? fallback : cleaned
    }

    /// The nested on-disk folder for an item's audio: `Artist/Album`. Uses
    /// the album artist so every track of an album lands in the same folder.
    static func folderPath(for item: MediaItem) -> String {
        "\(artistFolderName(for: item))/\(albumFolderName(for: item))"
    }

    static func artistFolderName(for item: MediaItem) -> String {
        let artistRaw = [item.albumArtist, item.artistLine]
            .compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            ?? "Unknown Artist"
        return sanitizedFileStem(artistRaw, fallback: "Unknown Artist", maxUTF8Bytes: 160)
    }

    static func albumFolderName(for item: MediaItem) -> String {
        let albumValue = (item.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return sanitizedFileStem(albumValue.isEmpty ? "Singles" : albumValue, fallback: "Singles", maxUTF8Bytes: 160)
    }

    /// Builds a URL under Downloads from a stored slash-separated relative
    /// path (for example `Ed Sheeran/÷ (Deluxe)/Galway Girl.flac`).
    private func audioFileURL(_ relativePath: String) -> URL {
        relativePath.split(separator: "/").reduce(audioDirectory) { url, component in
            url.appendingPathComponent(String(component))
        }
    }

    /// A folder-relative path that no other download record (or existing
    /// file) is using. Duplicate filenames inside one album folder get
    /// " (2)", " (3)"…; the same filename in another album is fine.
    private func uniqueAudioRelativePath(
        folder: String,
        base: String,
        ext: String,
        existingNames: Set<String>
    ) -> String {
        let folderPrefix = "\(folder)/"
        let folderURL = audioFileURL(folder)
        var fileName = "\(base).\(ext)"
        var counter = 2
        let manager = FileManager.default
        while existingNames.contains("\(folderPrefix)\(fileName)".lowercased())
            || manager.fileExists(atPath: folderURL.appendingPathComponent(fileName).path) {
            fileName = "\(base) (\(counter)).\(ext)"
            counter += 1
        }
        return "\(folderPrefix)\(fileName)"
    }

    /// Moves downloads created by earlier builds into the final layout:
    /// `.Meteora/index.json` + `.Meteora/artwork/`, and album tracks under
    /// `Downloads/<Artist>/<Album>/`. Earlier builds kept audio under
    /// `Downloads/audio/`, either flat or in one `ARTIST ---- Album` folder.
    /// Files still named after the old Jellyfin item id are renamed too.
    private func migrateLegacyLayout() -> Bool {
        let manager = FileManager.default
        let legacyAudioDirectory = rootURL.appendingPathComponent("audio", isDirectory: true)
        let legacyArtworkDirectory = rootURL.appendingPathComponent("artwork", isDirectory: true)
        let legacyIndexURL = rootURL.appendingPathComponent("index.json")
        var changed = false
        var used = Set(records.map { $0.audioFile.lowercased() })

        for index in records.indices {
            let record = records[index]
            let finalPrefix = "\(Self.folderPath(for: record.item))/"
            // Already in the final Artist/Album layout.
            guard !record.audioFile.hasPrefix(finalPrefix) else { continue }
            let currentURL = legacyAudioDirectory.appendingPathComponent(record.audioFile)
            guard manager.fileExists(atPath: currentURL.path) else { continue }
            let ext = (record.audioFile as NSString).pathExtension
            guard !ext.isEmpty else { continue }

            let oldStem = ((record.audioFile as NSString).lastPathComponent as NSString).deletingPathExtension
            let folder = Self.folderPath(for: record.item)
            let folderURL = audioFileURL(folder)
            try? manager.createDirectory(at: folderURL, withIntermediateDirectories: true)

            let stem: String
            if oldStem == safeFileName(record.item.id) {
                stem = Self.sanitizedFileStem(
                    record.item.name.isEmpty ? "Track \(record.item.id)" : record.item.name,
                    fallback: "Track \(record.item.id)"
                )
            } else {
                stem = oldStem
            }

            var fileName = "\(stem).\(ext)"
            var counter = 2
            while used.contains("\(folder.lowercased())/\(fileName.lowercased())")
                || manager.fileExists(atPath: folderURL.appendingPathComponent(fileName).path) {
                fileName = "\(stem) (\(counter)).\(ext)"
                counter += 1
            }
            let nextURL = folderURL.appendingPathComponent(fileName)
            guard (try? manager.moveItem(at: currentURL, to: nextURL)) != nil else { continue }
            used.remove(record.audioFile.lowercased())
            let relativePath = "\(folder)/\(fileName)"
            used.insert(relativePath.lowercased())
            records[index] = DownloadRecord(
                item: record.item,
                audioFile: relativePath,
                lyrics: record.lyrics,
                bytes: record.bytes,
                downloadedAt: record.downloadedAt
            )
            changed = true
        }

        // Cached artwork used to live in Downloads/artwork.
        if manager.fileExists(atPath: legacyArtworkDirectory.path) {
            try? manager.createDirectory(at: metadataDirectory, withIntermediateDirectories: true)
            if !manager.fileExists(atPath: artworkDirectory.path) {
                try? manager.moveItem(at: legacyArtworkDirectory, to: artworkDirectory)
            }
            changed = true
        }
        // Old audio/ folder and top-level index.json. The audio folder may
        // still hold the empty "Artist ---- Album" subfolders its files came
        // from, so only leave it alone if some real file is still in there.
        if manager.fileExists(atPath: legacyAudioDirectory.path) {
            _ = removeDirectoryIfItHoldsOnlyEmptySubfolders(legacyAudioDirectory)
        }
        if manager.fileExists(atPath: legacyIndexURL.path) {
            try? manager.removeItem(at: legacyIndexURL)
            changed = true
        }
        return changed
    }

    /// Removes a leftover folder tree that contains nothing but empty
    /// subfolders. Returns false (and changes nothing) if any real file is
    /// inside, so orphaned audio is never deleted.
    private func removeDirectoryIfItHoldsOnlyEmptySubfolders(_ directory: URL) -> Bool {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else { return false }
        var directories: [URL] = []
        while let item = enumerator.nextObject() as? URL {
            let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDirectory {
                directories.append(item)
                continue
            }
            // Finder's folder-state file isn't a real leftover: remove it and
            // keep cleaning so an otherwise-empty old audio/ can go too.
            if item.lastPathComponent == ".DS_Store" {
                try? manager.removeItem(at: item)
                continue
            }
            return false
        }
        for subdirectory in directories.sorted(by: { $0.path.count > $1.path.count }) {
            try? manager.removeItem(at: subdirectory)
        }
        try? manager.removeItem(at: directory)
        return true
    }

    /// Deletes the album folder (and then the artist folder) once its last
    /// track has been removed.
    private func removeEmptyFolder(ifEmptyFor relativePath: String) {
        let parts = relativePath.split(separator: "/").map(String.init)
        guard parts.count > 1 else { return }
        // Deepest folder first: Album, then Artist.
        for depth in stride(from: parts.count - 1, through: 1, by: -1) {
            let folderURL = parts[..<depth].reduce(audioDirectory) { url, component in
                url.appendingPathComponent(component, isDirectory: true)
            }
            guard let remaining = try? FileManager.default.contentsOfDirectory(atPath: folderURL.path),
                  remaining.allSatisfy({ $0 == ".DS_Store" }) else { break }
            try? FileManager.default.removeItem(at: folderURL)
        }
    }

    // MARK: Index persistence

    private func loadIndex() {
        let manager = FileManager.default
        let legacyIndexURL = rootURL.appendingPathComponent("index.json")
        // Before this layout, the index sat at Downloads/index.json and audio
        // lived under Downloads/audio/. If only that index is present, load
        // it and migrate everything into Artist/Album folders + .Meteora/.
        let usingLegacyLayout = !manager.fileExists(atPath: indexURL.path)
            && manager.fileExists(atPath: legacyIndexURL.path)
        let sourceURL = usingLegacyLayout ? legacyIndexURL : indexURL
        guard let data = try? Data(contentsOf: sourceURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let index = try? decoder.decode(DownloadIndex.self, from: data) else { return }

        if usingLegacyLayout {
            let legacyAudioDirectory = rootURL.appendingPathComponent("audio", isDirectory: true)
            records = index.records.filter { record in
                manager.fileExists(atPath: legacyAudioDirectory.appendingPathComponent(record.audioFile).path)
            }
            _ = migrateLegacyLayout()
            persistIndex()
        } else {
            records = index.records.filter { record in
                manager.fileExists(atPath: audioFileURL(record.audioFile).path)
            }
        }

        recordByID = [:]
        for record in records {
            recordByID[record.id] = record
        }

        // A previous migration may have left an empty `audio/` shell behind
        // (for example because Finder put a .DS_Store in it). Clear it when it
        // holds nothing but empty subfolders; a real artist folder called
        // "audio" full of tracks is left untouched.
        let leftoverAudio = rootURL.appendingPathComponent("audio", isDirectory: true)
        if manager.fileExists(atPath: leftoverAudio.path) {
            _ = removeDirectoryIfItHoldsOnlyEmptySubfolders(leftoverAudio)
        }
    }

    private func persistIndex() {
        do {
            try ensureDirectories()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(DownloadIndex(version: 1, records: records))
            try data.write(to: indexURL, options: .atomic)
        } catch {
            // The in-memory records stay valid; the next change retries.
        }
    }
}

// MARK: - Artwork resolution

extension JellyfinClient {
    /// Artwork URL that prefers a downloaded local copy when one exists, so
    /// downloaded albums and tracks keep their covers with no connection.
    @MainActor
    func resolvedImageURL(itemID: String, maxHeight: Int) -> URL? {
        if let local = DownloadStore.shared.localArtworkURL(forArtworkID: itemID) {
            return local
        }
        return imageURL(itemID: itemID, maxHeight: maxHeight)
    }
}

// MARK: - File downloader

/// A one-shot URLSession download whose delegate reports byte progress and
/// moves the finished temp file to its final destination. Supports Swift task
/// cancellation so cancelling a download aborts the transfer immediately.
private final class FileDownloader: NSObject, URLSessionDownloadDelegate {
    private let destination: URL
    private let onProgress: @Sendable (Double) -> Void

    private var continuation: CheckedContinuation<Int64, Error>?
    private var session: URLSession?
    private var completedSize: Int64 = 0
    private var finishError: Error?
    private var cancelled = false
    /// The filename Jellyfin attached via Content-Disposition, if any.
    private(set) var suggestedFilename: String?

    init(destination: URL, onProgress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func run(_ request: URLRequest) async throws -> Int64 {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int64, Error>) in
                self.continuation = continuation
                if cancelled {
                    continuation.resume(throwing: URLError(.cancelled))
                    self.continuation = nil
                    return
                }
                let session = URLSession(
                    configuration: .ephemeral,
                    delegate: self,
                    delegateQueue: nil
                )
                self.session = session
                session.downloadTask(with: request).resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    private func cancel() {
        cancelled = true
        session?.invalidateAndCancel()
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(fraction)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let response = downloadTask.response as? HTTPURLResponse else {
            finishError = URLError(.badServerResponse)
            return
        }
        guard (200..<300).contains(response.statusCode) else {
            finishError = DownloadError.server(response.statusCode)
            return
        }
        if let disposition = response.value(forHTTPHeaderField: "Content-Disposition") {
            suggestedFilename = Self.filename(fromContentDisposition: disposition)
        }
        do {
            let manager = FileManager.default
            try? manager.removeItem(at: destination)
            try manager.moveItem(at: location, to: destination)
            let values = try destination.resourceValues(forKeys: [.fileSizeKey])
            completedSize = Int64(values.fileSize ?? 0)
        } catch {
            finishError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        guard let continuation else { return }
        self.continuation = nil
        self.session = nil

        if let error {
            try? FileManager.default.removeItem(at: destination)
            continuation.resume(throwing: error)
        } else if let finishError {
            try? FileManager.default.removeItem(at: destination)
            continuation.resume(throwing: finishError)
        } else if completedSize > 0 {
            continuation.resume(returning: completedSize)
        } else {
            try? FileManager.default.removeItem(at: destination)
            continuation.resume(throwing: DownloadError.emptyFile)
        }
    }

    /// Reads the filename out of an "attachment; filename=...; filename*=UTF-8''..."
    /// header, preferring the RFC 5987 UTF-8 form when both are present.
    static func filename(fromContentDisposition header: String) -> String? {
        let parts = header.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }

        for part in parts where part.lowercased().hasPrefix("filename*=") {
            var value = String(part.dropFirst("filename*=".count))
            // charset'language'percent-encoded-name
            if let firstQuote = value.firstIndex(of: "'"),
               let secondQuote = value[value.index(after: firstQuote)...].firstIndex(of: "'") {
                value = String(value[value.index(after: secondQuote)...])
            }
            if let decoded = value.removingPercentEncoding, !decoded.isEmpty {
                return decoded
            }
        }

        for part in parts where part.lowercased().hasPrefix("filename=") {
            var value = String(part.dropFirst("filename=".count))
                .trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast())
            }
            if let decoded = value.removingPercentEncoding, decoded.contains("%") == false, !decoded.isEmpty {
                return decoded
            }
            if !value.isEmpty { return value }
        }
        return nil
    }
}
