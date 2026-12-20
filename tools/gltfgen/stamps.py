#!/usr/bin/env python3
"""The in-app editor's stamps (0.4.0 M23-C, docs/creating.md).

A stamp is a small ready-made model (a tree, a bench, a lamp, a fountain)
that the editor's Stamps tool writes into a layer as plain cubes, turned
in quarter turns. The built-in set is made here with the voxel kit and
bundled with the app (client/creator/stamps/):

    stamps.json        the catalog: name, title, category, cube size, size
                       in cubes and which colours glow or are water
    <name>.vox         the cubes (MagicaVoxel, like a layer's file)
    thumbs/<name>.png  the picture in the Stamps sheet (voxiso)

Each model stands on y = 0 and is centred on x and z, so the editor puts
its bottom middle where you tap. Stamps are at most 32 cubes a side (the
app reads them as a canvas). The files are committed;
tools/gltfgen/tests/test_stamps.py fails when they are out of date.
Regenerate with:

    python3 tools/gltfgen/stamps.py
"""

from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path
from typing import Callable

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np  # noqa: E402
from voxel import Palette, VoxelGrid, bricks, hash3, noise, planks, slabs, stripes  # noqa: E402
from voxspace import grid_to_vox  # noqa: E402
import voxiso  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "client" / "creator" / "stamps"
THUMB_PX = 96
THUMB_FILL = 0.84  # the model's longer side, as a share of the picture
THUMB_DETAIL = 4  # drawn this many times bigger, then shrunk, so small cubes stay crisp
MAX_SIDE = 32  # cubes; the app reads a stamp like a build canvas
FORMAT = "webspace-stamps/1"

# Category -> its title in the Stamps sheet, in the sheet's order.
CATEGORIES = {
    "trees": "Trees",
    "plants": "Plants and rocks",
    "furniture": "Seats and tables",
    "street": "Lamps and fences",
    "things": "Crates and things",
    "build": "Building parts",
}


class Stamp:
    """One stamp being made: a palette and a grid `w` x `h` x `d` metres,
    centred on x and z and standing on y = 0."""

    def __init__(self, w: float, h: float, d: float, voxel: float = 0.25) -> None:
        self.p = Palette()
        self.g = VoxelGrid((-w / 2, 0.0, -d / 2), (w / 2, h, d / 2), voxel, self.p)

    def c(self, name: str, hex_colour: str, material: str = "voxel", **extra) -> int:
        return self.p.add(name, hex_colour, material, **extra)


RECIPES: dict[str, tuple[str, str, Callable[[], Stamp]]] = {}


def metres(s: Stamp, fn: Callable) -> Callable:
    """A region() mask from fn(x, y, z) of a cube's centre in metres."""
    half = s.g.voxel / 2
    return lambda u, v, w: fn(u * half, v * half, w * half)


def stamp(name: str, title: str, category: str):
    def add(fn: Callable[[], Stamp]):
        RECIPES[name] = (title, category, fn)
        return fn
    return add


# --- trees ---------------------------------------------------------------

def _trunk(s: Stamp, height: float, half: float = 0.25, colour: str = "#8a6a48") -> None:
    s.g.box((-half, 0, -half), (half, height, half), s.c("bark", colour))


@stamp("oak", "Oak", "trees")
def oak() -> Stamp:
    s = Stamp(6, 7, 6)
    _trunk(s, 3.0)
    leaf = [s.c(f"leaf{i}", c) for i, c in enumerate(("#4f8c46", "#5a9a4f", "#6aa85a"))]
    for i, (x, y, z, rr) in enumerate(((0, 4.2, 0, 2.2), (1.1, 3.5, 0.5, 1.4), (-1.0, 3.7, -0.6, 1.3))):
        s.g.ellipsoid((x, y, z), (rr, rr * 0.9, rr), noise(leaf, seed=51 + i), holes=0.1, seed=7 + i, mode="empty")
    return s


@stamp("pine", "Pine", "trees")
def pine() -> Stamp:
    s = Stamp(5, 8, 5)
    _trunk(s, 2.0, colour="#7a5a3a")
    leaf = [s.c(f"needle{i}", c) for i, c in enumerate(("#2f6b45", "#3a7a50"))]
    for j in range(12):
        rad = 2.3 - j * 0.19
        if rad < 0.3:
            break
        s.g.cylinder((0, 1.0 + j * 0.55, 0), rad, 0.55, noise(leaf, seed=61), mode="empty")
    return s


@stamp("blossom", "Blossom tree", "trees")
def blossom() -> Stamp:
    s = Stamp(6, 6, 6)
    _trunk(s, 2.5, colour="#6e4e3a")
    pink = [s.c(f"petal{i}", c) for i, c in enumerate(("#f2a7c3", "#e88db0", "#f8c8da"))]
    for i, (x, y, z, rr) in enumerate(((0, 3.6, 0, 2.0), (1.0, 3.0, -0.6, 1.2), (-0.9, 3.1, 0.7, 1.1))):
        s.g.ellipsoid((x, y, z), (rr, rr * 0.85, rr), noise(pink, seed=71 + i), holes=0.15, seed=17 + i, mode="empty")
    return s


