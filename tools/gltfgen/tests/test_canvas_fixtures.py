"""The app's canvas mesher fixtures (0.4.0 M20-C) match the voxel kit.
Run: python tools/build.py test py"""

from __future__ import annotations

import json
import unittest

from canvas_fixtures import OUT, build


class CanvasFixturesTest(unittest.TestCase):
    def test_committed_fixtures_are_current(self) -> None:
        for name, data in build().items():
            path = OUT / name
            self.assertTrue(path.exists(), f"{path} is missing: run python3 tools/gltfgen/canvas_fixtures.py")
            self.assertEqual(path.read_bytes(), data,
                             f"{name} is out of date with voxmesh: run python3 tools/gltfgen/canvas_fixtures.py")

    def test_cases_cover_merging_shading_and_regions(self) -> None:
        doc = json.loads(build()["canvas_mesh.json"])
        names = [c["name"] for c in doc["cases"]]
        self.assertEqual(names, ["single", "hut", "slab", "noise"])
        single = doc["cases"][0]
        self.assertEqual(len(single["triangles"]), 10)  # 5 faces: the bottom one is hidden
        slab = doc["cases"][2]
        self.assertGreater(slab["size"][0], doc["block"])  # spans two mesh regions
        for case in doc["cases"]:
            self.assertLessEqual(case["size"][1], doc["block"])


if __name__ == "__main__":
    unittest.main()
