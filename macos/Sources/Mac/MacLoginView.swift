import SwiftUI

/// A desktop sign-in page: brand story on the left, a focused connection form
/// on the right. Same authentication and Keychain flow as the iPhone app.
struct MacLoginView: View {
    @EnvironmentObject private var sessionStore: SessionStore

    @State private var serverAddress = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?
    @FocusState private var focused: Field?

    private enum Field: Hashable {
        case server, username, password
    }

    private var canConnect: Bool {
        !isConnecting
            && !serverAddress.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        ZStack {
            MacBackground()

            GeometryReader { proxy in
                ScrollView {
                    HStack(alignment: .center, spacing: 56) {
                        brandColumn
                            .frame(maxWidth: .infinity, alignment: .leading)
                        formCard
                            .frame(width: 388)
                    }
                    .padding(.horizontal, 62)
                    .padding(.vertical, 30)
                    .frame(maxWidth: 1240, minHeight: max(620, proxy.size.height), alignment: .center)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.automatic)
            }
        }
    }

    // MARK: - Brand side

    private var brandColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .bold))
                Text("METEORA MUSIC FOR MAC")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.7)
            }
            .foregroundStyle(Theme.accentBright)

            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Theme.accent.opacity(0.33),
                                Theme.accent.opacity(0.08),
                                .clear
                            ],
                            center: .center,
                            startRadius: 8,
                            endRadius: 170
                        )
                    )
                    .frame(width: 300, height: 300)

                Image("MeteoraMusicLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 164, height: 206)
                    .accessibilityLabel("Meteora Music")
            }
            .frame(height: 214, alignment: .center)

            Text("Your library.\nOn your desktop.")
                .font(.system(size: 40, weight: .bold))
                .tracking(-1.1)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)

            Text("A focused listening room for your self-hosted Jellyfin music. Original-quality streaming, live synced lyrics, and a library that feels at home on your Mac.")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(3.5)
                .frame(maxWidth: 490, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                featureRow(
                    symbol: "lock.shield.fill",
                    title: "Direct and private",
                    detail: "Streams go straight from your Jellyfin server to this Mac."
                )
                featureRow(
                    symbol: "waveform.path.ecg",
                    title: "Built for the desktop",
                    detail: "Sidebar library, persistent player, keyboard commands, and a full-window player."
                )
                featureRow(
                    symbol: "quote.bubble.fill",
                    title: "Lyrics and fidelity",
                    detail: "Synced lyrics and real codec, bitrate and sample-rate details."
                )
            }
            .padding(.top, 4)
        }
    }

    private func featureRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .center, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.accent.opacity(0.22))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.7)
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.accentBright)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Form side

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Connect to Jellyfin")
                .font(.system(size: 23, weight: .bold))
                .foregroundStyle(.white)

            Text("Enter your server and account to open your library.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 5)
                .padding(.bottom, 20)

            VStack(spacing: 13) {
                fieldRow(label: "Server address", symbol: "server.rack", field: .server) {
                    TextField("http://192.168.1.10:8096", text: $serverAddress)
                        .focused($focused, equals: .server)
                        .onSubmit { focused = .username }
                        .accessibilityLabel("Server address")
                }

                fieldRow(label: "Username", symbol: "person.fill", field: .username) {
                    TextField("Jellyfin username", text: $username)
                        .focused($focused, equals: .username)
                        .onSubmit { focused = .password }
                        .accessibilityLabel("Username")
                }

                fieldRow(label: "Password", symbol: "lock.fill", field: .password) {
                    SecureField("Password", text: $password)
                        .focused($focused, equals: .password)
                        .onSubmit {
                            guard canConnect else { return }
                            Task { await connect() }
                        }
                        .accessibilityLabel("Password")
                }
            }

            if let errorMessage {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(errorMessage)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(11)
                .background(
                    Color.orange.opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.8)
                }
                .padding(.top, 14)
            }

            Button {
                Task { await connect() }
            } label: {
                HStack(spacing: 8) {
                    if isConnecting {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                    Text(isConnecting ? "Connecting…" : "Connect")
                    if !isConnecting {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 12, weight: .bold))
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(MacAccentButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(!canConnect)
            .opacity(canConnect ? 1 : 0.45)
            .padding(.top, 20)

            VStack(alignment: .leading, spacing: 6) {
                Label("Credentials stay in your Mac's Keychain.", systemImage: "key.fill")
                Label("Playback streams directly from your server.", systemImage: "waveform")
                Label("Works with Jellyfin 10.10 and later.", systemImage: "server.rack")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.textTertiary)
            .padding(.top, 18)
        }
        .padding(28)
        .background(
            Color.white.opacity(0.060),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 0.9)
        }
        .shadow(color: .black.opacity(0.34), radius: 32, y: 16)
    }

    private func fieldRow<Content: View>(
        label: String,
        symbol: String,
        field: Field,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let isFocused = focused == field
        return VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.9)
                .foregroundStyle(isFocused ? Theme.accentBright : Theme.textTertiary)

            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isFocused ? Color.white : Theme.accentBright)
                    .frame(width: 18)

                content()
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.white)
                    .tint(Theme.accentBright)
            }
            .padding(.horizontal, 11)
            .frame(height: 37)
            .background(
                Color.white.opacity(isFocused ? 0.090 : 0.045),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isFocused ? Theme.accentBright.opacity(0.70) : Color.white.opacity(0.085),
                        lineWidth: isFocused ? 1.1 : 0.8
                    )
            }
            .animation(.easeOut(duration: 0.12), value: isFocused)
        }
    }

    // MARK: - Authentication

    private func connect() async {
        guard canConnect else { return }

        errorMessage = nil
        focused = nil

        var address = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return }
        if !address.lowercased().hasPrefix("http://") && !address.lowercased().hasPrefix("https://") {
            address = "http://" + address
        }
        while address.hasSuffix("/") { address.removeLast() }

        guard let url = URL(string: address), url.host != nil else {
            errorMessage = JellyfinError.invalidServerURL.localizedDescription
            return
        }

        isConnecting = true
        defer { isConnecting = false }

        do {
            let session = try await JellyfinClient.authenticate(
                serverURL: url,
                username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password,
                deviceID: sessionStore.deviceID
            )
            password = ""
            sessionStore.signIn(session)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
