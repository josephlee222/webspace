"""Voxel space sources (voxspace.py): .vox world files, auto colliders, the
voxspace.json format, building, exporting and the starter template.
Run: python tools/build.py test py"""

from __future__ import annotations

import io
import json
import struct
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

import numpy as np

import portalstyle
from spacegen import EDGE_ABOVE, EDGE_THICK, SpaceScene
from vox_import import VoxError
from voxel import AIR, Palette, VoxelGrid
from voxspace import (FORMAT, SOURCE, VERSION, VoxSpaceError, VoxSpaceScene, _chunk, _dict, auto_boxes, build,
                      check, dumps, export_scene, grid_to_vox, layer_origin, load, new_space, read_vox_world,
                      vox_to_grid, write_vox_world)

ROOT = Path(__file__).resolve().parents[3]


def palette() -> Palette:
    p = Palette()
    p.add("stone", "#c0c0c0")
    p.add("grass", "#6a8f5a")
    p.add("water", "#3a7bd5", "water")
    p.add("lamp", "#ffe0a0", "glow", light={"range": 5.0, "night_only": True})
    p.add("stream", "#4a8be5", "water", flow=(0.0, -1.5))
    return p


def cubes_in_world(grid: VoxelGrid) -> set[tuple[float, float, float, str]]:
    """Every cube as (low corner in metres, colour hex): what a layer means."""
    out = set()
    for i, j, k in np.argwhere(grid.v != AIR):
        p = grid.world((i, j, k))
        out.add((round(p[0], 6), round(p[1], 6), round(p[2], 6), grid.palette.hex[grid.v[i, j, k]]))
    return out


def glb_parts(glb: bytes) -> tuple[dict, bytes]:
    n = struct.unpack_from("<I", glb, 12)[0]
    return json.loads(glb[20:20 + n]), glb[20 + n + 8:]


def quiet(fn, *args, **kw):
    with redirect_stdout(io.StringIO()):
        return fn(*args, **kw)


class VoxWorldTest(unittest.TestCase):
    def test_big_layers_split_into_models_and_come_back(self):
        rng = np.random.default_rng(1)
        cubes = (rng.integers(0, 4, (300, 20, 270)) * (rng.random((300, 20, 270)) < 0.01)).astype(np.uint8)
        data = write_vox_world(cubes, (-7, 3, -40), [(10, 20, 30, 255)] * 255)
        self.assertGreater(data.count(b"SIZE"), 1, "more than 256 a side needs several models")
        back, corner, pal = read_vox_world(data)
        pts = np.argwhere(cubes)
        lo = pts.min(axis=0)
        self.assertEqual(corner, (-7 + int(lo[0]), 3 + int(lo[1]), -40 + int(lo[2])))
        hi = pts.max(axis=0) + 1
        np.testing.assert_array_equal(back, cubes[lo[0]:hi[0], lo[1]:hi[1], lo[2]:hi[2]])
        self.assertEqual(pal[0], (10, 20, 30, 255))

    def test_scene_graph_translations_place_models(self):
        # Two 2x2x2 models; MagicaVoxel places each by its centre (size // 2).
        def model(colour):
            rows = np.array([[x, y, z, colour] for x in range(2) for y in range(2) for z in range(2)], np.uint8)
            return _chunk(b"SIZE", struct.pack("<3i", 2, 2, 2)) + _chunk(b"XYZI", struct.pack("<i", 8) + rows.tobytes())

        def trn(nid, child, t):
            return _chunk(b"nTRN", struct.pack("<i", nid) + _dict({}) + struct.pack("<iiii", child, -1, 0, 1)
                          + _dict({"_t": t} if t else {}))

        kids = model(1) + model(2)
        kids += trn(0, 1, "")
        kids += _chunk(b"nGRP", struct.pack("<i", 1) + _dict({}) + struct.pack("<iii", 2, 2, 4))
        kids += trn(2, 3, "1 1 1") + _chunk(b"nSHP", struct.pack("<i", 3) + _dict({}) + struct.pack("<ii", 1, 0) + _dict({}))
        kids += trn(4, 5, "11 1 1") + _chunk(b"nSHP", struct.pack("<i", 5) + _dict({}) + struct.pack("<ii", 1, 1) + _dict({}))
        kids += _chunk(b"RGBA", bytes(1024))
        data = b"VOX " + struct.pack("<i", 150) + _chunk(b"MAIN", b"", kids)
        cubes, corner, _ = read_vox_world(data)
        self.assertEqual(corner, (0, 0, 0))
        self.assertEqual(cubes.shape, (12, 2, 2))
        self.assertTrue((cubes[0:2] == 1).all() and (cubes[10:12] == 2).all() and not cubes[2:10].any())

    def test_rotated_models_are_refused(self):
        rows = np.array([[0, 0, 0, 1]], np.uint8)
        kids = _chunk(b"SIZE", struct.pack("<3i", 1, 1, 1)) + _chunk(b"XYZI", struct.pack("<i", 1) + rows.tobytes())
        kids += _chunk(b"nTRN", struct.pack("<i", 0) + _dict({}) + struct.pack("<iiii", 1, -1, 0, 1)
                       + _dict({"_t": "0 0 0", "_r": "17"}))
        kids += _chunk(b"nSHP", struct.pack("<i", 1) + _dict({}) + struct.pack("<ii", 1, 0) + _dict({}))
        kids += _chunk(b"RGBA", bytes(1024))
        with self.assertRaisesRegex(VoxError, "rotated"):
            read_vox_world(b"VOX " + struct.pack("<i", 150) + _chunk(b"MAIN", b"", kids))

    def test_layer_round_trip_keeps_every_cube_in_place(self):
        # bounds not on whole cubes from the space origin (like the plaza ramps)
        g = VoxelGrid((-3.0, -0.25, -2.375), (3.0, 2.0, 2.0), 0.25, palette())
        g.box((-3, -0.25, -2.375), (3, 0, 2), "grass")
        g.box((1, 0, -1), (2, 1.5, 0), "stone")
        g.cylinder((-1, 0, 1), 0.5, 0.25, "water")
        g.box((0, 1.5, 1), (0.25, 1.75, 1.25), "lamp")
        origin = layer_origin(g.lo, g.voxel)
        self.assertEqual(origin, (0.0, 0.0, 0.125))
        back = vox_to_grid(grid_to_vox(g, origin), 0.25, g.lo, (3.0, 2.0, 2.0), origin,
                           {"water": [3], "glow": [4]}, "t.vox")
        self.assertEqual(cubes_in_world(back), cubes_in_world(g))
        self.assertEqual(back.palette.material[1:5], ["voxel", "voxel", "water", "glow"])

    def test_editor_axes(self):
        # A cube at the space origin's north-east-up side: file X = x, Z = y, Y = -z - 1.
        g = VoxelGrid((0, 0, -1), (1, 1, 0), 0.5, palette())
        g.box((0.5, 0.5, -0.5), (1, 1, 0), "stone")
        cubes, corner, _ = read_vox_world(grid_to_vox(g, (0, 0, 0)))
        self.assertEqual(corner, (1, 0, 1))  # X 1, Y = -(-1) - 1 = 0, Z 1

    def test_cubes_outside_the_bounds_say_so(self):
        g = VoxelGrid((0, 0, 0), (4, 1, 4), 0.25, palette())
        g.box((0, 0, 0), (4, 0.25, 4), "grass")
        with self.assertRaisesRegex(VoxSpaceError, "widen bounds"):
            vox_to_grid(grid_to_vox(g, (0, 0, 0)), 0.25, (0, 0, 0), (2, 1, 2), (0, 0, 0), {}, "t.vox")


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
        src = SpaceScene("t", {})
        from voxspace import add_auto_colliders
        self.assertEqual(add_auto_colliders(src, "w", g), 1)
        self.assertEqual(src.colliders[0]["shape"]["box"]["size"], [0.5, 0.5, 0.5])


