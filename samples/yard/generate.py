#!/usr/bin/env python3
"""Generate the "yard" sample space (0.4.0 M21-B): the Build Yard.

A builders' yard behind the plaza's west arch where visitors build with
coloured blocks on 4 m benches (build canvases): alone against Rivet's
blueprints, or live against each other in a build-off that everyone votes
on. Writes samples/yard/scene.glb, space.json, logic.json, logic/rules.json,
panes/*.json, logic/blueprints.json, the blueprints (blueprints/*.vox, and
their pictures in blueprints/thumbs/), Rivet (npcs/rivet.vrm), the sign
models, sounds and logic/nav.json. The rules and panes are made in
yard_rules.py, the blueprints in blueprints.py and Rivet in rivet.py; the
numbers of the game are logic/yard.json and the build-off themes
logic/themes.json.

    python3 samples/yard/generate.py           # write everything
    python3 samples/yard/generate.py --check   # fail if a committed file is stale

Layout (metres; the arch spawn looks west, towards -X):

    east:   the arch in the yard wall with the leafy portal back to the
            plaza; the path runs west from it to Rivet's shed
    north:  six workbenches on timber platforms, a sign in front of each
    centre: Rivet's red shed with the blueprint counter; the Top builders
            board north of the path
    west:   the build-off arena: two rows of four benches facing each
            other across the podium, glow plates under each bench, the
            Build-off board at its entrance
    s-east: the Hall of builds, eight stone plinths with the winners
    s-west: the theme of the day: eight contest plinths with a sign each
            and the Today board east of them; the crane behind them
    time:   the plaza's timed pastel sky, one day every 30 minutes

Contracts other code relies on (keep them when editing the layout):

    spawn arch (27.5, 0, 0) yaw 90 first, then arena and ring1..ring8 (in
    front of each arena bench, facing it); portal plaza_arch ->
    ../plaza#yard_gate at (31.6, 0, 0) yaw -90; canvases bench1..bench6
    (workbenches, west to east), ring1..ring8 (north row west to east,
    then south row) and hall1..hall8 (newest first: front row west to
    east, then the back row; turned yaw 180 so a build faces the path,
    hall1..3 start with Rivet's castle, lighthouse and robot) and
    contest1..contest8 (the theme of the day's entries, newest first, laid
    out and turned like the Hall's), all 16 x 16 x 16 cells of 0.25 m; set
    signs: one item per workbench, in bench order; set contest_signs: one
    item per contest plinth, in plinth order; things glow1..glow8 under the
    ring benches; zone arena round the arena; NPC rivet at the shed
    counter; panes top, buildoff and today on boards; views: the first
    (above) is the thumbnail.
"""

from __future__ import annotations

import math
import struct
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import blueprints  # noqa: E402
import rivet  # noqa: E402
import yard_rules  # noqa: E402
from spacegen import PANE_LIFT, SpaceScene, run  # noqa: E402
from voxel import Palette, VoxelGrid, bricks, hash3, noise, planks  # noqa: E402
from voxfont import text_rows, text_width  # noqa: E402

HERE = Path(__file__).resolve().parent
GENERATOR = "webspace samples/yard/generate.py"
TRI_MIN, TRI_MAX = 25_000, 90_000
HALF = 32.0  # the yard is 64 x 64 m inside its wall
CELLS = blueprints.SIDE  # a bench is 16 cells a side
VOXEL = 0.25  # metres a cell: a 4 m bench
BENCH_M = CELLS * VOXEL
PLATFORM = 0.25  # benches stand on timber platforms this high

# Workbenches: low corners along the north, a sign in front of each.
BENCH_X = (-17.0, -11.0, -5.0, 1.0, 7.0, 13.0)
BENCH_Z = -26.0
SIGN_DZ = 1.75  # in front of the bench (south), metres from its front edge
# The build-off arena: two rows of four benches facing each other.
ARENA = (-19.5, 0.0)  # podium, centre of the arena
RING_Z = (-9.0, 5.0)  # the north row's and the south row's low corner z
# The Hall of builds: two rows of four plinths.
HALL_X = (7.0, 12.0, 17.0, 22.0)
HALL_Z = (13.0, 21.0)
PLINTH = 0.75
# The theme of the day's contest: two rows of four plinths in the south-west,
# a sign in front of each (rate the entry there), the board north of them.
CONTEST_X = (-26.0, -21.0, -16.0, -11.0)
CONTEST_Z = (14.5, 22.5)
CONTEST_SIGN_DZ = 1.5  # north of a plinth's front (north) edge
TODAY_BOARD = (-4.0, 13.0)  # facing north, towards the path
CRANE = (-28.0, 28.5)
SHED = (-3.0, -17.0, 3.0, -12.0)  # x0, z0, x1, z1
RIVET = (0.0, 0.0, -10.5)
TOP_BOARD = (8.5, -3.25)
BUILDOFF_BOARD = (-6.5, -3.25)

