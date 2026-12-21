"""Voxel kit (voxel plan, VX-2): brushes, patterns, the greedy mesher, .vox
files and the GLB they end up in. Run: python tools/build.py test py"""

from __future__ import annotations

import hashlib
import json
import struct
import unittest
from collections import Counter

import numpy as np

from spacegen import SpaceScene
from vox_import import VoxError, VoxModel, read_vox, stamp, write_vox
from voxel import AIR, Palette, VoxelGrid, bricks, noise, planks, slabs, srgb_to_linear, stripes
from voxfont import text_rows, text_width
from voxmesh import AO_LEVELS, chunk_triangles, mesh_grid, triangles


def palette() -> Palette:
    p = Palette()
    p.add("stone", "#c0c0c0")
    p.add("dark", "#404040")
    p.add("grass", "#6a8f5a")
    p.add("water", "#3a7bd5", "water")
    p.add("lamp", "#ffe0a0", "glow")
    return p


def grid(size=4.0, voxel=0.25, lo=(0.0, 0.0, 0.0)) -> VoxelGrid:
    return VoxelGrid(lo, tuple(v + size for v in lo), voxel, palette())


class PaletteTest(unittest.TestCase):
    def test_srgb_to_linear(self):
        self.assertEqual(srgb_to_linear("#ffffff"), (1.0, 1.0, 1.0))
        self.assertEqual(srgb_to_linear("#000000"), (0.0, 0.0, 0.0))
        self.assertAlmostEqual(srgb_to_linear("#808080")[0], 0.2158605, places=6)

    def test_names_and_errors(self):
        p = palette()
        self.assertEqual(p["stone"], 1)
        self.assertEqual(p.material[p["water"]], "water")
        with self.assertRaises(ValueError):
            p.add("stone", "#ffffff")
        with self.assertRaises(ValueError):
            p.add("bad", "red")
        with self.assertRaises(ValueError):
            p.add("lava", "#ff0000", "lava")