class FormatTest(unittest.TestCase):
    def minimal(self) -> dict:
        return {"format": FORMAT, "version": VERSION, "manifest": {"title": "T"},
                "layers": [{"name": "world", "file": "voxels/world.vox", "voxel": 0.25,
                            "bounds": {"lo": [0, 0, 0], "hi": [4, 2, 4]}, "collide": "auto"}]}

    def test_errors_name_the_field(self):
        for change, message in (
                (lambda d: d.update(version=10), "version 10"),
                (lambda d: d.update(edges="fence"), "edges"),
                (lambda d: d.update(version=7, edges="open"), "version 8"),
                (lambda d: d["layers"][0].update(file="../x.vox"), r"layers\[0\]\.file"),
                (lambda d: d["layers"][0].update(collide="yes"), "collide"),
                (lambda d: d["layers"][0]["bounds"].update(hi=[4, 0, 4]), "above"),
                (lambda d: d["layers"][0].update(materials={"glow": [0]}), "materials.glow"),
                (lambda d: d.update(spawns=[{"name": "a b", "position": [0, 0, 0]}]), r"spawns\[0\]\.name"),
                (lambda d: d.update(colliders=[{"name": "c", "box": {"center": [0, 0, 0]}}]), "box.size"),
                (lambda d: d.update(portals=[{"name": "p", "position": [0, 0, 0]}]), "uri"),
                (lambda d: d["manifest"].update(scene={}), "manifest")):
            doc = self.minimal()
            change(doc)
            with self.subTest(message=message), self.assertRaisesRegex(VoxSpaceError, message):
                check(doc)

    def test_number_lists_stay_on_one_line(self):
        text = dumps(self.minimal())
        self.assertIn('"lo": [0, 0, 0]', text)
        self.assertEqual(json.loads(text), self.minimal())


