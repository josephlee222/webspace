#!/usr/bin/env python3
"""Generate Neon City, the "city" sample space (0.4.0 M24-C, M24-D): a voxel
megacity at night, 576 m across in 6 x 6 districts of 96 m, round a 336 m
Spire, streamed as you walk.

    python3 samples/city/generate.py           # write the files (a minute or two)
    python3 samples/city/generate.py --check   # fail if space.json is stale

It is big, so `build.py assets` skips it unless asked (`build.py assets
--city`); pack it for delivery with `build.py pack samples/city`.

Layout (metres, glTF +Y up, -Z north): cells A1 (north-west) to F6
(south-east), drawn by districts.py on the city kit (tools/gltfgen/
citykit.py). Every cell streams in three tiers, each covering the next
(docs/voxel-spaces.md#districts): a 4 m copy always loaded, a 1 m copy out
to 350 m and the full district within 60 m. The base scene is what must
always be there: the ground with the canals' trenches, the Spire and its
plaza (where people arrive), the maglev loop and its stations, a 4 m
skyline round the city's edge, the sky lanes of flying traffic and the
canals' water taxis, the colliders that keep people out of the canals,
spawns, the portal home and the camera views for `build.py shots`.
"""

from __future__ import annotations

import random

import numpy as np
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parents[1] / "tools" / "gltfgen"))

import citykit as ck  # noqa: E402
import districts as dist  # noqa: E402
from spacegen import SpaceScene, run  # noqa: E402
from voxel import AIR, VoxelGrid, slabs  # noqa: E402

TRI_MIN, TRI_MAX = 20_000, 120_000  # the base scene (docs/performance.md)

SPIRE = 10.0  # half width of the Spire's foot
SPIRE_TOP = 320.0
SKY_DECK = 300.0
# The Spire narrows as it climbs: (half width, from, to).
SPIRE_TIERS = ((10.0, 0.0, 120.0), (8.0, 120.0, 200.0), (6.0, 200.0, 260.0), (4.0, 260.0, SPIRE_TOP))
# The skyline round the city (4 m cubes, not walkable) runs out to here.
SKYLINE_OUT = 576.0
GROUND_OUT = 704.0
GROUND_LO = -8.5  # two layers of 4 m cubes: the canals cut the top one

# The maglev: a loop on pillars over the avenues round the Spire's four
# cells, a spur east to the depot (E5) and a station in each district the
# loop passes (platform on the inner side, stairs down along the avenue).
QUAY_WALL = 2.5  # the invisible wall along the quays
TRACK = 96.0  # the loop's half width (the avenues between the inner and outer cells)
TRACK_Y = 14.0  # the deck's top
TRACK_W = 3.0
SPUR_END = 136.0  # the depot spur runs along z = TRACK from the loop to here
PILLAR_EVERY = 24.0
STAIR_STEP = 0.5  # steps of the track grid's cubes
# (title, sign, axis the side runs along, the side's line, along from, along
# to, which way the stairs run down: +1 on from `to`, -1 back from `from`).
STATIONS = (("Market", "MARKET", "z", -TRACK, -16.0, 16.0, 1),
            ("Stacks", "STACKS", "x", -TRACK, 4.0, 36.0, 1),
            ("Corporate", "CORP", "z", TRACK, 4.0, 36.0, 1),
            ("Canal", "CANAL", "x", TRACK, -36.0, -4.0, -1))
PLATFORM_W = 4.0