COLOURS = {
    "sand": ("#e3c896", "#dbbf8a", "#ead2a4"), "gravel": ("#c9b59a", "#bca88c", "#d4c2a8"),
    "arena": ("#b9a58e", "#ad9881"), "grass": ("#9ccf7f", "#8fc472"),
    "brick": ("#b5523f", "#a84a39", "#bf5c48"), "mortar": "#d8c7b0", "cap": "#8b6a4f",
    "timber": ("#c69567", "#b5835a", "#d0a273"), "timber_d": "#8b6343", "post": "#7a5538",
    "shed": ("#c4483e", "#b33f36"), "roof": ("#5b6069", "#4f545c"), "trim": "#f4efe6",
    "stone": ("#c7c0b4", "#b9b2a6", "#d3ccc0"), "stone_d": "#9a9387", "metal": "#5b6675", "steel": "#8e98a6",
    "crane": ("#f2c14e", "#e2b03d"), "crane_d": "#2a2b30", "leaf": ("#7dbb6a", "#6aa85b", "#8fcb78"),
    "bark": "#8b6a4f", "paper": "#eef3fb", "ink": "#3d6fd9", "sign": "#e9d6a6", "letter": "#6b4423",
    "board": "#55739a", "gold": "#e2b03d",
}


def bench_lows() -> list[tuple[float, float, float]]:
    """The workbenches' low corners (canvases bench1..bench6)."""
    return [(x, PLATFORM, BENCH_Z) for x in BENCH_X]


def ring_lows() -> list[tuple[float, float, float]]:
    """The arena benches' low corners (ring1..ring8): the north row west to
    east, then the south row west to east; 1 m between benches."""
    xs = [ARENA[0] - 2 * BENCH_M - 1.5 + i * (BENCH_M + 1.0) for i in range(4)]
    return [(x, PLATFORM, RING_Z[0]) for x in xs] + [(x, PLATFORM, RING_Z[1]) for x in xs]


def hall_lows() -> list[tuple[float, float, float]]:
    """The Hall plinths' canvases (hall1..hall8, newest first)."""
    return [(x, PLINTH, z) for z in HALL_Z for x in HALL_X]


def contest_lows() -> list[tuple[float, float, float]]:
    """The contest plinths' canvases (contest1..contest8, newest entry
    first): the front row west to east, then the back row."""
    return [(x, PLINTH, z) for z in CONTEST_Z for x in CONTEST_X]


def contest_sign_points() -> list[list[float]]:
    """Each contest plinth's sign, north of its front edge, a little east of
    the middle so it doesn't hide the build."""
    return [[x + BENCH_M - 0.75, 0.0, z - CONTEST_SIGN_DZ] for x, _, z in contest_lows()]


def sign_points() -> list[list[float]]:
    """Each workbench's sign, south of its bench's front right corner."""
    return [[x + BENCH_M - 0.5, 0.0, BENCH_Z + BENCH_M + SIGN_DZ] for x in BENCH_X]


def ring_spawns() -> list[tuple[tuple[float, float, float], float]]:
    """Where a build-off builder starts: in front of their bench, facing it."""
    out = []
    for x, _, z in ring_lows():
        north = z < 0
        out.append(((x + BENCH_M / 2, 0.0, z + BENCH_M + 1.25 if north else z - 1.25), 0.0 if north else 180.0))
    return out


def _add_palette(p: Palette) -> dict:
    out = {}
    for name, value in COLOURS.items():
        if isinstance(value, tuple):
            out[name] = [p.add(f"{name}{i}", hexc) for i, hexc in enumerate(value)]
        else:
            out[name] = p.add(name, value)
    # the block colours (stacks of blocks round the yard look like the builds)
    out["blocks"] = [p.add(f"block_{n}", h) for n, h in zip(blueprints.NAMES, blueprints.COLOURS)]
    out["lamp"] = p.add("lamp", "#fff0c4", "glow", light={"night_only": True, "range": 8.0, "energy": 1.4})
    out["window"] = p.add("window", "#ffe3a3", "glow")
    out["glow_ring"] = p.add("glow_ring", "#7fd6ff", "glow")
    out["water"] = p.add("water", "#7cc4e4", "water")
    return out


def _pick(colours, h):
    return np.asarray(colours, np.uint8)[h % len(colours)]