def small_scene() -> tuple[SpaceScene, dict]:
    """A scene with every kind of thing a source holds."""
    pal = palette()
    g = VoxelGrid((-4, -0.25, -4.125), (4, 3, 4), 0.25, pal)
    g.box((-4, -0.25, -4.125), (4, 0, 4), "grass")
    g.box((-1, 0, -1), (1, 2, 1), "stone")
    g.cylinder((2.5, -0.25, 2.5), 1.0, 0.25, "water")
    g.box((-0.25, 2, -0.25), (0.25, 2.25, 0.25), "lamp")
    g.box((-3.5, -0.25, 1), (-3, 0, 3), "stream")
    s = SpaceScene("small", {})
    s.light("spot", (0, 2.5, 2), type="spot", yaw=180.0, pitch=-60.0, color="#ffe8c0", shadow=True)
    s.add_voxels("world", g)
    s.add_voxels("far", g.downsampled(2), visible_from=30.0)
    s.col_box("block", (0, 1, 0), (2, 2, 2), yaw=15.0)
    s.col_cyl("post", (3, 0, -3), 0.25, 2.0)
    s.col_sphere("ball", (-3, 1, 3), 0.5)
    from gltfgen import wedge_hull
    s.col_hull("ramp", (-3, 0, -3), wedge_hull(1.0, 1.0, 2.0), yaw=90.0)
    s.spawn("start", "Start", (0, 0, 3), yaw=180.0)
    s.link("door", "../plaza#lobby", (0, 0, -3.5), title="Plaza", size=(1.2, 2.0, 0.4))
    s.view("look", (0, 1.7, 3.5), (0, 1, 0))
    # Space logic (v0.2 M10.14): a prop the logic moves, a zone, a button.
    button = VoxelGrid((-0.25, 0, -0.25), (0.25, 0.5, 0.25), 0.125, pal)
    button.box((-0.25, 0, -0.25), (0.25, 0.25, 0.25), "stone")
    button.cylinder((0, 0.25, 0), 0.25, 0.125, "lamp")
    s.add_prop("Button", button, (2, 0, -1), collide="auto")
    s.zone("pad", (-1, 0, 2), (1, 2, 4))
    s.interactable("press", (2, 0.5, -1), 2.0, "Press", ["Button"])
    s.pane("board", (0, 1.5, -3.9), (2, 1.125), pitch=5.0)  # v0.2 M11.2
    s.logic = {"things": {"button": {"nodes": ["Button"]}}, "sounds": {"click": {"file": "sounds/click.wav"}},
               "panes": {"board": {"document": "panes/board.json", "focus": 2}},
               "portals": {"door": {"node": "door"}}}
    s.npc("pip", (1.5, 0, 2.5), 180.0, title="Pip", avatar="builtin:bo", prompt="Talk", notice=4.0,
          look_at_players=True)  # v0.3 M17.6
    s.npc("hen", (-2, 0, 2), model="models/hen.glb", speed=1.0)
    s.nav = "auto"
    # v0.3 M18: a prop set (two models, on a grid) and HUD stats.
    soil = VoxelGrid((-0.5, 0, -0.5), (0.5, 0.25, 0.5), 0.125, pal)
    soil.box((-0.5, 0, -0.5), (0.5, 0.125, 0.5), "stone")
    sign = VoxelGrid((-0.125, 0, -0.125), (0.125, 0.75, 0.125), 0.125, pal)
    sign.box((-0.125, 0, -0.125), (0.125, 0.75, 0.125), "lamp")
    s.prop_set("plots", {"soil": soil, "sign": sign}, grid={"at": (-2, 0, -2), "columns": 3, "rows": 2, "step": (1.5, 1.5)},
               initial="sign", prompts={"sign": "Buy"}, labels=["For sale"])
    s.logic["hud"] = [{"icon": "coins", "label": "coins", "value": "me.coins"}]
    s.logic["min_app"] = "0.3.0"
    # 0.4.0 M21.1: a build canvas with a named palette, starting blocks and
    # a blueprint beside it (blueprints/ is read by the server and the app).
    s.logic["palettes"] = {"build": ["#c0c0c0", "#6a8f5a", "#ffe0a0"]}
    s.canvas("bench", (1, 0, -3), (8, 6, 8), 0.125, "build", yaw=90, initial="canvases/bench.vox",
             builders="everyone", prompt="Build", range_m=3)
    blocks = np.zeros((8, 6, 8), np.uint8)
    blocks[:, 0, :] = 1
    hut = write_vox_world(blocks, (0, 0, 0), [(192, 192, 192, 255)] * 255)
    s.logic_files = {"logic/rules.json": b'{"format": "webspace-rules/1"}\n', "sounds/click.wav": b"RIFF0000WAVE",
                     "panes/board.json": b'{"format": "webspace-pane/1", "blocks": [{"heading": "Hi"}]}\n',
                     "canvases/bench.vox": hut, "blueprints/hut.vox": hut}
    return s, {"title": "Small", "description": "test", "spawn": "start", "environment": {"gravity": -9.81}}


