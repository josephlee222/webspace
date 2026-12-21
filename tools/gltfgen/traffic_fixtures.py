#!/usr/bin/env python3
"""Generate the traffic test town (0.4.0 M24-B gate): 400 cars on 12 lanes,
for the app's traffic tests.

    town12/   a space folder (scene.glb, space.json): a 160 m ground, eight
              street lanes (four loops round blocks, four back and forth),
              two loops of flying drones and two of boats-on-stilts high
              up, each lane two or three models, one with a blinking neon
              lamp. 400 cars in all.

The files are generated, never committed: tools/build.py assets writes them
to client/tests/fixtures/traffic (which has a .gdignore, so Godot does not
import them).

    python3 tools/gltfgen/traffic_fixtures.py [--out DIR]
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from spacegen import SpaceScene, write_space  # noqa: E402
from voxel import Palette, VoxelGrid  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "client" / "tests" / "fixtures" / "traffic"
HALF = 80.0
LANES = 12
CARS = 400
COLOURS = ["#ff4060", "#ffd030", "#30c0ff", "#e8e8f0", "#60ff90", "#c060ff"]


def car(colour: str, length: float, lamp: bool = False, wide: float = 1.0) -> VoxelGrid:
    """A small car, point (0, 0, 0) at its middle bottom, front at -Z."""
    p = Palette()
    p.add("body", colour)
    p.add("glass", "#20242c")
    p.add("lamp", "#ff40a0", "glow", neon={"anim": "blink", "strength": 1.5})
    hw, hl = wide / 2, length / 2
    g = VoxelGrid((-hw, 0, -hl), (hw, 1.0, hl), 0.25, p)
    g.box((-hw, 0, -hl), (hw, 0.5, hl), "body")
    g.box((-hw + 0.25, 0.5, -hl + 0.5), (hw - 0.25, 0.75, hl - 0.25), "glass")
    if lamp:
        g.box((-0.25, 0.75, -0.25), (0.25, 1.0, 0.25), "lamp")
    return g


def counts() -> list[int]:
    base, extra = divmod(CARS, LANES)
    return [base + (1 if i < extra else 0) for i in range(LANES)]


def town() -> SpaceScene:
    s = SpaceScene("town12", {})
    p = Palette()
    p.add("road", "#2a2c34")
    p.add("block", "#5a5e6a")
    g = VoxelGrid((-HALF, -0.5, -HALF), (HALF, 6, HALF), 1.0, p)
    g.box((-HALF, -0.5, -HALF), (HALF, 0, HALF), "road")
    for bx in (-50, -10, 30):
        for bz in (-50, -10, 30):
            g.box((bx, 0, bz), (bx + 20, 6, bz + 20), "block")
    s.add_voxels("ground", g, chunk=32.0)
    s.col_box("ground", (0, -0.25, 0), (2 * HALF, 0.5, 2 * HALF))
    s.spawn("start", "Start", (0, 0, 0))
    s.view("over", (-HALF, 50, -HALF), (0, 0, 0), fov=60)
    n = counts()
    lane = 0
    for k, (x0, z0) in enumerate(((-55, -55), (-15, -55), (-55, -15), (25, 25))):
        x1, z1 = x0 + 30, z0 + 30
        s.traffic(f"block{k}", [[x0, 0, z0], [x1, 0, z0], [x1, 0, z1], [x0, 0, z1]],
                  {"cab": car(COLOURS[k], 2.0, k == 0), "van": car(COLOURS[k + 1], 3.0)}, 9.0 + k, n[lane])
        lane += 1
    for k, x in enumerate((-60.0, -20.0, 20.0, 60.0)):
        s.traffic(f"avenue{k}", [[x, 0, -75], [x, 0, -20], [x + 4, 0, 20], [x, 0, 75]],
                  {"cab": car(COLOURS[k + 2], 2.0), "bus": car(COLOURS[k], 4.0, wide=1.5),
                   "van": car(COLOURS[(k + 4) % 6], 3.0)}, 14.0, n[lane], loop=False)
        lane += 1
    for k, y in enumerate((18.0, 26.0, 34.0, 42.0)):
        r = 30.0 + 10 * k
        ring = [[r, y, 0], [0, y + 2, r], [-r, y, 0], [0, y - 2, -r]]
        s.traffic(f"sky{k}", ring, {"drone": car(COLOURS[k], 1.5, True), "pod": car(COLOURS[k + 1], 2.5)},
                  20.0 + 5 * k, n[lane])
        lane += 1
    return s


def manifest() -> dict:
    return {"title": "Traffic test town", "spawn": "start",
            "environment": {"skybox": {"preset": "night", "horizon": "city", "skyline": "megacity"},
                            "weather": {"rain": 0.6}}}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", type=Path, default=OUT)
    args = ap.parse_args()
    folder = args.out / "town12"
    folder.mkdir(parents=True, exist_ok=True)
    return write_space(town(), folder, manifest(), (1, 100_000), generator="webspace traffic fixtures")


if __name__ == "__main__":
    sys.exit(main())
