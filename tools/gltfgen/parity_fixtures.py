#!/usr/bin/env python3
"""Cross-language fixtures for wsd's voxel space builder (0.4.0 M22.1).

wsd builds voxel space sources in Go (server/internal/voxbuild), a port of
this kit that must write the same bytes. This writes what the kit makes of
small, tricky inputs, and the Go tests read the same files and compare:

    server/internal/pyjson/testdata/format.json
        floats with Python's repr, round(x, 5) and gltfgen.r; JSON texts
        with what json.loads then json.dumps (compact, indent=2 and plain) write;
        reprs of strings
    server/internal/voxbuild/testdata/kit.json
        srgb_to_linear of every 8-bit channel value; voxspace.check
        messages for broken sources
    server/internal/voxbuild/testdata/<case>/
        small sources (voxspace.json + .vox) using what plaza and gallery
        do not: neon spill across layers, animations, holograms, water
        flow, glow lights, spot lights, every collider shape, portal
        styles, panes, far layers, turned props, whole numbers where the
        kit keeps them, and expected.glb, the kit's build of each
    server/internal/voxbuild/voxel_grain.png
        voxmesh.grain_png() (wsd embeds the kit's own PNG: zlib and Go's
        flate write different bytes)
    server/internal/voxbuild/srgb_table.go
        srgb_to_linear of every channel value as Go literals (Go's
        math.Pow and C's pow differ in the last bit for many of them)

The whole spaces (starter, plaza, gallery and the rest) are compared by
`python tools/build.py parity` in CI. The files here are small and
committed; tools/gltfgen/tests/test_parity_fixtures.py fails when they are
out of date. Regenerate with:

    python3 tools/gltfgen/parity_fixtures.py
"""

from __future__ import annotations

import copy
import json
import math
import random
import shutil
import sys
import tempfile
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))

from gltfgen import r  # noqa: E402
from voxel import Palette, VoxelGrid, checker, srgb_to_linear  # noqa: E402
from voxmesh import grain_png  # noqa: E402
import voxspace  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
PYJSON = ROOT / "server" / "internal" / "pyjson" / "testdata"
VOXBUILD = ROOT / "server" / "internal" / "voxbuild"


# ---------------------------------------------------------------------------
# Formatting rules
# ---------------------------------------------------------------------------


def _floats() -> list[float]:
    out = [0.0, -0.0, 1.0, -1.0, 0.1, 0.5, 1.5, 2.5, 1e-4, 1.2345e-4, 1e-5, 9.99999e-5, 1e15, 1e16, 1e17,
           1234567890123456.0, 12345678901234567.0, 5e-324, 1.7976931348623157e308, 0.015625, 0.03125,
           2.675, 1.000005, 0.000005, -0.000004, 123.456789, 0.3333333333333333, math.pi, 4 * math.pi]
    rnd = random.Random(7)
    for _ in range(300):
        out.append(rnd.choice((1, -1)) * rnd.random() * 10 ** rnd.randint(-12, 20))
    for _ in range(100):  # ties at the fifth place and their neighbours
        k = rnd.randint(0, 10 ** 7)
        out.append((k + 0.5) / 1e5)
        out.append(math.nextafter((k + 0.5) / 1e5, math.inf))
    for _ in range(60):  # exact binary ties
        n = rnd.randint(1, 20)
        out.append((2 * rnd.randint(0, 5000) + 1) / 2 ** n)
    return out


JSON_TEXTS = [
    '{"b": 1, "a": [1.0, 2, -0.0, 1e-07, 1E5, 2.50], "c": {"x": null, "y": true, "z": false}}',
    '{"k": "Zürich \\u2713 \\ud83d\\ude00 tab\\t nl\\n quote\\" back\\\\ slash\\/ ctl\\u0001 del\\u007f"}',
    '[[], {}, [[]], {"e": []}, "", 0, -12, 3.0e2, 12345678901234567890.5]',
    '{"dup": 1, "other": 2, "dup": 3}',
    '  {"spaces" :  [ 1 ,2 ]  }  ',
]

REPR_STRINGS = ["plain", "it's", 'say "hi"', "both ' and \"", "tab\there", "new\nline", "back\\slash", "ü"]


def format_fixture() -> str:
    floats = []
    for x in _floats():
        floats.append({"x": x.hex(), "repr": repr(x), "round5": repr(round(x, 5)), "round2": repr(round(x, 2)),
                       "r": repr(r(x))})
    texts = []
    for t in JSON_TEXTS:
        v = json.loads(t)
        texts.append({"text": t, "compact": json.dumps(v, separators=(",", ":")), "indent": json.dumps(v, indent=2),
                      "dumps": json.dumps(v)})
    return json.dumps({"floats": floats, "json": texts,
                       "repr": [{"s": s, "repr": repr(s)} for s in REPR_STRINGS]}, indent=1) + "\n"


# ---------------------------------------------------------------------------
# Kit tables and check messages
# ---------------------------------------------------------------------------


def _lights_doc() -> dict:
    return {"format": "webspace-voxspace", "version": 9, "manifest": {"title": "Messages"},
            "layers": [{"name": "world", "file": "voxels/world.vox", "voxel": 0.25,
                        "bounds": {"lo": [-1, 0, -1], "hi": [1, 1, 1]}}]}


def _set(path: str, value):
    def f(doc: dict) -> None:
        keys = path.split(".")
        cur = doc
        for k in keys[:-1]:
            cur = cur[int(k)] if isinstance(cur, list) else cur.setdefault(k, {})
        if value is _DELETE:
            del cur[keys[-1]]
        elif isinstance(cur, list):
            cur[int(keys[-1])] = value
        else:
            cur[keys[-1]] = value
    return f


_DELETE = object()

_CAB = {"name": "cab", "file": "traffic/ring/cab.vox", "voxel": 0.25, "bounds": {"lo": [0, 0, 0], "hi": [1, 1, 1]}}
_LANE = {"name": "ring", "path": [[0, 1, 0], [9, 1, 0]], "speed": 8, "count": 4, "models": [_CAB]}