class NeonCity(SpaceScene):
    def __init__(self) -> None:
        super().__init__("city", {})
        self.pal = ck.palette()
        self.far_pal = ck.palette(spill=False)

    def build(self) -> None:
        self._ground()
        self._canals()
        self._plaza()
        self._spire()
        self._maglev()
        self._skyline()
        self._traffic()
        self._boats()
        self._people()
        self._views()
        dist.add_districts(self)

    # -- ground and plaza ----------------------------------------------------
    def _ground(self) -> None:
        # Two layers of 4 m cubes under everything, their top just below the
        # districts' asphalt (which covers it wherever a district is drawn).
        # The canals cut the top layer; the one below shows as water from
        # far away (the districts' own water lies higher, near and mid).
        lo, hi = (-GROUND_OUT, GROUND_LO, -GROUND_OUT), (GROUND_OUT, ck.GROUND, GROUND_OUT)
        g = VoxelGrid(lo, hi, 4.0, self.far_pal)
        g.box(lo, hi, "asphalt3")
        h = dist.HALF
        for row in dist.CANAL_ROWS:
            za, zc = dist.canal_z(row)
            g.box((-h, GROUND_LO + 4.0, za), (h, ck.GROUND, zc), AIR)
            g.box((-h, GROUND_LO, za), (h, GROUND_LO + 4.0, zc), "canal")
        # One chunk: a few dozen triangles, so culling it buys nothing and
        # every chunk costs draw calls (the mobile budget is 200 a scene).
        self.add_voxels("ground", g, chunk=2 * GROUND_OUT)
        # The walkable ground, in strips between the canals.
        z = -h
        for i, (za, zc) in enumerate([dist.canal_z(r) for r in dist.CANAL_ROWS] + [(h, h)]):
            self.col_box(f"ground_{i}", (0, -0.5, (z + za) / 2), (2 * h, 1.0, za - z))
            z = zc

    def _canals(self) -> None:
        """What keeps walking safe by the canals whatever has streamed in:
        decks at the bridges, walls along the quays (higher than a jump,
        hidden behind the districts' rails) and the bed, should anyone get
        down there anyway."""
        h = dist.HALF
        bridges = dist.canal_bridges()
        for row in dist.CANAL_ROWS:
            za, zc = dist.canal_z(row)
            mz = (za + zc) / 2
            for i, (a, c) in enumerate(bridges):
                self.col_box(f"bridge_{row}_{i}", ((a + c) / 2, -0.5, mz), (c - a, 1.0, zc - za))
            for i, (a, c) in enumerate(dist._gaps(bridges, -h, h)):
                for side, q in (("n", za + 0.125), ("s", zc - 0.125)):
                    self.col_box(f"quay_{row}_{i}{side}", ((a + c) / 2, QUAY_WALL / 2, q), (c - a, QUAY_WALL, 0.25))
            self.col_box(f"canal_bed_{row}", (0, dist.CANAL_BED + 0.125, mz), (2 * h, 0.25, zc - za))

    def _plaza(self) -> None:
        p = dist.PLAZA
        g = VoxelGrid((-p, ck.GROUND, -p), (p, ck.STREET_TOP, p), ck.STREET_VOXEL, self.pal)
        blk = Canvas(g, "plaza")
        g.box((-p, ck.GROUND, -p), (p, 0, p), "asphalt")
        g.box((-p, 0, -p), (p, ck.PAVEMENT, p), slabs([self.pal["tile"], self.pal["walk"]], size=8, seed=5))
        for k in (-p, p - 0.25):  # kerbs round the plaza
            g.box((-p, 0, k), (p, ck.PAVEMENT, k + 0.25), "curb")
            g.box((k, 0, -p), (k + 0.25, ck.PAVEMENT, p), "curb")
        # A glowing ring set into the paving round the Spire's foot.
        r0 = SPIRE + 3
        for k in (-r0, r0 - 0.25):
            g.box((-r0, 0, k), (r0, ck.PAVEMENT, k + 0.25), ck.neon("cyan", "pulse"))
            g.box((k, 0, -r0), (k + 0.25, ck.PAVEMENT, r0), ck.neon("cyan", "pulse"))
        # The Spire's lobby: dark glass between corner piers, a neon band and
        # its name over each door.
        s = SPIRE
        g.box((-s, ck.PAVEMENT, -s), (s, ck.STREET_TOP, s), "wall")
        for face, (dx, dz) in (("n", (0, -1)), ("s", (0, 1)), ("e", (1, 0)), ("w", (-1, 0))):
            if dz:
                zf = s - 0.25 if dz > 0 else -s
                g.box((-s + 1.5, ck.PAVEMENT, zf), (s - 1.5, 8.0, zf + 0.25), "glass")
                g.box((-3, ck.PAVEMENT, zf), (3, 4.0, zf + 0.25), "shop")  # doors
                g.box((-s + 1.5, 8.0, zf), (s - 1.5, 8.25, zf + 0.25), ck.neon("pink", "flat"))
                ck.board_sign(blk, "SPIRE", ck.neon("pink"), 0.0, s + 0.25 if dz > 0 else -s - 0.25, 9.0, face,
                              back="wall3")
            else:
                xf = s - 0.25 if dx > 0 else -s
                g.box((xf, ck.PAVEMENT, -s + 1.5), (xf + 0.25, 8.0, s - 1.5), "glass")
                g.box((xf, ck.PAVEMENT, -3), (xf + 0.25, 4.0, 3), "shop")
                g.box((xf, 8.0, -s + 1.5), (xf + 0.25, 8.25, s - 1.5), ck.neon("pink", "flat"))
                ck.board_sign(blk, "SPIRE", ck.neon("pink"), s + 0.25 if dx > 0 else -s - 0.25, 0.0, 9.0, face,
                              back="wall3")
        self.col_box("spire", (0, SPIRE_TOP / 2, 0), (2 * s, SPIRE_TOP, 2 * s))
        # Four holo fountains in the plaza's corners: a pool, a rim and a
        # hologram rising from the water, with benches round them.
        for sx in (-1, 1):
            for sz in (-1, 1):
                cx, cz = sx * 21.0, sz * 21.0
                g.cylinder((cx, 0, cz), 4.5, 0.75, "concrete")
                g.cylinder((cx, 0.25, cz), 4.0, 0.5, "pool")
                g.cylinder((cx, 0.75, cz), 0.75, 0.5, "metal_d")
                g.cylinder((cx, 1.25, cz), 0.5, 6.0, "holo_cyan" if sx == sz else "holo_pink")
                self.col_cyl(f"fountain_{'we'[sx > 0]}{'ns'[sz > 0]}", (cx, 0, cz), 4.5, 0.75)
                ck.bench(blk, cx - sx * 6.5, cz, "z")
                ck.bench(blk, cx, cz - sz * 6.5, "x")
        # Lamps along the plaza's edges, a light on every other one.
        for i, t in enumerate((-18.0, -6.0, 6.0, 18.0)):
            for x, z, facing in ((t, -p + 1.5, "s"), (t, p - 1.5, "n"), (-p + 1.5, t, "e"), (p - 1.5, t, "w")):
                ck.lamp(blk, x, z, facing, light=i % 2 == 0)
        for i, lt in enumerate(blk.lights):
            self.light(f"plaza_lamp_{i}", lt["position"], color=lt["color"], energy=lt["energy"], range=lt["range"])
        blk.add_colliders(self)
        self.add_voxels("plaza", g, chunk=32.0)

    # -- the Spire -------------------------------------------------------------
    def _spire(self) -> None:
        g = VoxelGrid((-SPIRE - 1, ck.STREET_TOP, -SPIRE - 1), (SPIRE + 1, SPIRE_TOP + 16, SPIRE + 1), 1.0,
                      self.far_pal)
        rng = random.Random(320)
        for i, (hw, y0, y1) in enumerate(SPIRE_TIERS):
            y0 = max(y0, ck.STREET_TOP)
            g.box((-hw, y0, -hw), (hw, y1, hw), "wall")
            seed = rng.randrange(1 << 30)
            faces = (((-hw, y0, -hw), (hw, y1, -hw + 1), 2), ((-hw, y0, hw - 1), (hw, y1, hw), 2),
                     ((-hw, y0, -hw), (-hw + 1, y1, hw), 0), ((hw - 1, y0, -hw), (hw, y1, hw), 0))
            for k, (a, b, axis) in enumerate(faces):
                g.box(a, b, ck.window_pattern(g, seed + k, 0.45, 0.7, axis))
            for ex, ez in ((-hw, -hw), (hw - 1, -hw), (-hw, hw - 1), (hw - 1, hw - 1)):
                g.box((ex, y0, ez), (ex + 1, y1, ez + 1), ck.neon("pink", "flat"))
            ring = ck.neon("cyan" if i % 2 == 0 else "purple", "pulse")
            g.box((-hw - 1, y1 - 1, -hw - 1), (hw + 1, y1, hw + 1), ring)
        # The Sky Deck: a lit glass band near the top (its lift comes in M24-E).
        g.box((-4, SKY_DECK, -4), (4, SKY_DECK + 6, 4), "win_white")
        g.box((-1, SPIRE_TOP, -1), (1, SPIRE_TOP + 14, 1), "metal")
        g.box((-1, SPIRE_TOP + 14, -1), (1, SPIRE_TOP + 16, 1), "beacon")
        self.add_voxels("spire", g)

    # -- the maglev --------------------------------------------------------------
    def _maglev(self) -> None:
        """The loop's deck on pillars with rails on top and neon under its
        edges, the depot spur, and the four stations, in one 0.5 m grid.
        M24-E runs the trains along it."""
        t, y, w = TRACK, TRACK_Y, TRACK_W / 2
        g = VoxelGrid((-t - 4, 0, -t - 4), (SPUR_END + 4, y + 5, t + 4), 0.5, self.pal)
        blk = Canvas(g, "maglev")
        cyan = ck.neon("cyan", "flat")
        runs = [("x", -t, -t - w, t + w), ("x", t, -t - w, SPUR_END), ("z", -t, -t - w, t + w), ("z", t, -t - w, t + w)]
        for axis, line, a, c in runs:  # (axis it runs along, the line, from, to)
            def box(lo_along, hi_along, lo_across, hi_across, y0, y1, fill):
                if axis == "x":
                    blk.box((lo_along, y0, line + lo_across), (hi_along, y1, line + hi_across), fill)
                else:
                    blk.box((line + lo_across, y0, lo_along), (line + hi_across, y1, hi_along), fill)
            box(a, c, -w, w, y - 1.0, y, "metal_d")
            box(a, c, -w, -w + 0.5, y - 1.0, y - 0.5, cyan)
            box(a, c, w - 0.5, w, y - 1.0, y - 0.5, cyan)
            for r in (-1.0, 0.5):  # the rails, set flush into the deck (a raised one shades it cube by cube)
                box(a, c, r, r + 0.5, y - 0.5, y, "metal")
            lo = (a, y - 1.0, line - w) if axis == "x" else (line - w, y - 1.0, a)
            hi = (c, y, line + w) if axis == "x" else (line + w, y, c)
            blk.collide("deck", lo, hi)
            for p in np.arange(-t, c - 1.0, PILLAR_EVERY):
                if axis == "x":
                    blk.box((p - 1, 0, line - 1), (p + 1, y - 1.0, line + 1), "concrete")
                    blk.collide("pillar", (p - 1, 0, line - 1), (p + 1, y - 1.0, line + 1))
                else:
                    blk.box((line - 1, 0, p - 1), (line + 1, y - 1.0, p + 1), "concrete")
                    blk.collide("pillar", (line - 1, 0, p - 1), (line + 1, y - 1.0, p + 1))
        # The spur's buffer stop.
        blk.box((SPUR_END - 0.5, y, t - w), (SPUR_END, y + 1.5, t + w), "metal_d")
        blk.box((SPUR_END - 0.5, y + 1.0, t - w), (SPUR_END, y + 1.5, t + w), ck.neon("red", "blink"))
        for _title, sign, axis, line, a, c, down in STATIONS:
            _station(blk, sign, axis, line, a, c, down)
        blk.add_colliders(self)
        self.add_voxels("maglev", g, chunk=128.0)

    # -- the skyline round the city --------------------------------------------
    def _skyline(self) -> None:
        """Blocks of towers in 4 m cubes from the city's edge out to
        SKYLINE_OUT, taller near the city: the middle distance between the
        districts and the sky's megacity horizon."""
        out, edge = SKYLINE_OUT, dist.HALF + 8
        g = VoxelGrid((-out, 0, -out), (out, 160, out), 4.0, self.far_pal)
        rng = random.Random(640)
        lit = [self.far_pal["win_warm"], self.far_pal["win_cool"], self.far_pal["win_white"]]
        for bx in range(int(-out), int(out), 36):
            for bz in range(int(-out), int(out), 36):
                d = max(abs(bx + 18), abs(bz + 18))
                if d < edge + 18:
                    continue
                for _ in range(rng.choice((1, 1, 2))):
                    w, dd = rng.choice((8, 12, 16)), rng.choice((8, 12, 16))
                    x0, z0 = bx + rng.choice((0, 4, 8)), bz + rng.choice((0, 4, 8))
                    near = d < edge + 120
                    h = rng.choice((48, 64, 80, 100, 124, 148)) if near else rng.choice((24, 36, 48, 64, 80))
                    g.box((x0, 0, z0), (x0 + w, h, z0 + dd), "wall3")
                    for y in range(8, h - 4, 8):  # lit storeys: a band round the tower
                        if rng.random() < 0.25:
                            g.box((x0, y, z0), (x0 + w, y + 4, z0 + dd), rng.choice(lit))
                            g.box((x0 + 4, y, z0 + 4), (x0 + w - 4, y + 4, z0 + dd - 4), "wall3")
                    if rng.random() < 0.3:
                        g.box((x0, 0, z0), (x0 + 4, h, z0 + 4), ck.neon(rng.choice(ck.NEON_NAMES), "flat"))
                    if rng.random() < 0.5:
                        g.box((x0 + 4, h, z0 + 4), (x0 + 8, h + 4, z0 + 8), "beacon")
        # 384 m chunks: a ring of eight round the city (its middle is empty),
        # so the camera still culls the part behind it.
        self.add_voxels("skyline", g, chunk=384.0)

    # -- sky lanes ---------------------------------------------------------------
    def _traffic(self) -> None:
        car = ck.car(self.far_pal)
        car_pink = ck.car(self.far_pal, "car_body2", "pink")
        bus = ck.bus(self.far_pal)
        h = dist.HALF - 12
        # A loop round the Spire over its ring avenue, and two over the
        # whole city at different heights, one each way.
        self.traffic("spire_loop", _square(36.0, 34.0), {"car": car, "car_pink": car_pink}, speed=16.0, count=24)
        self.traffic("city_loop", _square(h, 52.0), {"car": car, "bus": bus}, speed=22.0, count=40)
        self.traffic("city_loop_back", _square(h - 24, 64.0)[::-1], {"car_pink": car_pink, "car": car}, speed=24.0,
                     count=40)
        # Runs down the avenues between the columns, out on one side and
        # back on the other.
        for i, x in enumerate((-192.0, -96.0, 96.0, 192.0)):
            y = 40.0 + 6 * (i % 2)
            self.traffic(f"avenue_{i}", [(x - 3, y, -h), (x - 3, y, h), (x + 3, y + 4, h), (x + 3, y + 4, -h)],
                         {"car": car, "car_pink": car_pink}, speed=20.0, count=20)

    def _boats(self) -> None:
        """Water taxis up each canal and back, under the bridges."""
        taxi = ck.boat(self.far_pal)
        taxi_pink = ck.boat(self.far_pal, "pink")
        h = dist.HALF - 8
        y = dist.WATER_TOP - 0.125  # the waterline neon half in the water
        for row in dist.CANAL_ROWS:
            za, zc = dist.canal_z(row)
            mz = (za + zc) / 2
            self.traffic(f"canal_{row}", [(-h, y, mz - 3), (h, y, mz - 3), (h, y, mz + 3), (-h, y, mz + 3)],
                         {"taxi": taxi, "taxi_pink": taxi_pink}, speed=4.0, count=10)

    # -- people -----------------------------------------------------------------
    def _people(self) -> None:
        p = dist.PLAZA
        # The portal home stands at the plaza's south edge facing the Spire;
        # people arrive 4 m in front of it.
        self.link("home", "../plaza", (0, ck.PAVEMENT, p - 3.0), yaw=180.0, title="Plaza", size=(3.0, 4.0, 0.6),
                  style={"frame": "ring", "surface": "stars", "particles": "sparkles", "color": "#19f0ff",
                         "arrive": "ring", "sound": "hum", "enter_sound": "whoosh", "transition": "warp"})
        self.spawn("arrival", "Spire Plaza", (0, ck.PAVEMENT, p - 7.0), 0)
        self.spawn("market", "Neon Market", (-150.0, 0.0, 0.0), 90)
        self.spawn("stacks", "Arcology Stacks", (0.0, 0.0, -150.0), 0)
        self.spawn("gardens", "Rooftop Gardens", (-192.0, 0.0, -210.0), 0)
        self.spawn("corporate", "Corporate Row", (144.0, 0.0, 0.0), 0)
        self.spawn("canal", "Canal Quarter", (-150.0, ck.PAVEMENT, dist.canal_z(5)[0] - 1.5), 270)
        self.spawn("docks", "The Docks", (192.0, 0.0, 120.0), 180)

    def _views(self) -> None:
        mx, _ = dist.origin("A3")
        sx, sz = dist.origin("C2")
        gx, gz = dist.origin("A1")
        self.view("arrival", (0, 1.7, 26), (0, 30, 0), fov=70)
        self.view("spire_up", (16, 1.7, 22), (0, 220, 0), fov=70)
        self.view("ring_avenue", (36, 1.7, 40), (36, 8, -80), fov=65)
        self.view("market_alley", (mx + 22.5, 1.7, 8), (mx + 22.5, 6, 60), fov=65)
        self.view("market_avenue", (-150, 1.7, 0), (-260, 10, 0), fov=65)
        self.view("stacks_street", (sx + 48, 1.7, sz + 88), (sx + 48, 14, sz + 10), fov=65)
        self.view("stacks_walkway", (sx + 40, 9.7, sz + 15.5), (sx + 70, 14, sz + 15.5), fov=65)
        self.view("gardens_roof", (gx + 12, 12.7, gz + 12), (gx + 40, 14, gz + 40), fov=65)
        ex, ez = dist.origin("E3")
        cz = dist.canal_z(5)[0]
        sx6, sz6 = dist.origin("C6")
        self.view("corporate_avenue", (ex + 48, 1.7, ez + 60), (ex + 48, 30, ez - 40), fov=65)
        mz = sum(dist.canal_z(5)) / 2
        self.view("canal_bridge", (-144, 2.0, mz + 4), (-280, -2, mz), fov=65)
        self.view("club", (sx6 + 71, 1.95, sz6 + 62), (sx6 + 71, 4, sz6 + 92), fov=65)
        self.view("docks_cranes", (200, 1.7, cz - 8), (260, 20, cz + 24), fov=65)
        self.view("maglev", (-92.5, TRACK_Y + 1.7, -12), (-92.5, TRACK_Y, 60), fov=65)
        self.view("skyline", (0, 1.7, 270), (0, 40, -300), fov=60)
        self.view("aerial", (-420, 240, 420), (0, 30, 0), fov=55)


