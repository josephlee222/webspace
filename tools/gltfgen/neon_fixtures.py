#!/usr/bin/env python3
"""Generate the neon test corner (0.4.0 M20-A): a 16 m street corner at
night with every neon feature, for the app's neon tests and for pictures.

    corner/    a space folder (scene.glb, space.json, views.json): pink
               NOODLES sign (pulse, spill), cyan ARCADE sign (blink,
               spill), a purple scroll strip, an amber flickering bar, a
               blue hologram, a plain warm lamp to compare, a puddle, and
               walls and wet ground for the spill to light.

The files are generated, never committed: tools/build.py assets writes them
to client/tests/fixtures/neon (which has a .gdignore, so Godot does not
import them; tests load them like a downloaded space). Render it with
`python tools/build.py shots client/tests/fixtures/neon/corner`.

    python3 tools/gltfgen/neon_fixtures.py [--out DIR]
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from spacegen import SpaceScene, write_space  # noqa: E402
from voxel import Palette, VoxelGrid, noise  # noqa: E402
from voxfont import text_rows, text_width  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "client" / "tests" / "fixtures" / "neon"
V = 0.125  # sign lettering
S = 0.25  # street and walls


def palette() -> Palette:
    p = Palette()
    for name, hexc in (("asphalt", "#1b1d26"), ("asphalt2", "#20222c"), ("walk", "#2c2f3b"), ("curb", "#3a3d4c"),
                       ("wall", "#252a3d"), ("wall2", "#2d3249"), ("trim", "#3b4160"), ("board", "#11131c")):
        p.add(name, hexc)
    p.add("puddle", "#151a2a", "water")
    p.add("pink", "#ff2bd6", "glow", neon={"strength": 2.5, "spill": {"radius": 3, "strength": 1.2}, "anim": "pulse"})
    p.add("cyan", "#19f0ff", "glow", neon={"strength": 2.0, "spill": 3, "anim": {"kind": "blink", "speed": 1.2}})
    p.add("purple", "#a24bff", "glow", neon={"strength": 2.0, "spill": 2, "anim": {"kind": "scroll", "speed": 0.8}})
    p.add("amber", "#ffb020", "glow", neon={"strength": 1.6, "spill": 2, "anim": "flicker"})
    p.add("holo", "#3a7bff", "glow", neon={"strength": 1.5, "holo": True})
    p.add("lamp", "#fff0c8", "glow")
    return p


def sign(g: VoxelGrid, text: str, colour: str, at, plane: str = "xy") -> None:
    g.extrude(text_rows(text, mirror=True), {"#": colour}, at, plane=plane, depth=V)  # read from -z


def corner() -> SpaceScene:
    p = palette()
    street = VoxelGrid((-8, -0.5, -8), (8, 8, 8), S, p)
    street.box((-8, -0.5, -8), (8, 0, 8), noise([p["asphalt"], p["asphalt2"]], [3, 2], seed=3, cell=2))
    street.box((-8, 0, 2), (8, 0.25, 8), "walk")
    street.box((-8, 0, 2), (8, 0.25, 2.25), "curb")
    street.box((-3, -0.25, -3), (1, 0, -1), "puddle")
    street.box((-8, 0.25, 5), (8, 8, 6), noise([p["wall"], p["wall2"]], seed=5, cell=4))  # shop wall, facing -z
    street.box((-8, 0.25, -8), (-7, 8, 5), "wall")  # side wall, facing +x
    street.box((-8, 6, 4.75), (8, 6.25, 5), "trim")
    street.box((5, 0.25, 3), (5.5, 3, 3.5), "trim")  # lamp post
    street.box((4.75, 3, 2.75), (5.75, 3.25, 3.75), "lamp")
    signs = VoxelGrid((-8, 0, -8), (8, 8, 8), V, p)
    w = text_width("NOODLES") * V
    signs.box((-6.25, 3.75, 4.75), (-6 + w + 0.25, 5.0, 5.0), "board")
    sign(signs, "NOODLES", "pink", (-6, 4.0, 4.625))
    w = text_width("ARCADE") * V
    signs.box((1.25, 3.75, 4.75), (1.5 + w + 0.25, 5.0, 5.0), "board")
    sign(signs, "ARCADE", "cyan", (1.5, 4.0, 4.625))
    signs.box((-6, 2.5, 4.875), (6, 2.625, 5.0), "purple")  # scroll strip over the shop fronts
    signs.box((-7.0, 1.0, -4), (-6.875, 1.125, 2), "amber")  # flickering bar on the side wall
    signs.box((-1.5, 0.25, 2.5), (1.5, 2.5, 2.625), "holo")  # hologram ad on the pavement
    s = SpaceScene("neon corner", {})
    s.add_voxels("street", street)
    s.add_voxels("signs", signs)
    s.spawn("start", "Start", (0, 0, -6), 180)  # looking at the shop wall (+z)
    s.col_box("ground", (0, -0.25, 0), (16, 0.5, 16))
    s.view("street", (0, 1.7, -6.5), (0, 3.0, 4), fov=60)
    s.view("side", (4, 1.7, -3), (-7, 1.5, 0), fov=60)
    return s


def manifest() -> dict:
    return {
        "title": "Neon test corner",
        "spawn": "start",
        "environment": {
            "skybox": {"preset": "night", "time": {"hour": 23.5, "cycle_minutes": 0}},
            "fog": {"color": "#2a1c4c", "density": 0.02},
            "edges": "crisp",
        },
    }


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", type=Path, default=OUT)
    args = ap.parse_args()
    folder = args.out / "corner"
    folder.mkdir(parents=True, exist_ok=True)
    return write_space(corner(), folder, manifest(), (1, 60_000), generator="webspace neon fixtures")


if __name__ == "__main__":
    sys.exit(main())
