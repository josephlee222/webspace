#!/usr/bin/env python3
"""Generate the "city" sample space (build plan M5.8).

Writes samples/city/scene.glb, chunk_<x>_<z>.glb (12 chunks) and space.json.
Standard library only and byte-identical on every OS, like the other
generators, but much bigger, so `build.py assets` skips it unless asked
(`build.py assets --city`). Pack it for delivery with `build.py pack
samples/city`.

    python3 samples/city/generate.py           # write the files
    python3 samples/city/generate.py --check   # fail if space.json is stale

Gate M5 walks through it: it is made to be heavy the way a real city is, so
chunk streaming, the quality manager and the memory budget are tested on
something that does not fit on a phone all at once.

Layout (metres, glTF +Y up): a 4 x 3 grid of 96 m chunks centred on the
origin (384 m x 288 m). Each chunk holds 2 x 2 city blocks: a 36 m lot with
a sidewalk and four towers, separated by 12 m streets with lamps and trees.
Every chunk has its own facade, asphalt and concrete textures (2048 px), as
a real city would. The base scene is only the ground, the spawn points and a
portal home, so people have somewhere to stand while chunks stream in.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from gltfgen import box, cylinder, png_rgb, r, sphere  # noqa: E402
from spacegen import SpaceScene  # noqa: E402

HERE = Path(__file__).resolve().parent

CHUNKS_X, CHUNKS_Z = 4, 3
CHUNK = 96.0
BLOCK = 48.0  # lot + street
LOT = 36.0
STREET = BLOCK - LOT
FLOOR = 3.5
MIN_FLOORS, MAX_FLOORS = 3, 16
TEX = 2048
# Per chunk; each chunk is held to the mobile budget on its own.
CHUNK_TRI_MIN, CHUNK_TRI_MAX = 20_000, 150_000
X0 = -CHUNKS_X * CHUNK / 2
Z0 = -CHUNKS_Z * CHUNK / 2


# --- textures ---------------------------------------------------------------
# Built a row at a time from bytes and big-int XOR (both run in C), so a 2048 px
# texture takes well under a second in plain Python. random.Random(seed) gives
# the same bytes on every OS.


def _noise(rng: random.Random, n: int, bits: int) -> int:
    mask = (1 << bits) - 1
    table = bytes(b & mask for b in range(256))
    return int.from_bytes(rng.randbytes(n).translate(table), "big")


def texture_facade(seed: int) -> bytes:
    """4 x 4 window cells (one per 3.5 m x 3.5 m of wall), each window its own
    tint, over a wall colour, with fine noise."""
    rng = random.Random(seed)
    wall = (rng.randrange(120, 200), rng.randrange(100, 170), rng.randrange(80, 150))
    cell = TEX // 4
    frame = bytes((40, 40, 45))
    rows = []
    for floor in range(4):
        glass = []
        for _ in range(4):
            g = rng.randrange(30, 90)
            glass.append(bytes((g, g + rng.randrange(10, 40), g + rng.randrange(30, 80))))
        wall_row = bytes(wall) * TEX
        win_row = b"".join(
            bytes(wall) * (cell * 3 // 16) + frame * 6 + glass[i] * (cell * 10 // 16 - 12) + frame * 6
            + bytes(wall) * (cell - cell * 3 // 16 - cell * 10 // 16)
            for i in range(4)
        )
        for y in range(cell):
            rows.append(win_row if cell * 7 // 32 <= y < cell * 25 // 32 else wall_row)
    img = int.from_bytes(b"".join(rows), "big") ^ _noise(rng, TEX * TEX * 3, 4)
    return png_rgb(TEX, TEX, img.to_bytes(TEX * TEX * 3, "big"))


def texture_asphalt(seed: int) -> bytes:
    """Dark asphalt (one texture per 8 m) with coarse noise and a dashed line."""
    rng = random.Random(seed)
    base = rng.randrange(45, 70)
    plain = bytes((base, base, base + 3)) * TEX
    line_w = TEX // 64
    lined = bytes((base, base, base + 3)) * (TEX // 2 - line_w // 2) + bytes((220, 215, 190)) * line_w + \
        bytes((base, base, base + 3)) * (TEX - (TEX // 2 - line_w // 2) - line_w)
    rows = [lined if (y // (TEX // 4)) % 2 == 0 else plain for y in range(TEX)]
    img = int.from_bytes(b"".join(rows), "big") ^ _noise(rng, TEX * TEX * 3, 5)
    return png_rgb(TEX, TEX, img.to_bytes(TEX * TEX * 3, "big"))


def texture_concrete(seed: int) -> bytes:
    """Light concrete slabs (one texture per 4 m) with joints."""
    rng = random.Random(seed)
    c = rng.randrange(160, 200)
    joint = bytes((c - 50, c - 50, c - 50))
    slab = (bytes((c, c, c - 5)) * (TEX // 4 - 8) + joint * 8) * 4
    rows = [joint * TEX if y % (TEX // 4) >= TEX // 4 - 8 else slab for y in range(TEX)]
    img = int.from_bytes(b"".join(rows), "big") ^ _noise(rng, TEX * TEX * 3, 5)
    return png_rgb(TEX, TEX, img.to_bytes(TEX * TEX * 3, "big"))


# --- scenes -----------------------------------------------------------------


def chunk_origin(cx: int, cz: int) -> tuple[float, float]:
    return X0 + cx * CHUNK, Z0 + cz * CHUNK


class CityChunk(SpaceScene):
    def __init__(self, cx: int, cz: int) -> None:
        self.cx, self.cz = cx, cz
        self.seed = 1000 + cz * CHUNKS_X + cx
        super().__init__(
            f"city_{cx}_{cz}",
            {
                "facade": ((1, 1, 1, 1), 0.0, 0.85, "facade", None),
                "asphalt": ((1, 1, 1, 1), 0.0, 0.95, "asphalt", None),
                "concrete": ((1, 1, 1, 1), 0.0, 0.9, "concrete", None),
                "metal": ((0.25, 0.26, 0.28, 1), 0.8, 0.4, None, None),
                "lamp": ((1, 0.95, 0.8, 1), 0.0, 0.5, None, (1.0, 0.9, 0.6)),
                "bark": ((0.35, 0.25, 0.18, 1), 0.0, 0.9, None, None),
                "leaves": ((0.25, 0.45, 0.2, 1), 0.0, 0.8, None, None),
            },
            {
                "facade": texture_facade(self.seed),
                "asphalt": texture_asphalt(self.seed + 50),
                "concrete": texture_concrete(self.seed + 100),
            },
        )
        self.top = 0.0  # tallest point, for the chunk's bounds

    def build(self) -> None:
        rng = random.Random(self.seed)
        ox, oz = chunk_origin(self.cx, self.cz)
        # Street surface over the whole chunk, just above the base ground.
        box(self.meshes["asphalt"], (ox + CHUNK / 2, 0.01, oz + CHUNK / 2), (CHUNK, 0.02, CHUNK), uv_scale=1 / 8)
        for bx in range(2):
            for bz in range(2):
                cx = ox + bx * BLOCK + BLOCK / 2
                cz = oz + bz * BLOCK + BLOCK / 2
                self._block(rng, f"{bx}{bz}", cx, cz)
                self._street_props(rng, f"{bx}{bz}", cx, cz)

    def _block(self, rng: random.Random, tag: str, cx: float, cz: float) -> None:
        box(self.meshes["concrete"], (cx, 0.075, cz), (LOT, 0.15, LOT), uv_scale=1 / 4)
        self.col_box(f"lot_{tag}", (cx, 0.075, cz), (LOT, 0.15, LOT))
        for i in range(2):
            for k in range(2):
                w = rng.uniform(11.0, 15.0)
                d = rng.uniform(11.0, 15.0)
                floors = rng.randrange(MIN_FLOORS, MAX_FLOORS + 1)
                h = floors * FLOOR
                x = cx + (i - 0.5) * LOT / 2
                z = cz + (k - 0.5) * LOT / 2
                self._tower(f"{tag}{i}{k}", x, z, w, d, floors)
                self.col_box(f"tower_{tag}{i}{k}", (x, 0.15 + h / 2, z), (w, h, d))
                self.top = max(self.top, 0.15 + h + 1.0)

    def _tower(self, tag: str, x: float, z: float, w: float, d: float, floors: int) -> None:
        base = 0.15
        h = floors * FLOOR
        box(self.meshes["facade"], (x, base + h / 2, z), (w, h, d), uv_scale=1 / 14)
        box(self.meshes["concrete"], (x, base + h + 0.3, z), (w + 0.6, 0.6, d + 0.6), uv_scale=1 / 4)
        # Window sills: geometry a real building has, and what makes the
        # chunk's triangle count realistic.
        for f in range(1, floors):
            y = base + f * FLOOR + 0.6
            for side in range(4):
                along = w if side < 2 else d
                n = max(1, int(along // FLOOR))
                for j in range(n):
                    t = (j + 0.5) * along / n - along / 2
                    if side == 0:
                        p, s = (x + t, y, z + d / 2 + 0.12), (1.8, 0.12, 0.25)
                    elif side == 1:
                        p, s = (x + t, y, z - d / 2 - 0.12), (1.8, 0.12, 0.25)
                    elif side == 2:
                        p, s = (x + w / 2 + 0.12, y, z + t), (0.25, 0.12, 1.8)
                    else:
                        p, s = (x - w / 2 - 0.12, y, z + t), (0.25, 0.12, 1.8)
                    box(self.meshes["concrete"], p, s, uv_scale=1 / 4)

    def _street_props(self, rng: random.Random, tag: str, cx: float, cz: float) -> None:
        edge = LOT / 2 + 0.8
        for n, (dx, dz) in enumerate(((-1, -1), (1, -1), (-1, 1), (1, 1))):
            # A lamp at each corner of the lot.
            lx, lz = cx + dx * edge, cz + dz * edge
            cylinder(self.meshes["metal"], (lx, 0.15, lz), 0.12, 6.0, 12)
            sphere(self.meshes["lamp"], (lx, 6.3, lz), 0.35, 12, 8)
            self.col_cyl(f"lamp_{tag}{n}", (lx, 0.15, lz), 0.15, 6.0)
            # A tree along each side.
            tx = cx + (dx * edge if n % 2 == 0 else rng.uniform(-8, 8))
            tz = cz + (dz * edge if n % 2 == 1 else rng.uniform(-8, 8))
            height = rng.uniform(3.5, 5.0)
            cylinder(self.meshes["bark"], (tx, 0.15, tz), 0.2, height, 8)
            sphere(self.meshes["leaves"], (tx, 0.15 + height + 1.2, tz), rng.uniform(1.6, 2.2), 16, 10)
            self.col_cyl(f"tree_{tag}{n}", (tx, 0.15, tz), 0.25, height)


class CityBase(SpaceScene):
    """Ground for the whole city, spawn points and the portal home."""

    def __init__(self) -> None:
        super().__init__("city", {"ground": ((0.3, 0.3, 0.32, 1), 0.0, 0.95, None, None)})

    def build(self) -> None:
        w, d = CHUNKS_X * CHUNK, CHUNKS_Z * CHUNK
        box(self.meshes["ground"], (0, -0.25, 0), (w, 0.5, d))
        self.col_box("ground", (0, -0.25, 0), (w, 0.5, d))
        # Streets run along the chunk and block edges; spawn on crossings.
        self.spawn("center", "City centre", (0, 0.05, 0), 0.0)
        self.spawn("west", "West end", (X0 + 6, 0.05, 0), -90.0)
        self.spawn("north", "North gate", (0, 0.05, Z0 + 6), 180.0)
        self.link("plaza_gate", "../plaza#gallery_door", (0, 0.05, -STREET), 0.0, "Back to the plaza")


def write(path: Path, data: bytes) -> dict:
    path.write_bytes(data)
    return {"url": path.name, "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}


def main() -> int:
    ap = argparse.ArgumentParser(description="Generate the city sample space")
    ap.add_argument("--check", action="store_true", help="fail if the committed space.json does not match")
    args = ap.parse_args()

    base = CityBase()
    base.build()
    manifest = {
        "format": "webspace/1",
        "title": "City",
        "description": "Sample space: twelve streamed city chunks, made heavy on purpose for Gate M5",
        "scene": write(HERE / "scene.glb", base.to_glb("webspace samples/city/generate.py")),
        "chunks": [],
        "spawn": "center",
        "environment": {"gravity": -9.81},
    }
    total_tris = base.triangles
    total_bytes = manifest["scene"]["bytes"]
    for cz in range(CHUNKS_Z):
        for cx in range(CHUNKS_X):
            ch = CityChunk(cx, cz)
            ch.build()
            if not CHUNK_TRI_MIN <= ch.triangles <= CHUNK_TRI_MAX:
                print(f"{ch.name}: {ch.triangles} triangles, outside {CHUNK_TRI_MIN}-{CHUNK_TRI_MAX}", file=sys.stderr)
                return 1
            ox, oz = chunk_origin(cx, cz)
            entry = {"id": f"{cx}_{cz}"}
            entry.update(write(HERE / f"chunk_{cx}_{cz}.glb", ch.to_glb("webspace samples/city/generate.py")))
            entry["bounds"] = [[r(ox), -0.5, r(oz)], [r(ox + CHUNK), r(ch.top), r(oz + CHUNK)]]
            manifest["chunks"].append(entry)
            total_tris += ch.triangles
            total_bytes += entry["bytes"]
            print(f"{ch.name}: {ch.triangles} triangles, {len(ch.colliders)} colliders, {entry['bytes']} bytes",
                  flush=True)

    text = json.dumps(manifest, indent=2) + "\n"
    target = HERE / "space.json"
    if args.check:
        if not target.exists() or target.read_text(encoding="utf-8") != text:
            print("city: space.json is stale; run samples/city/generate.py and commit it", file=sys.stderr)
            return 1
    else:
        target.write_text(text, encoding="utf-8", newline="\n")
    print(f"city: {len(manifest['chunks'])} chunks, {total_tris} triangles, {total_bytes} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
