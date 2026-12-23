"""What the finished templates are drawn with: a World of the editor's three
layers, stamps written into them, furniture people sit on, and the space
settings they share.

    w = World(24, 18, top=7)
    w.g.box((-24, -0.25, -18), (24, 0, 18), noise(w.g.cols("#7fb069", "#76a862")))
    w.stamp("oak", 10, 0, -8)
    w.scene.piece("lamp", "lamp1", (3, 0, 3))
"""

from __future__ import annotations

from collections.abc import Sequence

import numpy as np

from spacegen import SpaceScene
from stamps import RECIPES
from voxel import Palette, Pattern, VoxelGrid, hash3

# Stamp colours that belong to leaves, and whole stamps people walk through.
LEAVES = ("leaf", "needle", "petal", "frond")
PLANTS = ("flowers_red", "flowers_yellow", "flowers_blue", "tall_grass", "mushrooms")


class Layer(VoxelGrid):
    """A grid that names its colours by themselves: col("#7fb069") is the
    same palette entry every time."""

    def __init__(self, lo, hi, voxel: float) -> None:
        super().__init__(lo, hi, voxel, Palette())
        self._made: dict[tuple, int] = {}

    def col(self, colour: str, material: str = "voxel", **extra) -> int:
        key = (colour, material, repr(sorted(extra.items())))
        if key not in self._made:
            self._made[key] = self.palette.add(f"c{len(self._made)}", colour, material, **extra)
        return self._made[key]

    def cols(self, *colours: str) -> list[int]:
        return [self.col(c) for c in colours]

    def glow(self, colour: str, strength: float = 0.0, spill: float = 0.0, anim: str = "", **extra) -> int:
        """Lamp white with a tint; with `strength` it keeps its own colour
        (neon), and with `spill` it lights the cubes round it."""
        if strength:
            extra["neon"] = {"strength": strength, **({"spill": spill} if spill else {}), **({"anim": anim} if anim else {})}
        return self.col(colour, "glow", **extra)


