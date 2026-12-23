"""Voxel space sources (voxspace.py): what the kit writes for `wsd build`
(.vox layers, auto colliders, voxspace.json, districts, traffic) and the
starter template. The builder's own tests are in server/internal/voxbuild.
Run: python tools/build.py test py"""

from __future__ import annotations

import functools
import json
import tempfile
import unittest
from pathlib import Path

import numpy as np

from gltfgen import wedge_hull
from pictures import png
from spacegen import SpaceScene, build_space, wsd
from vox_import import read_vox
from voxel import Palette, VoxelGrid
from voxspace import (SOURCE, VoxSpaceError, add_auto_colliders, auto_boxes, dumps, export_scene, grid_to_vox,
                      layer_origin, new_space, write_vox_world)

ROOT = Path(__file__).resolve().parents[3]


def palette() -> Palette:
    p = Palette()
    p.add("stone", "#c0c0c0")
    p.add("grass", "#6a8f5a")
    p.add("water", "#3a7bd5", "water")
    p.add("lamp", "#ffe0a0", "glow", light={"range": 5.0, "night_only": True})
    p.add("stream", "#4a8be5", "water", flow=(0.0, -1.5))
    return p


def export(scene: SpaceScene, manifest: dict, folder: Path, **more) -> dict:
    """Saves the scene as a source and returns its voxspace.json."""
    export_scene(scene, manifest, folder, **more)
    text = (folder / SOURCE).read_text(encoding="utf-8")
    doc = json.loads(text)
    assert dumps(doc) == text, "load and save is byte-identical"
    return doc


class VoxWorldTest(unittest.TestCase):
    def test_big_layers_split_into_models(self):
        rng = np.random.default_rng(1)
        cubes = (rng.integers(0, 4, (300, 20, 270)) * (rng.random((300, 20, 270)) < 0.01)).astype(np.uint8)
        data = write_vox_world(cubes, (-7, 3, -40), [(10, 20, 30, 255)] * 255)
        models = read_vox(data)
        self.assertGreater(len(models), 1, "more than 256 a side needs several models")
        self.assertEqual(sum(len(m.cubes) for m in models), np.count_nonzero(cubes))
        self.assertLessEqual(max(max(m.size) for m in models), 256)
        self.assertEqual(models[0].palette[0], (10, 20, 30, 255))

    def test_editor_axes(self):
        # File X = x, Y = -z - 1, Z = y: two cubes that tell the axes apart.
        g = VoxelGrid((0, 0, 0), (1, 1, 1), 0.25, palette())
        g.box((0.75, 0, 0), (1, 0.25, 0.25), "stone")
        g.box((0, 0.5, 0.75), (0.25, 0.75, 1), "grass")
        model, = read_vox(grid_to_vox(g, (0, 0, 0)))
        self.assertEqual(model.size, (4, 4, 3))
        self.assertEqual(sorted(model.cubes.tolist()), [[0, 0, 2, 2], [3, 3, 0, 1]])

    def test_a_layer_off_the_lattice_gets_an_origin(self):
        self.assertEqual(layer_origin((-3.0, -0.25, -2.375), 0.25), (0.0, 0.0, 0.125))


class AutoBoxesTest(unittest.TestCase):
    def test_boxes_cover_exactly_without_overlap(self):
        rng = np.random.default_rng(7)
        occ = rng.random((14, 9, 11)) < 0.4
        occ[:, 0, :] = True  # a floor
        boxes = auto_boxes(occ)
        cover = np.zeros(occ.shape, np.int32)
        for a, b in boxes:
            cover[a[0]:b[0], a[1]:b[1], a[2]:b[2]] += 1
        np.testing.assert_array_equal(cover, occ.astype(np.int32))

    def test_a_floor_is_one_box(self):
        occ = np.zeros((40, 6, 30), bool)
        occ[:, 0, :] = True
        self.assertEqual(auto_boxes(occ), [((0, 0, 0), (40, 1, 30))])

    def test_water_is_not_solid(self):
        g = VoxelGrid((0, -0.25, 0), (2, 1, 2), 0.25, palette())
        g.box((0, -0.25, 0), (2, 0, 2), "water")
        g.box((0, 0, 0), (0.5, 0.5, 0.5), "stone")
        src = SpaceScene("t")
        self.assertEqual(add_auto_colliders(src, "w", g), 1)
        self.assertEqual(src.colliders[0]["shape"]["box"]["size"], [0.5, 0.5, 0.5])


