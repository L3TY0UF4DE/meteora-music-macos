// Checks for Jellyfin's lyrics payload → timed line conversion.
// Compile with the model, client and LyricsService sources; see README.
import Foundation

var failures = 0

func check(_ label: String, _ condition: Bool, _ detail: String = "") {
    if condition {
        print("  ok   \(label)")
    } else {
        failures += 1
        print("  FAIL \(label)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

func decodeLyrics(_ json: String) -> JellyfinLyricsResponse? {
    try? JSONDecoder.jellyfin.decode(JellyfinLyricsResponse.self, from: Data(json.utf8))
}

print("jellyfin lyrics")

// Timed lines can arrive out of order, and empty spacer lines are dropped.
let synced = decodeLyrics("""
{
  "Metadata": {"IsSynced": true, "Title": "Tidal Glass"},
  "Lyrics": [
    {"Text": "Second line", "Start": 50000000},
    {"Text": "  ", "Start": 10000000},
    {"Text": "First line", "Start": 15000000}
  ]
}
""")

if let synced, let document = LyricsService.makeDocument(from: synced) {
    check("is synced", document.isSynced)
    check("empty spacer removed", document.lines.count == 2, "\(document.lines.map(\.text))")
    check("lines sorted by time", document.lines.first?.text == "First line", "\(document.lines.map(\.text))")
    check("start ticks converted to seconds", abs((document.lines.first?.time ?? 0) - 1.5) < 0.001)
    check("later line time", abs((document.lines.last?.time ?? 0) - 5.0) < 0.001)
    check("attribution is Jellyfin", document.attribution == "Lyrics from Jellyfin")
} else {
    check("synced fixture converts", false)
}

// Plain lyric files come back from Jellyfin without Start values.
if let plain = decodeLyrics("""
{
  "Lyrics": [
    {"Text": "A slow tide turns"},
    {"Text": "Every reflection moves"}
  ]
}
"""), let document = LyricsService.makeDocument(from: plain) {
    check("plain stays unsynced", !document.isSynced)
    check("plain lines kept in order", document.lines.map(\.text) == ["A slow tide turns", "Every reflection moves"])
    check("plain lines have no timing", document.lines.allSatisfy { $0.time == 0 })
} else {
    check("plain fixture converts", false)
}

// A response with no usable lines is treated as not found.
if let empty = decodeLyrics(#"{"Lyrics": []}"#) {
    check("empty lyrics -> nothing", LyricsService.makeDocument(from: empty) == nil)
} else {
    check("empty fixture decodes", false)
}

print("\n\(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")")
exit(failures == 0 ? 0 : 1)
