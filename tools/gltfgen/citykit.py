"""Neon City kit: building and prop recipes on the voxel kit
for a night city, drawn per 96 m cell and seeded, so every OS writes the
same bytes.

A Block is one cell's world as the recipes draw it: a street grid of
0.25 m cubes from the ground to STREET_TOP (pavements, shop fronts, signs,
lamps, stairs) and a tower grid of 0.5 m cubes above it (shafts, window
grids, crowns, billboards). Recipes take metres and paint both grids at
once (each keeps what falls inside it), and record colliders and lights:

    b = Block(x0, z0, top=120, seed=7)
    streets(b, [(0, 6), (90, 96)], [(0, 6), (44, 52), (90, 96)])
    podium(b, (10, 10, 40, 40), 8, faces="ns", rng=b.rng)
    tower(b, (14, 14, 36, 36), 8, 96, rng=b.rng, edge="pink")

The same drawing makes every streaming tier (voxel-spaces.md#districts):
the near district meshes the two grids; coarse() turns them into the 1 m
mid copy and the 4 m skyline copy, where lit windows and neon win over
plain wall so the city still reads as lit from far away.

Facing names: "n" looks to -Z, "s" to +Z, "e" to +X, "w" to -X.
"""

from __future__ import annotations

import math
import random
from collections.abc import Sequence

import numpy as np

from voxel import AIR, Palette, VoxelGrid, hash3, noise, slabs
from voxfont import text_rows, text_width

CELL = 96.0
GROUND = -0.5  # asphalt runs from here to 0
STREET_VOXEL = 0.25
TOWER_VOXEL = 0.5
STREET_TOP = 12.0  # street grid below, tower grid above
FLOOR = 3.5  # storey height of window grids
PAVEMENT = 0.25  # kerb height
ROAD_MIN = 6.0  # streets this wide have lines and crossings (half an avenue counts)
DASH = 3.0  # the middle line's dashes, and the gaps between them
CROSSING = 2.5  # a zebra crossing's depth
CROSSING_GAP = 0.5  # between a crossing and the junction

NEON = {"pink": "#ff2bd6", "cyan": "#19f0ff", "purple": "#a24bff", "amber": "#ffb020",
        "green": "#3cff8a", "red": "#ff3048", "blue": "#3a7bff"}
NEON_NAMES = tuple(NEON)
# Neon is bright, and at street level it lights what is round it (spill).
# Each colour also comes "flat" (no spill: tower edges and crowns, where
# baked light would only cost triangles), and as a slow blink, a pulse and
# a scrolling version for signs that move.
NEON_SETTINGS = {"strength": 2.4}
NEON_SPILL = {"radius": 2.5, "strength": 1.0}
NEON_VARIANTS = {"": {"spill": NEON_SPILL}, "_flat": {}, "_blink": {"anim": {"kind": "blink", "speed": 0.8}},
                 "_pulse": {"anim": {"kind": "pulse", "speed": 0.6}},
                 "_scroll": {"anim": {"kind": "scroll", "speed": 0.7}}}
# Windows glow dimmer than neon, so signs stay the brightest thing in view.
WINDOWS = {"win_warm": "#b8874a", "win_cool": "#5f8fb8", "win_white": "#9aa2c4"}
WINDOW_SETTINGS = {"strength": 0.7}
SOLID = (
    ("asphalt", "#1b1d26"), ("asphalt2", "#20222c"), ("asphalt3", "#17181f"),
    ("curb", "#3a3d4c"), ("walk", "#2c2f3b"), ("walk2", "#262935"), ("tile", "#34384a"),
    ("wall", "#252a3d"), ("wall2", "#2d3249"), ("wall3", "#1f2233"), ("trim", "#3b4160"),
    ("glass", "#0d1424"), ("metal", "#4a5068"), ("metal_d", "#33384c"), ("rail", "#5b6280"),
    ("white", "#c9ccd8"), ("roof", "#1c1f2c"), ("ac", "#596075"), ("cable", "#0b0c12"),
    ("concrete", "#3e4152"), ("brick", "#3a2a34"), ("wood", "#4a3328"), ("cloth_a", "#7a2f52"),
    ("cloth_b", "#2f5f7a"), ("cloth_c", "#7a6a2f"), ("leaf", "#1d3b2e"), ("leaf2", "#24503a"),
    ("soil", "#2a2220"), ("car_body", "#2a2f44"), ("car_body2", "#6b2a4a"), ("car_body3", "#c9ccd8"),
)
# Lit things that are not signs, each glowing in its own colour (plain glow
# cubes all glow one warm tint) and lighting nothing round them.
GLOW = (("shop", "#8f6c46", 0.9), ("lamp", "#bfe6ff", 2.0), ("head", "#fff6dd", 1.5), ("tail", "#ff2030", 1.5))
WATER = (("puddle", "#151a2a"), ("pool", "#123048"))
HOLO = {"holo_cyan": "#19f0ff", "holo_pink": "#ff2bd6"}
# Added for Corporate Row, the Canal Quarter and the Docks, at the end of the
# palette so earlier indexes stay put.
SOLID_2 = (("office", "#141c33"), ("quay", "#4a4c5a"), ("bed", "#0c0f18"), ("container_red", "#7a2a2a"),
           ("container_blue", "#24476e"), ("container_orange", "#9a5a22"), ("container_green", "#2f5e46"),
           ("container_grey", "#555a66"), ("crane", "#b8902a"), ("boat", "#2b3a55"))
CONTAINERS = ("container_red", "container_blue", "container_orange", "container_green", "container_grey")
# Canals flow east at 0.4 m/s (the water shader moves its ripples).
CANAL = {"canal": ("#10263a", (0.4, 0.0))}
# Office floors lit whole, cooler and a little brighter than flats.
OFFICE_LIT = {"office_lit": "#93abd0", "office_warm": "#b8986c"}
OFFICE_SETTINGS = {"strength": 0.6}
OFFICE_FLOOR = 4.0  # an office storey

# coarse(): a glowing cube counts this many times when a big cube picks its
# colour, so lit windows and signs survive in the far copies.
GLOW_WEIGHT = 3


def palette(spill: bool = True) -> Palette:
    """The city's colours, always in the same order, so the near grids and
    their coarse copies share indexes. spill=False leaves neon spill out
    (the far copies: baked light is too fine to see there)."""
    p = Palette()
    for name, hx in SOLID:
        p.add(name, hx)
    for name, hx, strength in GLOW:
        p.add(name, hx, "glow", neon={"strength": strength})
    for name, hx in WATER:
        p.add(name, hx, "water")
    for name, hx in WINDOWS.items():
        p.add(name, hx, "glow", neon=dict(WINDOW_SETTINGS))
    for colour, hx in NEON.items():
        for suffix, extra in NEON_VARIANTS.items():
            settings = {**NEON_SETTINGS, **extra}
            if not spill:
                settings.pop("spill", None)
            p.add(f"n_{colour}{suffix}", hx, "glow", neon=settings)
    for name, hx in HOLO.items():
        p.add(name, hx, "glow", neon={"strength": 1.4, "holo": True, "anim": {"kind": "pulse", "speed": 0.5}})
    p.add("leaf_glow", "#2affc4", "glow", neon={"strength": 0.9})
    p.add("beacon", "#ff3048", "glow", neon={"strength": 3.0, "anim": {"kind": "blink", "speed": 0.5}})
    for name, hx in SOLID_2:
        p.add(name, hx)
    for name, (hx, flow) in CANAL.items():
        p.add(name, hx, "water", flow=flow)
    for name, hx in OFFICE_LIT.items():
        p.add(name, hx, "glow", neon=dict(OFFICE_SETTINGS))
    return p


