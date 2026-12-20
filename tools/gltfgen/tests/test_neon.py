"""Neon for voxel spaces (0.4.0 M20-A): settings, the spill bake, the
neon mesh streams, voxspace 9 and the GLB materials.
Run: python tools/build.py test py"""

from __future__ import annotations

import hashlib
import json
import struct
import tempfile
import unittest
from pathlib import Path

import numpy as np

import neon
import voxspace
from spacegen import SpaceScene
from voxel import Palette, VoxelGrid
from voxmesh import mesh_grid


def palette(**pink) -> Palette:
    p = Palette()
    p.add("wall", "#2d3249")
    p.add("pink", "#ff2bd6", "glow", neon=pink or {"strength": 2.5, "spill": 2, "anim": "pulse"})
    p.add("lamp", "#fff0c8", "glow")
    return p


def street(p: Palette | None = None) -> VoxelGrid:
    """A floor and a wall at z 1, with a pink bar in front of the wall."""
    g = VoxelGrid((-4, 0, -4), (4, 4, 4), 0.25, p or palette())
    g.box((-4, 0, -4), (4, 0.25, 4), "wall")
    g.box((-4, 0.25, 1), (4, 4, 1.5), "wall")
    g.box((-1, 1.5, 0.75), (1, 1.75, 1), "pink")
    return g


def glb_json(glb: bytes) -> dict:
    n = struct.unpack_from("<I", glb, 12)[0]
    return json.loads(glb[20:20 + n])


class SettingsTest(unittest.TestCase):
    def test_shorthands_expand_and_write_back(self):
        s = neon.check({"spill": 3, "anim": "blink"}, "x")
        self.assertEqual(s, {"strength": 1.0, "spill": {"radius": 3.0, "strength": 1.0},
                             "anim": {"kind": "blink", "speed": 1.0, "phase": 0.0}})
        self.assertEqual(neon.to_source(s), {"spill": 3.0, "anim": "blink"})
        full = neon.check({"strength": 2, "spill": {"radius": 1, "strength": 0.5},
                           "anim": {"kind": "scroll", "speed": 0.5}, "holo": True}, "x")
        self.assertEqual(neon.check(neon.to_source(full), "x"), full, "the source form reads back the same")
        self.assertEqual(neon.kind_of(full), "holo")
        self.assertEqual(neon.kind_of(s), "neon")
        self.assertEqual(neon.kind_of(None), "glow")

    def test_errors_name_the_field(self):
        for settings, message in (({"strength": 9}, r"x\.strength"), ({"spill": 20}, r"x\.spill\.radius"),
                                  ({"anim": "spin"}, r"x\.anim\.kind"), ({"glow": 1}, "neon takes"),
                                  ({"anim": {"kind": "blink", "speed": 5}}, r"x\.anim\.speed"),
                                  ({"holo": "yes"}, r"x\.holo")):
            with self.subTest(settings=settings), self.assertRaisesRegex(neon.NeonError, message):
                neon.check(settings, "x")

    def test_blink_and_flicker_stay_under_three_flashes_a_second(self):
        for kind in ("blink", "flicker"):
            self.assertLessEqual(neon.ANIM_SPEED[kind][1], 3.0)

    def test_only_glow_is_neon(self):
        with self.assertRaisesRegex(ValueError, "only glow"):
            Palette().add("stone", "#808080", neon={"strength": 2})

    def test_anim_table_shares_rows(self):
        t = neon.AnimTable()
        a = neon.check({"anim": "pulse"}, "a")
        self.assertEqual(t.slot(neon.check({}, "still")), 0)
        self.assertEqual(t.slot(a), 1)
        self.assertEqual(t.slot(neon.check({"anim": "blink"}, "b")), 2)
        self.assertEqual(t.slot(dict(a)), 1, "equal settings share a row")

    def test_light_packs_into_small_whole_numbers(self):
        for rgb in ((0, 0, 0), (63, 63, 63), (5, 40, 17)):
            uv = neon.pack_light(*rgb)
            self.assertLess(max(uv), 4096, "survives 16-bit attribute compression")
            self.assertEqual(neon.unpack_light(uv), rgb)


class BakeTest(unittest.TestCase):
    def test_light_falls_off_and_walls_block_it(self):
        g = street()
        field = neon.bake(g, g.v == 0)
        full = field.full(g.v.shape)
        ix = lambda x, y, z: tuple(int(round((c - lo) / 0.25)) for c, lo in zip((x, y, z), g.lo))  # noqa: E731
        near = full[ix(0, 1.625, 0.625)]  # just in front of the bar
        far = full[ix(0, 1.625, -0.875)]  # 1.5 m out
        self.assertGreater(int(near[0]), int(far[0]), "dimmer further away")
        self.assertGreater(int(near[0]), int(near[1]), "pink: more red than green")
        self.assertEqual(full[ix(0, 1.625, 1.625)].tolist(), [0, 0, 0], "nothing behind the wall")
        self.assertEqual(full[ix(0, 1.625, -3.875)].tolist(), [0, 0, 0], "nothing past the radius")

    def test_no_spill_no_bake(self):
        p = palette(strength=2.0)
        self.assertIsNone(neon.bake(street(p), street(p).v == 0))

    def test_spill_crosses_layers_at_the_same_distance(self):
        p = palette()
        walls = VoxelGrid((-4, 0, -4), (4, 4, 4), 0.25, p)
        walls.box((-4, 0.25, 1), (4, 4, 1.5), "wall")
        signs = VoxelGrid((-4, 0, -4), (4, 4, 4), 0.125, p)
        signs.box((-1, 1.5, 0.875), (1, 1.625, 1), "pink")
        own = neon.bake(walls, walls.v == 0)
        self.assertIsNone(own, "the wall layer has no pink cubes of its own")
        lit = neon.bake(walls, walls.v == 0, neon.sources(signs))
        self.assertIsNotNone(lit)
        self.assertGreater(int(lit.levels[..., 0].max()), 0)


