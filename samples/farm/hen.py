"""The farm's hens (v0.3 M18.9): a voxel creature .glb with `idle` and
`walk` clips, worn by the coop's NPCs (docs/npcs.md).

A russet hen about 40 cm tall in 2 cm cubes: a round body with a pale
breast and a raised tail, a head with a red comb and wattle, and two
orange legs. Each moving part is its own node; `idle` pecks at the ground
and `walk` swings the legs and bobs the head. generate.py writes it to
npcs/hen.glb.

    python samples/farm/hen.py out.glb
"""

from __future__ import annotations

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from voxchar import Sculpt, write_creature  # noqa: E402
from voxel import Palette  # noqa: E402

VS = 0.02
LO = (-0.14, 0.0, -0.22)
HI = (0.14, 0.46, 0.26)

COLOURS = {
    "feather": "#b5652e", "feather_d": "#8f4a22", "feather_l": "#cf8a4f", "breast": "#e2b07a",
    "tail": "#6e3a1c", "comb": "#d8352f", "beak": "#f0b33c", "eye": "#1f1a17", "leg": "#e9a23b",
}

PARTS = ["body", "head", "leg_l", "leg_r"]
PIVOTS = {"body": (0.0, 0.16, 0.02), "head": (0.0, 0.27, -0.09),
          "leg_l": (-0.045, 0.14, 0.02), "leg_r": (0.045, 0.14, 0.02)}
PARENTS = {"body": None, "head": "body", "leg_l": None, "leg_r": None}

# Clips in model space (facing -Z): a negative turn about x tips a part
# forward. Times in seconds; each clip loops (its last key = its first).
CLIPS = {
    "idle": {
        "head": [(0.0, "rot", ("x", 0)), (0.9, "rot", ("x", 0)), (1.1, "rot", ("x", -45)), (1.25, "rot", ("x", -20)),
                 (1.4, "rot", ("x", -45)), (1.7, "rot", ("x", 0)), (2.4, "rot", ("x", 0))],
        "body": [(0.0, "rot", ("x", 0)), (1.0, "rot", ("x", -8)), (1.6, "rot", ("x", -8)), (2.4, "rot", ("x", 0))],
    },
    "walk": {
        "leg_l": [(0.0, "rot", ("x", 28)), (0.3, "rot", ("x", -28)), (0.6, "rot", ("x", 28))],
        "leg_r": [(0.0, "rot", ("x", -28)), (0.3, "rot", ("x", 28)), (0.6, "rot", ("x", -28))],
        "body": [(0.0, "move", (0, 0.0, 0)), (0.15, "move", (0, 0.012, 0)), (0.3, "move", (0, 0.0, 0)),
                 (0.45, "move", (0, 0.012, 0)), (0.6, "move", (0, 0.0, 0))],
        "head": [(0.0, "move", (0, 0.0, -0.02)), (0.15, "move", (0, 0.0, 0.015)), (0.3, "move", (0, 0.0, -0.02)),
                 (0.45, "move", (0, 0.0, 0.015)), (0.6, "move", (0, 0.0, -0.02))],
    },
}


def sculpt() -> Sculpt:
    pal = Palette()
    for name, hexc in COLOURS.items():
        pal.add(name, hexc)
    s = Sculpt(LO, HI, VS, pal, PARTS)
    X, Y, Z = s.X, s.Y, s.Z
    body = s.ellipsoid((0, 0.22, 0.03), (0.11, 0.095, 0.15), 2.2)
    shade = np.where(s.hash(1) > 0.75, s.pal["feather_d"], np.where(s.hash(2) > 0.8, s.pal["feather_l"],
                                                                   s.pal["feather"])).astype(np.uint8)
    s.put(body, shade, "body")
    s.put(body & (Z < -0.04) & (Y < 0.25), "breast", None, mode="replace")
    for k in (-1, 1):  # wings: darker bands on the sides
        s.put(body & (np.abs(X) > 0.085) & (Y > 0.18) & (Y < 0.28) & (Z > -0.04), "feather_d", None, mode="replace")
    tail = s.capsule((0, 0.25, 0.13), (0, 0.36, 0.20), 0.045, 0.03) & (np.abs(X) < 0.05)
    s.put(tail, np.where(Y > 0.32, s.pal["tail"], s.pal["feather_d"]).astype(np.uint8), "body", mode="empty")
    neck = s.capsule((0, 0.25, -0.07), (0, 0.33, -0.11), 0.05)
    s.put(neck, shade, "head", mode="empty")
    head = s.ellipsoid((0, 0.35, -0.12), (0.05, 0.055, 0.055))
    s.put(head, "feather_l", "head")
    comb = s.box((-0.01, 0.39, -0.16), (0.01, 0.43, -0.08)) & ((np.floor((Z + 1) / 0.02).astype(int) % 2 == 0)
                                                              | (Y < 0.41))
    s.put(comb, "comb", "head", mode="empty")
    s.put(s.box((-0.01, 0.30, -0.17), (0.01, 0.33, -0.15)), "comb", "head", mode="empty")
    s.put(s.box((-0.01, 0.34, -0.20), (0.01, 0.36, -0.16)), "beak", "head", mode="empty")
    for k in (-1, 1):
        s.put(s.box((k * 0.05 - 0.01, 0.36, -0.14), (k * 0.05 + 0.01, 0.38, -0.12)), "eye", "head", mode="replace")
    for k, part in ((-1, "leg_l"), (1, "leg_r")):
        x = k * 0.045
        s.put(s.box((x - 0.01, 0.02, 0.01), (x + 0.01, 0.15, 0.03)), "leg", part, mode="empty")
        s.put(s.box((x - 0.03, 0.0, -0.03), (x + 0.03, 0.02, 0.05)) & ~(
            (np.abs(X - x) > 0.01) & (Z > 0.01)), "leg", part, mode="empty")
    return s


def make(generator: str) -> tuple[bytes, int]:
    """npcs/hen.glb: bytes and triangles."""
    return write_creature(sculpt(), PIVOTS, PARENTS, CLIPS, "Hen", generator)


if __name__ == "__main__":
    data, tris = make("webspace samples/farm/hen.py")
    Path(sys.argv[1] if len(sys.argv) > 1 else "hen.glb").write_bytes(data)
    print(f"hen: {len(data) // 1024} KB, {tris} triangles")
