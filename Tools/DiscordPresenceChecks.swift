import Foundation

/// Offline checks for the Meteora Music Discord Rich Presence integration.
/// Compile with `DiscordPresenceActivity.swift` and `DiscordIPC.swift`:
///
///   xcrun --sdk macosx swiftc -O -parse-as-library -o build/discord-presence-checks \
///     Tools/DiscordPresenceChecks.swift macos/Sources/Mac/DiscordPresenceActivity.swift \
///     macos/Sources/Mac/DiscordIPC.swift
///   build/discord-presence-checks
///
/// Covers the activity payload builder (same layout as Meteora Presence) and a
/// real Discord IPC handshake / SET_ACTIVITY exchange against a mock unix
/// socket server on this machine.
@main
struct DiscordPresenceChecks {
    static var failures = 0

    static func main() {
        section("Activity payload — artist header (default)")
        testArtistHeader()
        section("Activity payload — other headers and options")
        testOtherOptions()
        section("Discord IPC handshake")
        testDiscordIPC()

        if failures == 0 {
            print("\nDISCORD PRESENCE CHECKS PASS")
        } else {
            print("\nDISCORD PRESENCE CHECKS FAILED: \(failures)")
            exit(1)
        }
    }

    static let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
    static let galway = DiscordPresenceTrack(
        title: "Galway Girl",
        artist: "Ed Sheeran",
        album: "÷ (Deluxe)",
        duration: 171,
        position: 30,
        isPlaying: true,
        artworkURL: "https://jf.example.com/Items/album1/Images/Primary?maxWidth=600&tag=t"
    )

    static func testArtistHeader() {
        let activity = DiscordPresenceActivity.activity(
            for: galway,
            headerStyle: .artist,
            showAlbum: true,
            showProgress: true,
            now: fixedNow
        )
        checkEqual("details is the song", activity["details"] as? String, "Galway Girl")
        checkEqual("state is the album", activity["state"] as? String, "÷ (Deluxe)")
        checkEqual("header override is the artist", activity["name"] as? String, "Ed Sheeran")
        checkEqual("activity type is Listening (2)", activity["type"] as? Int, 2)

        let timestamps = activity["timestamps"] as? [String: Any]
        let nowMs = Int(fixedNow.timeIntervalSince1970 * 1000)
        checkEqual("start = now - position", timestamps?["start"] as? Int, nowMs - 30_000)
        checkEqual("end = start + duration", timestamps?["end"] as? Int, nowMs - 30_000 + 171_000)

        let assets = activity["assets"] as? [String: Any]
        checkEqual("large image is the artwork URL", assets?["large_image"] as? String, galway.artworkURL)
        checkEqual("large text is the album", assets?["large_text"] as? String, "÷ (Deluxe)")

        // Preserve Presence's quirks: fields are clamped to 2...128 chars.
        var long = galway
        long.title = String(repeating: "x", count: 300)
        let longActivity = DiscordPresenceActivity.activity(for: long, headerStyle: .artist, showAlbum: true, showProgress: true, now: fixedNow)
        checkEqual("long title clamped to 128", (longActivity["details"] as? String)?.count, 128)

        var tiny = galway
        tiny.title = "A"
        let tinyActivity = DiscordPresenceActivity.activity(for: tiny, headerStyle: .artist, showAlbum: true, showProgress: true, now: fixedNow)
        check("short title padded to 2 characters", ((tinyActivity["details"] as? String)?.count ?? 0) >= 2)

        var paused = galway
        paused.isPlaying = false
        let pausedActivity = DiscordPresenceActivity.activity(for: paused, headerStyle: .artist, showAlbum: true, showProgress: true, now: fixedNow)
        check("paused track has no progress timestamps", pausedActivity["timestamps"] == nil)
        checkEqual("paused track still has details", pausedActivity["details"] as? String, "Galway Girl")
    }

