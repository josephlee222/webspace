"""A 3x5 block font for voxel signs (W and M are 5 wide).

    rows = text_rows("WELCOME")            # list of strings, '#' = filled
    grid.extrude(rows, {"#": "gold"}, at=(x, y, z), plane="xy")

Rows read left to right along +x for extrude's "xy" plane, which faces +z.
A sign facing -z (or read from behind) needs mirror=True.
"""

from __future__ import annotations

import json
from pathlib import Path

# The piece library's font (wsd and the app's piece previews read it too).
_FONT = json.loads((Path(__file__).resolve().parents[2] / "server" / "internal" / "pieces" / "library" /
                    "font.json").read_text(encoding="utf-8"))
GLYPHS: dict[str, tuple[str, ...]] = {ch: tuple(rows) for ch, rows in _FONT["glyphs"].items()}
HEIGHT: int = _FONT["height"]


def text_rows(text: str, mirror: bool = False) -> list[str]:
    """The text as HEIGHT rows of '#' and '.', one blank column between
    letters. Unknown characters raise KeyError."""
    rows = [""] * HEIGHT
    for i, ch in enumerate(text.upper()):
        glyph = GLYPHS[ch]
        for r in range(HEIGHT):
            rows[r] += ("." if i else "") + glyph[r]
    return [row[::-1] for row in rows] if mirror else rows


def text_width(text: str) -> int:
    """Width in cubes of text_rows(text)."""
    return len(text_rows(text)[0]) if text else 0