class World:
    """`half_x` x `half_z` metres each way from the middle: g, the ground and
    everything of 0.25 m cubes people bump into; d, 0.125 m details; f, leaves
    and p, 0.125 m plants people walk through."""

    def __init__(self, half_x: float, half_z: float, top: float = 8.0, bottom: float = -0.25,
                 detail_top: float = 4.0, detail_bottom: float = 0.0) -> None:
        self.g = Layer((-half_x, bottom, -half_z), (half_x, top, half_z), 0.25)
        self.d = Layer((-half_x, detail_bottom, -half_z), (half_x, detail_top, half_z), 0.125)
        self.f = Layer((-half_x, 0.0, -half_z), (half_x, top + 2.0, half_z), 0.25)
        self.p = Layer((-half_x, detail_bottom, -half_z), (half_x, detail_top, half_z), 0.125)
        self.scene = SpaceScene("template")
        self._seats = 0

    def stamp(self, name: str, x: float, y: float, z: float, turns: int = 0) -> None:
        """Stamp `name` with its bottom middle at (x, y, z), `turns` quarter
        turns; its leaves go to f."""
        self.put(RECIPES[name][2]().g, x, y, z, turns, soft=name in PLANTS)

    def put(self, model: VoxelGrid, x: float, y: float, z: float, turns: int = 0, soft: bool = False) -> None:
        """A small grid with its middle on x and z, its own y = 0 at `y`;
        `soft`: people walk through all of it."""
        cubes = np.rot90(model.v, turns, axes=(2, 0))
        pal = model.palette
        fine = model.voxel == self.d.voxel
        solid = (self.p if soft else self.d) if fine else self.g
        leaf = np.zeros(len(pal), bool)
        for colour, i in pal.names.items():
            leaf[i] = colour.startswith(LEAVES) and not soft
        if leaf.any():
            cubes = _solid_crown(cubes, leaf)
        for grid, want in ((solid, ~leaf), (self.d if fine else self.f, leaf)):
            used = [i for i in np.unique(cubes) if i and want[i]]
            if not used:
                continue
            lut = np.zeros(256, np.uint8)
            for i in used:
                extra = {"flow": pal.flow[i]} if i in pal.flow else {}
                if i in pal.light:
                    extra["light"] = pal.light[i]
                lut[i] = grid.col(pal.hex[i], pal.material[i], **extra)
            known = np.zeros(256, bool)
            known[used] = True
            at = [grid._steps(v - lo) for v, lo in
                  zip((x - cubes.shape[0] * grid.voxel / 2, y, z - cubes.shape[2] * grid.voxel / 2), grid.lo)]
            grid.place(cubes, at, lut=lut, known=known)

    def terrain(self, heights: np.ndarray, top: Pattern, side: Pattern, depth: int = 4) -> None:
        """Ground whose top is heights[x, z] cubes over the grid's bottom (0:
        none), `top` on its last cube and `side` under it. Hollow from `depth`
        cubes under the lowest ground of every 4 m square: nobody sees the
        middle of a hill, and it would make the file twice as big."""
        g = self.g
        h = np.asarray(heights, np.int64)
        around = np.pad(h, 1, mode="edge")
        low = np.minimum.reduce([around[:-2, 1:-1], around[2:, 1:-1], around[1:-1, :-2], around[1:-1, 2:]])
        low = np.minimum(low, h)
        floor = np.zeros_like(low)
        for i in range(0, h.shape[0], 16):
            for k in range(0, h.shape[1], 16):
                floor[i:i + 16, k:k + 16] = max(int(low[i:i + 16, k:k + 16].min()) - depth, 0)
        iy = np.arange(g.shape[1])[None, :, None]
        body = (iy < h[:, None, :]) & (iy >= floor[:, None, :])
        full = tuple(slice(0, n) for n in g.shape)
        ix, _, iz = np.ogrid[full]
        g.v[body] = np.broadcast_to(side(ix, iy, iz), g.shape)[body]
        # One colour underneath, where nobody looks: it draws as a few large faces.
        g.v[body & (iy == floor[:, None, :])] = int(np.asarray(side(ix, iy, iz)).flat[0])
        crown = body & (iy == h[:, None, :] - 1)
        g.v[crown] = np.broadcast_to(top(ix, iy, iz), g.shape)[crown]

    def columns(self) -> tuple[np.ndarray, np.ndarray]:
        """The middle of every column of g, metres: x[:, None], z[None, :]."""
        g = self.g
        return ((np.arange(g.shape[0]) + 0.5) * g.voxel + g.lo[0])[:, None], \
            ((np.arange(g.shape[2]) + 0.5) * g.voxel + g.lo[2])[None, :]

    def on(self, x: float, z: float, below: float = 99.0) -> tuple[float, float, float]:
        """The point on the ground at (x, z): on top of the highest solid cube
        there that is under `below`."""
        g = self.g
        i, _, k = g.index((x, 0, z))
        column = g.v[min(i, g.shape[0] - 1), :, min(k, g.shape[2] - 1)]
        water = [c for c in range(1, len(g.palette)) if g.palette.material[c] == "water"]
        solid = np.nonzero((column != 0) & ~np.isin(column, water))[0]
        solid = [int(v) for v in solid if g.lo[1] + (v + 1) * g.voxel <= below]
        if not solid:
            raise ValueError(f"nothing to stand on at ({x:g}, {z:g})")
        return x, g.lo[1] + (solid[-1] + 1) * g.voxel, z

    def seat(self, x: float, y: float, z: float, yaw: float, floor: float = 0.0) -> None:
        """Somewhere to sit: (x, y, z) is the middle of its top, over a floor at
        `floor`; the sitter looks along `yaw` (0 is -Z)."""
        self._seats += 1
        self.scene.seat(f"seat_{self._seats}", (x, y, z), yaw, y - floor)

    def finish(self) -> SpaceScene:
        s = self.scene
        for name, grid in (("ground", self.g), ("details", self.d), ("foliage", self.f),
                           ("plants", self.p)):
            if grid.count():
                s.add_voxels(name, trimmed(grid))
        return s

    def camera(self, focus, yaw: float, pitch: float, distance: float) -> None:
        """Where the editor's camera starts."""
        self.scene.editor = {"camera": {"focus": [float(v) for v in focus], "yaw": float(yaw), "pitch": float(pitch),
                                        "distance": float(distance)}, "grid": 0.0, "layer": 0}


