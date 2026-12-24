import AppKit
import AVFoundation
import Foundation

/// End-to-end checks for the macOS offline downloads store, run against the
/// local mock Jellyfin server (`Tools/mock_server.py --port 8096`) with an
/// isolated downloads folder:
///
///   METEORA_DOWNLOADS_DIR=build/download-checks METEORA_SERVER=http://127.0.0.1:8096 \
///     build/downloads-checks seed
///   METEORA_DOWNLOADS_DIR=build/download-checks METEORA_SERVER=http://127.0.0.1:8096 \
///     build/downloads-checks verify
///
/// `seed` downloads a whole album; `verify` is a brand-new process, so it
/// checks the on-disk index survives a relaunch, plays the local file with
/// AVPlayer, exercises remove / re-download / remove-all.
@main
struct DownloadsChecks {
    static let albumName = "Aurora Sessions"
    static let expectedTracks = 5

    @MainActor
    static func main() async {
        let phase = CommandLine.arguments.dropFirst().first ?? "seed"
        do {
            switch phase {
            case "seed":
                try await seed()
            case "verify":
                try await verify()
            default:
                print("usage: downloads-checks seed|verify")
                exit(2)
            }
        } catch {
            print("FAILED: \(error)")
            exit(1)
        }
    }

    // MARK: - Helpers

    @MainActor
    static func makeClient() async throws -> (JellyfinClient, JellyfinSession) {
        let environment = ProcessInfo.processInfo.environment
        let address = environment["METEORA_SERVER"] ?? "http://127.0.0.1:8096"
        guard let server = URL(string: address) else {
            throw CheckError.message("bad METEORA_SERVER")
        }
        let session = try await JellyfinClient.authenticate(
            serverURL: server,
            username: "thomas",
            password: "test",
            deviceID: "downloads-checks"
        )
        let client = JellyfinClient(
            baseURL: server,
            token: session.accessToken,
            deviceID: "downloads-checks"
        )
        return (client, session)
    }

    @MainActor
    static func loadAlbum(
        client: JellyfinClient,
        session: JellyfinSession
    ) async throws -> (album: MediaItem, tracks: [MediaItem]) {
        let albums = try await client.albums(userID: session.userID)
        guard let album = albums.first(where: { $0.name == albumName }) else {
            throw CheckError.message("album \(albumName) not found in mock library")
        }
        let tracks = try await client.tracks(inAlbum: album.id, userID: session.userID)
        guard tracks.count == expectedTracks else {
            throw CheckError.message("expected \(expectedTracks) tracks, got \(tracks.count)")
        }
        return (album, tracks)
    }

