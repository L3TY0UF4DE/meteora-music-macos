#!/usr/bin/env python3
"""A tiny fake Jellyfin server for testing Meteora Music without a real server.

Serves just enough of the Jellyfin API for the app: authentication, server
info, album/track queries with MediaSources metadata, artwork, and ranged
audio streaming (a 30 second 44.1 kHz / 16-bit stereo sine wave).

    python3 Tools/mock_server.py --port 8096
"""

from __future__ import annotations

import argparse
import io
import json
import math
import struct
import wave
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, urlparse

# --------------------------------------------------------------------------- #
# Fixtures
# --------------------------------------------------------------------------- #

SAMPLE_RATE = 44100
CHANNELS = 2
DURATION = 30
TICKS_PER_SECOND = 10_000_000


def make_wav() -> bytes:
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as handle:
        handle.setnchannels(CHANNELS)
        handle.setsampwidth(2)
        handle.setframerate(SAMPLE_RATE)
        frames = bytearray()
        total = SAMPLE_RATE * DURATION
        for i in range(total):
            # Gentle fade in/out so the tone doesn't click.
            env = min(1.0, i / (SAMPLE_RATE * 0.05), (total - i) / (SAMPLE_RATE * 0.05))
            sample = int(12000 * env * math.sin(2 * math.pi * 440 * i / SAMPLE_RATE))
            frames += struct.pack("<hh", sample, sample)
        handle.writeframes(bytes(frames))
    return buffer.getvalue()


AUDIO_BYTES = make_wav()
AUDIO_TICKS = DURATION * TICKS_PER_SECOND


def _png_chunk(kind: bytes, data: bytes) -> bytes:
    checksum = zlib.crc32(kind + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", checksum)


def make_art(seed: int, size: int = 640) -> bytes:
    """Generate a gradient-and-rings PNG using only the standard library."""
    palettes = [
        ((92, 52, 168), (24, 12, 48)),
        ((18, 74, 122), (8, 16, 40)),
        ((138, 62, 40), (36, 14, 12)),
        ((26, 92, 74), (10, 24, 22)),
    ]
    top, bottom = palettes[seed % len(palettes)]
    radii = [size * (0.14 + ring * 0.09) for ring in range(6)]
    center = (size - 1) / 2
    rows = bytearray()

    for y in range(size):
        t = y / (size - 1)
        base = [top[c] + (bottom[c] - top[c]) * t for c in range(3)]
        row = bytearray([0])  # PNG filter type: none
        dy = y - center
        for x in range(size):
            distance = math.hypot(x - center, dy)
            on_ring = any(abs(distance - radius) <= 1.5 for radius in radii)
            if on_ring:
                row.extend(int(value + (255 - value) * 0.22) for value in base)
            else:
                row.extend(int(value) for value in base)
        rows.extend(row)

    header = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", header)
        + _png_chunk(b"IDAT", zlib.compress(bytes(rows), 6))
        + _png_chunk(b"IEND", b"")
    )


def track(
    track_id: str,
    name: str,
    album_id: str,
    album: str,
    artist: str,
    number: int,
    codec: str,
    sample_rate: int,
    bit_depth: int,
    bitrate: int,
) -> dict:
    return {
        "Id": track_id,
        "Name": name,
        "Type": "Audio",
        "Album": album,
        "AlbumId": album_id,
        "AlbumArtist": artist,
        "Artists": [artist],
        "IndexNumber": number,
        "RunTimeTicks": AUDIO_TICKS,
        "ImageTags": {"Primary": "tag"},
        "Container": "wav",
        "MediaSources": [
            {
                "Id": f"{track_id}-source",
                "Container": "wav",
                "Bitrate": bitrate,
                "Size": len(AUDIO_BYTES),
                "RunTimeTicks": AUDIO_TICKS,
                "MediaStreams": [
                    {
                        "Type": "Audio",
                        "Index": 0,
                        "Codec": codec,
                        "BitRate": bitrate,
                        "SampleRate": sample_rate,
                        "Channels": 2,
                        "BitDepth": bit_depth,
                        "DisplayTitle": f"{codec.upper()} {bit_depth}bit {sample_rate / 1000:g}kHz",
                    }
                ],
            }
        ],
    }


