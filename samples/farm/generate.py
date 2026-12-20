#!/usr/bin/env python3
"""Generate the "farm" sample space (v0.3 M18-B): a voxel farm game.

Writes samples/farm/scene.glb, space.json, logic.json, logic/rules.json,
panes/*.json, the plot models (sets/plots/*.glb), Mabel (npcs/mabel.vrm),
the hens (npcs/hen.glb), sounds and logic/nav.json. The numbers of the game
are logic/crops.json and logic/farm.json (read here for the crop list, and
by the rules at run time); the rules and panes are made in farm_rules.py,
the plot looks in plot_models.py, Mabel in mabel.py and the hens in hen.py.

    python3 samples/farm/generate.py           # write everything
    python3 samples/farm/generate.py --check   # fail if a committed file is stale

Layout (metres; the gate spawn looks north, towards -Z):

    south:  a leafy gate in the hedge with the portal back to the plaza;
            the path runs north from it to the yard
    path:   lamps after dusk, the Prices board (west) and the Top farmers
            board (east) facing it
    east:   Mabel's market stall (she sells seeds and buys crops)
    centre: the yard around the stone well
    west:   six small fields of four plots (three by two), fenced, their
            gates and signs on the lane that runs west from the yard
    north:  the coop with four hens in a fenced run (north-west) and the red
            barn with hay bales (north-east); an orchard east of the yard
    time:   the plaza's timed pastel sky, one day every 30 minutes

Contracts other code relies on (keep them when editing the layout):

    spawn gate (0, 0, 25.5) yaw 0, then yard (0, 0, 3); portal plaza_gate ->
    ../plaza#farm_gate at (0, 0, 29.5) yaw 180; set plots: 24 points,
    field-major (plot i is field i // 4, place i % 4: the two by the gate,
    then the two behind); set fields: a sign by each field's gate (the
    lane is z -4.5 to -1.5, fields 1 and 2 nearest the yard); NPC mabel at
    (5.25, 0, 8) yaw 90 behind the stall counter (x 3.25 to 4.5), its front
    clear of colliders out to x 1.5; hens in the coop run (x -24 to -10,
    z -27 to -14), fenced all round; panes prices at (-3.25, 1.75, 16) yaw
    90 and top at (3.25, 1.75, 16) yaw -90; views: the first (above) is the
    thumbnail.
"""

from __future__ import annotations

import math
import struct
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import farm_rules  # noqa: E402
import hen  # noqa: E402
import mabel  # noqa: E402
import plot_models  # noqa: E402
from spacegen import PANE_LIFT, SpaceScene, run  # noqa: E402
from voxel import Palette, VoxelGrid, bricks, hash3, noise, planks  # noqa: E402
from voxfont import text_rows, text_width  # noqa: E402

HERE = Path(__file__).resolve().parent
GENERATOR = "webspace samples/farm/generate.py"
TRI_MIN, TRI_MAX = 30_000, 160_000
HALF = 30.0  # the farm is 60 x 60 m inside its hedge
LEAF_FAR = 45.0

# The fields: three columns (x0, x1) by two rows (z0, z1) of 6 m squares,
# either side of a lane (z0, z1) that runs west from the yard.
FIELD_COLUMNS = ((-13.0, -7.0), (-20.75, -14.75), (-28.5, -22.5))  # nearest the yard first
FIELD_ROWS = ((-10.5, -4.5), (-1.5, 4.5))  # north, south
LANE = (-4.5, -1.5)
FIELD_AREA = (-28.5, -10.5, -7.0, 4.5)  # all six: x0, z0, x1, z1
PLOT_OFFSET = 1.25  # plots sit this far from a field's middle, both ways
GATE_HALF = 0.75  # half the width of a field's gate
SIGN_AT = (1.75, 0.5)  # a sign: east of the gate (x), into the lane (z)
RUN = (-24.0, -27.0, -10.0, -14.0)  # the hens' run: x0, z0, x1, z1
MABEL = (5.25, 0.0, 8.0)
WELL = (0.0, -4.0)

