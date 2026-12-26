import AppKit
import CryptoKit
import Foundation
import SwiftUI

struct MacUpdateInfo: Equatable {
    let tag: String
    let version: String
    let name: String
    let notes: String
    let releaseURL: URL?
    let assetName: String
    let assetURL: URL
    let expectedSHA256: String?
}

struct MacWhatsNewInfo: Identifiable, Equatable {
    let id = UUID()
    let version: String
    let name: String
    let notes: String
    let releaseURL: URL?
}

struct MacUpdatePrompt: Identifiable {
    enum Kind {
        case available(MacUpdateInfo)
        case message(title: String, body: String)
    }

    let id = UUID()
    let kind: Kind
}

struct MacUpdateActivity {
    let message: String
    let detail: String
}

/// Checks the public GitHub release feed and, with the user's confirmation,
/// downloads the DMG, verifies it, swaps the installed app and relaunches.
@MainActor
final class MacUpdateController: ObservableObject {
    @Published var prompt: MacUpdatePrompt?
    @Published private(set) var activity: MacUpdateActivity?
    @Published private(set) var isChecking = false
    @Published var whatsNew: MacWhatsNewInfo?

    private static let latestReleaseURL = URL(
        string: "https://api.github.com/repos/L3TY0UF4DE/meteora-music-macos/releases/latest"
    )!
    private static let skippedUpdateKey = "meteora.skippedUpdateTag"
    private static let lastAutomaticCheckKey = "meteora.lastAutomaticUpdateCheck"
    private static let lastSeenWhatsNewKey = "meteora.lastSeenWhatsNewVersion"
    private static let automaticCheckInterval: TimeInterval = 24 * 60 * 60
    private var whatsNewFetchInFlight = false

    private var feedURL: URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["METEORA_UPDATE_FEED_URL"],
           let url = URL(string: override) {
            return url
        }
        #endif
        return Self.latestReleaseURL
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var isBusy: Bool {
        isChecking || activity != nil
    }

    /// Runs after the splash. At most one automatic check is made per day.
    func checkForUpdatesAutomatically() {
        guard activity == nil, !isChecking else { return }
        let defaults = UserDefaults.standard
        let now = Date().timeIntervalSince1970
        let lastCheck = defaults.double(forKey: Self.lastAutomaticCheckKey)
        guard now - lastCheck >= Self.automaticCheckInterval else { return }
        defaults.set(now, forKey: Self.lastAutomaticCheckKey)
        checkForUpdates(manual: false)
    }

    /// User-initiated check from the app menu.
    func checkForUpdates(manual: Bool) {
        guard !isChecking, activity == nil, prompt == nil else { return }
        isChecking = true

        Task { [weak self] in
            guard let self else { return }
            do {
                let info = try await self.fetchLatestUpdate()
                self.isChecking = false

                guard let current = MacSemanticVersion(self.currentVersion),
                      let latest = MacSemanticVersion(info.version) else {
                    if manual { self.showMessage("Couldn't Check for Updates", "The app version isn't in a format I can compare.") }
                    return
                }

                if latest > current {
                    if !manual,
                       UserDefaults.standard.string(forKey: Self.skippedUpdateKey) == info.tag {
                        return
                    }
                    self.prompt = MacUpdatePrompt(kind: .available(info))
                } else if manual {
                    self.showMessage(
                        "You're Up to Date",
                        "Meteora Music \(self.currentVersion) is the latest version."
                    )
                }
            } catch {
                self.isChecking = false
                if manual {
                    self.showMessage("Couldn't Check for Updates", error.localizedDescription)
                }
            }
        }
    }

    func deferUpdate(_ info: MacUpdateInfo) {
        UserDefaults.standard.set(info.tag, forKey: Self.skippedUpdateKey)
        prompt = nil
    }

    func dismissPrompt() {
        prompt = nil
    }

    /// Called after the splash has had time to settle. Fetches the current
    /// version's GitHub release notes once, and presents them after an update.
    func presentWhatsNewIfNeededAfterLaunch() {
        guard whatsNew == nil, !whatsNewFetchInFlight else { return }
        guard SettingsKeys.shouldShowAutomaticWhatsNew else { return }
        guard UserDefaults.standard.string(forKey: Self.lastSeenWhatsNewKey) != currentVersion else { return }
        whatsNewFetchInFlight = true

        Task { [weak self] in
            guard let self else { return }
            defer { self.whatsNewFetchInFlight = false }
            do {
                let info = try await self.fetchLatestUpdate()
                guard let latest = MacSemanticVersion(info.version),
                      let current = MacSemanticVersion(self.currentVersion),
                      !(latest < current), !(current < latest) else { return }

                UserDefaults.standard.set(self.currentVersion, forKey: Self.lastSeenWhatsNewKey)
                guard !info.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                self.whatsNew = MacWhatsNewInfo(
                    version: info.version,
                    name: info.name,
                    notes: info.notes,
                    releaseURL: info.releaseURL
                )
            } catch {
                // Offline or rate-limited: leave the marker unset and try again
                // on the next launch.
            }
        }
    }

