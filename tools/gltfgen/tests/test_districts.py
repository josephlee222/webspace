"""Districts (0.4.0 M24-A): parts of a big space streamed on their own.
write_space builds them (in parallel) into districts/<id>.glb and manifest
chunks with radii and covers; voxel sources save and build them.
Run: python tools/build.py test py"""

from __future__ import annotations

import functools
import io
import json
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

import district_fixtures
from spacegen import SpaceScene, build_districts, check_districts, write_space
from voxel import Palette, VoxelGrid
from voxspace import VoxSpaceError, build, district_doc, export_scene, load


class Block(SpaceScene):
    """A district: one block of cubes and a collider at x."""

    def __init__(self, x: float, logic: bool = False) -> None:
        super().__init__(f"block {x}", {})
        self.x, self.with_logic = x, logic

    def build(self) -> None:
        p = Palette()
        p.add("stone", "#a0a0a0")
        g = VoxelGrid((self.x, 0, 0), (self.x + 4, 4, 4), 0.5, p)
        g.box((self.x, 0, 0), (self.x + 4, 3, 4), "stone")
        self.add_voxels("block", g)
        self.col_box("block", (self.x + 2, 1.5, 2), (4, 3, 4))
        if self.with_logic:
            self.zone("inside", (self.x, 0, 0), (self.x + 4, 3, 4))


def base(*districts) -> SpaceScene:
    s = SpaceScene("town", {})
    p = Palette()
    p.add("pad", "#ffffff")
    g = VoxelGrid((-1, 0, -1), (1, 0.5, 1), 0.5, p)
    g.box((-1, 0, -1), (1, 0.5, 1), "pad")
    s.add_voxels("pad", g)
    s.col_box("ground", (0, -0.5, 0), (8, 1, 8))
    s.spawn("start", "Start", (0, 0.5, 0))
    for args, kwargs in districts:
        s.district(*args, **kwargs)
    return s


def glb_parts(data: bytes) -> tuple[dict, bytes]:
    """A .glb's JSON (without the generator, which names the builder) and its binary chunk."""
    n = int.from_bytes(data[12:16], "little")
    doc = json.loads(data[20:20 + n])
    doc["asset"].pop("generator", None)
    return doc, data[20 + n:]


def quiet(fn, *args, **kwargs):
    with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()) as err:
        return fn(*args, **kwargs), err.getvalue()


class CheckDistricts(unittest.TestCase):
    def test_good(self) -> None:
        self.assertEqual(check_districts([{"id": "mid", "load": 350, "free": 420},
                                          {"id": "near", "load": 60, "covers": ["mid"]}]), [])

    def test_refused(self) -> None:
        cases = [
            ([{"id": "a b"}], "letters"),
            ([{"id": "a"}, {"id": "a"}], "twice"),
            ([{"id": "a", "load": 0}], "load must be"),
            ([{"id": "a", "free": True}], "free must be"),
            ([{"id": "a", "load": 100, "free": 50}], "at least load"),
            ([{"id": "a", "covers": ["a"]}], "covers itself"),
            ([{"id": "a", "covers": ["b", "b"]}, {"id": "b"}], "twice"),
            ([{"id": "a", "covers": ["ghost"]}], "unknown district 'ghost'"),
            ([{"id": "a", "covers": ["b"]}, {"id": "b", "covers": ["c"]}, {"id": "c", "covers": ["a"]}], "loop"),
        ]
        for districts, want in cases:
            with self.subTest(want=want):
                problems = check_districts(districts)
                self.assertTrue(problems and want in problems[0], problems)

    def test_long_chain(self) -> None:
        chain = [{"id": f"d{i}", "covers": [f"d{i - 1}"] if i else []} for i in range(3000)]
        self.assertEqual(check_districts(chain), [])


