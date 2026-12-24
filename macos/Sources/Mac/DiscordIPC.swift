import Foundation
import Darwin

/// Minimal Discord local RPC client.
///
/// Speaks the same protocol as the official SDK: a unix-domain socket at
/// `$TMPDIR/discord-ipc-N`, 8-byte little-endian frame headers and JSON
/// payloads. No third-party libraries, no sockets that leave the machine.
final class DiscordIPC {

    enum State: Equatable {
        case idle
        case connecting
        case connected
        case needsAppID
        case discordUnavailable
        case authFailed
    }

    private let queue = DispatchQueue(label: "app.meteora.presence.discord")
    private let clientID: String
    private let socketPathOverride: String?

    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var buffer = Data()
    private var state: State = .idle
    private var stateDetail: String = ""

    private var desiredActivity: [String: Any]?
    private var lastPayload: [String: Any]?
    private var lastSentAt = Date.distantPast
    private var pendingSend: DispatchWorkItem?
    private var reconnectTimer: DispatchSourceTimer?
    private var handshakeTimeout: DispatchWorkItem?
    private var handshakeSent = false
    private var handshakeFailures = 0

    /// Invoked on the main queue whenever the connection state changes.
    var onStateChange: ((State, String) -> Void)?

    init(clientID: String, socketPath: String? = nil) {
        self.clientID = clientID
        self.socketPathOverride = socketPath
    }

    var currentState: State { state }

    // MARK: - Lifecycle

