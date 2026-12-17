#!/usr/bin/env python3
"""Generate the "gallery" sample space.

Writes samples/gallery/scene.glb and samples/gallery/space.json. Standard
library only and byte-identical on every OS, like the plaza generator.

    python3 samples/gallery/generate.py           # write scene.glb + space.json
    python3 samples/gallery/generate.py --check   # fail if space.json is stale

The second sample space (build plan M3.7): a walled sculpture hall used by
Gate M3 with a portal back to the plaza, whose north gate leads here.

Layout (metres, glTF +Y up; the hall runs along Z, entrance at +Z):

    south (z = +9): portal to ../plaza#gallery_door; spawn "entrance" in front
    middle: six pedestals with sculptures, two benches, paintings on the walls
    north: a 2.4 m mezzanine with stairs, and a floor pad linking "#mezzanine"
           (a same-space portal: teleports without leaving the space)
"""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from gltfgen import box, cylinder, hash01, png_rgb, ring, sphere, value_noise  # noqa: E402
from spacegen import SpaceScene, run  # noqa: E402

HERE = Path(__file__).resolve().parent

# The gallery is small on purpose: well inside the mobile budget.
TRI_MIN, TRI_MAX = 2_000, 20_000

HALF_X = 8.0  # hall is 16 m wide
Z_SOUTH, Z_NORTH = 10.0, -20.0  # and 30 m long
WALL_H = 5.0