class WriteSpace(unittest.TestCase):
    def test_districts_become_chunks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            s = base(((("mid", functools.partial(Block, 10.0)), {"load": 350, "free": 420})),
                     ((("near", functools.partial(Block, 10.0)), {"load": 60, "covers": ["mid"]})))
            s.build = lambda: None
            code, err = quiet(write_space, s, folder, {"title": "Town"}, (1, 1000))
            self.assertEqual(code, 0, err)
            m = json.loads((folder / "space.json").read_text())
            self.assertEqual([c["id"] for c in m["chunks"]], ["mid", "near"])
            near = m["chunks"][1]
            self.assertEqual(near["url"], "districts/near.glb")
            self.assertEqual((near["load"], near["covers"]), (60.0, ["mid"]))
            self.assertNotIn("free", near, "the app defaults it")
            self.assertEqual(near["bounds"], [[10.0, 0.0, 0.0], [14.0, 3.0, 4.0]])
            self.assertEqual(near["bytes"], (folder / "districts" / "near.glb").stat().st_size)
            # The edge walls go round the districts' colliders, not just the base's.
            self.assertEqual(s.edge_boxes[0], ([10.0, 0.0, 0.0], [14.0, 3.0, 4.0]))
            east = next(w for w in s.edge_walls() if w["name"] == "east")
            self.assertGreater(east["t"][0], 14.0)
            # A district removed since the last build loses its file.
            s.districts.pop(0)
            s.districts[0]["covers"] = []
            code, err = quiet(write_space, s, folder, {"title": "Town"}, (1, 1000))
            self.assertEqual(code, 0, err)
            self.assertFalse((folder / "districts" / "mid.glb").exists())

    def test_parallel_builds_the_same_bytes(self) -> None:
        districts = [{"id": f"t{i}", "make": functools.partial(district_fixtures.TileScene, i, 0, 2.0), "tri_max": 10_000}
                     for i in range(3)]
        serial, _ = quiet(build_districts, districts, "test", jobs=1)
        parallel, _ = quiet(build_districts, districts, "test", jobs=3)
        self.assertEqual([r["glb"] for r in serial], [r["glb"] for r in parallel])
        self.assertTrue(all(r["glb"] for r in serial))

    def test_a_make_that_does_not_pickle_builds_here(self) -> None:
        districts = [{"id": f"b{x:g}", "make": lambda x=x: Block(x), "tri_max": 1000} for x in (0.0, 8.0)]
        results, _ = quiet(build_districts, districts, "test", jobs=2)
        self.assertTrue(all(r["glb"] and not r["problems"] for r in results))

    def test_refusals(self) -> None:
        cases = [
            (base((("a", functools.partial(Block, 0.0, True)), {})), "a district holds only world"),
            (base((("a", functools.partial(Block, 0.0)), {"covers": ["b"]})), "unknown district 'b'"),
            (base((("a", functools.partial(Block, 0.0)), {"tri_max": 5})), "outside the 1-5 budget"),
        ]
        for scene, want in cases:
            with self.subTest(want=want), tempfile.TemporaryDirectory() as tmp:
                code, err = quiet(write_space, scene, Path(tmp), {}, (1, 1000))
                self.assertEqual(code, 1)
                self.assertIn(want, err)
        with tempfile.TemporaryDirectory() as tmp:
            scene = base((("a", functools.partial(Block, 0.0)), {}))
            code, err = quiet(write_space, scene, Path(tmp), {"chunks": []}, (1, 1000))
            self.assertIn("not both", err)


class Sources(unittest.TestCase):
    def test_export_and_build_give_the_same_districts(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gen, src = Path(tmp) / "gen", Path(tmp) / "src"
            s = base(((("mid", functools.partial(Block, 10.0)), {"load": 350, "free": 420})),
                     ((("near", functools.partial(Block, 10.0)), {"load": 60, "covers": ["mid"]})))
            code, err = quiet(write_space, s, gen, {"title": "Town", "spawn": "start"}, (1, 1000))
            self.assertEqual(code, 0, err)
            quiet(export_scene, s, {"title": "Town", "spawn": "start"}, src)
            doc = load(src)
            self.assertEqual(doc["districts"], [
                {"id": "mid", "folder": "districts/mid", "load": 350.0, "free": 420.0},
                {"id": "near", "folder": "districts/near", "load": 60.0, "covers": ["mid"]}])
            self.assertEqual(sorted(district_doc(src / "districts" / "near")),
                             ["budget", "colliders", "format", "layers", "version"])
            code, err = quiet(build, src)
            self.assertEqual(code, 0, err)
            for name in ("mid", "near"):
                self.assertEqual(glb_parts((src / "districts" / f"{name}.glb").read_bytes()),
                                 glb_parts((gen / "districts" / f"{name}.glb").read_bytes()), name)
            chunks = [json.loads((f / "space.json").read_text())["chunks"] for f in (gen, src)]
            for c in chunks[0] + chunks[1]:
                del c["sha256"], c["bytes"]
            self.assertEqual(chunks[0], chunks[1])

    def test_a_district_source_holds_only_world(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp)
            s = base(((("near", functools.partial(Block, 10.0)), {})))
            quiet(export_scene, s, {"title": "Town"}, src)
            path = src / "districts" / "near" / "voxspace.json"
            doc = json.loads(path.read_text())
            doc["spawns"] = [{"name": "x", "position": [0, 0, 0]}]
            path.write_text(json.dumps(doc))
            with self.assertRaisesRegex(VoxSpaceError, "spawns belongs in the base"):
                district_doc(src / "districts" / "near")
            code, err = quiet(build, src)
            self.assertEqual(code, 1)
            self.assertIn("spawns belongs in the base", err)


if __name__ == "__main__":
    unittest.main()
