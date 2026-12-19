"""The voxel character kit (v0.3.1 AV.1, AV.2) and the built-in avatars it
makes (AV.3). Run: python tools/build.py test py"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import struct
import unittest
from pathlib import Path

import numpy as np

from voxchar import (HAIR, LEGS, NONE, SHOES, TOPS, Body, Sculpt, look_palette, person_sculpt, person_stages,
                     write_vrm)
from voxel import Palette

ROOT = Path(__file__).resolve().parents[3]
_spec = importlib.util.spec_from_file_location("avatar_generate", ROOT / "client" / "avatar" / "models" / "generate.py")
avatars = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(avatars)

# avatar_ada.glb from looks.json; change it only with a reviewed look change.
ADA_SHA256 = "cf7921d25e3e63541ed87148c7a8d55a6a4066ccb0b703e6d9214bf48fd79877"

# The bones each build step may put cubes on.
STEP_BONES = {
    "shoes": {"foot.L", "foot.R", "lower_leg.L", "lower_leg.R"},
    "legs": {"upper_leg.L", "upper_leg.R", "lower_leg.L", "lower_leg.R", "hips"},
    "top": {"chest", "spine", "hips"},
    "arms": {"upper_arm.L", "upper_arm.R", "lower_arm.L", "lower_arm.R", "hand.L", "hand.R"},
    "head": {"neck", "head"},
    "face": {"head"},
    "hair": {"head"},
}


def doc_of(glb: bytes) -> dict:
    length = struct.unpack_from("<I", glb, 12)[0]
    return json.loads(glb[20:20 + length])


def every_colour_look(**styles) -> dict:
    """A look with every colour any style needs."""
    names = ["skin", "skin_d", "hair", "hair_d", "top", "top_d", "top_l", "legs", "legs_d", "shoe", "shoe_d", "sole",
             "accent", "eye", "blush", "lip", "cap_l", "string", "gold"]
    colours = {n: "#%02x%02x%02x" % (20 + 11 * i, 200 - 7 * i, 90 + 5 * i) for i, n in enumerate(names)}
    return {"hair": "ponytail", "top": "tee", "legs": "trousers", "shoe": "sneaker", "colours": colours, **styles}


class SculptTest(unittest.TestCase):
    def test_put_modes_and_parts(self) -> None:
        pal = Palette()
        pal.add("a", "#ff0000")
        pal.add("b", "#00ff00")
        s = Sculpt((0, 0, 0), (0.1, 0.1, 0.1), 0.025, pal, ["x", "y"])
        s.put(s.box((0, 0, 0), (0.05, 0.1, 0.1)), "a", "x")
        s.put(s.box((0, 0, 0), (0.1, 0.1, 0.1)), "b", "y", mode="empty")
        self.assertEqual(s.cubes, 64)
        self.assertEqual(int((s.part == 0).sum()), 32)
        s.put(s.box((0, 0, 0), (0.1, 0.05, 0.1)), "b", None, mode="replace")
        self.assertEqual(int((s.part == 0).sum()), 32, "replace with no part keeps the parts")

    def test_coarsen_keeps_the_majority(self) -> None:
        pal = Palette()
        pal.add("a", "#ff0000")
        pal.add("b", "#00ff00")
        s = Sculpt((0, 0, 0), (0.1, 0.1, 0.1), 0.025, pal, ["x", "y"])
        s.put(s.box((0, 0, 0), (0.05, 0.05, 0.05)), "a", "x")  # one full 2x2x2 block
        s.put(s.box((0, 0, 0), (0.025, 0.025, 0.025)), "b", "y")  # one of its cubes changes
        s.put(s.box((0.075, 0.075, 0.075), (0.1, 0.1, 0.1)), "b", "y")  # a lone cube elsewhere
        c = s.coarsen(2, min_filled=2)
        self.assertEqual(c.shape, (2, 2, 2))
        self.assertEqual(c.vs, 0.05)
        self.assertEqual(c.col[0, 0, 0], pal["a"])
        self.assertEqual(c.part[0, 0, 0], 0)
        self.assertEqual(c.cubes, 1, "a lone cube is under the fill threshold")
        self.assertEqual(c.part[1, 1, 1], NONE)
        with self.assertRaises(ValueError):
            Sculpt((0, 0, 0), (0.075, 0.1, 0.1), 0.025, pal, ["x"]).coarsen(2)

    def test_vrm_needs_the_bone_names_as_parts(self) -> None:
        pal = Palette()
        pal.add("a", "#ff0000")
        s = Sculpt((0, 0, 0), (0.1, 0.1, 0.1), 0.025, pal, ["one"])
        with self.assertRaises(ValueError):
            write_vrm(s, [("hips", None, (0, 0, 0))], "x", "test")


class PersonTest(unittest.TestCase):
    def check_steps(self, look: dict) -> None:
        s = Sculpt((-0.45, 0.0, -0.385), (0.45, 2.0, 0.365), 0.025, look_palette(look),
                   [b for b, _, _ in avatars.BONES])
        b = Body(s, avatars.BONES, look)
        for name, step in person_stages(look):
            col, part = s.col.copy(), s.part.copy()
            step(b)
            changed = (s.col != col) | (s.part != part)
            self.assertTrue(changed.any(), f"{name} adds cubes")
            bones = {s.parts[i] for i in np.unique(s.part[changed])}
            self.assertLessEqual(bones, STEP_BONES[name], f"{name} ({look[name] if name in look else ''})")

    def test_each_style_fills_its_own_bones(self) -> None:
        for table, styles in (("hair", HAIR), ("top", TOPS), ("legs", LEGS), ("shoe", SHOES)):
            for style in styles:
                with self.subTest(table=table, style=style):
                    self.check_steps(every_colour_look(**{table: style}))

    def test_a_look_names_every_colour_its_styles_need(self) -> None:
        look = every_colour_look(hair="cap")
        del look["colours"]["cap_l"]
        with self.assertRaisesRegex(ValueError, "cap_l"):
            look_palette(look)
        with self.assertRaisesRegex(ValueError, "unknown style"):
            person_stages(every_colour_look(hair="mohawk"))

    def test_the_far_copy_is_the_same_person(self) -> None:
        look = avatars.load_looks()["ada"]
        near = person_sculpt(avatars.BONES, look, avatars.VOXEL)
        far = near.coarsen(avatars.FAR_FACTOR, avatars.FAR_MIN_FILLED)
        self.assertEqual(set(np.unique(far.part)) - {NONE}, set(np.unique(near.part)) - {NONE}, "every bone kept")
        self.assertLess(far.cubes * 4, near.cubes)


class BuiltinAvatarsTest(unittest.TestCase):
    def test_every_look_builds_within_budget(self) -> None:
        looks = avatars.load_looks()
        self.assertEqual(sorted(looks), ["ada", "bo", "cy", "dee"])
        for name, look in looks.items():
            glb, tris, far = avatars.build_glb(name, look)
            self.assertLess(tris, avatars.TRI_MAX, name)
            self.assertLess(far, avatars.FAR_TRI_MAX, name)
            doc = doc_of(glb)
            self.assertNotIn("textures", doc, "colours are vertex colours")
            self.assertEqual([m["name"] for m in doc["meshes"]], [f"{name}_body", f"{name}_far"])
            far_node = next(n for n in doc["nodes"] if n["name"] == f"{name}_far")
            self.assertEqual(far_node["skin"], 0, "the far copy rides the same skin")
            self.assertFalse(far_node["extensions"]["KHR_node_visibility"]["visible"])
            for prim in doc["meshes"][0]["primitives"]:
                self.assertIn("COLOR_0", prim["attributes"])
            self.assertEqual(len(doc["skins"][0]["joints"]), 17)
            self.assertEqual([a["name"] for a in doc["animations"]], list(avatars.CLIPS))

    def test_ada_is_byte_for_byte_the_same(self) -> None:
        glb, _, _ = avatars.build_glb("ada", avatars.load_looks()["ada"])
        self.assertEqual(hashlib.sha256(glb).hexdigest(), ADA_SHA256)

    def test_import_settings_turn_lods_off(self) -> None:
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            glb = Path(d) / "avatar_x.glb"
            self.assertTrue(avatars.write_import_settings(glb))
            text = (Path(d) / "avatar_x.glb.import").read_text()
            self.assertIn("meshes/generate_lods=false", text)
            self.assertFalse(avatars.write_import_settings(glb), "unchanged the second time")
            # Godot's own file keeps its uid and other settings; only the LOD line changes.
            (Path(d) / "avatar_x.glb.import").write_text(
                '[remap]\n\nimporter="scene"\nuid="uid://abc"\n\n[params]\n\nmeshes/generate_lods=true\nanimation/fps=30\n')
            self.assertTrue(avatars.write_import_settings(glb))
            text = (Path(d) / "avatar_x.glb.import").read_text()
            self.assertIn('uid="uid://abc"', text)
            self.assertIn("meshes/generate_lods=false", text)
            self.assertIn("animation/fps=30", text)


if __name__ == "__main__":
    unittest.main()