class BrushTest(unittest.TestCase):
    def test_box_snaps_to_cubes(self):
        g = grid()
        self.assertEqual(g.box((0, 0, 0), (1, 0.5, 0.25), "stone"), 4 * 2 * 1)
        self.assertEqual(g.count("stone"), 8)
        self.assertEqual(g.box((3.5, 3.5, 3.5), (9, 9, 9), "dark"), 8, "clipped to the grid")

    def test_cylinder_matches_integer_reference(self):
        g = grid()
        n = g.cylinder((2, 0, 2), radius=1.0, height=0.5, fill="stone")
        want = sum(1 for i in range(16) for k in range(16) if (2 * i + 1 - 16) ** 2 + (2 * k + 1 - 16) ** 2 <= 64)
        self.assertEqual(n, want * 2)
        layer = g.v[:, 0, :] != AIR
        self.assertTrue((layer == layer[::-1, :]).all() and (layer == layer.T).all(), "symmetric")

    def test_ring_leaves_the_middle(self):
        g = grid()
        g.ring((2, 0, 2), inner=0.75, outer=1.25, height=0.25, fill="stone")
        self.assertEqual(g.v[8, 0, 8], AIR)
        self.assertNotEqual(g.v[8, 0, 3], AIR)

    def test_ellipsoid_holes_only_in_the_shell(self):
        g = grid()
        full = g.ellipsoid((2, 2, 2), (1.5, 1, 1.5), "grass")
        g2 = grid()
        holed = g2.ellipsoid((2, 2, 2), (1.5, 1, 1.5), "grass", holes=0.5, seed=4)
        self.assertLess(holed, full)
        self.assertNotEqual(g2.v[8, 8, 8], AIR, "the core stays solid")
        g3 = grid()
        self.assertEqual(g3.ellipsoid((2, 2, 2), (1.5, 1, 1.5), "grass", holes=0.5, seed=4), holed, "deterministic")

    def test_cone_narrows(self):
        g = grid()
        g.cone((2, 0, 2), radius=1.5, height=3, fill="grass")
        widths = [np.count_nonzero(g.v[:, y, :]) for y in range(12)]
        self.assertEqual(widths, sorted(widths, reverse=True))
        self.assertGreater(widths[0], widths[10])

    def test_slope_rises_towards_its_side(self):
        g = grid()
        g.slope((0, 0, 0), (1, 1, 2), "stone", rise="-z")
        heights = [np.count_nonzero(g.v[0, :, k]) for k in range(8)]
        self.assertEqual(heights, sorted(heights, reverse=True))
        self.assertEqual(heights[0], 4)
        self.assertEqual(heights[-1], 0, "the low end's first cube centre is above the slope")
        self.assertEqual(heights[-2], 1)

    def test_modes(self):
        g = grid()
        g.box((0, 0, 0), (1, 1, 1), "stone")
        self.assertEqual(g.box((0, 0, 0), (2, 1, 1), "dark", mode="empty"), 64)
        self.assertEqual(g.count("stone"), 64)
        self.assertEqual(g.box((0, 0, 0), (4, 4, 4), "grass", mode="replace"), 128)
        g.box((0, 0, 0), (0.5, 0.5, 0.5), AIR)
        self.assertEqual(g.count(), 128 - 8)
        with self.assertRaises(ValueError):
            g.box((0, 0, 0), (1, 1, 1), "stone", mode="paint")

    def test_extrude_draws_a_picture(self):
        g = grid()
        g.extrude(["#.", "##"], {"#": "dark"}, at=(1, 1, 1), plane="xy")
        i, j, k = g.index((1, 1, 1))
        self.assertEqual(g.v[i, j + 1, k], g.palette["dark"], "row 0 is the top")
        self.assertEqual(g.v[i + 1, j + 1, k], AIR)
        self.assertEqual(g.v[i + 1, j, k], g.palette["dark"])
        g2 = grid()
        g2.extrude(["ab"], {"a": "stone", "b": "dark"}, at=(0, 0, 0), plane="zy", depth=0.5)
        self.assertEqual(g2.v[1, 0, 1], g2.palette["dark"], "columns go +z, two cubes deep")
        g3 = grid()
        g3.extrude(["a", "b"], {"a": "stone", "b": "dark"}, at=(0, 0, 0), plane="xz")
        self.assertEqual(g3.v[0, 0, 1], g3.palette["dark"], "rows go +z on the floor")

    def test_region_uses_world_units(self):
        g = grid()  # 0.25 m cubes from the origin
        # A disc of radius 0.5 m around the world point (1, 0, 1), one layer.
        r = g.units(0.5)
        c = g.units(1.0)
        n = g.region((0, 0, 0), (2, 0.25, 2), lambda u, v, w: (u - c) ** 2 + (w - c) ** 2 <= r * r, "stone")
        self.assertEqual(n, 12)  # 4 x 4 cubes minus the 4 corners
        self.assertEqual(g.v[g.index((1, 0, 1))], g.palette["stone"])
        self.assertEqual(g.v[g.index((0.5, 0, 0.5))], AIR)

    def test_downsampled(self):
        g = grid()
        g.box((0, 0, 0), (0.5, 0.5, 0.5), "stone")
        g.box((0.5, 0, 0), (1, 0.25, 0.5), "dark")  # 4 of 8: half
        g.box((1, 0, 0), (1.5, 0.25, 0.25), "dark")  # 2 of 8: dropped
        d = g.downsampled()
        self.assertEqual(d.voxel, 0.5)
        self.assertEqual(d.shape, (8, 8, 8))
        self.assertEqual(d.v[0, 0, 0], g.palette["stone"])
        self.assertEqual(d.v[1, 0, 0], g.palette["dark"])
        self.assertEqual(d.v[2, 0, 0], AIR)


class FontTest(unittest.TestCase):
    def test_text_rows(self):
        rows = text_rows("Hi 1")
        self.assertEqual(len(rows), 5)
        self.assertEqual(len(rows[0]), text_width("HI 1"))
        self.assertEqual(rows[0][:3], "#.#")
        self.assertEqual(text_rows("L", mirror=True)[4], "###")
        self.assertEqual(text_rows("L", mirror=True)[0], "..#")
        with self.assertRaises(KeyError):
            text_rows("?")


