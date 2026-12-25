#!/usr/bin/env python3
"""Temporary Christmas 2026 startup chime: Joy to the World.

The opening phrase ("Joy to the world, the Lord is come") in D major, played
with the same warm pad, soft bell voice, low thump and gentle stereo echo as
the regular Meteora startup chime. No external dependencies.

Run from the repository root:
    python3 Tools/make_joy_startup_sound.py

On iOS/macOS this writes the 2.62 s chime used by the longer orbit splash.
On Android it writes a 1.62 s version that fits the current shorter splash.
The previous regular chime is preserved in backups/christmas-2026/.
"""

from __future__ import annotations

import math
import struct
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
IS_ANDROID = (ROOT / "app" / "src" / "main").is_dir()
RATE = 44100
DURATION = 1.62 if IS_ANDROID else 2.62
BEAT = 0.17 if IS_ANDROID else 0.29
N = int(RATE * DURATION)
LEFT = [0.0] * N
RIGHT = [0.0] * N

NOTE = {
    "D3": 146.83, "A3": 220.0, "D4": 293.66, "E4": 329.63,
    "F#4": 369.99, "G4": 392.0, "A4": 440.0, "B4": 493.88,
    "C#5": 554.37, "D5": 587.33,
}


def add_bell(start: float, freq: float, amp: float, pan: float,
             decay: float = 5.0, length: float = 1.25) -> None:
    """A soft glass/bell tone with a fast bloom and slower tail."""
    start_i = int(start * RATE)
    count = min(len(LEFT) - start_i, int(length * RATE))
    for i in range(max(0, count)):
        t = i / RATE
        attack = 1.0 - math.exp(-t * 190.0)
        env = attack * math.exp(-t * decay) * max(0.0, 1.0 - t / length) ** 0.7
        phase = 2.0 * math.pi * freq * t
        s = math.sin(phase) + 0.23 * math.sin(2.0 * phase) + 0.065 * math.sin(3.0 * phase)
        v = amp * env * s
        gl = math.sqrt((1.0 - pan) * 0.5)
        gr = math.sqrt((1.0 + pan) * 0.5)
        LEFT[start_i + i] += v * gl
        RIGHT[start_i + i] += v * gr


def add_pad(start: float, freq: float, amp: float, pan: float, length: float) -> None:
    start_i = int(start * RATE)
    count = min(len(LEFT) - start_i, int(length * RATE))
    for i in range(max(0, count)):
        t = i / RATE
        attack = 1.0 - math.exp(-t * 4.5)
        release = max(0.0, 1.0 - t / length) ** 1.4
        env = attack * release
        phase = 2.0 * math.pi * freq * t
        s = math.sin(phase) + 0.10 * math.sin(2.0 * phase)
        s *= 1.0 + 0.035 * math.sin(2.0 * math.pi * 4.7 * t)
        v = amp * env * s
        gl = math.sqrt((1.0 - pan) * 0.5)
        gr = math.sqrt((1.0 + pan) * 0.5)
        LEFT[start_i + i] += v * gl
        RIGHT[start_i + i] += v * gr


def add_launch_thump() -> None:
    """A soft low D that makes the chime feel grounded rather than shrill."""
    for i in range(int(0.95 * RATE)):
        t = i / RATE
        env = (1.0 - math.exp(-t * 42.0)) * math.exp(-t * 4.5)
        freq = 73.42 * (1.0 + 0.08 * math.exp(-t * 16.0))
        phase = 2.0 * math.pi * freq * t
        v = 0.20 * env * (math.sin(phase) + 0.16 * math.sin(2.0 * phase))
        LEFT[i] += v
        RIGHT[i] += v