_TILE = {"id": "a", "folder": "districts/a"}

# (what it breaks, change) pairs; each is applied to _lights_doc().
BROKEN = [
    ("format", _set("format", "other")),
    ("version", _set("version", 10)),
    ("version text", _set("version", "9")),
    ("unknown key", _set("extra", 1)),
    ("edges", _set("edges", "fence")),
    ("old edges", lambda d: (d.update(version=7), d.update(edges="open"))),
    ("manifest scene", _set("manifest.scene", {})),
    ("budget", _set("budget", [])),
    ("budget triangles", _set("budget", {"triangles": 0})),
    ("materials", _set("materials", [])),
    ("no layers", _set("layers", [])),
    ("layer name", _set("layers.0.name", "bad name")),
    ("layer file", _set("layers.0.file", "../world.vox")),
    ("layer file suffix", _set("layers.0.file", "voxels/.vox")),
    ("layer voxel", _set("layers.0.voxel", -1)),
    ("layer bounds", _set("layers.0.bounds", {"lo": [0, 0, 0], "hi": [1, 0, 1]})),
    ("layer bounds list", _set("layers.0.bounds", {"lo": [0, 0], "hi": [1, 1, 1]})),
    ("layer materials", _set("layers.0.materials", {"voxel": [1]})),
    ("layer material number", _set("layers.0.materials", {"glow": [0]})),
    ("layer material object", _set("layers.0.materials", {"glow": [{"index": 3, "flow": [1, 0]}]})),
    ("water flow", _set("layers.0.materials", {"water": [{"index": 3, "flow": [30, 0]}]})),
    ("glow light", _set("layers.0.materials", {"glow": [{"index": 3, "light": {"range": 100}}]})),
    ("glow light key", _set("layers.0.materials", {"glow": [{"index": 3, "light": {"shadow": True}}]})),
    ("neon strength", _set("layers.0.materials", {"glow": [{"index": 3, "strength": 9}]})),
    ("neon anim", _set("layers.0.materials", {"glow": [{"index": 3, "anim": "spin"}]})),
    ("neon anim speed", _set("layers.0.materials", {"glow": [{"index": 3, "anim": {"kind": "blink", "speed": 5}}]})),
    ("neon spill", _set("layers.0.materials", {"glow": [{"index": 3, "spill": {"radius": 3, "colour": 1}}]})),
    ("neon holo", _set("layers.0.materials", {"glow": [{"index": 3, "holo": 1}]})),
    ("neon old", lambda d: (d.update(version=8), _set("layers.0.materials", {"glow": [{"index": 3, "strength": 2}]})(d))),
    ("collide", _set("layers.0.collide", "box")),
    ("chunk", _set("layers.0.chunk", 0)),
    ("lights", _set("lights", [{"name": "a", "position": [0, 1, 0], "energy": 20}])),
    ("light type", _set("lights", [{"name": "a", "type": "area", "position": [0, 1, 0]}])),
    ("light colour", _set("lights", [{"name": "a", "position": [0, 1, 0], "color": "red"}])),
    ("light shadow", _set("lights", [{"name": "a", "position": [0, 1, 0], "shadow": True}])),
    ("light twice", _set("lights", [{"name": "a", "position": [0, 1, 0]}, {"name": "a", "position": [0, 2, 0]}])),
    ("collider shapes", _set("colliders", [{"name": "c", "box": {"center": [0, 0, 0], "size": [1, 1, 1]},
                                            "sphere": {"center": [0, 0, 0], "radius": 1}}])),
    ("collider hull", _set("colliders", [{"name": "c", "hull": {"center": [0, 0, 0], "points": [[0, 0, 0]]}}])),
    ("collider twice", _set("colliders", [{"name": "c", "sphere": {"center": [0, 0, 0], "radius": 1}},
                                          {"name": "c", "sphere": {"center": [1, 0, 0], "radius": 1}}])),
    ("spawn title", _set("spawns", [{"name": "s", "position": [0, 0, 0], "title": 3}])),
    ("portal style", _set("portals", [{"name": "p", "uri": "../x", "position": [0, 0, 0],
                                       "style": {"frame": "round", "color": "#12345"}}])),
    ("portal style scroll", _set("portals", [{"name": "p", "uri": "../x", "position": [0, 0, 0],
                                              "style": {"scroll": [9, 0]}}])),
    ("portal style sound", _set("portals", [{"name": "p", "uri": "../x", "position": [0, 0, 0],
                                             "style": {"sound": "../a.ogg"}}])),
    ("view fov", _set("views", [{"name": "v", "eye": [0, 1, 0], "target": [0, 0, 0], "fov": 0}])),
    ("pane size", _set("panes", [{"name": "board", "position": [0, 1, 0], "size": [20, 1]}])),
    ("pane name", _set("panes", [{"name": "1board", "position": [0, 1, 0], "size": [1, 1]}])),
    ("prop auto yaw", _set("props", [{"name": "p", "file": "props/p.vox", "voxel": 0.25,
                                      "bounds": {"lo": [0, 0, 0], "hi": [1, 1, 1]}, "collide": "auto", "yaw": 90}])),
    ("prop name taken", _set("props", [{"name": "world", "file": "props/p.vox", "voxel": 0.25,
                                        "bounds": {"lo": [0, 0, 0], "hi": [1, 1, 1]}}])),
    ("zone box", _set("zones", [{"name": "z", "box": {"lo": [0, 0, 0], "hi": [0, 1, 1]}}])),
    ("interactable prompt", _set("interactables", [{"name": "i", "position": [0, 0, 0], "prompt": "x" * 41}])),
    ("interactable nodes", _set("interactables", [{"name": "i", "position": [0, 0, 0], "nodes": [""]}])),
    ("logic key", _set("logic", {"zones": {}})),
    ("logic hud", _set("logic", {"hud": [{"icon": "star", "label": "Stars"}]})),
    ("logic palettes", _set("logic", {"palettes": {"wood": ["#fff"]}})),
    ("logic min_app", _set("logic", {"min_app": "1.2"})),
    ("logic name", _set("logic", {"things": {"bad-name": {}}})),
    ("npc avatar", _set("npcs", [{"name": "n", "position": [0, 0, 0], "avatar": "robot"}])),
    ("npc speed", _set("npcs", [{"name": "n", "position": [0, 0, 0], "speed": 7}])),
    ("npc visible", _set("npcs", [{"name": "n", "position": [0, 0, 0], "visible": 1}])),
    ("nav", _set("nav", {"points": [[0, 0, 0]], "links": [[0, 0]]})),
    ("set grid", _set("sets", [{"name": "s", "models": [{"name": "m", "file": "sets/s/m.vox", "voxel": 0.25,
                                                        "bounds": {"lo": [0, 0, 0], "hi": [1, 1, 1]}}],
                                "grid": {"at": [0, 0, 0], "columns": 20, "rows": 20, "step": [1, 1]}}])),
    ("set initial", _set("sets", [{"name": "s", "models": [{"name": "m", "file": "sets/s/m.vox", "voxel": 0.25,
                                                           "bounds": {"lo": [0, 0, 0], "hi": [1, 1, 1]}}],
                                   "positions": [[0, 0, 0]], "initial": "other"}])),
    ("canvas size", _set("canvases", [{"name": "c", "position": [0, 0, 0], "size": [40, 1, 1], "voxel": 0.25,
                                       "palette": ["#ffffff"]}])),
    ("canvas yaw", _set("canvases", [{"name": "c", "position": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.25,
                                      "palette": ["#ffffff"], "yaw": 45}])),
    ("canvas palette", _set("canvases", [{"name": "c", "position": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.25,
                                          "palette": "wood"}])),
    ("canvas initial", _set("canvases", [{"name": "c", "position": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.25,
                                          "palette": ["#ffffff"], "initial": "../c.vox"}])),
    ("seat position", _set("seats", [{"name": "s", "position": [0, 0]}])),
    ("seat height", _set("seats", [{"name": "s", "position": [0, 0.5, 0], "height": 2.5}])),
    ("seat height bool", _set("seats", [{"name": "s", "position": [0, 0.5, 0], "height": True}])),
    ("seat twice", _set("seats", [{"name": "s", "position": [0, 0.5, 0]}] * 2)),
    ("seats old", lambda d: (d.update(version=8), d.update(seats=[{"name": "s", "position": [0, 0.5, 0]}]))),
    ("districts old", lambda d: (d.update(version=8), d.update(districts=[dict(_TILE)]))),
    ("districts list", _set("districts", {"a": _TILE})),
    ("districts object", _set("districts", ["a"])),
    ("district key", _set("districts", [{**_TILE, "colour": 1}])),
    ("district folder", _set("districts", [{"id": "a"}])),
    ("district folder outside", _set("districts", [{**_TILE, "folder": "districts/../../a"}])),
    ("district id", _set("districts", [{**_TILE, "id": "a b"}])),
    ("district id number", _set("districts", [{**_TILE, "id": 4}])),
    ("district twice", _set("districts", [_TILE, _TILE])),
    ("district load", _set("districts", [{**_TILE, "load": 0}])),
    ("district free", _set("districts", [{**_TILE, "free": True}])),
    ("district free under load", _set("districts", [{**_TILE, "load": 100, "free": 50}])),
    ("district covers", _set("districts", [{**_TILE, "covers": "b"}])),
    ("district covers many", _set("districts", [{**_TILE, "covers": [f"d{i}" for i in range(65)]}])),
    ("district covers twice", _set("districts", [{**_TILE, "covers": ["b", "b"]}])),
    ("district covers itself", _set("districts", [{**_TILE, "covers": ["a"]}])),
    ("district covers unknown", _set("districts", [{**_TILE, "covers": ["ghost"]}])),
    ("district covers loop", _set("districts", [{**_TILE, "covers": ["b"]}, {**_TILE, "id": "b", "covers": ["c"]},
                                                {**_TILE, "id": "c", "covers": ["b"]}])),
    ("traffic old", lambda d: (d.update(version=8), d.update(traffic=[dict(_LANE)]))),
    ("traffic list", _set("traffic", {"ring": _LANE})),
    ("traffic key", _set("traffic", [{**_LANE, "colour": 1}])),
    ("traffic name", _set("traffic", [{**_LANE, "name": "a b"}])),
    ("traffic path", _set("traffic", [{**_LANE, "path": [[0, 0, 0]]}])),
    ("traffic path point", _set("traffic", [{**_LANE, "path": [[0, 0, 0], [1, 0]]}])),
    ("traffic path same", _set("traffic", [{**_LANE, "path": [[0, 0, 0], [0.000001, 0, 0]], "loop": False}])),
    ("traffic loop same", _set("traffic", [{**_LANE, "path": [[0, 0, 0], [1, 0, 0], [0, 0, 0]]}])),
    ("traffic speed", _set("traffic", [{**_LANE, "speed": 100}])),
    ("traffic speed bool", _set("traffic", [{**_LANE, "speed": True}])),
    ("traffic count", _set("traffic", [{**_LANE, "count": 2.0}])),
    ("traffic loop", _set("traffic", [{**_LANE, "loop": 1}])),
    ("traffic models", _set("traffic", [{**_LANE, "models": []}])),
    ("traffic models list", _set("traffic", [{**_LANE, "models": "cab"}])),
    ("traffic twice", _set("traffic", [_LANE, _LANE])),
    ("traffic model collide", _set("traffic", [{**_LANE, "models": [{**_CAB, "collide": "auto"}]}])),
    ("traffic model file", _set("traffic", [{**_LANE, "models": [{**_CAB, "file": "cab.glb"}]}])),
]