    @MainActor
    static func waitUntil(
        timeout: TimeInterval = 60,
        _ predicate: () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return true }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return predicate()
    }

    static func check(_ condition: Bool, _ label: String) throws {
        if condition {
            print("  ok  \(label)")
        } else {
            throw CheckError.message("check failed: \(label)")
        }
    }

    // MARK: - Seed

    @MainActor
    static func seed() async throws {
        let (client, session) = try await makeClient()
        let (album, tracks) = try await loadAlbum(client: client, session: session)
        let store = DownloadStore.shared
        print("Downloads root: \(store.rootURL.path)")
        try check(store.records.isEmpty, "fresh isolated downloads folder is empty")
        try check(tracks.allSatisfy { store.state(for: $0.id) == .notDownloaded }, "tracks start as not downloaded")

        let started = Date()
        store.download(tracks, client: client)

        var sawActive = false
        var lastSummary = ""
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            let states = tracks.map { store.state(for: $0.id) }
            if states.contains(where: { if case .queued = $0 { return true }; if case .downloading = $0 { return true }; return false }) {
                sawActive = true
            }
            let summary = states.map { Self.describe($0) }.joined(separator: ", ")
            if summary != lastSummary {
                lastSummary = summary
                print("  states: \(summary)")
            }
            if states.allSatisfy({ $0 == .downloaded }) { break }
            if let failure = states.compactMap({ state -> String? in
                if case .failed(let message) = state { return message }
                return nil
            }).first {
                throw CheckError.message("download failed: \(failure)")
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }

        let elapsed = Date().timeIntervalSince(started)
        try check(tracks.allSatisfy { store.state(for: $0.id) == .downloaded }, "all \(tracks.count) album tracks are downloaded")
        try check(store.records.count == tracks.count, "index holds \(tracks.count) records")
        try check(sawActive, "observed queued/downloading states while transfer was in progress")
        try check(store.totalBytes > 0, "total downloaded size is \(store.formattedTotalSize) (\(store.totalBytes) bytes)")
        try check(store.batchTotalCount == tracks.count && store.batchCompletedCount == tracks.count, "queue progress counters show \(store.batchCompletedCount)/\(store.batchTotalCount) finished")
        try check(store.batchCompletedBytes == store.totalBytes, "queue byte counter matches the stored files")
        try check(store.overallDownloadProgress > 0.99, "overall queue progress reaches 100%")

        for track in tracks {
            guard let url = store.localAudioURL(for: track) else {
                throw CheckError.message("no local audio file for \(track.name)")
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
            if (size ?? 0) <= 0 {
                throw CheckError.message("empty audio file for \(track.name)")
            }
            try check(
                url.lastPathComponent == "\(track.name).wav",
                "keeps the Jellyfin filename: \(url.lastPathComponent)"
            )
        }
        print("  ok  every track has a non-empty local audio file")
        try check(
            store.records.allSatisfy { $0.audioFile.hasPrefix("Hollow Coast/Aurora Sessions/") },
            "all \(tracks.count) tracks sit under Downloads/Hollow Coast/Aurora Sessions/"
        )
        let rootEntries = (try? FileManager.default.contentsOfDirectory(atPath: store.rootURL.path))?.sorted() ?? []
        print("  Downloads root entries: \(rootEntries.joined(separator: ", "))")
        print("  downloaded in \(String(format: "%.2f", elapsed))s")

        let artworkURL = store.localArtworkURL(forArtworkID: album.id)
        try check(artworkURL != nil, "album artwork cached locally")
        if let artworkURL, let image = NSImage(contentsOf: artworkURL) {
            print("  ok  cached artwork decodes (\(Int(image.size.width))x\(Int(image.size.height)))")
        } else {
            throw CheckError.message("cached artwork does not decode")
        }

        let lyricTracks = tracks.filter { store.lyricsDocument(for: $0.id) != nil }
        try check(!lyricTracks.isEmpty, "lyrics saved for \(lyricTracks.count) of \(tracks.count) tracks")
        if let first = lyricTracks.first, let document = store.lyricsDocument(for: first.id) {
            try check(document.isSynced && !document.lines.isEmpty, "saved lyrics for “\(first.name)” are synced (\(document.lines.count) lines)")
        }

        let metadata = store.rootURL.appendingPathComponent(".Meteora")
        try check(FileManager.default.fileExists(atPath: metadata.appendingPathComponent("index.json").path), "index.json lives in the hidden .Meteora folder")
        try check(FileManager.default.fileExists(atPath: metadata.appendingPathComponent("artwork").path), "artwork cached in .Meteora/artwork")

        // Record state for the verify process: leave everything downloaded.
        print("SEED PASS — \(store.records.count) tracks ready on disk")
    }

    // MARK: - Verify

    @MainActor
    static func verify() async throws {
        let (client, session) = try await makeClient()
        let (album, tracks) = try await loadAlbum(client: client, session: session)
        let store = DownloadStore.shared

        try check(store.records.count == tracks.count, "a brand-new process reloads \(tracks.count) downloads from the on-disk index")
        try check(Set(store.records.map { $0.item.name }) == Set(tracks.map { $0.name }), "persisted metadata matches the album's tracks")
        print("  index order (completion order): \(store.records.map { $0.item.name }.joined(separator: ", "))")
        try check(tracks.allSatisfy { store.state(for: $0.id) == .downloaded }, "persisted tracks report .downloaded")

        // Artwork resolution should hand back local files, even though a
        // client pointed at a dead server is all an offline Mac would have.
        let offlineClient = JellyfinClient(
            baseURL: URL(string: "http://127.0.0.1:1")!,
            token: "offline",
            deviceID: "offline"
        )
        let resolvedArtwork = offlineClient.resolvedImageURL(itemID: album.id, maxHeight: 900)
        try check(resolvedArtwork?.isFileURL == true, "artwork URL resolves to the local cached file")
        if let resolvedArtwork, let image = NSImage(contentsOf: resolvedArtwork) {
            print("  ok  offline artwork decodes (\(Int(image.size.width))x\(Int(image.size.height)))")
        } else {
            throw CheckError.message("offline artwork missing")
        }

        // The local audio file must be playable with no network involved.
        guard let localURL = store.localAudioURL(for: tracks[0]) else {
            throw CheckError.message("no local audio URL for \(tracks[0].name)")
        }
        try check(localURL.isFileURL && FileManager.default.fileExists(atPath: localURL.path), "local audio path exists (\(localURL.lastPathComponent))")
        try check(localURL.lastPathComponent == "\(tracks[0].name).wav", "server filename survives reload / legacy migration (\(localURL.lastPathComponent))")
        try check(localURL.deletingLastPathComponent().lastPathComponent == "Aurora Sessions", "audio file lives inside the Album folder")
        try check(localURL.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "Hollow Coast", "the Artist folder sits directly under Downloads")
        try check(
            store.records.allSatisfy { $0.audioFile.hasPrefix("Hollow Coast/Aurora Sessions/") },
            "every record (including legacy ones) points into Downloads/<Artist>/<Album>/"
        )
        try check(
            !FileManager.default.fileExists(atPath: store.rootURL.appendingPathComponent("audio").path),
            "the old audio/ folder is gone after migration"
        )
        try check(
            FileManager.default.fileExists(atPath: store.rootURL.appendingPathComponent(".Meteora/artwork").path),
            "cached artwork was moved into .Meteora/artwork"
        )

        let player = AVPlayer(url: localURL)
        player.isMuted = true
        player.play()
        try? await Task.sleep(nanoseconds: 1_800_000_000)
        let time = player.currentTime().seconds
        let status = player.currentItem?.status ?? .unknown
        player.pause()
        print("  AVPlayer local playback: time=\(String(format: "%.2f", time))s status=\(status.rawValue) duration=\(player.currentItem?.duration.seconds ?? 0)s")
        try check(status != .failed && time.isFinite && time > 0.4, "AVPlayer advanced through the downloaded file with no network")

        let synced = tracks.compactMap { store.lyricsDocument(for: $0.id) }.filter { $0.isSynced }
        try check(!synced.isEmpty, "offline lyrics available for \(synced.count) tracks")

        // Remove one track — its audio goes, shared artwork stays while used.
        let removed = tracks[0]
        let removedFile = localURL
        store.remove(removed.id)
        try check(store.records.count == tracks.count - 1, "removing a track drops it from the index")
        try check(!FileManager.default.fileExists(atPath: removedFile.path), "removing a track deletes its audio file")
        try check(store.state(for: removed.id) == .notDownloaded, "removed track reports .notDownloaded")
        try check(store.localArtworkURL(forArtworkID: album.id) != nil, "shared album artwork is kept while other tracks still use it")

        // Pull it again to prove a removed track can be re-downloaded.
        store.download(removed, client: client)
        let restored = await waitUntil { store.state(for: removed.id) == .downloaded }
        try check(restored, "removed track downloads again (records=\(store.records.count))")
        try check(store.records.count == tracks.count, "index is back to \(tracks.count) records")

        // Cancelling a queue must never touch already-finished downloads.
        let beforeCancel = store.records.count
        store.cancelAllPending()
        try check(store.records.count == beforeCancel && store.records.count == tracks.count, "cancelAllPending with idle queue leaves finished downloads alone")

        if let secondAlbum = try await client.albums(userID: session.userID).first(where: { $0.id != album.id }) {
            let secondTracks = try await client.tracks(inAlbum: secondAlbum.id, userID: session.userID)
            store.download(secondTracks, client: client)
            store.cancelAllPending()
            try? await Task.sleep(nanoseconds: 400_000_000)
            try check(store.records.count == beforeCancel, "cancelAllPending during a new batch keeps the \(beforeCancel) finished downloads")
            try check(store.pending.isEmpty, "cancelAllPending leaves nothing queued or active")
            try check(store.records.allSatisfy { FileManager.default.fileExists(atPath: store.localAudioURL(for: $0.item)?.path ?? "") }, "finished audio files survive a cancelled batch")
            print("  cancelled new batch of \(secondTracks.count) tracks; still \(store.records.count) completed records")
        }

        // Remove everything.
        store.removeAll()
        try check(store.records.isEmpty, "removeAll empties the index")
        try check(store.totalBytes == 0, "removeAll zeroes storage usage")
        try check(!FileManager.default.fileExists(atPath: store.rootURL.appendingPathComponent("Hollow Coast").path), "removeAll deletes the Artist/Album folders")
        try check(!FileManager.default.fileExists(atPath: store.rootURL.appendingPathComponent(".Meteora").path), "removeAll deletes hidden metadata (.Meteora index + artwork)")
        try check(!FileManager.default.fileExists(atPath: store.rootURL.path), "removeAll clears the whole Downloads folder")
        try check(store.state(for: tracks[0].id) == .notDownloaded, "tracks report .notDownloaded after removeAll")

        print("VERIFY PASS")
    }

    static func describe(_ state: DownloadState) -> String {
        switch state {
        case .notDownloaded: return "notDownloaded"
        case .queued: return "queued"
        case .downloading(let fraction):
            if let fraction { return String(format: "downloading %.0f%%", fraction * 100) }
            return "downloading"
        case .downloaded: return "downloaded"
        case .failed(let message): return "failed(\(message))"
        }
    }
}

enum CheckError: Error, CustomStringConvertible {
    case message(String)
    var description: String {
        switch self {
        case .message(let text): return text
        }
    }
}
