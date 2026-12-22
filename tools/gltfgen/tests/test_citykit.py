"""The Neon City kit (tools/gltfgen/citykit.py): one
palette for every ring, the coarse copies, signs that read the right way
round, props in city colours, the cheap shapes the per-view budget relies
on, and the canals (samples/city/districts.py) lining up with the base
scene's trench and colliders.
Run: python tools/build.py test py"""

from __future__ import annotations

import math
import random
import sys
import unittest
from pathlib import Path

import numpy as np

import citykit as ck
from vox_import import read_vox
from voxel import AIR, VoxelGrid
from voxfont import text_rows
from voxmesh import mesh_grid, triangles

SAMPLES = Path(__file__).resolve().parents[3] / "samples" / "city"


class PaletteTest(unittest.TestCase):
    def test_the_far_palette_keeps_every_index(self) -> None:
        near, far = ck.palette(), ck.palette(spill=False)
        self.assertEqual(len(near), len(far))
        for i in range(1, len(near)):
            self.assertEqual(near.hex[i], far.hex[i])
            self.assertEqual(near.material[i], far.material[i])
        spilling = [n for n, i in near.names.items() if (near.neon.get(i) or {}).get("spill")]
        self.assertTrue(spilling, "near neon lights what is round it")
        self.assertFalse([n for n, i in far.names.items() if (far.neon.get(i) or {}).get("spill")])

    def test_neon_names(self) -> None:
        self.assertEqual(ck.neon("pink"), "n_pink")
        self.assertEqual(ck.neon("cyan", "flat"), "n_cyan_flat")
        self.assertIn(ck.neon("amber", "blink"), ck.palette().names)
        with self.assertRaises(ValueError):
            ck.neon("mauve")
        with self.assertRaises(ValueError):
            ck.neon("pink", "wobble")


class CoarseTest(unittest.TestCase):
    def test_glow_wins_and_thin_things_drop_out(self) -> None:
        pal = ck.palette()
        g = VoxelGrid((0, 0, 0), (2, 2, 2), 0.5, pal)
        # The left 1 m cube: 5 of 8 wall, 3 lit window: the window wins (3 x 3 > 5).
        g.box((0, 0, 0), (1, 1, 1), "wall")
        g.box((0, 0, 0), (0.5, 0.5, 1), "win_warm")
        g.box((0.5, 0, 0), (1, 0.5, 0.5), "win_warm")
        # The right one: a half-metre slab, a quarter full.
        g.box((1, 0, 0), (2, 0.5, 0.5), "wall")
        out = ck.coarse([g], 1.0, (0, 0, 0), (2, 2, 2), pal)
        self.assertEqual(out.v[0, 0, 0], pal["win_warm"])
        self.assertEqual(out.v[1, 0, 0], AIR, "under half full: gone in the 1 m copy")

    def test_the_first_grid_keeps_a_cube(self) -> None:
        pal = ck.palette()
        a = VoxelGrid((0, 0, 0), (1, 1, 1), 0.5, pal)
        b = VoxelGrid((0, 0, 0), (1, 1, 1), 0.25, pal)
        a.box((0, 0, 0), (1, 1, 1), "wall")
        b.box((0, 0, 0), (1, 1, 1), "roof")
        out = ck.coarse([a, b], 1.0, (0, 0, 0), (1, 1, 1), pal)
        self.assertEqual(out.v[0, 0, 0], pal["wall"])

    def test_cubes_must_line_up(self) -> None:
        pal = ck.palette()
        g = VoxelGrid((0.25, 0, 0), (2.25, 1, 1), 0.5, pal)
        g.box((0.25, 0, 0), (2.25, 1, 1), "wall")
        with self.assertRaises(ValueError):
            ck.coarse([g], 1.0, (0, 0, 0), (2, 1, 1), pal)
        with self.assertRaises(ValueError):
            ck.coarse([VoxelGrid((0, 0, 0), (1, 1, 1), 0.3, pal)], 1.0, (0, 0, 0), (1, 1, 1), pal)