class Canvas(ck.Block):
    """Lets citykit recipes draw into one plain VoxelGrid (the plaza, the
    maglev): every recipe's colliders and lights are kept, names starting
    with `prefix`, for add_colliders."""

    def __init__(self, g: VoxelGrid, prefix: str) -> None:  # noqa: D107 (no Block grids)
        self.street = self.towers = g
        self.palette = g.palette
        self.colliders, self.hulls, self.lights = [], [], []
        self.rng = random.Random(0)
        self.seed = 0
        self.lit_scale = 1.0
        self.prefix = prefix
        self._names = {}

    @property
    def grids(self) -> list[VoxelGrid]:
        return [self.street]

    def name(self, kind: str) -> str:
        return f"{self.prefix}_{super().name(kind)}"

    def add_colliders(self, scene: SpaceScene) -> None:
        for name, c, size in self.colliders:
            scene.col_box(name, c, size)
        for name, c, pts in self.hulls:
            scene.col_hull(name, c, pts)


def _station(b: Canvas, sign: str, axis: str, line: float, a: float, c: float, down: int) -> None:
    """A maglev station on the inner side of the track's `line`: a platform
    from a to c (along `axis`) at the deck's height with a rail along its
    back, a canopy with the district's name and stairs down along
    the avenue next to the track (the canopy's neon lights it: the plaza's
    lamps already reach the track's meshes)."""
    y = TRACK_Y
    inner = 1 if line < 0 else -1  # towards the Spire
    near_edge = line + inner * TRACK_W / 2
    far_edge = near_edge + inner * PLATFORM_W
    p0, p1 = sorted((near_edge, far_edge))

    def box(along0, along1, across0, across1, y0, y1, fill):
        if axis == "x":
            b.box((along0, y0, across0), (along1, y1, across1), fill)
        else:
            b.box((across0, y0, along0), (across1, y1, along1), fill)

    def collide(kind, along0, along1, across0, across1, y0, y1):
        if axis == "x":
            b.collide(kind, (along0, y0, across0), (along1, y1, across1))
        else:
            b.collide(kind, (across0, y0, along0), (across1, y1, along1))

    box(a, c, p0, p1, y - 1.0, y, "concrete")
    box(a, c, p0, p1, y - 0.5, y, "tile")
    edge = (p0, p0 + 0.5) if inner > 0 else (p1 - 0.5, p1)  # the yellow line by the track
    box(a, c, *edge, y - 0.5, y, ck.neon("amber", "flat"))
    collide("platform", a, c, p0, p1, y - 1.0, y)
    back = (p1 - 0.5, p1) if inner > 0 else (p0, p0 + 0.5)
    # Rails along the back and across the ends, open where the stairs
    # leave (the 2 m next to the track at the end they run down from).
    stairs = sorted((near_edge, near_edge + inner * 2.0))
    rest = (stairs[1], p1) if inner > 0 else (p0, stairs[0])
    closed, open_end = ((a, a + 0.5), (c - 0.5, c)) if down > 0 else ((c - 0.5, c), (a, a + 0.5))
    for (along0, along1), (across0, across1) in (((a, c), back), (closed, (p0, p1)), (open_end, rest)):
        box(along0, along1, across0, across1, y, y + 1.0, "rail")
        collide("platform_rail", along0, along1, across0, across1, y, y + 2.5)
    # Canopy: posts along the back, a roof with a neon edge, the sign on its front.
    for t in np.arange(a + 1.0, c, 8.0):
        box(t, t + 0.5, *back, y, y + 4.0, "metal_d")
    box(a, c, p0, p1, y + 4.0, y + 4.5, "roof")
    box(a, c, *edge, y + 4.0, y + 4.5, ck.neon("cyan", "flat"))
    mid = (a + c) / 2
    face = {("x", 1): "s", ("x", -1): "n", ("z", 1): "e", ("z", -1): "w"}[(axis, inner)]
    front = back[1] if inner > 0 else back[0]
    if axis == "x":
        ck.board_sign(b, sign, ck.neon("pink"), mid, front, y + 1.5, face, scale=0.5)
    else:
        ck.board_sign(b, sign, ck.neon("pink"), front, mid, y + 1.5, face, scale=0.5)
    # Stairs down along the avenue, in the 2 m next to the track.
    rise = {("x", 1): "w", ("x", -1): "e", ("z", 1): "n", ("z", -1): "s"}[(axis, down)]
    run = 2 * STAIR_STEP * round(y / STAIR_STEP)
    start = c + run if down > 0 else a - run
    if axis == "x":
        ck.stairs(b, start, stairs[0], 2.0, 0.0, y, rise, step=STAIR_STEP)
    else:
        ck.stairs(b, stairs[0], start, 2.0, 0.0, y, rise, step=STAIR_STEP)


def _square(half: float, y: float) -> list[tuple[float, float, float]]:
    """A closed square path round the centre at height y."""
    return [(-half, y, -half), (half, y, -half), (half, y, half), (-half, y, half)]


def manifest() -> dict:
    return {
        "title": "Neon City",
        "description": "A voxel megacity at night: neon streets, the Spire, rain and flying traffic, streamed as you walk",
        "spawn": "arrival",
        "environment": {
            "gravity": -9.81,
            "edges": "crisp",
            # The moon casts no shadows: no shadow pass (most light is baked neon).
            "sun": {"shadows": False},
            "fog": {"color": "#2a1c4c", "density": 0.003},
            "skybox": {"preset": "night", "horizon": "city", "skyline": "megacity",
                       "clouds": {"cover": 0.35, "speed": 0.6, "color": "#5a3a7a"}, "time": {"hour": 23.5}},
            "weather": {"rain": 0.35, "wet": 0.7, "wind": 3.0, "wind_yaw": 20.0},
        },
    }


if __name__ == "__main__":
    sys.exit(run(NeonCity(), HERE, manifest(), (TRI_MIN, TRI_MAX), __doc__))
