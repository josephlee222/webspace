"""Neon City's districts (0.4.0 M24-C): the 6 x 6 cell map and how each
kind of district draws a 96 m cell with the city kit (tools/gltfgen/
citykit.py).

Every cell is drawn once, in a Block (0.25 m streets, 0.5 m towers), and
that one drawing makes all three streaming tiers (CellScene):

    near  districts/near_<cell>.glb   the Block's grids, colliders and lamps
    mid   districts/mid_<cell>.glb    a 1 m copy, one draw call a material
    far   districts/far_<cell>.glb    a 4 m copy, always loaded

A near district covers its mid tile and a mid tile its far one, so the app
draws each cell exactly once and swaps a copy only when the finer one is
ready. Cells whose district is not built yet (DRAWN) get a filler drawing:
their mid tile carries the towers' colliders, so nobody walks through it.

Cells are named like a map, columns A to F west to east and rows 1 to 6
north to south; the Spire stands where C3, D3, C4 and D4 meet (0, 0).
"""

from __future__ import annotations

import functools
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "tools" / "gltfgen"))

import citykit as ck  # noqa: E402
from spacegen import SpaceScene  # noqa: E402
from vox_import import read_vox  # noqa: E402

COLS = "ABCDEF"
ROWS = 6
CELL = ck.CELL
HALF = CELL * len(COLS) / 2  # 288 m: the city runs from -HALF to HALF
TOP = 152.0  # the tallest tower top, beacons included
PLAZA = 30.0  # the Spire's plaza (base scene) runs from -PLAZA to PLAZA
RING = 12.0  # the avenue round the plaza

# Which district each cell belongs to (the Neon City plan's map).
KINDS = {
    "A1": "gardens", "B1": "gardens", "C1": "stacks", "D1": "stacks", "E1": "stacks", "F1": "stacks",
    "A2": "stacks", "B2": "stacks", "C2": "stacks", "D2": "stacks", "E2": "stacks", "F2": "stacks",
    "A3": "market", "B3": "market", "C3": "spire", "D3": "spire", "E3": "corporate", "F3": "corporate",
    "A4": "market", "B4": "market", "C4": "spire", "D4": "spire", "E4": "corporate", "F4": "corporate",
    "A5": "canal", "B5": "canal", "C5": "canal", "D5": "canal", "E5": "docks", "F5": "docks",
    "A6": "canal", "B6": "canal", "C6": "canal", "D6": "canal", "E6": "docks", "F6": "docks",
}
# Districts with their own drawing so far; the rest are filler until theirs lands.
DRAWN = ("spire", "market", "stacks", "gardens")

# Streaming radii (metres from a chunk's box): near districts round the
# walker (a cell's own street, and its neighbours' near the edges), the 1 m
# ring a few blocks out, the 4 m copies always. Each view stays near 350k
# triangles at Medium (docs/performance.md); the app shortens them further
# on weaker tiers (QualityManager.ring_scale()).
NEAR = (40.0, 60.0)
MID = (250.0, 300.0)
FAR = (10000.0, 10000.0)
# Triangle budgets per file (docs/performance.md: one near district, one
# mid tile).
NEAR_TRI_MAX = 200_000
MID_TRI_MAX = 25_000
FAR_TRI_MAX = 6_000
# The 1 m and 4 m copies light this share of the windows lit up close (the
# same windows: some go dark as a copy swaps in, none light up).
FAR_LIT = 0.55
MID_FILL = 0.55  # share of a 1 m cube's small cubes that must be filled
# Mid tiles mesh in quarters, so the camera culls the parts behind it.
MID_CHUNK = CELL / 2

SIGNS = ("NOODLES", "RAMEN", "ARCADE", "HOTEL", "24H", "BAR", "CYBER", "SUSHI", "TECH", "CLUB", "TEA",
         "KARAOKE", "DUMPLING", "MAGLEV", "BIO", "REPAIR", "PHONE", "NOVA", "PARTS", "CAFE")


PROPS = HERE / "props"
_props: dict = {}


