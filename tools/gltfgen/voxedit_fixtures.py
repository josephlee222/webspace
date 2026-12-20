#!/usr/bin/env python3
"""Golden fixtures for the app's editor core (0.4.0 M23-A).

The in-app editor (client/native/core/src/voxedit.cpp, voxsource.cpp)
reads a voxel space source and saves it again, and a source the kit wrote
must come back byte for byte. This writes what the kit makes, and the
Catch2 tests load, save and compare:

    voxedit/wide/      a source whose layers cross the .vox format's
                       256-cube model limit, sit off the origin, start at
                       negative cubes and carry glow, neon, light and water
                       colours (voxspace.json + voxels/*.vox, by
                       voxspace.export_scene)
    voxedit/wide.json  per layer: its cube count and the kit's auto_boxes
                       colliders, in cubes from the layer's origin
    voxedit/format.json  documents as voxspace.dumps writes them: Python
                       float repr, escapes, short number lists, a list
                       look-alike inside a string

samples/starter (the new-space template) is tested the same way from the
repository. The files are small and committed (the core tests run without
the asset build); tools/gltfgen/tests/test_voxedit_fixtures.py fails when
they are out of date. Regenerate with:

    python3 tools/gltfgen/voxedit_fixtures.py
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np  # noqa: E402

from spacegen import SpaceScene  # noqa: E402
from voxel import AIR, Palette, VoxelGrid, noise, stripes  # noqa: E402
from voxspace import _grid_offsets, auto_boxes, dumps, export_scene, layer_origin, load  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "client" / "native" / "core" / "tests" / "testdata" / "voxedit"


def wide_scene() -> tuple[SpaceScene, dict, dict]:
    pal = Palette()
    stone = [pal.add(f"stone{i}", c) for i, c in enumerate(("#c9c2b4", "#b8b0a1", "#d6cfc1"))]
    moss = pal.add("moss", "#6f9a55")
    water = pal.add("water", "#4d9fd0", "water", flow=(0.2, -0.1))
    lamp = pal.add("lamp", "#ffe9b0", "glow", light={"energy": 2.0, "range": 6.0})
    sign = pal.add("sign", "#ff4fd8", "glow", neon={"anim": {"kind": "pulse", "speed": 1.5}, "spill": 2.0})
    plain = pal.add("plain_glow", "#80ffea", "glow")
    # 0.125 m cubes from x -20.0625 (off the cube lattice through the origin)
    # to 18: 304 cubes wide and 272 deep, so the kit cuts several models.
    g = VoxelGrid((-20.0625, -0.25, -17.0), (17.9375, 2.0, 17.0), 0.125, pal)
    g.box((-20.0625, -0.25, -17.0), (17.9375, -0.125, -16.0), stripes(stone, width=2, axis="x"))
    g.box((-20.0625, -0.25, 16.0), (17.9375, -0.125, 17.0), stripes(stone, width=2, axis="x"))
    g.box((-20.0625, -0.25, -16.0), (-19.0625, -0.125, 16.0), noise(stone, seed=4))
    g.box((16.9375, -0.25, -16.0), (17.9375, -0.125, 16.0), noise(stone, seed=5))
    for i, x in enumerate((-15.0, -7.5, 0.0, 7.5, 15.0)):
        for z in (-12.0, 0.0, 12.0):
            g.box((x, -0.125, z), (x + 0.5, 1.5 + 0.125 * i, z + 0.5), noise(stone, seed=i))
            g.box((x, 1.5 + 0.125 * i, z), (x + 0.5, 1.75 + 0.125 * i, z + 0.5), lamp if i % 2 else sign)
    g.box((-2.0, -0.25, -2.0), (2.0, -0.125, 2.0), water)
    g.box((-2.5, -0.125, -2.5), (2.5, 0.0, -2.0), moss)
    g.box((3.0, 0.0, 3.0), (3.25, 0.25, 3.25), plain)

    leaves = Palette()
    leaf = [leaves.add(f"leaf{i}", c) for i, c in enumerate(("#5f9e52", "#4f8c46"))]
    lv = VoxelGrid((-6.0, 1.0, -6.0), (6.0, 4.0, 6.0), 0.5, leaves)
    lv.ellipsoid((0.0, 2.5, 0.0), (5.0, 1.5, 5.0), noise(leaf, seed=7), holes=0.3, seed=7)

    scene = SpaceScene("wide", {})
    scene.add_voxels("ground", g)
    scene.add_voxels("foliage", lv)
    scene.spawn("start", "Start", (0.0, 0.0, 10.0))
    scene.view("start", (0.0, 1.7, 10.0), (0.0, 1.0, 0.0))
    manifest = {"title": "Wide fixture", "description": "Layers past the .vox model limit", "spawn": "start"}
    return scene, manifest, {"ground": g, "foliage": lv}


def format_docs() -> list[dict]:
    return [
        {"numbers": [1.0, 0.1, 1e-05, 1.5e16, 1e16, 1e22, 0.30000000000000004, -0.0, 123456.789, 2.5e-07],
         "ints": [0, -1, 2**53 + 1, 9007199254740993], "mixed": [1, 2.0, "three", None, True, False],
         "nested": [[1.0, 2.0], [3, [4.5, -6]], [], {}], "empty": {"list": [], "map": {}},
         "deep": {"a": {"b": {"c": [{"d": 1e100}]}}}},
        {"text": "tab\there \"quoted\" back\\slash new\nline \u0001 \u001f caf\u00e9 \u4e16\u754c \U0001f600",
         "looks_like_a_list": "[ 1, 2 ]", "brackets": ["[", "]", "[\n 1 ]"], "keys": {"\u00e9t\u00e9": 1, "": 2},
         "order": {"z": 1, "a": 2, "m": 3}},
        {"one": [7], "neg": [-1.5, -2e-05], "huge": 1.7976931348623157e308, "tiny": 5e-324, "small": 0.0001,
         "edge": [9999999999999998.0, 1e15, 123456789012345680.0, 0.00010000000000000002]},
    ]


def build() -> dict[str, bytes]:
    out: dict[str, bytes] = {}
    scene, manifest, grids = wide_scene()
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp) / "wide"
        export_scene(scene, manifest, folder, tri_max=200_000, collide={"ground": "auto"})
        load(folder)  # the source checks
        for path in sorted(folder.rglob("*")):
            if path.is_file():
                out["wide/" + path.relative_to(folder).as_posix()] = path.read_bytes()
    layers = {}
    for name, g in grids.items():
        origin = layer_origin(g.lo, g.voxel)
        off = _grid_offsets(g.lo, origin, g.voxel)
        see = [m == "water" for m in g.palette.material]
        occ = (g.v != AIR) & ~np.array(see, bool)[g.v]
        boxes = [[[a[k] + off[k] for k in range(3)], [b[k] + off[k] for k in range(3)]] for a, b in auto_boxes(occ)]
        layers[name] = {"cubes": int((g.v != AIR).sum()), "boxes": boxes}
    out["wide.json"] = (json.dumps(layers, separators=(",", ":"), sort_keys=True) + "\n").encode()
    out["format.json"] = (json.dumps({"cases": [dumps(d) for d in format_docs()]}, ensure_ascii=True,
                                     separators=(",", ":")) + "\n").encode()
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", type=Path, default=OUT)
    args = ap.parse_args()
    files = build()
    if args.out.exists():
        shutil.rmtree(args.out)
    for name, data in files.items():
        path = args.out / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        print(f"wrote {path} ({len(data)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