def texture_planks(size: int = 128) -> bytes:
    """Oak floor planks, 8 per texture width, with staggered ends."""
    out = bytearray()
    plank = size // 8
    for y in range(size):
        for x in range(size):
            col = x // plank
            row = (y + col * 37) // (size // 2)
            seam = x % plank == 0 or (y + col * 37) % (size // 2) == 0
            tone = hash01(col, row, 3) * 0.15
            grain = value_noise(x, y * 0.2, 8, 5, size) * 0.2
            v = 0.35 if seam else 0.62 + tone + grain - 0.1
            out += bytes((min(255, int(v * 255)), min(255, int(v * 190)), min(255, int(v * 130))))
    return png_rgb(size, size, bytes(out))


MATERIALS = {
    # name: (base colour RGBA, metallic, roughness, texture name or None, emissive)
    "floor": ((1, 1, 1, 1), 0.0, 0.6, "planks", None),
    "wall": ((0.92, 0.91, 0.88, 1), 0.0, 0.9, None, None),
    "plinth": ((0.25, 0.25, 0.27, 1), 0.0, 0.7, None, None),
    "marble": ((0.95, 0.95, 0.97, 1), 0.0, 0.25, None, None),
    "bronze": ((0.55, 0.38, 0.18, 1), 0.85, 0.35, None, None),
    "frame": ((0.65, 0.5, 0.2, 1), 0.7, 0.4, None, None),
    "art_a": ((0.1, 0.1, 0.1, 1), 0.0, 1.0, None, (0.85, 0.35, 0.25)),
    "art_b": ((0.1, 0.1, 0.1, 1), 0.0, 1.0, None, (0.2, 0.45, 0.8)),
    "art_c": ((0.1, 0.1, 0.1, 1), 0.0, 1.0, None, (0.9, 0.75, 0.3)),
    "glow": ((1.0, 0.95, 0.85, 1), 0.0, 0.5, None, (1.0, 0.9, 0.7)),
}


class Gallery(SpaceScene):
    def __init__(self) -> None:
        super().__init__("gallery", MATERIALS, {"planks": texture_planks()})

    def build(self) -> None:
        M = self.meshes
        length = Z_SOUTH - Z_NORTH
        zc = (Z_SOUTH + Z_NORTH) / 2
        box(M["floor"], (0, -0.1, zc), (2 * HALF_X, 0.2, length), uv_scale=0.25)
        self.col_box("floor", (0, -0.1, zc), (2 * HALF_X + 2, 0.2, length + 2))
        self._walls(zc, length)
        self._exhibits()
        self._paintings()
        self._benches()
        self._mezzanine()
        self._lights()

        # South end: the way back to the plaza, facing into the hall (-Z).
        self._frame((0, 0, Z_SOUTH - 1.0))
        self.link("plaza_gate", "../plaza#gallery_door", (0, 0, Z_SOUTH - 1.0), yaw=180.0, title="Plaza")
        self.spawn("entrance", "Entrance", (0, 0, Z_SOUTH - 6.0))
        self.spawn("mezzanine", "Mezzanine", (0, 2.4, Z_NORTH + 2.5))
        # Cameras for `build.py shots` (pictures for pull requests).
        self.view("entrance", (0, 1.7, Z_SOUTH - 6.0), (0, 1.6, Z_NORTH))
        self.view("mezzanine", (0, 4.1, Z_NORTH + 2.5), (0, 1.2, Z_SOUTH - 6.0))

    def _walls(self, zc, length):
        t = 0.4
        for name, c, s in (
                ("wall_e", (HALF_X + t / 2, WALL_H / 2, zc), (t, WALL_H, length + 2 * t)),
                ("wall_w", (-HALF_X - t / 2, WALL_H / 2, zc), (t, WALL_H, length + 2 * t)),
                ("wall_n", (0, WALL_H / 2, Z_NORTH - t / 2), (2 * HALF_X, WALL_H, t)),
                ("wall_s", (0, WALL_H / 2, Z_SOUTH + t / 2), (2 * HALF_X, WALL_H, t))):
            box(self.meshes["wall"], c, s)
            self.col_box(name, c, s)
        # Pilasters every 5 m break up the long walls.
        for z in range(int(Z_NORTH) + 5, int(Z_SOUTH), 5):
            for x in (-HALF_X + 0.15, HALF_X - 0.15):
                box(self.meshes["wall"], (x, WALL_H / 2, z), (0.3, WALL_H, 0.6))
        # Roof beams; the sky shows between them.
        for z in range(int(Z_NORTH) + 2, int(Z_SOUTH), 3):
            box(self.meshes["plinth"], (0, WALL_H + 0.15, z), (2 * HALF_X + 0.8, 0.3, 0.3))

    def _frame(self, at):
        x0, _, z = at
        for dx in (-1.1, 1.1):
            box(self.meshes["marble"], (x0 + dx, 1.5, z), (0.4, 3.0, 0.4))
            self.col_box(f"frame_{dx:+.0f}_{z:.0f}", (x0 + dx, 1.5, z), (0.4, 3.0, 0.4))
        box(self.meshes["marble"], (x0, 3.2, z), (2.6, 0.4, 0.5))

    def _exhibits(self):
        M = self.meshes
        spots = [(-4.0, z) for z in (-10.0, -4.0, 2.0)] + [(4.0, z) for z in (-10.0, -4.0, 2.0)]
        for i, (x, z) in enumerate(spots):
            box(M["plinth"], (x, 0.5, z), (1.0, 1.0, 1.0))
            self.col_box(f"pedestal_{i}", (x, 0.5, z), (1.0, 1.0, 1.0))
            kind = i % 3
            if kind == 0:  # stacked marble spheres
                for k, rad in enumerate((0.4, 0.3, 0.2)):
                    sphere(M["marble"], (x, 1.0 + 0.4 + k * 0.6, z), rad, 24, 12)
            elif kind == 1:  # bronze ring on a post
                cylinder(M["bronze"], (x, 1.0, z), 0.05, 0.5, 12)
                ring(M["bronze"], (x, 1.5, z), 0.3, 0.45, 0.12, 48)
            else:  # twisted tower of slabs
                for k in range(6):
                    box(M["marble"], (x, 1.05 + k * 0.18, z), (0.6 - k * 0.06, 0.12, 0.6 - k * 0.06),
                        yaw=k * 15.0)

    def _paintings(self):
        M = self.meshes
        arts = ("art_a", "art_b", "art_c")
        for i, z in enumerate((-12.5, -7.5, -2.5, 2.5)):
            for side, x in ((-1, -HALF_X + 0.05), (1, HALF_X - 0.05)):
                w, h = 2.4 - 0.4 * hash01(i, side, 41), 1.6
                box(M["frame"], (x, 2.4, z), (0.1, h + 0.2, w + 0.2))
                box(M[arts[(i + (side > 0)) % 3]], (x - side * 0.06, 2.4, z), (0.02, h, w))

    def _benches(self):
        M = self.meshes
        for i, z in enumerate((-7.0, -1.0)):
            box(M["plinth"], (0, 0.42, z), (0.6, 0.06, 2.4))
            for dz in (-1.0, 1.0):
                box(M["plinth"], (0, 0.2, z + dz), (0.5, 0.4, 0.1))
            self.col_box(f"bench_{i}", (0, 0.22, z), (0.6, 0.45, 2.4))

    def _mezzanine(self):
        # A 2.4 m deck across the north end, reached by stairs on the east
        # side or by the floor pad in front of it (a "#mezzanine" link).
        M = self.meshes
        depth, h = 5.0, 2.4
        zc = Z_NORTH + depth / 2
        box(M["floor"], (0, h - 0.15, zc), (2 * HALF_X, 0.3, depth), uv_scale=0.25)
        self.col_box("mezzanine", (0, h - 0.15, zc), (2 * HALF_X, 0.3, depth))
        for x in (-5.0, 0.0):
            cylinder(M["marble"], (x, 0, Z_NORTH + depth - 0.3), 0.18, h - 0.3, 16, caps=False)
            self.col_cyl(f"mezz_post_{x:+.0f}", (x, 0, Z_NORTH + depth - 0.3), 0.18, h - 0.3)
        box(M["bronze"], (-2.5, h + 0.5, Z_NORTH + depth - 0.05), (2 * HALF_X - 5.0, 0.06, 0.06))
        self.col_box("mezz_rail", (-2.5, h + 0.5, Z_NORTH + depth - 0.05), (2 * HALF_X - 5.0, 1.0, 0.1))
        steps = 8
        rise, run_ = h / steps, 0.35
        for k in range(steps):
            top = rise * (k + 1)
            z = Z_NORTH + depth + run_ * (steps - k) - run_ / 2
            box(M["wall"], (6.0, top / 2, z), (2.0, top, run_))
            self.col_box(f"mezz_step_{k}", (6.0, top / 2, z), (2.0, top, run_))
        # The pad: a thin glowing disc in the floor, linking to the deck.
        cylinder(M["glow"], (-3.0, 0.0, Z_NORTH + depth + 2.0), 0.7, 0.03, 32)
        self.link("mezzanine_pad", "#mezzanine", (-3.0, 0.0, Z_NORTH + depth + 2.0),
                  title="Mezzanine", size=(1.2, 0.6, 1.2))

    def _lights(self):
        M = self.meshes
        for z in range(int(Z_NORTH) + 4, int(Z_SOUTH), 6):
            for x in (-HALF_X + 0.5, HALF_X - 0.5):
                sphere(M["glow"], (x, WALL_H - 0.6, z), 0.18, 12, 6)


def main() -> int:
    return run(Gallery(), HERE, {
        "title": "Gallery",
        "description": "Sample space: a sculpture hall with a mezzanine, linked to the plaza",
        "spawn": "entrance",
        "environment": {"gravity": -9.81},
    }, (TRI_MIN, TRI_MAX), __doc__)


if __name__ == "__main__":
    sys.exit(main())
