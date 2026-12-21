"""wsd's voxel builder fixtures (0.4.0 M22.1) match the voxel kit.
Run: python tools/build.py test py"""

from __future__ import annotations

import json
import platform
import tempfile
import unittest
from pathlib import Path

from parity_fixtures import BROKEN, CASES, PYJSON, ROOT, VOXBUILD, build

HINT = "run python3 tools/gltfgen/parity_fixtures.py"


class ParityFixturesTest(unittest.TestCase):
    def test_committed_fixtures_are_current(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out_py, out_vb = Path(tmp) / "pyjson", Path(tmp) / "voxbuild"
            for made in build(out_py, out_vb):
                rel = made.relative_to(out_py if made.is_relative_to(out_py) else out_vb)
                committed = (PYJSON if made.is_relative_to(out_py) else VOXBUILD) / rel
                self.assertTrue(committed.exists(), f"{committed.relative_to(ROOT)} is missing: {HINT}")
                if made.name == "srgb_table.go" and platform.libc_ver()[0] != "glibc":
                    continue  # another C library's pow() may differ in the last bit; glibc's is the reference
                self.assertEqual(committed.read_bytes(), made.read_bytes(),
                                 f"{committed.relative_to(ROOT)} is out of date with the kit: {HINT}")

    def test_cases_cover_what_the_samples_do_not(self) -> None:
        neon = json.loads((VOXBUILD / "testdata" / "neon" / "voxspace.json").read_text(encoding="utf-8"))
        kinds = {c for p in neon["colliders"] for c in ("box", "cylinder", "sphere", "hull") if c in p}
        self.assertEqual(kinds, {"box", "cylinder", "sphere", "hull"})
        self.assertTrue(any(lt["type"] == "spot" for lt in neon["lights"]))
        self.assertTrue(any("visible_from" in layer for layer in neon["layers"]))
        self.assertTrue(any("style" in p for p in neon["portals"]))
        logic = json.loads((VOXBUILD / "testdata" / "logic" / "voxspace.json").read_text(encoding="utf-8"))
        for key in ("zones", "interactables", "npcs", "sets", "canvases", "views", "logic"):
            self.assertIn(key, logic)
        self.assertEqual(logic["nav"], "auto")
        expected = VOXBUILD / "testdata" / "logic" / "expected"
        for rel in ("logic/nav.json", "rules/logic.json", "sets/plots/leafy.glb", "blueprints/thumbs/hut.png",
                    "views.json"):
            self.assertTrue((expected / rel).exists(), rel)
        pieces = json.loads((VOXBUILD / "testdata" / "pieces" / "voxspace.json").read_text(encoding="utf-8"))
        from pieces import load_library
        self.assertEqual({p["kind"] for p in pieces["pieces"]}, set(load_library().templates))
        self.assertTrue(any(p.get("yaw", 0) % 90 for p in pieces["pieces"]))  # odd angles use cos and sin
        traffic = json.loads((VOXBUILD / "testdata" / "traffic" / "voxspace.json").read_text(encoding="utf-8"))
        self.assertEqual([t.get("loop", True) for t in traffic["traffic"]], [True, False])
        self.assertEqual(set(CASES), {"neon", "open", "logic", "pieces", "traffic", "districts"})
        self.assertGreaterEqual(len(BROKEN), 60)

    def test_grain_is_the_kits(self) -> None:
        from voxmesh import grain_png
        self.assertEqual((VOXBUILD / "voxel_grain.png").read_bytes(), grain_png(), HINT)


if __name__ == "__main__":
    unittest.main()