ALBUMS = [
    {
        "id": "album-aurora",
        "name": "Aurora Sessions",
        "artist": "Hollow Coast",
        "year": 2023,
        "codec": "flac",
        "sample_rate": 96000,
        "bit_depth": 24,
        "bitrate": 2304000,
        "tracks": [
            "Aurora (I)",
            "Tidal Glass",
            "Long Exposure",
            "Salt & Signal",
            "Aurora (II)",
        ],
    },
    {
        "id": "album-nightdrive",
        "name": "Night Drive",
        "artist": "Mirrorball",
        "year": 2021,
        "codec": "mp3",
        "sample_rate": 44100,
        "bit_depth": 0,
        "bitrate": 320000,
        "tracks": ["Headlights", "Tail Lights", "Empty Overpass", "Radio Static"],
    },
    {
        "id": "album-paper",
        "name": "Paper Lanterns",
        "artist": "Yuki Sato",
        "year": 2019,
        "codec": "alac",
        "sample_rate": 44100,
        "bit_depth": 16,
        "bitrate": 1411200,
        "tracks": ["Lanterns", "Slow Water", "Two Rooms", "Kite"],
    },
    {
        "id": "album-static",
        "name": "Static Bloom",
        "artist": "Pale Arcade",
        "year": 2024,
        "codec": "flac",
        "sample_rate": 48000,
        "bit_depth": 16,
        "bitrate": 1010000,
        "tracks": ["Static Bloom", "Interior", "Dust Motes", "Held Note"],
    },
]

ALBUM_ITEMS = []
TRACK_ITEMS = []

for seed, album in enumerate(ALBUMS):
    ALBUM_ITEMS.append(
        {
            "Id": album["id"],
            "Name": album["name"],
            "Type": "MusicAlbum",
            "AlbumArtist": album["artist"],
            "Artists": [album["artist"]],
            "ProductionYear": album["year"],
            "ImageTags": {"Primary": "tag"},
            "RunTimeTicks": AUDIO_TICKS * len(album["tracks"]),
        }
    )
    for index, name in enumerate(album["tracks"], start=1):
        TRACK_ITEMS.append(
            track(
                f"{album['id']}-{index}",
                name,
                album["id"],
                album["name"],
                album["artist"],
                index,
                album["codec"],
                album["sample_rate"],
                album["bit_depth"],
                album["bitrate"],
            )
        )

TRACK_BY_ID = {item["Id"]: item for item in TRACK_ITEMS}

ART_BY_ID = {}
ARTIST_ITEMS = []
for seed, album in enumerate(ALBUMS):
    ART_BY_ID[album["id"]] = make_art(seed)
    artist_id = f"artist-{seed + 1}"
    ARTIST_ITEMS.append(
        {
            "Id": artist_id,
            "Name": album["artist"],
            "Type": "MusicArtist",
            "ImageTags": {"Primary": "tag"},
        }
    )
    ART_BY_ID[artist_id] = ART_BY_ID[album["id"]]

# A synced lyric fixture, one plain fixture, and 404s for the rest so the
# lyrics screen's three states can be checked without a real server.
MOCK_LYRICS = {
    "album-aurora-1": {
        "Metadata": {
            "Title": "Aurora (I)",
            "Artist": "Hollow Coast",
            "Album": "Aurora Sessions",
            "IsSynced": True,
        },
        "Lyrics": [
            {"Text": "Dawn breaks over the harbor lights", "Start": 1_000_0000},
            {"Text": "Cold wind carries the signal home", "Start": 6_000_0000},
            {"Text": "We trace the aurora across the sky", "Start": 11_000_0000},
            {"Text": "Every quiet wave pulls us closer", "Start": 16_000_0000},
            {"Text": "Hold the moment before it fades", "Start": 21_000_0000},
            {"Text": "Morning finds us still awake", "Start": 26_000_0000},
        ],
    },
    "album-aurora-2": {
        "Metadata": {"Title": "Tidal Glass", "IsSynced": False},
        "Lyrics": [
            {"Text": "A slow tide turns beneath the glass"},
            {"Text": "Every reflection starts to move"},
            {"Text": "We follow the light back to the shore"},
        ],
    },
}

# Dashboard playback reporting state, exposed at GET /Mock/Dashboard for tests.
PLAYBACK_STATE = {"State": "Idle", "Payload": None, "History": []}