class FormatTwoTest(unittest.TestCase):
    def test_version_1_files_still_load(self):
        doc = FormatTest().minimal()
        doc["version"] = 1
        doc["layers"][0]["materials"] = {"water": [3]}
        self.assertIs(check(doc), doc)

    def test_logic_keys_are_checked(self):
        doc = FormatTest().minimal()
        doc["interactables"] = [{"name": "bad name", "position": [0, 1, 0]}]
        with self.assertRaisesRegex(VoxSpaceError, "interactables\\[0\\].name"):
            check(doc)
        doc = FormatTest().minimal()
        doc["logic"] = {"zones": {}}
        with self.assertRaisesRegex(VoxSpaceError, "own keys"):
            check(doc)
        doc = FormatTest().minimal()
        doc["props"] = [{"name": "p", "file": "props/p.vox", "voxel": 0.125, "bounds": {"lo": [0, 0, 0], "hi": [1, 1, 1]},
                         "yaw": 90, "collide": "auto"}]
        with self.assertRaisesRegex(VoxSpaceError, "yaw 0"):
            check(doc)
        doc = FormatTest().minimal()
        doc["version"] = 2  # an older kit would drop them unnoticed
        doc["zones"] = [{"name": "z", "box": {"lo": [0, 0, 0], "hi": [1, 1, 1]}}]
        with self.assertRaisesRegex(VoxSpaceError, "zones needs voxspace.json version 3"):
            check(doc)
        doc["version"] = 3
        check(doc)

    def test_panes_need_version_4_and_unknown_keys_are_refused(self):
        doc = FormatTest().minimal()
        doc["panes"] = [{"name": "board", "position": [0, 1, 0], "size": [2, 1]}]
        self.assertIs(check(doc), doc)
        doc["version"] = 3
        with self.assertRaisesRegex(VoxSpaceError, "panes needs voxspace.json version 4"):
            check(doc)
        doc = FormatTest().minimal()
        doc["panes"] = [{"name": "board", "position": [0, 1, 0], "size": [20, 1]}]
        with self.assertRaisesRegex(VoxSpaceError, r"panes\[0\]\.size"):
            check(doc)
        doc = FormatTest().minimal()
        doc["screens"] = []
        with self.assertRaisesRegex(VoxSpaceError, "unknown key 'screens'"):
            check(doc)
        doc["version"] = 3
        del doc["screens"]
        doc["extra"] = 1
        self.assertIs(check(doc), doc, "older versions keep ignoring extra keys")

    def test_portal_styles_need_version_5_and_valid_values(self):
        doc = FormatTest().minimal()
        style = {"frame": "arch", "surface": "swirl", "particles": "sparkles", "color": "#b48cff",
                 "label": "Gallery", "future_key": 1}
        doc["portals"] = [{"name": "p", "uri": "../x", "position": [0, 0, 0], "style": style}]
        self.assertIs(check(doc), doc, "unknown style keys are kept for newer apps")
        doc["version"] = 4
        with self.assertRaisesRegex(VoxSpaceError, r"portals\[0\]\.style needs version 5"):
            check(doc)
        for bad, message in (({"frame": "hoop"}, "frame 'hoop'"), ({"color": "red"}, "color"),
                             ({"texture": "../x.png"}, "texture"), ({"scroll": [9, 0]}, "scroll"),
                             ({"sound": "boom.wav"}, "sound"), ({"label": "x" * 49}, "label")):
            doc = FormatTest().minimal()
            doc["portals"] = [{"name": "p", "uri": "../x", "position": [0, 0, 0], "style": bad}]
            with self.subTest(message=message), self.assertRaisesRegex(VoxSpaceError, message):
                check(doc)

    def test_npcs_and_nav_need_version_6_and_valid_values(self):
        doc = FormatTest().minimal()
        doc["npcs"] = [{"name": "pip", "position": [0, 0, 0], "title": "Pip", "avatar": "builtin:bo",
                        "speed": 2, "notice": 4, "look_at_players": True}]
        doc["nav"] = "auto"
        self.assertIs(check(doc), doc)
        doc["nav"] = {"points": [[0, 0, 0], [4, 0, 0]], "links": [[0, 1]]}
        self.assertIs(check(doc), doc, "a graph by hand")
        doc["version"] = 5
        with self.assertRaisesRegex(VoxSpaceError, "npcs needs voxspace.json version 6"):
            check(doc)
        for change, message in (
                (lambda n: n.update(name="a b"), r"npcs\[0\]\.name"),
                (lambda n: n.update(model="m.glb"), "not both"),
                (lambda n: n.update(avatar="../x.vrm"), "avatar"),
                (lambda n: n.update(avatar="builtin:Big One"), "avatar"),
                (lambda n: n.update(speed=9), "speed"),
                (lambda n: n.update(prompt="x" * 41), "prompt"),
                (lambda n: n.update(look_at_players="yes"), "look_at_players"),
                (lambda n: n.update(walk=1), "unknown key 'walk'")):
            doc = FormatTest().minimal()
            doc["npcs"] = [{"name": "pip", "position": [0, 0, 0], "avatar": "builtin:bo"}]
            change(doc["npcs"][0])
            with self.subTest(message=message), self.assertRaisesRegex(VoxSpaceError, message):
                check(doc)
        doc = FormatTest().minimal()
        doc["interactables"] = [{"name": "pip", "position": [0, 0, 0]}]
        doc["npcs"] = [{"name": "pip", "position": [0, 0, 0]}]
        with self.assertRaisesRegex(VoxSpaceError, "used twice"):
            check(doc)
        for nav in ("yes", {"points": [[0, 0]], "links": []}, {"points": [[0, 0, 0]], "links": [[0, 0]]}):
            doc = FormatTest().minimal()
            doc["nav"] = nav
            with self.subTest(nav=nav), self.assertRaisesRegex(VoxSpaceError, "nav"):
                check(doc)

    def test_sets_need_version_7_and_valid_values(self):
        def with_set(**extra) -> dict:
            doc = FormatTest().minimal()
            doc["sets"] = [{"name": "plots", "models": [
                {"name": "soil", "file": "sets/plots/soil.vox", "voxel": 0.125,
                 "bounds": {"lo": [-0.5, 0, -0.5], "hi": [0.5, 0.25, 0.5]}}],
                "grid": {"at": [0, 0, 0], "columns": 4, "rows": 2, "step": [2, 2]}, "initial": "soil", **extra}]
            return doc
        doc = with_set(prompts={"soil": "Plant"})
        doc["logic"] = {"hud": [{"icon": "coins", "label": "coins", "value": "me.coins"}], "min_app": "0.3.0"}
        self.assertIs(check(doc), doc)
        doc["version"] = 6
        with self.assertRaisesRegex(VoxSpaceError, "sets needs voxspace.json version 7"):
            check(doc)
        for change, message in (
                (lambda st: st.update(positions=[[0, 0, 0]]), "positions or grid"),
                (lambda st: st["grid"].update(columns=100, rows=100), "256 items"),
                (lambda st: st.update(initial="rock"), "initial"),
                (lambda st: st.update(prompts={"rock": "Kick"}), "prompts"),
                (lambda st: st.update(labels=["x" * 41]), "labels"),
                (lambda st: st["models"][0].update(collide="auto"), "never collide"),
                (lambda st: st["models"][0].update(file="soil.png"), "file"),
                (lambda st: st.update(colour="red"), "unknown key 'colour'")):
            doc = with_set()
            change(doc["sets"][0])
            with self.subTest(message=message), self.assertRaisesRegex(VoxSpaceError, message):
                check(doc)
        for logic, message in (({"hud": [{"icon": "coins"}]}, "logic.hud"), ({"min_app": "soon"}, "min_app")):
            doc = with_set()
            doc["logic"] = logic
            with self.subTest(message=message), self.assertRaisesRegex(VoxSpaceError, message):
                check(doc)
        scene = SpaceScene("t", {})
        big = VoxelGrid((0, 0, 0), (4, 4, 4), 0.125, palette())
        big.sphere((2, 2, 2), 1.9, "stone") if hasattr(big, "sphere") else big.cylinder((2, 0, 2), 1.9, 4, "stone")
        scene.prop_set("rocks", {"rock": big}, positions=[(0, 0, 0)])
        with self.assertRaisesRegex(ValueError, "drawn once for every item"):
            scene.set_model_glbs("x")

    def test_canvases_need_version_9_and_valid_values(self):
        def with_canvas(**extra) -> dict:
            doc = FormatTest().minimal()
            doc["logic"] = {"palettes": {"build": ["#ffffff", "#000000"]}}
            doc["canvases"] = [{"name": "bench", "position": [0, 0, 0], "size": [16, 16, 16], "voxel": 0.125,
                                "palette": "build", **extra}]
            return doc
        doc = with_canvas(yaw=270, initial="canvases/bench.vox", builders="everyone", prompt="Build", range=4)
        self.assertIs(check(doc), doc)
        doc["version"] = 8
        with self.assertRaisesRegex(VoxSpaceError, "needs voxspace.json version 9"):
            check(doc)
        for change, message in (
                (lambda c: c.update(size=[33, 1, 1]), "size"),
                (lambda c: c.update(size=[16, 16.0, 16]), "size"),
                (lambda c: c.update(voxel=2), "voxel"),
                (lambda c: c.update(yaw=45), "yaw"),
                (lambda c: c.update(palette="neon"), "not in logic.palettes"),
                (lambda c: c.update(palette=["red"]), "palette lists"),
                (lambda c: c.update(palette=["#ffffff"] * 64), "palette lists"),
                (lambda c: c.update(initial="../x.vox"), "initial"),
                (lambda c: c.update(builders="friends"), "builders"),
                (lambda c: c.update(name="has space"), "name"),
                (lambda c: c.update(colour="red"), "unknown key 'colour'")):
            doc = with_canvas()
            change(doc["canvases"][0])
            with self.subTest(message=message), self.assertRaisesRegex(VoxSpaceError, message):
                check(doc)
        doc = with_canvas()
        doc["canvases"].append(dict(doc["canvases"][0]))
        with self.assertRaisesRegex(VoxSpaceError, "used twice"):
            check(doc)
        doc = with_canvas()
        doc["canvases"] = [dict(doc["canvases"][0], name=f"c{i}", size=[32, 32, 32]) for i in range(5)]
        with self.assertRaisesRegex(VoxSpaceError, "cells in all"):
            check(doc)

    def test_hud_takes_six_stats_with_if_and_timer_from_version_9(self):
        doc = FormatTest().minimal()
        doc["logic"] = {"hud": [{"icon": "coins", "label": "coins", "value": "me.coins"}] * 5
                        + [{"icon": "timer", "label": "round", "timer": "round", "if": "round_on"}]}
        self.assertIs(check(doc), doc)
        doc["version"] = 8
        with self.assertRaisesRegex(VoxSpaceError, "at most 3 stats"):
            check(doc)
        doc = FormatTest().minimal()
        doc["logic"] = {"hud": [{"icon": "coins", "label": "coins"}]}
        with self.assertRaisesRegex(VoxSpaceError, "logic.hud"):
            check(doc)
        doc["logic"] = {"palettes": {"build": ["#ffffff"]}}
        doc["version"] = 8
        with self.assertRaisesRegex(VoxSpaceError, "logic.palettes needs voxspace.json version 9"):
            check(doc)

    def test_portal_style_round_trips_through_the_scene(self):
        style = {"frame": "gate", "surface": "shimmer", "color": "#7cc25d", "arrive": "ring"}
        scene = SpaceScene("t", {})
        scene.link("farm_gate", "../farm", (0, 0, 0), title="Farm", style=style)
        node = next(n for n in glb_parts(scene.to_glb("x"))[0]["nodes"] if n["name"] == "farm_gate")
        self.assertEqual(node["extras"]["ws:portal_style"], style)
        with self.assertRaisesRegex(ValueError, "frame"):
            scene.link("bad", "../x", (0, 0, 0), style={"frame": "hoop"})

    def test_portal_style_lists_match_the_schema(self):
        schema = json.loads((ROOT / "docs" / "schemas" / "portal-style.schema.json").read_text())
        props = schema["properties"]
        self.assertEqual(sorted(props), sorted(portalstyle.KEYS))
        for key, values in (("frame", portalstyle.FRAMES), ("surface", portalstyle.SURFACES),
                            ("particles", portalstyle.PARTICLES), ("transition", portalstyle.TRANSITIONS),
                            ("arrive", portalstyle.ARRIVES)):
            self.assertEqual(props[key]["enum"], list(values), key)
        self.assertEqual(props["label"]["maxLength"], portalstyle.MAX_LABEL)

    def test_version_2_features_need_version_2(self):
        doc = FormatTest().minimal()
        doc["version"] = 1
        doc["layers"][0]["materials"] = {"water": [{"index": 3, "flow": [0, 1]}]}
        with self.assertRaisesRegex(VoxSpaceError, "version 2"):
            check(doc)
        doc = FormatTest().minimal()
        doc["version"] = 1
        doc["lights"] = [{"name": "a", "position": [0, 1, 0]}]
        with self.assertRaisesRegex(VoxSpaceError, "lights needs"):
            check(doc)

    def test_material_and_light_errors_name_the_field(self):
        for change, message in (
                (lambda d: d["layers"][0].update(materials={"water": [{"index": 3, "flow": [0]}]}), r"\[0\]\.flow"),
                (lambda d: d["layers"][0].update(materials={"water": [{"index": 3, "light": True}]}), "water entries"),
                (lambda d: d["layers"][0].update(materials={"glow": [{"index": 3, "light": {"range": 500}}]}),
                 r"light\.range"),
                (lambda d: d.update(lights=[{"name": "a", "position": [0, 1]}]), r"lights\[0\]\.position"),
                (lambda d: d.update(lights=[{"name": "a", "position": [0, 1, 0], "type": "area"}]), "type"),
                (lambda d: d.update(lights=[{"name": "a", "position": [0, 1, 0], "shadow": True}]), "only spot"),
                (lambda d: d.update(lights=[{"name": "a", "position": [0, 1, 0]}] * 2), "used twice")):
            doc = FormatTest().minimal()
            change(doc)
            with self.subTest(message=message), self.assertRaisesRegex(VoxSpaceError, message):
                check(doc)


