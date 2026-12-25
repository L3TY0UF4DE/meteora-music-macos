import SwiftUI

/// Album tile for the desktop grids. Hover lifts the cover and adds an accent
/// rim; pressing it is handled by `MacCardPressStyle` at the link level.
struct MacAlbumCard: View {
    let album: MediaItem
    let client: JellyfinClient
    let width: CGFloat

    @State private var hovering = false

    private var artworkURL: URL? {
        client.resolvedImageURL(itemID: album.artworkItemID, maxHeight: 620)
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if let year = album.productionYear { parts.append(String(year)) }
        parts.append(album.name)
        if let artist = album.artistLine { parts.append(artist) }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                MacArtworkView(
                    url: artworkURL,
                    size: width,
                    cornerRadius: 12,
                    symbol: "opticaldisc.fill"
                )
                .shadow(
                    color: .black.opacity(hovering ? 0.52 : 0.30),
                    radius: hovering ? 18 : 10,
                    y: hovering ? 10 : 5
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            Theme.accentBright.opacity(hovering ? 0.58 : 0),
                            lineWidth: 1.2
                        )
                }

                if let year = album.productionYear {
                    MacYearCapsule(year: year)
                        .padding(10)
                }
            }
            .scaleEffect(hovering ? 1.018 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(album.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    // Reserve both title lines so short and long titles
                    // produce equal-height tiles in the adaptive grid.
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Text(album.artistLine ?? "Unknown artist")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu { MacQueueMenuItems(album: album) }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.16), value: hovering)
        .help("\(album.name) — \(album.artistLine ?? "Unknown artist")")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }
}

/// Artist tile with a circular cover, album count, and a quiet glass surface.
struct MacArtistCard: View {
    let artist: MediaItem
    let client: JellyfinClient
    let width: CGFloat
    var albumCount: Int?

    @State private var hovering = false

    private var artworkSize: CGFloat {
        min(max(64, width - 48), 124)
    }

    private var countText: String {
        switch albumCount {
        case .some(1): return "1 album"
        case .some(let count): return "\(count) albums"
        case .none: return "Artist"
        }
    }

    private var artworkURL: URL? {
        client.resolvedImageURL(itemID: artist.artworkItemID, maxHeight: 400)
    }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Theme.accent.opacity(0.30), .clear],
                            center: .center,
                            startRadius: artworkSize * 0.24,
                            endRadius: artworkSize * 0.72
                        )
                    )
                    .frame(width: artworkSize + 26, height: artworkSize + 26)

                MacArtworkView(
                    url: artworkURL,
                    size: artworkSize,
                    cornerRadius: artworkSize / 2,
                    symbol: "music.mic"
                )
                .overlay {
                    Circle()
                        .strokeBorder(
                            Theme.accentBright.opacity(hovering ? 0.60 : 0),
                            lineWidth: 1.3
                        )
                }
                .shadow(color: .black.opacity(0.36), radius: 12, y: 7)
                .scaleEffect(hovering ? 1.035 : 1)
            }
            .frame(height: artworkSize + 16)

            VStack(spacing: 2) {
                Text(artist.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(countText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 13)
        .frame(width: width)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(hovering ? 0.070 : 0.034))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    hovering
                        ? Theme.accentBright.opacity(0.34)
                        : Color.white.opacity(0.075),
                    lineWidth: 0.8
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.16), value: hovering)
        .help(artist.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(artist.name), \(countText)")
        .accessibilityAddTraits(.isButton)
    }
}