def kit_fixture() -> str:
    srgb = [srgb_to_linear(f"#{c:02x}0000")[0].hex() for c in range(256)]
    messages = []
    for what, change in BROKEN:
        doc = _lights_doc()
        change(doc)
        try:
            voxspace.check(copy.deepcopy(doc))
        except voxspace.VoxSpaceError as e:
            messages.append({"what": what, "doc": doc, "message": str(e)})
        else:
            raise SystemExit(f"parity_fixtures: {what!r} did not break the source")
    return json.dumps({"srgb": srgb, "messages": messages}, indent=1, ensure_ascii=False) + "\n"


# ---------------------------------------------------------------------------
# Sources
# ---------------------------------------------------------------------------


def _neon_case(folder: Path) -> None:
    """Neon across layers, water, glow lights, every collider, portals,
    panes, props, a far layer, whole numbers and text past ASCII."""
    pal = Palette()
    stone = pal.add("stone", "#8a8f99")
    dark = pal.add("dark", "#3b3f47")
    water = pal.add("water", "#2f6fb5", "water", flow=(0.5, -0.25))
    still = pal.add("still", "#3a86c8", "water")
    lamp = pal.add("lamp", "#ffd27f", "glow", light={"range": 4, "flicker": 0.3})
    pink = pal.add("pink", "#ff3df2", "glow", neon={"strength": 2, "spill": {"radius": 1.5, "strength": 1.5},
                                                     "anim": {"kind": "blink", "speed": 1.5}})
    holo = pal.add("holo", "#55ffee", "glow", neon={"holo": True, "anim": "pulse"})
    glow = pal.add("glow", "#fff5c0", "glow")
    g = VoxelGrid((-4, 0, -4), (4, 2.5, 4), 0.25, pal)
    g.box((-4, 0, -4), (4, 0.25, 4), checker(stone, dark, 4))
    g.box((-4, 0.25, -4), (4, 2, -3.75), stone)  # back wall
    g.box((-4, 0.25, -4), (-3.75, 1.5, 4), dark)  # side wall
    g.box((1, 0, 1), (3, 0.25, 3), 0)  # a pool
    g.box((1, 0, 1), (2, 0.25, 3), water)
    g.box((2, 0, 1), (3, 0.25, 3), still)
    g.box((-1, 0.25, -1), (0, 1.25, 0), stone)  # a pillar
    g.box((-1, 1.25, -1), (0, 1.5, 0), lamp)
    g.box((-3, 1, -3.75), (-1, 1.25, -3.5), pink)
    g.box((0.5, 0.5, -3.75), (1.5, 1.5, -3.5), holo)
    g.box((-3.75, 0.5, 2), (-3.5, 0.75, 3), glow)
    world = voxspace._grid_entry(folder, "voxels", "world", g)

    spal = Palette()
    cyan = spal.add("cyan", "#28e0ff", "glow", neon={"strength": 3, "spill": 1, "anim": "scroll"})
    blink = spal.add("blink", "#ff3df2", "glow", neon={"strength": 2, "anim": {"kind": "blink", "speed": 1.5}})
    s = VoxelGrid((-2.0625, 1.5, -3.5), (2.0625, 2.0, -3.375), 0.125, spal)
    s.box((-2, 1.625, -3.5), (2, 1.75, -3.375), cyan)
    s.box((-2, 1.75, -3.5), (-1, 1.875, -3.375), blink)
    signs = voxspace._grid_entry(folder, "voxels", "signs", s)

    far = VoxelGrid((-4, 0, -4), (4, 2.5, 4), 0.5, pal)
    far.v[:] = g.downsampled(2).v
    far_entry = voxspace._grid_entry(folder, "voxels", "far", far)

    ppal = Palette()
    wood = ppal.add("wood", "#a0703c")
    bulb = ppal.add("bulb", "#ff9f40", "glow", neon={"strength": 1.5, "spill": 0.5})
    p = VoxelGrid((-0.25, 0, -0.25), (0.25, 0.75, 0.25), 0.125, ppal)
    p.box((-0.25, 0, -0.25), (0.25, 0.5, 0.25), wood)
    p.box((-0.125, 0.5, -0.125), (0.125, 0.75, 0.125), bulb)
    crate = voxspace._grid_entry(folder, "props", "crate", p)
    q = VoxelGrid((0, 0, 0), (1, 0.5, 1), 0.25, ppal)
    q.box((0, 0, 0), (1, 0.5, 1), wood)
    step = voxspace._grid_entry(folder, "props", "step", q)

    world["collide"] = "auto"
    world["bounds"]["lo"] = [-4, 0, -4]  # whole numbers stay whole in the kit
    signs["collide"] = "none"
    far_entry.update(collide="none", visible_from=12, chunk=8)
    doc = {
        "format": "webspace-voxspace", "version": 9,
        "manifest": {"title": "Neon fixture ✓", "description": "Zürich at night", "spawn": "start"},
        "budget": {"triangles": 40000},
        "materials": {"voxel": {"rough": 1, "metal": 0}, "water": {"rough": 0.1, "alpha": 0.5, "grain": False},
                      "glow": {"emissive": [1, 1, 1], "rough": 0.5}},
        "layers": [world, signs, far_entry],
        "lights": [
            {"name": "lamp", "type": "point", "position": [2, 2, 2], "energy": 2, "range": 5, "pulse": 2},
            {"name": "spot", "type": "spot", "position": [-2, 2.5, 1.5], "yaw": 30, "pitch": -60, "angle": 40,
             "shadow": True, "night_only": True, "color": "#A0C8FF"},
        ],
        "colliders": [
            {"name": "crate_box", "box": {"center": [3, 0.5, -2], "size": [1, 1, 1]}, "yaw": 45},
            {"name": "barrel", "cylinder": {"base": [-2, 0.25, 2], "radius": 0.5, "height": 1}},
            {"name": "ball", "sphere": {"center": [0, 3, 3], "radius": 0.75}},
            {"name": "ramp", "hull": {"center": [2, 0.25, 0],
                                      "points": [[-1, 0, 1], [1, 0, 1], [-1, 0, -1], [1, 0, -1], [-1, 0.5, -1],
                                                 [1, 0.5, -1]]}, "yaw": -90},
        ],
        "spawns": [{"name": "start", "title": "Start", "position": [0, 0.25, 3]},
                   {"name": "side", "title": "Seite ü", "position": [-3, 0.25, 0], "yaw": 90}],
        "seats": [{"name": "chair", "position": [1, 0.75, 1], "yaw": 45, "height": 0.6},
                  {"name": "stool", "position": [-1, 0.7, 2]}],
        "portals": [
            {"name": "home", "uri": "../plaza", "title": "Plaza ✓", "position": [3, 0.25, 3.5], "yaw": 180,
             "size": [1.5, 2.5, 0.25], "style": {"frame": "arch", "surface": "swirl", "color": "#8fb6ff",
                                                  "label": "Zürich", "scroll": [0.5, 0], "future": 1}},
            {"name": "back", "uri": "../gallery#door", "position": [-3, 0.25, -3]},
        ],
        "views": [{"name": "start", "eye": [0, 1.7, 3.5], "target": [0, 1, -3]}],
        "props": [dict(crate, position=[1, 0.25, -1], yaw=90),
                  dict(step, position=[-2, 0.25, -2], collide="auto")],
        "panes": [{"name": "board", "position": [0, 1.25, -3.6], "size": [2, 1], "yaw": 180, "pitch": 15},
                  {"name": "board", "position": [3.6, 1.25, 0], "size": [1.5, 1], "yaw": -90}],
    }
    voxspace.save(folder, doc)