class LightsTest(unittest.TestCase):
    def test_glow_clusters_become_one_light_each(self):
        from lights import glow_lights
        pal = palette()
        g = VoxelGrid((0, 0, 0), (16, 4, 16), 0.25, pal)
        g.box((1, 3, 1), (1.5, 3.25, 1.5), "lamp")  # 4 cubes: one lamp head
        g.box((9, 3, 9), (9.25, 3.25, 9.25), "lamp")  # another, far away
        lights = glow_lights(g, "world")
        self.assertEqual(len(lights), 2)
        self.assertEqual(lights[0]["position"], [1.25, 3.125, 1.25])
        self.assertEqual(lights[0]["range"], 5.0)
        self.assertTrue(lights[0]["night_only"])

    def test_too_many_lights_in_a_chunk_are_refused(self):
        from lights import check, check_lights
        floor = [("floor_0_0", (0.0, 0.0, 0.0), (16.0, 0.5, 16.0))]
        many = [check({"name": f"l{i}", "position": [i * 0.5, 1, 1], "range": 4.0}, "x") for i in range(9)]
        self.assertEqual(check_lights(many[:8], floor), [])
        problems = check_lights(many, floor)
        self.assertTrue(problems and "9 point lights" in problems[0], problems)
        far = [("far", (30.0, 0.0, 30.0), (40.0, 1.0, 40.0))]
        self.assertEqual(check_lights(many, far), [], "lights out of range of a mesh don't count")
        spots = [check({"name": f"s{i}", "position": [i * 20.0, 1, 1], "type": "spot", "shadow": True}, "x")
                 for i in range(3)]
        self.assertIn("cast shadows", check_lights(spots, [])[0])

    def test_lights_and_water_are_written_to_gltf(self):
        scene, _ = small_scene()
        doc = glb_parts(scene.to_glb("x"))[0]
        self.assertIn("KHR_lights_punctual", doc["extensionsUsed"])
        self.assertIn("WS_material", doc["extensionsUsed"])
        defs = doc["extensions"]["KHR_lights_punctual"]["lights"]
        self.assertEqual([d["type"] for d in defs], ["spot", "point"], "the authored spot, then the lamp's light")
        names = {n["name"]: n for n in doc["nodes"]}
        self.assertEqual(names["spot"]["extras"], {"ws:shadow": True})
        self.assertEqual(names["world_glow_ffe0a0_0"]["extras"], {"ws:night_only": True})
        water = [m for m in doc["materials"] if m.get("extensions", {}).get("WS_material")]
        self.assertEqual(len(water), 1)
        prims = [p for m in doc["meshes"] for p in m["primitives"] if p.get("material") == doc["materials"].index(water[0])]
        self.assertTrue(prims and all("TEXCOORD_1" in p["attributes"] for p in prims), "water carries its shore")


