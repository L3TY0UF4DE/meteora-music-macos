import SwiftUI

/// Brand design tokens shared by the iOS and macOS apps.
enum Theme {
    static let accent = Color(red: 0.64, green: 0.38, blue: 0.99)
    static let accentBright = Color(red: 0.79, green: 0.64, blue: 1.0)
    static let accentSoft = Color(red: 0.36, green: 0.24, blue: 0.62)
    static let cyan = Color(red: 0.35, green: 0.82, blue: 1.0)
    static let pink = Color(red: 1.0, green: 0.42, blue: 0.75)

    static let background = Color(red: 0.032, green: 0.027, blue: 0.052)
    static let surface = Color(red: 0.105, green: 0.085, blue: 0.16)
    static let surfaceStrong = Color(red: 0.13, green: 0.10, blue: 0.21)
    static let hairline = Color.white.opacity(0.08)

    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.62)
    static let textTertiary = Color.white.opacity(0.38)

    static let accentGradient = LinearGradient(
        colors: [
            Color(red: 0.76, green: 0.55, blue: 1.0),
            Color(red: 0.54, green: 0.32, blue: 0.95)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

enum SettingsKeys {
    static let showAudioDetails = "meteora.showAudioDetails"
    static let autoOpenNowPlaying = "meteora.autoOpenNowPlaying"
    static let automaticWhatsNew = "meteora.automaticWhatsNew"
    static let circlePlayButton = "meteora.circlePlayButton"

    static var shouldShowAutomaticWhatsNew: Bool {
        if let value = UserDefaults.standard.object(forKey: automaticWhatsNew) as? Bool {
            return value
        }
        return true
    }

    static var shouldAutoOpenNowPlaying: Bool {
        if let value = UserDefaults.standard.object(forKey: autoOpenNowPlaying) as? Bool {
            return value
        }
        #if os(macOS)
        // On the desktop the persistent player bar stays visible, so a
        // separate Now Playing window is opt-in rather than automatic.
        return false
        #else
        return true
        #endif
    }
}

enum Fmt {
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
