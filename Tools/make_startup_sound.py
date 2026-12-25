#!/usr/bin/env python3
"""Synthesize the macOS Meteora Music startup chime (no external dependencies).

A warm D-major pad, four sparkling bell notes over a soft low thump, and a
longer afterglow for the orbit splash: lift -> resolution -> settle.
Stereo, 44.1 kHz, 16-bit. Run from the repository root:
    python3 Tools/make_startup_sound.py
"""

from __future__ import annotations

import math
import struct
import wave
from pathlib import Path

RATE = 44100
DURATION = 2.62
N = int(RATE * DURATION)
LEFT = [0.0] * N
RIGHT = [0.0] * N

NOTE = {
    "D3": 146.83, "A3": 220.0, "D4": 293.66, "A4": 440.0,
    "D5": 587.33, "F#5": 739.99, "A5": 880.0, "D6": 1174.66,
    "E6": 1318.51, "A6": 1760.0,
}


def add_bell(start: float, freq: float, amp: float, pan: float, decay: float = 4.6, length: float = 1.25) -> None:
    """A soft glass/bell tone with a fast bloom and slower tail."""
    start_i = int(start * RATE)
    count = min(len(LEFT) - start_i, int(length * RATE))
    for i in range(max(0, count)):
        t = i / RATE
        attack = 1.0 - math.exp(-t * 190.0)
        env = attack * math.exp(-t * decay) * max(0.0, 1.0 - t / length) ** 0.7
        phase = 2.0 * math.pi * freq * t
        # shimmer + one soft octave; no harsh upper partials
        s = (math.sin(phase) + 0.23 * math.sin(2.0 * phase) + 0.065 * math.sin(3.0 * phase))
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
        # slow swell, then long gentle release
        attack = 1.0 - math.exp(-t * 4.5)
        release = max(0.0, 1.0 - t / length) ** 1.4
        env = attack * release
        phase = 2.0 * math.pi * freq * t
        s = math.sin(phase) + 0.10 * math.sin(2.0 * phase)
        # a barely-there slow vibrato makes the pad feel alive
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
        freq = 73.42 * (1.0 + 0.08 * math.exp(-t * 16.0))  # tiny downward pitch settle
        phase = 2.0 * math.pi * freq * t
        v = 0.20 * env * (math.sin(phase) + 0.16 * math.sin(2.0 * phase))
        LEFT[i] += v
        RIGHT[i] += v


def add_sparkles() -> None:
    # Tiny high bells that arrive after the main four-note lift.
    for t, f, a, p in [
        (0.78, NOTE["E6"], 0.030, -0.4), (0.93, NOTE["A6"], 0.018, 0.45), (1.06, NOTE["D6"], 0.021, 0.1),
        (1.24, NOTE["E6"], 0.020, 0.25), (1.43, NOTE["A6"], 0.015, -0.3), (1.62, NOTE["D6"], 0.012, 0.2)
    ]:
        add_bell(t, f, a, p, decay=6.8, length=0.9)


def main() -> None:
    add_launch_thump()
    # Warm, airy pad bed (D major, no busyness).
    for f, a, p in [(NOTE["D3"], 0.042, 0.0), (NOTE["A3"], 0.028, 0.30), (NOTE["D4"], 0.035, -0.30), (NOTE["F#5"], 0.016, 0.10)]:
        add_pad(0.05, f, a, p, 2.55)

    # Four bells climb D4 -> A4 -> D5 -> A5, then bloom into F#5. The
    # envelopes are a touch longer so the chord rings through the orbit.
    add_bell(0.12, NOTE["D4"], 0.18, -0.32, decay=3.2, length=2.25)
    add_bell(0.25, NOTE["A4"], 0.17, 0.28, decay=3.2, length=2.20)
    add_bell(0.385, NOTE["D5"], 0.17, -0.16, decay=3.3, length=2.15)
    add_bell(0.535, NOTE["A5"], 0.15, 0.22, decay=3.4, length=2.10)
    add_bell(0.665, NOTE["F#5"], 0.12, -0.05, decay=3.5, length=2.05)
    add_sparkles()

    # Gentle stereo echo (short, quiet) adds room without a long tail.
    for ch in (LEFT, RIGHT):
        for delay_ms, gain in ((112, 0.17), (223, 0.09), (358, 0.05)):
            d = int(delay_ms * RATE / 1000.0)
            for i in range(N - 1, d - 1, -1):
                ch[i] += ch[i - d] * gain

    # Global fade-in/out and peak normalization.
    fade_in = int(0.012 * RATE)
    fade_out = int(0.35 * RATE)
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

    out = Path(__file__).resolve().parent.parent / "macos" / "Resources" / "meteora-startup.wav"
    with wave.open(str(out), "wb") as wav:
        wav.setnchannels(2)
        wav.setsampwidth(2)
        wav.setframerate(RATE)
        wav.writeframes(b"".join(
            struct.pack("<hh", int(max(-1, min(1, LEFT[i] * gain)) * 32767), int(max(-1, min(1, RIGHT[i] * gain)) * 32767))
            for i in range(N)
        ))
    print(f"wrote {out} ({out.stat().st_size} bytes, {DURATION:.2f}s, peak {peak:.3f} -> 0.88)")


if __name__ == "__main__":
    main()
