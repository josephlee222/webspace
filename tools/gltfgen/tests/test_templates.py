"""The in-app editor's start templates are current and valid.
Run: python tools/build.py test py"""

from __future__ import annotations

import json
import tempfile
import unittest
import zlib
from pathlib import Path

from spacegen import wsd
from templates import BLANK, INDEX, NAMES, OUT, STARTERS, THUMBS, build, pictures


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
        self.assertEqual(pictures(check=True), 0, "run python3 tools/gltfgen/templates.py")

    def test_templates_build(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            for name in NAMES:
                self.assertEqual(wsd("build", "--out", Path(tmp) / name, OUT / name), 0, name)

    def test_every_template_starts_as_my_space(self) -> None:
        files = build()
        for name in NAMES:
            doc = json.loads(files[f"{name}/voxspace.json"])
            self.assertEqual(doc["manifest"]["title"], "My space")
            self.assertEqual(doc["manifest"]["spawn"], "start")
            for layer in doc["layers"]:
                self.assertIn(f"{name}/{layer['file']}", files)

    def test_layers_follow_the_editor_defaults(self) -> None:
        files = build()
        for name in NAMES:
            if name == "garden":
                continue  # the first starter keeps its world and foliage layers
            doc = json.loads(files[f"{name}/voxspace.json"])
            if name in BLANK:
                self.assertEqual(doc["budget"]["triangles"], 60_000)
            layers = {layer["name"]: layer for layer in doc["layers"]}
            self.assertEqual(layers["ground"]["voxel"], 0.25)
            self.assertEqual(layers["ground"]["collide"], "auto")
            if "details" in layers:
                self.assertEqual(layers["details"]["voxel"], 0.125)
            for soft in {"foliage", "plants"} & set(layers):
                self.assertEqual(layers[soft]["collide"], "none")

    def test_new_space_can_say_what_each_one_is(self) -> None:
        entries = json.loads(build()[INDEX])["templates"]
        self.assertEqual([t["name"] for t in entries], list(NAMES))
        for t in entries:
            self.assertLessEqual(len(t["line"]), 32, t["name"])  # one or two lines under a phone's tile
            if t["name"] in BLANK:
                continue
            self.assertIn(t["kind"], ("game", "place"))
            self.assertEqual(len(t["yours"]), 3, t["name"])
            self.assertTrue((THUMBS / f"{t['name']}.webp").exists(), f"run python3 tools/build.py template-pictures {t['name']}")
        self.assertEqual(sum(t["kind"] == "game" for t in entries), 4)
        self.assertEqual(sum(t["kind"] == "place" for t in entries), len(STARTERS) - 4)

    def test_templates_stay_small_to_bundle(self) -> None:
        self.assertLess(sum(len(zlib.compress(d)) for d in build().values()), 2 * 1024 * 1024)


if __name__ == "__main__":
    unittest.main()