class PatternTest(unittest.TestCase):
    def test_bricks_have_mortar_courses(self):
        g = grid()
        g.box((0, 0, 0), (4, 2, 0.25), bricks(g.palette["stone"], g.palette["dark"], length=4, height=2))
        mortar = g.palette["dark"]
        self.assertTrue((g.v[:, 1, 0] == mortar).all(), "top cube of each course")
        self.assertEqual(int(np.count_nonzero(g.v[:, 0, 0] == mortar)), 4, "one joint per brick")
        self.assertFalse(np.array_equal(g.v[:, 0, 0], g.v[:, 2, 0]), "courses are staggered")

    def test_slabs_are_uniform_per_slab(self):
        g = grid()
        cols = [g.palette["stone"], g.palette["dark"], g.palette["grass"]]
        g.box((0, 0, 0), (4, 0.25, 4), slabs(cols, size=4, seed=2))
        for tx in range(4):
            for tz in range(4):
                tile = g.v[tx * 4:tx * 4 + 4, 0, tz * 4:tz * 4 + 4]
                self.assertEqual(len(np.unique(tile)), 1)
        self.assertGreater(len(np.unique(g.v[:, 0, :])), 1)

    def test_noise_follows_weights(self):
        g = VoxelGrid((0, 0, 0), (32, 0.25, 32), 0.25, palette())
        g.box((0, 0, 0), (32, 0.25, 32), noise([1, 2], weights=[3, 1], seed=9))
        share = g.count(1) / g.count()
        self.assertAlmostEqual(share, 0.75, delta=0.02)

    def test_planks_and_stripes(self):
        g = grid()
        g.box((0, 0, 0), (4, 0.25, 4), planks([1, 2, 3], width=2, length=8, axis="x", seed=1))
        self.assertEqual(g.count(), 256)
        g2 = grid()
        g2.box((0, 0, 0), (0.25, 1, 0.25), stripes([1, 2], width=1, axis="y"))
        self.assertEqual(list(g2.v[0, :4, 0]), [1, 2, 1, 2])


def _faces(chunks):
    for (_cx, _cz), parts in chunks.items():
        for kind, m in parts.items():
            for t in range(0, len(m.idx), 3):
                yield kind, m, m.idx[t:t + 3]