COLOURS = {
    "grass": ("#9ccf7f", "#8fc472", "#a6d68a"), "meadow": ("#b2db8e", "#a6d384"),
    "path": ("#d9c39a", "#cfb78c", "#e2cfa8"), "yard": ("#c9ad83", "#bfa278"),
    "furrow": ("#8a6142", "#7d573b"), "flower": ("#f28b82", "#fbd46d", "#ffffff", "#c39bd3", "#f7a8c8"),
    "leaf": ("#7dbb6a", "#6aa85b", "#8fcb78"), "hedge": ("#5f9e5a", "#4f8c4f", "#6fae66"),
    "bark": "#8b6a4f", "apple": "#e2463a", "fence": ("#c69567", "#b5835a"), "post": "#8b6343",
    "barn": ("#b5473c", "#a63f35"), "trim": "#f4efe6", "roof": ("#6e5a4e", "#5f4d43"), "hay": ("#e9c95f", "#ddb94e"),
    "stone": ("#b9b2a6", "#a8a194", "#c7c0b4"), "mortar": "#9a9387", "wood": ("#c69567", "#b5835a"),
    "plank_d": "#8f6846", "red_roof": ("#d2715c", "#c4634f"), "cream": "#f3e7cf",
    "awning_a": "#e25b4f", "awning_b": "#fbf6ec", "crate": ("#c2955f", "#b0844f"),
    "produce": ("#f08a2e", "#e2463a", "#f0902c", "#f8cf3a", "#a9d65b"), "metal": "#5b6675", "board": "#55739a",
    "sign": "#e9d6a6", "letter": "#6b4423", "rope": "#c9b27f",
}


def fields() -> list[tuple[float, float, float, float]]:
    """Each field's fence (x0, z0, x1, z1), in field order: north then
    south of the lane, nearest the yard first."""
    return [(x0, z0, x1, z1) for x0, x1 in FIELD_COLUMNS for z0, z1 in FIELD_ROWS]


def _toward_lane(z0: float, z1: float) -> float:
    """+1 for a field north of the lane (its gate is on its south side), -1 south."""
    return 1.0 if z1 <= LANE[0] else -1.0


def plot_points() -> list[list[float]]:
    """The plots, field by field: the two by the gate, then the two behind."""
    out = []
    for x0, z0, x1, z1 in fields():
        cx, cz, t = (x0 + x1) / 2, (z0 + z1) / 2, _toward_lane(z0, z1)
        for dz in (PLOT_OFFSET, -PLOT_OFFSET):
            for dx in (-PLOT_OFFSET, PLOT_OFFSET):
                out.append([cx + dx, 0.0, cz + t * dz])
    return out


def sign_points() -> list[list[float]]:
    """Each field's sign, east of its gate, in the lane."""
    out = []
    for x0, z0, x1, z1 in fields():
        t = _toward_lane(z0, z1)
        gate_z = z1 if t > 0 else z0
        out.append([(x0 + x1) / 2 + SIGN_AT[0], 0.0, gate_z + t * SIGN_AT[1]])
    return out


def _add_palette(p: Palette) -> dict:
    out = {}
    for name, value in COLOURS.items():
        if isinstance(value, tuple):
            out[name] = [p.add(f"{name}{i}", hexc) for i, hexc in enumerate(value)]
        else:
            out[name] = p.add(name, value)
    out["water"] = p.add("water", "#7cc4e4", "water")
    out["lamp"] = p.add("lamp", "#fff0c4", "glow", light={"night_only": True, "range": 7.0, "energy": 1.4})
    out["lantern"] = p.add("lantern", "#ffd896", "glow",
                           light={"night_only": True, "range": 5.0, "energy": 1.0, "flicker": 0.2})
    out["window"] = p.add("window", "#ffe3a3", "glow")
    return out


def _pick(colours, h):
    return np.asarray(colours, np.uint8)[h % len(colours)]


