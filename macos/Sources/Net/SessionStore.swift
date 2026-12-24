import Combine
import Foundation

@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var session: JellyfinSession?

    private let credentialKey = "jellyfin.session"
    private static let deviceIDKey = "meteora.music.deviceID"

    let deviceID: String

    init() {
        if let stored = UserDefaults.standard.string(forKey: Self.deviceIDKey) {
            deviceID = stored
        } else {
            let generated = UUID().uuidString
            UserDefaults.standard.set(generated, forKey: Self.deviceIDKey)
            deviceID = generated
        }
        session = CredentialStore.load(JellyfinSession.self, key: credentialKey)
    }

    var isAuthenticated: Bool { session != nil }

    func signIn(_ newSession: JellyfinSession) {
        session = newSession
        CredentialStore.save(newSession, key: credentialKey)
    }

    func signOut() {
        session = nil
        CredentialStore.delete(key: credentialKey)
    }

    /// Refreshes public server details so existing saved sessions pick up the
    /// real server version (and any renamed server) without signing in again.
    func refreshServerInfo() async {
        guard let current = session, let client = client() else { return }
        guard let info = try? await client.serverInfo() else { return }

        var updated = current
        if let name = info.serverName, !name.isEmpty {
            updated.serverName = name
        }
        if let version = info.version, !version.isEmpty {
            updated.serverVersion = version
        }
        if updated != current {
            signIn(updated)
        }
    }

    func client() -> JellyfinClient? {
        guard let session else { return nil }
        return JellyfinClient(
            baseURL: session.serverURL,
            token: session.accessToken,
            deviceID: session.deviceID
        )
    }
}