def small_scene() -> tuple[SpaceScene, dict]:
    """A scene with every kind of thing a source holds."""
    pal = palette()
    g = VoxelGrid((-4, -0.25, -4.125), (4, 3, 4), 0.25, pal)
    g.box((-4, -0.25, -4.125), (4, 0, 4), "grass")
    g.box((-1, 0, -1), (1, 2, 1), "stone")
    g.cylinder((2.5, -0.25, 2.5), 1.0, 0.25, "water")
    g.box((-0.25, 2, -0.25), (0.25, 2.25, 0.25), "lamp")
    g.box((-3.5, -0.25, 1), (-3, 0, 3), "stream")
    s = SpaceScene("small")
    s.light("spot", (0, 2.5, 2), type="spot", yaw=180.0, pitch=-60.0, color="#ffe8c0", shadow=True)
    s.add_voxels("world", g)
    s.add_voxels("far", g.downsampled(2), visible_from=30.0)
    s.col_box("block", (0, 1, 0), (2, 2, 2), yaw=15.0)
    s.col_cyl("post", (3, 0, -3), 0.25, 2.0)
    s.col_sphere("ball", (-3, 1, 3), 0.5)
    s.col_hull("ramp", (-3, 0, -3), wedge_hull(1.0, 1.0, 2.0), yaw=90.0)
    s.spawn("start", "Start", (0, 0, 3), yaw=180.0)
    s.link("door", "../plaza#lobby", (0, 0, -3.5), title="Plaza", size=(1.2, 2.0, 0.4))
    s.view("look", (0, 1.7, 3.5), (0, 1, 0))
    # Space logic: a prop the logic moves, a zone, a button.
    button = VoxelGrid((-0.25, 0, -0.25), (0.25, 0.5, 0.25), 0.125, pal)
    button.box((-0.25, 0, -0.25), (0.25, 0.25, 0.25), "stone")
    button.cylinder((0, 0.25, 0), 0.25, 0.125, "lamp")
    s.add_prop("Button", button, (2, 0, -1), collide="auto")
    s.zone("pad", (-1, 0, 2), (1, 2, 4))
    s.interactable("press", (2, 0.5, -1), 2.0, "Press", ["Button"])
    s.pane("board", (0, 1.5, -3.9), (2, 1.125), pitch=5.0)
    s.logic = {"things": {"button": {"nodes": ["Button"]}}, "sounds": {"click": {"file": "sounds/click.wav"}},
               "panes": {"board": {"document": "panes/board.json", "focus": 2}},
               "portals": {"door": {"node": "door"}}}
    s.npc("pip", (1.5, 0, 2.5), 180.0, title="Pip", avatar="builtin:bo", prompt="Talk", notice=4.0,
          look_at_players=True)
    s.npc("hen", (-2, 0, 2), avatar="builtin:bo", speed=1.0)
    s.nav = "auto"
    # A prop set (two models, on a grid) and HUD stats.
    soil = VoxelGrid((-0.5, 0, -0.5), (0.5, 0.25, 0.5), 0.125, pal)
    soil.box((-0.5, 0, -0.5), (0.5, 0.125, 0.5), "stone")
    sign = VoxelGrid((-0.125, 0, -0.125), (0.125, 0.75, 0.125), 0.125, pal)
    sign.box((-0.125, 0, -0.125), (0.125, 0.75, 0.125), "lamp")
    s.prop_set("plots", {"soil": soil, "sign": sign}, grid={"at": (-2, 0, -2), "columns": 3, "rows": 2, "step": (1.5, 1.5)},
               initial="sign", prompts={"sign": "Buy"}, labels=["For sale"])
    s.logic["hud"] = [{"icon": "coins", "label": "coins", "value": "me.coins"}]
    s.logic["min_app"] = "0.3.0"
    # A build canvas with a named palette, starting blocks and a blueprint
    # beside it (blueprints/ is read by the server and the app).
    s.logic["palettes"] = {"build": ["#c0c0c0", "#6a8f5a", "#ffe0a0"]}
    s.canvas("bench", (1, 0, -3), (8, 6, 8), 0.125, "build", yaw=90, initial="canvases/bench.vox",
             builders="everyone", prompt="Build", range_m=3)
    blocks = np.zeros((8, 8, 6), np.uint8)  # a .vox file's z is up
    blocks[:, :, 0] = 1
    hut = write_vox_world(blocks, (0, 0, 0), [(192, 192, 192, 255)] * 255)
    s.logic_files = {"logic/rules.json": b'{"format": "webspace-rules/1"}\n', "sounds/click.wav": b"RIFF0000WAVE",
                     "panes/board.json": b'{"format": "webspace-pane/1", "blocks": [{"heading": "Hi"}]}\n',
                     "canvases/bench.vox": hut, "blueprints/hut.vox": hut}
    return s, {"title": "Small", "description": "test", "spawn": "start", "environment": {"gravity": -9.81}}