def prop(name: str):
    """A hero prop from props/<name>.vox (props.py made the first ones)."""
    if name not in _props:
        _props[name] = read_vox((PROPS / f"{name}.vox").read_bytes())[0]
    return _props[name]


def place(b: ck.Block, name: str, x: float, z: float, turns: int = 0, y: float = ck.PAVEMENT) -> None:
    """Stamps a prop standing on y with its centre at (x, z), turned
    `turns` quarter turns, and gives it a box collider."""
    m = prop(name)
    sx, sz_file, sy = m.size  # the file's x, depth and height
    w, d = (sx, sz_file) if turns % 2 == 0 else (sz_file, sx)
    v = ck.STREET_VOXEL
    lo = (x - w * v / 2, y, z - d * v / 2)
    ck.stamp(b.street, m, lo, turns)
    b.collide(name, lo, (lo[0] + w * v, y + sy * v, lo[2] + d * v))


def cells() -> list[str]:
    return [f"{c}{r}" for r in range(1, ROWS + 1) for c in COLS]


def origin(cell: str) -> tuple[float, float]:
    """The cell's low corner (x0, z0) in metres."""
    col, row = COLS.index(cell[0]), int(cell[1:]) - 1
    return -HALF + col * CELL, -HALF + row * CELL


def centre(cell: str) -> tuple[float, float]:
    x0, z0 = origin(cell)
    return x0 + CELL / 2, z0 + CELL / 2


def drawn(cell: str) -> bool:
    return KINDS[cell] in DRAWN


def seed(cell: str) -> int:
    return 1000 + COLS.index(cell[0]) * 31 + int(cell[1:]) * 7


def _local(bands_world, lo: float) -> list[tuple[float, float]]:
    """World street bands as the cell's local bands (clipped to it)."""
    out = []
    for a, b in bands_world:
        a, b = max(a - lo, 0.0), min(b - lo, CELL)
        if b > a:
            out.append((a, b))
    return out


def _border(lo: float) -> list[tuple[float, float]]:
    """The two half-avenues on a cell's edges (6 m each side of a border)."""
    return [(lo, lo + 6.0), (lo + CELL - 6.0, lo + CELL)]


# ---------------------------------------------------------------------------
# Spire Plaza: wide avenues round the plaza, tall towers with crowns,
# billboards facing the Spire.
# ---------------------------------------------------------------------------

SPIRE_BANDS = [(-96.0, -90.0), (-72.0, -64.0), (-PLAZA - RING, -PLAZA), (PLAZA, PLAZA + RING), (64.0, 72.0),
               (90.0, 96.0)]


def draw_spire(b: ck.Block) -> None:
    rng = b.rng
    lots = ck.streets(b, _local(SPIRE_BANDS, b.x0), _local(SPIRE_BANDS, b.z0), pavement=3.0,
                      skip=[(-PLAZA, -PLAZA, PLAZA, PLAZA)])
    for x0, z0, x1, z1 in lots:
        if max(abs(x0), abs(x1)) <= PLAZA and max(abs(z0), abs(z1)) <= PLAZA:
            continue  # the plaza (base scene)
        cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
        # Faces towards the streets on every side; the face towards the
        # Spire gets a billboard.
        podium_h = rng.choice((8.0, 10.0))
        ck.podium(b, (x0, z0, x1, z1), podium_h, "nsew", rng, SIGNS, blades=1)
        inset = 1.5
        near = min(abs(cx), abs(cz))
        top = rng.choice((96.0, 112.0, 126.0, 140.0)) if near < 70 else rng.choice((64.0, 78.0, 92.0))
        edge = rng.choice(("pink", "purple", "blue", "cyan"))
        ck.tower(b, (x0 + inset, z0 + inset, x1 - inset, z1 - inset), podium_h, top, rng, lit=0.32, cool=0.6,
                 edge=edge, crown=rng.choice(ck.NEON_NAMES), collide=False)
        b.collide("tower", (x0 + inset, 0, z0 + inset), (x1 - inset, top, z1 - inset))
        # Billboard on the face looking at the Spire (towards 0, 0).
        if abs(cx) > abs(cz):
            face = "w" if cx > 0 else "e"
            xf = x0 + inset if face == "w" else x1 - inset
            ck.billboard(b, xf, cz - 5, xf, cz + 5, rng.uniform(22, 40), 10.0, ck.neon(rng.choice(ck.NEON_NAMES), "flat"),
                         ck.neon(rng.choice(ck.NEON_NAMES), "scroll"), face, rng)
        else:
            face = "n" if cz > 0 else "s"
            zf = z0 + inset if face == "n" else z1 - inset
            ck.billboard(b, cx - 5, zf, cx + 5, zf, rng.uniform(22, 40), 10.0, ck.neon(rng.choice(ck.NEON_NAMES), "flat"),
                         ck.neon(rng.choice(ck.NEON_NAMES), "scroll"), face, rng)
    _avenue_lamps(b, SPIRE_BANDS, skip=PLAZA)
    ck.puddles(b, (b.x0, b.z0, b.x0 + CELL, b.z0 + CELL), 40, rng)


