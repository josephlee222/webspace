"""The piece library's built-in sounds: short mono WAVs made
from a few sine partials, so they need no recordings and stay small.

    python tools/gltfgen/piece_sounds.py     # rewrites server/internal/pieces/library/sounds

The WAVs are committed and are what pieces copy into a space (a sound
spot, a When/Then "play a sound" line); run this only to change them.
"""

from __future__ import annotations

import math
from pathlib import Path

from wavfile import RATE, wav

OUT = Path(__file__).resolve().parents[2] / "server" / "internal" / "pieces" / "library" / "sounds"


def tone(notes: list[tuple[float, float, float]], seconds: float, decay: float, noise: float = 0.0) -> list[float]:
    """notes: (start s, frequency Hz, gain). Each rings with an exponential decay."""
    n = int(RATE * seconds)
    out = [0.0] * n
    seed = 12345
    for i in range(n):
        t = i / RATE
        v = 0.0
        for start, freq, gain in notes:
            if t >= start:
                u = t - start
                env = math.exp(-u * decay) * min(1.0, u * 200)
                v += gain * env * (math.sin(2 * math.pi * freq * u) + 0.3 * math.sin(4 * math.pi * freq * u))
        if noise:
            seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
            v += noise * ((seed / 0x7FFFFFFF) * 2 - 1) * math.exp(-t * decay)
        out[i] = v
    peak = max(abs(v) for v in out) or 1.0
    return [v / peak * 0.8 for v in out]


def tune() -> list[float]:
    """Four bars of a lazy cafe waltz for a jukebox: a bass note and two chords
    to the bar, with a tune over them."""
    beat = 0.5
    bars = ((130.8, (329.6, 392.0, 493.9)), (110.0, (261.6, 329.6, 392.0)), (146.8, (261.6, 349.2, 440.0)),
            (98.0, (246.9, 349.2, 392.0)))
    melody = ((0, 784.0, 1.5), (1.5, 659.3, 0.5), (2, 587.3, 1), (3, 659.3, 2), (5, 523.3, 1), (6, 587.3, 1), (7, 698.5, 1),
              (8, 880.0, 1), (9, 784.0, 2), (11, 659.3, 0.5), (11.5, 587.3, 0.5))
    n = int(RATE * beat * 3 * len(bars))
    out = [0.0] * n

    def ring(at: float, freq: float, seconds: float, gain: float, decay: float) -> None:
        first = int(at * RATE)
        for i in range(min(int(seconds * RATE), n - first)):
            u = i / RATE
            env = math.exp(-u * decay) * min(1.0, u * 120, (seconds - u) * 40)
            out[first + i] += gain * env * (math.sin(2 * math.pi * freq * u) + 0.25 * math.sin(4 * math.pi * freq * u))

    for bar, (bass, chord) in enumerate(bars):
        start = bar * 3 * beat
        ring(start, bass, 1.3, 0.8, 1.6)
        for k in (1, 2):
            for freq in chord:
                ring(start + k * beat, freq, 0.45, 0.22, 5.0)
    for at, freq, beats in melody:
        ring(at * beat, freq, beats * beat + 0.15, 0.6, 2.2)
    peak = max(abs(v) for v in out)
    return [v / peak * 0.7 for v in out]


def sound(samples: list[float]) -> bytes:
    """samples: -1 to 1."""
    return wav(int(max(-1.0, min(1.0, v)) * 32767) for v in samples)


SOUNDS = {
    "chime": lambda: tone([(0.0, 880.0, 1.0), (0.12, 1318.5, 0.8)], 0.9, 5.0),
    "click": lambda: tone([(0.0, 1800.0, 1.0)], 0.06, 60.0, noise=0.3),
    "coin": lambda: tone([(0.0, 987.8, 1.0), (0.07, 1318.5, 1.0)], 0.45, 9.0),
    "door": lambda: tone([(0.0, 110.0, 1.0), (0.0, 165.0, 0.5)], 0.5, 7.0, noise=0.4),
    "fanfare": lambda: tone([(0.0, 523.3, 1.0), (0.14, 659.3, 1.0), (0.28, 784.0, 1.0), (0.42, 1046.5, 1.2)],
                             1.2, 3.5),
    "tune": tune,
    "whoosh": lambda: tone([(0.0, 220.0, 0.2)], 0.6, 5.0, noise=1.0),
}


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for name, make in SOUNDS.items():
        (OUT / f"{name}.wav").write_bytes(sound(make()))
        print(f"{name}.wav")


if __name__ == "__main__":
    main()