class ExportTest(unittest.TestCase):
    def test_what_a_source_holds(self):
        scene, manifest = small_scene()
        scene.seat("bench_a", (1.0, 0.5, 2.0), 90.0, height=0.5)
        scene.seat("stool", (-1.0, 0.45, 0.0))
        scene.edges = "open"
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "small"
            doc = export(scene, manifest, folder)
            self.assertEqual(doc["props"][0]["file"], "props/Button.vox")
            self.assertEqual(doc["panes"], [{"name": "board", "position": [0, 1.5, -3.9], "size": [2, 1.125],
                                             "pitch": 5}])
            self.assertEqual(doc["canvases"], [{"name": "bench", "position": [1, 0, -3], "yaw": 90, "size": [8, 6, 8],
                                                "voxel": 0.125, "palette": "build", "builders": "everyone",
                                                "prompt": "Build", "range": 3, "initial": "canvases/bench.vox"}])
            self.assertEqual(doc["logic"]["palettes"], {"build": ["#c0c0c0", "#6a8f5a", "#ffe0a0"]})
            self.assertEqual(doc["seats"], [{"name": "bench_a", "position": [1, 0.5, 2], "yaw": 90, "height": 0.5},
                                            {"name": "stool", "position": [-1, 0.45, 0]}])
            self.assertEqual(doc["edges"], "open")
            self.assertEqual(doc["lights"][0], {"name": "spot", "type": "spot", "position": [0, 2.5, 2], "yaw": 180,
                                                "pitch": -60, "color": "#ffe8c0", "shadow": True})
            glow = doc["layers"][0]["materials"]["glow"]
            self.assertEqual(glow, [{"index": 4, "light": {"range": 5.0, "night_only": True}}])
            self.assertEqual(doc["layers"][0]["materials"]["water"], [3, {"index": 5, "flow": [0, -1.5]}])
            for name, data in scene.logic_files.items():
                self.assertEqual((folder / name).read_bytes(), data, name)

    def test_pictures_hang_built_in_ones_and_files(self):
        scene, manifest = small_scene()
        with tempfile.TemporaryDirectory() as tmp:
            photo = Path(tmp) / "cat.png"
            photo.write_bytes(png(np.zeros((4, 6, 3), dtype=np.uint8)))
            scene.picture("hall", "builtin:hills", (0.0, 1.0, -3.9), 2.0, frame="#6e4c35")
            scene.picture("cat", photo, (3.9, 1.0, 0.0), 1.5, yaw=-90.0, lit=True)
            folder = Path(tmp) / "small"
            doc = export(scene, manifest, folder)
            self.assertEqual(doc["version"], 10)
            self.assertEqual(doc["pictures"], [
                {"name": "hall", "file": "builtin:hills", "size": 2, "frame": "#6e4c35", "position": [0, 1, -3.9]},
                {"name": "cat", "file": "pictures/cat.png", "size": 1.5, "lit": True, "position": [3.9, 1, 0], "yaw": -90}])
            self.assertEqual((folder / "pictures/cat.png").read_bytes(), photo.read_bytes())
            self.assertEqual(wsd("build", str(folder)), 0)

    def test_credits_are_kept(self):
        scene, manifest = small_scene()
        scene.credits = [{"title": "Pond garden", "by": "Ada", "address": "make.example.org/garden"}]
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "small"
            doc = export(scene, manifest, folder)
            self.assertEqual(doc["version"], 10)
            self.assertEqual(doc["credits"], scene.credits)
            self.assertEqual(wsd("build", str(folder)), 0)
            self.assertEqual(json.loads((folder / "space.json").read_text(encoding="utf-8"))["credits"], scene.credits)

    def test_neon_is_written_as_it_was_given(self):
        neon = {"strength": 2.5, "spill": {"radius": 3, "strength": 1}, "anim": "pulse"}
        pal = Palette()
        pal.add("pink", "#ff2bd6", "glow", neon=neon)
        g = VoxelGrid((0, 0, 0), (1, 1, 1), 0.25, pal)
        g.box((0, 0, 0), (1, 1, 1), "pink")
        scene = SpaceScene("neon")
        scene.add_voxels("sign", g)
        with tempfile.TemporaryDirectory() as tmp:
            doc = export(scene, {"title": "Neon"}, Path(tmp) / "neon")
        self.assertEqual(doc["layers"][0]["materials"]["glow"], [{"index": 1, **neon}])

    def test_wsd_builds_it(self):
        scene, manifest = small_scene()
        with tempfile.TemporaryDirectory() as tmp:
            folder, kept = Path(tmp) / "small", Path(tmp) / "source"
            self.assertEqual(build_space(scene, folder, manifest, 160_000, export=kept), 0)
            space = json.loads((folder / "space.json").read_text(encoding="utf-8"))
            self.assertEqual((space["title"], space["logic"], space["scene"]["url"]),
                             ("Small", "logic.json", "scene.glb"))
            logic = json.loads((folder / "logic.json").read_text(encoding="utf-8"))
            for section, names in (("interactables", ["press"]), ("zones", ["pad"]), ("panes", ["board"]),
                                   ("npcs", ["pip", "hen"]), ("sets", ["plots"]), ("canvases", ["bench"])):
                self.assertEqual(list(logic[section]), names, section)
            self.assertTrue((folder / "sets" / "plots" / "sign.glb").exists())
            self.assertFalse((folder / SOURCE).exists(), "the source is not served")
            self.assertEqual(build_space(scene, folder, manifest, 160_000, check=True), 0, "right after a build")
            self.assertEqual(build_space(scene, folder, {**manifest, "title": "Big"}, 160_000, check=True), 1,
                             "the committed files are out of date")
            # The kept source builds the same space by itself.
            again = Path(tmp) / "again" / "small"
            self.assertEqual(wsd("build", "--out", again, kept), 0)
            self.assertEqual((again / "logic.json").read_bytes(), (folder / "logic.json").read_bytes())

    def test_round_zones_touch_and_a_game(self):
        plain, manifest = small_scene()
        scene, _ = small_scene()
        scene.zone("ring", (-3, 0, -3), (-1, 2, -1), drum=True)
        coin = VoxelGrid((-0.25, 0, -0.25), (0.25, 0.5, 0.25), 0.125, palette())
        coin.box((-0.125, 0, -0.125), (0.125, 0.25, 0.125), "lamp")
        scene.prop_set("coins", {"coin": coin}, positions=[(2, 0, 2)], initial="coin", touch=0.9)
        scene.logic["game"] = {"title": "Coin rush"}
        with tempfile.TemporaryDirectory() as tmp:
            folder, kept = Path(tmp) / "small", Path(tmp) / "source"
            self.assertEqual(export(plain, manifest, Path(tmp) / "plain")["version"], 9, "older servers build it")
            self.assertEqual(build_space(scene, folder, manifest, 160_000, export=kept), 0)
            self.assertEqual(json.loads((kept / SOURCE).read_text(encoding="utf-8"))["version"], 10)
            logic = json.loads((folder / "logic.json").read_text(encoding="utf-8"))
            self.assertTrue(logic["zones"]["ring"]["round"])
            self.assertEqual(logic["sets"]["coins"]["touch"], 0.9)
            self.assertEqual(logic["game"], {"title": "Coin rush"})

    def test_auto_collide_leaves_the_boxes_to_the_build(self):
        scene, manifest = small_scene()
        with tempfile.TemporaryDirectory() as tmp:
            doc = export(scene, manifest, Path(tmp) / "small", collide={"world": "auto"})
        self.assertEqual({layer["name"]: layer.get("collide") for layer in doc["layers"]},
                         {"world": "auto", "far": "none"})


