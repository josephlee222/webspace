"""The in-app editor's start templates (0.4.0 M23-A) are current and valid.
Run: python tools/build.py test py"""

from __future__ import annotations

import json
import unittest

import voxiso
from templates import NAMES, OUT, THUMBS, build, thumbs


class TemplatesTest(unittest.TestCase):
    def test_committed_templates_are_current(self) -> None:
        files = build()
        for rel, data in files.items():
            path = OUT / rel
            self.assertTrue(path.exists(), f"{path} is missing: run python3 tools/gltfgen/templates.py")
            self.assertEqual(path.read_bytes(), data, f"{rel} is out of date: run python3 tools/gltfgen/templates.py")
        committed = sorted(p.relative_to(OUT).as_posix() for p in OUT.rglob("*") if p.is_file())
        self.assertEqual(committed, sorted(files))

    def test_template_pictures_are_current(self) -> None:
        for name, png in thumbs(build()).items():
            path = THUMBS / f"{name}.png"
            self.assertTrue(path.exists(), f"{path} is missing: run python3 tools/gltfgen/templates.py")
            self.assertTrue(voxiso.same_picture(path.read_bytes(), png),
                            f"{path} is out of date: run python3 tools/gltfgen/templates.py")

    def test_templates_follow_the_editor_defaults(self) -> None:
        files = build()
        for name in NAMES:
            doc = json.loads(files[f"{name}/voxspace.json"])
            self.assertEqual(doc["manifest"]["title"], "My space")
            self.assertEqual(doc["manifest"]["spawn"], "start")
            self.assertEqual(doc["budget"]["triangles"], 60_000)
            layers = {layer["name"]: layer for layer in doc["layers"]}
            for layer in layers.values():
                self.assertIn(f"{name}/{layer['file']}", files)
            if name == "garden":
                continue  # today's starter keeps its world and foliage layers
            self.assertEqual(layers["ground"]["voxel"], 0.25)
            self.assertEqual(layers["ground"]["collide"], "auto")
            if "details" in layers:
                self.assertEqual(layers["details"]["voxel"], 0.125)
            if "foliage" in layers:
                self.assertEqual(layers["foliage"]["voxel"], 0.5)
                self.assertEqual(layers["foliage"]["collide"], "none")

    def test_templates_stay_small_to_bundle(self) -> None:
        self.assertLess(sum(len(d) for d in build().values()), 512 * 1024)


if __name__ == "__main__":
    unittest.main()
