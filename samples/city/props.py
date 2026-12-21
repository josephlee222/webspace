#!/usr/bin/env python3
"""Neon City's hero props as MagicaVoxel files (0.4.0 M24-C): the noodle
cart, arcade cabinets, hover bikes and the club stage, in samples/city/
props/*.vox, which the districts stamp in quarter turns (citykit.stamp).

The files are committed, so a person can open one in MagicaVoxel or Goxel
(both open source friendly) and repaint it; this script is only how the
first versions were made. Every colour is a colour of the city palette
(citykit.palette), so stamped props share the city's neon and windows.
One file cube is one 0.25 m street cube.

    python3 samples/city/props.py           # write props/*.vox
    python3 samples/city/props.py --check   # fail if a file differs
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "tools" / "gltfgen"))

import citykit as ck  # noqa: E402
from vox_import import VoxModel, write_vox  # noqa: E402

FOLDER = HERE / "props"


class Model:
    """A prop under construction: a box of named city colours, x along the
    model's width, y up, z from its front (-Z, the side it faces) back."""

    def __init__(self, sx: int, sy: int, sz: int) -> None:
        self.cells = np.full((sx, sy, sz), "", dtype=object)

    def box(self, lo, hi, colour: str) -> None:
        (x0, y0, z0), (x1, y1, z1) = lo, hi
        self.cells[x0:x1, y0:y1, z0:z1] = colour

    def to_vox(self) -> bytes:
        pal = ck.palette()
        names = sorted({c for c in self.cells.ravel() if c})
        index = {n: i + 1 for i, n in enumerate(names)}
        rgba = []
        for n in names:
            hx = pal.hex[pal[n]]
            rgba.append((int(hx[1:3], 16), int(hx[3:5], 16), int(hx[5:7], 16), 255))
        sx, sy, sz = self.cells.shape
        rows = []
        # The file's axes: x, y away from the viewer, z up; a model's front
        # (-Z in a space) is the file's -Y side (vox_import.to_space).
        for x in range(sx):
            for y in range(sy):
                for z in range(sz):
                    c = self.cells[x, y, z]
                    if c:
                        rows.append((x, sz - 1 - z, y, index[c]))
        cubes = np.array(sorted(rows), np.uint8).reshape(-1, 4)
        return write_vox([VoxModel((sx, sz, sy), cubes)], rgba)


def noodle_cart() -> Model:
    """A street kitchen on wheels: 3 m wide, a counter, a pot, an awning in
    stripes, red lanterns and a glowing sign board on top."""
    m = Model(12, 13, 7)
    m.box((0, 1, 1), (12, 4, 7), "wood")  # cart body
    m.box((0, 4, 0), (12, 5, 7), "metal")  # counter top, over the front edge
    for x in (1, 9):  # wheels
        m.box((x, 0, 2), (x + 2, 2, 3), "metal_d")
        m.box((x, 0, 5), (x + 2, 2, 6), "metal_d")
    m.box((4, 5, 3), (7, 7, 6), "metal_d")  # the pot
    m.box((4, 7, 3), (7, 8, 6), "white")  # steam lid
    m.box((8, 5, 4), (11, 6, 6), "shop")  # warm burner
    for x in (0, 11):  # posts
        m.box((x, 5, 6), (x + 1, 10, 7), "metal_d")
    for x in range(12):  # striped awning
        m.box((x, 10, 0), (x + 1, 11, 7), "cloth_a" if x % 2 else "white")
    m.box((3, 11, 3), (9, 13, 4), "metal_d")  # sign board
    m.box((4, 11, 2), (8, 12, 3), ck.neon("amber"))  # glowing bowl sign
    m.box((5, 12, 2), (7, 13, 3), ck.neon("red"))
    for x in (0, 11):  # lanterns hanging off the awning
        m.box((x, 8, 0), (x + 1, 10, 1), ck.neon("red", "pulse"))
    return m


def arcade_cabinet() -> Model:
    """An upright arcade cabinet (1 m wide, 1.75 m tall): a lit screen, a
    marquee and a control panel."""
    m = Model(4, 7, 4)
    m.box((0, 0, 0), (4, 7, 4), "metal_d")
    m.box((0, 0, 0), (1, 7, 4), "car_body2")  # side panels in colour
    m.box((3, 0, 0), (4, 7, 4), "car_body2")
    m.box((1, 4, 0), (3, 6, 1), ck.neon("cyan", "pulse"))  # screen
    m.box((0, 6, 0), (4, 7, 1), ck.neon("pink"))  # marquee
    m.box((1, 3, 0), (3, 4, 1), "rail")  # control panel
    return m


def hover_bike() -> Model:
    """A parked hover bike, 2.5 m long, nose to the front, glowing under."""
    m = Model(3, 4, 10)
    m.box((0, 1, 1), (3, 2, 9), "car_body2")
    m.box((1, 2, 2), (2, 3, 8), "car_body2")
    m.box((1, 3, 5), (2, 4, 7), "metal_d")  # seat
    m.box((1, 3, 1), (2, 4, 3), "metal")  # handlebar
    m.box((1, 2, 0), (2, 3, 1), "head")
    m.box((1, 2, 9), (2, 3, 10), "tail")
    m.box((0, 0, 2), (3, 1, 8), ck.neon("cyan"))
    return m


def club_stage() -> Model:
    """A club stage (10 x 6 m): a platform with a neon edge, speaker stacks,
    a DJ desk and a lighting truss."""
    m = Model(40, 24, 24)
    m.box((0, 0, 0), (40, 4, 24), "metal_d")  # platform, 1 m high
    m.box((0, 3, 0), (40, 4, 1), ck.neon("purple", "pulse"))  # front edge
    for x in (0, 34):  # speaker stacks
        m.box((x, 4, 14), (x + 6, 16, 22), "cable")
        for y in (6, 10, 14):
            m.box((x + 1, y, 13), (x + 5, y + 3, 14), "metal")
    m.box((14, 4, 8), (26, 8, 12), "metal_d")  # DJ desk
    m.box((15, 8, 8), (25, 9, 12), ck.neon("cyan"))
    for x in (2, 37):  # truss posts and beam
        m.box((x, 4, 2), (x + 1, 23, 3), "rail")
    m.box((2, 22, 2), (38, 23, 3), "rail")
    for x in range(5, 36, 5):
        m.box((x, 20, 2), (x + 1, 22, 3), ck.neon(("pink", "cyan", "amber", "green")[(x // 5) % 4], "blink"))
    return m


PROPS = {"noodle_cart": noodle_cart, "arcade_cabinet": arcade_cabinet, "hover_bike": hover_bike,
         "club_stage": club_stage}


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--check", action="store_true", help="fail if a committed file differs")
    args = ap.parse_args(argv)
    stale = []
    FOLDER.mkdir(exist_ok=True)
    for name, make in PROPS.items():
        data = make().to_vox()
        path = FOLDER / f"{name}.vox"
        if args.check:
            if not path.exists() or path.read_bytes() != data:
                stale.append(path.name)
        else:
            path.write_bytes(data)
            print(f"wrote {path.relative_to(HERE)} ({len(data)} bytes)")
    if stale:
        print(f"props: stale {', '.join(stale)}; run samples/city/props.py", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
