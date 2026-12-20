"""The editor core's fixtures (0.4.0 M23-A) match the voxel kit.
Run: python tools/build.py test py"""

from __future__ import annotations

import json
import unittest

from voxedit_fixtures import OUT, build


class VoxeditFixturesTest(unittest.TestCase):
    def test_committed_fixtures_are_current(self) -> None:
        files = build()
        for name, data in files.items():
            path = OUT / name
            self.assertTrue(path.exists(), f"{path} is missing: run python3 tools/gltfgen/voxedit_fixtures.py")
            self.assertEqual(path.read_bytes(), data,
                             f"{name} is out of date with voxspace.py: run python3 tools/gltfgen/voxedit_fixtures.py")
        committed = sorted(p.relative_to(OUT).as_posix() for p in OUT.rglob("*") if p.is_file())
        self.assertEqual(committed, sorted(files))

    def test_wide_layers_need_several_models(self) -> None:
        doc = json.loads(build()["wide/voxspace.json"])
        ground = doc["layers"][0]
        span = [ground["bounds"]["hi"][k] - ground["bounds"]["lo"][k] for k in range(3)]
        self.assertGreater(span[0] / ground["voxel"], 256)
        self.assertGreater(span[2] / ground["voxel"], 256)
        self.assertIn("origin", ground)  # off the origin's lattice
        self.assertEqual(sorted(ground["materials"]), ["glow", "water"])


if __name__ == "__main__":
    unittest.main()