def _open_case(folder: Path) -> None:
    """Open edges, the default materials, neon with no spill and a shared
    animation, a layer that starts away from the origin."""
    pal = Palette()
    grass = pal.add("grass", "#6aa84f")
    sign = pal.add("sign", "#ffee55", "glow", neon={"anim": "flicker"})
    sign2 = pal.add("sign2", "#ee55ff", "glow", neon={"anim": "flicker", "strength": 0.5})
    g = VoxelGrid((10.5, -1, 20), (14.5, 1, 24), 0.5, pal)
    g.box((10.5, -1, 20), (14.5, -0.5, 24), grass)
    g.box((11, -0.5, 21), (12, 0, 21.5), sign)
    g.box((13, -0.5, 22), (14, 0.5, 22.5), sign2)
    world = voxspace._grid_entry(folder, "voxels", "world", g)
    doc = {"format": "webspace-voxspace", "version": 9, "manifest": {"title": "Open"}, "edges": "open",
           "layers": [world],
           "colliders": [{"name": "ground", "box": {"center": [12.5, -0.75, 22], "size": [4, 0.5, 4]}}],
           "spawns": [{"name": "start", "position": [12.5, -0.5, 23.5]}],
           "nav": {"points": [[11, -0.5, 21], [12.5, -0.5, 23.25], [14.0, -0.5, 21.5]], "links": [[0, 1], [1, 2]]}}
    voxspace.save(folder, doc)