class EdgeWallsTest(unittest.TestCase):
    """v0.3.1 (voxspace 8): invisible walls round the colliders."""

    def test_walls_wrap_every_collider(self):
        scene, _ = small_scene()
        (x0, y0, z0), (x1, y1, z1) = scene.collider_bounds()
        walls = {w["name"]: w for w in scene.edge_walls()}
        self.assertEqual(sorted(walls), ["east", "north", "south", "west"])
        self.assertAlmostEqual(walls["north"]["t"][2] + EDGE_THICK / 2, z0, places=3, msg="flush with the edge")
        self.assertAlmostEqual(walls["east"]["t"][0] - EDGE_THICK / 2, x1, places=3)
        size = walls["west"]["shape"]["box"]["size"]
        self.assertAlmostEqual(size[1], (y1 + EDGE_ABOVE) - y0, places=3, msg="from the bottom of the floor to over the roof")
        # The yawed block and the sphere reach the bounds by their corners.
        self.assertLessEqual(x0, -3.5)
        self.assertGreaterEqual(z1, 3.5)

    def test_walls_are_one_avatars_only_body_in_the_scene(self):
        scene, _ = small_scene()
        gltf = glb_parts(scene.to_glb("x"))[0]
        nodes = {n["name"]: n for n in gltf["nodes"]}
        self.assertEqual(nodes["EdgeWalls"]["extras"], {"ws:blocks": "avatars"})
        self.assertEqual(len(nodes["EdgeWalls"]["children"]), 4)
        self.assertNotIn("edge_north", [c["name"] for c in scene.colliders], "NPC routes never see the walls")

    def test_open_edges_and_the_source_round_trip(self):
        scene, manifest = small_scene()
        scene.edges = "open"
        self.assertEqual(scene.edge_walls(), [])
        self.assertNotIn("EdgeWalls", [n["name"] for n in glb_parts(scene.to_glb("x"))[0]["nodes"]])
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "small"
            export_scene(scene, manifest, folder)
            doc = load(folder)
            self.assertEqual(doc["edges"], "open")
            self.assertEqual(VoxSpaceScene(folder, doc).edges, "open")
        doc = FormatTest().minimal()
        doc["version"] = 7  # an older file gets walls: the key is new, the walls are the default
        check(doc)


    def test_seats_round_trip_as_omi_seat(self):
        scene, manifest = small_scene()
        scene.seat("bench_a", (1.0, 0.5, 2.0), 90.0, height=0.5)
        scene.seat("stool", (-1.0, 0.45, 0.0))
        with self.assertRaisesRegex(ValueError, "height"):
            scene.seat("bad", (0, 0, 0), height=3.0)
        gltf = glb_parts(scene.to_glb("x"))[0]
        self.assertIn("OMI_seat", gltf["extensionsUsed"])
        nodes = {n["name"]: n for n in gltf["nodes"]}
        self.assertEqual(nodes["bench_a"]["extensions"]["OMI_seat"],
                         {"back": [0.0, 0.0, 0.2], "foot": [0.0, -0.5, -0.3], "knee": [0.0, 0.0, -0.2]})
        self.assertIn("rotation", nodes["bench_a"])
        self.assertNotIn("rotation", nodes["stool"], "yaw 0 writes no rotation")
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "small"
            export_scene(scene, manifest, folder)
            doc = load(folder)
            self.assertEqual(doc["seats"], [{"name": "bench_a", "position": [1, 0.5, 2], "yaw": 90, "height": 0.5},
                                            {"name": "stool", "position": [-1, 0.45, 0]}])
            again = VoxSpaceScene(folder, doc)
            again.build()
            self.assertEqual([(st["name"], list(st["t"]), st["yaw"], st["height"]) for st in again.seats],
                             [("bench_a", [1, 0.5, 2], 90, 0.5), ("stool", [-1, 0.45, 0], 0.0, 0.45)])
        doc = FormatTest().minimal()
        doc["seats"] = [{"name": "s", "position": [0, 0.5, 0], "height": 5}]
        with self.assertRaisesRegex(VoxSpaceError, r"seats\[0\]\.height"):
            check(doc)
        doc["seats"] = [{"name": "s", "position": [0, 0.5, 0]}]
        doc["version"] = 8
        with self.assertRaisesRegex(VoxSpaceError, "seats needs"):
            check(doc)