class Block(SpaceScene):
    """A district: one block of cubes and a collider at x."""

    def __init__(self, x: float, zone: bool = False) -> None:
        super().__init__(f"block {x}")
        self.x, self.with_zone = x, zone

    def build(self) -> None:
        p = Palette()
        p.add("stone", "#a0a0a0")
        g = VoxelGrid((self.x, 0, 0), (self.x + 4, 4, 4), 0.5, p)
        g.box((self.x, 0, 0), (self.x + 4, 3, 4), "stone")
        self.add_voxels("block", g)
        self.col_box("block", (self.x + 2, 1.5, 2), (4, 3, 4))
        if self.with_zone:
            self.zone("inside", (self.x, 0, 0), (self.x + 4, 3, 4))


def town() -> SpaceScene:
    s = SpaceScene("town")
    p = Palette()
    p.add("pad", "#ffffff")
    g = VoxelGrid((-1, 0, -1), (1, 0.5, 1), 0.5, p)
    g.box((-1, 0, -1), (1, 0.5, 1), "pad")
    s.add_voxels("pad", g)
    s.col_box("ground", (0, -0.5, 0), (8, 1, 8))
    s.spawn("start", "Start", (0, 0.5, 0))
    return s


class DistrictTest(unittest.TestCase):
    def test_districts_get_their_own_sources(self):
        s = town()
        s.district("mid", functools.partial(Block, 10.0), load=350, free=420)
        s.district("near", functools.partial(Block, 10.0), load=60, covers=["mid"])
        with tempfile.TemporaryDirectory() as tmp:
            src, out = Path(tmp) / "town", Path(tmp) / "out"
            doc = export(s, {"title": "Town", "spawn": "start"}, src)
            self.assertEqual(doc["districts"], [
                {"id": "mid", "folder": "districts/mid", "load": 350.0, "free": 420.0},
                {"id": "near", "folder": "districts/near", "load": 60.0, "covers": ["mid"]}])
            near = json.loads((src / "districts" / "near" / SOURCE).read_text(encoding="utf-8"))
            self.assertEqual(sorted(near), ["budget", "colliders", "format", "layers", "version"])
            self.assertEqual(wsd("build", "--out", out, src), 0)
            chunks = json.loads((out / "space.json").read_text(encoding="utf-8"))["chunks"]
            self.assertEqual([c["url"] for c in chunks], ["districts/mid.glb", "districts/near.glb"])
            self.assertEqual(chunks[1]["bounds"], [[10.0, 0.0, 0.0], [14.0, 3.0, 4.0]])

    def test_a_make_that_does_not_pickle_runs_here(self):
        s, same = town(), town()
        for x in (0.0, 8.0):
            s.district(f"b{x:g}", lambda x=x: Block(x))
            same.district(f"b{x:g}", functools.partial(Block, x))
        with tempfile.TemporaryDirectory() as tmp:
            for scene, name in ((s, "here"), (same, "workers")):
                export(scene, {"title": "Town"}, Path(tmp) / name)
            files = [{p.relative_to(root).as_posix(): p.read_bytes() for p in root.rglob("*") if p.is_file()}
                     for root in (Path(tmp) / "here", Path(tmp) / "workers")]
            self.assertEqual(files[0], files[1])

    def test_a_district_holds_only_world(self):
        s = town()
        s.district("a", functools.partial(Block, 0.0, True))
        with tempfile.TemporaryDirectory() as tmp, self.assertRaisesRegex(VoxSpaceError, "district a"):
            export_scene(s, {"title": "Town"}, Path(tmp) / "town")