class Farm(SpaceScene):
    def __init__(self) -> None:
        super().__init__("farm", {})

    def build(self) -> None:
        pal = Palette()
        self.c = _add_palette(pal)
        self.g = VoxelGrid((-HALF - 1, -0.25, -HALF - 1), (HALF + 1, 8.0, HALF + 1), 0.25, pal)
        self.leaves = VoxelGrid((-HALF - 1, 0, -HALF - 1), (HALF + 1, 9.0, HALF + 1), 0.5, pal)
        self.logic = {"panes": {}, "sounds": {}}

        self._ground()
        self._hedge_and_gate()
        self._field()
        self._well()
        self._stall()
        self._boards()
        self._barn()
        self._coop()
        self._orchard()
        self._lamps()
        self._decor()

        self.add_voxels("farm", self.g)
        self.add_voxels("leaves", self.leaves, visible_until=LEAF_FAR)
        self.add_voxels("leaves_far", self.leaves.downsampled(), visible_from=LEAF_FAR)

        self.spawn("gate", "Farm gate", (0, 0, 25.5))
        self.spawn("yard", "Yard", (0, 0, 3.0))
        self._game()

        # The first view is the thumbnail (build.py shots --thumbnails).
        self.view("above", (26, 30, 30), (-4, 0, -2), fov=55)
        self.view("gate", (0, 1.7, 27.5), (0, 1.5, 0))
        self.view("leafy_gate", (0, 2.0, 21.0), (0, 2.0, 30.0), fov=60)
        self.view("field", (-4.0, 4.0, 1.0), (-17.0, 0.5, -3.0), fov=60)
        self.view("stall", (0.5, 1.8, 11.5), (5.5, 1.3, 7.5), fov=55)
        self.view("boards", (0, 1.8, 20.5), (0, 1.6, 15.0), fov=60)
        self.view("coop", (-6.5, 3.5, -10.0), (-17.0, 0.5, -20.0), fov=60)
        self.view("barn", (2.0, 2.5, -8.0), (13.0, 2.5, -21.0), fov=60)

    # ground --------------------------------------------------------------------
    def _ground(self):
        g, c = self.g, self.c
        g.box((-HALF - 1, -0.25, -HALF - 1), (HALF + 1, 0, HALF + 1), noise(c["grass"], [3, 2, 2], seed=4, cell=8))
        self.col_box("ground", (0, -0.25, 0), (2 * HALF + 2, 0.5, 2 * HALF + 2))
        # the path north from the gate, the yard around the well, a lane to the field
        path = noise(c["path"], [3, 2, 1], seed=6, cell=2)
        g.box((-1.5, -0.25, -12.0), (1.5, 0, HALF), path)
        g.region((-7.0, -0.25, -11.0), (7.0, 0, 3.0),
                 lambda u, v, w: (u - g.units(WELL[0])) ** 2 + (w - g.units(WELL[1])) ** 2 <= g.units(6.5) ** 2,
                 noise(c["yard"], seed=7, cell=2))
        g.box((FIELD_AREA[0], -0.25, LANE[0]), (-1.5, 0, LANE[1]), path)
        g.box((1.5, -0.25, 6.0), (3.0, 0, 10.0), path)  # in front of the stall
        # the fields' ground: dark furrows between the plots
        for x0, z0, x1, z1 in fields():
            g.box((x0, -0.25, z0), (x1, 0, z1), noise(c["furrow"], seed=8, cell=2))
        # flowers dotted in the grass
        flowers = c["flower"]
        g.region((-HALF, 0, -HALF), (HALF, 0.25, HALF),
                 lambda u, v, w: (hash3(u, 0, w, 9) % 1000 < 12) & ~self._busy(g, u, w)
                 & ((np.abs(u) > g.units(HALF - 4)) | (np.abs(w) > g.units(HALF - 4))),
                 lambda ix, iy, iz: _pick(flowers, hash3(ix, 1, iz, 11)))

    @staticmethod
    def _busy(g, u, w):
        """True where flowers should not grow: paths, yard, field, buildings."""
        x, z = u / g.units(1.0), w / g.units(1.0)
        return ((np.abs(x) < 2.5) | ((x - WELL[0]) ** 2 + (z - WELL[1]) ** 2 < 49)
                | ((x > FIELD_AREA[0] - 1) & (x < FIELD_AREA[2] + 1) & (z > FIELD_AREA[1] - 1)
                   & (z < FIELD_AREA[3] + 1))
                | ((x > 6) & (z < -14)) | ((x > RUN[0] - 1) & (x < RUN[2] + 1) & (z < RUN[3] + 1))
                | ((x > 2) & (x < 9) & (z > 5) & (z < 11)))

    # hedge and gate --------------------------------------------------------------
    def _hedge_and_gate(self):
        lv, c = self.leaves, self.c
        hedge = noise(c["hedge"], seed=12)
        lo, hi, top = HALF, HALF + 1, 2.0
        lv.box((-hi, 0, -hi), (hi, top, -lo), hedge)
        lv.box((-hi, 0, -hi), (-lo, top, hi), hedge)
        lv.box((lo, 0, -hi), (hi, top, hi), hedge)
        lv.box((-hi, 0, lo), (-2.5, top, hi), hedge)
        lv.box((2.5, 0, lo), (hi, top, hi), hedge)
        self.col_box("hedge_n", (0, 1.25, -HALF - 0.5), (2 * hi, 2.5, 1.0))
        self.col_box("hedge_w", (-HALF - 0.5, 1.25, 0), (1.0, 2.5, 2 * hi))
        self.col_box("hedge_e", (HALF + 0.5, 1.25, 0), (1.0, 2.5, 2 * hi))
        w = (hi - 2.5) / 2
        self.col_box("hedge_sw", (-2.5 - w, 1.25, HALF + 0.5), (2 * w, 2.5, 1.0))
        self.col_box("hedge_se", (2.5 + w, 1.25, HALF + 0.5), (2 * w, 2.5, 1.0))
        # the leafy gate: two tall hedge pillars and an arch of leaves and flowers
        for x in (-3.0, 2.0):
            lv.box((x, 0, lo), (x + 1.0, 3.5, hi), hedge)
            self.col_box(f"gate_pillar_{'w' if x < 0 else 'e'}", (x + 0.5, 1.75, HALF + 0.5), (1.0, 3.5, 1.0))
        lv.region((-3.0, 3.0, lo), (3.0, 4.5, hi),
                  lambda u, v, w: (u / lv.units(1.0)) ** 2 / 9 + ((v / lv.units(1.0)) - 3.0) ** 2 / 2.25 <= 1.0, hedge)
        g = self.g
        flowers = self.c["flower"]
        g.region((-3.25, 2.5, lo - 0.25), (3.25, 4.75, hi + 0.25),
                 lambda u, v, w: (hash3(u, v, w, 13) % 9 == 0)
                 & ((u / g.units(1.0)) ** 2 / 10.5 + ((v / g.units(1.0)) - 3.0) ** 2 / 3.0 <= 1.0)
                 & ((u / g.units(1.0)) ** 2 / 10.5 + ((v / g.units(1.0)) - 3.0) ** 2 / 3.0 >= 0.6),
                 lambda ix, iy, iz: _pick(flowers, hash3(ix, iy, iz, 14)))
        self.link("plaza_gate", "../plaza#farm_gate", (0, 0, HALF - 0.5), yaw=180.0, title="Plaza",
                  size=(4.0, 3.0, 0.6),
                  style={"surface": "shimmer", "particles": "leaves", "color": "#8fd16a", "arrive": "ring",
                         "sound": "wind", "enter_sound": "whoosh", "transition": "fade"})

    # the fields ------------------------------------------------------------------
    def _field(self):
        g, c = self.g, self.c
        rail = c["fence"][0]
        # a low fence round each field, its gate on the lane
        for f, (x0, z0, x1, z1) in enumerate(fields()):
            cx = (x0 + x1) / 2
            gate_z = z1 if z1 <= LANE[0] else z0
            back_z = z0 if gate_z == z1 else z1
            segments = [((x0, back_z), (x1, back_z)), ((x0, z0), (x0, z1)), ((x1, z0), (x1, z1)),
                        ((x0, gate_z), (cx - GATE_HALF, gate_z)), ((cx + GATE_HALF, gate_z), (x1, gate_z))]
            for k, (a, b) in enumerate(segments):
                self._fence(g, a, b, rail, f"field_{f}_fence_{k}")
        # a scarecrow between the two northern fields furthest west
        sx, sz = -21.75, -9.5
        g.box((sx, 0, sz), (sx + 0.25, 2.0, sz + 0.25), c["post"])
        g.box((sx - 0.75, 1.5, sz), (sx + 1.0, 1.75, sz + 0.25), c["post"])
        g.box((sx - 0.375, 1.0, sz - 0.25), (sx + 0.375, 1.75, sz + 0.25), c["awning_a"])
        g.box((sx - 0.25, 1.75, sz - 0.25), (sx + 0.25, 2.25, sz + 0.25), c["sign"])
        g.box((sx - 0.5, 2.25, sz - 0.5), (sx + 0.5, 2.5, sz + 0.5), c["hay"][0])
        g.box((sx - 0.25, 2.5, sz - 0.25), (sx + 0.25, 2.75, sz + 0.25), c["hay"][1])
        self.col_cyl("scarecrow", (sx, 0, sz), 0.3, 2.0)

    def _fence(self, g, a, b, colour, name: str, height: float = 1.0):
        """A rail fence from a to b (axis-aligned) with posts every 2 m, and
        its collider."""
        (ax, az), (bx, bz) = a, b
        along_x = abs(bx - ax) >= abs(bz - az)
        lo_x, hi_x = min(ax, bx), max(ax, bx)
        lo_z, hi_z = min(az, bz), max(az, bz)
        # one cube thick, on the cube row that starts at the line (cubes are
        # 0.25 m on a 0.25 m lattice, so a box centred on a line would round away)
        t = 0.25
        for y in (height * 0.5, height * 0.75):
            if along_x:
                g.box((lo_x, y, az), (hi_x + t, y + t, az + t), colour)
            else:
                g.box((ax, y, lo_z), (ax + t, y + t, hi_z + t), colour)
        length = (hi_x - lo_x) if along_x else (hi_z - lo_z)
        n = max(1, int(round(length / 2.0)))
        for i in range(n + 1):
            f = i / n
            px, pz = (lo_x + f * (hi_x - lo_x), az) if along_x else (ax, lo_z + f * (hi_z - lo_z))
            px, pz = round(px * 4) / 4, round(pz * 4) / 4
            g.box((px, 0, pz), (px + t, height + t, pz + t), self.c["post"])
        cx, cz = (lo_x + hi_x + t) / 2, (lo_z + hi_z + t) / 2
        size = (hi_x - lo_x + t, height + t, t) if along_x else (t, height + t, hi_z - lo_z + t)
        self.col_box(name, (cx, (height + t) / 2, cz), size)

    # the well ----------------------------------------------------------------------
    def _well(self):
        g, c = self.g, self.c
        x, z = WELL
        stone = bricks(c["stone"], c["mortar"], length=2, height=1, seed=21)
        g.cylinder((x, 0, z), 1.25, 0.75, stone, inner=0.875)
        g.cylinder((x, 0, z), 0.875, 0.5, c["water"])
        for dx in (-1.125, 0.875):
            g.box((x + dx, 0.75, z - 0.125), (x + dx + 0.25, 2.5, z + 0.125), c["post"])
        g.box((x - 1.5, 2.5, z - 0.75), (x + 1.5, 2.75, z + 0.75), c["red_roof"][0])
        g.box((x - 1.25, 2.75, z - 0.5), (x + 1.25, 3.0, z + 0.5), c["red_roof"][1])
        g.box((x - 1.0, 2.0, z), (x + 1.0, 2.25, z + 0.25), c["post"])
        g.box((x - 0.25, 1.25, z), (x + 0.25, 2.0, z + 0.25), c["rope"])
        g.box((x - 0.25, 1.0, z - 0.25), (x + 0.25, 1.25, z + 0.25), c["metal"])
        self.col_cyl("well", (x, 0, z), 1.25, 1.0)

    # Mabel's stall ------------------------------------------------------------------
    def _stall(self):
        g, c = self.g, self.c
        mx, _, mz = MABEL
        z0, z1 = mz - 2.0, mz + 2.0
        wood = planks(c["wood"], width=2, length=8, axis="z", seed=31)
        # counter facing west (the path), crates of produce on it
        g.box((3.5, 0, z0), (4.25, 0.75, z1), wood)
        g.box((3.25, 0.75, z0 - 0.25), (4.5, 1.0, z1 + 0.25), c["plank_d"])
        produce = c["produce"]
        # crates at the ends of the counter, so Mabel is in plain view between them
        for k, zz in enumerate((z0 + 0.25, z1 - 1.0)):
            g.box((3.5, 1.0, zz), (4.25, 1.25, zz + 0.75), c["crate"][k % 2])
            g.box((3.625, 1.25, zz + 0.125), (4.125, 1.5, zz + 0.625), produce[k % len(produce)])
        self.col_box("stall_counter", (3.875, 0.5, mz), (1.25, 1.0, 4.5))
        # back shelves, posts and a striped awning sloping towards the path
        g.box((6.5, 0, z0), (7.0, 2.0, z1), wood)
        for zz in (z0 + 0.5, mz, z1 - 0.5):
            g.box((6.25, 1.25, zz - 0.375), (6.5, 1.5, zz + 0.375), produce[int(zz) % len(produce)])
        self.col_box("stall_back", (6.75, 1.0, mz), (0.5, 2.0, 4.0))
        for px in (3.25, 6.75):
            for pz in (z0 - 0.25, z1):
                g.box((px, 0, pz), (px + 0.25, 3.0 if px > 5 else 2.5, pz + 0.25), c["post"])
                self.col_box(f"stall_post_{px:.0f}_{pz:.0f}", (px + 0.125, 1.25, pz + 0.125), (0.25, 2.5, 0.25))
        stripe = lambda ix, iy, iz: np.where((iz // 2) % 2 == 0, c["awning_a"], c["awning_b"]).astype(np.uint8)
        g.slope((2.75, 2.5, z0 - 0.5), (7.25, 3.25, z1 + 0.5), stripe, rise="+x")
        # a sign over the awning: SEEDS
        rows = text_rows("SEEDS")
        w = text_width("SEEDS") * 0.25
        g.box((5.0, 3.25, mz - w / 2 - 0.25), (5.25, 4.75, mz + w / 2 + 0.25), c["sign"])
        g.extrude(rows, {"#": c["letter"]}, at=(4.75, 3.5, mz - w / 2), plane="zy")
        # hanging lanterns at the front corners
        for pz in (z0 - 0.25, z1):
            g.box((3.25, 2.0, pz), (3.5, 2.25, pz + 0.25), c["lantern"])

    # boards --------------------------------------------------------------------------
    def _boards(self):
        g, c = self.g, self.c
        z = 16.0
        for side, name in ((-1, "prices"), (1, "top")):
            x = side * 3.5
            back = x + side * 0.125
            for dz in (-1.375, 1.125):
                g.box((back - 0.125, 0, z + dz), (back + 0.125, 2.75, z + dz + 0.25), c["post"])
            g.box((back - 0.125, 0.875, z - 1.375), (back + 0.125, 2.625, z + 1.375), c["wood"][0])
            g.box((back - 0.25, 2.625, z - 1.625), (back + 0.25, 2.875, z + 1.625), c["red_roof"][0])
            self.col_box(f"board_{name}", (back, 1.375, z), (0.5, 2.75, 2.75))
            # the pane is fixed to the board's face, facing the path
            self.pane(name, (side * (3.5 - PANE_LIFT), 1.75, z), (2.4, 1.5), yaw=90.0 if side < 0 else -90.0)

    # the barn ---------------------------------------------------------------------------
    def _barn(self):
        g, c = self.g, self.c
        x0, x1, z0, z1 = 8.0, 18.0, -26.0, -16.0
        barn = np.asarray(c["barn"], np.uint8)
        walls = lambda ix, iy, iz: barn[((ix + iz) // 2) % 2]  # upright boards
        g.box((x0, 0, z0), (x1, 4.0, z1), walls)
        # gable roof, the ridge along z, shingles stepping in from both sides
        for k in range(12):
            y = 4.0 + k * 0.25
            inset = k * 0.5
            if x0 - 0.5 + inset >= x1 + 0.5 - inset:
                break
            g.box((x0 - 0.5 + inset, y, z0 - 0.5), (x1 + 0.5 - inset, y + 0.25, z1 + 0.5), c["roof"][k % 2])
            # gable ends in barn red
            g.box((x0 + inset, y, z0), (x1 - inset, y + 0.25, z0 + 0.25), c["barn"][0])
            g.box((x0 + inset, y, z1 - 0.25), (x1 - inset, y + 0.25, z1), c["barn"][0])
        # white corner trim and the big doors on the west side with an X brace
        for x in (x0, x1 - 0.25):
            for z in (z0, z1 - 0.25):
                g.box((x, 0, z), (x + 0.25, 4.0, z + 0.25), c["trim"])
        dz0, dz1 = -23.0, -19.0
        g.box((x0 - 0.25, 0, dz0), (x0, 3.25, dz1), c["barn"][1])
        g.box((x0 - 0.25, 0, dz0 - 0.25), (x0, 3.5, dz0), c["trim"])
        g.box((x0 - 0.25, 0, dz1), (x0, 3.5, dz1 + 0.25), c["trim"])
        g.box((x0 - 0.25, 3.25, dz0), (x0, 3.5, dz1), c["trim"])
        g.box((x0 - 0.25, 0, -21.125), (x0, 3.25, -20.875), c["trim"])
        for k in range(13):
            f = k / 12
            for zz in (dz0 + f * 2.0, dz1 - f * 2.0):
                g.box((x0 - 0.25, f * 3.0, zz - 0.125), (x0, f * 3.0 + 0.25, zz + 0.125), c["trim"])
        # hay loft window
        g.box((x0 - 0.125, 4.75, -21.75), (x0, 5.75, -20.25), c["window"])
        g.box((x0 - 0.25, 4.5, -22.0), (x0, 4.75, -20.0), c["trim"])
        self.col_box("barn", ((x0 + x1) / 2, 3.0, (z0 + z1) / 2), (x1 - x0 + 0.5, 6.0, z1 - z0))
        # hay bales by the door
        for k, (bx, bz, by) in enumerate(((6.0, -25.0, 0), (6.0, -24.0, 0), (6.0, -24.5, 0.75), (4.5, -25.0, 0))):
            g.box((bx - 0.5, by, bz - 0.5), (bx + 0.5, by + 0.75, bz + 0.5), c["hay"][k % 2])
        self.col_box("hay", (5.5, 0.75, -24.5), (2.0, 1.5, 2.0))

    # the coop and the hens' run -------------------------------------------------------
    def _coop(self):
        g, c = self.g, self.c
        x0, z0, x1, z1 = RUN
        segments = [((x0, z0), (x1, z0)), ((x0, z0), (x0, z1)), ((x1, z0), (x1, z1)), ((x0, z1), (x1, z1))]
        for k, (a, b) in enumerate(segments):
            self._fence(g, a, b, c["fence"][1], f"run_fence_{k}", height=1.0)
        # straw on the ground
        g.region((x0, -0.25, z0), (x1, 0, z1), lambda u, v, w: hash3(u, 0, w, 17) % 6 == 0, c["hay"][1],
                 mode="replace")
        # the coop: a cream hut on stilts with a red roof and a ramp
        hx0, hz0, hx1, hz1 = -20.0, -25.5, -16.0, -22.0
        for x in (hx0, hx1 - 0.25):
            for z in (hz0, hz1 - 0.25):
                g.box((x, 0, z), (x + 0.25, 0.75, z + 0.25), c["post"])
        g.box((hx0, 0.75, hz0), (hx1, 2.25, hz1), c["cream"])
        g.box((hx0 + 1.5, 0.75, hz1), (hx0 + 2.5, 1.75, hz1 + 0.125), c["plank_d"])  # door
        for k in range(5):
            g.box((hx0 - 0.5 + k * 0.25, 2.25 + k * 0.25, hz0 - 0.5), (hx1 + 0.5 - k * 0.25, 2.5 + k * 0.25, hz1 + 0.5),
                  c["red_roof"][k % 2])
        g.slope((hx0 + 1.5, 0, hz1), (hx0 + 2.5, 0.75, hz1 + 1.5), c["plank_d"], rise="-z")
        self.col_box("coop", ((hx0 + hx1) / 2, 1.5, (hz0 + hz1) / 2), (hx1 - hx0 + 0.5, 3.0, hz1 - hz0 + 0.5))
        # a feed trough
        g.box((-13.0, 0, -18.5), (-11.0, 0.5, -18.0), c["plank_d"])
        g.box((-12.875, 0.25, -18.375), (-11.125, 0.5, -18.125), c["hay"][0])

    # trees ------------------------------------------------------------------------------
    def _tree(self, x: float, z: float, s: float, k: int, fruit: bool = False):
        g, lv, c = self.g, self.leaves, self.c
        x, z = x + 0.125, z + 0.125
        h = 2.5 * s
        g.box((x - 0.25, 0, z - 0.25), (x + 0.25, h, z + 0.25), c["bark"])
        lv.ellipsoid((x, h + 1.0 * s, z), (1.75 * s, 1.5 * s, 1.75 * s), noise(c["leaf"], seed=60 + k), holes=0.15,
                     seed=k)
        if fruit:
            g.region((x - 2.0 * s, h, z - 2.0 * s), (x + 2.0 * s, h + 2.5 * s, z + 2.0 * s),
                     lambda u, v, w: (hash3(u, v, w, 70 + k) % 40 == 0)
                     & (((u / g.units(1.0)) - x) ** 2 + ((v / g.units(1.0)) - h - s) ** 2 * 1.3
                        + ((w / g.units(1.0)) - z) ** 2 <= (1.9 * s) ** 2), c["apple"])
        self.col_cyl(f"tree_{k}", (x, 0, z), 0.35, h)

    def _orchard(self):
        k = 0
        for x in (14.0, 19.0, 24.0):
            for z in (-8.0, -2.0, 4.0):
                s = 0.9 + 0.2 * (hash3(int(x), 0, int(z), 77) % 100) / 100
                self._tree(x, z + (1.0 if x == 19.0 else 0.0), float(s), k, fruit=True)
                k += 1
        for x, z in ((-26.0, 12.0), (-20.0, 20.0), (-26.0, 24.0), (20.0, 22.0), (25.0, 14.0), (-8.0, -26.0),
                     (26.0, -27.0)):
            s = 1.0 + 0.25 * (hash3(int(x), 1, int(z), 78) % 100) / 100
            self._tree(x, z, float(s), k)
            k += 1

    # lamps ---------------------------------------------------------------------------------
    def _lamps(self):
        g, c = self.g, self.c
        for i, (x, z) in enumerate(((2.25, 21.0), (-2.25, 11.0), (2.25, 0.5), (-2.25, -9.0), (-5.0, -5.75),
                                     (-21.75, -5.75), (-14.0, -0.5))):
            x, z = x + 0.125, z + 0.125
            g.box((x - 0.375, 0, z - 0.375), (x + 0.375, 0.5, z + 0.375), c["metal"])
            g.box((x - 0.125, 0.5, z - 0.125), (x + 0.125, 3.0, z + 0.125), c["metal"])
            g.box((x - 0.375, 3.0, z - 0.375), (x + 0.375, 3.75, z + 0.375), c["lamp"])
            g.box((x - 0.5, 3.75, z - 0.5), (x + 0.5, 4.0, z + 0.5), c["metal"])
            self.col_cyl(f"lamp_{i}", (x, 0, z), 0.4, 4.0)

    # small things ----------------------------------------------------------------------------
    def _decor(self):
        g, c = self.g, self.c
        # pumpkins by the stall, a wheelbarrow by the field, flower boxes at the gate
        for k, (x, z) in enumerate(((2.25, 4.75), (2.75, 5.25), (2.0, 11.25))):
            g.ellipsoid((x, 0.25, z), (0.375, 0.25, 0.375), c["produce"][2])
        wx, wz = -4.5, 1.75
        g.box((wx - 0.5, 0.375, wz - 0.75), (wx + 0.5, 0.875, wz + 0.5), c["metal"])
        g.box((wx - 0.375, 0.625, wz - 0.625), (wx + 0.375, 0.875, wz + 0.375), c["produce"][0])
        g.box((wx - 0.25, 0, wz - 1.0), (wx + 0.25, 0.375, wz - 0.75), c["metal"])
        for dx in (-0.375, 0.375):
            g.box((wx + dx - 0.125, 0.375, wz + 0.5), (wx + dx + 0.125, 0.625, wz + 1.25), c["post"])
        self.col_box("wheelbarrow", (wx, 0.45, wz), (1.0, 0.9, 2.0))
        flowers = c["flower"]
        for x0 in (-6.0, 3.5):
            g.box((x0, 0, 27.0), (x0 + 2.5, 0.5, 28.0), c["plank_d"])
            g.region((x0, 0.5, 27.0), (x0 + 2.5, 1.0, 28.0), lambda u, v, w: hash3(u, v, w, 81) % 2 == 0,
                     lambda ix, iy, iz: _pick(flowers, hash3(ix, iy, iz, 82)))
            self.col_box(f"flower_box_{x0:.0f}", (x0 + 1.25, 0.25, 27.5), (2.5, 0.5, 1.0))

    # the game --------------------------------------------------------------------------------
    def _game(self):
        pal = self.g.palette
        self.prop_set("plots", plot_models.models(pal, farm_rules.CROPS, farm_rules.STAGES), positions=plot_points(),
                      initial="fallow", prompts=farm_rules.prompts(), range=1.6)
        self.prop_set("fields", plot_models.signs(pal), positions=sign_points(), initial="free",
                      labels=["Free field"] * farm_rules.FIELDS, prompts=farm_rules.sign_prompts(), range=2.0)
        self.npc("mabel", MABEL, yaw=90.0, title="Mabel", avatar="npcs/mabel.vrm", prompt="Talk",
                 range=3.0, notice=5.0, look_at_players=True)
        for i, (x, z) in enumerate(((-14.0, -17.0), (-12.0, -22.0), (-21.0, -16.5), (-11.5, -16.0))):
            self.npc(farm_rules.HENS[i], (x, 0, z), yaw=float(90 * i), model="npcs/hen.glb", speed=0.6)
        self.nav = "auto"
        self.logic["panes"] = {
            "prices": {"document": "panes/prices.json", "visible": True},
            "top": {"document": "panes/top.json", "visible": True},
            "plot": {"document": "panes/plot.json"},
            "field": {"document": "panes/field.json"},
            "mabel_chat": {"document": "panes/mabel.json", "style": "dialogue", "npc": "mabel"},
        }
        self.logic["sounds"] = {"coin": {"file": "sounds/coin.wav", "volume": 0.7},
                                "pop": {"file": "sounds/pop.wav", "volume": 0.7}}
        self.logic["hud"] = [{"icon": "coins", "label": "coins", "value": "me.coins"},
                             {"icon": "leaf", "label": "in basket", "value": "me.in_basket"}]
        self.logic["min_app"] = "0.3.0"
        self.logic_files.update(farm_rules.files())
        self.logic_files["sounds/coin.wav"] = coin_wav()
        self.logic_files["sounds/pop.wav"] = pop_wav()
        self.logic_files["npcs/mabel.vrm"] = mabel.make(GENERATOR)[0]
        self.logic_files["npcs/hen.glb"] = hen.make(GENERATOR)[0]


def _wav(frames: bytearray, rate: int) -> bytes:
    head = struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36 + len(frames), b"WAVE", b"fmt ", 16, 1, 1, rate, rate * 2, 2,
                       16, b"data", len(frames))
    return head + bytes(frames)


def coin_wav(rate: int = 22050) -> bytes:
    """Two bright bell notes, a coin into the purse (16-bit mono WAV)."""
    frames = bytearray()
    for f0, dur in ((1318.5, 0.07), (1975.5, 0.22)):
        n = int(rate * dur)
        for i in range(n):
            t = i / rate
            env = math.exp(-t * (30 if dur < 0.1 else 14))
            v = math.sin(2 * math.pi * f0 * t) + 0.3 * math.sin(2 * math.pi * 2 * f0 * t)
            frames += struct.pack("<h", int(round(7000 * env * v)))
    return _wav(frames, rate)


def pop_wav(rate: int = 22050, seconds: float = 0.1) -> bytes:
    """A soft rising pop, something coming out of the ground."""
    n = int(rate * seconds)
    frames = bytearray()
    phase = 0.0
    for i in range(n):
        t = i / n
        phase += 2 * math.pi * (300.0 + 500.0 * t) / rate
        frames += struct.pack("<h", int(round(9000 * math.sin(math.pi * t) ** 2 * math.sin(phase))))
    return _wav(frames, rate)


def main() -> int:
    return run(Farm(), HERE, {
        "title": "Farm",
        "description": "Sample game space: claim a field, grow crops, sell them to Mabel, top the farmers' board",
        "spawn": "gate",
        "environment": {
            "gravity": -9.81,
            "sky_colors": {"top": "#7fb2e8", "horizon": "#fbe6cc", "ground": "#93a383"},
            "sun": {"yaw": -35, "elevation": 50, "color": "#fff0d8", "energy": 1.1},
            "ambient": {"color": "#d6e2ff", "energy": 0.6},
            "edges": "crisp",
            "skybox": {"preset": "pastel", "horizon": "hills", "clouds": {"cover": 0.35},
                       "time": {"hour": 10, "cycle_minutes": 30}},
        },
    }, (TRI_MIN, TRI_MAX), __doc__)


if __name__ == "__main__":
    sys.exit(main())
