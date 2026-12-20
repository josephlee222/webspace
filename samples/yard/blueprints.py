"""The Build Yard's blueprints (0.4.0 M21.8): twelve models to copy on a bench.

Each blueprint is a small voxel model in the yard's block colours, drawn
here with numpy and written as a MagicaVoxel file, blueprints/<id>.vox.
The model's box is the whole bench floor (16 x 16 cells), so a blueprint
sits in the middle of the bench: the room lines a blueprint up with the
canvas's low corner, and an empty margin in the file is kept. The yard's
build also draws each one as blueprints/thumbs/<id>.png (voxiso) for the
picker, and writes logic/blueprints.json, the rules' data: names, tiers,
block counts and par times.

    python3 samples/yard/blueprints.py OUT_DIR     # just the .vox files, for a look

Cells are v[x, y, z]: y up, z towards the builder (the bench's front), so
a duck looks at whoever builds it. Colour numbers are the yard's palette,
from 1 (COLOURS).
"""

from __future__ import annotations

import json
import struct
import sys
from pathlib import Path

import numpy as np

SIDE = 16  # a bench is 16 x 16 x 16 cells
COLOURS = [
    "#d94f3d", "#f08a2e", "#f2c94c", "#9bd34a", "#3f9e55", "#2fa6a0", "#6cc3f0", "#3d6fd9",
    "#8e5bd6", "#f28bb5", "#f4f1ea", "#b9bcc2", "#5b6069", "#2a2b30", "#8a5a3b", "#e2c08d",
]
NAMES = ["red", "orange", "yellow", "lime", "green", "teal", "sky", "blue", "purple", "pink", "white",
         "silver", "grey", "black", "brown", "tan"]
C = {name: i + 1 for i, name in enumerate(NAMES)}
TIERS = [  # name, stars needed to open it
    ("Starter", 0), ("Builder", 6), ("Master", 12),
]
SECONDS_A_BLOCK = 1.2  # par: a steady builder, with time to look


def _new(w: int, h: int, d: int) -> np.ndarray:
    return np.zeros((w, h, d), np.uint8)


def _box(v, lo, hi, c) -> None:
    """Fills cells lo <= cell < hi."""
    v[lo[0]:hi[0], lo[1]:hi[1], lo[2]:hi[2]] = c


def _grid(v):
    w, h, d = v.shape
    return np.meshgrid(np.arange(w), np.arange(h), np.arange(d), indexing="ij")


def crate() -> np.ndarray:
    v = _new(4, 4, 4)
    _box(v, (0, 0, 0), (4, 4, 4), C["brown"])
    v[1:3, 1:3, 1:3] = 0
    x, y, z = _grid(v)
    edge = ((x % 3 == 0).astype(int) + (y % 3 == 0) + (z % 3 == 0)) >= 2
    v[edge & (v > 0)] = C["tan"]
    return v


def mushroom() -> np.ndarray:
    v = _new(6, 5, 6)
    _box(v, (2, 0, 2), (4, 3, 4), C["white"])
    x, y, z = _grid(v)
    r = (x - 2.5) ** 2 + (z - 2.5) ** 2
    cap = (y >= 3) & (((y == 3) & (r <= 7.5)) | ((y == 4) & (r <= 3.5)))
    v[cap] = C["red"]
    for px, py, pz in ((0, 3, 2), (5, 3, 3), (2, 3, 5), (3, 4, 2), (2, 3, 0)):
        if v[px, py, pz]:
            v[px, py, pz] = C["white"]
    return v


def tree() -> np.ndarray:
    v = _new(5, 7, 5)
    _box(v, (2, 0, 2), (3, 4, 3), C["brown"])
    x, y, z = _grid(v)
    ball = ((x - 2) ** 2 + (y - 4.5) ** 2 * 1.3 + (z - 2) ** 2 <= 5.2) & (y >= 3)
    v[ball] = C["green"]
    v[ball & ((x * 3 + y * 5 + z * 7) % 5 == 0)] = C["lime"]
    return v


def duck() -> np.ndarray:
    v = _new(5, 6, 7)
    _box(v, (0, 0, 0), (5, 3, 5), C["yellow"])  # body
    v[0, 2, 0] = v[4, 2, 0] = 0
    _box(v, (2, 3, 0), (3, 4, 1), C["yellow"])  # tail up
    _box(v, (1, 3, 3), (4, 6, 6), C["yellow"])  # head
    _box(v, (1, 3, 6), (4, 4, 7), C["orange"])  # beak
    v[1, 5, 5] = v[3, 5, 5] = C["black"]  # eyes
    _box(v, (0, 1, 1), (1, 2, 4), C["orange"])  # wing tips
    _box(v, (4, 1, 1), (5, 2, 4), C["orange"])
    return v