def _solid_crown(cubes: np.ndarray, leaf: np.ndarray) -> np.ndarray:
    """The crown without the gaps inside it: nobody sees them, and every one
    costs up to twelve triangles. Gaps at the edge stay."""
    out = np.pad(cubes, 1)
    for _ in range(2):
        sides = [np.roll(out, step, axis) for axis in range(3) for step in (-1, 1)]
        full = sum((s != 0).astype(np.uint8) for s in sides)
        gap = (out == 0) & (full >= 4)
        colour = np.maximum.reduce([np.where(leaf[s], s, 0) for s in sides])
        out = np.where(gap, colour, out)
    out = out[1:-1, 1:-1, 1:-1]
    # Its colours in clumps of two cubes, not cube by cube: faces of one colour
    # are drawn together.
    kinds = np.unique(out[leaf[out]])
    if len(kinds):
        ix, iy, iz = np.ogrid[tuple(slice(0, n) for n in out.shape)]
        clump = kinds[hash3(ix // 2, iy // 2, iz // 2, len(kinds)) % len(kinds)]
        out = np.where(leaf[out], clump, out)
    return out


def blobs(colours: Sequence[int], size: int = 6, seed: int = 0) -> Pattern:
    """Soft patches of colour about `size` cubes across, the same on every
    height: lawns and sand that look grown, and cost far fewer triangles than a
    colour for every cube. Whole numbers only, so every machine draws the same."""

    def f(ix, iy, iz):
        shape = np.broadcast(ix, iy, iz).shape
        cx, cz = np.floor_divide(ix, size), np.floor_divide(iz, size)
        u, w = ix - cx * size, iz - cz * size

        def corner(a: int, b: int):
            return hash3(cx + a, 0, cz + b, seed).astype(np.int64) % 256

        value = ((corner(0, 0) * (size - u) + corner(1, 0) * u) * (size - w)
                 + (corner(0, 1) * (size - u) + corner(1, 1) * u) * w)
        n = len(colours)
        # Values crowd the middle: stretched, so every colour gets its share.
        band = np.clip((value * 2 // (size * size) - 128) * n // 256, 0, n - 1)
        return np.broadcast_to(np.asarray(colours, np.uint8)[band], shape)

    return f


def courses(colours: Sequence[int], length: int = 2, seed: int = 0) -> Pattern:
    """Brickwork a cube high: a colour for each brick, every other row shifted
    by half of one. At 0.25 m a line of mortar would be as thick as a brick."""

    def f(ix, iy, iz):
        unit = (ix + iz + (iy % 2) * (length // 2)) // length
        return np.asarray(colours, np.uint8)[hash3(unit, iy, 0, seed) % len(colours)]

    return f


def trimmed(grid: Layer) -> Layer:
    """The grid cut down to what is in it (and its lowest row, whose
    undersides are never drawn, kept at the bottom)."""
    full = np.nonzero(grid.v)
    lo = [int(a.min()) for a in full]
    hi = [int(a.max()) + 1 for a in full]
    out = Layer.__new__(Layer)
    out.voxel, out.palette, out._made = grid.voxel, grid.palette, grid._made
    out.lo = tuple(grid.lo[k] + lo[k] * grid.voxel for k in range(3))
    out.v = grid.v[lo[0]:hi[0], lo[1]:hi[1], lo[2]:hi[2]].copy()
    out.shape = out.v.shape
    return out


def manifest(title: str, about: str, preset: str = "pastel", horizon: str = "hills", **environment) -> dict:
    env = {
        "gravity": -9.81,
        "sky_colors": {"top": "#7fb2e8", "horizon": "#dcecf7", "ground": "#8a9a7a"},
        "sun": {"yaw": 35, "elevation": 50, "color": "#fff1da", "energy": 1.25},
        "ambient": {"color": "#e8f0ff", "energy": 0.6},
        "edges": "crisp",
        "skybox": {"preset": preset, "horizon": horizon},
    }
    for key, value in environment.items():
        if key == "skybox":
            env["skybox"] = {**env["skybox"], **value}
        else:
            env[key] = value
    return {"title": title, "description": about, "spawn": "start", "environment": env}