def neon(colour: str, anim: str = "") -> str:
    """The palette name of a neon colour ("pink") in a variant: "" (lights
    what is round it), "flat" (does not), "blink", "pulse" or "scroll"."""
    if colour not in NEON:
        raise ValueError(f"neon colour {colour!r} is not one of {', '.join(NEON)}")
    name = f"n_{colour}" + (f"_{anim}" if anim else "")
    if name[len(f'n_{colour}'):] not in NEON_VARIANTS:
        raise ValueError(f"neon variant {anim!r} is not flat, blink, pulse or scroll")
    return name


# ---------------------------------------------------------------------------
# The block
# ---------------------------------------------------------------------------


class Block:
    """One cell's world: a 0.25 m street grid below STREET_TOP and a 0.5 m
    tower grid above it, plus colliders and lights, all in metres."""

    def __init__(self, x0: float, z0: float, top: float = 150.0, seed: int = 0, size: float = CELL,
                 pal: Palette | None = None, ground: float = GROUND) -> None:
        """`ground`: where the street grid starts; lower than GROUND for
        what lies below the streets (canals)."""
        self.x0, self.z0, self.size, self.top = float(x0), float(z0), float(size), float(top)
        self.palette = pal or palette()
        self.street = VoxelGrid((x0, ground, z0), (x0 + size, STREET_TOP, z0 + size), STREET_VOXEL, self.palette)
        self.towers = VoxelGrid((x0, STREET_TOP, z0), (x0 + size, top, z0 + size), TOWER_VOXEL, self.palette)
        self.colliders: list[tuple[str, tuple, tuple]] = []  # (name, centre, size)
        self.hulls: list[tuple[str, tuple, list]] = []  # (name, centre, points)
        self.lights: list[dict] = []
        self.rng = random.Random(seed)
        self.seed = seed
        # Share of the lit windows drawn (1 near; less for the far copies,
        # which then show the brightest part of the same windows).
        self.lit_scale = 1.0
        self._names: dict[str, int] = {}

    @property
    def grids(self) -> list[VoxelGrid]:
        return [self.street, self.towers]

    def local(self, x: float, z: float) -> tuple[float, float]:
        """A point given from the cell's low corner, in world metres."""
        return self.x0 + x, self.z0 + z

    def box(self, p0, p1, fill, mode: str = "set") -> int:
        """Paints both grids (each keeps the part inside it)."""
        return self.paint(p0, p1, lambda g: fill, mode)

    def paint(self, p0, p1, pattern_for, mode: str = "set") -> int:
        """Like box, with a pattern made for each grid: pattern_for(grid)."""
        return sum(g.box(*_thicken(g, p0, p1), pattern_for(g), mode) for g in self.grids if _overlaps(g, p0, p1))

    def mark(self, p0, p1, y: float, fill) -> int:
        """Paint on a floor whose top is at height y (corners in x, z)."""
        g = self.street if y <= STREET_TOP else self.towers
        return g.mark(p0, p1, y, fill)

    def extrude(self, rows, key, at, plane: str = "xy", depth: float | None = None) -> int:
        g = self.street if at[1] < STREET_TOP else self.towers
        return g.extrude(rows, key, at, plane=plane, depth=depth)

    def name(self, kind: str) -> str:
        self._names[kind] = self._names.get(kind, 0) + 1
        return f"{kind}_{self._names[kind]}"

    def collide(self, kind: str, lo, hi) -> None:
        """A box collider between corners lo and hi."""
        c = tuple((a + b) / 2 for a, b in zip(lo, hi))
        s = tuple(abs(b - a) for a, b in zip(lo, hi))
        self.colliders.append((self.name(kind), c, s))

    def ramp(self, kind: str, lo, hi, rise: str) -> None:
        """A walkable slope collider inside the box lo..hi, rising towards
        `rise` (a facing name)."""
        x0, y0, z0 = lo
        x1, y1, z1 = hi
        c = ((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)
        hx, hy, hz = (x1 - x0) / 2, (y1 - y0) / 2, (z1 - z0) / 2
        # The wedge's six corners (gltfgen.wedge_hull): the low edge, the edge
        # under the high side, then the high edge, each left to right as one
        # faces up the slope.
        fx, fz = {"n": (0, -1), "s": (0, 1), "e": (1, 0), "w": (-1, 0)}[rise]
        pts = [((fx * along - fz * side) * hx, y, (fz * along + fx * side) * hz)
               for along, y in ((-1, -hy), (1, -hy), (1, hy)) for side in (-1, 1)]
        self.hulls.append((self.name(kind), c, pts))

    def light(self, position, colour: str, energy: float = 1.0, range_m: float = 7.0, **extra) -> None:
        self.lights.append({"position": tuple(position), "color": colour, "energy": energy, "range": range_m, **extra})


def _thicken(g: VoxelGrid, p0, p1) -> tuple[list[float], list[float]]:
    """The box as drawn in grid g. Rails, cables and neon strips are a street
    cube thick, which is less than a cube of the tower grid: up there they
    are the one cube their middle lies in, instead of vanishing. Thinner
    than a street cube stays as it is, for the grid to refuse."""
    lo = [float(min(a, b)) for a, b in zip(p0, p1)]
    hi = [float(max(a, b)) for a, b in zip(p0, p1)]
    for k in range(3):
        if STREET_VOXEL <= hi[k] - lo[k] < g.voxel:
            cube = math.floor(((lo[k] + hi[k]) / 2 - g.lo[k]) / g.voxel)
            lo[k] = g.lo[k] + cube * g.voxel
            hi[k] = lo[k] + g.voxel
    return lo, hi


def _overlaps(g: VoxelGrid, p0, p1) -> bool:
    lo = [min(a, b) for a, b in zip(p0, p1)]
    hi = [max(a, b) for a, b in zip(p0, p1)]
    return all(hi[k] > g.lo[k] and lo[k] < g.lo[k] + g.shape[k] * g.voxel for k in range(3))


# ---------------------------------------------------------------------------
# Streets
# ---------------------------------------------------------------------------


def _bands_free(bands: Sequence[tuple[float, float]], size: float) -> list[tuple[float, float]]:
    """The gaps between street bands (local metres): the lots."""
    out, at = [], 0.0
    for a, b in sorted(bands):
        if a > at:
            out.append((at, a))
        at = max(at, b)
    if at < size:
        out.append((at, size))
    return out


def lots(b: Block, x_bands, z_bands) -> list[tuple[float, float, float, float]]:
    """The lots (x0, z0, x1, z1 in world metres) between street bands given
    in the cell's local metres."""
    return [(b.x0 + xa, b.z0 + za, b.x0 + xb, b.z0 + zb)
            for xa, xb in _bands_free(x_bands, b.size) for za, zb in _bands_free(z_bands, b.size)]


def streets(b: Block, x_bands, z_bands, pavement: float = 3.0, skip=(), unmarked=()) -> list[tuple]:
    """Asphalt over the whole cell, raised pavements with kerbs round every
    lot, lines and zebra crossings on the roads. x_bands / z_bands: streets
    running along Z / along X, as (from, to) in local metres. `skip` lists
    world rectangles left empty (a plaza drawn elsewhere), `unmarked` the
    bands that are no road (a canal). Returns the lots, inset by the
    pavement, for buildings."""
    x0, z0, s = b.x0, b.z0, b.size
    # Patches of 2 m: finer noise would cost a quad for every few cubes.
    asphalt = noise([b.palette["asphalt"], b.palette["asphalt2"], b.palette["asphalt3"]], [5, 3, 2], seed=3, cell=8)
    b.street.box((x0, GROUND, z0), (x0 + s, 0, z0 + s), asphalt)
    walk = slabs([b.palette["walk"], b.palette["walk2"]], size=8, seed=b.seed)
    built = []
    for lx0, lz0, lx1, lz1 in lots(b, x_bands, z_bands):
        b.street.box((lx0, 0, lz0), (lx1, PAVEMENT, lz1), walk)
        b.street.box((lx0, 0, lz0), (lx1, PAVEMENT, lz0 + 0.25), "curb")
        b.street.box((lx0, 0, lz1 - 0.25), (lx1, PAVEMENT, lz1), "curb")
        b.street.box((lx0, 0, lz0), (lx0 + 0.25, PAVEMENT, lz1), "curb")
        b.street.box((lx1 - 0.25, 0, lz0), (lx1, PAVEMENT, lz1), "curb")
        built.append((lx0 + pavement, lz0 + pavement, lx1 - pavement, lz1 - pavement))
    roads_x = [band for band in x_bands if band not in unmarked]
    roads_z = [band for band in z_bands if band not in unmarked]
    _road_marks(b, "z", roads_x, roads_z)
    _road_marks(b, "x", roads_z, roads_x)
    for rx0, rz0, rx1, rz1 in skip:
        b.street.box((rx0, GROUND, rz0), (rx1, STREET_TOP, rz1), AIR)
    return built


def _road_marks(b: Block, along: str, roads, cross) -> None:
    """White lines on the roads running along `along` ("x" or "z"): a dashed
    middle line and a zebra crossing on each side of every road in `cross`.
    A road at the cell's edge is half an avenue whose other half is the next
    cell's, so its middle is the edge. Alleys get no paint."""
    size = b.size

    def mark(at0: float, at1: float, side0: float, side1: float) -> None:
        side0, side1 = max(side0, 0.0), min(side1, size)
        lo, hi = ((side0, at0), (side1, at1)) if along == "z" else ((at0, side0), (at1, side1))
        b.street.mark((b.x0 + lo[0], b.z0 + lo[1]), (b.x0 + hi[0], b.z0 + hi[1]), 0.0, "white")

    # Where people cross: in front of each junction, if there is room for it.
    junctions = [(a, c) for a, c in cross if c - a >= ROAD_MIN]
    zebras = [a - CROSSING_GAP - CROSSING for a, _ in junctions if a > CROSSING + CROSSING_GAP]
    zebras += [c + CROSSING_GAP for _, c in junctions if c < size - CROSSING - CROSSING_GAP]
    keep_clear = list(cross) + [(z - 1.0, z + CROSSING + 1.0) for z in zebras]
    for a, c in roads:
        if c - a < ROAD_MIN:
            continue
        middle = 0.0 if a <= 0 else size if c >= size else (a + c) / 2
        half = max(middle - a, c - middle)
        for t in np.arange(0.0, size, 2 * DASH):
            if not any(t < hi and t + DASH > lo for lo, hi in keep_clear):
                mark(t, t + DASH, middle - 0.25, middle + 0.25)
        # Half-metre stripes and gaps, with one stripe on the middle line so
        # that the two halves of an avenue meet in it.
        n = int(half - 0.5)
        for z in zebras:
            for k in range(-n, n + 1):
                if -0.25 < middle + k < size + 0.25:
                    mark(z, z + CROSSING, middle + k - 0.25, middle + k + 0.25)


def puddles(b: Block, area, count: int, rng: random.Random) -> None:
    """Still water lying in the asphalt (wet streets catch the neon)."""
    x0, z0, x1, z1 = area
    for _ in range(count):
        x, z = rng.uniform(x0 + 1, x1 - 1), rng.uniform(z0 + 1, z1 - 1)
        rx, rz = rng.uniform(0.6, 2.2), rng.uniform(0.6, 2.0)
        b.street.box((x - rx, -0.25, z - rz), (x + rx, 0, z + rz), "puddle", mode="replace")


# ---------------------------------------------------------------------------
# Street furniture
# ---------------------------------------------------------------------------

_DIR = {"n": (0, -1), "s": (0, 1), "e": (1, 0), "w": (-1, 0)}


def lamp(b: Block, x: float, z: float, facing: str, height: float = 6.5, light: bool = True) -> None:
    """A street lamp on the pavement at (x, z) leaning out towards `facing`."""
    dx, dz = _DIR[facing]
    y0 = PAVEMENT
    b.box((x - 0.125, y0, z - 0.125), (x + 0.125, height, z + 0.125), "metal")
    hx, hz = x + dx * 1.5, z + dz * 1.5
    b.box((min(x, hx) - 0.125, height - 0.25, min(z, hz) - 0.125), (max(x, hx) + 0.125, height, max(z, hz) + 0.125),
          "metal")
    b.box((hx - 0.25, height - 0.5, hz - 0.25), (hx + 0.25, height - 0.25, hz + 0.25), "lamp")
    if light:
        b.light((hx, height - 0.8, hz), "#cfe9ff", 1.3, 9.0)


def ac_unit(b: Block, x: float, y: float, z: float, facing: str) -> None:
    """A wall air-conditioner (1 x 0.75 m) on a bracket, standing one cube
    off a wall towards `facing`. Only the bracket touches the wall: a box
    flat against it would shade (and split) the wall's faces all round."""
    dx, dz = _DIR[facing]
    v = TOWER_VOXEL if y >= STREET_TOP else STREET_VOXEL
    y = math.floor(y / v) * v
    if dx:
        x0 = x + v if dx > 0 else x - v - 0.5
        b.box((x0, y, z - 0.5), (x0 + 0.5, y + 0.75, z + 0.5), "ac")
        bx = x if dx > 0 else x - v
        b.box((bx, y, z - v / 2), (bx + v, y + v, z + v / 2), "metal_d")
    else:
        z0 = z + v if dz > 0 else z - v - 0.5
        b.box((x - 0.5, y, z0), (x + 0.5, y + 0.75, z0 + 0.5), "ac")
        bz = z if dz > 0 else z - v
        b.box((x - v / 2, y, bz), (x + v / 2, y + v, bz + v), "metal_d")


def cable(b: Block, a, c, sag: float = 1.0, fill="cable", step: float = STREET_VOXEL) -> list[tuple]:
    """A sagging cable between points a and c (same height); returns the
    points along it."""
    ax, ay, az = a
    cx, _, cz = c
    n = max(1, int(math.hypot(cx - ax, cz - az) / step))
    pts = []
    for i in range(n + 1):
        t = i / n
        x, z = ax + (cx - ax) * t, az + (cz - az) * t
        y = ay - sag * 4 * t * (1 - t)
        pts.append((x, y, z))
    for x, y, z in pts:
        b.box((x, y, z), (x + step, y + step, z + step), fill)
    return pts


def lanterns(b: Block, a, c, colours: Sequence[str], sag: float = 1.2, every: float = 2.5) -> None:
    """A string of glowing lanterns across a street."""
    pts = cable(b, a, c, sag)
    k = max(1, int(every / STREET_VOXEL))
    for i, (x, y, z) in enumerate(pts[k::k]):
        fill = colours[i % len(colours)]
        b.box((x - 0.25, y - 0.5, z - 0.25), (x + 0.25, y, z + 0.25), fill)


def laundry(b: Block, a, c, rng: random.Random) -> None:
    """A washing line with cloth hanging from it."""
    pts = cable(b, a, c, sag=0.4)
    for x, y, z in pts[2:-2:5]:
        if rng.random() < 0.7:
            cloth = rng.choice(("cloth_a", "cloth_b", "cloth_c", "white"))
            b.box((x, y - rng.choice((0.75, 1.0)), z), (x + 0.5, y, z + 0.25), cloth)


def vending(b: Block, x: float, z: float, facing: str, colour: str) -> None:
    """A vending machine (1 x 2 m) with its glowing front towards `facing`."""
    dx, dz = _DIR[facing]
    y0 = PAVEMENT
    if dx:
        b.box((x, y0, z - 0.5), (x + 0.75, y0 + 2, z + 0.5), "metal_d")
        fx = x + 0.75 if dx > 0 else x - 0.125
        b.box((fx, y0 + 0.5, z - 0.375), (fx + 0.125, y0 + 1.75, z + 0.375), neon(colour))
    else:
        b.box((x - 0.5, y0, z), (x + 0.5, y0 + 2, z + 0.75), "metal_d")
        fz = z + 0.75 if dz > 0 else z - 0.125
        b.box((x - 0.375, y0 + 0.5, fz), (x + 0.375, y0 + 1.75, fz + 0.125), neon(colour))
    b.collide("vending", (x - 0.5, 0, z - 0.5), (x + 0.75, y0 + 2, z + 0.75))


def bench(b: Block, x: float, z: float, along: str) -> None:
    if along == "x":
        b.box((x - 1, PAVEMENT + 0.25, z - 0.25), (x + 1, PAVEMENT + 0.5, z + 0.25), "wood")
        for ox in (-0.75, 0.5):
            b.box((x + ox, PAVEMENT, z - 0.25), (x + ox + 0.25, PAVEMENT + 0.25, z + 0.25), "metal_d")
    else:
        b.box((x - 0.25, PAVEMENT + 0.25, z - 1), (x + 0.25, PAVEMENT + 0.5, z + 1), "wood")
        for oz in (-0.75, 0.5):
            b.box((x - 0.25, PAVEMENT, z + oz), (x + 0.25, PAVEMENT + 0.25, z + oz + 0.25), "metal_d")


# ---------------------------------------------------------------------------
# Signs
# ---------------------------------------------------------------------------


def board_sign(b: Block, text: str, colour: str, centre_x: float, centre_z: float, y: float, facing: str,
               scale: float = STREET_VOXEL, back: str = "metal_d") -> None:
    """A horizontal neon sign on a dark board standing out from a wall at
    (centre_x, centre_z), read from `facing`. The letters are set into the
    board's face (flush, so they cost one quad a run, not a little box each)."""
    w = text_width(text) * scale
    h = 5 * scale
    rows = text_rows(text, mirror=facing in ("n", "e"))
    dx, dz = _DIR[facing]
    pad = scale * 2
    d = 2 * scale
    if dz:
        x0 = centre_x - w / 2
        zb = centre_z if dz > 0 else centre_z - d
        b.box((x0 - pad, y - pad, zb), (x0 + w + pad, y + h + pad, zb + d), back)
        b.extrude(rows, {"#": colour}, (x0, y, zb + (scale if dz > 0 else 0)), plane="xy", depth=scale)
    else:
        z0 = centre_z - w / 2
        xb = centre_x if dx > 0 else centre_x - d
        b.box((xb, y - pad, z0 - pad), (xb + d, y + h + pad, z0 + w + pad), back)
        b.extrude(rows, {"#": colour}, (xb + (scale if dx > 0 else 0), y, z0), plane="zy", depth=scale)


def blade_sign(b: Block, text: str, colour: str, x: float, z: float, y: float, facing: str) -> None:
    """A vertical sign sticking out of a wall at (x, z) towards `facing`:
    one letter above the next, set into both faces of a 0.75 m board, so it
    reads from both ways along the street."""
    dx, dz = _DIR[facing]
    step = 1.5
    top = y + step * len(text)
    v = STREET_VOXEL
    if dx:
        x0 = x if dx > 0 else x - 1.25
        b.box((x0, y - 0.25, z - 0.375), (x0 + 1.25, top, z + 0.375), "metal_d")
        for i, ch in enumerate(text):
            ly = y + step * (len(text) - 1 - i) + 0.125
            w = text_width(ch) * v
            cx = x0 + 0.625 - w / 2
            # "xy" columns run +x: they read the right way round from +z.
            b.extrude(text_rows(ch, mirror=True), {"#": colour}, (cx, ly, z - 0.375), plane="xy", depth=v)
            b.extrude(text_rows(ch), {"#": colour}, (cx, ly, z + 0.125), plane="xy", depth=v)
    else:
        z0 = z if dz > 0 else z - 1.25
        b.box((x - 0.375, y - 0.25, z0), (x + 0.375, top, z0 + 1.25), "metal_d")
        for i, ch in enumerate(text):
            ly = y + step * (len(text) - 1 - i) + 0.125
            w = text_width(ch) * v
            cz = z0 + 0.625 - w / 2
            # "zy" columns run +z: they read the right way round from -x.
            b.extrude(text_rows(ch, mirror=True), {"#": colour}, (x + 0.125, ly, cz), plane="zy", depth=v)
            b.extrude(text_rows(ch), {"#": colour}, (x - 0.375, ly, cz), plane="zy", depth=v)


def billboard(b: Block, x0: float, z0: float, x1: float, z1: float, y: float, height: float, colour: str,
              stripes: str, facing: str, rng: random.Random) -> None:
    """A big lit screen on a tower face: a frame of `colour` with moving
    stripes of another neon inside. (x0, z0)-(x1, z1) is the face line it
    hangs on, `facing` the way it looks."""
    dx, dz = _DIR[facing]
    t = TOWER_VOXEL
    if dz:
        zf = z1 if dz > 0 else z0 - t
        b.box((x0, y, zf), (x1, y + height, zf + t), "glass")
        b.box((x0, y, zf), (x1, y + t, zf + t), colour)
        b.box((x0, y + height - t, zf), (x1, y + height, zf + t), colour)
        b.box((x0, y, zf), (x0 + t, y + height, zf + t), colour)
        b.box((x1 - t, y, zf), (x1, y + height, zf + t), colour)
        for k in np.arange(y + 1.5, y + height - 1.0, 1.75):
            w = rng.uniform(0.3, 0.8) * (x1 - x0 - 2)
            b.box((x0 + 1, k, zf), (x0 + 1 + w, k + 0.5, zf + t), stripes)
    else:
        xf = x1 if dx > 0 else x0 - t
        b.box((xf, y, z0), (xf + t, y + height, z1), "glass")
        b.box((xf, y, z0), (xf + t, y + t, z1), colour)
        b.box((xf, y + height - t, z0), (xf + t, y + height, z1), colour)
        b.box((xf, y, z0), (xf + t, y + height, z0 + t), colour)
        b.box((xf, y, z1 - t), (xf + t, y + height, z1), colour)
        for k in np.arange(y + 1.5, y + height - 1.0, 1.75):
            w = rng.uniform(0.3, 0.8) * (z1 - z0 - 2)
            b.box((xf, k, z0 + 1), (xf + t, k + 0.5, z0 + 1 + w), stripes)


# ---------------------------------------------------------------------------
# Buildings
# ---------------------------------------------------------------------------


def window_pattern(g: VoxelGrid, seed: int, lit: float, cool: float, axis: int):
    """Ribbon windows on a wall facing along `axis` (0 = X, 2 = Z): in each
    storey of FLOOR metres a band of dark glass 2 m tall, lit in flats of
    3 m (whole metres), warm, cool or white, by a hash. A band and its lit
    flats cost a few quads a storey, and the 1 m copy keeps the lit flats
    lined up with its cubes."""
    vs, lo = g.voxel, g.lo
    pal = g.palette
    lit_cols = np.array([pal["win_warm"], pal["win_cool"], pal["win_white"]], np.uint8)
    cut = [int((1 - cool) * 0.8 * 65536), int((1 - cool * 0.5) * 65536)]
    wall, dark = pal["wall"], pal["glass"]

    def f(ix, iy, iz):
        y = lo[1] + iy * vs
        along = (lo[0] + ix * vs) if axis == 2 else (lo[2] + iz * vs)
        storey = np.floor(y / FLOOR).astype(np.int64)
        in_storey = y - storey * FLOOR
        flat = np.floor(along / 3.0).astype(np.int64)
        band = (in_storey >= 1.0) & (in_storey < 3.0)
        h = hash3(flat, storey, axis, seed)
        all_lit = hash3(0, storey, axis, seed + 7) < int(0.12 * 65536)
        on = (h < int(lit * 65536)) | all_lit
        th = hash3(flat, storey, 5, seed)
        tint = np.where(th < cut[0], lit_cols[0], np.where(th < cut[1], lit_cols[1], lit_cols[2]))
        out = np.where(band, np.where(on, tint, np.uint8(dark)), np.uint8(wall)).astype(np.uint8)
        return np.broadcast_to(out, np.broadcast(ix, iy, iz).shape)

    return f


def office_pattern(g: VoxelGrid, seed: int, lit: float, axis: int):
    """Office floors on a wall facing along `axis`: in each OFFICE_FLOOR
    storey a 2 m band of glass over dark spandrels, lit in 12 m runs (a
    floor whose lights are on), cool white or warm, with a mullion every
    3 m so a lit run reads as panes, not a slab. A storey costs a few
    quads a face."""
    vs, lo = g.voxel, g.lo
    pal = g.palette
    lit_cols = np.array([pal["office_lit"], pal["office_warm"]], np.uint8)
    spandrel, dark = pal["office"], pal["glass"]

    def f(ix, iy, iz):
        y = lo[1] + iy * vs
        along = (lo[0] + ix * vs) if axis == 2 else (lo[2] + iz * vs)
        storey = np.floor(y / OFFICE_FLOOR).astype(np.int64)
        in_storey = y - storey * OFFICE_FLOOR
        run = np.floor(along / 12.0).astype(np.int64)
        band = (in_storey >= 1.25) & (in_storey < 3.25)
        mullion = np.mod(along, 3.0) < 0.5
        on = (hash3(run, storey, axis, seed) < int(lit * 65536)) & ~mullion
        tint = np.where(hash3(run, storey, 9, seed) < int(0.7 * 65536), lit_cols[0], lit_cols[1])
        out = np.where(band, np.where(on, tint, np.uint8(dark)), np.uint8(spandrel)).astype(np.uint8)
        return np.broadcast_to(out, np.broadcast(ix, iy, iz).shape)

    return f


def snap(footprint, step: float = 1.0) -> tuple[float, float, float, float]:
    """A footprint (x0, z0, x1, z1) shrunk to whole `step`s."""
    x0, z0, x1, z1 = footprint
    return (math.ceil(x0 / step - 1e-9) * step, math.ceil(z0 / step - 1e-9) * step,
            math.floor(x1 / step + 1e-9) * step, math.floor(z1 / step + 1e-9) * step)


def tower(b: Block, footprint, y0: float, top: float, rng: random.Random, lit: float = 0.35, cool: float = 0.4,
          edge: str | None = None, crown: str | None = None, beacon: bool = True, collide: bool = True,
          office: bool = False) -> None:
    """A tower shaft from y0 to top over `footprint` (x0, z0, x1, z1):
    window grids on all four faces, neon corner edges, a setback crown with
    a neon ring and an antenna with a blinking beacon. The footprint snaps
    inwards to whole metres, so the 1 m copy keeps its square corners.
    office: glass office floors (office_pattern) instead of flats."""
    x0, z0, x1, z1 = snap(footprint)
    seed = rng.randrange(1 << 30)
    b.box((x0, y0, z0), (x1, top, z1), "office" if office else "wall")
    t = TOWER_VOXEL
    for g in b.grids:  # each grid gets its own pattern (its own cube indexes)
        if not _overlaps(g, (x0, y0, z0), (x1, top, z1)):
            continue
        v = g.voxel
        on = lit * b.lit_scale

        def pattern(k: int, axis: int):
            if office:
                return office_pattern(g, seed + k, on, axis)
            return window_pattern(g, seed + k, on, cool, axis)

        g.box((x0, y0, z0), (x1, top, z0 + v), pattern(0, 2))
        g.box((x0, y0, z1 - v), (x1, top, z1), pattern(1, 2))
        g.box((x0, y0, z0), (x0 + v, top, z1), pattern(2, 0))
        g.box((x1 - v, y0, z0), (x1, top, z1), pattern(3, 0))
    if edge:  # in the corners, flush with the walls: one long quad a face
        for ex, ez in ((x0, z0), (x1 - t, z0), (x0, z1 - t), (x1 - t, z1 - t)):
            b.box((ex, max(y0, STREET_TOP), ez), (ex + t, top, ez + t), neon(edge, "flat"))
    roof_in = 2.0 if min(x1 - x0, z1 - z0) > 8 else 1.0
    b.box((x0, top, z0), (x1, top + 0.5, z1), "trim")
    b.box((x0 + roof_in, top + 0.5, z0 + roof_in), (x1 - roof_in, top + 3, z1 - roof_in), "roof")
    if crown:
        b.box((x0 + roof_in - t, top + 2.5, z0 + roof_in - t), (x1 - roof_in + t, top + 3, z1 - roof_in + t),
              neon(crown, "flat"))
    if beacon and top + 12 < b.top:
        ax, az = (x0 + x1) / 2, (z0 + z1) / 2
        b.box((ax, top + 3, az), (ax + t, top + 10, az + t), "metal")
        b.box((ax, top + 10, az), (ax + t, top + 10.5, az + t), "beacon")
    for _ in range(int((top - y0) / 20)):  # AC units up the sides
        y = rng.uniform(y0 + 2, top - 2)
        face = rng.choice("nsew")
        if face in "ns":
            ac_unit(b, rng.uniform(x0 + 1, x1 - 1), y, z0 if face == "n" else z1, face)
        else:
            ac_unit(b, x0 if face == "w" else x1, y, rng.uniform(z0 + 1, z1 - 1), face)
    if collide:
        b.collide("tower", (x0, 0, z0), (x1, top, z1))


def shopfronts(b: Block, footprint, faces: str, rng: random.Random, signs: Sequence[str],
               height: float = 4.0) -> None:
    """Shop windows, awnings and neon board signs along the given faces of a
    building's ground floor."""
    x0, z0, x1, z1 = footprint
    y0 = PAVEMENT
    for face in faces:
        dx, dz = _DIR[face]
        length = (x1 - x0) if dz else (z1 - z0)
        start = x0 if dz else z0
        n = max(1, int(length // 5.5))
        width = length / n
        for i in range(n):
            a = start + i * width + 0.75
            c = start + (i + 1) * width - 0.75
            col = rng.choice(NEON_NAMES)
            anim = rng.choice(("", "", "pulse", "blink"))
            if dz:
                zf = z1 - 0.25 if dz > 0 else z0
                b.box((a, y0 + 0.25, zf), (c, y0 + 2.75, zf + 0.25), "shop")
                b.box((a, y0, zf), (a + 1.0, y0 + 2.5, zf + 0.25), "glass")  # door
                za = z1 + 0.25 if dz > 0 else z0 - 1.25
                b.box((a - 0.25, y0 + 3.0, za), (c + 0.25, y0 + 3.25, za + 1.0), "metal_d")
                b.box((a - 0.25, y0 + 3.0, za + (0.75 if dz > 0 else 0)), (c + 0.25, y0 + 3.25,
                      za + (1.0 if dz > 0 else 0.25)), neon(col, anim))
                if rng.random() < 0.7:
                    text = rng.choice(signs)
                    if text_width(text) * STREET_VOXEL < c - a:
                        board_sign(b, text, neon(col), (a + c) / 2, z1 + 0.25 if dz > 0 else z0 - 0.25, y0 + 3.75,
                                   face)
            else:
                xf = x1 - 0.25 if dx > 0 else x0
                b.box((xf, y0 + 0.25, a), (xf + 0.25, y0 + 2.75, c), "shop")
                b.box((xf, y0, a), (xf + 0.25, y0 + 2.5, a + 1.0), "glass")
                xa = x1 + 0.25 if dx > 0 else x0 - 1.25
                b.box((xa, y0 + 3.0, a - 0.25), (xa + 1.0, y0 + 3.25, c + 0.25), "metal_d")
                b.box((xa + (0.75 if dx > 0 else 0), y0 + 3.0, a - 0.25),
                      (xa + (1.0 if dx > 0 else 0.25), y0 + 3.25, c + 0.25), neon(col, anim))
                if rng.random() < 0.7:
                    text = rng.choice(signs)
                    if text_width(text) * STREET_VOXEL < c - a:
                        board_sign(b, text, neon(col), x1 + 0.25 if dx > 0 else x0 - 0.25, (a + c) / 2, y0 + 3.75,
                                   face)


def podium(b: Block, footprint, height: float, faces: str, rng: random.Random, signs: Sequence[str],
           blades: int = 1, collide: bool = True) -> None:
    """A shop podium: dark walls up to `height`, a trim band, shopfronts and
    signs on `faces`, blade signs and AC units. The footprint snaps inwards
    to whole metres (see tower)."""
    x0, z0, x1, z1 = footprint = snap(footprint)
    b.box((x0, PAVEMENT, z0), (x1, height, z1), "wall2")
    b.box((x0, height - 0.5, z0), (x1, height, z1), "trim")  # flush: a band, not a ledge
    shopfronts(b, footprint, faces, rng, signs)
    for _ in range(blades):
        face = rng.choice(faces)
        text = rng.choice([s for s in signs if len(s) <= 6] or signs)
        col = neon(rng.choice(NEON_NAMES), rng.choice(("", "pulse")))
        if face in "ns":
            x = rng.uniform(x0 + 2, x1 - 2)
            blade_sign(b, text, col, x, z0 if face == "n" else z1, 4.5, face)
        else:
            z = rng.uniform(z0 + 2, z1 - 2)
            blade_sign(b, text, col, x0 if face == "w" else x1, z, 4.5, face)
    for face in faces:  # an air-conditioner a face
        y = rng.uniform(4.5, max(4.6, height - 1))
        if face in "ns":
            ac_unit(b, rng.uniform(x0 + 1, x1 - 1), y, z0 if face == "n" else z1, face)
        else:
            ac_unit(b, x0 if face == "w" else x1, y, rng.uniform(z0 + 1, z1 - 1), face)
    if collide:
        b.collide("podium", (x0, 0, z0), (x1, height, z1))


def walkway(b: Block, lo, hi, y: float, rails: str = "xz", glow: str | None = "cyan") -> None:
    """An elevated deck (0.5 m thick) at height y over the rectangle lo-hi
    (x, z), with rails along its long sides and a neon strip under it."""
    x0, z0 = lo
    x1, z1 = hi
    b.box((x0, y - 0.5, z0), (x1, y, z1), "metal_d")
    b.mark(lo, hi, y, "tile")
    long_x = (x1 - x0) >= (z1 - z0)
    # The neon strip is the deck's outer edge (flush: a ledge would shade
    # unevenly and cost a quad a cube).
    if long_x:
        for zr in (z0, z1 - 0.25):
            b.box((x0, y, zr), (x1, y + 1.0, zr + 0.25), "rail")
        if glow:
            b.box((x0, y - 0.5, z0), (x1, y - 0.25, z0 + 0.25), neon(glow, "flat"))
            b.box((x0, y - 0.5, z1 - 0.25), (x1, y - 0.25, z1), neon(glow, "flat"))
    else:
        for xr in (x0, x1 - 0.25):
            b.box((xr, y, z0), (xr + 0.25, y + 1.0, z1), "rail")
        if glow:
            b.box((x0, y - 0.5, z0), (x0 + 0.25, y - 0.25, z1), neon(glow, "flat"))
            b.box((x1 - 0.25, y - 0.5, z0), (x1, y - 0.25, z1), neon(glow, "flat"))
    b.collide("walkway", (x0, y - 0.5, z0), (x1, y, z1))
    if long_x:
        b.collide("rail", (x0, y, z0), (x1, y + 1.0, z0 + 0.25))
        b.collide("rail", (x0, y, z1 - 0.25), (x1, y + 1.0, z1))
    else:
        b.collide("rail", (x0, y, z0), (x0 + 0.25, y + 1.0, z1))
        b.collide("rail", (x1 - 0.25, y, z0), (x1, y + 1.0, z1))


def stairs(b: Block, x: float, z: float, width: float, y0: float, y1: float, rise: str,
           step: float = STREET_VOXEL) -> tuple[float, float]:
    """A flight of steps from (x, z) at y0 rising to y1 towards `rise`, each
    step `step` up and twice that on (a cube of the grid drawn into); a
    ramp collider walks it. Returns where the flight ends (x, z)."""
    dx, dz = _DIR[rise]
    steps = int(round((y1 - y0) / step))
    on = 2 * step
    run = steps * on
    for i in range(steps):
        ya = y0 + i * step
        if dz:
            za = z + dz * i * on
            b.box((x, ya, min(za, za + dz * on)), (x + width, ya + step, max(za, za + dz * on)), "concrete")
        else:
            xa = x + dx * i * on
            b.box((min(xa, xa + dx * on), ya, z), (max(xa, xa + dx * on), ya + step, z + width), "concrete")
    if dz:
        lo, hi = (x, y0, min(z, z + dz * run)), (x + width, y1, max(z, z + dz * run))
        end = (x, z + dz * run)
    else:
        lo, hi = (min(x, x + dx * run), y0, z), (max(x, x + dx * run), y1, z + width)
        end = (x + dx * run, z)
    b.ramp("stairs", lo, hi, rise)
    return end


def glow_tree(b: Block, x: float, y: float, z: float, rng: random.Random, size: float = 2.5) -> None:
    """A garden tree with glowing leaves: a trunk and a lumpy canopy."""
    trunk = size * 1.2
    b.box((x - 0.25, y, z - 0.25), (x + 0.25, y + trunk, z + 0.25), "wood")
    g = b.street if y + trunk + size < STREET_TOP else b.towers
    # Leaves in clumps of two cubes, no holes: every hole or lone cube
    # would cost its own quads.
    leaves = noise([b.palette["leaf"], b.palette["leaf2"], b.palette["leaf_glow"]], [5, 3, 1],
                   seed=rng.randrange(1000), cell=2)
    g.ellipsoid((x, y + trunk + size * 0.5, z), (size, size * 0.8, size), leaves)


def planter(b: Block, x0: float, z0: float, x1: float, z1: float, y: float) -> None:
    b.box((x0, y, z0), (x1, y + 0.5, z1), "concrete")
    b.box((x0 + 0.25, y + 0.25, z0 + 0.25), (x1 - 0.25, y + 0.5, z1 - 0.25), "soil")


def sky_bridge(b: Block, lo, hi, y: float, glow: str = "cyan") -> None:
    """A closed glass bridge between two towers, 3 m tall from y over the
    rectangle lo-hi (x, z): a lit window strip down both long sides and a
    neon edge under them (all flush: one quad a run)."""
    x0, z0 = lo
    x1, z1 = hi
    b.box((x0, y, z0), (x1, y + 3.0, z1), "glass")
    b.box((x0, y + 2.5, z0), (x1, y + 3.0, z1), "trim")
    long_x = (x1 - x0) >= (z1 - z0)
    t = TOWER_VOXEL
    if long_x:
        for za, zb in ((z0, z0 + t), (z1 - t, z1)):
            b.box((x0, y + 1.0, za), (x1, y + 2.0, zb), "office_lit")
            b.box((x0, y, za), (x1, y + t, zb), neon(glow, "flat"))
    else:
        for xa, xb in ((x0, x0 + t), (x1 - t, x1)):
            b.box((xa, y + 1.0, z0), (xb, y + 2.0, z1), "office_lit")
            b.box((xa, y, z0), (xb, y + t, z1), neon(glow, "flat"))
    b.collide("sky_bridge", (x0, y, z0), (x1, y + 3.0, z1))


def holo_ad(b: Block, x: float, z: float, facing: str, colour: str = "holo_cyan", stripe: str = "holo_pink",
            width: float = 5.0, height: float = 3.0, y: float = 2.5) -> None:
    """A hologram advert on a pole: a flat panel of holo light facing
    `facing` (it reads from both sides), with stripes of a second colour."""
    dx, dz = _DIR[facing]
    v = STREET_VOXEL
    b.box((x - v / 2, PAVEMENT, z - v / 2), (x + v / 2, y, z + v / 2), "metal_d")
    if dz:
        b.box((x - width / 2, y, z - v / 2), (x + width / 2, y + height, z + v / 2), colour)
        for k in (0.75, 1.75):
            b.box((x - width / 2 + 0.5, y + k, z - v / 2), (x + width / 2 - 0.5, y + k + 0.25, z + v / 2), stripe)
    else:
        b.box((x - v / 2, y, z - width / 2), (x + v / 2, y + height, z + width / 2), colour)
        for k in (0.75, 1.75):
            b.box((x - v / 2, y + k, z - width / 2 + 0.5), (x + v / 2, y + k + 0.25, z + width / 2 - 0.5), stripe)
    b.collide("holo_pole", (x - v / 2, 0, z - v / 2), (x + v / 2, y, z + v / 2))


def containers(b: Block, x0: float, z0: float, x1: float, z1: float, rng: random.Random, levels: int = 3) -> None:
    """A yard of shipping containers (6 x 2.5 x 2.5 m, along X) in stacks of
    up to `levels`, in pairs of rows with a 2 m lane between pairs. Each
    stack is one collider."""
    length, size = 6.0, 2.5
    z = z0
    row = 0
    while z + size <= z1:
        x = x0
        while x + length <= x1:
            h = rng.randint(1, levels) if rng.random() < 0.85 else 0
            for k in range(h):
                b.box((x, PAVEMENT + k * size, z), (x + length, PAVEMENT + (k + 1) * size, z + size),
                      rng.choice(CONTAINERS))
            if h:
                b.collide("container", (x, 0, z), (x + length, PAVEMENT + h * size, z + size))
            x += length + 0.5
        row += 1
        z += size + (2.0 if row % 2 == 0 else 0.0)


def crane(b: Block, x: float, z: float, reach: float, height: float = 30.0, facing: str = "s") -> None:
    """A quayside gantry crane standing at (x, z): two pairs of legs 10 m
    apart, a beam at `height` running `reach` metres out towards `facing`
    (over the water) with a trolley and a cab, and a beacon on top."""
    dx, dz = _DIR[facing]
    t = TOWER_VOXEL
    if dz:
        z_back = z if dz > 0 else z - 10.0
        legs = [(x - 4, z_back), (x + 3, z_back), (x - 4, z_back + 9), (x + 3, z_back + 9)]
    else:
        x_back = x if dx > 0 else x - 10.0
        legs = [(x_back, z - 4), (x_back, z + 3), (x_back + 9, z - 4), (x_back + 9, z + 3)]
    for lx, lz in legs:
        b.box((lx, PAVEMENT, lz), (lx + 1, height, lz + 1), "crane")
        b.collide("crane_leg", (lx, 0, lz), (lx + 1, height, lz + 1))
    if dz:
        za, zb = (z_back - 4, z_back + 10 + reach) if dz > 0 else (z_back - reach, z_back + 14)
        for bx in (x - 4, x + 3):
            b.box((bx, height, za), (bx + 1, height + 1.5, zb), "crane")
        tz = z_back + 10 + reach * 0.6 if dz > 0 else z_back - reach * 0.6
        b.box((x - 3, height - 1.5, tz), (x + 3, height, tz + 3), "metal_d")  # trolley
        b.box((x - 4, height - 3, z_back + 9), (x - 1, height, z_back + 11), "metal")  # cab
        b.box((x - 3.5, height - 2.25, z_back + 10.75), (x - 1.5, height - 1.0, z_back + 11), "win_white")
        b.box((x - 0.25, height + 1.5, z_back + 4), (x + t - 0.25, height + 2, z_back + 4 + t), "beacon")
    else:
        xa, xb = (x_back - 4, x_back + 10 + reach) if dx > 0 else (x_back - reach, x_back + 14)
        for bz in (z - 4, z + 3):
            b.box((xa, height, bz), (xb, height + 1.5, bz + 1), "crane")
        tx = x_back + 10 + reach * 0.6 if dx > 0 else x_back - reach * 0.6
        b.box((tx, height - 1.5, z - 3), (tx + 3, height, z + 3), "metal_d")
        b.box((x_back + 9, height - 3, z - 4), (x_back + 11, height, z - 1), "metal")
        b.box((x_back + 10.75, height - 2.25, z - 3.5), (x_back + 11, height - 1.0, z - 1.5), "win_white")
        b.box((x_back + 4, height + 1.5, z - 0.25), (x_back + 4 + t, height + 2, z + t - 0.25), "beacon")


# ---------------------------------------------------------------------------
# Small models (traffic)
# ---------------------------------------------------------------------------


def car(pal: Palette, body: str = "car_body", underglow: str = "cyan") -> VoxelGrid:
    """A flying car, 4 m long along -Z (its front), on 0.25 m cubes: a body
    with a cabin, lights set into its ends and a glowing belly (flush
    parts, so it stays near a hundred triangles: lanes draw hundreds)."""
    g = VoxelGrid((-1.0, -0.25, -2.0), (1.0, 1.25, 2.0), 0.25, pal)
    g.box((-1.0, -0.25, -2.0), (1.0, 0.0, 2.0), neon(underglow, "flat"))
    g.box((-1.0, 0.0, -2.0), (1.0, 0.75, 2.0), body)
    g.box((-0.75, 0.75, -1.0), (0.75, 1.25, 1.0), "glass")
    g.box((-1.0, 0.25, -2.0), (1.0, 0.5, -1.75), "head")
    g.box((-1.0, 0.25, 1.75), (1.0, 0.5, 2.0), "tail")
    return g


def bus(pal: Palette) -> VoxelGrid:
    """A long sky bus (9 m) with a lit window band."""
    g = VoxelGrid((-1.25, -0.25, -4.5), (1.25, 2.0, 4.5), 0.25, pal)
    g.box((-1.25, -0.25, -4.5), (1.25, 0.0, 4.5), neon("purple", "flat"))
    g.box((-1.25, 0.0, -4.5), (1.25, 2.0, 4.5), "car_body3")
    g.box((-1.25, 1.0, -4.0), (1.25, 1.5, 4.0), "win_warm")
    g.box((-1.25, 0.5, -4.5), (1.25, 1.0, -4.25), "head")
    g.box((-1.25, 0.5, 4.25), (1.25, 1.0, 4.5), "tail")
    return g


def boat(pal: Palette, glow: str = "cyan") -> VoxelGrid:
    """A canal water taxi, 5 m long along -Z: a low hull with a neon
    waterline, a lit cabin and lights set into its ends. 1.25 m tall, so it
    passes under the canal bridges."""
    g = VoxelGrid((-1.0, 0.0, -2.5), (1.0, 1.25, 2.5), 0.25, pal)
    g.box((-1.0, 0.0, -2.5), (1.0, 0.25, 2.5), neon(glow, "flat"))
    g.box((-1.0, 0.25, -2.5), (1.0, 0.5, 2.5), "boat")
    g.box((-0.75, 0.5, -1.0), (0.75, 1.25, 1.5), "glass")
    g.box((-0.75, 0.75, -1.0), (0.75, 1.0, 1.5), "win_warm")
    g.box((-1.0, 0.25, -2.5), (1.0, 0.5, -2.25), "head")
    g.box((-1.0, 0.25, 2.25), (1.0, 0.5, 2.5), "tail")
    return g


# ---------------------------------------------------------------------------
# Far copies
# ---------------------------------------------------------------------------


def coarse(grids: Sequence[VoxelGrid], voxel: float, lo, hi, pal: Palette, fill_share: float = 0.5) -> VoxelGrid:
    """One grid of `voxel` cubes over lo-hi from finer grids: a big cube is
    filled where at least `fill_share` of its small cubes are (so thin
    things, which would be lumps far away, drop out), with their most
    common colour, glowing colours counting GLOW_WEIGHT times (lit
    windows and neon stay visible from far away). Each grid's cubes must
    line up with the big ones; grids are taken in order, the first filling
    a big cube keeps it."""
    out = VoxelGrid(lo, hi, voxel, pal)
    weights = np.ones(256, np.int64)
    for i in range(1, len(pal)):
        if pal.material[i] == "glow":
            weights[i] = GLOW_WEIGHT
    for g in grids:
        f = int(round(voxel / g.voxel))
        if f < 1 or abs(f * g.voxel - voxel) > 1e-9:
            raise ValueError(f"{g.voxel} m cubes do not divide {voxel} m cubes")
        a, n, s = [], [], []
        for k in range(3):
            g_hi = g.lo[k] + g.shape[k] * g.voxel
            first = max(0, math.ceil((g.lo[k] - out.lo[k]) / voxel - 1e-9))
            last = min(out.shape[k], math.floor((g_hi - out.lo[k]) / voxel + 1e-9))
            start = (out.lo[k] + first * voxel - g.lo[k]) / g.voxel
            if abs(start - round(start)) > 1e-6:
                raise ValueError("grid cubes do not line up with the coarse cubes")
            a.append(first)
            n.append(max(0, last - first))
            s.append(int(round(start)))
        if min(n) <= 0:
            continue
        sub = g.v[s[0]:s[0] + n[0] * f, s[1]:s[1] + n[1] * f, s[2]:s[2] + n[2] * f]
        blocks = sub.reshape(n[0], f, n[1], f, n[2], f).transpose(0, 2, 4, 1, 3, 5).reshape(n[0], n[1], n[2], -1)
        filled = np.count_nonzero(blocks, axis=-1)
        keep = filled >= max(1, int(math.ceil(fill_share * f ** 3)))
        if not keep.any():
            continue
        best = np.zeros(keep.shape, np.uint8)
        best_n = np.zeros(keep.shape, np.int64)
        for colour in np.unique(blocks):
            if colour == AIR:
                continue
            score = np.count_nonzero(blocks == colour, axis=-1) * weights[colour]
            better = score > best_n
            best[better] = colour
            best_n[better] = score[better]
        view = out.v[a[0]:a[0] + n[0], a[1]:a[1] + n[1], a[2]:a[2] + n[2]]
        take = keep & (view == AIR)
        view[take] = best[take]
    return out


def stamp(grid: VoxelGrid, model, at, turns: int = 0) -> int:
    """A .vox model (vox_import.read_vox) placed with its low corner at
    `at`, turned `turns` quarter turns about +Y; every file colour must be a
    colour of the city palette (any material), so props share the city's
    neon and windows. Raises ValueError naming a colour that is not."""
    cubes = model.to_space()
    if turns % 4:
        cubes = np.rot90(cubes, -(turns % 4), axes=(0, 2))
    lut = np.zeros(256, np.uint8)
    pal = grid.palette
    by_hex: dict[str, int] = {}
    for i in range(1, len(pal)):
        by_hex.setdefault(pal.hex[i], i)
    for colour in np.unique(cubes):
        if colour == AIR:
            continue
        hx = "#%02x%02x%02x" % tuple(model.palette[int(colour) - 1][:3])
        if hx not in by_hex:
            raise ValueError(f"prop colour {hx} is not in the city palette")
        lut[colour] = by_hex[hx]
    return grid.place(cubes, grid.index(at), lut=lut)