class MeshTest(unittest.TestCase):
    def test_neon_vertices_carry_strength_and_slot(self):
        chunks = mesh_grid(street())
        parts = {k: vm for c in chunks.values() for k, vm in c.items()}
        self.assertIn("neon", parts)
        self.assertEqual(set(parts["neon"].uv2), {(2.5, 1.0)})
        self.assertNotIn("glow", parts, "the lamp colour is unused")

    def test_lit_quads_stay_inside_a_light_cell(self):
        chunks = mesh_grid(street())
        voxel = [vm for c in chunks.values() for k, vm in c.items() if k == "voxel"]
        self.assertTrue(all(len(vm.uv2) == len(vm.pos) for vm in voxel), "every voxel vertex has light")
        lit = [(p, uv) for vm in voxel for p, uv in zip(vm.pos, vm.uv2) if uv != (0.0, 0.0)]
        self.assertTrue(lit)
        r, g, b = neon.unpack_light(max(uv for _, uv in lit))
        self.assertGreater(r, g)
        cell = neon.LIGHT_CELL
        for vm in voxel:
            for t in range(0, len(vm.idx), 6):
                quad = {vm.idx[t + k] for k in range(6)}
                if all(vm.uv2[i] == (0.0, 0.0) for i in quad):
                    continue
                pts = np.array([vm.pos[i] for i in quad])
                self.assertTrue((pts.max(axis=0) - pts.min(axis=0) <= cell + 1e-6).all(),
                                "a lit quad spans at most one light cell")

    def test_without_neon_nothing_changes(self):
        p = Palette()
        p.add("wall", "#2d3249")
        p.add("lamp", "#fff0c8", "glow")
        g = VoxelGrid((-4, 0, -4), (4, 4, 4), 0.25, p)
        g.box((-4, 0, -4), (4, 0.25, 4), "wall")
        g.box((-1, 0.25, 0), (1, 0.5, 0.25), "lamp")
        for parts in mesh_grid(g).values():
            for vm in parts.values():
                self.assertEqual(vm.uv2, [], "no TEXCOORD_1 on plain voxels and glow")


class FileTest(unittest.TestCase):
    def _scene(self) -> SpaceScene:
        p = palette()
        p.add("holo", "#3a7bff", "glow", neon={"holo": True, "anim": {"kind": "scroll", "speed": 0.5}})
        g = street(p)
        g.box((-2, 0.25, -2), (-1.5, 2, -1.5), "holo")
        s = SpaceScene("neon test", {})
        s.add_voxels("street", g)
        return s

    def test_glb_has_neon_holo_and_lit_voxel_materials(self):
        doc = glb_json(self._scene().to_glb("test"))
        mats = {m["name"]: m for m in doc["materials"]}
        ws = {k: m.get("extensions", {}).get("WS_material") for k, m in mats.items()}
        self.assertEqual(ws["voxel_voxel"], {"kind": "voxel", "light": "TEXCOORD_1"})
        self.assertEqual(ws["voxel_neon"]["kind"], "neon")
        self.assertEqual(ws["voxel_neon"]["anims"], [{"kind": "pulse", "speed": 1.0, "phase": 0.0},
                                                    {"kind": "scroll", "speed": 0.5, "phase": 0.0}])
        self.assertEqual(ws["voxel_holo"]["kind"], "holo")
        self.assertEqual(mats["voxel_holo"]["alphaMode"], "BLEND")
        self.assertIn("emissiveFactor", mats["voxel_neon"], "older apps draw it as glow")
        self.assertIsNone(ws["voxel_glow"])

    def test_same_bytes_every_time_and_everywhere(self):
        a, b = self._scene().to_glb("test"), self._scene().to_glb("test")
        self.assertEqual(a, b)
        # Pinned: CI runs this on Linux and Windows. If a deliberate kit
        # change moves it, update the hash.
        self.assertEqual(hashlib.sha256(a).hexdigest(), GOLDEN_SHA256)

    def test_voxspace_9_keeps_neon(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            scene = self._scene()
            voxspace.export_scene(scene, {"title": "neon"}, folder)
            doc = json.loads((folder / "voxspace.json").read_text())
            self.assertEqual(doc["version"], 9)
            glow = doc["layers"][0]["materials"]["glow"]
            entries = {e["index"]: e for e in glow if isinstance(e, dict)}
            self.assertIn({"strength": 2.5, "spill": 2.0, "anim": "pulse"},
                          [{k: v for k, v in e.items() if k != "index"} for e in entries.values()])
            back = voxspace.load(folder)
            self.assertEqual(back["version"], 9)
            doc["version"] = 8
            with self.assertRaisesRegex(voxspace.VoxSpaceError, "needs voxspace.json version 9"):
                voxspace.check(doc)


GOLDEN_SHA256 = "07304fbe6f6b781b428626ef75d0ace04f9c0d326a3fa831b3f4017a64502182"

if __name__ == "__main__":
    unittest.main()
