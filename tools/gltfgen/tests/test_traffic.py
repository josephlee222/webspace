"""Traffic lanes (0.4.0 M24-B): small voxel models the app moves along a
path from the shared clock. The scene writes a node per lane with
ws:traffic extras and a child per model; voxel sources save and build them.
Run: python tools/build.py test py"""

from __future__ import annotations

import io
import json
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

from spacegen import TRAFFIC_EXTRA, TRAFFIC_HIDE, SpaceScene, traffic_problem, write_space
from voxel import Palette, VoxelGrid
from voxspace import VoxSpaceError, build, check, export_scene, load

PATH = [[0, 1, 0], [20, 1, 0], [20, 1, 20]]


def car(colour: str = "#ff3060", length: float = 1.0) -> VoxelGrid:
    """A small car whose point (0, 0, 0) rides the path, front at -Z."""
    p = Palette()
    p.add("body", colour)
    g = VoxelGrid((-0.5, 0, -length / 2), (0.5, 0.5, length / 2), 0.25, p)
    g.box((-0.5, 0, -length / 2), (0.5, 0.5, length / 2), "body")
    return g


def town(**lane) -> SpaceScene:
    s = SpaceScene("town", {})
    p = Palette()
    p.add("road", "#303038")
    g = VoxelGrid((-2, 0, -2), (22, 0.5, 22), 0.5, p)
    g.box((-2, 0, -2), (22, 0.5, 22), "road")
    s.add_voxels("road", g)
    s.col_box("ground", (10, 0.25, 10), (24, 0.5, 24))
    s.spawn("start", "Start", (0, 0.5, 0))
    s.traffic(**{"name": "ring", "path": PATH, "models": {"cab": car(), "van": car("#30c0ff", 1.5)},
                 "speed": 12.0, "count": 30, **lane})
    s.build = lambda: None
    return s


def quiet(fn, *args, **kwargs):
    with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()) as err:
        return fn(*args, **kwargs), err.getvalue()


def glb_json(data: bytes) -> dict:
    n = int.from_bytes(data[12:16], "little")
    return json.loads(data[20:20 + n])


class TrafficProblem(unittest.TestCase):
    def test_good(self) -> None:
        self.assertEqual(traffic_problem("ring", PATH, 12, 30, True, 2), "")
        self.assertEqual(traffic_problem("shuttle", [[0, 0, 0], [5, 0, 0]], 0.5, 1, False, 1), "")

    def test_refused(self) -> None:
        cases = [
            (("a b", PATH, 12, 3, True, 1), "letters"),
            (("a", [[0, 0, 0]], 12, 3, True, 1), "2 to 64 points"),
            (("a", [[0, 0, 0], [1, 0]], 12, 3, True, 1), "2 to 64 points"),
            (("a", [[0, 0, 0], [0, 0, 0]], 12, 3, False, 1), "the same"),
            (("a", [[0, 0, 0], [1, 0, 0], [0, 0, 0]], 12, 3, True, 1), "the same"),
            (("a", PATH, 0.1, 3, True, 1), "speed"),
            (("a", PATH, True, 3, True, 1), "speed"),
            (("a", PATH, 12, 0, True, 1), "count"),
            (("a", PATH, 12, 2.5, True, 1), "count"),
            (("a", PATH, 12, 3, "yes", 1), "loop"),
            (("a", PATH, 12, 3, True, 5), "models"),
            (("a", [[0, 0, 0]] * 65, 12, 3, True, 1), "2 to 64 points"),
        ]
        for args, want in cases:
            with self.subTest(want=want):
                self.assertIn(want, traffic_problem(*args))