@stamp("birch", "Birch", "trees")
def birch() -> Stamp:
    s = Stamp(4, 7, 4)
    s.g.box((-0.25, 0, -0.25), (0.25, 4.5, 0.25), stripes([s.c("birch", "#ece6da"), s.c("mark", "#3a3a38")],
                                                           width=3, axis="y"))
    leaf = [s.c(f"leaf{i}", c) for i, c in enumerate(("#8cbf5a", "#9ccc66"))]
    s.g.ellipsoid((0, 5.0, 0), (1.5, 1.9, 1.5), noise(leaf, seed=81), holes=0.12, seed=3, mode="empty")
    return s


@stamp("palm", "Palm", "trees")
def palm() -> Stamp:
    s = Stamp(6, 7, 6)
    bark = s.c("bark", "#9a7a50")
    for k in range(20):
        x = 0.0625 * (k // 4)
        s.g.box((x - 0.25, 0.25 * k, -0.25), (x + 0.25, 0.25 * k + 0.25, 0.25), bark)
    frond = [s.c(f"frond{i}", c) for i, c in enumerate(("#4f9a48", "#5fae52"))]
    top = (0.3, 5.0)
    for a in range(6):
        ang = a * math.pi / 3
        for t in range(10):
            r = 0.3 * t
            x, z = top[0] + r * math.cos(ang), r * math.sin(ang)
            y = top[1] + 0.3 - 0.012 * t * t * 4
            s.g.box((x - 0.25, y, z - 0.25), (x + 0.25, y + 0.25, z + 0.25), noise(frond, seed=91))
    return s


@stamp("small_tree", "Young tree", "trees")
def small_tree() -> Stamp:
    s = Stamp(3, 4, 3)
    _trunk(s, 1.5, half=0.125)
    leaf = [s.c(f"leaf{i}", c) for i, c in enumerate(("#5a9a4f", "#6aa85a"))]
    s.g.ellipsoid((0, 2.4, 0), (1.1, 1.1, 1.1), noise(leaf, seed=101), holes=0.1, seed=5, mode="empty")
    return s


@stamp("bare_tree", "Bare tree", "trees")
def bare_tree() -> Stamp:
    s = Stamp(5, 6, 5)
    _trunk(s, 3.0, colour="#6a5a4a")
    bark = s.p["bark"]
    for k, (dx, dz) in enumerate(((1, 0), (-1, 0.5), (0.3, -1), (-0.4, 1))):
        for t in range(1, 7):
            x, z, y = dx * 0.3 * t, dz * 0.3 * t, 2.5 + 0.35 * t + 0.1 * k
            s.g.box((x - 0.25, y, z - 0.25), (x + 0.25, y + 0.25, z + 0.25), bark)
    return s


# --- plants and rocks -------------------------------------------------------

@stamp("bush", "Bush", "plants")
def bush() -> Stamp:
    s = Stamp(2.5, 1.5, 2.5)
    leaf = [s.c(f"leaf{i}", c) for i, c in enumerate(("#4f8c46", "#5a9a4f"))]
    s.g.ellipsoid((0, 0.6, 0), (1.1, 0.8, 1.1), noise(leaf, seed=111), holes=0.08, seed=11)
    return s


@stamp("hedge", "Hedge", "plants")
def hedge() -> Stamp:
    s = Stamp(4, 1.25, 1)
    leaf = [s.c(f"leaf{i}", c) for i, c in enumerate(("#3f7a3a", "#4f8c46"))]
    s.g.box((-2, 0, -0.5), (2, 1.25, 0.5), noise(leaf, seed=121))
    return s


def _flowers(colour: str, seed: int) -> Stamp:
    s = Stamp(2, 0.5, 2, voxel=0.125)
    stem, petal, middle = s.c("stem", "#4f8c46"), s.c("petal", colour), s.c("middle", "#f2c84b")
    for k in range(7):
        h = hash3(k, seed, 0, 5)
        x = -0.75 + 1.375 * ((h % 997) / 997)
        z = -0.75 + 1.375 * (((h // 997) % 991) / 991)
        x, z = round(x * 8) / 8, round(z * 8) / 8
        s.g.box((x, 0, z), (x + 0.125, 0.25, z + 0.125), stem)
        s.g.box((x - 0.125, 0.25, z - 0.125), (x + 0.25, 0.375, z + 0.25), petal)
        s.g.box((x, 0.375, z), (x + 0.125, 0.5, z + 0.125), middle)
    return s


@stamp("flowers_red", "Red flowers", "plants")
def flowers_red() -> Stamp:
    return _flowers("#d9534f", 1)


@stamp("flowers_yellow", "Yellow flowers", "plants")
def flowers_yellow() -> Stamp:
    return _flowers("#f2d24b", 2)


@stamp("flowers_blue", "Blue flowers", "plants")
def flowers_blue() -> Stamp:
    return _flowers("#6a8fd8", 3)


@stamp("tall_grass", "Tall grass", "plants")
def tall_grass() -> Stamp:
    s = Stamp(1.5, 0.75, 1.5, voxel=0.125)
    blades = [s.c(f"blade{i}", c) for i, c in enumerate(("#7fb069", "#8cbf5a", "#6aa85a"))]
    for k in range(14):
        h = hash3(k, 9, 0, 13)
        x = round((-0.625 + 1.125 * ((h % 997) / 997)) * 8) / 8
        z = round((-0.625 + 1.125 * (((h // 997) % 991) / 991)) * 8) / 8
        top = 0.375 + 0.125 * (h % 3)
        s.g.box((x, 0, z), (x + 0.125, top, z + 0.125), blades[k % 3])
    return s


@stamp("potted_plant", "Potted plant", "plants")
def potted_plant() -> Stamp:
    s = Stamp(1, 1.5, 1, voxel=0.125)
    pot = s.c("pot", "#b5653f")
    s.g.cylinder((0, 0, 0), 0.375, 0.5, pot)
    s.g.cylinder((0, 0.375, 0), 0.25, 0.125, s.c("soil", "#5a4030"))
    leaf = [s.c(f"leaf{i}", c) for i, c in enumerate(("#4f8c46", "#6aa85a"))]
    s.g.ellipsoid((0, 1.0, 0), (0.45, 0.5, 0.45), noise(leaf, seed=131), holes=0.1, seed=13, mode="empty")
    return s


@stamp("cactus", "Cactus", "plants")
def cactus() -> Stamp:
    s = Stamp(2, 3, 1)
    green = s.c("cactus", "#4f8f5a")
    s.g.box((-0.25, 0, -0.25), (0.25, 2.75, 0.25), green)
    s.g.box((0.25, 1.0, -0.25), (0.75, 1.25, 0.25), green)
    s.g.box((0.5, 1.25, -0.25), (0.75, 2.0, 0.25), green)
    s.g.box((-0.75, 1.5, -0.25), (-0.25, 1.75, 0.25), green)
    s.g.box((-0.75, 1.75, -0.25), (-0.5, 2.25, 0.25), green)
    s.g.box((-0.25, 2.75, -0.25), (0.25, 3.0, 0.25), s.c("flower", "#f28ab0"))
    return s


@stamp("mushrooms", "Mushrooms", "plants")
def mushrooms() -> Stamp:
    s = Stamp(1.5, 0.75, 1.5, voxel=0.125)
    stalk, cap, dot = s.c("stalk", "#efe6d2"), s.c("cap", "#d9534f"), s.c("dot", "#ffffff")
    for x, z, h in ((-0.375, -0.25, 0.5), (0.25, 0.25, 0.375), (0.375, -0.375, 0.25)):
        s.g.box((x, 0, z), (x + 0.125, h, z + 0.125), stalk)
        s.g.box((x - 0.125, h, z - 0.125), (x + 0.25, h + 0.125, z + 0.25), cap)
        s.g.box((x, h + 0.125, z), (x + 0.125, h + 0.25, z + 0.125), dot)
    return s


@stamp("rock", "Rock", "plants")
def rock() -> Stamp:
    s = Stamp(1.5, 1, 1.5)
    grey = [s.c(f"rock{i}", c) for i, c in enumerate(("#8d8a84", "#7a7772", "#9a9690"))]
    s.g.ellipsoid((0, 0.1, 0), (0.7, 0.75, 0.6), noise(grey, seed=141))
    return s


@stamp("boulder", "Boulder", "plants")
def boulder() -> Stamp:
    s = Stamp(3.5, 2.5, 3)
    grey = [s.c(f"rock{i}", c) for i, c in enumerate(("#8d8a84", "#7a7772", "#a39f98"))]
    s.g.ellipsoid((0, 0.5, 0), (1.6, 1.8, 1.3), noise(grey, seed=151, cell=2))
    s.g.ellipsoid((1.1, 0.3, 0.7), (0.6, 0.6, 0.6), noise(grey, seed=152))
    return s


@stamp("stepping_stones", "Stepping stones", "plants")
def stepping_stones() -> Stamp:
    s = Stamp(1.5, 0.25, 4)
    stone = [s.c(f"stone{i}", c) for i, c in enumerate(("#bdb5a6", "#aaa293"))]
    for k in range(4):
        z = -1.5 + k * 1.0
        x = 0.25 if k % 2 else -0.25
        s.g.cylinder((x, 0, z), 0.45, 0.25, stone[k % 2])
    return s


# --- seats and tables -------------------------------------------------------

@stamp("bench", "Bench", "furniture")
def bench() -> Stamp:
    s = Stamp(2.5, 1, 1)
    wood = [s.c(f"wood{i}", c) for i, c in enumerate(("#a0714a", "#8f6340"))]
    iron = s.c("iron", "#3a3a3e")
    s.g.box((-1.25, 0.5, -0.5), (1.25, 0.75, 0.25), planks(wood, width=1, length=10))
    s.g.box((-1.25, 0.75, 0.25), (1.25, 1.0, 0.5), planks(wood, width=1, length=10))
    for x in (-1.0, 0.75):
        s.g.box((x, 0, -0.5), (x + 0.25, 0.5, 0.25), iron)
        s.g.box((x, 0.5, 0.25), (x + 0.25, 1.0, 0.5), iron)
    return s


@stamp("picnic_table", "Picnic table", "furniture")
def picnic_table() -> Stamp:
    s = Stamp(2.5, 1, 2.5)
    wood = [s.c(f"wood{i}", c) for i, c in enumerate(("#b07e54", "#a0714a"))]
    s.g.box((-1.25, 0.75, -0.5), (1.25, 1.0, 0.5), planks(wood, width=1, length=10))
    for z in (-1.25, 0.75):
        s.g.box((-1.25, 0.25, z), (1.25, 0.5, z + 0.5), planks(wood, width=1, length=10))
    for x in (-1.0, 0.75):
        s.g.box((x, 0, -1.0), (x + 0.25, 0.75, 1.0), wood[1])
    return s


@stamp("chair", "Chair", "furniture")
def chair() -> Stamp:
    s = Stamp(1, 1.5, 1, voxel=0.125)
    wood = s.c("wood", "#8f6340")
    s.g.box((-0.375, 0.375, -0.375), (0.375, 0.5, 0.375), wood)
    s.g.box((-0.375, 0.5, 0.25), (0.375, 1.25, 0.375), wood)
    for x in (-0.375, 0.25):
        for z in (-0.375, 0.25):
            s.g.box((x, 0, z), (x + 0.125, 0.375, z + 0.125), wood)
    return s


@stamp("table", "Table", "furniture")
def table() -> Stamp:
    s = Stamp(1.5, 1, 1.5, voxel=0.125)
    top, leg = s.c("top", "#b07e54"), s.c("leg", "#8f6340")
    s.g.box((-0.75, 0.75, -0.75), (0.75, 0.875, 0.75), top)
    for x in (-0.625, 0.5):
        for z in (-0.625, 0.5):
            s.g.box((x, 0, z), (x + 0.125, 0.75, z + 0.125), leg)
    return s


@stamp("sofa", "Sofa", "furniture")
def sofa() -> Stamp:
    s = Stamp(2.5, 1, 1)
    cloth = [s.c(f"cloth{i}", c) for i, c in enumerate(("#4a6fa5", "#557ab0"))]
    s.g.box((-1.25, 0, -0.5), (1.25, 0.5, 0.5), noise(cloth, seed=161))
    s.g.box((-1.25, 0.5, 0.25), (1.25, 1.0, 0.5), cloth[0])
    s.g.box((-1.25, 0.5, -0.5), (-1.0, 0.75, 0.5), cloth[1])
    s.g.box((1.0, 0.5, -0.5), (1.25, 0.75, 0.5), cloth[1])
    return s


@stamp("deck_chair", "Deck chair", "furniture")
def deck_chair() -> Stamp:
    s = Stamp(1, 1, 2, voxel=0.125)
    frame, cloth = s.c("frame", "#c9b48a"), stripes([s.c("red", "#d9534f"), s.c("white", "#f3f0e8")], width=1,
                                                       axis="x")
    s.g.slope((-0.5, 0.25, 0.0), (0.5, 0.875, 0.75), cloth, rise="+z")
    s.g.box((-0.5, 0.25, -0.875), (0.5, 0.375, 0.0), cloth)
    for x in (-0.5, 0.375):
        s.g.box((x, 0, -0.875), (x + 0.125, 0.25, -0.75), frame)
        s.g.box((x, 0, 0.625), (x + 0.125, 0.25, 0.75), frame)
    return s


# --- lamps and fences ---------------------------------------------------------

@stamp("lamp_post", "Lamp post", "street")
def lamp_post() -> Stamp:
    s = Stamp(1, 3.5, 1, voxel=0.125)
    iron, glow = s.c("iron", "#2f3136"), s.c("light", "#ffe7a8", "glow")
    s.g.box((-0.25, 0, -0.25), (0.25, 0.25, 0.25), iron)
    s.g.box((-0.0625 - 0.0625, 0.25, -0.125), (0.125, 2.75, 0.125), iron)
    s.g.box((-0.25, 2.75, -0.25), (0.25, 3.25, 0.25), glow)
    s.g.box((-0.375, 3.25, -0.375), (0.375, 3.375, 0.375), iron)
    return s


@stamp("street_lamp", "Street lamp", "street")
def street_lamp() -> Stamp:
    s = Stamp(2, 4, 1, voxel=0.125)
    iron, glow = s.c("iron", "#3a3d44"), s.c("light", "#fff1c8", "glow")
    s.g.box((-0.875, 0, -0.25), (-0.375, 0.25, 0.25), iron)
    s.g.box((-0.75, 0.25, -0.125), (-0.5, 3.75, 0.125), iron)
    s.g.box((-0.75, 3.625, -0.125), (0.75, 3.875, 0.125), iron)
    s.g.box((0.25, 3.375, -0.25), (0.875, 3.625, 0.25), glow)
    return s


@stamp("lantern", "Lantern", "street")
def lantern() -> Stamp:
    s = Stamp(0.5, 0.75, 0.5, voxel=0.125)
    frame, glow = s.c("frame", "#2f3136"), s.c("flame", "#ffc860", "glow")
    s.g.box((-0.25, 0, -0.25), (0.25, 0.125, 0.25), frame)
    s.g.box((-0.125, 0.125, -0.125), (0.125, 0.5, 0.125), glow)
    s.g.box((-0.25, 0.5, -0.25), (0.25, 0.625, 0.25), frame)
    s.g.box((-0.125, 0.625, -0.125), (0.125, 0.75, 0.125), frame)
    return s


@stamp("campfire", "Campfire", "street")
def campfire() -> Stamp:
    s = Stamp(1.5, 1, 1.5, voxel=0.125)
    stone, log = s.c("stone", "#8d8a84"), s.c("log", "#6e4e3a")
    fire = [s.c("fire", "#ff9a3c", "glow"), s.c("ember", "#ffd36a", "glow")]
    s.g.ring((0, 0, 0), 0.5, 0.75, 0.25, stone)
    s.g.box((-0.5, 0, -0.125), (0.5, 0.125, 0.125), log)
    s.g.box((-0.125, 0.125, -0.5), (0.125, 0.25, 0.5), log)
    s.g.cone((0, 0.125, 0), 0.375, 0.75, noise(fire, seed=171))
    return s


@stamp("fence", "Fence", "street")
def fence() -> Stamp:
    s = Stamp(4, 1.25, 0.5, voxel=0.125)
    wood = s.c("wood", "#c9a878")
    for x in (-2.0, -1.0, 0.0, 1.0, 1.75):
        s.g.box((x, 0, -0.125), (x + 0.25, 1.25, 0.125), wood)
    for y in (0.375, 0.875):
        s.g.box((-2.0, y, 0.0), (2.0, y + 0.125, 0.125), wood)
    return s


@stamp("picket_fence", "Picket fence", "street")
def picket_fence() -> Stamp:
    s = Stamp(4, 1, 0.5, voxel=0.125)
    white = s.c("white", "#f3f0e8")
    for k in range(16):
        x = -2.0 + 0.25 * k
        s.g.box((x, 0, 0.0), (x + 0.125, 0.875 if k % 2 else 1.0, 0.125), white)
    for y in (0.25, 0.625):
        s.g.box((-2.0, y, -0.125), (2.0, y + 0.125, 0.0), white)
    return s


@stamp("stone_wall", "Stone wall", "street")
def stone_wall() -> Stamp:
    s = Stamp(4, 1.25, 0.75)
    stone = bricks([s.c("stone0", "#a39f98"), s.c("stone1", "#8d8a84")], s.c("mortar", "#6a6762"), length=3,
                   height=1, seed=181)
    s.g.box((-2, 0, -0.25), (2, 1.25, 0.25), stone)
    return s


@stamp("signpost", "Signpost", "street")
def signpost() -> Stamp:
    s = Stamp(1.5, 2.5, 0.5, voxel=0.125)
    wood, board = s.c("wood", "#8f6340"), s.c("board", "#c9a878")
    s.g.box((-0.125, 0, -0.125), (0.125, 2.25, 0.125), wood)
    s.g.box((0.125, 1.75, -0.125), (0.75, 2.125, 0.0), board)
    s.g.box((-0.75, 1.25, -0.125), (-0.125, 1.625, 0.0), board)
    return s


# --- crates and things --------------------------------------------------------

@stamp("crate", "Crate", "things")
def crate() -> Stamp:
    s = Stamp(1, 1, 1)
    wood, edge = s.c("wood", "#c9a878"), s.c("edge", "#8f6340")
    s.g.box((-0.5, 0, -0.5), (0.5, 1, 0.5), wood)
    for a, b in (((-0.5, 0, -0.5), (0.5, 0.25, 0.5)), ((-0.5, 0.75, -0.5), (0.5, 1.0, 0.5))):
        s.g.box(a, b, edge)
    s.g.box((-0.25, 0.25, -0.25), (0.25, 0.75, 0.25), wood)
    return s


@stamp("crate_stack", "Crate stack", "things")
def crate_stack() -> Stamp:
    s = Stamp(2, 2, 1)
    wood = [s.c("wood0", "#c9a878"), s.c("wood1", "#b8966a")]
    edge = s.c("edge", "#8f6340")
    for x, y, k in ((-1.0, 0, 0), (0.0, 0, 1), (-0.5, 1.0, 1)):
        s.g.box((x, y, -0.5), (x + 1.0, y + 1.0, 0.5), edge)
        s.g.box((x + 0.25, y + 0.25, -0.5), (x + 0.75, y + 0.75, 0.5), wood[k])
    return s


@stamp("barrel", "Barrel", "things")
def barrel() -> Stamp:
    s = Stamp(1, 1.25, 1, voxel=0.125)
    wood, band = s.c("wood", "#8f6340"), s.c("band", "#4a4a4e")
    s.g.cylinder((0, 0, 0), 0.4375, 1.25, wood)
    for y in (0.125, 1.0):
        s.g.cylinder((0, y, 0), 0.5, 0.125, band)
    return s


@stamp("well", "Well", "things")
def well() -> Stamp:
    s = Stamp(2.5, 3, 2.5)
    stone = bricks([s.c("stone0", "#a39f98"), s.c("stone1", "#8d8a84")], s.c("mortar", "#6a6762"), length=2,
                   height=1, seed=191)
    wood, roof = s.c("wood", "#8f6340"), s.c("roof", "#a0453a")
    s.g.ring((0, 0, 0), 0.75, 1.25, 1.0, stone)
    s.g.cylinder((0, 0, 0), 0.75, 0.75, s.c("water", "#4fa8d8", "water"))
    for x in (-1.0, 0.75):
        s.g.box((x, 1.0, -0.125), (x + 0.25, 2.5, 0.125), wood)
    s.g.slope((-1.25, 2.5, -1.25), (1.25, 3.0, 0.0), roof, rise="+z")
    s.g.slope((-1.25, 2.5, 0.0), (1.25, 3.0, 1.25), roof, rise="-z")
    return s


@stamp("fountain", "Fountain", "things")
def fountain() -> Stamp:
    s = Stamp(5, 2.5, 5)
    stone = [s.c("stone0", "#d8d2c4"), s.c("stone1", "#c9c2b2")]
    water = s.c("water", "#5ab4e0", "water")
    s.g.ring((0, 0, 0), 2.0, 2.5, 0.75, noise(stone, seed=201))
    s.g.cylinder((0, 0, 0), 2.0, 0.5, water)
    s.g.cylinder((0, 0, 0), 0.5, 1.75, stone[0])
    s.g.cylinder((0, 1.5, 0), 1.0, 0.25, stone[1])
    s.g.cylinder((0, 1.75, 0), 0.75, 0.25, water)
    s.g.cylinder((0, 1.75, 0), 0.25, 0.75, water)
    return s


@stamp("market_stall", "Market stall", "things")
def market_stall() -> Stamp:
    s = Stamp(3, 3, 2)
    wood = s.c("wood", "#a0714a")
    awning = stripes([s.c("red", "#d9534f"), s.c("white", "#f3f0e8")], width=2, axis="x")
    s.g.box((-1.5, 0, -1.0), (1.5, 1.0, 0.0), planks([wood, s.c("wood1", "#8f6340")], width=1, length=6))
    for x in (-1.5, 1.25):
        for z in (-1.0, 0.75):
            s.g.box((x, 0, z), (x + 0.25, 2.5, z + 0.25), wood)
    s.g.slope((-1.5, 2.5, -1.0), (1.5, 3.0, 1.0), awning, rise="+z")
    fruit = [s.c("apple", "#d9534f"), s.c("pear", "#b5c94f"), s.c("orange", "#f29a3c")]
    s.g.box((-1.25, 1.0, -0.75), (1.25, 1.25, -0.25), noise(fruit, seed=211))
    return s


@stamp("mailbox", "Mailbox", "things")
def mailbox() -> Stamp:
    s = Stamp(0.5, 1.5, 0.75, voxel=0.125)
    post, box, flag = s.c("post", "#6e4e3a"), s.c("box", "#3a6fa5"), s.c("flag", "#d9534f")
    s.g.box((-0.0625 - 0.0625, 0, -0.125), (0.125, 1.0, 0.125), post)
    s.g.box((-0.25, 1.0, -0.375), (0.25, 1.375, 0.375), box)
    s.g.box((0.25, 1.125, 0.0), (0.375, 1.5, 0.125), flag)
    return s


@stamp("bin", "Bin", "things")
def bin_() -> Stamp:
    s = Stamp(0.75, 1, 0.75, voxel=0.125)
    green, lid = s.c("green", "#3f6f4a"), s.c("lid", "#2f5038")
    s.g.cylinder((0, 0, 0), 0.3125, 0.875, green)
    s.g.cylinder((0, 0.875, 0), 0.375, 0.125, lid)
    return s


# --- building parts -------------------------------------------------------------

@stamp("stairs", "Stairs", "build")
def stairs() -> Stamp:
    s = Stamp(2, 2, 4)
    stone = slabs([s.c("stone0", "#c9c2b2"), s.c("stone1", "#bdb5a6")], size=4)
    for k in range(8):
        z = 2.0 - 0.5 * (k + 1)
        s.g.box((-1.0, 0, z), (1.0, 0.25 * (k + 1), z + 0.5), stone)
    return s


@stamp("arch", "Arch", "build")
def arch() -> Stamp:
    s = Stamp(4, 4, 1)
    stone = bricks([s.c("stone0", "#d8d2c4"), s.c("stone1", "#c9c2b2")], s.c("mortar", "#a39f98"), length=2,
                   height=1, seed=221)
    s.g.box((-2.0, 0, -0.5), (2.0, 4.0, 0.5), stone)

    def opening(x, y, z):
        return (abs(x) < 1.25) & ((y < 2.25) | ((x * x + (y - 2.25) ** 2) < 1.25 ** 2))

    s.g.region((-2.0, 0, -0.5), (2.0, 4.0, 0.5), metres(s, opening), 0)
    return s


@stamp("wall_window", "Wall with a window", "build")
def wall_window() -> Stamp:
    s = Stamp(4, 3, 0.5)
    wall = bricks([s.c("brick0", "#b86a4f"), s.c("brick1", "#a85f46")], s.c("mortar", "#d8d2c4"), length=2,
                  height=1, seed=231)
    s.g.box((-2.0, 0, -0.25), (2.0, 3.0, 0.25), wall)
    s.g.box((-0.75, 1.0, -0.25), (0.75, 2.25, 0.25), s.c("glass", "#a8d8f0", "water"))
    s.g.box((-1.0, 0.75, -0.25), (1.0, 1.0, 0.25), s.c("sill", "#f3f0e8"))
    return s


@stamp("wall_door", "Wall with a doorway", "build")
def wall_door() -> Stamp:
    s = Stamp(4, 3, 0.5)
    wall = bricks([s.c("brick0", "#b86a4f"), s.c("brick1", "#a85f46")], s.c("mortar", "#d8d2c4"), length=2,
                  height=1, seed=241)
    s.g.box((-2.0, 0, -0.25), (2.0, 3.0, 0.25), wall)
    s.g.box((-0.75, 0, -0.25), (0.75, 2.25, 0.25), 0)
    s.g.box((-1.0, 2.25, -0.25), (1.0, 2.5, 0.25), s.c("lintel", "#8f6340"))
    return s


@stamp("bridge", "Bridge", "build")
def bridge() -> Stamp:
    s = Stamp(2, 1.75, 6)
    wood = planks([s.c("wood0", "#a0714a"), s.c("wood1", "#8f6340")], width=1, length=8, axis="z")
    rail = s.c("rail", "#6e4e3a")

    def top(z):
        return 1.0 - 0.75 * (z / 3.0) ** 2

    def deck(x, y, z):
        return (y >= top(z) - 0.3) & (y < top(z))

    def side(x, y, z):
        return (y >= top(z) - 0.3) & (y < top(z) + 0.75) & ((y > top(z) + 0.5) | (np.abs(z) % 1.0 < 0.2))

    s.g.region((-1.0, 0, -3.0), (1.0, 1.0, 3.0), metres(s, deck), wood)
    for x in (-1.0, 0.75):
        s.g.region((x, 0, -3.0), (x + 0.25, 1.75, 3.0), metres(s, side), rail)
    return s


@stamp("hut", "Hut", "build")
def hut() -> Stamp:
    s = Stamp(5, 4.5, 5)
    wall = planks([s.c("log0", "#a0714a"), s.c("log1", "#8f6340")], width=1, length=20)
    roof = [s.c("roof0", "#a0453a"), s.c("roof1", "#8f3a32")]
    s.g.box((-2.0, 0, -2.0), (2.0, 2.5, 2.0), wall)
    s.g.box((-1.75, 0, -1.75), (1.75, 2.5, 1.75), 0)
    s.g.box((-0.5, 0, 1.75), (0.5, 2.0, 2.0), 0)
    s.g.box((1.75, 1.0, -0.5), (2.0, 1.75, 0.5), 0)
    for k in range(8):
        y = 2.5 + 0.25 * k
        w = 2.5 - 0.3125 * k
        s.g.box((-w, y, -2.5), (w, y + 0.25, 2.5), noise(roof, seed=251))
    s.g.box((-1.75, -0.0, -1.75), (1.75, 0.25, 1.75), planks([s.c("floor", "#c9a878")], width=1))
    return s


@stamp("tent", "Tent", "build")
def tent() -> Stamp:
    s = Stamp(3, 2, 3.5)
    cloth = stripes([s.c("orange", "#f29a3c"), s.c("cream", "#f3e6c8")], width=2, axis="z")

    def shell(x, y, z):
        return np.abs(np.abs(x) - (1.5 - y * 0.75)) < 0.2

    s.g.region((-1.5, 0, -1.5), (1.5, 2.0, 1.5), metres(s, shell), cloth)
    s.g.region((-1.5, 0, -1.75), (1.5, 2.0, -1.5), metres(s, lambda x, y, z: np.abs(x) < 1.5 - y * 0.75),
               s.c("back", "#e08a32"))
    return s


@stamp("pillar", "Pillar", "build")
def pillar() -> Stamp:
    s = Stamp(1.5, 4, 1.5)
    stone = [s.c("stone0", "#e8e2d4"), s.c("stone1", "#d8d2c4")]
    s.g.box((-0.75, 0, -0.75), (0.75, 0.5, 0.75), stone[1])
    s.g.cylinder((0, 0.5, 0), 0.5, 3.0, stripes(stone, width=1, axis="x"))
    s.g.box((-0.75, 3.5, -0.75), (0.75, 4.0, 0.75), stone[1])
    return s


@stamp("pond", "Pond", "build")
def pond() -> Stamp:
    s = Stamp(5, 0.5, 4)
    stone = [s.c("stone0", "#a39f98"), s.c("stone1", "#8d8a84")]
    water = s.c("water", "#4fa8d8", "water")
    s.g.ellipsoid((0, 0, 0), (2.4, 0.5, 1.9), noise(stone, seed=261))
    s.g.ellipsoid((0, 0.25, 0), (2.0, 0.25, 1.5), water)
    return s


# --- writing ------------------------------------------------------------------------

def picture(cells: np.ndarray, colours: list[str]) -> np.ndarray:
    """The Stamps sheet's picture: the model's longer side filling
    THUMB_FILL of a THUMB_PX square. voxiso draws whole pixels a cube, which
    leaves a small model tiny in a small picture, so it is drawn
    THUMB_DETAIL times bigger, cropped to the model and shrunk with an area
    filter."""
    big = voxiso.render(cells, colours, THUMB_PX * THUMB_DETAIL, margin=0.0).astype(np.float64)
    ys, xs = np.nonzero(big[:, :, 3])
    big = big[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    h, w = big.shape[:2]
    side = math.ceil(max(h, w) / THUMB_FILL)
    square = np.zeros((side, side, 4))
    y0, x0 = (side - h) // 2, (side - w) // 2
    square[y0:y0 + h, x0:x0 + w] = big
    square[:, :, :3] *= square[:, :, 3:] / 255.0  # premultiplied, so edges don't darken
    m = _area_weights(side, THUMB_PX)
    small = np.stack([m @ square[:, :, c] @ m.T for c in range(4)], axis=-1)
    a = small[:, :, 3:] / 255.0
    small[:, :, :3] = np.where(a > 0, small[:, :, :3] / np.maximum(a, 1e-9), 0)
    return np.clip(np.round(small), 0, 255).astype(np.uint8)


def _area_weights(n_in: int, n_out: int) -> np.ndarray:
    """(n_out, n_in): each output pixel the mean of the input pixels it
    covers, partly covered ones in part."""
    m = np.zeros((n_out, n_in))
    step = n_in / n_out
    for i in range(n_out):
        a, b = i * step, (i + 1) * step
        for j in range(int(a), min(math.ceil(b), n_in)):
            m[i, j] = min(b, j + 1) - max(a, j)
    return m / step


def make(name: str) -> tuple[dict, bytes, bytes]:
    """Stamp `name`'s catalog entry, .vox file and picture."""
    title, category, fn = RECIPES[name]
    s = fn()
    g = s.g
    cells = g.v
    if not cells.any():
        raise ValueError(f"stamp {name} is empty")
    if max(g.shape) > MAX_SIDE:
        raise ValueError(f"stamp {name} is {g.shape} cubes: at most {MAX_SIDE} a side")
    kinds = {str(i): s.p.material[i] for i in range(1, len(s.p)) if s.p.material[i] != "voxel"}
    filled = np.argwhere(cells)
    lo, hi = filled.min(axis=0), filled.max(axis=0) + 1
    # The size the app reads: the .vox holds only the filled box.
    entry = {"name": name, "title": title, "category": category, "voxel": g.voxel,
             "size": [int(n) for n in hi - lo]}
    if kinds:
        entry["kinds"] = kinds
    vox = grid_to_vox(g, g.lo)
    png = voxiso.png_rgba(picture(cells[lo[0]:hi[0], lo[1]:hi[1], lo[2]:hi[2]], s.p.hex[1:]))
    return entry, vox, png


def build() -> tuple[dict[str, bytes], dict[str, bytes]]:
    """Files under OUT (catalog and .vox) and pictures under OUT/thumbs."""
    files: dict[str, bytes] = {}
    thumbs: dict[str, bytes] = {}
    entries = []
    for name in RECIPES:
        entry, vox, png = make(name)
        entries.append(entry)
        files[f"{name}.vox"] = vox
        thumbs[f"thumbs/{name}.png"] = png
    order = list(CATEGORIES)
    entries.sort(key=lambda e: order.index(e["category"]))
    catalog = {"format": FORMAT, "categories": [{"name": k, "title": v} for k, v in CATEGORIES.items()],
               "stamps": entries}
    files["stamps.json"] = (json.dumps(catalog, indent=2) + "\n").encode()
    return files, thumbs


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.parse_args(argv)
    files, thumbs = build()
    for folder in (OUT, OUT / "thumbs"):
        for old in folder.glob("*"):
            if old.is_file() and old.suffix in (".vox", ".png", ".json") and \
                    old.relative_to(OUT).as_posix() not in files and old.relative_to(OUT).as_posix() not in thumbs:
                old.unlink()
    for rel, data in {**files, **thumbs}.items():
        path = OUT / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        if rel in thumbs and path.exists() and voxiso.same_picture(path.read_bytes(), data):
            continue  # zlib differs between machines; the pixels are what count
        if not path.exists() or path.read_bytes() != data:
            path.write_bytes(data)
            print(f"wrote {path.relative_to(ROOT).as_posix()}")
    print(f"{len(RECIPES)} stamps")
    return 0


if __name__ == "__main__":
    sys.exit(main())