class Yard(SpaceScene):
    def __init__(self) -> None:
        super().__init__("yard", {})

    def build(self) -> None:
        pal = Palette()
        self.c = _add_palette(pal)
        self.g = VoxelGrid((-HALF - 1, -0.25, -HALF - 1), (HALF + 1, 14.0, HALF + 1), 0.25, pal)
        self.leaves = VoxelGrid((-HALF - 1, 0, -HALF - 1), (HALF + 1, 9.0, HALF + 1), 0.5, pal)
        self.logic = {"panes": {}, "sounds": {}}

        self._ground()
        self._wall_and_arch()
        self._workbenches()
        self._shed()
        self._arena()
        self._hall()
        self._contest()
        self._boards()
        self._crane()
        self._decor()
        self._lamps()
        self._trees()

        self.add_voxels("yard", self.g)
        self.add_voxels("leaves", self.leaves)

        self.spawn("arch", "Yard arch", (HALF - 4.5, 0, 0), yaw=90.0)
        self.spawn("arena", "Build-off arena", (ARENA[0], 0, ARENA[1] + 2.0), yaw=0.0)
        for i, (t, yaw) in enumerate(ring_spawns()):
            self.spawn(f"ring{i + 1}", f"Build-off bench {i + 1}", t, yaw=yaw)
        self._game()

        # The first view is the thumbnail (build.py shots --thumbnails).
        self.view("above", (30, 30, 30), (-4, 0, -4), fov=55)
        self.view("arch", (HALF - 2.5, 1.7, 1.5), (0, 1.5, -4), fov=60)
        self.view("benches", (-14.0, 5.0, -11.0), (-4.0, 0.5, -26.0), fov=60)
        self.view("bench", (-9.0, 2.6, -17.5), (-9.0, 1.2, -24.0), fov=55)
        self.view("shed", (3.5, 1.8, -5.5), (0.0, 1.5, -12.0), fov=55)
        self.view("arena", (-3.0, 7.0, -4.0), (-19.5, 0.5, -1.0), fov=60)
        self.view("hall", (5.0, 5.0, 10.0), (16.0, 1.0, 17.0), fov=60)
        self.view("crane", (-8.0, 3.0, 12.0), (CRANE[0], 6.0, CRANE[1]), fov=60)
        self.view("contest", (-3.0, 4.5, 9.0), (-17.0, 1.0, 19.0), fov=60)

    # ground -------------------------------------------------------------------
    def _ground(self):
        g, c = self.g, self.c
        g.box((-HALF - 1, -0.25, -HALF - 1), (HALF + 1, 0, HALF + 1), noise(c["sand"], [3, 2, 2], seed=4, cell=8))
        self.col_box("ground", (0, -0.25, 0), (2 * HALF + 2, 0.5, 2 * HALF + 2))
        gravel = noise(c["gravel"], [3, 2, 1], seed=6, cell=2)
        g.box((-8.0, -0.25, -1.5), (HALF, 0, 1.5), gravel)  # the path in from the arch
        g.box((-1.5, -0.25, -19.5), (1.5, 0, -1.5), gravel)  # north to the benches
        g.box((-19.0, -0.25, -20.0), (19.0, 0, -17.5), gravel)  # along the benches
        g.box((13.0, -0.25, 1.5), (16.0, 0, 26.5), gravel)  # south to the Hall
        # the arena floor: a darker round of packed earth
        ax, az = ARENA
        g.region((ax - 12.5, -0.25, az - 12.5), (ax + 12.5, 0, az + 12.5),
                 lambda u, v, w: (u - g.units(ax)) ** 2 + (w - g.units(az)) ** 2 <= g.units(12.0) ** 2,
                 noise(c["arena"], seed=7, cell=2))

    # wall and arch -------------------------------------------------------------
    def _wall_and_arch(self):
        g, c = self.g, self.c
        brick = bricks(c["brick"], c["mortar"], length=8, height=3, seed=3)
        e, t, h = HALF + 1, 1.0, 1.75
        i = 0
        for x0, z0, x1, z1 in ((-e, -e, e, -e + t), (-e, e - t, e, e), (-e, -e, -e + t, e),
                               (e - t, -e, e, -3.0), (e - t, 3.0, e, e)):
            g.box((x0, 0, z0), (x1, h, z1), brick)
            g.box((x0, h, z0), (x1, h + 0.25, z1), c["cap"])
            self.col_box(f"wall_{i}", ((x0 + x1) / 2, 1.0, (z0 + z1) / 2), (x1 - x0, 2.0, z1 - z0))
            i += 1
        # the arch: two timber posts and a beam with YARD on it
        for z in (-3.0, 2.5):
            g.box((e - 1.25, 0, z), (e - 0.75, 4.5, z + 0.5), c["timber_d"])
            self.col_box(f"arch_post_{'n' if z < 0 else 's'}", (e - 1.0, 2.25, z + 0.25), (0.5, 4.5, 0.5))
        # the beam, and YARD on its inner face (it reads left to right from inside)
        rows = text_rows("YARD")
        w = text_width("YARD") * 0.25
        top = 4.25 + len(rows) * 0.25 + 0.25
        g.box((e - 1.25, 4.0, -3.5), (e - 0.75, top, 3.5), c["timber"][0])
        g.extrude(rows, {"#": c["letter"]}, at=(e - 1.5, 4.25, -w / 2), plane="zy")
        self.link("plaza_arch", "../plaza#yard_gate", (HALF - 0.4, 0, 0), yaw=-90.0, title="Plaza",
                  size=(4.0, 3.5, 0.6),
                  style={"surface": "shimmer", "particles": "leaves", "color": "#8fd16a", "arrive": "ring",
                         "sound": "wind", "enter_sound": "whoosh", "transition": "fade"})

    # workbenches -----------------------------------------------------------------
    def _platform(self, x, z, name, h=PLATFORM, pad=0.5):
        g, c = self.g, self.c
        wood = planks(c["timber"], width=2, length=8, axis="x", seed=int(x * 7 + z))
        g.box((x - pad, 0, z - pad), (x + BENCH_M + pad, h, z + BENCH_M + pad), wood)
        self.col_box(name, (x + BENCH_M / 2, h / 2, z + BENCH_M / 2), (BENCH_M + 2 * pad, h, BENCH_M + 2 * pad))

    def _workbenches(self):
        g, c = self.g, self.c
        for i, (x, _, z) in enumerate(bench_lows()):
            self._platform(x, z, f"bench_platform_{i + 1}")
            # a pegboard behind the bench with a few tools on it
            g.box((x - 0.25, 0, z - 0.75), (x + BENCH_M + 0.25, 2.5, z - 0.5), c["timber_d"])
            for k, colour in enumerate(c["blocks"][i * 2:i * 2 + 3]):
                bx = x + 0.75 + k * 1.25
                g.box((bx, 1.5, z - 0.5), (bx + 0.5, 2.0, z - 0.25), colour)
            self.col_box(f"pegboard_{i + 1}", (x + BENCH_M / 2, 1.25, z - 0.625), (BENCH_M + 0.5, 2.5, 0.25))

    # Rivet's shed ------------------------------------------------------------------
    def _shed(self):
        g, c = self.g, self.c
        x0, z0, x1, z1 = SHED
        walls = bricks(c["shed"], c["mortar"], length=6, height=3, seed=11)
        g.box((x0, 0, z0), (x1, 3.0, z1), walls)
        # the counter window on the south side, a counter and rolled blueprints
        g.box((x0 + 1.0, 1.0, z1 - 0.25), (x1 - 1.0, 2.25, z1), 0)
        g.box((x0 + 0.75, 0.75, z1), (x1 - 0.75, 1.0, z1 + 0.5), c["timber"][1])
        for k, bx in enumerate((-1.5, -0.75, 0.75)):
            g.box((bx, 1.0, z1 + 0.125), (bx + 0.5, 1.125, z1 + 0.375), c["paper"])
            g.box((bx + 0.125, 1.0, z1 + 0.125), (bx + 0.25, 1.125, z1 + 0.375), c["ink"])
        # a roof sloping to the back, trim and a lit window in the back room
        g.slope((x0 - 0.5, 3.0, z0 - 0.5), (x1 + 0.5, 3.75, z1 + 0.75), c["roof"][0], rise="-z")
        g.box((x0, 2.75, z1), (x1, 3.0, z1 + 0.25), c["trim"])
        g.box((x0 - 0.125, 1.25, z0 + 1.5), (x0, 2.0, z0 + 3.0), c["window"])
        # a sign on the roof edge over the window: PLANS
        rows = text_rows("PLANS")
        w = text_width("PLANS") * 0.25
        sign_y = 3.0
        g.box((-w / 2 - 0.25, sign_y, z1 + 0.25), (w / 2 + 0.25, sign_y + len(rows) * 0.25 + 0.5, z1 + 0.5),
              c["sign"])
        g.extrude(rows, {"#": c["letter"]}, at=(-w / 2, sign_y + 0.25, z1 + 0.5), plane="xy")
        self.col_box("shed", ((x0 + x1) / 2, 1.5, (z0 + z1) / 2), (x1 - x0, 3.0, z1 - z0))
        self.col_box("shed_counter", (0, 0.5, z1 + 0.25), (x1 - x0 - 1.5, 1.0, 0.5))

    # the build-off arena -------------------------------------------------------------
    def _arena(self):
        g, c = self.g, self.c
        for i, (x, _, z) in enumerate(ring_lows()):
            self._platform(x, z, f"ring_platform_{i + 1}")
            # the glow plate round the bench's platform, shown while it is voted on
            plate = VoxelGrid((-0.75, 0, -0.75), (BENCH_M + 0.75, 0.25, BENCH_M + 0.75), 0.25, g.palette)
            plate.box((-0.75, 0, -0.75), (BENCH_M + 0.75, 0.25, BENCH_M + 0.75), c["glow_ring"])
            plate.box((-0.5, 0, -0.5), (BENCH_M + 0.5, 0.25, BENCH_M + 0.5), 0)
            self.add_prop(f"glow{i + 1}", plate, position=(x, 0.0, z))
        # the podium: three steps, the winner's in the middle
        ax, az = ARENA
        stone = noise(c["stone"], seed=31)
        for dx, h, colour in ((-1.5, 0.5, c["blocks"][11]), (0.0, 0.75, c["gold"]), (1.5, 0.25, c["blocks"][14])):
            g.box((ax + dx - 0.75, 0, az - 0.75), (ax + dx + 0.75, h, az + 0.75), stone)
            g.box((ax + dx - 0.75, h - 0.25, az + 0.5), (ax + dx + 0.75, h, az + 0.75), colour)  # a coloured lip
            self.col_box(f"podium_{dx:+.0f}", (ax + dx, h / 2, az), (1.5, h, 1.5))
        self.zone("arena", (ax - 12.0, 0, az - 11.5), (ax + 12.0, 4.0, az + 11.5))

    # the Hall of builds ------------------------------------------------------------------
    def _hall(self):
        g, c = self.g, self.c
        stone = noise(c["stone"], seed=41)
        for i, (x, y, z) in enumerate(hall_lows()):
            g.box((x - 0.25, 0, z - 0.25), (x + BENCH_M + 0.25, PLINTH, z + BENCH_M + 0.25), stone)
            g.box((x - 0.25, PLINTH - 0.25, z - 0.25), (x + BENCH_M + 0.25, PLINTH, z - 0.0), c["stone_d"])
            self.col_box(f"plinth_{i + 1}", (x + BENCH_M / 2, PLINTH / 2, z + BENCH_M / 2),
                         (BENCH_M + 0.5, PLINTH, BENCH_M + 0.5))
        # a low hedge round the Hall, open to the path on the north-west
        lv = self.leaves
        hedge = noise(c["leaf"], seed=42)
        x0, x1, z0, z1 = HALL_X[0] - 1.5, HALL_X[-1] + BENCH_M + 1.5, HALL_Z[0] - 2.0, HALL_Z[1] + BENCH_M + 1.5
        lv.box((x1 - 0.5, 0, z0), (x1, 1.0, z1), hedge)
        lv.box((x0, 0, z1 - 0.5), (x1, 1.0, z1), hedge)
        lv.box((x0, 0, z0), (x0 + 0.5, 1.0, z1), hedge)
        self.col_box("hall_hedge_e", (x1 - 0.25, 0.5, (z0 + z1) / 2), (0.5, 1.0, z1 - z0))
        self.col_box("hall_hedge_s", ((x0 + x1) / 2, 0.5, z1 - 0.25), (x1 - x0, 1.0, 0.5))
        self.col_box("hall_hedge_w", (x0 + 0.25, 0.5, (z0 + z1) / 2), (0.5, 1.0, z1 - z0))

    # the theme of the day's plinths ----------------------------------------------------------
    def _contest(self):
        """Eight plinths like the Hall's, lower and in timber, so the day's
        entries read as a show rather than the winners' stone."""
        g, c = self.g, self.c
        top = planks(c["timber"], width=2, length=8, axis="x", seed=71)
        for i, (x, y, z) in enumerate(contest_lows()):
            g.box((x - 0.25, 0, z - 0.25), (x + BENCH_M + 0.25, PLINTH, z + BENCH_M + 0.25), top)
            g.box((x - 0.25, PLINTH - 0.25, z - 0.25), (x + BENCH_M + 0.25, PLINTH, z), c["gold"])
            self.col_box(f"contest_plinth_{i + 1}", (x + BENCH_M / 2, PLINTH / 2, z + BENCH_M / 2),
                         (BENCH_M + 0.5, PLINTH, BENCH_M + 0.5))

    # boards ---------------------------------------------------------------------------------
    def _board(self, name: str, x: float, z: float, size=(2.4, 1.5), north: bool = False):
        """A board on two posts, facing south (or north, read from the path
        when it stands south of it)."""
        g, c = self.g, self.c
        w = size[0] / 2 + 0.25
        back = z + 0.125 if north else z - 0.125
        for dx in (-w, w - 0.25):
            g.box((x + dx, 0, back - 0.125), (x + dx + 0.25, 2.75, back + 0.125), c["post"])
        g.box((x - w, 0.875, back - 0.125), (x + w, 2.625, back + 0.125), c["timber"][0])
        g.box((x - w - 0.25, 2.625, back - 0.25), (x + w + 0.25, 2.875, back + 0.25), c["shed"][0])
        self.col_box(f"board_{name}", (x, 1.375, back), (2 * w + 0.5, 2.75, 0.5))
        if north:
            self.pane(name, (x, 1.75, z - PANE_LIFT), size, yaw=180.0)
        else:
            self.pane(name, (x, 1.75, z + PANE_LIFT), size, yaw=0.0)

    def _boards(self):
        self._board("top", *TOP_BOARD)
        self._board("buildoff", *BUILDOFF_BOARD)
        self._board("today", *TODAY_BOARD, north=True)

    # the crane -------------------------------------------------------------------------------
    def _crane(self):
        g, c = self.g, self.c
        cx, cz = CRANE
        h = 11.0
        yellow = c["crane"]
        for k in range(int(h / 0.25)):  # a lattice tower: corner posts, cross braces
            y = k * 0.25
            for dx, dz in ((-0.75, -0.75), (0.5, -0.75), (-0.75, 0.5), (0.5, 0.5)):
                g.box((cx + dx, y, cz + dz), (cx + dx + 0.25, y + 0.25, cz + dz + 0.25), yellow[k % 2])
            if k % 8 == 4:
                g.box((cx - 0.75, y, cz - 0.75), (cx + 0.75, y + 0.25, cz + 0.75), yellow[0])
                g.box((cx - 0.5, y, cz - 0.5), (cx + 0.5, y + 0.25, cz + 0.5), 0)
        g.box((cx - 1.0, h, cz - 1.0), (cx + 1.0, h + 1.0, cz + 1.0), yellow[1])  # cab
        g.box((cx - 0.75, h + 0.25, cz + 1.0), (cx + 0.75, h + 0.75, cz + 1.25), c["window"])
        g.box((cx - 7.0, h + 1.0, cz - 0.25), (cx + 9.0, h + 1.5, cz + 0.25), yellow[0])  # jib
        g.box((cx - 7.0, h + 0.25, cz - 0.5), (cx - 5.0, h + 1.0, cz + 0.5), c["stone_d"])  # counterweight
        g.box((cx + 8.0, 4.0, cz - 0.05), (cx + 8.125, h + 1.0, cz + 0.075), c["crane_d"])  # cable
        g.box((cx + 7.5, 3.0, cz - 0.5), (cx + 8.75, 4.0, cz + 0.5), c["blocks"][7])  # a block on the hook
        g.box((cx - 1.5, 0, cz - 1.5), (cx + 1.5, 0.5, cz + 1.5), c["stone_d"])
        self.col_box("crane", (cx, 0.75 + 5.0, cz), (2.0, 11.5, 2.0))
        self.col_box("crane_base", (cx, 0.25, cz), (3.0, 0.5, 3.0))

    # small things ----------------------------------------------------------------------------
    def _stack(self, x: float, z: float, n: int, seed: int, name: str):
        """A pile of 0.5 m blocks in the build colours."""
        g = self.g
        blocks = self.c["blocks"]
        k = 0
        top = 0.0
        for layer in range(n):
            size = n - layer
            for i in range(size):
                for j in range(size - (layer % 2)):
                    if hash3(i, layer, j, seed) % 5 == 0 and layer:
                        continue
                    bx, bz = x + i * 0.5 + layer * 0.25, z + j * 0.5 + layer * 0.25
                    g.box((bx, layer * 0.5, bz), (bx + 0.5, layer * 0.5 + 0.5, bz + 0.5),
                          blocks[int(hash3(i, layer, j, seed + 1)) % 10])
                    k += 1
            top = (layer + 1) * 0.5
        self.col_box(name, (x + n * 0.25, top / 2, z + n * 0.25), (n * 0.5, top, n * 0.5))

    def _scaffold(self, x0, z0, x1, z1, h, name):
        g, c = self.g, self.c
        for x in (x0, x1 - 0.125):
            for z in (z0, z1 - 0.125):
                g.box((x, 0, z), (x + 0.125 * 2, h, z + 0.25), c["steel"])
        for y in np.arange(1.5, h, 1.5):
            g.box((x0, y, z0), (x1, y + 0.25, z1), planks(c["timber"], width=2, length=6, axis="x", seed=int(y * 9)))
        self.col_box(name, ((x0 + x1) / 2, h / 2, (z0 + z1) / 2), (x1 - x0, h, z1 - z0))

    def _decor(self):
        g, c = self.g, self.c
        self._stack(-4.5, 18.0, 4, 51, "stack_1")
        self._stack(-30.5, 21.5, 3, 52, "stack_2")
        self._stack(4.5, -5.5, 2, 53, "stack_3")
        self._stack(24.0, -9.0, 3, 54, "stack_4")
        self._stack(-30.0, -24.0, 3, 55, "stack_5")
        self._scaffold(4.0, -17.0, 6.5, -12.5, 4.5, "scaffold_shed")
        self._scaffold(-30.5, 14.5, -28.0, 19.5, 3.0, "scaffold_sw")
        # crates by the arch and the shed
        for k, (x, z) in enumerate(((26.0, 4.5), (27.0, 4.5), (26.5, 5.5), (-5.0, -13.0), (-5.0, -12.0))):
            g.box((x, 0, z), (x + 0.75, 0.75, z + 0.75), c["timber"][k % 3])
            g.box((x + 0.125, 0.75 - 0.125, z), (x + 0.625, 0.75, z + 0.75), c["timber_d"])
            self.col_box(f"crate_{k}", (x + 0.375, 0.375, z + 0.375), (0.75, 0.75, 0.75))
        # a water trough with a tap by the shed
        g.box((-6.5, 0, -10.5), (-4.5, 0.75, -9.75), c["stone_d"])
        g.box((-6.25, 0.25, -10.25), (-4.75, 0.625, -10.0), c["water"])
        self.col_box("trough", (-5.5, 0.375, -10.125), (2.0, 0.75, 0.75))

    # lamps -----------------------------------------------------------------------------------
    def _lamps(self):
        g, c = self.g, self.c
        spots = ((22.0, -2.25), (12.0, 2.25), (3.0, -2.25), (-8.0, 2.25), (-12.0, -19.0), (12.0, -19.0),
                 (-2.5, -19.0), (12.0, 10.0), (17.5, 18.5), (-19.5, -11.75), (-19.5, 11.75))
        for i, (x, z) in enumerate(spots):
            x, z = x + 0.125, z + 0.125
            g.box((x - 0.375, 0, z - 0.375), (x + 0.375, 0.5, z + 0.375), c["metal"])
            g.box((x - 0.125, 0.5, z - 0.125), (x + 0.125, 3.0, z + 0.125), c["metal"])
            g.box((x - 0.375, 3.0, z - 0.375), (x + 0.375, 3.75, z + 0.375), c["lamp"])
            g.box((x - 0.5, 3.75, z - 0.5), (x + 0.5, 4.0, z + 0.5), c["metal"])
            self.col_cyl(f"lamp_{i}", (x, 0, z), 0.4, 4.0)

    def _trees(self):
        g, lv, c = self.g, self.leaves, self.c
        for k, (x, z, s) in enumerate(((28.0, -27.0, 1.1), (27.0, 26.0, 1.0), (-6.0, 29.0, 1.2), (4.0, 27.0, 0.9),
                                       (28.5, 12.0, 1.0), (24.0, -18.0, 0.9))):
            x, z = x + 0.125, z + 0.125
            h = 2.5 * s
            g.box((x - 0.25, 0, z - 0.25), (x + 0.25, h, z + 0.25), c["bark"])
            lv.ellipsoid((x, h + 1.0 * s, z), (1.75 * s, 1.5 * s, 1.75 * s), noise(c["leaf"], seed=60 + k),
                         holes=0.15, seed=k)
            self.col_cyl(f"tree_{k}", (x, 0, z), 0.35, h)

    # the game ----------------------------------------------------------------------------------
    def _game(self):
        palette = list(blueprints.COLOURS)
        self.logic["palettes"] = {"blocks": palette}
        for i, at in enumerate(bench_lows()):
            self.canvas(f"bench{i + 1}", at, (CELLS, CELLS, CELLS), VOXEL, "blocks", prompt="Build")
        for i, at in enumerate(ring_lows()):
            self.canvas(f"ring{i + 1}", at, (CELLS, CELLS, CELLS), VOXEL, "blocks", prompt="Build")
        for i, at in enumerate(hall_lows()):
            seed = yard_rules.HALL_SEED[i] if i < len(yard_rules.HALL_SEED) else ""
            # turned round so a build's front (the side its builder faced) faces the path
            x, y, z = at
            self.canvas(f"hall{i + 1}", (x + BENCH_M, y, z + BENCH_M), (CELLS, CELLS, CELLS), VOXEL, "blocks",
                        yaw=180.0, initial=f"blueprints/{seed}.vox" if seed else "")
        for i, (x, y, z) in enumerate(contest_lows()):  # turned like the Hall's: the build faces the signs
            self.canvas(f"contest{i + 1}", (x + BENCH_M, y, z + BENCH_M), (CELLS, CELLS, CELLS), VOXEL, "blocks",
                        yaw=180.0)
        self.logic["things"] = {f"glow{i + 1}": {"nodes": [f"glow{i + 1}"], "visible": False} for i in range(8)}
        self.prop_set("signs", yard_rules.sign_models(self.g.palette, self.c), positions=sign_points(),
                      initial="free", labels=["Free bench"] * len(BENCH_X), prompts=yard_rules.sign_prompts(),
                      range=2.5)
        self.prop_set("contest_signs", yard_rules.contest_sign_models(self.g.palette, self.c),
                      positions=contest_sign_points(), initial="empty", labels=["Free plinth"] * 8,
                      prompts=yard_rules.contest_sign_prompts(), range=2.5)
        self.npc("rivet", RIVET, yaw=180.0, title="Rivet", avatar="npcs/rivet.vrm", prompt="Talk",
                 range=3.0, notice=6.0, look_at_players=True)
        self.nav = "auto"
        self.logic["panes"] = yard_rules.pane_entries()
        self.logic["sounds"] = {"chime": {"file": "sounds/chime.wav", "volume": 0.7},
                                "done": {"file": "sounds/chime.wav", "volume": 0.8, "confetti": True},
                                "horn": {"file": "sounds/horn.wav", "volume": 0.6}}
        self.logic["hud"] = yard_rules.hud()
        self.logic["min_app"] = "0.4.0"
        self.logic_files.update(blueprints.files())
        self.logic_files.update(yard_rules.files(sign_points()))
        self.logic_files["sounds/chime.wav"] = chime_wav()
        self.logic_files["sounds/horn.wav"] = horn_wav()
        self.logic_files["npcs/rivet.vrm"] = rivet.make(GENERATOR)[0]


