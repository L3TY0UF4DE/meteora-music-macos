import Foundation

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: TimeInterval
    let text: String
}

struct LyricsDocument: Equatable {
    let lines: [LyricLine]
    let isSynced: Bool
    let attribution: String
}

enum LyricsResult {
    case found(LyricsDocument)
    case notFound
    case failed
}

/// Loads lyrics from Jellyfin's own `/Audio/{itemId}/Lyrics` endpoint. Only
/// the currently signed-in server is queried; there is no external lyrics
/// lookup and no fallback provider.
@MainActor
final class LyricsService {
    static let shared = LyricsService()

    private enum CacheEntry {
        case found(LyricsDocument)
        case notFound
    }

    private var cache: [String: CacheEntry] = [:]
    private var tasks: [String: Task<LyricsResult, Never>] = [:]

    private init() {}

    func result(for track: MediaItem, client: JellyfinClient) async -> LyricsResult {
        if let cached = cache[track.id] {
            switch cached {
            case .found(let document): return .found(document)
            case .notFound: return .notFound
            }
        }
        if let existing = tasks[track.id] {
            return await existing.value
        }

        let trackID = track.id
        let task = Task {
            await Self.fetch(trackID: trackID, client: client)
        }
        tasks[track.id] = task
        let result = await task.value
        tasks[track.id] = nil

        switch result {
        case .found(let document):
            cache[track.id] = .found(document)
        case .notFound:
            cache[track.id] = .notFound
        case .failed:
            break
        }
        return result
    }

    func clear() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        cache.removeAll()
    }

    nonisolated private static func fetch(
        trackID: String,
        client: JellyfinClient
    ) async -> LyricsResult {
        do {
            guard let response = try await client.lyrics(for: trackID),
                  let document = makeDocument(from: response) else {
                return .notFound
            }
            return .found(document)
        } catch {
            return .failed
        }
    }

    /// Jellyfin reports synced line starts in 100-nanosecond ticks. A response
    /// whose lines have no starts is plain, unsynced text.
    nonisolated static func makeDocument(
        from response: JellyfinLyricsResponse
    ) -> LyricsDocument? {
        let rawLines = response.lyrics ?? []
        let lines = rawLines.compactMap { line -> (text: String, start: Int64?)? in
            let text = (line.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return (text, line.start)
        }
        guard !lines.isEmpty else { return nil }

        let isSynced = lines.allSatisfy { $0.start != nil }
        if isSynced {
            let sorted = lines.enumerated().sorted { lhs, rhs in
                let left = lhs.element.start ?? 0
                let right = rhs.element.start ?? 0
                if left == right { return lhs.offset < rhs.offset }
                return left < right
            }
            let lyricLines = sorted.enumerated().map { index, entry in
                LyricLine(
                    id: index,
                    time: max(0, Double(entry.element.start ?? 0) / 10_000_000),
                    text: entry.element.text
                )
            }
            return LyricsDocument(
                lines: lyricLines,
                isSynced: true,
                attribution: "Lyrics from Jellyfin"
            )
        }

        let lyricLines = lines.enumerated().map { index, line in
            LyricLine(id: index, time: 0, text: line.text)
        }
        return LyricsDocument(
            lines: lyricLines,
            isSynced: false,
            attribution: "Lyrics from Jellyfin"
        )
    }
}