class WriteSpace(unittest.TestCase):
    def test_lane_nodes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            s = town()
            code, err = quiet(write_space, s, folder, {"title": "Town"}, (1, 10_000))
            self.assertEqual(code, 0, err)
            doc = glb_json((folder / "scene.glb").read_bytes())
            lane = next(n for n in doc["nodes"] if n["name"] == "traffic_ring")
            self.assertEqual(lane["extras"][TRAFFIC_EXTRA],
                             {"path": [[0.0, 1.0, 0.0], [20.0, 1.0, 0.0], [20.0, 1.0, 20.0]], "loop": True,
                              "speed": 12.0, "count": 30})
            models = [doc["nodes"][i] for i in lane["children"]]
            self.assertEqual([m["name"] for m in models], ["traffic_ring_cab", "traffic_ring_van"])
            for m in models:
                # Older apps hide the cars: shown only within a centimetre.
                self.assertEqual(m["extras"], {"ws:visible_until": TRAFFIC_HIDE})
                self.assertEqual(len(m["children"]), 1, "one mesh per model")
                self.assertNotIn("translation", m)

    def test_model_budget(self) -> None:
        p = Palette()
        p.add("body", "#ffffff")
        g = VoxelGrid((0, 0, 0), (8, 8, 8), 0.25, p)
        for x in range(16):  # a checkerboard of cubes: thousands of faces
            for z in range(16):
                if (x + z) % 2 == 0:
                    g.box((x * 0.5, 0, z * 0.5), (x * 0.5 + 0.25, 4, z * 0.5 + 0.25), "body")
        s = town(models={"bus": g})
        with tempfile.TemporaryDirectory() as tmp:
            code, out = quiet(write_space, s, Path(tmp), {"title": "Town"}, (1, 1_000_000))
        self.assertEqual(code, 1)

    def test_scene_refusals(self) -> None:
        s = town()
        with self.assertRaisesRegex(ValueError, "used once"):
            s.traffic("ring", PATH, {"cab": car()}, 10, 4)
        with self.assertRaisesRegex(ValueError, "speed"):
            s.traffic("fast", PATH, {"cab": car()}, 200, 4)


class Source(unittest.TestCase):
    def test_round_trip(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            a, b = Path(tmp) / "a", Path(tmp) / "b"
            s = town(loop=False)
            quiet(write_space, s, a, {"title": "Town"}, (1, 10_000))
            notes = export_scene(s, {"title": "Town"}, b)
            self.assertEqual(notes, [])
            doc = load(b)
            lane = doc["traffic"][0]
            self.assertEqual((lane["name"], lane["speed"], lane["count"], lane["loop"]), ("ring", 12.0, 30, False))
            self.assertEqual([m["file"] for m in lane["models"]], ["traffic/ring/cab.vox", "traffic/ring/van.vox"])
            code, err = quiet(build, b)
            self.assertEqual(code, 0, err)
            built = glb_json((b / "scene.glb").read_bytes())
            lane_node = next(n for n in built["nodes"] if n["name"] == "traffic_ring")
            self.assertFalse(lane_node["extras"][TRAFFIC_EXTRA]["loop"])

    def test_check_refusals(self) -> None:
        base = {"format": "webspace-voxspace", "version": 9,
                "layers": [{"name": "g", "file": "voxels/g.vox", "voxel": 0.5,
                            "bounds": {"lo": [0, 0, 0], "hi": [1, 1, 1]}}]}
        model = {"name": "cab", "file": "traffic/ring/cab.vox", "voxel": 0.25,
                 "bounds": {"lo": [0, 0, 0], "hi": [1, 1, 1]}}
        lane = {"name": "ring", "path": PATH, "speed": 10, "count": 4, "models": [model]}
        check({**base, "traffic": [lane]})
        cases = [
            ({**base, "version": 8, "traffic": [lane]}, "version 9"),
            ({**base, "traffic": [{**lane, "colour": 1}]}, "unknown key"),
            ({**base, "traffic": [{**lane, "count": 0}]}, "count"),
            ({**base, "traffic": [lane, lane]}, "used twice"),
            ({**base, "traffic": [{**lane, "models": [{**model, "collide": "auto"}]}]}, "never collides"),
            ({**base, "traffic": [{**lane, "models": [model, model]}]}, "used twice"),
            ({**base, "traffic": {"ring": lane}}, "must be a list"),
        ]
        for doc, want in cases:
            with self.subTest(want=want):
                with self.assertRaisesRegex(VoxSpaceError, want):
                    check(doc)


if __name__ == "__main__":
    unittest.main()
