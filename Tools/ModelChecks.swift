// Checks for the decoding and formatting rules that the UI depends on.
// Swift only allows top-level code in a file called main.swift, so this is
// compiled through a copy:
//
//   mkdir -p build/checks && cp Tools/ModelChecks.swift build/checks/main.swift
//   xcrun -sdk macosx swiftc -disable-sandbox \
//       -module-cache-path build/ModuleCache \
//       Sources/Models/JellyfinModels.swift Sources/Models/AudioStats.swift \
//       build/checks/main.swift -o build/model-checks && ./build/model-checks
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

func decodeItem(_ json: String) -> MediaItem? {
    guard let data = json.data(using: .utf8) else { return nil }
    return try? JSONDecoder.jellyfin.decode(MediaItem.self, from: data)
}

print("decoding")

// PascalCase keys, MediaSources with a full audio stream.
let flacJSON = """
{
  "Id": "abc123", "Name": "Tidal Glass", "Type": "Audio",
  "Album": "Aurora Sessions", "AlbumId": "album-1", "AlbumArtist": "Hollow Coast",
  "IndexNumber": 2, "RunTimeTicks": 3000000000, "ProductionYear": 2023,
  "ImageTags": {"Primary": "tag-value"},
  "MediaSources": [{
    "Id": "src", "Container": "flac", "Bitrate": 2304000, "Size": 86400000,
    "RunTimeTicks": 3000000000,
    "MediaStreams": [{
      "Type": "Audio", "Index": 0, "Codec": "flac", "BitRate": 2304000,
      "SampleRate": 96000, "Channels": 2, "BitDepth": 24
    }]
  }]
}
"""

if let item = decodeItem(flacJSON) {
    let stats = item.stats
    check("id decodes", item.id == "abc123")
    check("duration from ticks", abs(item.duration - 300) < 0.01, "\(item.duration)")
    check("album id decodes", item.albumId == "album-1")
    check("image tag found", item.primaryImageTag == "tag-value", "\(item.imageTags ?? [:])")
    check("codec", stats.codecText == "FLAC", "\(stats.codecText ?? "nil")")
    check("bitrate", stats.bitrateText == "2,304 kbps", "\(stats.bitrateText ?? "nil")")
    check("sample rate", stats.sampleRateText == "96 kHz", "\(stats.sampleRateText ?? "nil")")
    check("bit depth", stats.bitDepthText == "24-bit", "\(stats.bitDepthText ?? "nil")")
    check("channels", stats.channelsText == "Stereo", "\(stats.channelsText ?? "nil")")
    check(
        "summary",
        stats.summary == "FLAC · 24-bit · 96 kHz · Stereo · 2,304 kbps",
        stats.summary
    )
} else {
    check("flac fixture decodes", false)
}

// No bitrate anywhere: derive it from file size and duration (50 MB / 300 s).
let derivedJSON = """
{
  "Id": "d1", "Name": "Derived", "RunTimeTicks": 3000000000,
  "MediaSources": [{
    "Id": "s", "Container": "flac", "Size": 50000000, "RunTimeTicks": 3000000000,
    "MediaStreams": [{"Type": "Audio", "Codec": "flac", "SampleRate": 48000, "Channels": 2}]
  }]
}
"""

if let item = decodeItem(derivedJSON) {
    check("derived bitrate", item.stats.bitrateText == "1,333 kbps", "\(item.stats.bitrateText ?? "nil")")
    check("48 kHz formatting", item.stats.sampleRateText == "48 kHz", "\(item.stats.sampleRateText ?? "nil")")
    check("no bit depth", item.stats.bitDepthText == nil)
} else {
    check("derived fixture decodes", false)
}

// Lossy stereo with little metadata.
let mp3JSON = """
{
  "Id": "m1", "Name": "Headlights", "RunTimeTicks": 2140000000,
  "MediaSources": [{
    "Container": "mp3",
    "MediaStreams": [{"Type": "Audio", "Codec": "mp3", "BitRate": 320000, "SampleRate": 44100, "Channels": 2}]
  }]
}
"""

if let item = decodeItem(mp3JSON) {
    check("mp3 bitrate", item.stats.bitrateText == "320 kbps", "\(item.stats.bitrateText ?? "nil")")
    check("44.1 kHz formatting", item.stats.sampleRateText == "44.1 kHz", "\(item.stats.sampleRateText ?? "nil")")
    check("mp3 summary", item.stats.summary == "MP3 · 44.1 kHz · Stereo · 320 kbps", item.stats.summary)
} else {
    check("mp3 fixture decodes", false)
}