def house() -> np.ndarray:
    v = _new(8, 9, 7)
    _box(v, (0, 0, 0), (8, 5, 7), C["tan"])
    v[1:7, 0:5, 1:6] = 0
    _box(v, (3, 0, 6), (5, 3, 7), C["brown"])  # door at the front
    for x0 in (1, 5):
        v[x0:x0 + 2, 2:4, 6] = C["sky"]  # front windows
        v[x0:x0 + 2, 2:4, 0] = C["sky"]
    v[0, 2:4, 2:5] = C["sky"]
    v[7, 2:4, 2:5] = C["sky"]
    for k in range(4):  # roof along x, stepping in from front and back
        _box(v, (0, 5 + k, k), (8, 6 + k, 7 - k), C["red"])
        if 7 - 2 * k > 2:
            v[1:7, 5 + k, k + 1:6 - k] = 0
    v[6, 6:9, 2] = C["grey"]  # chimney
    return v


def boat() -> np.ndarray:
    v = _new(10, 9, 5)
    x, y, z = _grid(v)
    for yy, (x0, x1, z0, z1) in enumerate(((2, 8, 1, 4), (1, 9, 0, 5), (0, 10, 0, 5))):
        _box(v, (x0, yy, z0), (x1, yy + 1, z1), C["brown"])
    v[1:9, 1:3, 1:4] = 0
    v[0, 2, 0] = v[0, 2, 4] = v[9, 2, 0] = v[9, 2, 4] = 0
    _box(v, (1, 0, 0), (9, 1, 5), 0)
    _box(v, (2, 0, 1), (8, 1, 4), C["brown"])
    v[:, 2, :][v[:, 2, :] > 0] = C["white"]  # a white rail
    _box(v, (5, 1, 2), (6, 9, 3), C["tan"])  # mast
    for k in range(5):  # the sail, a triangle on the mast's left
        _box(v, (5 - (5 - k) + 1, 3 + k, 2), (5, 4 + k, 3), C["white"])
    v[5, 8, 2] = C["red"]  # flag
    v[6, 8, 2] = C["red"]
    return v


def rocket() -> np.ndarray:
    v = _new(6, 12, 6)
    x, y, z = _grid(v)
    r = (x - 2.5) ** 2 + (z - 2.5) ** 2
    body = (r <= 2.5) & (y >= 1) & (y < 9)
    v[body] = C["white"]
    v[(r <= 2.5) & (y >= 1) & (y < 8) & (r < 1)] = 0  # hollow
    v[(r <= 2.5) & (y >= 9) & (y < 11) & (r <= 2.5 - (y - 9) * 1.2)] = C["red"]
    v[2:4, 11, 2:4] = C["red"]
    v[2:4, 6, 5] = C["sky"]  # window
    v[2:4, 7, 5] = C["sky"]
    for fx, fz in ((0, 2), (5, 3), (2, 0), (3, 5)):
        _box(v, (fx, 0, fz), (fx + 1, 3, fz + 1), C["red"])
    v[2:4, 0, 2:4] = C["orange"]  # the flame
    v[(r <= 2.5) & (y == 4)] = C["blue"]  # a stripe
    return v


def windmill() -> np.ndarray:
    v = _new(9, 12, 6)
    for yy in range(8):  # a hollow tower, a tan band every third row
        _box(v, (2, yy, 0), (7, yy + 1, 5), C["tan"] if yy % 3 == 0 else C["white"])
        v[3:6, yy, 1:4] = 0
    _box(v, (4, 0, 4), (5, 2, 5), C["brown"])  # door
    _box(v, (2, 8, 0), (7, 9, 5), C["red"])  # cap
    _box(v, (3, 9, 1), (6, 10, 4), C["red"])
    v[4, 6, 5] = C["grey"]  # the hub, in front of the tower
    for k in range(1, 5):  # four sails round it, a cross
        sail = C["brown"] if k < 2 else C["white"]
        v[4, 6 + k, 5] = v[4, 6 - k, 5] = v[4 + k, 6, 5] = v[4 - k, 6, 5] = sail
    return v


