"""Neon City's space sounds (0.4.0 M24-E): short mono WAVs made from sine
partials and noise (tools/gltfgen/piece_sounds.py), so the city needs no
recordings. generate.py writes them to sounds/*.wav and logic.json names
them.

    chime     the maglev arriving at a station (a two-tone metro chime)
    bell      the Sky Deck lift arriving
    clunk     a vending machine dropping a can
    zap       the power surge that starts a blackout
    power     the substation switch thrown: power coming back
    sparkle   a data shard picked up
    fanfare   a delivery made in time, all shards found
    beat      a four-second club loop (kick, hat, a bass note per beat)
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from piece_sounds import RATE, _tone, wav  # noqa: E402

BEAT_SECONDS = 4.0  # the club loop's length: the rules replay it this often
BPM = 120


def _beat() -> list[float]:
    """Two bars at 120 bpm: a kick on every beat, a hat between, a bass
    line under it. Peaks are left a little low so it sits under voices."""
    n = int(RATE * BEAT_SECONDS)
    out = [0.0] * n
    step = 60.0 / BPM
    bass = (55.0, 55.0, 65.4, 49.0)
    seed = 99
    for i in range(n):
        t = i / RATE
        beat = int(t / step)
        u = t - beat * step
        kick = math.exp(-u * 18) * math.sin(2 * math.pi * (50 + 90 * math.exp(-u * 30)) * u)
        h = u - step / 2
        seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
        hat = (math.exp(-h * 60) * ((seed / 0x7FFFFFFF) * 2 - 1) * 0.25) if h >= 0 else 0.0
        f = bass[beat // 2 % len(bass)]
        b = 0.35 * math.sin(2 * math.pi * f * t) * min(1.0, u * 40) * math.exp(-u * 2.5)
        out[i] = 0.9 * kick + hat + b
    peak = max(abs(v) for v in out) or 1.0
    return [v / peak * 0.7 for v in out]


SOUNDS = {
    "chime": lambda: _tone([(0.0, 659.3, 1.0), (0.32, 523.3, 1.0), (0.64, 784.0, 0.9)], 1.6, 3.0),
    "bell": lambda: _tone([(0.0, 1046.5, 1.0), (0.0, 1568.0, 0.4)], 1.2, 3.5),
    "clunk": lambda: _tone([(0.0, 95.0, 1.0), (0.05, 140.0, 0.6)], 0.35, 14.0, noise=0.5),
    "zap": lambda: _tone([(0.0, 140.0, 0.6), (0.08, 110.0, 0.6), (0.2, 70.0, 0.8)], 0.9, 4.0, noise=0.9),
    "power": lambda: _tone([(0.0, 220.0, 0.8), (0.15, 330.0, 0.8), (0.3, 440.0, 0.8), (0.45, 880.0, 0.6)], 1.2,
                           3.0, noise=0.1),
    "sparkle": lambda: _tone([(0.0, 1568.0, 0.8), (0.06, 2093.0, 0.7), (0.12, 2637.0, 0.6)], 0.6, 7.0),
    "fanfare": lambda: _tone([(0.0, 523.3, 1.0), (0.14, 659.3, 1.0), (0.28, 784.0, 1.0), (0.42, 1046.5, 1.2)],
                             1.2, 3.5),
    "beat": _beat,
}
VOLUME = {"beat": 0.6, "zap": 0.8, "clunk": 0.8}


def files() -> dict[str, bytes]:
    """sounds/<name>.wav for every sound."""
    return {f"sounds/{name}.wav": wav(make()) for name, make in SOUNDS.items()}


def logic_sounds() -> dict:
    """logic.json's `sounds`."""
    return {name: {"file": f"sounds/{name}.wav", "volume": VOLUME.get(name, 0.7)} for name in SOUNDS}