def _traffic_case(folder: Path) -> None:
    """Traffic lanes (0.4.0 M24-B): a looping lane of two models (one with
    an animated neon sign, after a neon layer, so the animation table
    carries on), and a back-and-forth lane."""
    pal = Palette()
    road = pal.add("road", "#2a2a33")
    stripe = pal.add("stripe", "#30e0ff", "glow", neon={"anim": "pulse"})
    g = VoxelGrid((-2, -0.5, -2), (22, 0, 22), 0.5, pal)
    g.box((-2, -0.5, -2), (22, 0, 22), road)
    g.box((-2, -0.5, 9.5), (22, 0, 10.5), stripe)
    world = voxspace._grid_entry(folder, "voxels", "world", g)
    world["collide"] = "auto"

    def car(colour: str, length: float, sign: bool) -> VoxelGrid:
        p = Palette()
        body = p.add("body", colour)
        c = VoxelGrid((-0.5, 0, -length / 2), (0.5, 0.75, length / 2), 0.25, p)
        c.box((-0.5, 0, -length / 2), (0.5, 0.5, length / 2), body)
        if sign:
            lamp = p.add("lamp", "#ff40a0", "glow", neon={"anim": "blink", "strength": 1.5})
            c.box((-0.25, 0.5, -0.25), (0.25, 0.75, 0.25), lamp)
        return c

    models = {"cab": car("#ffd030", 1.5, True), "van": car("#e0e4f0", 2.0, False)}
    ring = [voxspace._grid_entry(folder, "traffic/ring", n, m) for n, m in models.items()]
    shuttle = [voxspace._grid_entry(folder, "traffic/shuttle", "pod", car("#40ff90", 1.0, False))]
    for m in ring + shuttle:
        m["collide"] = "none"
    doc = {"format": "webspace-voxspace", "version": 9,
           "manifest": {"title": "Traffic", "environment": {
               "skybox": {"preset": "night", "horizon": "city", "skyline": "megacity"},
               "weather": {"rain": 0.65, "wind": 6, "wind_yaw": 30}}},
           "layers": [world],
           "spawns": [{"name": "start", "position": [10, 0, 10]}],
           "traffic": [
               {"name": "ring", "path": [[0, 0, 0], [20, 0, 0], [20, 0, 20], [0, 0, 20.000001]], "speed": 12.5,
                "count": 24, "models": ring},
               {"name": "shuttle", "path": [[0, 6, 5], [20, 6.333333, 5]], "speed": 3, "count": 2, "loop": False,
                "models": shuttle}]}
    voxspace.save(folder, doc)