class TrafficTest(unittest.TestCase):
    def test_lanes_save_their_models(self):
        p = Palette()
        p.add("body", "#ff3060")
        car = VoxelGrid((-0.5, 0, -0.5), (0.5, 0.5, 0.5), 0.25, p)
        car.box((-0.5, 0, -0.5), (0.5, 0.5, 0.5), "body")
        s = town()
        s.traffic("ring", [[0, 1, 0], [20, 1, 0], [20, 1, 20]], {"cab": car, "van": car}, speed=12, count=30, loop=False)
        with self.assertRaisesRegex(ValueError, "used once"):
            s.traffic("ring", [[0, 1, 0], [20, 1, 0]], {"cab": car}, 10, 4)
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "town"
            lane, = export(s, {"title": "Town"}, src)["traffic"]
            self.assertEqual((lane["name"], lane["speed"], lane["count"], lane["loop"]), ("ring", 12.0, 30, False))
            self.assertEqual([m["file"] for m in lane["models"]], ["traffic/ring/cab.vox", "traffic/ring/van.vox"])
            self.assertEqual(wsd("build", "--out", Path(tmp) / "out", src), 0)


class StarterTest(unittest.TestCase):
    def test_starter_template_matches_the_sample(self):
        # samples/starter is `build.py new-space samples/starter --title Starter`.
        sample = ROOT / "samples" / "starter"
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "starter"
            new_space(folder, "Starter")
            for name in (SOURCE, "voxels/world.vox", "voxels/foliage.vox"):
                self.assertEqual((folder / name).read_bytes(), (sample / name).read_bytes(),
                                 f"{name}: run python tools/build.py new-space samples/starter --title Starter --force")
            with self.assertRaisesRegex(VoxSpaceError, "already exists"):
                new_space(folder, "Again")


if __name__ == "__main__":
    unittest.main()