    /// Manual menu action: show the latest published release notes.
    func showWhatsNew() {
        guard whatsNew == nil, !whatsNewFetchInFlight else { return }
        whatsNewFetchInFlight = true

        Task { [weak self] in
            guard let self else { return }
            defer { self.whatsNewFetchInFlight = false }
            do {
                let info = try await self.fetchLatestUpdate()
                guard !info.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    self.showMessage("What's New", "The latest release doesn't have release notes.")
                    return
                }
                self.whatsNew = MacWhatsNewInfo(
                    version: info.version,
                    name: info.name,
                    notes: info.notes,
                    releaseURL: info.releaseURL
                )
            } catch {
                self.showMessage("Couldn't Load What's New", error.localizedDescription)
            }
        }
    }

    func dismissWhatsNew() {
        whatsNew = nil
    }

    /// "Don't show again": stop the automatic card for this and future
    /// versions. The app menu can still open release notes manually.
    func disableAutomaticWhatsNew() {
        UserDefaults.standard.set(false, forKey: SettingsKeys.automaticWhatsNew)
        UserDefaults.standard.set(currentVersion, forKey: Self.lastSeenWhatsNewKey)
        whatsNew = nil
    }

    func install(_ info: MacUpdateInfo) {
        guard activity == nil else { return }
        prompt = nil
        activity = MacUpdateActivity(
            message: "Downloading Meteora Music \(info.version)…",
            detail: "The update will install automatically."
        )

        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.downloadAndInstall(info)
            } catch {
                self.activity = nil
                self.showMessage("Couldn't Install the Update", error.localizedDescription)
            }
        }
    }

    // MARK: GitHub

    private func fetchLatestUpdate() async throws -> MacUpdateInfo {
        var request = URLRequest(url: feedURL)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MeteoraMusicMac/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw updateError("GitHub didn't return a valid response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw updateError("GitHub returned status \(http.statusCode).")
        }

        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        guard let parsed = MacSemanticVersion(release.tagName) else {
            throw updateError("The latest release tag isn't a version number.")
        }
        guard let asset = release.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }),
              let assetURL = URL(string: asset.browserDownloadURL) else {
            throw updateError("The latest release doesn't include a macOS DMG.")
        }

        var checksum: String?
        if let digest = asset.digest?.lowercased(), digest.hasPrefix("sha256:") {
            checksum = String(digest.dropFirst("sha256:".count))
        }

        return MacUpdateInfo(
            tag: release.tagName,
            version: parsed.displayString,
            name: release.name ?? "Meteora Music \(parsed.displayString)",
            notes: release.body ?? "",
            releaseURL: release.htmlURL.flatMap(URL.init(string:)),
            assetName: asset.name,
            assetURL: assetURL,
            expectedSHA256: checksum
        )
    }

    // MARK: Download and install

    private func downloadAndInstall(_ info: MacUpdateInfo) async throws {
        var request = URLRequest(url: info.assetURL)
        request.timeoutInterval = 120
        request.setValue("MeteoraMusicMac/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw updateError("The update download didn't complete.")
        }

        if let expected = info.expectedSHA256 {
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
                throw updateError("The update download failed its SHA-256 checksum.")
            }
        }

        activity = MacUpdateActivity(
            message: "Preparing update…",
            detail: "Verifying the download and unpacking the DMG."
        )

        let stagedAppURL = try MacUpdateInstaller.stage(appData: data, expectedVersion: info.version)

        activity = MacUpdateActivity(
            message: "Installing update…",
            detail: "Meteora Music will reopen in a moment."
        )

        try MacUpdateInstaller.installAndRelaunch(stagedAppURL: stagedAppURL)

        // Give the activity banner a beat to appear before the app exits.
        try? await Task.sleep(nanoseconds: 450_000_000)
        NSApp.terminate(nil)
    }

    private func showMessage(_ title: String, _ body: String) {
        prompt = MacUpdatePrompt(kind: .message(title: title, body: body))
    }

    private func updateError(_ message: String) -> NSError {
        NSError(
            domain: "MeteoraMusicUpdates",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

// MARK: - GitHub response

private struct GitHubRelease: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String?
    let assets: [GitHubAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case assets
    }
}

private struct GitHubAsset: Decodable {
    let name: String
    let browserDownloadURL: String
    let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case digest
    }
}