def lighthouse() -> np.ndarray:
    v = _new(9, 16, 9)
    x, y, z = _grid(v)
    r = np.sqrt((x - 4) ** 2 + (z - 4) ** 2)
    _box(v, (0, 0, 0), (9, 1, 9), C["grey"])  # rock base
    v[(r > 4.6) & (y == 0)] = 0
    rad = 3.6 - y * 0.12
    wall = (r <= rad) & (r > rad - 1.2) & (y >= 1) & (y < 12)
    v[wall] = np.where((y[wall] // 2) % 2 == 0, C["red"], C["white"])
    v[(r <= 2.4) & (y == 12)] = C["grey"]  # gallery floor
    v[(r <= 3.0) & (r > 2.2) & (y == 12)] = C["black"]  # railing
    v[(r <= 1.6) & (y >= 13) & (y < 15)] = C["yellow"]  # the light
    v[(r <= 1.6) & (y == 15)] = C["red"]
    v[4, 1:3, 7] = C["brown"]  # door
    return v


def castle() -> np.ndarray:
    v = _new(14, 9, 14)
    _box(v, (1, 0, 1), (13, 5, 13), C["silver"])
    v[2:12, 0:5, 2:12] = 0
    x, y, z = _grid(v)
    ring = (v > 0) & (y == 4)
    v[ring & ((x + z) % 2 == 1)] = 0  # battlements
    for cx, cz in ((0, 0), (11, 0), (0, 11), (11, 11)):
        _box(v, (cx, 0, cz), (cx + 3, 7, cz + 3), C["white"])
        v[cx + 1, 0:6, cz + 1] = 0
        v[cx + 1, 6, cz + 1] = C["red"]
        v[cx:cx + 3:2, 7, cz:cz + 3:2] = C["white"]
    _box(v, (6, 0, 12), (8, 3, 13), C["brown"])  # gate
    v[6:8, 3, 12] = C["grey"]
    _box(v, (6, 5, 12), (7, 9, 13), C["brown"])  # flag pole over the gate
    v[7, 7:9, 12] = C["blue"]
    v[8, 7:9, 12] = C["blue"]
    return v


def balloon() -> np.ndarray:
    v = _new(11, 16, 11)
    x, y, z = _grid(v)
    d = (x - 5) ** 2 + ((y - 10) * 0.95) ** 2 + (z - 5) ** 2
    shell = (d <= 5.4 ** 2) & (d > 4.3 ** 2) & (y >= 6)
    stripe = np.floor((np.arctan2(z - 5, x - 5) + np.pi) / (np.pi / 4)).astype(int) % 4
    colours = np.array([C["red"], C["yellow"], C["blue"], C["white"]], np.uint8)
    v[shell] = colours[stripe[shell]]
    v[(d <= 5.4 ** 2) & (y == 6)] = C["red"]
    _box(v, (4, 0, 4), (7, 2, 7), C["brown"])  # basket
    v[5, 1, 5] = 0
    for cx, cz in ((4, 4), (6, 4), (4, 6), (6, 6)):  # ropes
        v[cx, 2:5, cz] = C["tan"]
    v[4:7, 5, 4:7] = C["tan"]
    v[4:7, 5, 5] = v[5, 5, 4:7] = C["tan"]
    return v


def robot() -> np.ndarray:
    v = _new(10, 15, 5)
    for lx in (2, 6):  # legs and feet
        _box(v, (lx, 0, 0), (lx + 2, 1, 5), C["grey"])
        _box(v, (lx, 1, 1), (lx + 2, 5, 3), C["silver"])
    _box(v, (1, 5, 0), (9, 11, 4), C["blue"])  # body
    v[2:8, 6:10, 1:3] = 0
    _box(v, (3, 7, 4), (7, 9, 5), C["silver"])  # chest panel with three lights
    v[3, 8, 4], v[4, 8, 4], v[5, 8, 4] = C["red"], C["yellow"], C["lime"]
    for ax in (0, 9):  # arms
        _box(v, (ax, 6, 1), (ax + 1, 11, 3), C["silver"])
        v[ax, 5, 1:3] = C["grey"]
    _box(v, (3, 11, 1), (7, 14, 4), C["silver"])  # head
    v[4, 12, 3] = v[5, 12, 3] = C["sky"]  # eyes
    v[5, 14, 2] = C["red"]  # antenna light
    return v


# id, name, tier, maker. Ordered within each tier from easiest.
CATALOGUE = [
    ("crate", "Crate", 0, crate), ("mushroom", "Mushroom", 0, mushroom), ("tree", "Tree", 0, tree),
    ("duck", "Duck", 0, duck),
    ("boat", "Boat", 1, boat), ("rocket", "Rocket", 1, rocket), ("windmill", "Windmill", 1, windmill),
    ("house", "House", 1, house),
    ("lighthouse", "Lighthouse", 2, lighthouse), ("robot", "Robot", 2, robot), ("balloon", "Balloon", 2, balloon),
    ("castle", "Castle", 2, castle),
]
LARGEST = (8, 12, 16)  # the largest side a tier allows


def placed(v: np.ndarray) -> np.ndarray:
    """v in the middle of the bench floor: a (SIDE, height, SIDE) array."""
    w, h, d = v.shape
    out = np.zeros((SIDE, h, SIDE), np.uint8)
    x0, z0 = (SIDE - w) // 2, (SIDE - d) // 2
    out[x0:x0 + w, :, z0:z0 + d] = v
    return out


def par_seconds(blocks: int) -> int:
    """Seconds for 3 stars, in steps of 10."""
    return int(round((20 + blocks * SECONDS_A_BLOCK) / 10.0)) * 10


def _chunk(cid: bytes, body: bytes, children: bytes = b"") -> bytes:
    return struct.pack("<4sii", cid, len(body), len(children)) + body + children


def vox_bytes(cells: np.ndarray) -> bytes:
    """A MagicaVoxel file of one model (no scene graph) holding cells
    (x, y up, z to the front): file x is x, file y is SIDE - 1 - z (away
    from the viewer), file z is y. The model keeps its whole box, empty
    margins included, so the blueprint lands where it is drawn."""
    w, h, d = cells.shape
    xs, ys, zs = np.nonzero(cells)
    xyzi = struct.pack("<i", len(xs)) + b"".join(
        struct.pack("<4B", int(x), int(d - 1 - z), int(y), int(cells[x, y, z])) for x, y, z in zip(xs, ys, zs))
    rgba = bytearray()
    for i in range(256):
        if i < len(COLOURS):
            rgba += bytes(int(COLOURS[i][k:k + 2], 16) for k in (1, 3, 5)) + b"\xff"
        else:
            rgba += b"\x80\x80\x80\xff"
    body = (_chunk(b"SIZE", struct.pack("<3i", w, d, h)) + _chunk(b"XYZI", xyzi) + _chunk(b"RGBA", bytes(rgba)))
    return b"VOX " + struct.pack("<i", 150) + _chunk(b"MAIN", b"", body)


def catalogue() -> list[dict]:
    """Every blueprint: its id, name, tier, cells (placed on the bench),
    block count and par."""
    out = []
    for bid, name, tier, make in CATALOGUE:
        v = make()
        if max(v.shape) > LARGEST[tier]:
            raise ValueError(f"{bid}: {v.shape} is bigger than a {TIERS[tier][0]} blueprint ({LARGEST[tier]})")
        cells = placed(v)
        blocks = int(np.count_nonzero(cells))
        out.append({"id": bid, "name": name, "tier": tier, "cells": cells, "blocks": blocks,
                    "par": par_seconds(blocks), "size": [int(s) for s in v.shape]})
    return out


def data(entries: list[dict]) -> dict:
    """logic/blueprints.json: what the rules read (data.bp)."""
    return {
        "order": [e["id"] for e in entries],
        "tiers": [{"name": n, "stars": s} for n, s in TIERS],
        "by_id": {e["id"]: {"name": e["name"], "tier": e["tier"], "blocks": e["blocks"], "par": e["par"],
                            "file": f"blueprints/{e['id']}.vox", "next": entries[(i + 1) % len(entries)]["id"]}
                  for i, e in enumerate(entries)},
    }


def files() -> dict[str, bytes]:
    entries = catalogue()
    out = {f"blueprints/{e['id']}.vox": vox_bytes(e["cells"]) for e in entries}
    out["logic/blueprints.json"] = (json.dumps(data(entries), indent=2) + "\n").encode()
    return out


if __name__ == "__main__":
    folder = Path(sys.argv[1] if len(sys.argv) > 1 else "blueprints")
    folder.mkdir(parents=True, exist_ok=True)
    for e in catalogue():
        (folder / f"{e['id']}.vox").write_bytes(vox_bytes(e["cells"]))
        print(f"{e['id']:<11} {e['name']:<11} tier {e['tier']}  size {e['size']}  {e['blocks']:>4} blocks  "
              f"par {e['par']} s")
