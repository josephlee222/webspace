#!/usr/bin/env python3
"""Generate the 3 x 3 test city (0.4.0 M24-A): a space streamed in two
rings of districts, for the app's streaming tests.

    city3/    a space folder (scene.glb, space.json, districts/*.glb):
              nine 64 m near districts (0.5 m cubes, load 60 m, free 90 m),
              each standing in for a mid-ring tile of the same ground in
              2 m cubes (load 350 m, free 420 m) that it covers. The base
              scene is only the ground collider, a spawn pad and the spawn.

Every district has its own colour, so a picture shows which ring draws
where. The files are generated, never committed: tools/build.py assets
writes them to client/tests/fixtures/districts (which has a .gdignore, so
Godot does not import them). The districts build in parallel processes
(spacegen.build_districts), like a real city's.

    python3 tools/gltfgen/district_fixtures.py [--out DIR]
"""

from __future__ import annotations

import argparse
import functools
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from spacegen import SpaceScene, write_space  # noqa: E402
from voxel import Palette, VoxelGrid, noise  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "client" / "tests" / "fixtures" / "districts"
SIDE = 3
TILE = 64.0
HALF_CITY = SIDE * TILE / 2
NEAR = (60.0, 90.0)
MID = (350.0, 420.0)
HUES = ["#d04848", "#d08a48", "#c8c040", "#5cc048", "#48c0a0", "#4890d0", "#6858d0", "#b048d0", "#d04890"]


def tile_lo(i: int, j: int) -> tuple[float, float]:
    return -HALF_CITY + i * TILE, -HALF_CITY + j * TILE


def towers(i: int, j: int) -> list[tuple[float, float, float, float, float]]:
    """(x0, z0, x1, z1, height) of the tile's towers, the same for both rings."""
    rng = random.Random(1000 + i * SIDE + j)
    x0, z0 = tile_lo(i, j)
    out = []
    for bx in range(3):
        for bz in range(3):
            if rng.random() < 0.25:
                continue
            cx, cz = x0 + 12 + bx * 20, z0 + 12 + bz * 20
            w, d = rng.choice((8, 10, 12)), rng.choice((8, 10, 12))
            out.append((cx - w / 2, cz - d / 2, cx + w / 2, cz + d / 2, float(rng.choice((12, 20, 28, 40)))))
    return out


def palette(i: int, j: int) -> Palette:
    p = Palette()
    p.add("street", "#2a2c34")
    p.add("street2", "#30323b")
    p.add("wall", HUES[i * SIDE + j])
    p.add("wall2", "#e8e8f0")
    return p


class TileScene(SpaceScene):
    """One tile of the city: near (fine cubes) or mid (coarse stand-in)."""

    def __init__(self, i: int, j: int, voxel: float) -> None:
        super().__init__(f"city3 {'near' if voxel < 1 else 'mid'} {i}_{j}", {})
        self.i, self.j, self.voxel = i, j, voxel

    def build(self) -> None:
        p = palette(self.i, self.j)
        x0, z0 = tile_lo(self.i, self.j)
        top = max(h for *_, h in towers(self.i, self.j)) if towers(self.i, self.j) else 4.0
        g = VoxelGrid((x0, -self.voxel, z0), (x0 + TILE, top, z0 + TILE), self.voxel, p)
        g.box((x0, -self.voxel, z0), (x0 + TILE, 0, z0 + TILE),
              noise([p["street"], p["street2"]], seed=self.i * 7 + self.j, cell=4))
        for tx0, tz0, tx1, tz1, h in towers(self.i, self.j):
            if self.voxel < 1:  # near: window bands, so the ring is heavy the way a city is
                g.box((tx0, 0, tz0), (tx1, h, tz1), noise([p["wall"], p["wall2"]], [5, 1], seed=int(tx0 * 3 + tz0), cell=1))
            else:
                g.box((tx0, 0, tz0), (tx1, h, tz1), "wall")
            if self.voxel < 1:
                self.col_box(f"tower_{int(tx0)}_{int(tz0)}", ((tx0 + tx1) / 2, h / 2, (tz0 + tz1) / 2),
                             (tx1 - tx0, h, tz1 - tz0))
        # A stand-in is drawn far away and whole: one mesh chunk per tile
        # keeps the mid ring to one draw call a tile.
        self.add_voxels("tile", g, chunk=16.0 if self.voxel < 1 else TILE)


def near_id(i: int, j: int) -> str:
    return f"near_{i}_{j}"


def mid_id(i: int, j: int) -> str:
    return f"mid_{i}_{j}"


def city() -> SpaceScene:
    s = SpaceScene("city3", {})
    pad = VoxelGrid((-1, 0, -1), (1, 0.25, 1), 0.25, palette(1, 1))
    pad.box((-1, 0, -1), (1, 0.25, 1), "wall2")
    s.add_voxels("pad", pad)
    s.col_box("ground", (0, -0.5, 0), (SIDE * TILE, 1.0, SIDE * TILE))
    s.spawn("start", "Start", (0, 0.25, 0), 0)
    s.view("over", (-HALF_CITY - 40, 60, -HALF_CITY - 40), (0, 0, 0), fov=60)
    for i in range(SIDE):
        for j in range(SIDE):
            s.district(mid_id(i, j), functools.partial(TileScene, i, j, 2.0), *MID)
            s.district(near_id(i, j), functools.partial(TileScene, i, j, 0.5), *NEAR, covers=[mid_id(i, j)])
    return s


def manifest() -> dict:
    return {"title": "District test city", "spawn": "start",
            "environment": {"skybox": {"preset": "day"}, "fog": {"color": "#c8d4e0", "density": 0.002}}}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", type=Path, default=OUT)
    args = ap.parse_args()
    folder = args.out / "city3"
    folder.mkdir(parents=True, exist_ok=True)
    return write_space(city(), folder, manifest(), (1, 1000), generator="webspace district fixtures")


if __name__ == "__main__":
    sys.exit(main())