class ShapesTest(unittest.TestCase):
    def test_snap_shrinks_to_whole_metres(self) -> None:
        self.assertEqual(ck.snap((0.25, -3.5, 9.75, 4.0)), (1.0, -3.0, 9.0, 4.0))
        self.assertEqual(ck.snap((2.0, 2.0, 6.0, 6.0)), (2.0, 2.0, 6.0, 6.0))

    def test_windows_are_bands_lit_in_whole_flats(self) -> None:
        pal = ck.palette()
        g = VoxelGrid((0, 0, 0), (12, 7, 1), 0.5, pal)
        g.box((0, 0, 0), (12, 7, 1), ck.window_pattern(g, seed=3, lit=0.5, cool=0.4, axis=2))
        lit = {pal["win_warm"], pal["win_cool"], pal["win_white"]}
        for iy in range(g.shape[1]):
            y = iy * 0.5
            in_band = 1.0 <= y % ck.FLOOR < 3.0
            row = g.v[:, iy, 0]
            if not in_band:
                self.assertTrue((row == pal["wall"]).all(), f"wall between bands at {y} m")
                continue
            for flat in range(4):  # each 3 m flat is one colour
                self.assertEqual(len(set(row[flat * 6:(flat + 1) * 6].tolist())), 1)
            self.assertTrue(set(row.tolist()) <= lit | {pal["glass"]})

    def test_office_floors_are_bands_of_panes(self) -> None:
        pal = ck.palette()
        g = VoxelGrid((0, 0, 0), (24, 8, 1), 0.5, pal)
        g.box((0, 0, 0), (24, 8, 1), ck.office_pattern(g, seed=4, lit=0.6, axis=2))
        lit = {pal["office_lit"], pal["office_warm"]}
        for iy in range(g.shape[1]):
            y = iy * 0.5
            row = g.v[:, iy, 0]
            if not 1.25 <= y % ck.OFFICE_FLOOR < 3.25:
                self.assertTrue((row == pal["office"]).all(), f"spandrel at {y} m")
                continue
            self.assertTrue(set(row.tolist()) <= lit | {pal["glass"]})
            for ix in range(0, g.shape[0], 6):  # a mullion every 3 m
                self.assertEqual(row[ix], pal["glass"])
            for run in range(2):  # a 12 m run is one colour between its mullions
                panes = {int(c) for i, c in enumerate(row[run * 24:(run + 1) * 24]) if i % 6}
                self.assertEqual(len(panes), 1, f"run {run} at {y} m")

    def test_roads_have_lines_and_crossings(self) -> None:
        b = ck.Block(0, 0, top=20.0)
        # Half an avenue on each side, a road and an alley down the middle.
        bands = [(0.0, 6.0), (40.0, 48.0), (60.0, 65.0), (90.0, 96.0)]
        ck.streets(b, bands, [(0.0, 6.0), (40.0, 48.0), (90.0, 96.0)])
        white = b.palette["white"]
        top = b.street.v[:, b.street.index((0, -0.25, 0))[1], :] == white  # the asphalt's top cubes
        self.assertEqual(b.street.count("white"), int(top.sum()), "paint lies in the road, not on it")

        def painted(x: float, z: float) -> bool:
            return bool(top[int(x * 4), int(z * 4)])

        self.assertTrue(painted(44.1, 25.0) and painted(43.9, 25.0), "a dash on the middle of the road")
        self.assertFalse(painted(44.1, 28.0), "a gap")
        self.assertTrue(painted(0.1, 25.0), "half an avenue: the line is on the cell's edge")
        self.assertFalse(painted(62.5, 25.0), "alleys have none")
        self.assertFalse(top[41 * 4:47 * 4, 41 * 4:47 * 4].any(), "the junction is clear")
        for z in (38.0, 49.5):  # a crossing on each side of it, kerb to kerb
            stripes = top[40 * 4:48 * 4, int(z * 4)]
            self.assertEqual(int(np.count_nonzero(np.diff(stripes.astype(int)) == 1)), 7)
            self.assertTrue((stripes == stripes[::-1]).all(), "the same on both sides of the middle")

    def test_a_canal_has_no_road_paint(self) -> None:
        b = ck.Block(0, 0, top=20.0)
        canal = (37.0, 59.0)
        ck.streets(b, [(0.0, 6.0)], [canal], unmarked=[canal])
        top = b.street.v[:, b.street.index((0, -0.25, 0))[1], :] == b.palette["white"]
        self.assertFalse(top[6 * 4:].any(), "no line along the water")
        self.assertTrue(top[0, 42 * 4:45 * 4].all(), "the bridge keeps the avenue's line")

    def test_thin_things_show_in_the_tower_grid(self) -> None:
        b = ck.Block(0, 0, top=30.0, size=32.0)
        ck.walkway(b, (4.0, 4.0), (24.0, 8.0), 16.0)
        rail = b.palette["rail"]
        j = b.towers.index((0, 16.0, 0))[1]
        for z in (4.25, 7.75):  # a quarter metre thick, on a half metre grid
            k = int(z / ck.TOWER_VOXEL)
            self.assertTrue((b.towers.v[8:48, j, k] == rail).all(), f"the rail at z {z}")
        with self.assertRaises(ValueError):  # thinner than any cube of the city
            b.box((4, 20, 4), (8, 20.01, 8), "tile")

    def test_a_flight_of_stairs_in_half_metre_steps(self) -> None:
        b = ck.Block(0, 0, top=20.0, size=32.0)
        end = ck.stairs(b, 2.0, 30.0, 2.0, 0.0, 14.0, "n", step=0.5)
        self.assertEqual(end, (2.0, 2.0))  # 28 steps of 1 m
        self.assertEqual(len(b.hulls), 1)
        self.assertNotEqual(b.street.v[b.street.index((2.25, 0.25, 29.75))], AIR)
        self.assertEqual(b.street.v[b.street.index((2.25, 0.75, 29.75))], AIR)

    def test_containers_cranes_and_boats(self) -> None:
        b = ck.Block(0, 0, top=40.0, size=48.0)
        ck.containers(b, 2, 2, 40, 20, random.Random(3), levels=3)
        stacks = [c for c in b.colliders if c[0].startswith("container")]
        self.assertTrue(stacks)
        for _name, (_x, cy, _z), (sx, sy, sz) in stacks:
            self.assertEqual((sx, sz), (6.0, 2.5))
            self.assertLessEqual(sy, ck.PAVEMENT + 3 * 2.5)
        ck.crane(b, 24, 24, 10.0, facing="s")
        self.assertEqual(sum(c[0].startswith("crane_leg") for c in b.colliders), 4)
        boat = ck.boat(ck.palette(spill=False))
        hi = boat.lo[1] + boat.shape[1] * boat.voxel
        self.assertLessEqual(hi - boat.lo[1], 1.25)  # passes under the canal bridges
        self.assertLess(triangles(mesh_grid(boat, 64.0, hide_bottom=False)), 400)

    def test_a_cable_and_an_ac_unit_cost_little(self) -> None:
        b = ck.Block(0, 0, top=20.0, size=16.0)
        b.box((0, 0, 0), (16, 10, 1), "wall2")
        bare = triangles(mesh_grid(b.street, 16.0))
        ck.ac_unit(b, 6, 5, 1, "s")
        # Only its bracket touches the wall: well under a hundred triangles.
        self.assertLess(triangles(mesh_grid(b.street, 16.0)) - bare, 100)

    def test_blade_signs_read_from_both_sides(self) -> None:
        for facing in ("e", "s"):
            b = ck.Block(0, 0, top=20.0, size=16.0)
            ck.blade_sign(b, "L", ck.neon("pink", "flat"), 8, 8, 4.5, facing)
            g, pink = b.street, b.palette[ck.neon("pink", "flat")]
            letter = np.argwhere(g.v == pink)
            if facing == "e":  # the board sticks out along x: faces look +z and -z
                front, back = (letter[letter[:, 2] == letter[:, 2].max()], letter[letter[:, 2] == letter[:, 2].min()])
                # Seen from +z, +x is to the right; from -z it is to the left.
                self.assertEqual(_reads(front, 0, 1, right=+1), text_rows("L"))
                self.assertEqual(_reads(back, 0, 1, right=-1), text_rows("L"))
            else:  # along z: faces look +x and -x
                front, back = (letter[letter[:, 0] == letter[:, 0].max()], letter[letter[:, 0] == letter[:, 0].min()])
                # Seen from +x, -z is to the right; from -x, +z is.
                self.assertEqual(_reads(front, 2, 1, right=-1), text_rows("L"))
                self.assertEqual(_reads(back, 2, 1, right=+1), text_rows("L"))