    func start() {
        queue.async {
            guard self.reconnectTimer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: 4.0, leeway: .milliseconds(500))
            timer.setEventHandler { [weak self] in self?.openIfNeeded() }
            self.reconnectTimer = timer
            timer.resume()
        }
    }

    /// Best-effort "stop sharing" before the process exits.
    func shutdown() {
        queue.sync {
            self.reconnectTimer?.cancel()
            self.reconnectTimer = nil
            self.pendingSend?.cancel()
            self.pendingSend = nil
            if self.state == .connected {
                self.desiredActivity = nil
                self.writeSetActivity(nil)
            }
            self.closeSocket()
        }
    }

    // MARK: - Public API

    /// Passing nil removes the presence from the user's profile.
    func setActivity(_ activity: [String: Any]?) {
        queue.async {
            self.desiredActivity = activity
            self.scheduleSend()
        }
    }

    // MARK: - Connecting

    private func openIfNeeded() {
        guard fd < 0 else { return }
        guard !clientID.isEmpty else {
            setState(.needsAppID, "Add your Discord application ID in Preferences")
            return
        }

        var candidates = Self.candidateSocketPaths(override: socketPathOverride)
        candidates = candidates.filter { FileManager.default.fileExists(atPath: $0) }
        guard !candidates.isEmpty else {
            setState(.discordUnavailable, "Discord is not running")
            return
        }

        for path in candidates {
            if let connectedFD = Self.connectUnixSocket(path: path) {
                fd = connectedFD
                buffer.removeAll(keepingCapacity: true)
                setState(.connecting, "Connected to Discord, authenticating…")
                startReadSource()
                sendHandshake()
                armHandshakeTimeout()
                return
            }
        }
        setState(.discordUnavailable, "Discord is not accepting connections")
    }

    private func sendHandshake() {
        let payload: [String: Any] = ["v": 1, "client_id": clientID]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        handshakeSent = true
        writeFrame(opcode: 0, payload: data)
    }

    private func armHandshakeTimeout() {
        handshakeTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.state == .connecting {
                DiscordLog.warn("Discord handshake timed out")
                self.closeSocket()
            }
        }
        handshakeTimeout = work
        queue.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func startReadSource() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.drainSocket() }
        source.setCancelHandler { [fd = self.fd] in
            if fd >= 0 { close(fd) }
        }
        readSource = source
        source.resume()
    }

    private func closeSocket() {
        handshakeTimeout?.cancel()
        handshakeTimeout = nil
        readSource?.cancel()          // closes fd in the cancel handler
        readSource = nil
        fd = -1
        buffer.removeAll(keepingCapacity: true)
        lastPayload = nil

        if state == .connected {
            setState(.idle, "Disconnected from Discord")
        } else if handshakeSent {
            // Discord closes the socket without an explanation when it does
            // not accept the application id. Say so instead of hanging on
            // "authenticating…" forever.
            handshakeFailures += 1
            if handshakeFailures >= 1 {
                setState(.authFailed, "Discord closed the connection — check the Application ID")
            }
        }
        handshakeSent = false
        // A periodic timer keeps retrying; no explicit scheduling needed.
    }

    // MARK: - Frame handling

    private func drainSocket() {
        var chunk = [UInt8](repeating: 0, count: 32 * 1024)
        let n = read(fd, &chunk, chunk.count)
        if n <= 0 {
            if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) { return }
            DiscordLog.warn("Discord socket closed (read \(n), errno \(errno))")
            closeSocket()
            return
        }
        buffer.append(contentsOf: chunk[0..<n])

        while buffer.count >= 8 {
            let header = [UInt8](buffer.prefix(8))
            let opcode = UInt32(header[0]) | UInt32(header[1]) << 8 | UInt32(header[2]) << 16 | UInt32(header[3]) << 24
            let length = Int(UInt32(header[4]) | UInt32(header[5]) << 8 | UInt32(header[6]) << 16 | UInt32(header[7]) << 24)
            guard length >= 0, length <= 1 << 20 else {
                DiscordLog.warn("Discord sent an implausible frame length \(length); reconnecting")
                closeSocket()
                return
            }
            guard buffer.count >= 8 + length else { return }

            let start = buffer.index(buffer.startIndex, offsetBy: 8)
            let end = buffer.index(start, offsetBy: length)
            let payload = Data(buffer[start..<end])
            buffer.removeSubrange(buffer.startIndex..<end)
            handleFrame(opcode: opcode, payload: payload)
        }
    }

    private func handleFrame(opcode: UInt32, payload: Data) {
        if opcode == 3 { // PING
            writeFrame(opcode: 4, payload: payload)
            return
        }
        guard opcode == 1 else { return }

        guard let object = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else { return }
        let evt = object["evt"] as? String
        let cmd = object["cmd"] as? String

        if evt == "READY" {
            handshakeTimeout?.cancel()
            handshakeTimeout = nil
            handshakeSent = false
            handshakeFailures = 0
            setState(.connected, "Connected to Discord")
            scheduleSend(force: true)
            return
        }

        if evt == "ERROR" || cmd == "SET_ACTIVITY" && evt == "ERROR" {
            let data = object["data"] as? [String: Any]
            let code = data?["code"] as? Int ?? 0
            let message = data?["message"] as? String ?? "Discord rejected the request"
            if code == 4000 {
                setState(.authFailed, "Invalid Discord App ID")
            } else if code == 4002 || code == 4003 {
                DiscordLog.warn("Discord rate-limited presence updates: \(message)")
            } else {
                DiscordLog.warn("Discord error \(code): \(message)")
            }
            return
        }

        if cmd == "SET_ACTIVITY", evt == nil {
            if let data = object["data"] as? [String: Any],
               let activity = data["activity"] as? [String: Any] {
                DiscordLog.info("Discord acknowledged activity: \(activity["details"] ?? "")")
            }
        }
    }

    // MARK: - Sending

    private func scheduleSend(force: Bool = false) {
        guard state == .connected else { return }
        if !force, activityMatchesLastSent {
            return
        }

        let now = Date()
        let minimum = lastSentAt.addingTimeInterval(2.0) // Discord allows 5 updates / 20s
        let delay = minimum.timeIntervalSince(now)
        if delay > 0, !force {
            guard pendingSend == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.pendingSend = nil
                self?.sendLatest()
            }
            pendingSend = work
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            sendLatest()
        }
    }

    private var activityMatchesLastSent: Bool {
        guard let desired = desiredActivity, let last = lastPayload else {
            return desiredActivity == nil && lastPayload == nil
        }
        return NSDictionary(dictionary: desired).isEqual(to: last)
    }

    private func sendLatest() {
        guard state == .connected else { return }
        guard !activityMatchesLastSent else { return }
        writeSetActivity(desiredActivity)
    }

    private func writeSetActivity(_ activity: [String: Any]?) {
        var args: [String: Any] = ["pid": Int(ProcessInfo.processInfo.processIdentifier)]
        if let activity {
            args["activity"] = activity
        } else {
            args["activity"] = NSNull()
        }
        let message: [String: Any] = [
            "cmd": "SET_ACTIVITY",
            "args": args,
            "nonce": UUID().uuidString
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        writeFrame(opcode: 1, payload: data)
        lastPayload = activity
        lastSentAt = Date()
    }

    private func writeFrame(opcode: UInt32, payload: Data) {
        guard fd >= 0 else { return }
        var frame = Data(capacity: payload.count + 8)
        var op = opcode.littleEndian
        var length = UInt32(payload.count).littleEndian
        withUnsafeBytes(of: &op) { frame.append(contentsOf: $0) }
        withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        frame.append(payload)

        var offset = 0
        let deadline = Date().addingTimeInterval(1.0)
        while offset < frame.count {
            let written = frame.withUnsafeBytes { ptr -> Int in
                write(fd, ptr.baseAddress!.advanced(by: offset), frame.count - offset)
            }
            if written > 0 {
                offset += written
                continue
            }
            if written < 0, errno == EINTR { continue }
            if written < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                if Date() > deadline {
                    DiscordLog.warn("Discord socket write timed out")
                    closeSocket()
                    return
                }
                usleep(2000)
                continue
            }
            DiscordLog.warn("Discord socket write failed (errno \(errno))")
            closeSocket()
            return
        }
    }

    private func setState(_ newState: State, _ detail: String) {
        guard state != newState || stateDetail != detail else { return }
        let wasConnected = state == .connected
        state = newState
        stateDetail = detail
        if wasConnected && newState != .connected {
            lastPayload = nil
        }
        DispatchQueue.main.async { self.onStateChange?(newState, detail) }
    }

    // MARK: - Socket helpers

    static func candidateSocketPaths(override: String?) -> [String] {
        if let override, !override.isEmpty { return [override] }

        var paths: [String] = []
        let env = ProcessInfo.processInfo.environment
        let tmp = env["TMPDIR"] ?? NSTemporaryDirectory()
        var dirs = [tmp.hasSuffix("/") ? tmp : tmp + "/", "/tmp/"]
        if let home = env["HOME"] {
            for variant in ["discord", "discordptb", "discordcanary"] {
                dirs.append("\(home)/Library/Application Support/\(variant)/")
            }
        }
        for dir in dirs {
            for i in 0..<10 {
                paths.append("\(dir)discord-ipc-\(i)")
            }
        }
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }

    private static func connectUnixSocket(path: String) -> Int32? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let maxPath = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < maxPath else {
            close(descriptor)
            return nil
        }
        _ = withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: maxPath) { destination in
                strncpy(destination, path, maxPath - 1)
            }
        }

        let result = withUnsafePointer(to: &address) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                connect(descriptor, socketAddress, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(descriptor)
            return nil
        }

        let flags = fcntl(descriptor, F_GETFL, 0)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
        // Writes are handled manually so SIGPIPE cannot kill the app.
        var noSigPipe: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        return descriptor
    }
}


/// Logging for the Discord bridge. Warnings go to the system log so a failed
/// handshake can be diagnosed; successful frame traffic stays quiet.
enum DiscordLog {
    static func info(_ message: String) {}

    static func warn(_ message: String) {
        NSLog("Meteora Music Discord: %@", message)
    }
}