# --------------------------------------------------------------------------- #
# HTTP
# --------------------------------------------------------------------------- #

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):  # quieter output
        if "/Audio/" in getattr(self, "path", ""):
            return
        print("mock:", fmt % args, flush=True)

    # -- helpers ------------------------------------------------------------ #

    def send_json(self, payload, status=200):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def send_bytes(self, body: bytes, content_type: str, status=200, extra=None):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Accept-Ranges", "bytes")
        for key, value in (extra or {}).items():
            self.send_header(key, value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    # -- routing ------------------------------------------------------------ #

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        query = parse_qs(parsed.query)

        # Jellyfin's own Download endpoint: original audio plus the original
        # filename in Content-Disposition (both legacy and RFC 5987 forms).
        if path.startswith("/Items/") and path.endswith("/Download"):
            item_id = path.split("/")[2]
            track_item = TRACK_BY_ID.get(item_id)
            if track_item is None:
                return self.send_json({"error": "not found"}, 404)
            filename = f"{track_item['Name']}.{track_item.get('Container', 'bin')}"
            encoded = quote(filename)
            return self.send_bytes(
                AUDIO_BYTES,
                "audio/wav",
                extra={
                    "Content-Disposition": (
                        f'attachment; filename="track.{track_item.get("Container", "bin")}"; '
                        f"filename*=UTF-8''{encoded}"
                    )
                },
            )

        if path.startswith("/Audio/"):
            parts = path.split("/")
            if len(parts) >= 4 and parts[3] == "Lyrics":
                lyrics = MOCK_LYRICS.get(parts[2])
                if lyrics is None:
                    return self.send_json({"error": "no lyrics"}, 404)
                return self.send_json(lyrics)
            return self.stream_audio()

        if path.endswith("/Images/Primary"):
            item_id = path.split("/")[2]
            art = ART_BY_ID.get(item_id)
            if art is None:
                # Tracks inherit their album's artwork.
                album_id = item_id.rsplit("-", 1)[0]
                art = ART_BY_ID.get(album_id)
            if art is None:
                return self.send_json({"error": "no image"}, 404)
            return self.send_bytes(art, "image/png")

        if path == "/System/Info/Public":
            return self.send_json(
                {"ServerName": "Mock Jellyfin", "Version": "12.4", "Id": "mock"}
            )

        if path == "/Mock/Dashboard":
            return self.send_json(PLAYBACK_STATE)

        if path == "/Items":
            parent = query.get("ParentId", [None])[0]
            include = query.get("IncludeItemTypes", [""])[0]
            search = query.get("SearchTerm", query.get("searchTerm", [""]))[0].strip().lower()
            try:
                start = max(0, int(query.get("StartIndex", ["0"])[0]))
                limit = max(0, int(query.get("Limit", ["100000"])[0]))
            except ValueError:
                start, limit = 0, 100000

            if parent:
                items = [t for t in TRACK_ITEMS if t["AlbumId"] == parent]
            elif include == "MusicAlbum":
                items = ALBUM_ITEMS
            elif include == "MusicArtist":
                items = ARTIST_ITEMS
            elif include == "Audio":
                items = TRACK_ITEMS
            else:
                items = []
            if search:
                items = [
                    item
                    for item in items
                    if search
                    in " ".join(
                        [
                            item.get("Name", ""),
                            item.get("Album", ""),
                            item.get("AlbumArtist", ""),
                            *item.get("Artists", []),
                        ]
                    ).lower()
                ]
            return self.send_json(
                {"Items": items[start : start + limit], "TotalRecordCount": len(items)}
            )

        return self.send_json({"error": "not found", "path": path}, 404)

    def do_POST(self):
        parsed = urlparse(self.path)
        if parsed.path in (
            "/Sessions/Playing",
            "/Sessions/Playing/Progress",
            "/Sessions/Playing/Stopped",
        ):
            length = int(self.headers.get("Content-Length", 0))
            body = self.rfile.read(length) if length else b"{}"
            try:
                payload = json.loads(body or b"{}")
            except json.JSONDecodeError:
                payload = {}
            state = {
                "/Sessions/Playing": "Playing",
                "/Sessions/Playing/Progress": "Paused" if payload.get("IsPaused") else "Playing",
                "/Sessions/Playing/Stopped": "Stopped",
            }[parsed.path]
            PLAYBACK_STATE["State"] = state
            PLAYBACK_STATE["Payload"] = payload
            PLAYBACK_STATE["History"].append({"Endpoint": parsed.path, "Payload": payload})
            self.send_response(204)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        if parsed.path == "/Users/AuthenticateByName":
            length = int(self.headers.get("Content-Length", 0))
            body = self.rfile.read(length) if length else b"{}"
            try:
                payload = json.loads(body or b"{}")
            except json.JSONDecodeError:
                payload = {}
            user = payload.get("Username", "thomas")
            return self.send_json(
                {
                    "AccessToken": "mock-token",
                    "ServerId": "mock-server",
                    "User": {"Id": "mock-user", "Name": user},
                }
            )
        return self.send_json({"error": "not found"}, 404)

    def stream_audio(self):
        data = AUDIO_BYTES
        size = len(data)
        range_header = self.headers.get("Range")

        if range_header and range_header.startswith("bytes="):
            spec = range_header.split("=", 1)[1]
            start_text, _, end_text = spec.partition("-")
            try:
                start = int(start_text) if start_text else 0
                end = int(end_text) if end_text else size - 1
            except ValueError:
                start, end = 0, size - 1
            end = min(end, size - 1)
            chunk = data[start : end + 1]
            self.send_response(206)
            self.send_header("Content-Type", "audio/wav")
            self.send_header("Content-Length", str(len(chunk)))
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(chunk)
            return

        self.send_bytes(data, "audio/wav")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8096)
    args = parser.parse_args()

    server = ThreadingHTTPServer(("0.0.0.0", args.port), Handler)
    print(f"mock Jellyfin listening on http://127.0.0.1:{args.port}", flush=True)
    print(f"audio: {len(AUDIO_BYTES) / 1e6:.1f} MB WAV, artwork: {len(ART_BY_ID)} albums", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
