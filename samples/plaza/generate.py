#!/usr/bin/env python3
"""Generate the "plaza" sample space (voxel style, voxel plan VX-3).

Writes samples/plaza/scene.glb and samples/plaza/space.json. The script is the
source of truth for the space; it fills voxel grids with the kit in
tools/gltfgen (voxel.py, voxmesh.py), and its output is byte-for-byte
reproducible on every OS, so space.json can carry the scene's sha256.

    python3 samples/plaza/generate.py           # write scene.glb + space.json
    python3 samples/plaza/generate.py --check   # fail if space.json is stale

Layout (metres, glTF +Y up, the lobby spawn looks towards -Z):

    centre: tiered fountain on a compass rose (spawn "fountain" in front)
    ring:   colonnade of 26 columns on a 20 m circle under a ring architrave,
            open to the south (welcome sign) and north
    north:  domed pavilion, then the stone gate with the portal to the gallery
    east:   stairs of 0.25 m steps up to a 3 m terrace with railings
    west:   a 30 degree ramp (walkable) and a 50 degree ramp (too steep)
    south:  lobby spawn, notice board, a wooden crate
    around: benches (two seats each, facing the fountain), planters, market
            stalls, lamps, flowerbeds, three kinds of trees, grass with
            flowers, a low wall with four arched gates
    time:   a timed pastel sky, one day every 30 minutes; street lamps and
            the pavilion's lanterns light up after dusk; the pool turns slowly
    logic:  a button by the fountain (v0.2 M10.16) switches its falling water
            (prop FountainFlow) and the lights in its pool for everyone in the
            room; rules in logic/rules.json (written here), tried by
            logic/tests/fountain.json (wsd logic test); a pane on the notice
            board (v0.2 M11-A, panes/board.json) shows it and switches it too
    farm:   a leafy portal in the south arch (v0.3 M18.13) to the farm sample,
            and one in the west arch (0.4.0 M21-B) to the Build Yard
    city:   a cyan ring on the east terrace (0.4.0 M24-E) to Neon City
    picnic: a small leafy door east of the lobby (0.4.0 M25.5) to Picnic Park
    greeter: Pip (an NPC, v0.3 M17.12) stands by the lobby spawn, waves at
            newcomers and, when talked to, offers in a dialogue pane
            (panes/greeter.json) to lead them to the gallery gate, then walks
            back; the room walks it over logic/nav.json (made from the
            colliders); tried by logic/tests/greeter.json

Contracts other code relies on (keep them when editing the layout):

    spawns lobby (0,0,24), fountain (0,0,7.5), gallery_door (0,0,-23) yaw
    180, farm_gate (0,0,39.5), yard_gate (-39.6,0,0) yaw -90, city_ring
    (29.2,3,0) yaw 90, picnic_gate (5,0,26) yaw 90, in that order
    (arrival spawns 4 m in front of their portals, so the camera never
    starts inside one); portal gallery_gate -> ../gallery#entrance at z -27; portal farm_arch -> ../farm#gate in the
    south arch (z 43.6, facing the plaza); portal yard_arch -> ../yard#arch
    in the west arch (x -43.6, facing the plaza); portal city_portal ->
    ../city#arrival on the terrace (x 33.2, facing the plaza); portal
    picnic_door -> ../picnic#start east of the lobby (9,0,26), facing -X;
    a flat, clear walk along x = 0 from z 24 to z 8; a colonnade pillar at
    (20,0,0) and nothing else between x 20.5 and the first step at x 22;
    stairs from x 22 (12 steps, 0.25 m high, 0.5 m deep) to a terrace top at
    3.0 m over x 28-34, |z| < 6; ramps centred on z 4 with smooth hull
    colliders, 2 m high, rising to -Z: 30 degrees at x -24 (height 1 m at its
    centre), 50 degrees at x -28; the 1 m crate standing at (5,0,18); ground collider out to +-44 m; the perimeter
    wall's 6 m gaps; the grain texture (packed spaces must have a texture);
    interactable fountain_button at (2, 1.3, 6.5), within reach of the
    fountain spawn; things flow (node FountainFlow) and lights
    fountain_lights (fountain_light_0, fountain_light_1); NPC greeter at
    (3,0,22), its walk to (0,0,-22.5) open on the nav graph.

Voxel sizes: 0.25 m for the ground and buildings, 0.125 m for the ramps (so
feet never float more than 6 cm over the smooth ramp collider), 0.5 m for
leaves (plus a 1 m copy for far away). Colliders are authored per feature
(OMI_physics_body / OMI_physics_shape), never per cube.
"""

from __future__ import annotations

import json
import math
import struct
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from gltfgen import wedge_hull  # noqa: E402
from spacegen import PANE_LIFT, SpaceScene, run  # noqa: E402
from voxel import AIR, Palette, VoxelGrid, bricks, hash3, noise, slabs  # noqa: E402
from voxfont import text_rows  # noqa: E402

HERE = Path(__file__).resolve().parent

# Triangle budget: a scene over it is refused, so later edits stay honest.
TRI_MAX = 160_000

PLAZA_HALF = 32.0  # paved square, 64 x 64 m
WORLD_HALF = 44.0  # grass border and wall out to 88 x 88 m
LEAF_FAR = 50.0  # metres: full leaves nearer than this, 1 m leaves beyond
CITY_RING_X = 33.2  # the Neon City ring stands at the terrace's east rail
PICNIC_DOOR = (9.0, 26.0)  # x, z of the small door to Picnic Park, east of the lobby

CRATE = (5.0, 18.0)  # x, z of the crate south-east of the lobby

# Pastel palette, written in sRGB (the kit converts to linear).
COLOURS = {
    "pave": ("#e9dcc3", "#e2d3b8", "#efe4cf"), "grout": "#cdbd9f",
    "worn": ("#f4ecdb", "#efe5d0"), "worn_grout": "#ddd0b6",
    "sand": ("#efe5d1", "#e6d9bf", "#dccdb0"), "mortar": "#cbbb9d", "trim": "#f7f0e2", "dark_sand": "#d2c09f",
    "rose_a": "#d98e73", "rose_b": "#f3c7a6", "rose_c": "#9fb4d0",
    "grass": ("#9ccf7f", "#8fc472", "#a6d68a"), "soil": "#9b7656",
    "flower": ("#f28b82", "#fbd46d", "#ffffff", "#c39bd3", "#f7a8c8"),
    "leaf": ("#7dbb6a", "#6aa85b", "#8fcb78"), "pine": ("#5f9e74", "#4f8c66", "#6fae82"),
    "blossom": ("#f4b8cf", "#eea3bf", "#f8cddc"), "bark": "#8b6a4f",
    "wood": ("#c69567", "#b5835a"), "metal": "#5b6675", "gold": "#e8c26a",
    "roof": ("#e08a72", "#d27a64", "#ea9a80"), "pool": "#86bfc2",
    "cloth": ("#e57373", "#6fa8dc", "#fbf6ec"), "fruit": ("#ef6f5e", "#f7b24f", "#a9d65b"),
    "board": "#55739a",
}


