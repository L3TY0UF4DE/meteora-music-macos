import SwiftUI

/// The post-update release-notes card. It is also opened from the
/// "What’s New…" app-menu command.
struct MacWhatsNewView: View {
    let info: MacWhatsNewInfo
    let onDismiss: () -> Void
    let onDisable: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Theme.accent.opacity(0.26))
                        Image(systemName: "sparkles")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.accentBright)
                    }
                    .frame(width: 44, height: 44)
                    .overlay {
                        Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.8)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("WHAT'S NEW")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(1.5)
                            .foregroundStyle(.white.opacity(0.50))
                        Text("Meteora Music \(info.version)")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }

                    Spacer(minLength: 12)

                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(MacIconButtonStyle(size: 32))
                    .help("Close What's New")
                    .accessibilityLabel("Close What's New")
                }
                .padding(.horizontal, 24)
                .padding(.top, 22)
                .padding(.bottom, 18)

                Rectangle()
                    .fill(.white.opacity(0.10))
                    .frame(height: 1)

                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(bullets.indices, id: \.self) { index in
                            HStack(alignment: .firstTextBaseline, spacing: 9) {
                                Text("•")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(Theme.accentBright)
                                Text(inlineMarkdown(bullets[index]))
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .lineSpacing(3)
                            }
                        }
                    }
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 26)
                        .padding(.top, 18)
                        .padding(.bottom, 22)
                }
                .frame(maxHeight: .infinity)

                Rectangle()
                    .fill(.white.opacity(0.10))
                    .frame(height: 1)

                HStack(spacing: 10) {
                    if let url = info.releaseURL {
                        Link("View more details on GitHub", destination: url)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.accentBright)
                    }

                    Spacer()

                    Button("Don't show again") {
                        onDisable()
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.48))
                    .buttonStyle(.plain)
                    .padding(.horizontal, 4)
                    .help("Stop showing automatic release notes after updates. You can turn this back on in Settings.")

                    Button("Continue") {
                        onDismiss()
                    }
                    .buttonStyle(MacAccentButtonStyle())
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .frame(width: 560, height: 470)
            .background(
                LinearGradient(
                    colors: [
                        Color(red: 0.20, green: 0.13, blue: 0.36),
                        Color(red: 0.085, green: 0.055, blue: 0.16)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 26, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var bullets: [String] {
        WhatsNewDigest.bullets(from: info.notes)
    }

    private func inlineMarkdown(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        )) ?? AttributedString(text)
    }
}

private enum WhatsNewDigest {
    /// The full release notes contain install instructions and a checksum.
    /// The in-app card only shows the short “What's new” bullets and the
    /// Christmas hint; the GitHub link carries the rest.
    static func bullets(from notes: String) -> [String] {
        let lines = notes
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var bullets: [String] = []
        var inWhatsNewSection = false

        for line in lines {
            let lower = line.lowercased().replacingOccurrences(of: "’", with: "'")

            if lower.contains("what's new") || lower.contains("whats new") {
                inWhatsNewSection = true
                continue
            }

            if inWhatsNewSection {
                if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    bullets.append(String(line.dropFirst(2)))
                } else if !line.isEmpty && !bullets.isEmpty {
                    break
                }
            }
        }

        if let egg = lines.first(where: { $0.lowercased().contains("easter egg") }),
           !bullets.contains(where: { $0.lowercased().contains("easter egg") }) {
            bullets.append(egg)
        }

        if bullets.isEmpty {
            for line in lines {
                guard line.hasPrefix("- ") || line.hasPrefix("* ") else { continue }
                let lower = line.lowercased()
                if ["version ", "universal build", "signed with", "sha-256", "install:"]
                    .contains(where: { lower.contains($0) }) {
                    continue
                }
                bullets.append(String(line.dropFirst(2)))
            }
        }

        if bullets.isEmpty, let first = lines.first(where: { !$0.isEmpty }) {
            bullets.append(first.replacingOccurrences(of: "**", with: ""))
        }

        return bullets
    }
}