def _districts_case(folder: Path) -> None:
    """Districts: a near tile over a coarse one, one with a prop,
    a traffic lane, a glow light and a ramp (its hull numbered after the
    base scene's), nav made from every district's colliders and edge walls
    round them all."""
    pal = Palette()
    floor = pal.add("floor", "#8a8f99")
    lamp = pal.add("lamp", "#ffd27f", "glow", light={"range": 4})
    sign = pal.add("sign", "#ff3df2", "glow", neon={"anim": "pulse"})
    ramp = [[-1, 0, 1], [1, 0, 1], [-1, 0, -1], [1, 0, -1], [-1, 0.5, -1], [1, 0.5, -1]]

    def source(sub: str, grid: VoxelGrid, **more) -> None:
        where = folder / sub
        where.mkdir(parents=True, exist_ok=True)
        layer = {**voxspace._grid_entry(where, "voxels", "tile", grid), "collide": more.pop("collide", "auto")}
        voxspace.save(where, {"format": "webspace-voxspace", "version": 9, "layers": [layer], **more})

    near = VoxelGrid((4, -0.5, -4), (12, 2, 4), 0.5, pal)
    near.box((4, -0.5, -4), (12, 0, 4), floor)
    near.box((9, 0, 1), (10, 1.5, 2), floor)
    near.box((9, 1.5, 1), (10, 2, 2), lamp)
    crate = VoxelGrid((0, 0, 0), (0.5, 0.5, 0.5), 0.25, pal)
    crate.box((0, 0, 0), (0.5, 0.25, 0.5), floor)
    crate.box((0, 0.25, 0), (0.5, 0.5, 0.5), sign)
    where = folder / "districts" / "east"
    source("districts/east", near,
           budget={"triangles": 5000},
           props=[{**voxspace._grid_entry(where, "props", "crate", crate), "position": [6, 0, -2.5], "yaw": 30}],
           colliders=[{"name": "slope", "hull": {"center": [7, 0, 2], "points": ramp}, "yaw": 45}],
           lights=[{"name": "post", "position": [5, 2, 0], "range": 5}],
           traffic=[{"name": "carts", "path": [[5, 0, -3], [11, 0, -3]], "speed": 2, "count": 3, "loop": False,
                     "models": [{**voxspace._grid_entry(where, "traffic/carts", "cart", crate), "collide": "none"}]}])
    far = VoxelGrid((4, -1, -4), (12, 2, 4), 1.0, pal)
    far.box((4, -1, -4), (12, 0, 4), floor)
    source("districts/east_far", far, collide="none")
    west = VoxelGrid((-12, -0.5, -4), (-4, 0, 4), 0.5, pal)
    west.box((-12, -0.5, -4), (-4, 0, 4), floor)
    source("districts/west", west)
    pad = VoxelGrid((-4, -0.5, -4), (4, 0, 4), 0.5, pal)
    pad.box((-4, -0.5, -4), (4, 0, 4), floor)
    voxspace.save(folder, {
        "format": "webspace-voxspace", "version": 9, "manifest": {"title": "Districts", "minClient": "0.4.0"},
        "layers": [{**voxspace._grid_entry(folder, "voxels", "world", pad), "collide": "auto"}],
        "colliders": [{"name": "ramp", "hull": {"center": [0, 0, -2], "points": ramp}}],
        "spawns": [{"name": "start", "position": [0, 0, 3]}],
        "nav": "auto",
        "districts": [{"id": "east_far", "folder": "districts/east_far", "load": 350, "free": 420},
                      {"id": "east", "folder": "districts/east", "load": 60, "covers": ["east_far"]},
                      {"id": "west", "folder": "districts/west", "load": 60.5, "free": 90}]})


