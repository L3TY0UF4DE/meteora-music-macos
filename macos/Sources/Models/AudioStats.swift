import Foundation

/// Technical facts about a track, pulled from Jellyfin's `MediaSources` /
/// `MediaStreams` metadata. This is the whole reason the app exists, so it gets
/// its own type with formatting rules.
struct AudioStats: Hashable {
    var codec: String?
    var bitrate: Int?
    var sampleRate: Int?
    var bitDepth: Int?
    var channels: Int?
    var container: String?

    var isEmpty: Bool {
        bitrate == nil && sampleRate == nil && codec == nil
    }

    /// 320 kbps, 1,411 kbps, 2,304 kbps
    var bitrateText: String? {
        guard let bitrate, bitrate > 0 else { return nil }
        let kbps = Double(bitrate) / 1000
        return "\(Self.decimal(kbps, fractionDigits: kbps < 100 ? 1 : 0)) kbps"
    }

    /// 44.1 kHz, 48 kHz, 96 kHz
    var sampleRateText: String? {
        guard let sampleRate, sampleRate > 0 else { return nil }
        let value = Double(sampleRate) / 1000
        return "\(Self.trim(Self.decimal(value, fractionDigits: 2))) kHz"
    }

    /// 24-bit
    var bitDepthText: String? {
        guard let bitDepth, bitDepth > 0 else { return nil }
        return "\(bitDepth)-bit"
    }

    var channelsText: String? {
        guard let channels, channels > 0 else { return nil }
        switch channels {
        case 1: return "Mono"
        case 2: return "Stereo"
        default: return "\(channels) channels"
        }
    }

    var codecText: String? {
        guard let codec, !codec.isEmpty else { return nil }
        return codec.uppercased()
    }

    var containerText: String? {
        Self.preferredContainer(from: container)?.uppercased()
    }

    /// Jellyfin sometimes reports a comma-separated container list such as
    /// "mov,mp4,m4a"; pick the token that names an audio format.
    static func preferredContainer(from raw: String?) -> String? {
        guard let raw else { return nil }

        let tokens = raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && $0 != "unknown" }
        guard !tokens.isEmpty else { return nil }

        let audioFormats: Set<String> = [
            "mp3", "flac", "m4a", "aac", "ogg", "oga", "opus", "wav",
            "alac", "wma", "aiff", "aif", "ape", "wv", "dsf", "webm"
        ]
        return tokens.first(where: { audioFormats.contains($0) }) ?? tokens[0]
    }

    /// "FLAC · 24-bit · 96 kHz · Stereo · 2.3 Mbps"
    var summary: String {
        [codecText, bitDepthText, sampleRateText, channelsText, bitrateText]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// "24-bit / 96 kHz" — the audiophile shorthand, used in compact spots.
    var resolutionText: String? {
        [bitDepthText, sampleRateText].compactMap { $0 }.joined(separator: " / ")
    }

    // MARK: Formatting helpers

    private static func decimal(_ value: Double, fractionDigits: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = fractionDigits
        formatter.minimumFractionDigits = 0
        formatter.usesGroupingSeparator = true
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.\(fractionDigits)f", value)
    }

    private static func trim(_ text: String) -> String {
        var result = text
        while result.contains(".") && (result.hasSuffix("0") || result.hasSuffix(".")) {
            result.removeLast()
        }
        return result
    }
}

extension MediaItem {
    var audioSource: MediaSource? { mediaSources?.first }

    var audioStream: MediaStream? {
        audioSource?.mediaStreams?.first(where: { $0.isAudio })
    }

    /// Bitrate, sample rate, bit depth and codec for this item.
    var stats: AudioStats {
        let source = audioSource
        let stream = audioStream

        var bitrate = stream?.bitRate ?? source?.bitrate
        if (bitrate ?? 0) <= 0, let size = source?.size, size > 0, duration > 0 {
            // Derive from file size when the server omits the bitrate.
            bitrate = Int(Double(size) * 8 / duration)
        }

        return AudioStats(
            codec: stream?.codec ?? container ?? source?.container,
            bitrate: bitrate,
            sampleRate: stream?.sampleRate,
            bitDepth: stream?.bitDepth,
            channels: stream?.channels,
            container: source?.container ?? container
        )
    }
}