def _reads(cells: np.ndarray, across: int, up: int, right: int) -> list[str]:
    """The letter cells as rows of '#' and '.', as a viewer sees them."""
    xs = cells[:, across] * right
    ys = cells[:, up]
    x0, y1 = xs.min(), ys.max()
    w, h = xs.max() - x0 + 1, y1 - ys.min() + 1
    rows = [["."] * w for _ in range(h)]
    for x, y in zip(xs, ys):
        rows[y1 - y][x - x0] = "#"
    return ["".join(r) for r in rows]


class PropsTest(unittest.TestCase):
    def test_props_use_city_colours(self) -> None:
        pal = ck.palette()
        for path in sorted((SAMPLES / "props").glob("*.vox")):
            model = read_vox(path.read_bytes())[0]
            sx, sy, sz = model.to_space().shape
            g = VoxelGrid((0, 0, 0), (sx * 0.25, sy * 0.25, sz * 0.25), 0.25, pal)
            self.assertGreater(ck.stamp(g, model, (0, 0, 0)), 0, path.name)

    def test_a_colour_outside_the_city_is_refused(self) -> None:
        model = read_vox((SAMPLES / "props" / "noodle_cart.vox").read_bytes())[0]
        model.palette[0] = (1, 2, 3, 255)
        used = set(np.unique(model.to_space()).tolist())
        if 1 not in used:
            self.skipTest("the cart does not use the first file colour")
        g = VoxelGrid((0, 0, 0), (8, 8, 8), 0.25, ck.palette())
        with self.assertRaisesRegex(ValueError, "#010203"):
            ck.stamp(g, model, (0, 0, 0))

    def test_the_prop_files_are_current(self) -> None:
        sys.path.insert(0, str(SAMPLES))
        try:
            import props
        finally:
            sys.path.remove(str(SAMPLES))
        self.assertEqual(props.main(["--check"]), 0)


class CanalTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        sys.path.insert(0, str(SAMPLES))
        try:
            import districts
            import generate
        finally:
            sys.path.remove(str(SAMPLES))
        cls.d, cls.gen = districts, generate

    def test_bridges_and_water_line_up(self) -> None:
        d = self.d
        bridges = d.canal_bridges()
        for x in (-192.0, -96.0, 0.0, 96.0, 192.0):  # every avenue between columns crosses, 12 m wide
            self.assertIn((x - 6.0, x + 6.0), bridges)
        self.assertEqual((bridges[0][0], bridges[-1][1]), (-d.HALF, d.HALF), "and the edge avenues")
        for row in d.CANAL_ROWS:
            za, zc = d.canal_z(row)
            self.assertEqual((za % 4, zc % 4), (0, 0), "on the base ground's 4 m lines")
        b = d.draw("B5")
        za, zc = d.canal_z(5)
        g = b.street
        mid = (za + zc) / 2
        # (VoxelGrid.index takes a cube's low corner)
        water = g.v[g.index((-180.0, d.WATER_TOP - 0.25, mid))]
        self.assertEqual(water, b.palette["canal"])
        self.assertEqual(g.v[g.index((-180.0, -0.25, mid))], AIR, "open over the water")
        deck = g.v[g.index((-144.0, -0.25, mid))]  # the middle street's bridge
        self.assertNotEqual(deck, AIR)
        self.assertNotEqual(g.v[g.index((-144.0, d.DECK, mid))], AIR, "a girder under the deck")
        self.assertEqual(g.v[g.index((-144.0, d.DECK - 0.25, mid))], AIR, "headroom over the water")
        boat_top = d.WATER_TOP - 0.125 + 1.25
        self.assertLessEqual(boat_top, d.DECK, "the water taxis pass under the bridges")

    def test_the_base_scene_keeps_people_out_of_the_water(self) -> None:
        city = self.gen.NeonCity()
        city._ground()
        city._canals()
        names = [c["name"] for c in city.colliders]
        gaps = len(self.d._gaps(self.d.canal_bridges(), -self.d.HALF, self.d.HALF))
        for row in self.d.CANAL_ROWS:
            self.assertEqual(sum(n.startswith(f"quay_{row}_") for n in names), 2 * gaps)
            self.assertEqual(sum(n.startswith(f"bridge_{row}_") for n in names), len(self.d.canal_bridges()))