def add_joy_phrase() -> None:
    """Joy to the world, the Lord is come — D5 C#5 B4 A4 G4 F#4 E4 D4."""
    # Exact opening rhythm from the 2/4 hymn tune (Antioch):
    # Joy (quarter) to (dotted eighth) the (sixteenth) | world (dotted
    # quarter) the (eighth) | Lord (quarter) is (quarter) | come (half).
    melody = [
        ("D5", 1.0, 0.185, -0.24),
        ("C#5", 0.75, 0.160, 0.24),
        ("B4", 0.25, 0.160, -0.10),
        ("A4", 1.5, 0.180, 0.22),
        ("G4", 0.5, 0.155, -0.24),
        ("F#4", 1.0, 0.140, 0.16),
        ("E4", 1.0, 0.140, -0.14),
        ("D4", 2.0, 0.195, 0.0),
    ]
    t = 0.10
    for index, (name, beats, amp, pan) in enumerate(melody):
        is_last = index == len(melody) - 1
        if is_last:
            add_bell(t, NOTE[name], amp, pan,
                     decay=3.8, length=2.05 if not IS_ANDROID else 1.10)
        else:
            add_bell(t, NOTE[name], amp, pan,
                     decay=5.0, length=1.25 if not IS_ANDROID else 0.80)
        t += beats * BEAT


def add_sparkles() -> None:
    if IS_ANDROID:
        points = [(1.28, NOTE["D5"] * 2, 0.018, -0.3), (1.40, NOTE["A4"] * 4, 0.012, 0.3)]
    else:
        points = [(2.06, NOTE["D5"] * 2, 0.022, -0.3), (2.22, NOTE["A4"] * 4, 0.014, 0.3),
                  (2.38, NOTE["D5"] * 2, 0.010, 0.05)]
    for t, f, a, p in points:
        add_bell(t, f, a, p, decay=6.8, length=0.8 if not IS_ANDROID else 0.5)


def main() -> None:
    add_launch_thump()
    # Warm, airy D-major pad beneath the melody.
    pad_length = 1.55 if IS_ANDROID else 2.55
    for f, a, p in [(NOTE["D3"], 0.042, 0.0), (NOTE["A3"], 0.028, 0.30),
                    (NOTE["D4"], 0.035, -0.30), (NOTE["D5"], 0.016, 0.10)]:
        add_pad(0.05, f, a, p, pad_length)
    add_joy_phrase()
    add_sparkles()

    # Gentle stereo echo adds room without a long tail.
    for ch in (LEFT, RIGHT):
        for delay_ms, gain in ((112, 0.17), (223, 0.09), (358, 0.05)):
            d = int(delay_ms * RATE / 1000.0)
            for i in range(N - 1, d - 1, -1):
                ch[i] += ch[i - d] * gain

    fade_in = int(0.012 * RATE)
    fade_out = int((0.20 if IS_ANDROID else 0.35) * RATE)
    for i in range(N):
        if i < fade_in:
            g = i / fade_in
            LEFT[i] *= g
            RIGHT[i] *= g
        if i >= N - fade_out:
            g = (N - 1 - i) / fade_out
            LEFT[i] *= g
            RIGHT[i] *= g
    peak = max(max(abs(x) for x in LEFT), max(abs(x) for x in RIGHT), 1e-9)
    gain = 0.88 / peak

    if IS_ANDROID:
        out = ROOT / "app" / "src" / "main" / "res" / "raw" / "meteora_startup.wav"
    else:
        target = "ios" if (ROOT / "ios").is_dir() else "macos"
        out = ROOT / target / "Resources" / "meteora-startup.wav"
    with wave.open(str(out), "wb") as wav:
        wav.setnchannels(2)
        wav.setsampwidth(2)
        wav.setframerate(RATE)
        wav.writeframes(b"".join(
            struct.pack("<hh", int(max(-1, min(1, LEFT[i] * gain)) * 32767),
                        int(max(-1, min(1, RIGHT[i] * gain)) * 32767))
            for i in range(N)
        ))
    print(f"wrote {out} ({out.stat().st_size} bytes, {DURATION:.2f}s, peak {peak:.3f} -> 0.88)")


if __name__ == "__main__":
    main()
