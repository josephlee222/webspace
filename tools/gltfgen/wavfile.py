"""16-bit mono WAV files, for the short sounds the generators make."""

from __future__ import annotations

import struct
from collections.abc import Iterable

RATE = 22050  # samples a second


def wav(levels: Iterable[int], rate: int = RATE) -> bytes:
    """levels: one signed 16-bit value a sample."""
    data = b"".join(struct.pack("<h", v) for v in levels)
    head = struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36 + len(data), b"WAVE", b"fmt ", 16, 1, 1, rate, rate * 2, 2,
                       16, b"data", len(data))
    return head + data