    static func testOtherOptions() {
        let trackHeader = DiscordPresenceActivity.activity(for: galway, headerStyle: .track, showAlbum: true, showProgress: true, now: fixedNow)
        checkEqual("track header name", trackHeader["name"] as? String, "Galway Girl")
        checkEqual("track header details is artist", trackHeader["details"] as? String, "Ed Sheeran")
        checkEqual("track header state is album", trackHeader["state"] as? String, "÷ (Deluxe)")

        let appHeader = DiscordPresenceActivity.activity(for: galway, headerStyle: .app, showAlbum: true, showProgress: true, now: fixedNow)
        check("app header sends no name override", appHeader["name"] == nil)
        checkEqual("app header details is title", appHeader["details"] as? String, "Galway Girl")
        checkEqual("app header state combines artist and album", appHeader["state"] as? String, "Ed Sheeran • ÷ (Deluxe)")

        let noAlbum = DiscordPresenceActivity.activity(for: galway, headerStyle: .artist, showAlbum: false, showProgress: true, now: fixedNow)
        checkEqual("album disabled falls back to app name", noAlbum["state"] as? String, "Meteora Music")

        let noProgress = DiscordPresenceActivity.activity(for: galway, headerStyle: .artist, showAlbum: true, showProgress: false, now: fixedNow)
        check("progress disabled removes timestamps", noProgress["timestamps"] == nil)

        var titleTrack = galway
        titleTrack.album = "galway girl"
        let sameAlbum = DiscordPresenceActivity.activity(for: titleTrack, headerStyle: .artist, showAlbum: true, showProgress: true, now: fixedNow)
        checkEqual("album equal to title is not repeated", sameAlbum["state"] as? String, "Meteora Music")

        var noArt = galway
        noArt.artworkURL = nil
        let noArtActivity = DiscordPresenceActivity.activity(for: noArt, headerStyle: .artist, showAlbum: true, showProgress: true, now: fixedNow)
        check("no artwork means no assets block", noArtActivity["assets"] == nil)

        var noArtist = galway
        noArtist.artist = nil
        let noArtistActivity = DiscordPresenceActivity.activity(for: noArtist, headerStyle: .artist, showAlbum: true, showProgress: true, now: fixedNow)
        checkEqual("artist header with no artist shows song as details", noArtistActivity["details"] as? String, "Galway Girl")
        checkEqual("no artist: album becomes the state", noArtistActivity["state"] as? String, "÷ (Deluxe)")
    }

    // MARK: - Discord IPC