// Nothing to report at all — the UI shows em dashes.
if let item = decodeItem("""
{"Id": "x", "Name": "Unknown"}
""") {
    check("empty stats flagged", item.stats.isEmpty)
    check("no bitrate", item.stats.bitrateText == nil)
    check("no sample rate", item.stats.sampleRateText == nil)
    check("empty summary", item.stats.summary.isEmpty)
} else {
    check("minimal fixture decodes", false)
}

// Some servers report a comma-separated container list.
if let item = decodeItem("""
{
  "Id": "mc", "Name": "Compressed", "RunTimeTicks": 1200000000,
  "MediaSources": [{
    "Container": "mov,mp4,m4a",
    "MediaStreams": [{"Type": "Audio", "Codec": "aac", "BitRate": 256000, "SampleRate": 44100, "Channels": 2}]
  }]
}
""") {
    check("multi container picks audio format", item.streamContainer == "m4a", item.streamContainer ?? "nil")
    check("multi container display", item.stats.containerText == "M4A", item.stats.containerText ?? "nil")
} else {
    check("multi container fixture decodes", false)
}

print("\nformatting")
for (hz, expected) in [(22050, "22.05 kHz"), (44100, "44.1 kHz"), (48000, "48 kHz"), (88200, "88.2 kHz"), (96000, "96 kHz"), (192000, "192 kHz")] {
    let text = AudioStats(sampleRate: hz).sampleRateText
    check("\(hz) Hz -> \(expected)", text == expected, "got \(text ?? "nil")")
}

check("mono", AudioStats(channels: 1).channelsText == "Mono")
check("stereo", AudioStats(channels: 2).channelsText == "Stereo")
check("5.1", AudioStats(channels: 6).channelsText == "6 channels")
check("low bitrate keeps a decimal", AudioStats(bitrate: 95000).bitrateText == "95 kbps", "\(AudioStats(bitrate: 95000).bitrateText ?? "nil")")
check("cd bitrate groups thousands", AudioStats(bitrate: 1411200).bitrateText == "1,411 kbps", "\(AudioStats(bitrate: 1411200).bitrateText ?? "nil")")
check("resolution shorthand", AudioStats(sampleRate: 96000, bitDepth: 24).resolutionText == "24-bit / 96 kHz", "\(AudioStats(sampleRate: 96000, bitDepth: 24).resolutionText ?? "nil")")
check("zero bitrate ignored", AudioStats(bitrate: 0).bitrateText == nil)
check("negative sample rate ignored", AudioStats(sampleRate: -1).sampleRateText == nil)

print("\nsessions and playback reports")

let oldSessionJSON = """
{
  "serverURL": "http://192.168.1.10:8096",
  "accessToken": "token",
  "userID": "user",
  "userName": "thomas",
  "serverName": "Home",
  "deviceID": "device"
}
"""
if let oldSession = try? JSONDecoder().decode(JellyfinSession.self, from: Data(oldSessionJSON.utf8)) {
    check("old saved session still decodes", oldSession.userName == "thomas")
    check("missing server version is nil", oldSession.serverVersion == nil)
} else {
    check("old saved session still decodes", false)
}

let startPayload = JellyfinPlaybackStartInfo(
    canSeek: true,
    itemId: "track-1",
    mediaSourceId: "source-1",
    playSessionId: "session-1",
    audioStreamIndex: 0,
    isPaused: false,
    isMuted: false,
    positionTicks: 12_345_678,
    playMethod: "DirectPlay",
    repeatMode: "RepeatNone",
    playbackOrder: "Default"
)
if let data = try? JSONEncoder.jellyfin.encode(startPayload),
   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
    check("playback report uses PascalCase ItemId", object["ItemId"] as? String == "track-1")
    check("playback report uses PascalCase PlaySessionId", object["PlaySessionId"] as? String == "session-1")
    check("playback report carries DirectPlay", object["PlayMethod"] as? String == "DirectPlay")
    check("playback report ticks", object["PositionTicks"] as? Int == 12_345_678)
    check("no camelCase keys leak", object["itemId"] == nil && object["playSessionId"] == nil)
} else {
    check("playback report encodes", false)
}

print("\n\(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")")
exit(failures == 0 ? 0 : 1)