class MesherTest(unittest.TestCase):
    def test_one_cube_is_six_quads(self):
        g = grid(1.0)
        g.box((0.25, 0.25, 0.25), (0.5, 0.5, 0.5), "stone")
        chunks = mesh_grid(g, hide_bottom=False)
        self.assertEqual(triangles(chunks), 12)
        self.assertEqual(len(chunks[(0, 0)]["voxel"].pos), 24)

    def test_same_colour_faces_merge(self):
        g = grid()
        g.box((1, 1, 1), (3, 3, 3), "stone")
        self.assertEqual(triangles(mesh_grid(g, hide_bottom=False)), 12, "a big cube is still 6 quads")
        g.box((1, 1, 1), (2, 3, 3), "dark")
        self.assertEqual(triangles(mesh_grid(g, hide_bottom=False)), 20, "two colours: 10 quads")

    def test_closed_and_wound_outwards(self):
        g = grid()
        g.box((1, 1, 1), (3, 2, 3), "stone")
        g.box((1.5, 2, 1.5), (2.5, 3, 2.5), "dark")  # an L-step: shading varies
        g.cylinder((2, 0.5, 2), 0.5, 0.5, "grass")
        for _kind, m, (a, b, c) in _faces(mesh_grid(g, hide_bottom=False)):
            pa, pb, pc = (np.array(m.pos[i]) for i in (a, b, c))
            n = np.cross(pb - pa, pc - pa)
            self.assertGreater(float(np.dot(n, m.nrm[a])), 0, "counter-clockwise from outside")
        # Merged quads leave T-junctions, so count area instead of edges:
        # every face of a closed solid is matched by an opposite one.
        area = Counter()
        for _kind, m, (a, b, c) in _faces(mesh_grid(g, hide_bottom=False)):
            pa, pb, pc = (np.array(m.pos[i]) for i in (a, b, c))
            n = np.cross(pb - pa, pc - pa)
            area[tuple(np.round(np.sign(n), 0))] += float(np.linalg.norm(n)) / 2
        for axis in range(3):
            plus = [0.0, 0.0, 0.0]
            plus[axis] = 1.0
            minus = [0.0, 0.0, 0.0]
            minus[axis] = -1.0
            self.assertAlmostEqual(area[tuple(plus)], area[tuple(minus)], places=6)

    def test_inner_corners_are_shaded(self):
        g = grid()
        g.box((0, 0, 0), (4, 0.25, 4), "stone")  # floor
        g.box((2, 0.25, 0), (2.25, 1, 4), "stone")  # a wall on it
        top = mesh_grid(g)[(0, 0)]["voxel"]
        base = srgb_to_linear("#c0c0c0")[0]
        floor_cols = {round(c[0] / base, 2) for p, n, c in zip(top.pos, top.nrm, top.col) if n == (0.0, 1.0, 0.0)
                      and p[1] == 0.25}
        self.assertIn(1.0, floor_cols)
        self.assertIn(round(AO_LEVELS[1], 2), floor_cols, "darker where the floor meets the wall")

    def test_bottom_and_hidden_faces(self):
        g = grid()
        g.box((0, 0, 0), (1, 1, 1), "stone")
        self.assertEqual(triangles(mesh_grid(g)), 10, "no faces under the ground layer")

    def test_water_shows_its_bed_but_not_itself(self):
        g = grid()
        g.box((0, 0, 0), (2, 0.25, 2), "stone")
        g.box((0, 0.25, 0), (2, 0.75, 2), "water")
        chunks = mesh_grid(g)
        water = chunks[(0, 0)]["water"]
        self.assertEqual(water.triangles, 10, "one box of water: 5 quads, none inside")
        ups = [n for n in chunks[(0, 0)]["voxel"].nrm if n == (0.0, 1.0, 0.0)]
        self.assertTrue(ups, "the stone under the water is drawn")
        self.assertIn("glow", mesh_grid(_lamp())[(0, 0)])

    def test_chunks_split_long_floors(self):
        g = VoxelGrid((-24, 0, -4), (24, 1, 4), 0.5, palette())
        g.box((-24, 0, -4), (24, 0.5, 4), "stone")
        per = chunk_triangles(mesh_grid(g, chunk=16.0))
        self.assertEqual(sorted(per), [(0, 0), (1, 0), (2, 0)])
        tops = [len([1 for n in mesh_grid(g)[c]["voxel"].nrm if n == (0.0, 1.0, 0.0)]) for c in per]
        self.assertEqual(tops, [4, 4, 4], "one top quad per chunk")


def _lamp() -> VoxelGrid:
    g = grid()
    g.box((1, 1, 1), (1.25, 1.25, 1.25), "lamp")
    return g