class CityLifeTest(unittest.TestCase):
    """The city's shared numbers (samples/city/layout.py) agree
    with each other, the logic that drives them and the bots script."""

    @classmethod
    def setUpClass(cls) -> None:
        sys.path.insert(0, str(SAMPLES))
        try:
            import city_rules
            import city_tests
            import layout
        finally:
            sys.path.remove(str(SAMPLES))
        cls.L, cls.R, cls.T = layout, city_rules, city_tests

    def test_the_nav_graph_is_one_piece_of_short_links(self) -> None:
        nav = self.L.nav_graph()
        pts, links = nav["points"], nav["links"]
        self.assertGreater(len(pts), 500)
        seen, todo = {0}, [0]
        near: dict[int, list[int]] = {}
        for a, b in links:
            near.setdefault(a, []).append(b)
            near.setdefault(b, []).append(a)
            self.assertLess(math.dist(pts[a], pts[b]), self.L.NAV_STEP * 1.6, (pts[a], pts[b]))
        while todo:
            for n in near.get(todo.pop(), []):
                if n not in seen:
                    seen.add(n)
                    todo.append(n)
        self.assertEqual(len(seen), len(pts), "every point reachable from every other")

    def test_the_train_runs_its_loop_at_its_speed(self) -> None:
        phases = self.R.train_phases()
        self.assertEqual(len(phases), 12)
        moving = 0.0
        for actions, seconds in phases:
            for a in actions:
                if "move" in a:
                    self.assertLessEqual(a["seconds"], 60, "the room's longest move")
                    moving += a["seconds"]
            self.assertGreater(seconds, 0)
        self.assertAlmostEqual(moving, 8 * self.L.TRACK / self.L.TRAIN_SPEED)
        self.assertAlmostEqual(sum(s for _a, s in phases), moving + 4 * self.L.DWELL)

    def test_stations_face_their_track(self) -> None:
        for key, *_rest in self.L.STATIONS:
            st = self.L.station(key)
            lo, hi = st["zone"]
            for name in ("spawn", "pane"):
                p = st[name]
                self.assertTrue(all(lo[i] <= p[i] <= hi[i] for i in (0, 2)), f"{key} {name} on its platform")
            # a pane faces +Z after its yaw: towards the track's centre line
            yaw = math.radians(st["pane_yaw"])
            face = (math.sin(yaw), math.cos(yaw))
            to = (st["centre"][0] - st["pane"][0], st["centre"][2] - st["pane"][2])
            self.assertGreater(face[0] * to[0] + face[1] * to[1], 0, f"{key} pane faces the track")

    def test_shards_are_spread_out_over_every_district(self) -> None:
        shards = self.L.SHARDS
        self.assertEqual(len(shards), 24)
        self.assertGreaterEqual(len({label for _p, label in shards}), len(self.L.DISTRICTS), "labels name the area")
        for i, (p, _l) in enumerate(shards):
            for q, _m in shards[i + 1:]:
                self.assertGreater(math.dist(p, q), 8.0, (p, q))

    def test_the_bots_script_matches_the_layout(self) -> None:
        bots = self.T.bots()
        shards = [[round(float(v), 2) for v in p] for p, _l in self.L.SHARDS]
        self.assertEqual(bots["places"]["shards"], shards, "in set order: `index` takes the shard walked to")
        steps = bots["steps"]
        self.assertTrue(all(st.get("go") in bots["places"] for st in steps if "go" in st))
        # a round stays short enough for every bot to finish one in CI's 5 minutes
        pts = bots["places"]
        path = [p["go"] for p in steps if "go" in p]
        worst = 0.0
        for shard in pts["shards"]:
            stops = [shard if g == "shards" else pts[g][0] for g in path]
            worst = max(worst, sum(math.dist(a, b) for a, b in zip(stops, stops[1:] + stops[:1])))
        self.assertLess(worst / 4.5, 270.0)


class DeterminismTest(unittest.TestCase):
    def test_the_rng_is_the_only_randomness(self) -> None:
        a, b = ck.Block(0, 0, top=40.0, size=32.0, seed=5), ck.Block(0, 0, top=40.0, size=32.0, seed=5)
        for blk in (a, b):
            ck.tower(blk, (4, 4, 20, 20), ck.STREET_TOP, 38.0, random.Random(5))
        self.assertTrue(np.array_equal(a.towers.v, b.towers.v))


if __name__ == "__main__":
    unittest.main()
