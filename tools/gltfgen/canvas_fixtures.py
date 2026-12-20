#!/usr/bin/env python3
"""Golden fixtures for the app's build-canvas mesher (0.4.0 M20-C).

The app meshes build canvases in C++ (client/native/core/src/canvas.cpp),
a port of the voxel kit's greedy mesher (voxmesh.mesh_grid) so a canvas
looks like the scene around it. This writes what the kit makes of a few
canvases, and the Catch2 tests mesh the same cells and compare:

    canvas_mesh.json   cases: size, voxel, sRGB palette, cells (RLE as the
                       room sends them) and the kit's triangles, each
                       vertex (x, y, z, nx, ny, nz, r, g, b, u, v), rotated
                       so its smallest vertex comes first (winding kept)
                       and sorted
    canvas_hut.vox     a small blueprint written by the kit's .vox writer,
                       with its cells in canvas axes in canvas_mesh.json

The files are small and committed (the core tests run without the asset
build); tools/gltfgen/tests/test_canvas_fixtures.py fails when they are
out of date. Regenerate with:

    python3 tools/gltfgen/canvas_fixtures.py

With --space it writes the canvas test space instead (generated, never
committed; `build.py assets` runs it): client/tests/fixtures/canvas/yard,
30 canvases of 16 x 8 x 16 blocks whose starting builds are about as
detailed as the room allows (6000 faces), for pictures (`build.py shots
client/tests/fixtures/canvas/yard`) and the frame time check of device
session 1 (`wsd serve --dir client/tests/fixtures/canvas`).
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))

from gltfgen import r  # noqa: E402
from spacegen import SpaceScene, write_space  # noqa: E402
from voxel import Palette, VoxelGrid, hash3, noise  # noqa: E402
from voxmesh import mesh_grid  # noqa: E402
from voxspace import write_vox_world  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "client" / "native" / "core" / "tests" / "testdata"
SPACE_OUT = ROOT / "client" / "tests" / "fixtures" / "canvas"
BLOCK = 8  # the app meshes 8-cell regions; fixtures stay one region tall

COLOURS = ["#d9cfb8", "#8a5a3c", "#4f7f4a", "#c4483e", "#3e6fa8", "#f2c84b", "#2b2b33"]


def encode_cells(cells: bytes) -> bytes:
    """(run length - 1, colour) pairs, as server/internal/logic EncodeCells."""
    out = bytearray()
    i = 0
    while i < len(cells):
        c, n = cells[i], 1
        while i + n < len(cells) and cells[i + n] == c and n < 256:
            n += 1
        out += bytes((n - 1, c))
        i += n
    return bytes(out)


def canvas_bytes(v: np.ndarray) -> bytes:
    """Cells in the room's order: x + size_x * (z + size_z * y)."""
    return v.transpose(1, 2, 0).tobytes()


def hut(sx: int = 6, sy: int = 5, sz: int = 6) -> np.ndarray:
    v = np.zeros((sx, sy, sz), np.uint8)
    v[:, 0, :] = 1  # floor
    v[0, 1:4, :] = v[-1, 1:4, :] = 2  # walls
    v[:, 1:4, 0] = v[:, 1:4, -1] = 2
    v[2:4, 1:3, 0] = 0  # door
    v[0, 2, 2:4] = 0  # window
    for y in range(2):  # stepped roof
        v[y:sx - y, 4, y:sz - y] = 4
    v[2, 1, 2] = 6  # a lamp inside
    return v