// MARK: - Version comparison

private struct MacSemanticVersion: Comparable {
    let components: [Int]

    init?(_ raw: String) {
        let numeric = raw
            .drop(while: { !$0.isNumber })
            .prefix(while: { $0.isNumber || $0 == "." })
        let parts = numeric.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return nil }
        components = parts
    }

    var displayString: String {
        components.map(String.init).joined(separator: ".")
    }

    static func < (lhs: MacSemanticVersion, rhs: MacSemanticVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }
}

// MARK: - DMG staging and app swap

private enum MacUpdateInstaller {
    static func stage(appData: Data, expectedVersion: String) throws -> URL {
        let fm = FileManager.default
        let base = try fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("Meteora Music Updates", isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)

        let dmgURL = base.appendingPathComponent("Meteora Music \(expectedVersion).dmg")
        try? fm.removeItem(at: dmgURL)
        try appData.write(to: dmgURL, options: .atomic)

        let mountPoint = base.appendingPathComponent("Mount-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        var mounted = false

        defer {
            if mounted {
                _ = try? run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet"])
            }
            try? fm.removeItem(at: mountPoint)
        }

        let attach = try run(
            "/usr/bin/hdiutil",
            ["attach", "-readonly", "-nobrowse", "-mountpoint", mountPoint.path, dmgURL.path]
        )
        guard attach.status == 0 else {
            throw installError("Couldn't mount the update DMG.\n\(attach.output.suffix(300))")
        }
        mounted = true

        let contents = try fm.contentsOfDirectory(
            at: mountPoint,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        guard let mountedApp = contents.first(where: { $0.pathExtension == "app" }),
              let candidate = Bundle(url: mountedApp),
              candidate.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw installError("The update DMG doesn't contain a valid Meteora Music app.")
        }

        guard let candidateVersion = candidate.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let parsedCandidate = MacSemanticVersion(candidateVersion),
              let parsedExpected = MacSemanticVersion(expectedVersion),
              parsedCandidate >= parsedExpected else {
            throw installError("The update DMG has an unexpected app version.")
        }

        // Codesign only says the bundle is internally valid and untouched. The
        // release came over HTTPS from the Meteora repo and is checksum-matched.
        let verification = try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", mountedApp.path])
        guard verification.status == 0 else {
            throw installError("The update's code signature couldn't be verified.")
        }

        let stagingFolder = base.appendingPathComponent("Stage-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingFolder, withIntermediateDirectories: true)
        let stagedApp = stagingFolder.appendingPathComponent("Meteora Music.app")
        try fm.copyItem(at: mountedApp, to: stagedApp)
        _ = try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", stagedApp.path])
        return stagedApp
    }

    static func installAndRelaunch(stagedAppURL: URL) throws {
        let fm = FileManager.default
        let destination = Bundle.main.bundleURL
        let parent = destination.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parent.path) else {
            throw installError("Meteora Music can't write to \(parent.path). Move it to Applications and try again.")
        }

        let script = """
        pid="$1"
        destination="$2"
        replacement="$3"
        i=0
        while /bin/kill -0 "$pid" 2>/dev/null; do
          /bin/sleep 0.2
          i=$((i + 1))
          if [ "$i" -gt 300 ]; then exit 1; fi
        done
        backup="${destination}.updating-$$"
        if [ -e "$destination" ]; then
          /bin/mv "$destination" "$backup" || exit 1
        fi
        if /usr/bin/ditto "$replacement" "$destination"; then
          /usr/bin/xattr -dr com.apple.quarantine "$destination" >/dev/null 2>&1
          /bin/rm -rf "$backup"
          /usr/bin/open "$destination"
        else
          /bin/rm -rf "$destination"
          if [ -e "$backup" ]; then /bin/mv "$backup" "$destination"; fi
          /usr/bin/open "$destination"
          exit 1
        fi
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", script, "meteora-updater",
            String(ProcessInfo.processInfo.processIdentifier),
            destination.path,
            stagedAppURL.path,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    private static func run(_ executable: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(
            data: pipe.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        return (process.terminationStatus, output)
    }

    private static func installError(_ message: String) -> NSError {
        NSError(
            domain: "MeteoraMusicUpdates",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

// MARK: - Update activity banner

struct MacUpdateActivityView: View {
    @EnvironmentObject private var updater: MacUpdateController

    var body: some View {
        if let activity = updater.activity {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                    .tint(Theme.accentBright)

                VStack(alignment: .leading, spacing: 2) {
                    Text(activity.message)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(activity.detail)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(activity.message) \(activity.detail)")
        }
    }
}