def _logic_case(folder: Path) -> None:
    """Everything that goes to logic.json and beside it: zones,
    interactables, NPCs, prop sets (positions and a grid), canvases, the
    logic sections, nav made from the colliders, a blueprint picture, a
    thumbnail and the triangle budget given as a fraction."""
    pal = Palette()
    floor = pal.add("floor", "#b8a27a")
    wall = pal.add("wall", "#6d7280")
    g = VoxelGrid((-8, 0, -8), (8, 3, 8), 0.5, pal)
    g.box((-8, 0, -8), (8, 0.5, 8), floor)
    g.box((-2, 0.5, -2), (2, 2.5, -1.5), wall)
    g.box((3, 0.5, 3), (5, 1, 5), wall)  # a step up
    world = voxspace._grid_entry(folder, "voxels", "world", g)
    spal = Palette()
    soil = spal.add("soil", "#5a3d22")
    leaf = spal.add("leaf", "#4caf50")
    bulb = spal.add("bulb", "#fff1a8", "glow", light={"range": 3})
    a = VoxelGrid((-0.5, 0, -0.5), (0.5, 0.5, 0.5), 0.25, spal)
    a.box((-0.5, 0, -0.5), (0.5, 0.25, 0.5), soil)
    b = VoxelGrid((-0.5, 0, -0.5), (0.5, 0.75, 0.5), 0.25, spal)
    b.box((-0.5, 0, -0.5), (0.5, 0.25, 0.5), soil)
    b.box((-0.25, 0.25, -0.25), (0.25, 0.5, 0.25), leaf)
    b.box((-0.25, 0.5, -0.25), (0, 0.75, 0), bulb)
    plots = [voxspace._grid_entry(folder, "sets/plots", "bare", a), voxspace._grid_entry(folder, "sets/plots", "leafy", b)]
    (folder / "blueprints").mkdir()
    bp = np.zeros((4, 3, 4), np.uint8)  # canvas cells (x, y up, z), colour i = palette entry i - 1
    bp[:, 0, :] = 1
    bp[1:3, 1, 1:3] = 2
    bp[1, 2, 1] = 3
    cubes = np.ascontiguousarray(bp.transpose(0, 2, 1)[:, ::-1, :])  # file cube (x, size_z - 1 - z, y)
    rgba = [(200, 60, 60, 255), (240, 200, 80, 255), (60, 120, 220, 255)] + [(0, 0, 0, 255)] * 253
    (folder / "blueprints" / "hut.vox").write_bytes(voxspace.write_vox_world(cubes, (0, 0, 0), rgba))
    (folder / "canvases").mkdir()
    (folder / "canvases" / "start.vox").write_bytes((folder / "blueprints" / "hut.vox").read_bytes())
    (folder / "thumbnail.png").write_bytes(b"\x89PNG\r\n\x1a\n")  # only its name counts
    doc = {
        "format": "webspace-voxspace", "version": 9,
        "manifest": {"description": "Logic", "title": "Logic fixture", "logic": "rules/logic.json", "min_app": "0.4.0"},
        "budget": {"triangles": 9000.7},
        "layers": [world],
        "spawns": [{"name": "start", "position": [0, 0.5, 6]}],
        "views": [{"name": "start", "eye": [0, 2, 7], "target": [0, 1, 0], "fov": 50}, {"name": "top", "eye": [0.5, 12, 0.25],
                                                                                         "target": [0, 0, 0]}],
        "zones": [{"name": "yard", "box": {"lo": [-8, 0, -8], "hi": [8, 3, 8]}}],
        "interactables": [{"name": "bell", "position": [1, 1, 1], "range": 2, "prompt": "Ring ✓", "nodes": ["bell_node"]},
                          {"name": "gate", "position": [-3, 1, 0]}],
        "logic": {"things": {"floor": {"nodes": ["world"], "visible": True}}, "hud": [{"icon": "star", "label": "Stars", "value": "me.stars"}],
                  "palettes": {"warm": ["#c83c3c", "#f0c850", "#3c78dc"]}, "min_app": "0.4.0", "sounds": {}},
        "npcs": [{"name": "ada", "position": [-4, 0.5, 4], "yaw": 90, "title": "Ada", "avatar": "builtin:ada",
                  "speed": 1, "range": 3, "notice": 5, "prompt": "Talk", "look_at_players": True},
                 {"name": "hen", "position": [4.25, 0.5, -4], "model": "npcs/hen.glb", "visible": False}],
        "nav": "auto",
        "sets": [{"name": "plots", "models": plots, "grid": {"at": [-6, 0.5, -6], "columns": 3, "rows": 2, "step": [1.5, 1.5]},
                  "initial": "bare", "prompts": {"bare": "Plant"}, "labels": [], "yaw": 0},
                 {"name": "beds", "models": plots[:1], "positions": [[5, 0.5, -6], [6, 0.5, -6]], "range": 2.5}],
        "canvases": [{"name": "bench", "position": [-1, 0.5, 2], "size": [4, 3, 4], "voxel": 0.25, "palette": "warm",
                      "yaw": 90, "builders": "everyone", "prompt": "Build", "range": 3, "initial": "canvases/start.vox"},
                     {"name": "wall", "position": [2, 0.5, 2], "size": [4, 2, 1], "voxel": 0.5,
                      "palette": ["#ffffff", "#000000"]}],
    }
    voxspace.save(folder, doc)


def _pieces_case(folder: Path) -> None:
    """Every piece of the library (pieces.py), turned by quarter and odd
    angles, wired together by When/Then steps, beside the creator's own
    rules.json (which includes the pieces'), the editor's settings and a
    prop that came from a stamp."""
    pal = Palette()
    grass = pal.add("grass", "#5c9a48")
    g = VoxelGrid((-20, -0.5, -20), (20, 0, 20), 0.5, pal)
    g.box((-20, -0.5, -20), (20, 0, 20), grass)
    world = voxspace._grid_entry(folder, "voxels", "world", g)
    tpal = Palette()
    trunk = tpal.add("trunk", "#6b4a2b")
    leaf = tpal.add("leaf", "#3f8f3a")
    t = VoxelGrid((-0.5, 0, -0.5), (0.5, 2, 0.5), 0.25, tpal)
    t.box((-0.25, 0, -0.25), (0.25, 1, 0.25), trunk)
    t.box((-0.5, 1, -0.5), (0.5, 2, 0.5), leaf)
    tree = {**voxspace._grid_entry(folder, "props", "tree", t), "position": [-14, 0, 14], "stamp": "oak"}
    (folder / "logic").mkdir()
    (folder / "logic" / "rules.json").write_text(json.dumps({
        "format": "webspace-rules/1", "include": ["pieces.json"], "vars": {"rings": 0},
        "rules": [{"when": "emit", "name": "rang", "do": [{"add": "rings"}]}]}, indent=2) + "\n", encoding="utf-8", newline="\n")
    pieces_list = [
        {"kind": "spawn", "name": "arrive", "position": [0, 0, 12], "yaw": 180, "settings": {"title": "Gate"}},
        {"kind": "spawn", "name": "pond", "position": [-12, 0, -12]},
        {"kind": "portal", "name": "home", "position": [0, 0, 18], "yaw": 180,
         "settings": {"address": "../plaza", "frame": "ring", "colour": "#ff8040"}},
        {"kind": "sign_board", "name": "hello", "position": [4, 0, 10], "yaw": 45,
         "settings": {"text": "Welcome to the park", "size": "small", "mount": "post"}},
        {"kind": "block_letters", "name": "title", "position": [0, 0, -16], "yaw": 30,
         "settings": {"text": "PARK 2", "style": "flat", "size": "small", "colour": "#e04040"}},
        {"kind": "notice_board", "name": "news", "position": [-6, 0, 10], "yaw": 135,
         "settings": {"title": "Today", "text": "Picnic at noon.\n\n- bring a blanket"}},
        {"kind": "lamp", "name": "lamp1", "position": [6, 0, 6], "yaw": 90,
         "settings": {"night_only": True, "flicker": True, "on": False}},
        {"kind": "neon_sign", "name": "cafe", "position": [10, 2, -8], "yaw": 270,
         "settings": {"text": "CAFE", "anim": "scroll", "colour": "#40e0ff"}},
        {"kind": "sound_spot", "name": "birds", "position": [-10, 0, 0], "settings": {"sound": "whoosh", "radius": 3.5}},
        {"kind": "npc", "name": "pip", "position": [-4, 0, 4], "yaw": 60,
         "settings": {"lines": ["Hi!", "Nice day."], "order": "random", "wander": 4, "lead_to": [-12, 0, -12]}},
        {"kind": "button", "name": "bell", "position": [2, 0, -2], "yaw": 180,
         "settings": {"prompt": "Ring", "press": [
             {"do": "sound", "sound": "chime"}, {"do": "toast", "text": "Ding, {{player.name}}!"},
             {"do": "open_door", "door": "gate"}, {"do": "light_on", "piece": "lamp1"},
             {"do": "emit", "event": "rang"}, {"do": "start_timer", "seconds": 4}],
             "timer_ends": [{"do": "close_door", "door": "gate"}, {"do": "light_off", "piece": "lamp1"},
                            {"do": "sound", "sound": "chime"}]}},
        {"kind": "door", "name": "gate", "position": [8, 0, -2], "yaw": 270,
         "settings": {"style": "vanish", "open_for": 10}},
        {"kind": "pad", "name": "plate", "position": [-2, 0, -6], "yaw": 15,
         "settings": {"step_on": [{"do": "add_score", "game": "hunt", "by": 2}, {"do": "hide", "piece": "hello"},
                                  {"do": "teleport", "spawn": "pond"}],
                      "step_off": [{"do": "show", "piece": "hello"}]}},
        {"kind": "teleport_pad", "name": "jump", "position": [12, 0, 12], "settings": {"to": "arrive"}},
        {"kind": "coin_hunt", "name": "hunt", "position": [14, 0, 0], "yaw": 270,
         "settings": {"coins": [[12, 0, 4], [12.5, 1.25, -4], [16, 0, 8]], "respawn": 0, "colour": "#ffd040"}},
        {"kind": "race", "name": "dash", "position": [-16, 0, 6], "yaw": 90,
         "settings": {"checkpoints": [[-16, 0, -2], [-8, 0, -6]], "finish": [-16, 0, -14]}},
        {"kind": "field_of_plots", "name": "field", "position": [6, 0, -14], "yaw": 0,
         "settings": {"rows": 2, "columns": 4, "crop": "pumpkin", "start_coins": 12}},
        {"kind": "quiz_board", "name": "quiz", "position": [-14, 0, -18], "yaw": 0,
         "settings": {"title": "Park quiz", "seconds": 8, "questions": [
             {"q": "Ducks say?", "answers": ["Moo", "Quack"], "correct": 1}]}},
        {"kind": "scoreboard", "name": "best", "position": [18, 0, 4], "yaw": 270,
         "settings": {"game": "dash", "rows": 3, "title": "Fastest"}},
        {"kind": "build_bench", "name": "bench", "position": [-8, 0, 14], "yaw": 180,
         "settings": {"size": 8, "cube": "medium", "keep": False}},
    ]
    doc = {"format": "webspace-voxspace", "version": 9, "manifest": {"title": "Pieces"},
           "editor": {"camera": {"eye": [0, 12, 20], "target": [0, 0, 0]}, "grid": 0.5},
           "layers": [world], "props": [tree], "spawns": [{"name": "start", "position": [0, 0, 8]}],
           "pieces": pieces_list}
    voxspace.save(folder, doc)