def noisy(sx: int, sy: int, sz: int, seed: int, fill: float) -> np.ndarray:
    x, y, z = np.meshgrid(np.arange(sx), np.arange(sy), np.arange(sz), indexing="ij")
    h = hash3(x, y, z, seed) / 65536.0
    keep = h < fill * (1.0 - y / (sy + 1))  # sparser upwards: overhangs and holes
    colour = 1 + (hash3(x, y, z, seed + 1) * 3 // 65536).astype(np.uint8)  # a few colours: some merging
    return np.where(keep, colour, 0).astype(np.uint8)


def cases() -> list[tuple[str, np.ndarray, float]]:
    slab = np.zeros((12, 2, 10), np.uint8)  # wider than a region: quads stop at x 8
    slab[:, 0, :] = 3
    slab[3:9, 1, 2:7] = 5
    return [
        ("single", np.ones((1, 1, 1), np.uint8) * 2, 0.25),
        ("hut", hut(), 0.25),
        ("slab", slab, 0.125),
        ("noise", noisy(5, 5, 5, 11, 0.6), 0.25),
    ]


def palette() -> Palette:
    p = Palette()
    for i, hexc in enumerate(COLOURS):
        p.add(f"c{i + 1}", hexc)
    return p


def triangles(v: np.ndarray, voxel: float) -> list[list[float]]:
    pal = palette()
    sx, sy, sz = v.shape
    grid = VoxelGrid((0, 0, 0), (sx * voxel, sy * voxel, sz * voxel), voxel, pal)
    grid.v[:] = v
    out = []
    for kinds in mesh_grid(grid, chunk=BLOCK * voxel).values():
        for mesh in kinds.values():
            for t in range(0, len(mesh.idx), 3):
                verts = [tuple(mesh.pos[i]) + tuple(mesh.nrm[i]) + tuple(mesh.col[i]) + tuple(mesh.uv[i])
                         for i in mesh.idx[t:t + 3]]
                k = verts.index(min(verts))
                verts = verts[k:] + verts[:k]
                out.append([r(x) for vert in verts for x in vert])
    out.sort()
    return out


def build() -> dict[str, bytes]:
    doc = {"palette": COLOURS, "block": BLOCK, "cases": []}
    for name, v, voxel in cases():
        assert v.shape[1] <= BLOCK, name
        doc["cases"].append({
            "name": name,
            "size": list(v.shape),
            "voxel": voxel,
            "cells": encode_cells(canvas_bytes(v)).hex(),
            "triangles": triangles(v, voxel),
        })
    # The hut as a blueprint: canvas (x, y, z) is file (x, sz - 1 - z, y).
    v = hut()
    file_cubes = np.ascontiguousarray(v.transpose(0, 2, 1)[:, ::-1, :])
    rgba = [tuple(int(h[i:i + 2], 16) for i in (1, 3, 5)) + (255,) for h in COLOURS]
    vox = write_vox_world(file_cubes, (-2, 5, 0), rgba)
    doc["hut_vox"] = {"size": list(v.shape), "cells": encode_cells(canvas_bytes(v)).hex()}
    text = json.dumps(doc, separators=(",", ":"), sort_keys=True) + "\n"
    return {"canvas_mesh.json": text.encode(), "canvas_hut.vox": vox}


# --- the canvas test space -------------------------------------------------

YARD_SIZE = (16, 8, 16)
YARD_VOXEL = 0.25
YARD_GAP = 6.0
YARD_COUNT = 30
MAX_FACES = 6000  # the room's cap on one canvas (server/internal/logic MaxCanvasFaces)


def faces(v: np.ndarray) -> int:
    """Visible faces as the room counts them (one per open side of a block)."""
    solid = v != 0
    n = 0
    for axis in range(3):
        for step in (1, -1):
            nb = np.roll(solid, -step, axis)
            edge = [slice(None)] * 3
            edge[axis] = -1 if step > 0 else 0
            nb[tuple(edge)] = False
            n += int((solid & ~nb).sum())
    return n


def checker(sx: int, sy: int, sz: int) -> np.ndarray:
    x, y, z = np.meshgrid(np.arange(sx), np.arange(sy), np.arange(sz), indexing="ij")
    return np.where((x + y + z) % 2 == 0, 1 + (x + z) % 3, 0).astype(np.uint8)


def castle(sx: int, sy: int, sz: int) -> np.ndarray:
    v = np.zeros((sx, sy, sz), np.uint8)
    v[:, 0, :] = 4
    for y in range(1, sy - 1):
        v[0, y, :] = v[-1, y, :] = v[:, y, 0] = v[:, y, -1] = 2 + (y % 2)
    v[::2, sy - 1, 0] = v[::2, sy - 1, -1] = v[0, sy - 1, ::2] = v[-1, sy - 1, ::2] = 3  # crenellations
    v[2:sx - 2:3, 2:sy - 2:2, 0] = 0  # windows
    v[2:sx - 2:3, 2:sy - 2:2, -1] = 0
    v[sx // 2 - 1:sx // 2 + 1, 1:4, 0] = 0  # door
    return v


def yard_build(i: int) -> np.ndarray:
    sx, sy, sz = YARD_SIZE
    kind = i % 3
    if kind == 0:
        v = checker(sx, sy, sz)
        v[:, -1, :] = 0  # every block alone: 7 layers keep it under the cap
    elif kind == 1:
        v = castle(sx, sy, sz)
    else:
        v = noisy(sx, sy, sz, 100 + i, 0.6)
    assert faces(v) <= MAX_FACES, (i, faces(v))
    return v


def yard(out: Path) -> int:
    p = Palette()
    for name, hexc in (("grass", "#5b8c3a"), ("grass2", "#4f7f33"), ("path", "#b9a98a"), ("stone", "#8a8a8f")):
        p.add(name, hexc)
    w, d = 6 * YARD_GAP + 8, 5 * YARD_GAP + 8
    ground = VoxelGrid((-w / 2, -0.5, -d / 2), (w / 2, 0.5, d / 2), 0.5, p)
    ground.box((-w / 2, -0.5, -d / 2), (w / 2, 0, d / 2), noise([p["grass"], p["grass2"]], [3, 2], seed=4, cell=2))
    s = SpaceScene("canvas yard", {})
    rgba = [tuple(int(h[i:i + 2], 16) for i in (1, 3, 5)) + (255,) for h in COLOURS]
    canvases = {}
    sx, sy, sz = YARD_SIZE
    for i in range(YARD_COUNT):
        at = ((i % 6) * YARD_GAP - 2.5 * YARD_GAP - sx * YARD_VOXEL / 2, 0.0,
              (i // 6) * YARD_GAP - 2 * YARD_GAP - sz * YARD_VOXEL / 2)
        lo, hi = (at[0] - 0.5, at[2] - 0.5), (at[0] + sx * YARD_VOXEL + 0.5, at[2] + sz * YARD_VOXEL + 0.5)
        ground.box((lo[0], -0.5, lo[1]), (hi[0], 0, hi[1]), "path")  # a plinth under each bench
        v = yard_build(i)
        name = f"bench{i + 1:02d}"
        file_cubes = np.ascontiguousarray(v.transpose(0, 2, 1)[:, ::-1, :])
        s.logic_files[f"canvases/{name}.vox"] = write_vox_world(file_cubes, (0, 0, 0), rgba)
        canvases[name] = {"at": [r(at[0]), 0, r(at[2])], "size": list(YARD_SIZE), "voxel": YARD_VOXEL,
                          "palette": "blocks", "initial": f"canvases/{name}.vox", "builders": "everyone",
                          "prompt": "Build"}
    s.logic["palettes"] = {"blocks": COLOURS}
    s.logic["canvases"] = canvases
    s.add_voxels("ground", ground)
    s.col_box("ground", (0, -0.25, 0), (w, 0.5, d))
    s.spawn("start", "Start", (0, 0, d / 2 - 2), 0)
    s.view("overview", (0, 14, d / 2 + 6), (0, 0, 0), fov=60)
    s.view("bench", (-12, 2.2, -8.5), (-15, 0.8, -12), fov=60)
    manifest = {"title": "Canvas test yard", "spawn": "start", "environment": {"edges": "crisp"}}
    return write_space(s, out / "yard", manifest, (1, 60_000), generator="webspace canvas fixtures")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", type=Path, default=None)
    ap.add_argument("--space", action="store_true", help="write the canvas test space instead")
    args = ap.parse_args()
    if args.space:
        return yard(args.out or SPACE_OUT)
    args.out = args.out or OUT
    args.out.mkdir(parents=True, exist_ok=True)
    for name, data in build().items():
        (args.out / name).write_bytes(data)
        print(f"wrote {args.out / name} ({len(data)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