    static func testDiscordIPC() {
        // AF_UNIX paths are limited to ~104 bytes on macOS, so keep this short.
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("dc" + UUID().uuidString.prefix(5), isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("d0").path
        if path.utf8.count >= 104 {
            print("  (socket path too long: \(path.utf8.count) bytes — set TMPDIR to a shorter path)")
            check("socket path fits AF_UNIX limit", false)
            return
        }
        let server = MockDiscordServer(path: path)
        do {
            try server.start()
        } catch {
            check("mock server started", false)
            return
        }

        let client = DiscordIPC(clientID: "123456789012345678", socketPath: path)
        client.start()

        check("received handshake", wait(server.handshakeSignal, timeout: 3))
        checkEqual("handshake version", server.handshake?["v"] as? Int ?? 0, 1)
        checkEqual("handshake client id", server.handshake?["client_id"] as? String ?? "", "123456789012345678")

        server.sendReady()
        let payload = DiscordPresenceActivity.activity(for: galway, headerStyle: .artist, showAlbum: true, showProgress: true, now: fixedNow)
        client.setActivity(payload)

        check("received SET_ACTIVITY", wait(server.activitySignal, timeout: 3))
        let activity = server.activity
        checkEqual("activity details", activity?["details"] as? String ?? "", "Galway Girl")
        checkEqual("activity state", activity?["state"] as? String ?? "", "÷ (Deluxe)")
        checkEqual("activity type", activity?["type"] as? Int ?? -1, 2)
        let timestamps = activity?["timestamps"] as? [String: Any]
        checkEqual("activity start timestamp", timestamps?["start"] as? Int, Int(fixedNow.timeIntervalSince1970 * 1000) - 30_000)

        // A second activity replaces the first (next track).
        var next = galway
        next.title = "Perfect"
        next.position = 4
        client.setActivity(DiscordPresenceActivity.activity(for: next, headerStyle: .artist, showAlbum: true, showProgress: true, now: fixedNow))
        check("received second SET_ACTIVITY", wait(server.activitySignal, timeout: 3))
        checkEqual("second activity details", server.activity?["details"] as? String ?? "", "Perfect")

        // Passing nil clears the presence (stops sharing).
        client.setActivity(nil)
        check("received clear SET_ACTIVITY", wait(server.clearSignal, timeout: 3))
        check("clear payload has no activity object", server.cleared)
        checkEqual("clear activity null", server.lastActivityWasNull, true)

        client.shutdown()
        server.stop()
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Helpers

    static func section(_ title: String) {
        print("\n== \(title) ==")
    }

    static func check(_ label: String, _ condition: Bool) {
        if condition {
            print("  ok  \(label)")
        } else {
            print("  FAIL \(label)")
            failures += 1
        }
    }

    static func checkEqual<T: Equatable>(_ label: String, _ actual: T, _ expected: T) {
        if actual == expected {
            print("  ok  \(label)")
        } else {
            print("  FAIL \(label): got \(actual), expected \(expected)")
            failures += 1
        }
    }

    static func wait(_ semaphore: DispatchSemaphore, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if semaphore.wait(timeout: .now()) == .success { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return false
    }
}

// MARK: - Mock Discord server

private final class MockDiscordServer {
    let path: String
    let handshakeSignal = DispatchSemaphore(value: 0)
    let activitySignal = DispatchSemaphore(value: 0)
    let clearSignal = DispatchSemaphore(value: 0)

    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var connectionFD: Int32 = -1
    private var thread: Thread?
    private var stopped = false

    var handshake: [String: Any]?
    var activity: [String: Any]?
    var cleared = false
    var lastActivityWasNull = false

    init(path: String) { self.path = path }

    func start() throws {
        unlink(path)
        listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else { throw NSError(domain: "mock", code: 1) }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { throw NSError(domain: "mock", code: 2) }
        _ = withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { destination in
                strncpy(destination, path, capacity - 1)
            }
        }
        let bindResult = withUnsafePointer(to: &address) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                bind(listenFD, socketAddress, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0, listen(listenFD, 1) == 0 else {
            close(listenFD)
            throw NSError(domain: "mock", code: 3)
        }
        let thread = Thread { [weak self] in self?.serve() }
        thread.start()
        self.thread = thread
    }

    func stop() {
        lock.lock()
        stopped = true
        let connection = connectionFD
        let listener = listenFD
        connectionFD = -1
        listenFD = -1
        lock.unlock()
        if connection >= 0 { shutdown(connection, SHUT_RDWR); close(connection) }
        if listener >= 0 { shutdown(listener, SHUT_RDWR); close(listener) }
        unlink(path)
    }

    func sendReady() {
        send(["cmd": "DISPATCH", "evt": "READY", "data": ["v": 1]])
    }

    private func serve() {
        let connection = accept(listenFD, nil, nil)
        guard connection >= 0 else { return }
        lock.lock()
        connectionFD = connection
        lock.unlock()

        var buffer = Data()
        while !stopped {
            var chunk = [UInt8](repeating: 0, count: 64 * 1024)
            let count = read(connection, &chunk, chunk.count)
            if count <= 0 { break }
            buffer.append(contentsOf: chunk[0..<count])

            while buffer.count >= 8 {
                let header = [UInt8](buffer.prefix(8))
                let opcode = UInt32(header[0]) | UInt32(header[1]) << 8 | UInt32(header[2]) << 16 | UInt32(header[3]) << 24
                let length = Int(UInt32(header[4]) | UInt32(header[5]) << 8 | UInt32(header[6]) << 16 | UInt32(header[7]) << 24)
                guard buffer.count >= 8 + length else { break }
                let start = buffer.index(buffer.startIndex, offsetBy: 8)
                let end = buffer.index(start, offsetBy: length)
                let payload = Data(buffer[start..<end])
                buffer.removeSubrange(buffer.startIndex..<end)
                guard let object = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else { continue }
                handle(opcode: opcode, message: object)
            }
        }
        close(connection)
    }

    private func handle(opcode: UInt32, message: [String: Any]) {
        if opcode == 0 {
            handshake = message
            handshakeSignal.signal()
            sendReady()
            return
        }
        if opcode == 1, message["cmd"] as? String == "SET_ACTIVITY" {
            if let args = message["args"] as? [String: Any] {
                if let activity = args["activity"] as? [String: Any] {
                    self.activity = activity
                    activitySignal.signal()
                } else if args["activity"] is NSNull {
                    cleared = true
                    lastActivityWasNull = true
                    clearSignal.signal()
                }
            }
            let nonce = message["nonce"] as? String ?? ""
            send(["cmd": "SET_ACTIVITY", "evt": nil, "data": ["details": "ok"], "nonce": nonce])
        }
    }

    private func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        var frame = Data()
        let opcode: UInt32 = 1
        var opcodeLE = opcode.littleEndian
        var lengthLE = UInt32(data.count).littleEndian
        withUnsafeBytes(of: &opcodeLE) { frame.append(contentsOf: $0) }
        withUnsafeBytes(of: &lengthLE) { frame.append(contentsOf: $0) }
        frame.append(data)

        lock.lock()
        let connection = connectionFD
        lock.unlock()
        guard connection >= 0 else { return }
        frame.withUnsafeBytes { pointer in
            _ = write(connection, pointer.baseAddress, frame.count)
        }
    }
}