CASES = {"neon": _neon_case, "open": _open_case, "logic": _logic_case, "pieces": _pieces_case,
         "traffic": _traffic_case, "districts": _districts_case}


def build_case(name: str, out: Path) -> None:
    """Writes source `name` into out/<name>/ and everything the kit builds
    from it into out/<name>/expected/ (scene.glb, space.json, logic.json,
    logic/nav.json, set models, views.json, blueprint pictures)."""
    folder = out / name
    if folder.exists():
        shutil.rmtree(folder)
    folder.mkdir(parents=True)
    CASES[name](folder)
    sources = {p.relative_to(folder) for p in folder.rglob("*") if p.is_file()}
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp) / name
        shutil.copytree(folder, work)
        if voxspace.build(work) != 0:
            raise SystemExit(f"parity_fixtures: case {name} does not build")
        for p in sorted(work.rglob("*")):
            rel = p.relative_to(work)
            if p.is_file() and rel not in sources:
                dest = folder / "expected" / rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(p.read_bytes())


def srgb_go() -> str:
    """srgb_table.go: the kit's srgb_to_linear for each channel value."""
    rows = "".join(f"\t{srgb_to_linear(f'#{c:02x}0000')[0].hex()},\n" for c in range(256))
    return ("// Code generated by tools/gltfgen/parity_fixtures.py; DO NOT EDIT.\n\n"
            "package voxbuild\n\n"
            "// srgbTable is the voxel kit's srgb_to_linear for each 8-bit channel value,\n"
            "// exactly as Python works it out (C's pow, which Go's math.Pow does not\n"
            "// always match in the last bit), from 0 to 255.\n"
            "var srgbTable = [256]float64{\n" + rows + "}\n")


def build(out_pyjson: Path = PYJSON, out_voxbuild: Path = VOXBUILD) -> list[Path]:
    """Writes every fixture; returns the files written."""
    out_pyjson.mkdir(parents=True, exist_ok=True)
    (out_pyjson / "format.json").write_text(format_fixture(), encoding="utf-8", newline="\n")
    data = out_voxbuild / "testdata"
    data.mkdir(parents=True, exist_ok=True)
    (data / "kit.json").write_text(kit_fixture(), encoding="utf-8", newline="\n")
    for name in CASES:
        build_case(name, data)
    (out_voxbuild / "voxel_grain.png").write_bytes(grain_png())
    (out_voxbuild / "srgb_table.go").write_text(srgb_go(), encoding="utf-8", newline="\n")
    files = [out_pyjson / "format.json", data / "kit.json", out_voxbuild / "voxel_grain.png",
             out_voxbuild / "srgb_table.go"]
    for name in CASES:
        files += sorted(p for p in (data / name).rglob("*") if p.is_file())
    return files


def main() -> int:
    for f in build():
        print(f"  {f.relative_to(ROOT)} ({f.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