class BuildTest(unittest.TestCase):
    def test_export_then_build_writes_the_same_scene(self):
        scene, manifest = small_scene()
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "small"
            self.assertEqual(export_scene(scene, manifest, folder), [])
            doc = load(folder)
            self.assertEqual((folder / SOURCE).read_text(encoding="utf-8"), dumps(doc), "load + save is byte-identical")
            rebuilt = VoxSpaceScene(folder, doc)
            rebuilt.build()
            a, b = glb_parts(rebuilt.to_glb("x")), glb_parts(scene.to_glb("x"))
            self.assertEqual(a[0], b[0], "same glTF (numbers may be written 1 or 1.0)")
            self.assertEqual(a[1], b[1], "same binary chunk: meshes, colours, hulls")
            self.assertEqual(rebuilt.views, scene.views)
            self.assertEqual(rebuilt.logic_document(), scene.logic_document(), "the same logic.json")
            self.assertEqual((folder / "logic" / "rules.json").read_bytes(), scene.logic_files["logic/rules.json"])
            self.assertEqual(doc["props"][0]["file"], "props/Button.vox")
            self.assertEqual(doc["panes"], [{"name": "board", "position": [0, 1.5, -3.9], "size": [2, 1.125],
                                             "pitch": 5}])
            self.assertEqual((folder / "panes" / "board.json").read_bytes(), scene.logic_files["panes/board.json"])
            self.assertEqual(doc["canvases"], [{"name": "bench", "position": [1, 0, -3], "yaw": 90, "size": [8, 6, 8],
                                                "voxel": 0.125, "palette": "build", "builders": "everyone",
                                                "prompt": "Build", "range": 3, "initial": "canvases/bench.vox"}])
            self.assertEqual(doc["logic"]["palettes"], {"build": ["#c0c0c0", "#6a8f5a", "#ffe0a0"]})
            for f in ("canvases/bench.vox", "blueprints/hut.vox"):
                self.assertEqual((folder / f).read_bytes(), scene.logic_files[f], f)
            (folder / "canvases" / "bench.vox").unlink()
            with self.assertRaisesRegex(VoxSpaceError, "canvas bench: canvases/bench.vox not found"):
                VoxSpaceScene(folder, doc).build()

    def test_build_writes_the_space(self):
        scene, manifest = small_scene()
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "small"
            export_scene(scene, manifest, folder, collide={"world": "auto"})
            self.assertEqual(quiet(build, folder), 0)
            m = json.loads((folder / "space.json").read_text(encoding="utf-8"))
            self.assertEqual(m["title"], "Small")
            self.assertEqual(m["logic"], "logic.json")
            logic = json.loads((folder / "logic.json").read_text(encoding="utf-8"))
            self.assertEqual(logic["format"], "webspace-logic/1")
            self.assertEqual(logic["interactables"]["press"], {"at": [2, 0.5, -1], "range": 2, "prompt": "Press",
                                                              "nodes": ["Button"]})
            self.assertEqual(logic["zones"]["pad"], {"box": [[-1, 0, 2], [1, 2, 4]]})
            node = {n["name"]: n for n in glb_parts((folder / "scene.glb").read_bytes())[0]["nodes"]}["Button"]
            self.assertEqual(node["translation"], [2, 0, -1], "a prop is its own node where it stands")
            gltf = glb_parts((folder / "scene.glb").read_bytes())[0]
            pane = {n["name"]: n for n in gltf["nodes"]}["Pane_board_0"]
            self.assertEqual(pane["extensions"]["WS_pane"], {"pane": "board", "size": [2, 1.125]})
            self.assertIn("WS_pane", gltf["extensionsUsed"])
            self.assertEqual(logic["panes"], {"board": {"document": "panes/board.json", "focus": 2}})
            self.assertEqual(logic["portals"], {"door": {"node": "door"}})
            self.assertEqual(logic["npcs"]["pip"], {"name": "Pip", "avatar": "builtin:bo", "at": [1.5, 0, 2.5],
                                                    "yaw": 180, "prompt": "Talk", "notice": 4,
                                                    "look_at_players": True})
            self.assertEqual(logic["npcs"]["hen"], {"model": "models/hen.glb", "at": [-2, 0, 2], "speed": 1})
            self.assertEqual(logic["nav"], "logic/nav.json")
            self.assertEqual(logic["sets"]["plots"], {
                "grid": {"at": [-2, 0, -2], "columns": 3, "rows": 2, "step": [1.5, 1.5]},
                "models": {"soil": "sets/plots/soil.glb", "sign": "sets/plots/sign.glb"},
                "initial": "sign", "labels": ["For sale"], "prompts": {"sign": "Buy"}})
            self.assertEqual(logic["hud"], [{"icon": "coins", "label": "coins", "value": "me.coins"}])
            self.assertEqual(logic["min_app"], "0.3.0")
            self.assertEqual(logic["palettes"], {"build": ["#c0c0c0", "#6a8f5a", "#ffe0a0"]})
            self.assertEqual(logic["canvases"], {"bench": {
                "at": [1, 0, -3], "size": [8, 6, 8], "voxel": 0.125, "yaw": 90, "palette": "build",
                "builders": "everyone", "prompt": "Build", "range": 3, "initial": "canvases/bench.vox"}})
            sign = glb_parts((folder / "sets" / "plots" / "sign.glb").read_bytes())[0]
            self.assertEqual([sign["nodes"][i]["name"] for i in sign["scenes"][0]["nodes"]], ["sign"],
                             "a set model is one node: no lights for its glow, no colliders")
            self.assertTrue((folder / "sets" / "plots" / "soil.vox").exists(), "its source")
            nav = json.loads((folder / "logic" / "nav.json").read_text(encoding="utf-8"))
            self.assertGreater(len(nav["points"]), 3, "the floor round the block has points")
            self.assertTrue(all(abs(p[1]) < 0.01 for p in nav["points"]), "on the grass, not on the block")
            self.assertEqual(m["scene"]["url"], "scene.glb")
            self.assertEqual(quiet(build, folder, True), 0, "--check passes right after a build")
            (folder / SOURCE).write_text((folder / SOURCE).read_text(encoding="utf-8").replace('"Small"', '"Big"'),
                                         encoding="utf-8")
            with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
                self.assertEqual(build(folder, True), 1, "--check fails once the source changed")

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