class VoxFileTest(unittest.TestCase):
    PAL = [(255, 0, 0, 255), (0, 0, 255, 255)]

    def _model(self):
        # 3 x 2 x 2 (file axes, z up): a red cube at +x, a blue one on top at the back (+y)
        cubes = np.array([[2, 0, 0, 1], [0, 1, 1, 2]], np.uint8)
        return VoxModel((3, 2, 2), cubes, [])

    def test_round_trip(self):
        data = write_vox([self._model()], self.PAL)
        models = read_vox(data)
        self.assertEqual(len(models), 1)
        self.assertEqual(models[0].size, (3, 2, 2))
        self.assertEqual(models[0].cubes.tolist(), [[2, 0, 0, 1], [0, 1, 1, 2]])
        self.assertEqual(models[0].palette[1][:3], (0, 0, 255))

    def test_orientation_and_turns(self):
        m = read_vox(write_vox([self._model()], self.PAL))[0]
        space = m.to_space()
        self.assertEqual(space.shape, (3, 2, 2))
        self.assertEqual(space[2, 0, 1], 1, "file y=0 (front) lands at +z")
        self.assertEqual(space[0, 1, 0], 2, "file z is up, file y=1 (back) lands at -z")
        g = grid()
        stamp(g, m, at=(2, 0, 2))
        red = g.palette.find_hex("#ff0000")
        self.assertIsNotNone(red)
        self.assertEqual(g.v[8 + 2, 0, 8 + 1], red)
        g2 = grid()
        stamp(g2, m, at=(2, 0, 2), turns=1)
        red2 = g2.palette.find_hex("#ff0000")
        cells = list(zip(*np.nonzero(g2.v == red2)))
        self.assertEqual(len(cells), 1)
        # A quarter turn sends +X to -Z (like a spawn's yaw of 90).
        self.assertEqual(cells[0][2], 8, "the red cube is now at the model's -z end")
        stamp(g2, m, at=(0, 2, 0))
        self.assertEqual(len(g2.palette), 1 + 5 + 2, "air, 5 colours, 2 from the file: reused, not added twice")

    def test_bad_files(self):
        with self.assertRaises(VoxError):
            read_vox(b"not a vox file at all")
        data = bytearray(write_vox([self._model()], self.PAL))
        with self.assertRaises(VoxError):
            read_vox(bytes(data[:40]))
        no_palette = data[:data.index(b"RGBA")]
        struct.pack_into("<i", no_palette, 16, len(no_palette) - 20)  # MAIN children length
        with self.assertRaises(VoxError):
            read_vox(bytes(no_palette))


class SceneTest(unittest.TestCase):
    def _scene(self) -> SpaceScene:
        s = SpaceScene("vox test", {})
        g = grid()
        g.box((0, 0, 0), (4, 0.25, 4), slabs([1, 2], size=4))
        g.cylinder((2, 0.25, 2), 0.75, 1.5, "stone")
        g.ellipsoid((2, 2.5, 2), (1, 0.75, 1), "grass", holes=0.3, seed=1)
        g.box((0.5, 0.25, 0.5), (1, 0.5, 1), "water")
        s.add_voxels("near", g, visible_until=40)
        s.add_voxels("far", g.downsampled(), visible_from=40)
        s.view("overview", (6, 4, 6), (2, 1, 2), fov=50)
        return s

    def test_glb_carries_colours_lod_and_grain(self):
        glb = self._scene().to_glb("test")
        js_len = struct.unpack_from("<I", glb, 12)[0]
        doc = json.loads(glb[20:20 + js_len])
        names = {n["name"]: n for n in doc["nodes"]}
        self.assertEqual(names["near"]["extras"], {"ws:visible_until": 40})
        self.assertEqual(names["far"]["extras"], {"ws:visible_from": 40})
        prim = doc["meshes"][0]["primitives"][0]
        self.assertIn("COLOR_0", prim["attributes"])
        self.assertEqual(doc["samplers"][-1]["magFilter"], 9728, "nearest grain")
        kinds = {m["name"]: m for m in doc["materials"]}
        self.assertEqual(kinds["voxel_water"]["alphaMode"], "BLEND")
        self.assertIn("emissiveFactor", kinds["voxel_glow"])
        # A voxel-only scene has no plain meshes: no empty "Visual" group,
        # because glTF forbids empty children arrays (EMPTY_ENTITY).
        self.assertNotIn("Visual", names)
        self.assertFalse([n["name"] for n in doc["nodes"] if n.get("children") == []])

    def test_a_spawn_needs_a_name_no_other_node_has(self):
        s = self._scene()
        s.spawn("near", "Near", (0, 0.25, 0))  # the same name as the voxel mesh
        with self.assertRaisesRegex(ValueError, "'near' is used 2 times"):
            s.to_glb("test")

    def test_same_bytes_every_time_and_everywhere(self):
        a, b = self._scene().to_glb("test"), self._scene().to_glb("test")
        self.assertEqual(a, b)
        # Pinned: CI runs this on Linux and Windows. If a deliberate kit
        # change moves it, update the hash (and regenerate the samples).
        self.assertEqual(hashlib.sha256(a).hexdigest(), GOLDEN_SHA256)


GOLDEN_SHA256 = "4321a1ae23f869290b73f665e7d2b12f8a22e64a31d8bc065109de689e7c2af7"

if __name__ == "__main__":
    unittest.main()