def _add_palette(p: Palette) -> dict:
    """Adds COLOURS to the palette; returns name -> index or list of indexes."""
    out = {}
    for name, value in COLOURS.items():
        if isinstance(value, tuple):
            out[name] = [p.add(f"{name}{i}", hexc) for i, hexc in enumerate(value)]
        else:
            out[name] = p.add(name, value)
    out["water"] = p.add("water", "#7cc4e4", "water", flow=(0.12, 0.08))  # the pool turns slowly
    out["foam"] = p.add("foam", "#b4e2f2", "water")
    out["glow"] = p.add("glow", "#fff1c9", "glow")
    # Street lamps and pavilion lanterns light up after dusk (v0.2 M8.12).
    out["lamp"] = p.add("lamp", "#fff0c4", "glow", light={"night_only": True, "range": 6.0, "energy": 1.4})
    out["lantern"] = p.add("lantern", "#ffd896", "glow",
                           light={"night_only": True, "range": 5.0, "energy": 1.0, "flicker": 0.25})
    out["button"] = p.add("button", "#e0605a")
    return out


def _pick(colours, h) -> np.ndarray:
    return np.asarray(colours, np.uint8)[h % len(colours)]


class Plaza(SpaceScene):
    def __init__(self) -> None:
        super().__init__("plaza", {})

    # building ---------------------------------------------------------------
    def build(self) -> None:
        pal = Palette()
        self.c = _add_palette(pal)
        # Main grid: ground layer below y = 0, buildings up to the pavilion roof.
        self.g = VoxelGrid((-WORLD_HALF, -0.25, -WORLD_HALF), (WORLD_HALF, 11.5, WORLD_HALF), 0.25, pal)
        # Leaves, at twice the size (a far copy is made from it).
        self.leaves = VoxelGrid((-WORLD_HALF, 0, -WORLD_HALF), (WORLD_HALF, 10, WORLD_HALF), 0.5, pal)
        # Ramps, at half size; offset so both ramps' ends land on cube edges.
        self.ramp_grid = VoxelGrid((-30, 0, -0.9375), (-22, 2.0, 6.9375), 0.125, pal)

        self._ground()
        self._compass_rose()
        self._worn_paths()
        self._perimeter_wall()
        self._fountain()
        self._colonnade()
        self._welcome_sign()
        self._pavilion()
        self._terrace()
        self._ramps()
        self._benches()
        self._planters()
        self._flowerbeds()
        self._stalls()
        self._lamps()
        self._notice_board()
        self._trees()
        self._bushes()
        self._gallery_gate()
        self._farm_gate()
        self._yard_gate()
        self._city_ring()
        self._picnic_door()
        self._crate()
        self._fountain_switch()
        self._greeter()

        self.add_voxels("plaza", self.g)
        self.add_voxels("ramps", self.ramp_grid)
        self.add_voxels("leaves", self.leaves, visible_until=LEAF_FAR)
        self.add_voxels("leaves_far", self.leaves.downsampled(), visible_from=LEAF_FAR)

        self.spawn("lobby", "Lobby", (0, 0, 24))
        self.spawn("fountain", "Fountain", (0, 0, 7.5))
        # Where people arrive from the gallery: in front of the gate, facing the plaza.
        self.spawn("gallery_door", "Gallery door", (0, 0, -23.0), yaw=180.0)
        # Where people arrive from the farm: inside the south arch, facing the plaza.
        self.spawn("farm_gate", "Farm gate", (0, 0, 39.5))
        # Where people arrive from the Build Yard: inside the west arch, facing the plaza.
        self.spawn("yard_gate", "Yard gate", (-39.6, 0, 0), yaw=-90.0)
        # Where people arrive from Neon City: on the terrace, facing the plaza.
        self.spawn("city_ring", "Neon City ring", (CITY_RING_X - 4.0, 3.0, 0), yaw=90.0)
        # Where people arrive from Picnic Park: by the lobby, facing the walk.
        self.spawn("picnic_gate", "Picnic Park door", (PICNIC_DOOR[0] - 4.0, 0, PICNIC_DOOR[1]), yaw=90.0)
        # Cameras for `build.py shots` (pictures for pull requests).
        self.view("lobby", (0, 1.7, 27), (0, 1.5, 0))
        self.view("fountain", (6, 2.2, 12), (0, 1.0, 0))
        self.view("above", (34, 28, 34), (0, 0, 0), fov=55)
        self.view("terrace", (31, 4.7, -4.5), (8, 1.5, 6), fov=65)
        self.view("market", (-4.5, 1.7, 8.5), (-9.5, 1.2, 13.5), fov=60)
        self.view("picnic_door", (4.5, 1.7, 24.0), (9.0, 1.3, 26.0), fov=60)
        self.view("pool", (3.0, 2.2, 6.6), (0.0, 0.3, 1.5), fov=60)
        self.view("switch", (3.0, 1.9, 9.0), (1.4, 1.0, 5.0), fov=55)
        self.view("board", (-6.0, 1.8, 26.5), (-7.0, 1.7, 23.0), fov=50)
        self.view("gallery_gate", (2.5, 1.8, -20.5), (0, 1.8, -27.0), fov=55)
        self.view("farm_gate", (2.5, 1.8, 36.5), (0, 1.9, 43.6), fov=60)
        self.view("yard_gate", (-36.5, 1.8, 2.5), (-43.6, 1.9, 0), fov=60)

    # ground -----------------------------------------------------------------
    def _ground(self):
        g, c = self.g, self.c
        grass = noise(c["grass"], [3, 2, 2], seed=2, cell=8)  # 2 m patches keep the quads big
        g.box((-WORLD_HALF, -0.25, -WORLD_HALF), (WORLD_HALF, 0, WORLD_HALF), grass)
        g.box((-PLAZA_HALF, -0.25, -PLAZA_HALF), (PLAZA_HALF, 0, PLAZA_HALF),
              slabs(c["pave"], size=4, grout=c["grout"], seed=5))
        self.col_box("ground", (0, -0.25, 0), (2 * WORLD_HALF, 0.5, 2 * WORLD_HALF))
        # a border of darker stone around the paving
        half, d = g.units(PLAZA_HALF), g.units(0.5)
        g.region((-PLAZA_HALF, -0.25, -PLAZA_HALF), (PLAZA_HALF, 0, PLAZA_HALF),
                 lambda u, v, w: (np.abs(u) > half - d) | (np.abs(w) > half - d), c["dark_sand"])
        # flowers dotted in the grass (on the ground, no collider: ankle high)
        flowers = c["flower"]
        g.region((-WORLD_HALF, 0, -WORLD_HALF), (WORLD_HALF, 0.25, WORLD_HALF),
                 lambda u, v, w: (((np.abs(u) > half + 2) | (np.abs(w) > half + 2))
                                  & (hash3(u, 0, w, 9) % 1000 < 6)),
                 lambda ix, iy, iz: _pick(flowers, hash3(ix, 1, iz, 11)))

    def _compass_rose(self):
        # An eight-point star of inlaid stone around the fountain, flush with
        # the paving: long points north/south/east/west, short diagonals.
        g, c = self.g, self.c
        long_, short_, width = g.units(11.0), g.units(7.5), g.units(2.0)
        ring_in, ring_out = g.units(11.25), g.units(11.75)
        diag_long = int(round(short_ * math.sqrt(2)))
        diag_w = int(round(width * math.sqrt(2)))

        def parts(u, w):
            straight = (((np.abs(u) * long_ + np.abs(w) * width) <= long_ * width)
                        | ((np.abs(w) * long_ + np.abs(u) * width) <= long_ * width))
            p, q = u + w, u - w
            diag = (((np.abs(p) * diag_w + np.abs(q) * diag_long) <= diag_long * diag_w)
                    | ((np.abs(q) * diag_w + np.abs(p) * diag_long) <= diag_long * diag_w))
            r2 = u * u + w * w
            ring = (r2 >= ring_in * ring_in) & (r2 <= ring_out * ring_out)
            return straight, diag, ring

        def rose(u, v, w):
            straight, diag, ring = parts(u, w)
            return straight | diag | ring

        off = int(round(2 * g.lo[0] / g.voxel)) + 1

        def colour(ix, iy, iz):
            u, w = 2 * ix + off, 2 * iz + off
            straight, diag, ring = parts(u, w)
            # each long point is split lengthwise into a dark and a light half
            body = np.where(u * w > 0, np.uint8(c["rose_a"]), np.uint8(c["rose_b"]))
            body = np.where(straight, body, np.uint8(c["rose_c"]))
            return np.where(ring, np.uint8(c["rose_a"]), body).astype(np.uint8)

        g.region((-12, -0.25, -12), (12, 0, 12), rose, colour)

    def _worn_paths(self):
        # Paler, smoother slabs where people walk: lobby to fountain to the
        # gallery gate, and across to the stairs and the ramps. Whole slabs
        # are worn or not, with a ragged edge picked per slab.
        g, c = self.g, self.c
        worn = slabs(c["worn"], size=4, grout=c["worn_grout"], seed=8)
        core, edge = g.units(1.0), g.units(2.0)
        off = int(round(2 * g.lo[0] / g.voxel)) + 1  # u of cube 0, so (u - off) // 8 is the slab

        def mask(u, v, w):
            # slab index of this cube, for the ragged edge
            sx, sz = (u - off) // 8, (w - off) // 8
            ragged = hash3(sx, 0, sz, 13) % 100 < 45
            ns = np.abs(u) <= core
            ew = np.abs(w - g.units(1.0)) <= core
            ns_edge = (np.abs(u) <= edge) & ragged
            ew_edge = (np.abs(w - g.units(1.0)) <= edge) & ragged
            return ns | ew | ns_edge | ew_edge

        for p0, p1 in (((-3, -0.25, 11.5), (3, 0, PLAZA_HALF - 0.5)), ((-3, -0.25, -28), (3, 0, -11.5)),
                       ((11.5, -0.25, -2), (22, 0, 4)), ((-22, -0.25, -2), (-11.5, 0, 4))):
            g.region(p0, p1, mask, worn, mode="replace")

    def _perimeter_wall(self):
        # Low brick wall with a coping at the grass edge; an arched gate in
        # the middle of each side (6 m clear).
        g, c = self.g, self.c
        sand = bricks(c["sand"], c["mortar"], length=8, height=3, seed=3)
        e, t, h = WORLD_HALF, 0.5, 0.75
        i = 0
        for x0, z0, x1, z1 in ((-e, e - t, -3, e), (3, e - t, e, e), (-e, -e, -3, -e + t), (3, -e, e, -e + t),
                               (e - t, -e, e, -3), (e - t, 3, e, e), (-e, -e, -e + t, -3), (-e, 3, -e + t, e)):
            g.box((x0, 0, z0), (x1, h, z1), sand)
            g.box((x0, h, z0), (x1, h + 0.25, z1), c["trim"])
            self.col_box(f"wall_{i}", ((x0 + x1) / 2, 0.5, (z0 + z1) / 2), (x1 - x0, 1.0, z1 - z0))
            i += 1
        for side in range(4):
            self._arch_gate(side, sand)

    def _arch_gate(self, side: int, sand):
        """Posts at the ends of a 6 m gap and a round arch over it, in the
        wall on side 0 south (+z), 1 north, 2 east (+x), 3 west."""
        g, c = self.g, self.c
        e = WORLD_HALF
        t0, t1 = (e - 0.75, e) if side in (0, 2) else (-e, -e + 0.75)
        along_x = side < 2
        yc, r_in, r_out = g.units(2.0), g.units(3.0), g.units(3.75)
        for k, (a0, a1) in enumerate(((-3.75, -3.0), (3.0, 3.75))):
            p0 = (a0, 0, t0) if along_x else (t0, 0, a0)
            p1 = (a1, 2.0, t1) if along_x else (t1, 2.0, a1)
            g.box(p0, p1, sand)
            mid = ((p0[0] + p1[0]) / 2, 1.0, (p0[2] + p1[2]) / 2)
            self.col_box(f"gatepost_{side}_{k}", mid, (abs(p1[0] - p0[0]), 2.0, abs(p1[2] - p0[2])))

        def arch(u, v, w):
            a = u if along_x else w
            d2 = a * a + (v - yc) * (v - yc)
            return (v >= yc) & (d2 >= r_in * r_in) & (d2 <= r_out * r_out)

        def colour(ix, iy, iz):
            off = int(round(2 * g.lo[0] / g.voxel)) + 1
            a = 2 * (ix if along_x else iz) + off
            return np.where(np.abs(a) <= 1, np.uint8(c["gold"]), np.uint8(c["trim"])).astype(np.uint8)

        p0 = (-4, 2.0, t0) if along_x else (t0, 2.0, -4)
        p1 = (4, 6.0, t1) if along_x else (t1, 6.0, 4)
        g.region(p0, p1, arch, colour)

    # the fountain -----------------------------------------------------------
    def _fountain(self):
        g, c = self.g, self.c
        sand = bricks(c["sand"], c["mortar"], length=3, height=3, seed=21)
        g.cylinder((0, 0, 0), 4.0, 0.25, c["pool"])  # pool floor
        g.ring((0, 0, 0), 4.0, 4.75, 0.75, sand)  # carved rim
        g.ring((0, 0.5, 0), 4.5, 4.75, 0.25, c["dark_sand"])  # moulding band
        g.ring((0, 0.75, 0), 3.875, 5.0, 0.25, c["trim"])  # coping
        g.cylinder((0, 0.25, 0), 4.0, 0.25, lambda ix, iy, iz: np.where(
            hash3(ix // 2, 0, iz // 2, 21) % 100 < 18, np.uint8(c["foam"]), np.uint8(c["water"])).astype(np.uint8))
        self.col_cyl("fountain_rim", (0, 0, 0), 5.0, 1.0)
        # spouts: gold heads on the rim spilling into the pool
        for k in range(8):
            a = math.pi / 4 * k + math.pi / 8
            x, z = 3.9 * math.sin(a), 3.9 * math.cos(a)
            g.box((x - 0.25, 0.75, z - 0.25), (x + 0.25, 1.25, z + 0.25), c["gold"])
        # tiers: column, bowl, column, small bowl, finial
        bands = lambda ix, iy, iz: np.where(iy % 3 == 0, np.uint8(c["dark_sand"]), np.uint8(c["sand"][0]))  # noqa: E731
        g.cylinder((0, 0.25, 0), 0.75, 2.0, bands)
        g.cylinder((0, 2.25, 0), 1.0, 0.25, c["trim"])
        g.cylinder((0, 2.5, 0), 1.875, 0.5, c["sand"][1])
        g.cylinder((0, 2.75, 0), 1.625, 0.25, c["water"])
        g.cylinder((0, 3.0, 0), 0.5, 1.0, bands)
        g.cylinder((0, 4.0, 0), 1.0, 0.25, c["sand"][1])
        g.cylinder((0, 4.0, 0), 0.75, 0.25, c["foam"])
        g.ellipsoid((0, 4.5, 0), (0.375, 0.5, 0.375), c["gold"])
        self.col_cyl("fountain_column", (0, 0.5, 0), 0.75, 2.0)

    # the fountain's switch (space logic, v0.2 M10.16) -------------------------
    def _fountain_switch(self):
        g, c = self.g, self.c
        # What the switch turns off: water falling from the bowl into the pool
        # on four sides and a jet over the finial, as their own node.
        flow = VoxelGrid((-2.25, 0.5, -2.25), (2.25, 6.0, 2.25), 0.25, g.palette)
        for x, z in ((1.875, 0), (-1.875, 0), (0, 1.875), (0, -1.875)):
            sx, sz = (0.125, 0.5) if x else (0.5, 0.125)
            flow.box((x - sx, 0.5, z - sz), (x + sx, 2.5, z + sz), c["foam"])
        flow.box((-0.25, 5.0, -0.25), (0.25, 5.75, 0.25), c["foam"])
        self.add_prop("FountainFlow", flow)
        # Lights under the water, switched with it.
        for i, x in enumerate((-2.75, 2.75)):
            self.light(f"fountain_light_{i}", (x, 0.4, 0), color="#8fd3ff", energy=1.2, range=4.5, pulse=4.0)
        # A pedestal by the fountain spawn with a red button on top.
        x, z = 2.0, 6.5
        g.box((x - 0.25, 0, z - 0.25), (x + 0.25, 1.0, z + 0.25), c["sand"][0])
        g.box((x - 0.5, 1.0, z - 0.5), (x + 0.5, 1.25, z + 0.5), c["trim"])
        self.col_box("fountain_switch", (x, 0.625, z), (1.0, 1.25, 1.0))
        cap = VoxelGrid((-0.25, 0, -0.25), (0.25, 0.25, 0.25), 0.125, g.palette)
        cap.cylinder((0, 0, 0), 0.25, 0.125, c["metal"])
        cap.cylinder((0, 0.125, 0), 0.1875, 0.125, c["button"])
        self.add_prop("FountainButton", cap, (x, 1.25, z))
        self.interactable("fountain_button", (x, 1.3, z), 2.5, "Switch the fountain", ["FountainButton"])
        self.logic = {
            "things": {"flow": {"nodes": ["FountainFlow"]}},
            "lights": {"fountain_lights": {"nodes": ["fountain_light_0", "fountain_light_1"]}},
            "panes": {"board": {"document": "panes/board.json", "visible": True}},
            "sounds": {"click": {"file": "sounds/click.wav", "volume": 0.7}},
        }
        self.logic_files["logic/rules.json"] = (json.dumps(PLAZA_RULES, indent=2) + "\n").encode()
        self.logic_files["panes/board.json"] = (json.dumps(BOARD_PANE, indent=2) + "\n").encode()
        self.logic_files["sounds/click.wav"] = click_wav()

    # the greeter (NPCs, v0.3 M17.12) -------------------------------------------
    def _greeter(self):
        # Pip stands beside the lobby spawn, waves at newcomers and, when
        # asked, leads them through the plaza to the gallery gate, then walks
        # back. The room walks it over a nav graph made from the colliders.
        self.npc("greeter", GREETER_HOME, yaw=GREETER_YAW, title="Pip", avatar="builtin:bo", prompt="Talk",
                 range=3, notice=5, look_at_players=True)
        self.nav = "auto"
        self.logic["panes"]["greeter_chat"] = {"document": "panes/greeter.json", "style": "dialogue",
                                               "npc": "greeter"}
        self.logic_files["panes/greeter.json"] = (json.dumps(GREETER_PANE, indent=2) + "\n").encode()

    # colonnade ----------------------------------------------------------------
    def _colonnade(self):
        g, c = self.g, self.c
        n = 28
        shaft = lambda ix, iy, iz: np.where(iy % 4 == 0, np.uint8(c["sand"][2]), np.uint8(c["sand"][0]))  # noqa: E731
        for k in range(n):
            if k in (0, n // 2):  # open walkways to the south (lobby) and north
                continue
            a = 2 * math.pi * k / n
            x, z = 20 * math.sin(a), 20 * math.cos(a)
            g.box((x - 0.5, 0, z - 0.5), (x + 0.5, 0.5, z + 0.5), c["trim"])
            g.cylinder((x, 0.5, z), 0.4, 3.75, shaft)
            g.box((x - 0.5, 4.25, z - 0.5), (x + 0.5, 5.0, z + 0.5), c["trim"])
            self.col_cyl(f"pillar_{k}", (x, 0, z), 0.5, 5.0)
            if k % 7 == 3:  # banners hanging on the outer face
                bx, bz = 20.5 * math.sin(a), 20.5 * math.cos(a)
                col = c["cloth"][1] if k < n // 2 else c["cloth"][0]
                g.box((bx - 0.25, 2.0, bz - 0.25), (bx + 0.25, 4.25, bz + 0.25),
                      lambda ix, iy, iz, col=col: np.where(iy % 3 == 0, np.uint8(c["gold"]), np.uint8(col)))
        # ring architrave on top of the columns, and a cornice
        g.ring((0, 5.0, 0), 19.5, 20.5, 0.5, c["sand"][0])
        g.ring((0, 5.0, 0), 19.75, 20.25, 0.25, c["dark_sand"], mode="replace")
        g.ring((0, 5.5, 0), 19.375, 20.625, 0.25, c["trim"])

    def _welcome_sign(self):
        # Board hung from the architrave over the south walkway, facing the
        # lobby spawn: WELCOME in gold letters.
        g, c = self.g, self.c
        g.box((-4.25, 3.25, 20.0), (4.25, 5.0, 20.25), c["board"])
        g.box((-4.25, 3.25, 20.0), (4.25, 3.5, 20.25), c["gold"])
        g.extrude(text_rows("WELCOME"), {"#": c["gold"]}, at=(-3.75, 3.5, 20.25), plane="xy")

    # pavilion ----------------------------------------------------------------
    def _pavilion(self):
        g, c = self.g, self.c
        cx, cz = 0.0, -14.0
        # Two 0.25 m steps up to the floor (the avatar climbs 0.35 m steps).
        g.cylinder((cx, 0, cz), 5.5, 0.25, c["trim"])
        g.cylinder((cx, 0.25, cz), 5.0, 0.25, slabs(c["pave"], size=3, grout=c["grout"], seed=31))
        self.col_cyl("pavilion_step", (cx, 0, cz), 5.5, 0.25)
        self.col_cyl("pavilion_plinth", (cx, 0, cz), 5.0, 0.5)
        for k in range(8):
            a = 2 * math.pi * k / 8 + math.pi / 8
            px, pz = cx + 4.2 * math.cos(a), cz + 4.2 * math.sin(a)
            g.cylinder((px, 0.5, pz), 0.375, 3.75, c["sand"][1])
            g.box((px - 0.5, 4.0, pz - 0.5), (px + 0.5, 4.25, pz + 0.5), c["trim"])
            self.col_cyl(f"pavilion_pillar_{k}", (px, 0.5, pz), 0.375, 3.75)
        g.ring((cx, 4.25, cz), 3.75, 5.25, 0.5, c["dark_sand"])
        roof = c["roof"]
        g.cone((cx, 4.75, cz), 5.75, 5.5, lambda ix, iy, iz: _pick(roof, (ix + iz) // 2 + iy))
        g.box((cx - 0.25, 10.25, cz - 0.25), (cx + 0.25, 11.0, cz + 0.25), c["gold"])
        for k in range(4):  # lanterns under the ring
            a = math.pi / 2 * k
            px, pz = cx + 4.5 * math.cos(a), cz + 4.5 * math.sin(a)
            g.box((px - 0.25, 3.5, pz - 0.25), (px + 0.25, 4.25, pz + 0.25), c["lantern"])

    # terrace ---------------------------------------------------------------
    def _terrace(self):
        # East: 12 steps of 0.25 m (0.5 m deep) from x = 22 up to a 3 m terrace.
        g, c = self.g, self.c
        sand = bricks(c["sand"], c["mortar"], length=4, height=2, seed=41)
        x0, width = 22.0, 6.0
        for i in range(12):
            h = 0.25 * (i + 1)
            xs = x0 + 0.5 * i
            g.box((xs, 0, -width / 2), (xs + 0.5, h, width / 2), sand)
            g.box((xs, h - 0.25, -width / 2), (xs + 0.5, h, width / 2), c["trim"])
            self.col_box(f"step_{i}", (xs + 0.25, h / 2, 0), (0.5, h, width))
        g.box((28, 0, -6), (34, 3.0, 6), sand)
        g.box((28, 2.75, -6), (34, 3.0, 6), slabs(c["pave"], size=4, grout=c["grout"], seed=43))
        self.col_box("terrace", (31, 1.5, 0), (6.0, 3.0, 12.0))
        # railings: posts every 0.5 m and a top rail, on every open edge
        metal = c["metal"]
        rails = (("rail_+6", (28, 5.75), (34, 6)), ("rail_-6", (28, -6), (34, -5.75)),
                 ("rail_east", (33.75, -6), (34, 6)), ("rail_w+", (28, 3), (28.25, 6)),
                 ("rail_w-", (28, -6), (28.25, -3)))
        for name, (ax, az), (bx, bz) in rails:
            g.box((ax, 3.75, az), (bx, 4.0, bz), metal)
            g.box((ax, 3.0, az), (bx, 3.75, bz), lambda ix, iy, iz, m=metal: np.where(
                ((ix + iz) % 2) == 0, np.uint8(m), np.uint8(AIR)).astype(np.uint8))
            self.col_box(name, ((ax + bx) / 2, 3.5, (az + bz) / 2), (bx - ax, 1.0, bz - az))
        # potted trees on the terrace
        for zz in (-4.0, 4.0):
            g.box((31.5, 3.0, zz - 0.5), (32.5, 3.75, zz + 0.5), c["dark_sand"])
            g.box((31.75, 3.5, zz - 0.25), (32.25, 3.75, zz + 0.25), c["soil"])
            g.box((32.0, 3.75, zz), (32.25, 4.5, zz + 0.25), c["bark"])
            self.leaves.ellipsoid((32, 5.25, zz), (1.0, 1.0, 1.0), noise(c["leaf"], seed=33), holes=0.1, seed=33)
            self.col_box(f"terrace_pot_{zz:+.0f}", (32, 3.375, zz), (1.0, 0.75, 1.0))

    def _ramps(self):
        # West: a 30 degree ramp (walkable, max slope is 45) and a 50 degree
        # ramp (must not be climbable). Both 2 m high, 3 m wide, rising to -Z,
        # centred on z = 4, with a landing behind. Lengths are snapped so the
        # 0.125 m cubes match the smooth hull collider.
        rg, c = self.ramp_grid, self.c
        sand = bricks(c["sand"], c["mortar"], length=8, height=4, seed=51)
        for name, length, x in (("ramp_30", 3.375, -24.0), ("ramp_50", 1.625, -28.0)):
            h = 2.0
            z0, z1 = 4.0 - length / 2, 4.0 + length / 2
            rg.slope((x - 1.5, 0, z0), (x + 1.5, h, z1), sand, rise="-z")
            self.col_hull(name, (x, 0, 4.0), wedge_hull(3.0, length, h))
            rg.box((x - 1.5, 0, z0 - 3.0), (x + 1.5, h, z0), sand)
            rg.box((x - 1.5, h - 0.125, z0 - 3.0), (x + 1.5, h, z0), self.c["trim"])
            self.col_box(f"{name}_landing", (x, h / 2, z0 - 1.5), (3.0, h, 3.0))

    # props -------------------------------------------------------------------
    def _benches(self):
        # Eight benches around the fountain, axis-aligned, facing it.
        g, c = self.g, self.c
        wood, metal = c["wood"], c["metal"]
        for k in range(8):
            a = math.pi / 4 * k + math.pi / 8
            x, z = round(9.0 * math.sin(a) * 4) / 4, round(9.0 * math.cos(a) * 4) / 4
            along_x = abs(z) > abs(x)
            sx, sz = (1.0, 0.25) if along_x else (0.25, 1.0)
            g.box((x - sx, 0.25, z - sz), (x + sx, 0.5, z + sz), wood[0])
            # backrest: one cube thick, on the side away from the fountain
            if along_x:
                zb = z + sz if z > 0 else z - sz - 0.25
                g.box((x - sx, 0.5, zb), (x + sx, 1.0, zb + 0.25), wood[1])
            else:
                xb = x + sx if x > 0 else x - sx - 0.25
                g.box((xb, 0.5, z - sz), (xb + 0.25, 1.0, z + sz), wood[1])
            for d in (-0.75, 0.5):
                if along_x:
                    g.box((x + d, 0, z - sz), (x + d + 0.25, 0.25, z + sz), metal)
                else:
                    g.box((x - sx, 0, z + d), (x + sx, 0.25, z + d + 0.25), metal)
            cx = x + (0 if along_x else math.copysign(0.125, x))
            cz = z + (math.copysign(0.125, z) if along_x else 0)
            size = (2 * sx, 1.0, 2 * sz + 0.25) if along_x else (2 * sx + 0.25, 1.0, 2 * sz)
            self.col_box(f"bench_{k}", (cx, 0.5, cz), size)
            # two seats facing the fountain (0.4.0 M25.4: Sit)
            yaw = (0.0 if z > 0 else 180.0) if along_x else (90.0 if x > 0 else -90.0)
            for j, d in enumerate((-0.5, 0.5)):
                at = (x + d, 0.5, z) if along_x else (x, 0.5, z + d)
                self.seat(f"bench_{k}_seat_{j}", at, yaw, height=0.5)

    def _planters(self):
        g, c = self.g, self.c
        for k in range(4):
            a = math.pi / 4 + math.pi / 2 * k
            x, z = round(7.0 * math.sin(a) * 4) / 4, round(7.0 * math.cos(a) * 4) / 4
            g.box((x - 0.75, 0, z - 0.75), (x + 0.75, 0.75, z + 0.75), bricks(c["sand"], c["mortar"], 3, 2, seed=k))
            g.box((x - 0.5, 0.5, z - 0.5), (x + 0.5, 0.75, z + 0.5), c["soil"])
            g.ellipsoid((x, 1.125, z), (0.625, 0.5, 0.625), noise(c["leaf"], seed=81 + k, cell=2), holes=0.15, seed=k)
            for j in range(3):
                fx, fz = x - 0.5 + 0.5 * j, z + (0.25 if j % 2 else -0.5)
                g.box((fx, 1.25, fz), (fx + 0.25, 1.5, fz + 0.25), c["flower"][(k + j) % 5], mode="empty")
            self.col_box(f"planter_{k}", (x, 0.375, z), (1.5, 0.75, 1.5))

    def _flowerbeds(self):
        # Round raised beds between the colonnade and the trees.
        g, c = self.g, self.c
        flowers = c["flower"] + c["leaf"][:2]
        for k, (x, z) in enumerate(((17, 17), (-17, 17), (17, -17), (-17, -17))):
            g.ring((x, 0, z), 1.5, 1.75, 0.5, c["trim"])
            g.cylinder((x, 0, z), 1.5, 0.25, c["soil"])
            g.cylinder((x, 0.25, z), 1.5, 0.25, lambda ix, iy, iz, k=k: _pick(flowers, hash3(ix, iy, iz, 70 + k)))
            g.cylinder((x, 0.5, z), 1.0, 0.25, lambda ix, iy, iz, k=k: np.where(  # a ragged top
                hash3(ix, iy, iz, 90 + k) % 3 == 0, np.uint8(AIR), _pick(flowers, hash3(ix, 5, iz, k))))
            self.col_cyl(f"flowerbed_{k}", (x, 0, z), 1.75, 0.5)

    def _stalls(self):
        g, c = self.g, self.c
        wood, cloth = c["wood"], c["cloth"]
        for i, (x, z, col) in enumerate(((-9.5, 13.5, cloth[0]), (9.5, 13.5, cloth[1]),
                                         (-15, -6, cloth[1]), (15, -6, cloth[0]))):
            g.box((x - 1.25, 0, z - 0.5), (x + 1.25, 1.0, z + 0.5),
                  lambda ix, iy, iz: np.where(ix % 2 == 0, np.uint8(wood[0]), np.uint8(wood[1])))
            for px in (-1.25, 1.0):
                for pz in (-0.75, 0.5):
                    g.box((x + px, 0, z + pz), (x + px + 0.25, 2.5, z + pz + 0.25), wood[1])
            for j in range(3):  # sloping striped awning
                g.box((x - 1.5, 2.5 + j * 0.25, z - 1.0 + j * 0.25), (x + 1.5, 2.75 + j * 0.25, z + 1.0 - j * 0.25),
                      lambda ix, iy, iz, col=col: np.where((ix // 2) % 2 == 0, np.uint8(col), np.uint8(cloth[2])))
            for k in range(5):
                g.box((x - 1.0 + k * 0.5, 1.0, z - 0.25), (x - 0.75 + k * 0.5, 1.25, z + 0.25), c["fruit"][(k + i) % 3])
            g.box((x + 1.5, 0, z + 0.25), (x + 2.0, 0.5, z + 0.75), wood[0])
            g.box((x + 1.5, 0.5, z + 0.25), (x + 2.0, 0.75, z + 0.75), c["fruit"][i % 3])
            self.col_box(f"stall_{i}", (x, 1.25, z), (2.75, 2.5, 1.75))
            self.col_box(f"stall_box_{i}", (x + 1.75, 0.375, z + 0.5), (0.5, 0.75, 0.5))

    def _lamps(self):
        g, c = self.g, self.c
        spots = [(x, z) for x in (-26, -13, 13, 26) for z in (-26, -13, 13, 26)]
        spots += [(-3.5, 25.5), (3.5, 25.5), (-3, -22), (3, -22)]
        for i, (x, z) in enumerate(spots):
            # Centred on a cube (not between cubes), so the 1-cube pole is exact.
            x, z = x + 0.125, z + 0.125
            g.box((x - 0.375, 0, z - 0.375), (x + 0.375, 0.5, z + 0.375), c["metal"])
            g.box((x - 0.125, 0.5, z - 0.125), (x + 0.125, 3.5, z + 0.125), c["metal"])
            g.box((x - 0.375, 3.5, z - 0.375), (x + 0.375, 4.25, z + 0.375), c["lamp"])
            g.box((x - 0.5, 4.25, z - 0.5), (x + 0.5, 4.5, z + 0.5), c["metal"])
            self.col_cyl(f"lamp_{i}", (x, 0, z), 0.4, 4.5)

    def _notice_board(self):
        # By the lobby: a framed board on two posts with notes pinned to it.
        g, c = self.g, self.c
        x0, x1, z = -8.25, -5.75, 22.5
        for px in (x0, x1 - 0.25):
            g.box((px, 0, z), (px + 0.25, 2.75, z + 0.25), c["wood"][1])
        g.box((x0, 1.0, z), (x1, 2.5, z + 0.25), c["wood"][0])
        g.box((x0 + 0.25, 1.25, z + 0.25), (x1 - 0.25, 2.25, z + 0.5), c["board"])
        g.box((x0 - 0.25, 2.5, z - 0.25), (x1 + 0.25, 2.75, z + 0.5), c["roof"][0])
        self.col_box("notice_board", ((x0 + x1) / 2, 1.375, z + 0.25), (x1 - x0, 2.75, 0.5))
        # The pane covers the board's face (M11-A): the fountain's state and
        # a button that switches it from here.
        self.pane("board", ((x0 + x1) / 2, 1.75, z + 0.5 + PANE_LIFT), (2.0, 1.0))

    # trees -------------------------------------------------------------------
    def _trees(self):
        g, c, lv = self.g, self.c, self.leaves
        spots = []
        for k in range(18):  # inner ring on the paving
            a = 2 * math.pi * (k + 0.5) / 18
            s = 1.0 + 0.3 * (hash3(k, 0, 0, 23) % 1000) / 1000
            spots.append((28.5 * math.sin(a), 28.5 * math.cos(a), s, k % 3))
        for k in range(30):  # outer ring on the grass
            a = 2 * math.pi * k / 30
            rr = 38 + 3 * (hash3(k, 1, 0, 29) % 1000) / 1000
            x, z = rr * math.sin(a), rr * math.cos(a)
            if abs(x) < 6:  # keep the north/south gates clear
                x += 8 if x >= 0 else -8
            spots.append((x, z, 1.2 + 0.4 * (hash3(k, 2, 0, 31) % 1000) / 1000, (k + 1) % 3))
        n = 0
        for i, (x, z, s, kind) in enumerate(spots):
            if x > 21 and abs(z) < 7:  # the terrace has its own potted trees
                continue
            x, z = round(x * 4) / 4, round(z * 4) / 4
            half = 0.3 if s < 1.3 else 0.45  # 2x2 cubes, or a round 4x4 trunk
            g.cylinder((x, 0, z), half, 2.5 * s, c["bark"])
            if kind == 1:  # conifer: stacked discs narrowing upwards
                for j in range(12):
                    y = 1.5 * s + j * 0.5
                    rad = (2.2 - j * 0.2) * s * 0.8
                    if rad < 0.3:
                        break
                    lv.cylinder((x, y, z), rad, 0.5, noise(c["pine"], seed=41 + i), mode="empty")
            else:  # round tree or blossom: three overlapping blobs
                cols = c["blossom"] if kind == 2 else c["leaf"]
                blobs = ((0, 3.2, 0, 1.7, 51), (0.8, 2.6, 0.4, 1.1, 61), (-0.7, 2.8, -0.5, 1.0, 71))
                for dx, dy, dz, rr, seed in blobs:
                    lv.ellipsoid((x + dx * s, dy * s, z + dz * s), (rr * s, rr * s * 0.9, rr * s),
                                 noise(cols, seed=seed + i), holes=0.12, seed=i + seed, mode="empty")
            self.col_cyl(f"tree_{n}", (x, 0, z), half + 0.05, 2.5 * s)
            n += 1

    def _bushes(self):
        # Clumps of hedge between the colonnade and the tree ring.
        lv, c = self.leaves, self.c
        for k in range(24):
            a = 2 * math.pi * (k + 0.25) / 24
            x, z = 23.5 * math.sin(a), 23.5 * math.cos(a)
            if abs(x) < 6 or (x > 0 and abs(z) < 8) or (x < 0 and -3 < z < 9):
                continue  # walkways, stairs and ramps
            lv.ellipsoid((x, 0.5, z), (1.0, 1.0, 1.0), noise(c["leaf"], seed=91 + k), holes=0.1, seed=300 + k)
            self.col_cyl(f"bush_{k}", (x, 0, z), 0.9, 1.0)

    # gate and crate ---------------------------------------------------------
    def _gallery_gate(self):
        # North, past the pavilion: a stone gate around an OMI_link portal to
        # the gallery sample (M3.7). The portal's front (+Z) faces the plaza.
        g, c = self.g, self.c
        z = -27.0
        sand = bricks(c["sand"], c["mortar"], length=2, height=2, seed=61)
        for x in (-1.25, 1.25):
            g.box((x - 0.25, 0, z - 0.25), (x + 0.25, 3.0, z + 0.25), sand)
            g.box((x - 0.5, 0, z - 0.5), (x + 0.5, 0.5, z + 0.5), c["trim"])
            self.col_box(f"gate_pillar_{x:+.0f}", (x, 1.5, z), (0.5, 3.0, 0.5))
        g.box((-2.0, 3.0, z - 0.5), (2.0, 3.5, z + 0.5), c["trim"])
        g.box((-1.5, 3.5, z - 0.25), (1.5, 3.75, z + 0.25), c["sand"][1])
        g.box((-0.25, 3.5, z - 0.5), (0.25, 4.0, z + 0.5), c["gold"])
        # Styled (v0.3 M16): a purple swirl that fills the stone opening.
        self.link("gallery_gate", "../gallery#entrance", (0, 0, z), title="Gallery", size=(2.0, 3.0, 0.6),
                  style={"surface": "swirl", "particles": "sparkles", "color": "#b48cff", "arrive": "sparkle",
                         "sound": "chimes", "enter_sound": "whoosh", "transition": "warp"})

    def _farm_gate(self):
        # South: the arched gate in the perimeter wall (6 m clear, 4.2 m high
        # at |x| = 2) holds a leafy portal to the farm sample (M18.13). Its
        # front (+Z after yaw 180) faces the plaza; the farm's own gate
        # matches it (same colour, particles and sound).
        self.link("farm_arch", "../farm#gate", (0, 0, WORLD_HALF - 0.4), yaw=180.0, title="Farm",
                  size=(4.0, 3.5, 0.6),
                  style={"surface": "shimmer", "particles": "leaves", "color": "#8fd16a", "arrive": "ring",
                         "sound": "wind", "enter_sound": "whoosh", "transition": "fade"})

    def _yard_gate(self):
        # West: the same leafy portal in the west arch, to the Build Yard
        # (0.4.0 M21-B); the yard's east gate matches it.
        self.link("yard_arch", "../yard#arch", (-WORLD_HALF + 0.4, 0, 0), yaw=90.0, title="Build Yard",
                  size=(4.0, 3.5, 0.6),
                  style={"surface": "shimmer", "particles": "leaves", "color": "#8fd16a", "arrive": "ring",
                         "sound": "wind", "enter_sound": "whoosh", "transition": "fade"})

    def _city_ring(self):
        # East: a cyan ring on the terrace (0.4.0 M24-E) to Neon City; the
        # city's own ring by its Spire matches it.
        self.link("city_portal", "../city#arrival", (CITY_RING_X, 3.0, 0), yaw=-90.0, title="Neon City",
                  size=(2.6, 3.0, 0.6),
                  style={"frame": "ring", "surface": "stars", "particles": "sparkles", "color": "#19f0ff",
                         "arrive": "ring", "sound": "hum", "enter_sound": "whoosh", "transition": "warp",
                         "label": "Neon City"})

    def _picnic_door(self):
        # By the lobby: a small leafy door to Picnic Park (0.4.0 M25.5), the
        # park the space editor made; it faces the walk from the lobby.
        self.link("picnic_door", "../picnic#start", (PICNIC_DOOR[0], 0, PICNIC_DOOR[1]), yaw=-90.0,
                  title="Picnic Park", size=(2.0, 2.6, 0.4),
                  style={"frame": "door", "surface": "shimmer", "particles": "leaves", "color": "#f2c84b",
                         "arrive": "ring", "sound": "wind", "enter_sound": "whoosh", "transition": "fade",
                         "label": "Picnic Park"})

    def _crate(self):
        # A metre-high crate by the lobby: planks in a darker frame.
        c = self.c["wood"]
        x, z = CRATE
        g = VoxelGrid((x - 0.5, 0, z - 0.5), (x + 0.5, 1.0, z + 0.5), 0.125, self.g.palette)
        g.box((x - 0.5, 0, z - 0.5), (x + 0.5, 1.0, z + 0.5), c[1])
        for axis in range(3):  # each face's planks, set in one cube from its edges
            lo, hi = [x - 0.375, 0.125, z - 0.375], [x + 0.375, 0.875, z + 0.375]
            lo[axis], hi[axis] = (x - 0.5, 0, z - 0.5)[axis], (x + 0.5, 1.0, z + 0.5)[axis]
            g.box(tuple(lo), tuple(hi), c[0])
        self.add_prop("crate", g, collide="auto")


# The fountain switch's rules (docs/logic.md): everyone sees the same
# fountain, and the room says who switched it. The button by the fountain
# and the one on the notice board's pane do the same.
SWITCH = [
    {"set": "flow", "to": "not flow"},
    {"add": "presses"},
    {"sound": "click"},
    {"if": "flow",
     "then": [{"show": "flow"}, {"light": "fountain_lights", "on": True}, {"set": "fountain", "to": "'on'"},
              {"chat": "{{player.name}} turned the fountain on"}],
     "else": [{"hide": "flow"}, {"light": "fountain_lights", "on": False}, {"set": "fountain", "to": "'off'"},
              {"chat": "{{player.name}} turned the fountain off"}]},
]
FOUNTAIN_RULES = {
    "format": "webspace-rules/1",
    "vars": {"flow": True, "presses": 0, "fountain": "on"},
    "rules": [
        {"when": "interact", "target": "fountain_button", "do": SWITCH},
        {"when": "pane.button", "pane": "board", "button": "switch", "do": SWITCH},
    ],
}

# The greeter (docs/npcs.md): where Pip stands, facing the lobby spawn, and
# where it leads visitors (in front of the gallery gate).
GREETER_HOME = (3.0, 0.0, 22.0)
GREETER_YAW = 125.0
GALLERY_GATE = [0, 0, -22.5]
# `guide` is home, leading (a visitor follows), waving (arrived) or
# returning; `guided` is who it leads.
GREETER = [
    {"when": "npc.near", "npc": "greeter", "if": "guide == 'home' and not player.greeted", "do": [
        {"set_player": "greeted", "to": "true"},
        {"npc_face": "greeter", "who": "event.who"},
        {"npc_gesture": "greeter", "name": "wave"},
        {"npc_say": "greeter", "text": "Hi {{player.name}}, welcome to the plaza! Talk to me if you'd like a guide."}]},
    {"when": "interact", "target": "greeter", "do": [
        {"if": "guide == 'home'",
         "then": [{"npc_face": "greeter", "who": "event.who"}, {"show_pane": "greeter_chat", "to": "event.who"}],
         "else": [{"toast": "Pip is showing someone around. Back soon!", "to": "event.who"}]}]},
    {"when": "pane.button", "pane": "greeter_chat", "button": "lead", "do": [
        {"hide_pane": "greeter_chat", "to": "event.who"},
        {"if": "guide == 'home'",
         "then": [{"set": "guide", "to": "'leading'"}, {"set": "guided", "to": "event.who"},
                  {"npc_say": "greeter", "text": "Follow me, {{player.name}}!"},
                  {"npc_lead": "greeter", "to": GALLERY_GATE, "who": "event.who"},
                  {"start_timer": "guide", "seconds": 120}],
         "else": [{"toast": "Pip is showing someone around. Back soon!", "to": "event.who"}]}]},
    {"when": "pane.button", "pane": "greeter_chat", "button": "later", "do": [
        {"hide_pane": "greeter_chat", "to": "event.who"},
        {"npc_gesture": "greeter", "name": "wave"},
        {"npc_say": "greeter", "text": "Enjoy the plaza! Try the button by the fountain."}]},
    {"when": "npc.arrived", "npc": "greeter", "do": [
        {"if": "guide == 'leading'",
         "then": [{"set": "guide", "to": "'waving'"},
                  {"npc_face": "greeter", "who": "event.who"},
                  {"npc_gesture": "greeter", "name": "wave"},
                  {"npc_say": "greeter", "text": "Here's the gallery gate. Step through and enjoy!"},
                  {"start_timer": "guide", "seconds": 4}],
         "else": [{"set": "guide", "to": "'home'"}, {"npc_face": "greeter", "yaw": GREETER_YAW}]}]},
    # Back home after waving, or when the visitor wandered off or left.
    {"when": "timer.done", "timer": "guide", "do": [
        {"if": "guide == 'leading'", "then": [
            {"npc_say": "greeter", "text": "I'll head back now. The gallery is just past the pavilion!"}]},
        {"set": "guide", "to": "'returning'"},
        {"npc_go": "greeter", "to": list(GREETER_HOME)}]},
    {"when": "player.leave", "if": "guide == 'leading' and event.who == guided", "do": [
        {"stop_timer": "guide"},
        {"set": "guide", "to": "'returning'"},
        {"npc_go": "greeter", "to": list(GREETER_HOME)}]},
]
PLAZA_RULES = {
    **FOUNTAIN_RULES,
    "private": {"guide": "home", "guided": 0},
    "private_player_vars": {"greeted": False},
    "timers": ["guide"],
    "rules": FOUNTAIN_RULES["rules"] + GREETER,
}

# The greeter's dialogue (a personal sheet with no node): what Pip says,
# and the visitor's replies.
GREETER_PANE = {
    "format": "webspace-pane/1",
    "blocks": [
        {"text": "Hello! I'm Pip, and I look after the plaza. The gallery is through the gate past the pavilion. "
                 "Shall I walk you there?"},
        {"row": [
            {"button": "Show me the way", "name": "lead"},
            {"button": "Not now", "name": "later"},
        ], "gap": "sm"},
    ],
}

# The notice board's pane (docs/panes.md): 2 x 1 m, so 320 x 160 dp.
BOARD_PANE = {
    "format": "webspace-pane/1",
    "size": [2.0, 1.0],
    "title": "Notice board",
    "gap": "md",
    "blocks": [
        {"row": [{"icon": "droplets", "size": 28}, {"heading": "The fountain is {{vars.fountain}}"}],
         "valign": "center", "gap": "sm"},
        {"divider": ""},
        {"row": [
            {"badge": "Switched {{vars.presses}} times", "style": "plain"},
            {"button": "Switch it", "name": "switch", "align": "end"},
        ], "valign": "center"},
    ],
}


def click_wav(rate: int = 22050, seconds: float = 0.12) -> bytes:
    """A short soft click (16-bit mono WAV): a falling tone that dies away."""
    n = int(rate * seconds)
    frames = bytearray()
    phase = 0.0
    for i in range(n):
        t = i / n
        phase += 2 * math.pi * (880.0 - 440.0 * t) / rate
        frames += struct.pack("<h", int(round(9000 * (1 - t) ** 3 * math.sin(phase))))
    head = struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36 + len(frames), b"WAVE", b"fmt ", 16, 1, 1, rate, rate * 2, 2,
                       16, b"data", len(frames))
    return head + bytes(frames)


def main() -> int:
    return run(Plaza(), HERE, {
        "title": "Plaza",
        "description": "Sample space: a voxel town square with a fountain, stairs, ramps and a pavilion",
        "spawn": "lobby",
        "environment": {
            "gravity": -9.81,
            "sky_colors": {"top": "#7fb2e8", "horizon": "#fbe6cc", "ground": "#93a383"},
            "sun": {"yaw": -35, "elevation": 50, "color": "#fff0d8", "energy": 1.1},
            "ambient": {"color": "#d6e2ff", "energy": 0.6},
            "edges": "crisp",
            # v0.2 apps draw this sky; v0.1 apps keep the colours above.
            "skybox": {"preset": "pastel", "horizon": "hills", "clouds": {"cover": 0.4},
                       # a day every 30 minutes, the same hour for everyone in the room
                       "time": {"hour": 10, "cycle_minutes": 30}},
        },
    }, TRI_MAX, __doc__)


if __name__ == "__main__":
    sys.exit(main())
