# Meteora Music for macOS

A native SwiftUI Jellyfin music app for the Mac, built directly against AppKit
and the shared AVFoundation playback core. It is a desktop-first app — not
Catalyst and not an iPad layout stretched across a window.

This is the standalone macOS repository in the Meteora Music suite. The
iPhone, Android and Linux versions live in their own repositories.

## Features

- **One main window** with a native translucent sidebar: Home, Albums, Artists,
  Songs and Downloads. Album, artist and Now Playing pages live in the same
  window with a Back button.
- Wide library grids, album detail with a cover/metadata hero and audio-detail
  track table, artist pages with circular hero art, and a global Songs table
  with artwork, Artist, Album and Time columns plus A–Z sections.
- Toolbar search (`⌘F`) across artists, albums and songs, with debounce,
  Clear Search and designed empty/error/loading states.
- Persistent bottom player bar with artwork, title/artist, transport, scrubber,
  times, Lyrics shortcut and expand; the full Now Playing page has a cover,
  lyrics/queue panel, quality card and transport.
- **Jellyfin lyrics:** synced active-line highlighting and auto-scroll; click a
  timed line to seek. Plain lyrics, not-found, retry and error states included.
- **Queue awareness:** Up Next shows the rest of the queue; click a row to jump.
- **Offline downloads:** per-track, per-album and Now Playing download controls
  fetch the original files via `/Items/{id}/Download` into
  `~/Library/Application Support/Meteora Music/Downloads/ARTIST/ALBUM/`.
  Hidden metadata (index, artwork, lyrics) lives in `Downloads/.Meteora`.
  The Downloads page shows live progress, Cancel All, remove, storage size and
  per-file progress. Songs and Albums pages add Select mode with checkboxes,
  Select All/Deselect All, Download Selected and Download All, with a
  confirmation showing count, estimated size and free disk space.
- **Discord Rich Presence:** artist/track/app header style, album and progress
  toggles, paused visibility, connection status and the current "On Discord"
  line, using the shared Discord application id and discord-ipc.
- **Playback:** original-quality streaming, background playback, macOS Now
  Playing metadata/artwork, and Jellyfin Sessions reporting (start, 8-second
  heartbeats, immediate pause/resume/seek reports, stop).
- **Settings:** account/server details, playback toggles, library refresh,
  artwork cache clearing, downloads management, Discord and sign out.
- Sign in with any Jellyfin server; the session is stored in the Keychain.
  Debug auto-login honours `METEORA_SERVER` / `METEORA_USER` / `METEORA_PASS`.
- **Menus and shortcuts:** Playback/Library menus plus Space, ⌘←/⌘→, ⇧⌘N, ⌘F,
  ⌘R and ⌘,.
- Only Apple system frameworks — no third-party packages.

## Requirements

- macOS 26 or newer (Liquid Glass design)
- Xcode 26 or newer (built and tested against Xcode 27.3)
- A Jellyfin server (10.x; 10.10+ for the lyrics endpoint)

## Install from the DMG

Download the latest DMG from [Releases](https://github.com/L3TY0UF4DE/meteora-music-macos/releases/latest), open it, and drag **Meteora Music** to Applications.

The DMG contains a universal build (Apple silicon and Intel) for macOS 26 or newer. The app is signed with an Apple Development certificate but is not notarized, so if macOS blocks the first launch, open **System Settings → Privacy & Security** and choose **Open Anyway**.

## Run on Mac

From the repo root:

```bash
./Tools/run_macos.sh
```

This builds the **MeteoraMusicMac** scheme, signs with the configured team and
opens `MeteoraMusicMac.app` (Finder shows it as **Meteora Music**). For an
optimized build:

```bash
METEORA_MAC_CONFIGURATION=Release ./Tools/run_macos.sh
```

To test against a local mock server with debug auto-login:

```bash
METEORA_SERVER=http://127.0.0.1:8096 METEORA_USER=thomas METEORA_PASS=test \
  ./Tools/run_macos.sh
```

Or open `MeteoraMusic.xcodeproj` in Xcode and run the **MeteoraMusicMac**
scheme. The project is configured for Apple team `7K3SZYVUGU`; change
`DEVELOPMENT_TEAM` in `Tools/generate_project.py` (then rerun it) or choose a
team in Signing & Capabilities.

## Testing without a server

`Tools/mock_server.py` implements just enough of the Jellyfin API (auth, items,
search, artwork, ranged audio streaming, artists, lyrics and `/Items/{id}/Download`)
and serves four fictional albums covering FLAC 24/96, MP3 320, ALAC 16/44.1 and
FLAC 16/48. It uses only the Python standard library.

```bash
python3 Tools/mock_server.py --port 8096
```

`Tools/DownloadsChecks.swift` exercises the offline download store; the
README in the original combined project (and comments at the top of each file
in `Tools/`) documents the compile lines. Other checks: `ModelChecks.swift`,
`LyricsChecks.swift` and `DiscordPresenceChecks.swift`.

## Project layout

```
macos/Sources/Mac      macOS app: entry, window router, theme, cards, every screen
macos/Sources/Models   Jellyfin models and audio stats formatting
macos/Sources/Net      Jellyfin client, session store, keychain, lyrics
macos/Sources/Player   AVPlayer engine, playback clock, reporting, now playing
macos/Sources/Shared   library store, artwork loader, shared tokens
macos/Resources        MacInfo.plist and MacAssets.xcassets
MeteoraMusic.xcodeproj standalone macOS Xcode project (MeteoraMusicMac scheme)
Tools                  project generator, mock server, run script, checks
```

`Tools/generate_project.py` regenerates the Xcode project after source files
are added or removed:

```bash
python3 Tools/generate_project.py
```