# ---------------------------------------------------------------------------
# Neon Market: alleys of 4 to 6 m under lantern strings, low shop houses
# with blade signs, stalls and vending machines.
# ---------------------------------------------------------------------------

MARKET_ALLEYS = [(20.0, 25.0), (40.0, 46.0), (60.0, 65.0), (76.0, 81.0)]
MARKET_SIGNS = ("NOODLES", "RAMEN", "DUMPLING", "TEA", "SUSHI", "BAR", "24H", "ARCADE", "KARAOKE", "PHONE",
                "PARTS", "REPAIR", "CAFE")
LANTERNS = ("n_red", "n_amber", "n_red_pulse", "n_amber", "n_pink")


def draw_market(b: ck.Block) -> None:
    rng = b.rng
    xb = _border(0.0) + MARKET_ALLEYS
    zb = _border(0.0) + MARKET_ALLEYS
    lots = ck.streets(b, xb, zb, pavement=1.0)
    square = lots[len(lots) // 2]  # the middle lot is an open square
    _market_square(b, square)
    for x0, z0, x1, z1 in lots:
        if (x0, z0, x1, z1) == square:
            continue
        h = rng.choice((8.0, 9.0, 10.0, 11.0))
        ck.podium(b, (x0, z0, x1, z1), h, "nsew", rng, MARKET_SIGNS, blades=2)
        if rng.random() < 0.45:  # a slim tower on some
            top = rng.choice((22.0, 28.0, 36.0, 44.0))
            ck.tower(b, (x0 + 1, z0 + 1, x1 - 1, z1 - 1), h, top, rng, lit=0.45, cool=0.2,
                     edge=rng.choice(("amber", "red", None)), beacon=False, collide=False)
            b.collide("tower", (x0 + 1, 0, z0 + 1), (x1 - 1, top, z1 - 1))
        else:  # roof clutter: water tanks
            tx, tz = rng.uniform(x0 + 1, x1 - 4), rng.uniform(z0 + 1, z1 - 4)
            b.box((tx, h, tz), (tx + 2.5, h + 3, tz + 2.5), "metal_d")
    # Lantern strings across every alley, every few metres.
    for a, c in MARKET_ALLEYS:
        x = b.x0 + a
        for t in range(8, int(CELL) - 8, 12):
            z = b.z0 + t
            ck.lanterns(b, (x - 0.5, 7.5, z), (b.x0 + c + 0.5, 7.5, z), LANTERNS, sag=0.8, every=1.5)
        z = b.z0 + a
        for t in range(14, int(CELL) - 8, 12):
            xx = b.x0 + t
            ck.lanterns(b, (xx, 7.0, z - 0.5), (xx, 7.0, b.z0 + c + 0.5), LANTERNS[::-1], sag=0.8, every=1.5)
    # Vending machines at alley corners.
    for a, c in MARKET_ALLEYS[::2]:
        ck.vending(b, b.x0 + a - 0.75, b.z0 + 30, "e", rng.choice(("cyan", "pink")))
        ck.vending(b, b.x0 + 50, b.z0 + a - 0.75, "s", rng.choice(("green", "amber")))
    # Noodle carts at the alleys' ends.
    for a, c in MARKET_ALLEYS[1::2]:
        place(b, "noodle_cart", b.x0 + (a + c) / 2, b.z0 + 10.5, turns=0, y=0.0)
    _avenue_lamps(b, [(b.x0, b.x0 + 6), (b.x0 + 90, b.x0 + 96)])
    ck.puddles(b, (b.x0, b.z0, b.x0 + CELL, b.z0 + CELL), 30, rng)


def _market_square(b: ck.Block, lot) -> None:
    """An open square in the market: a ring of arcade cabinets under an
    ARCADE sign, a noodle cart, benches and lanterns overhead."""
    x0, z0, x1, z1 = lot
    cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
    b.box((x0, ck.PAVEMENT, z0), (x1, ck.PAVEMENT + 0.01, z1), "tile")
    # Cabinets in a row along the square's north side, facing south.
    for i in range(6):
        place(b, "arcade_cabinet", x0 + 2 + i * 1.5, z0 + 1.5, turns=2)
    b.box((x0 + 1, ck.PAVEMENT, z0 + 0.25), (x0 + 11, 4.5, z0 + 0.75), "metal_d")
    ck.board_sign(b, "ARCADE", ck.neon("pink", "blink"), x0 + 6, z0 + 0.75, 3.5, "s")
    place(b, "noodle_cart", cx + 2, z1 - 2.5, turns=2)
    ck.bench(b, cx - 3, cz + 1, "x")
    ck.bench(b, cx + 3, cz + 1, "x")
    for t in (z0 + 4.0, cz, z1 - 4.0):
        ck.lanterns(b, (x0 + 0.5, 6.5, t), (x1 - 0.5, 6.5, t), LANTERNS, sag=0.6, every=1.5)
    b.light((cx, 4.0, cz), "#ffb070", 1.2, 10.0)


# ---------------------------------------------------------------------------
# Arcology Stacks: dense housing towers round light wells, walkways on
# three levels across the middle street, stairs, laundry lines.
# ---------------------------------------------------------------------------

STACKS_STREET = (44.0, 52.0)
WALK_LEVELS = (8.0, 16.0, 24.0)


def draw_stacks(b: ck.Block) -> None:
    rng = b.rng
    xb = _border(0.0) + [STACKS_STREET]
    zb = _border(0.0) + [STACKS_STREET]
    lots = ck.streets(b, xb, zb, pavement=2.0)
    for x0, z0, x1, z1 in lots:
        # Four towers round a light well.
        mx, mz = (x0 + x1) / 2, (z0 + z1) / 2
        low = rng.randrange(4)  # one corner is a low annex with tanks on its roof
        for k, (tx0, tz0, tx1, tz1) in enumerate(((x0, z0, mx - 2, mz - 2), (mx + 2, z0, x1, mz - 2),
                                                  (x0, mz + 2, mx - 2, z1), (mx + 2, mz + 2, x1, z1))):
            if k == low:
                h = rng.choice((10.0, 12.0, 14.0))
                ck.podium(b, (tx0, tz0, tx1, tz1), h, "nsew", rng, SIGNS, blades=1)
                for _ in range(2):
                    wx, wz = rng.uniform(tx0 + 1, tx1 - 4), rng.uniform(tz0 + 1, tz1 - 4)
                    b.box((wx, h, wz), (wx + 2.5, h + 3, wz + 2.5), "metal_d")
                continue
            top = rng.choice((40.0, 52.0, 64.0, 76.0, 92.0))
            ck.podium(b, (tx0, tz0, tx1, tz1), 6.0, "nsew", rng, SIGNS, blades=0, collide=False)
            ck.tower(b, (tx0, tz0, tx1, tz1), 6.0, top, rng, lit=0.3, cool=0.25,
                     edge=rng.choice(("cyan", "green", None, None)), crown=None, collide=False)
            b.collide("tower", (tx0, 0, tz0), (tx1, top, tz1))
        # Laundry across the light well.
        for y in (12.0, 20.0, 28.0):
            ck.laundry(b, (mx - 2, y, mz - 1), (mx + 2, y, mz - 1), rng)
            ck.laundry(b, (mx - 1, y + 2, mz - 2), (mx - 1, y + 2, mz + 2), rng)
    # Walkways across the middle street at three levels, both ways.
    sx0, sx1 = b.x0 + STACKS_STREET[0] - 2, b.x0 + STACKS_STREET[1] + 2
    sz0, sz1 = b.z0 + STACKS_STREET[0] - 2, b.z0 + STACKS_STREET[1] + 2
    for i, y in enumerate(WALK_LEVELS):
        glow = ("cyan", "green", "purple")[i]
        for t in (14.0, 74.0) if i % 2 == 0 else (30.0, 62.0):
            ck.walkway(b, (sx0, b.z0 + t), (sx1, b.z0 + t + 3), y, glow=glow)
            ck.walkway(b, (b.x0 + t, sz0), (b.x0 + t + 3, sz1), y, glow=glow)
    # Stairs from the pavement up to the first walkways (along the street).
    for t in (34.0, 40.0, 58.0, 64.0):  # hover bikes parked along the middle street
        place(b, "hover_bike", sx1 - 1.0, b.z0 + t, turns=0)
    steps = int(round((WALK_LEVELS[0] - ck.PAVEMENT) / 0.25))
    for t in (14.0, 74.0):  # stairs up the pavement to the first walkways, arriving at their south edge
        ck.stairs(b, sx0, b.z0 + t + 3.0 + steps * 0.5, 2.0, ck.PAVEMENT, WALK_LEVELS[0], "n")
    _avenue_lamps(b, [(b.x0, b.x0 + 6), (b.x0 + 90, b.x0 + 96)])
    ck.puddles(b, (b.x0, b.z0, b.x0 + CELL, b.z0 + CELL), 30, rng)


# ---------------------------------------------------------------------------
# Rooftop Gardens: 12 m podiums whose roofs are gardens with glowing trees,
# reached by stairs; a few slim towers.
# ---------------------------------------------------------------------------

GARDEN_STREET = (44.0, 52.0)
GARDEN_ROOF = 11.0


def draw_gardens(b: ck.Block) -> None:
    rng = b.rng
    xb = _border(0.0) + [GARDEN_STREET]
    zb = _border(0.0) + [GARDEN_STREET]
    lots = ck.streets(b, xb, zb, pavement=3.0)
    y = GARDEN_ROOF
    for i, (x0, z0, x1, z1) in enumerate(lots):
        ck.podium(b, (x0, z0, x1, z1), y, "nsew", rng, ("TEA", "BIO", "CAFE", "HOTEL"), blades=1, collide=False)
        b.collide("podium", (x0, 0, z0), (x1, y, z1))
        b.box((x0, y - 0.25, z0), (x1, y, z1), "tile")
        side, gap = _garden_stairs(b, (x0, z0, x1, z1))
        _roof_rails(b, (x0, z0, x1, z1), y, side, gap)
        # Planter beds with glowing trees round a middle path.
        for k in range(3):
            for j in range(3):
                if (k + j) % 2:  # beds in the corners and the middle, paths between
                    continue
                px = x0 + 3 + k * (x1 - x0 - 6) / 3
                pz = z0 + 3 + j * (z1 - z0 - 6) / 3
                ck.planter(b, px, pz, px + 6, pz + 6, y)
                ck.glow_tree(b, px + 3, y + 0.5, pz + 3, rng, size=rng.uniform(1.8, 2.8))
                b.collide("planter", (px, y, pz), (px + 6, y + 0.5, pz + 6))
        ck.lanterns(b, (x0 + 1, y + 4, (z0 + z1) / 2), (x1 - 1, y + 4, (z0 + z1) / 2), ("n_green", "n_cyan"),
                    sag=1.0, every=2.0)
        ck.bench(b, (x0 + x1) / 2, (z0 + z1) / 2 - 1.5, "x")
        if i % 2 == 0:  # a slim tower rising from one corner of some roofs
            top = rng.choice((36.0, 48.0, 60.0))
            ck.tower(b, (x1 - 10, z0 + 1, x1 - 1, z0 + 10), y, top, rng, lit=0.4, cool=0.5, edge="green",
                     crown="cyan", collide=False)
            b.collide("tower", (x1 - 10, y, z0 + 1), (x1 - 1, top, z0 + 10))
    _avenue_lamps(b, [(b.x0, b.x0 + 6), (b.x0 + 90, b.x0 + 96)])
    ck.puddles(b, (b.x0, b.z0, b.x0 + CELL, b.z0 + CELL), 20, rng)


def _garden_stairs(b: ck.Block, lot) -> tuple[str, tuple[float, float]]:
    """Two flights up the side of a roof that faces the middle street: from
    the pavement to a landing at half height, then to a top landing beside
    the roof. Returns that side ("w" or "e") and the z range where the top
    landing meets the roof."""
    x0, z0, x1, z1 = lot
    west = x0 > b.x0 + GARDEN_STREET[0]  # lots east of the middle street climb from its side
    x = x0 - 2.25 if west else x1 + 0.25
    half = GARDEN_ROOF / 2
    z = ck.stairs(b, x, z1 - 0.5, 2.0, ck.PAVEMENT, half, "n")[1]
    b.box((x, half - 0.5, z - 2), (x + 2, half, z), "concrete")
    b.collide("landing", (x, half - 0.5, z - 2), (x + 2, half, z))
    z = ck.stairs(b, x, z - 2, 2.0, half, GARDEN_ROOF, "n")[1]
    lx0, lx1 = (x, x0) if west else (x1, x + 2)
    b.box((lx0, GARDEN_ROOF - 0.5, z - 2.5), (lx1, GARDEN_ROOF, z), "concrete")
    b.collide("landing", (lx0, GARDEN_ROOF - 0.5, z - 2.5), (lx1, GARDEN_ROOF, z))
    return ("w" if west else "e"), (z - 2.5, z)


def _roof_rails(b: ck.Block, lot, y: float, side: str, gap: tuple[float, float]) -> None:
    """Rails round a roof, open where the stairs arrive."""
    x0, z0, x1, z1 = lot
    runs = [(x0, z0, x1, z0 + 0.25), (x0, z1 - 0.25, x1, z1)]
    xs = x0 if side == "w" else x1 - 0.25
    xo = x1 - 0.25 if side == "w" else x0
    runs += [(xo, z0, xo + 0.25, z1), (xs, z0, xs + 0.25, gap[0]), (xs, gap[1], xs + 0.25, z1)]
    for rx0, rz0, rx1, rz1 in runs:
        if rz1 - rz0 <= 0 or rx1 - rx0 <= 0:
            continue
        b.box((rx0, y, rz0), (rx1, y + 1.0, rz1), "rail")
        b.collide("rail", (rx0, y, rz0), (rx1, y + 1.0, rz1))


# ---------------------------------------------------------------------------
# Filler for districts that are not drawn yet: towers on podiums.
# ---------------------------------------------------------------------------


def draw_filler(b: ck.Block) -> None:
    rng = b.rng
    xb = _border(0.0) + [(44.0, 52.0)]
    zb = _border(0.0) + [(44.0, 52.0)]
    lots = ck.streets(b, xb, zb, pavement=3.0)
    for x0, z0, x1, z1 in lots:
        mx = (x0 + x1) / 2
        for tx0, tx1 in ((x0, mx - 1.5), (mx + 1.5, x1)):
            top = rng.choice((30.0, 44.0, 60.0, 76.0, 92.0))
            ck.tower(b, (tx0, z0, tx1, z1), ck.PAVEMENT, top, rng, lit=0.35, cool=0.5,
                     edge=rng.choice(ck.NEON_NAMES + (None, None)), crown=rng.choice(ck.NEON_NAMES), collide=False)
            b.collide("tower", (tx0, 0, z0), (tx1, top, z1))


DRAW = {"spire": draw_spire, "market": draw_market, "stacks": draw_stacks, "gardens": draw_gardens}


def _avenue_lamps(b: ck.Block, bands, skip: float = 0.0) -> None:
    """Street lamps every 24 m on the pavements beside the avenues that run
    along Z (bands in world metres)."""
    for a, c in bands:
        for x, facing in ((a - 0.75, "e"), (c + 0.75, "w")):
            if not b.x0 + 1 < x < b.x0 + CELL - 1:
                continue
            for t in range(12, int(CELL), 24):
                z = b.z0 + t
                if skip and abs(x) <= skip + 1 and abs(z) <= skip + 1:
                    continue
                ck.lamp(b, x, z, facing)


def draw(cell: str, lit_scale: float = 1.0) -> ck.Block:
    """The cell drawn by its district's recipe (or the filler)."""
    x0, z0 = origin(cell)
    b = ck.Block(x0, z0, top=TOP, seed=seed(cell))
    b.lit_scale = lit_scale
    DRAW.get(KINDS[cell], draw_filler)(b)
    return b


# ---------------------------------------------------------------------------
# The district files
# ---------------------------------------------------------------------------


class CellScene(SpaceScene):
    """One cell at one tier (near, mid or far), as a district's scene."""

    def __init__(self, cell: str, tier: str) -> None:
        super().__init__(f"{tier}_{cell}", {})
        self.cell, self.tier = cell, tier

    def build(self) -> None:
        b = draw(self.cell, 1.0 if self.tier == "near" else FAR_LIT)
        x0, z0 = origin(self.cell)
        if self.tier == "near":
            self.add_voxels("street", b.street)
            self.add_voxels("towers", b.towers)
            for name, c, s in b.colliders:
                self.col_box(name, c, s)
            for name, c, pts in b.hulls:
                self.col_hull(name, c, pts)
            for i, lt in enumerate(b.lights):
                self.light(f"lamp_{i}", lt["position"], color=lt["color"], energy=lt["energy"], range=lt["range"],
                           night_only=False)
            return
        # Over half full: half-metre slabs (walkways, ledges, roof trims) drop
        # out of the 1 m copy, where they would only be thin floating lids.
        mid = ck.coarse(b.grids, 1.0, (x0, 0.0, z0), (x0 + CELL, TOP, z0 + CELL), ck.palette(spill=False),
                        fill_share=MID_FILL)
        if self.tier == "mid":
            self.add_voxels("mid", mid, chunk=MID_CHUNK)
            if not drawn(self.cell):  # nothing finer covers it: it is what people walk into
                for name, c, s in b.colliders:
                    if name.startswith(("tower", "podium")):
                        self.col_box(name, c, s)
            return
        far = ck.coarse([mid], 4.0, (x0, 0.0, z0), (x0 + CELL, TOP, z0 + CELL), mid.palette)
        self.add_voxels("far", far, chunk=CELL)


def near_id(cell: str) -> str:
    return f"near_{cell}"


def mid_id(cell: str) -> str:
    return f"mid_{cell}"


def far_id(cell: str) -> str:
    return f"far_{cell}"


def add_districts(scene: SpaceScene) -> None:
    """Every cell's tiers, far first, each finer one covering the coarser."""
    for cell in cells():
        scene.district(far_id(cell), functools.partial(CellScene, cell, "far"), *FAR, tri_max=FAR_TRI_MAX)
        scene.district(mid_id(cell), functools.partial(CellScene, cell, "mid"), *MID, covers=[far_id(cell)],
                       tri_max=MID_TRI_MAX)
        if drawn(cell):
            scene.district(near_id(cell), functools.partial(CellScene, cell, "near"), *NEAR, covers=[mid_id(cell)],
                           tri_max=NEAR_TRI_MAX)
