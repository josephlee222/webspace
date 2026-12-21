"""The in-app editor's stamps (0.4.0 M23-C) are current and valid.
Run: python tools/build.py test py"""

from __future__ import annotations

import json
import unittest

import contract
from stamps import CATEGORIES, FORMAT, OUT, RECIPES, build, pictures


class StampsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.files = build()

    def test_committed_stamps_are_current(self) -> None:
        for rel, data in self.files.items():
            path = OUT / rel
            self.assertTrue(path.exists(), f"{path} is missing: run python3 tools/gltfgen/stamps.py")
            self.assertEqual(path.read_bytes(), data, f"{rel} is out of date: run python3 tools/gltfgen/stamps.py")
        committed = sorted(p.relative_to(OUT).as_posix() for p in OUT.rglob("*")
                           if p.is_file() and p.suffix != ".import")
        self.assertEqual(committed, sorted([*self.files, *(f"thumbs/{name}.png" for name in RECIPES)]))

    def test_stamp_pictures_are_current(self) -> None:
        self.assertEqual(pictures(check=True), 0, "run python3 tools/gltfgen/stamps.py")

    def test_catalog_lists_every_stamp(self) -> None:
        catalog = json.loads(self.files["stamps.json"])
        self.assertEqual(catalog["format"], FORMAT)
        self.assertEqual([c["name"] for c in catalog["categories"]], list(CATEGORIES))
        names = [s["name"] for s in catalog["stamps"]]
        self.assertEqual(sorted(names), sorted(RECIPES))
        self.assertGreaterEqual(len(names), 40)
        for entry in catalog["stamps"]:
            self.assertIn(entry["category"], CATEGORIES)
            self.assertIn(entry["voxel"], (0.125, 0.25, 0.5))
            self.assertLessEqual(max(entry["size"]), contract.MAX_CANVAS_SIDE)
            self.assertRegex(entry["name"], r"^[a-z][a-z0-9_]*$")
            for kind in entry.get("kinds", {}).values():
                self.assertIn(kind, ("glow", "water"))

    def test_stamps_stay_small_to_bundle(self) -> None:
        total = sum(len(d) for d in self.files.values()) + sum(p.stat().st_size for p in (OUT / "thumbs").glob("*.png"))
        self.assertLess(total, 768 * 1024)


if __name__ == "__main__":
    unittest.main()