def _wav(frames: bytearray, rate: int) -> bytes:
    head = struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36 + len(frames), b"WAVE", b"fmt ", 16, 1, 1, rate, rate * 2, 2,
                       16, b"data", len(frames))
    return head + bytes(frames)


def chime_wav(rate: int = 22050) -> bytes:
    """Three rising bell notes: a blueprint done (16-bit mono WAV)."""
    frames = bytearray()
    for f0, dur in ((784.0, 0.12), (988.0, 0.12), (1318.5, 0.45)):
        n = int(rate * dur)
        for i in range(n):
            t = i / rate
            env = math.exp(-t * 7.0)
            v = math.sin(2 * math.pi * f0 * t) + 0.25 * math.sin(2 * math.pi * 3 * f0 * t)
            frames += struct.pack("<h", int(round(6500 * env * v)))
    return _wav(frames, rate)


def horn_wav(rate: int = 22050, seconds: float = 0.7) -> bytes:
    """A short brassy horn: a build-off starts or ends."""
    n = int(rate * seconds)
    frames = bytearray()
    for i in range(n):
        t = i / rate
        env = min(1.0, t / 0.04) * min(1.0, (seconds - t) / 0.15)
        f0 = 233.1
        v = sum(math.sin(2 * math.pi * f0 * k * t) / k for k in range(1, 7))
        frames += struct.pack("<h", int(round(5200 * env * v)))
    return _wav(frames, rate)


def main() -> int:
    return run(Yard(), HERE, {
        "title": "Build Yard",
        "description": "Sample game space: build with blocks, copy Rivet's blueprints for stars, "
                       "and win build-offs voted on by everyone",
        "spawn": "arch",
        "environment": {
            "gravity": -9.81,
            "sky_colors": {"top": "#7fb2e8", "horizon": "#fbe6cc", "ground": "#a89a80"},
            "sun": {"yaw": 35, "elevation": 52, "color": "#fff0d8", "energy": 1.1},
            "ambient": {"color": "#d6e2ff", "energy": 0.6},
            "edges": "crisp",
            "skybox": {"preset": "pastel", "horizon": "hills", "clouds": {"cover": 0.3},
                       "time": {"hour": 11, "cycle_minutes": 30}},
        },
    }, (TRI_MIN, TRI_MAX), __doc__)


if __name__ == "__main__":
    sys.exit(main())
