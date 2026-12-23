"""Voxel space sources: the default way to make a space (docs/voxel-spaces.md).

A voxel space source is a folder that a person, a script or a voxel editor
can read and write without running any code:

    my-space/
      voxspace.json        layers, colliders, spawns, portals, cameras, manifest,
                           and (v0.2) lights, props, zones, interactables, logic,
                           panes, (v0.3) npcs, nav and sets
      voxels/world.vox     one MagicaVoxel file per layer (Goxel, MagicaVoxel,
      voxels/foliage.vox   Avoyd and others open them)
      props/button.vox     small models that are their own node (logic moves them)
      sets/plots/soil.vox  prop set models (many copies; the build packs each to a .glb)
      logic/rules.json     the space's rules (docs/logic.md), read by wsd only
      logic/nav.json       NPC walking graph, written by the build ("nav": "auto")
      panes/board.json     pane documents (docs/panes.md), downloaded by apps

Pieces (signs, doors, NPCs, a coin hunt...) come from the piece library
(docs/pieces.md) and are placed by hand or in the app's editor.

`wsd build` (server/internal/voxbuild) reads a source, checks it and makes
the files a space serves. This module only writes sources: generators save
their scene as one (export_scene; `generate.py --export-voxspace DIR` keeps
it), and `new_space()` writes the starter template (`python tools/build.py
new-space DIR`).

    python tools/gltfgen/voxspace.py my-space --title "My space"

Layers are stored in .vox world space: one file cube is one layer cube, a
file may hold several models placed by the scene graph (translations
only), and big layers are split into models of at most 256 cubes a side.
File axes are Z up and Y away from the viewer; in a space Y is up and -Z
is forward, so what faces the viewer in the editor faces +Z (south).

Everything is deterministic: the same scene writes the same bytes on
every OS.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import pickle
import re
import struct
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

import contract
from gltfgen import r
from spacegen import SpaceScene
from voxel import AIR, Palette, VoxelGrid

FORMAT = "webspace-voxspace"
# What each version added is in docs/voxel-spaces.md; wsd reads them all. A
# scene that uses nothing newer is saved as 9, which servers from 0.4.0 build.
VERSION = 10
PLAIN_VERSION = 9
DISTRICT_FOLDER = "districts"
DISTRICT_JOBS_MAX = 4  # districts laid out at once: each holds its own voxels
SOURCE = "voxspace.json"
# logic{} holds these parts of logic.json; zones and interactables are
# placed with their own keys (an editor moves them like spawns).
LOGIC_KEYS = contract.SOURCE_LOGIC_SECTIONS + contract.SOURCE_LOGIC_VALUES


class VoxSpaceError(ValueError):
    """A scene that cannot be saved as a source; the message says what to fix."""


# ---------------------------------------------------------------------------
# .vox world files (one per layer)
# ---------------------------------------------------------------------------


def _string(s: str) -> bytes:
    b = s.encode("utf-8")
    return struct.pack("<i", len(b)) + b


def _dict(d: dict[str, str]) -> bytes:
    return struct.pack("<i", len(d)) + b"".join(_string(k) + _string(v) for k, v in d.items())


def _chunk(cid: bytes, body: bytes, children: bytes = b"") -> bytes:
    return struct.pack("<4sii", cid, len(body), len(children)) + body + children


def write_vox_world(cubes: np.ndarray, corner: tuple[int, int, int], rgba: list[tuple[int, int, int, int]]) -> bytes:
    """A .vox file (version 150 with a scene graph) holding `cubes`, a
    (x, y, z-up) array of colour indexes in file axes whose low corner sits
    at world cube `corner`. Cut into models of at most 256 a side, each
    trimmed to its cubes and placed by an nTRN translation; empty tiles are
    left out. `rgba` is the 255 colours for indexes 1..255."""
    models, places = [], []
    sx, sy, sz = cubes.shape
    for x0 in range(0, sx, contract.MAX_VOX_SIDE):
        for y0 in range(0, sy, contract.MAX_VOX_SIDE):
            for z0 in range(0, sz, contract.MAX_VOX_SIDE):
                tile = cubes[x0:x0 + contract.MAX_VOX_SIDE, y0:y0 + contract.MAX_VOX_SIDE, z0:z0 + contract.MAX_VOX_SIDE]
                pts = np.argwhere(tile != AIR)
                if not len(pts):
                    continue
                lo, hi = pts.min(axis=0), pts.max(axis=0) + 1
                part = tile[lo[0]:hi[0], lo[1]:hi[1], lo[2]:hi[2]]
                size = tuple(int(v) for v in part.shape)
                low = (corner[0] + x0 + int(lo[0]), corner[1] + y0 + int(lo[1]), corner[2] + z0 + int(lo[2]))
                # MagicaVoxel places a model by its centre, size // 2.
                places.append(tuple(low[k] + size[k] // 2 for k in range(3)))
                # XYZI order: z, then y, then x (as MagicaVoxel writes them).
                p = np.argwhere(part.transpose(2, 1, 0) != AIR)[:, ::-1]
                rows = np.column_stack([p, part[p[:, 0], p[:, 1], p[:, 2]]]).astype(np.uint8)
                models.append((size, rows))
    kids = b""
    for size, rows in models:
        kids += _chunk(b"SIZE", struct.pack("<3i", *size))
        kids += _chunk(b"XYZI", struct.pack("<i", len(rows)) + rows.tobytes())
    # Scene graph: root transform 0 -> group 1 -> (transform, shape) per model.
    shape_ids = [2 + 2 * i for i in range(len(models))]
    kids += _chunk(b"nTRN", struct.pack("<i", 0) + _dict({}) + struct.pack("<iiii", 1, -1, -1, 1) + _dict({}))
    kids += _chunk(b"nGRP", struct.pack("<i", 1) + _dict({}) + struct.pack("<i", len(models))
                   + b"".join(struct.pack("<i", i) for i in shape_ids))
    for i, (tx, ty, tz) in enumerate(places):
        node = shape_ids[i]
        kids += _chunk(b"nTRN", struct.pack("<i", node) + _dict({}) + struct.pack("<iiii", node + 1, -1, 0, 1)
                       + _dict({"_t": f"{tx} {ty} {tz}"}))
        kids += _chunk(b"nSHP", struct.pack("<i", node + 1) + _dict({}) + struct.pack("<ii", 1, i) + _dict({}))
    pal = list(rgba[:255]) + [(0, 0, 0, 255)] * (256 - min(len(rgba), 255))
    kids += _chunk(b"RGBA", bytes(c for colour in pal for c in colour))
    return b"VOX " + struct.pack("<i", 150) + _chunk(b"MAIN", b"", kids)


# ---------------------------------------------------------------------------
# Layers: VoxelGrid <-> .vox world
# ---------------------------------------------------------------------------
#
# A layer's `origin` (metres) is where the file's world point (0, 0, 0)
# lies in the space. File cube (X, Y, Z) is the space cube whose low corner
# is origin + voxel * (X, Z, -Y - 1).


def _grid_offsets(lo, origin, voxel: float) -> tuple[int, int, int]:
    """Whole cubes from the origin to the grid's low corner, per axis."""
    off = []
    for k in range(3):
        steps = (lo[k] - origin[k]) / voxel
        if abs(steps - round(steps)) > 1e-6:
            raise VoxSpaceError(f"bounds.lo {list(lo)} is not a whole number of {voxel} m cubes from the origin "
                                f"{list(origin)}")
        off.append(int(round(steps)))
    return off[0], off[1], off[2]


def layer_origin(lo, voxel: float) -> tuple[float, float, float]:
    """The origin to save a grid with: the space origin when the grid lines
    up with it (the editor's world origin is then the space's), otherwise
    the first cube corner past it (between 0 and one cube)."""
    out = []
    for v in lo:
        steps = v / voxel
        out.append(0.0 if abs(steps - round(steps)) < 1e-6 else r(v - voxel * math.floor(steps)))
    return out[0], out[1], out[2]


def grid_to_vox(grid: VoxelGrid, origin) -> bytes:
    off = _grid_offsets(grid.lo, origin, grid.voxel)
    nz = grid.shape[2]
    cubes = grid.v[:, :, ::-1].transpose(0, 2, 1)  # (X, Y, Z-up) with Y rising as z falls
    corner = (off[0], -off[2] - nz, off[1])
    rgba = [tuple(int(grid.palette.hex[i][j:j + 2], 16) for j in (1, 3, 5)) + (255,)
            for i in range(1, len(grid.palette))]
    return write_vox_world(cubes, corner, rgba)


# ---------------------------------------------------------------------------
# Colliders made from voxels
# ---------------------------------------------------------------------------


def auto_boxes(occupied: np.ndarray) -> list[tuple[tuple[int, int, int], tuple[int, int, int]]]:
    """Covers the True cells with few, non-overlapping boxes (cube index
    ranges, low inclusive, high exclusive): grow each box along x, then z,
    then y, so floors and walls become single slabs."""
    occ = occupied.copy()
    nx, ny, nz = occ.shape
    boxes = []
    for i, j, k in np.argwhere(occ):
        if not occ[i, j, k]:
            continue
        i2 = i + 1
        while i2 < nx and occ[i2, j, k]:
            i2 += 1
        k2 = k + 1
        while k2 < nz and occ[i:i2, j, k2].all():
            k2 += 1
        j2 = j + 1
        while j2 < ny and occ[i:i2, j2, k:k2].all():
            j2 += 1
        occ[i:i2, j:j2, k:k2] = False
        boxes.append(((int(i), int(j), int(k)), (int(i2), int(j2), int(k2))))
    return boxes


def add_auto_colliders(scene: SpaceScene, name: str, grid: VoxelGrid, offset=(0.0, 0.0, 0.0)) -> int:
    """Box colliders over the layer's solid cubes (water lets people wade),
    moved by `offset` metres (a prop's position)."""
    see_through = np.array([m == "water" for m in grid.palette.material], bool)
    boxes = auto_boxes((grid.v != AIR) & ~see_through[grid.v])
    if len(boxes) > contract.MAX_AUTO_BOXES:
        raise VoxSpaceError(f"layer {name}: {len(boxes)} collider boxes (at most {contract.MAX_AUTO_BOXES}); set its collide "
                            f"to \"none\" and move small decoration into its own layer, or add colliders by hand")
    v = grid.voxel
    for n, (a, b) in enumerate(boxes):
        centre = [offset[k] + grid.lo[k] + v * (a[k] + b[k]) / 2 for k in range(3)]
        size = [v * (b[k] - a[k]) for k in range(3)]
        scene.col_box(f"{name}_{n}", centre, size)
    return len(boxes)


# ---------------------------------------------------------------------------
# voxspace.json
# ---------------------------------------------------------------------------


def dumps(doc: dict) -> str:
    """voxspace.json text: 2-space JSON, short number lists on one line."""
    text = json.dumps(doc, indent=2, ensure_ascii=False)
    # [\n  1.0,\n  2.0\n] -> [1.0, 2.0] for lists of numbers (positions, colour numbers)
    return re.sub(r"\[\s+(-?[\d.e+-]+(?:,\s+-?[\d.e+-]+)*)\s+\]",
                  lambda m: "[" + ", ".join(p.strip() for p in m.group(1).split(",")) + "]", text) + "\n"


# ---------------------------------------------------------------------------
# Saving a scene as a source (generators, the template)
# ---------------------------------------------------------------------------


def _clean(values) -> list[float]:
    return [r(float(v)) for v in values]


def _picture_file(folder: Path, file: str | Path) -> str:
    """A picture's `file` in the source: a built-in one by name, else a copy
    in the source's pictures folder."""
    if str(file).startswith("builtin:"):
        return str(file)
    rel = f"pictures/{Path(file).name}"
    (folder / "pictures").mkdir(parents=True, exist_ok=True)
    (folder / rel).write_bytes(Path(file).read_bytes())
    return rel


def export_scene(scene: SpaceScene, manifest: dict, folder: Path, tri_max: int = contract.DEFAULT_SPACE_TRIANGLES,
                 collide: dict[str, str] | None = None, district: bool = False) -> None:
    """Saves a built SpaceScene as a source folder. Voxel layers and props
    become .vox files; colliders, spawns, portals, cameras, lights, zones,
    interactables and logic go to voxspace.json, and the logic's files
    (rules, sounds) are copied.
    `collide` picks "auto" per layer name (default "none": the scene's own
    colliders are saved)."""
    folder = Path(folder)
    if district:
        held = [what for what, has in (("spawn points", scene.spawns), ("portals", scene.links), ("views", scene.views),
                                       ("logic", scene.has_logic()), ("panes", scene.panes), ("pictures", scene.pictures),
                                       ("pieces", scene.pieces), ("a game", scene.game), ("credits", scene.credits),
                                       ("districts", scene.districts)) if has]
        if held:
            raise VoxSpaceError(f"district {folder.name} holds {', '.join(held)}: a district holds only world")
    (folder / "voxels").mkdir(parents=True, exist_ok=True)
    layers = []
    for layer in scene.voxel_layers:
        entry = _grid_entry(folder, "voxels", layer["name"], layer["grid"])
        entry["collide"] = (collide or {}).get(layer["name"], "none")
        if layer["from"] is not None:
            entry["visible_from"] = r(layer["from"])
        if layer["until"] is not None:
            entry["visible_until"] = r(layer["until"])
        if layer["chunk"] != 16.0:
            entry["chunk"] = r(layer["chunk"])
        layers.append(entry)
    colliders = []
    for c in scene.colliders:
        shape, item = c["shape"], {"name": c["name"]}
        if shape["type"] == "box":
            item["box"] = {"center": _clean(c["t"]), "size": _clean(shape["box"]["size"])}
        elif shape["type"] == "cylinder":
            h = shape["cylinder"]["height"]
            item["cylinder"] = {"base": _clean((c["t"][0], c["t"][1] - h / 2, c["t"][2])),
                                "radius": r(shape["cylinder"]["radius"]), "height": r(h)}
        elif shape["type"] == "sphere":
            item["sphere"] = {"center": _clean(c["t"]), "radius": r(shape["sphere"]["radius"])}
        else:
            item["hull"] = {"center": _clean(c["t"]), "points": [_clean(p) for p in scene.hulls[shape["hull"]][1]]}
        if c["yaw"] and shape["type"] in ("box", "convex"):
            item["yaw"] = r(c["yaw"])
        colliders.append(item)

    def placed(item: dict, extra: dict) -> dict:
        out = {"name": item["name"], **extra, "position": _clean(item["t"])}
        if item["yaw"]:
            out["yaw"] = r(item["yaw"])
        return out

    newest = (any(z["round"] for z in scene.zones) or any("touch" in st or "spin" in st for st in scene.sets)
              or scene.pictures or scene.credits or scene.game or "game" in (scene.logic or {})
              or any(p["kind"] == "picture" for p in scene.pieces))
    doc = {"format": FORMAT, "version": VERSION if newest else PLAIN_VERSION,
           "manifest": {k: v for k, v in manifest.items() if k not in ("format", "scene")},
           "budget": {"triangles": int(tri_max)}}
    if scene.voxel_materials is not None:
        doc["materials"] = scene.voxel_materials
    if scene.edges != "wall":
        doc["edges"] = scene.edges
    if scene.credits:
        doc["credits"] = [dict(c) for c in scene.credits]
    doc["layers"] = layers
    doc["colliders"] = colliders
    doc["spawns"] = [placed(s, {"title": s["title"]}) for s in scene.spawns]
    if scene.seats:
        doc["seats"] = [placed(st, {} if st["height"] == contract.DEFAULT_SEAT_HEIGHT else {"height": r(st["height"])})
                        for st in scene.seats]
    portals = []
    for ln in scene.links:
        p = placed(ln, {"uri": ln["uri"], "title": ln["title"]} if ln["title"] else {"uri": ln["uri"]})
        if ln["size"]:
            p["size"] = _clean(ln["size"])
        if ln.get("style"):
            p["style"] = dict(ln["style"])
        portals.append(p)
    doc["portals"] = portals
    doc["views"] = [{"name": v["name"], "eye": _clean(v["eye"]), "target": _clean(v["target"]), "fov": r(float(v["fov"]))}
                   for v in scene.views]
    if scene.lights:
        doc["lights"] = [dict(lt) for lt in scene.lights]
    if scene.props:
        (folder / "props").mkdir(parents=True, exist_ok=True)
        props = []
        for p in scene.props:
            entry = _grid_entry(folder, "props", p["name"], p["grid"])
            entry["position"] = _clean(p["t"])
            if p["yaw"]:
                entry["yaw"] = r(p["yaw"])
            entry["collide"] = "none"  # its boxes, if any, are saved with the colliders
            props.append(entry)
        doc["props"] = props
    if scene.pictures:
        doc["pictures"] = [placed(pic, {"file": _picture_file(folder, pic["file"]), "size": r(float(pic["size"])),
                                        **({"frame": pic["frame"]} if pic["frame"] else {}),
                                        **({"lit": True} if pic["lit"] else {})}) for pic in scene.pictures]
    if scene.zones:
        doc["zones"] = [{"name": z["name"], "box": {"lo": _clean(z["lo"]), "hi": _clean(z["hi"])},
                         **({"round": True} if z["round"] else {})} for z in scene.zones]
    if scene.interactables:
        items = []
        for it in scene.interactables:
            item = {"name": it["name"], "position": _clean(it["at"])}
            if it["range"] is not None:
                item["range"] = r(float(it["range"]))
            if it["prompt"]:
                item["prompt"] = it["prompt"]
            if it["nodes"]:
                item["nodes"] = list(it["nodes"])
            items.append(item)
        doc["interactables"] = items
    if scene.panes:
        items = []
        for pn in scene.panes:
            item = {"name": pn["name"], "position": _clean(pn["t"]), "size": _clean(pn["size"])}
            if pn["yaw"]:
                item["yaw"] = r(pn["yaw"])
            if pn["pitch"]:
                item["pitch"] = r(pn["pitch"])
            items.append(item)
        doc["panes"] = items
    if scene.logic:
        doc["logic"] = {k: scene.logic[k] for k in LOGIC_KEYS if scene.logic.get(k)}
    if scene.npcs:
        doc["npcs"] = [{"name": n["name"], "position": _clean(n["t"]), **({"yaw": r(n["yaw"])} if n["yaw"] else {}),
                        **{k: n[k] for k in contract.SOURCE_NPC_FIELDS if k in n}} for n in scene.npcs]
    if scene.nav is not None:
        doc["nav"] = scene.nav  # "auto" is made again on every build
    if scene.canvases:
        doc["canvases"] = [{"name": c["name"], "position": c["at"], **({"yaw": r(c["yaw"])} if c["yaw"] else {}),
                            **{k: v for k, v in scene.canvas_entry(c).items() if k in contract.SOURCE_CANVAS_FIELDS}}
                           for c in scene.canvases]
    if scene.sets:
        doc["sets"] = [{"name": st["name"],
                        "models": [_grid_entry(folder, f"sets/{st['name']}", m, grid) for m, grid in st["models"].items()],
                        **{k: st[k] for k in contract.SOURCE_SET_FIELDS if k in st}} for st in scene.sets]
    if scene.lanes:
        lanes = []
        for t in scene.lanes:
            models = []
            for m, grid in t["models"].items():
                entry = _grid_entry(folder, f"traffic/{t['name']}", m, grid)
                entry["collide"] = "none"
                models.append(entry)
            lane = {"name": t["name"], "path": [_clean(p) for p in t["path"]], "speed": r(t["speed"]),
                    "count": t["count"]}
            if not t["loop"]:
                lane["loop"] = False
            lane["models"] = models
            lanes.append(lane)
        doc["traffic"] = lanes
    if scene.districts:
        entries = []
        subs = [f"{DISTRICT_FOLDER}/{d['id']}" for d in scene.districts]
        _export_districts([(d["make"], folder / sub, d["tri_max"]) for d, sub in zip(scene.districts, subs)])
        for d, sub in zip(scene.districts, subs):
            entry = {"id": d["id"], "folder": sub}
            entry.update({k: r(float(d[k])) for k in ("load", "free") if d[k] is not None})
            if d["covers"]:
                entry["covers"] = list(d["covers"])
            entries.append(entry)
        doc["districts"] = entries
    if scene.game:
        doc["game"] = scene.game
    if scene.pieces:
        doc["pieces"] = list(scene.pieces)
    if scene.editor:
        doc["editor"] = scene.editor
    if district:
        doc = {k: doc[k] for k in contract.DISTRICT_KEYS if k in doc}
    for rel, data in sorted(scene.logic_files.items()):
        (folder / rel).parent.mkdir(parents=True, exist_ok=True)
        (folder / rel).write_bytes(data)
    (folder / SOURCE).write_text(dumps(doc), encoding="utf-8", newline="\n")


def _export_district(args: tuple) -> None:
    make, folder, tri_max = args
    scene = make()
    scene.build()
    export_scene(scene, {}, folder, tri_max, district=True)


def _export_districts(work: list[tuple]) -> None:
    """_export_district for each, a few processes at a time (each holds its
    own voxels); a `make` that does not pickle runs here."""
    jobs = min(len(work), DISTRICT_JOBS_MAX, os.cpu_count() or 1)
    if jobs > 1:
        try:
            pickle.dumps([w[0] for w in work])
        except (pickle.PicklingError, AttributeError, TypeError):
            jobs = 1
    if jobs < 2:
        for w in work:
            _export_district(w)
        return
    with ProcessPoolExecutor(max_workers=jobs) as pool:
        list(pool.map(_export_district, work))  # raises what a worker raised


def _grid_entry(folder: Path, sub: str, name: str, grid: VoxelGrid) -> dict:
    """Saves `grid` as sub/name.vox and returns its voxspace.json entry."""
    origin = layer_origin(grid.lo, grid.voxel)
    file = f"{sub}/{name}.vox"
    (folder / file).parent.mkdir(parents=True, exist_ok=True)
    (folder / file).write_bytes(grid_to_vox(grid, origin))
    entry = {"name": name, "file": file, "voxel": r(grid.voxel),
             "bounds": {"lo": _clean(grid.lo), "hi": _clean(grid.lo[k] + grid.shape[k] * grid.voxel for k in range(3))}}
    if any(origin):
        entry["origin"] = list(origin)
    mats = {}
    pal = grid.palette
    for i in range(1, len(pal)):
        kind = pal.material[i]
        if kind != "voxel":
            item = i
            if i in pal.flow:
                item = {"index": i, "flow": [r(v) for v in pal.flow[i]]}
            elif i in pal.light or i in pal.neon:
                item = {"index": i}
                if i in pal.light:
                    item["light"] = dict(pal.light[i]) or True
                if i in pal.neon:
                    item.update(pal.neon[i])
            mats.setdefault(kind, []).append(item)
    if mats:
        entry["materials"] = dict(sorted(mats.items()))
    return entry


# ---------------------------------------------------------------------------
# The starter template
# ---------------------------------------------------------------------------

STARTER_README = """# {title}

A voxel space (docs/voxel-spaces.md). `voxspace.json` lists the layers,
spawns, portals and cameras; each layer's cubes are in `voxels/*.vox`.

Edit the cubes in a voxel editor that opens MagicaVoxel files (Goxel,
MagicaVoxel, Avoyd): keep the palette, and keep models unrotated. Then
build and look:

    python tools/build.py space {path}
    python tools/build.py shots {path}
    cd server && go run ./cmd/wsd serve --dir {parent}
"""


def starter_scene(title: str, size: float = 32.0, voxel: float = 0.25) -> tuple[SpaceScene, dict]:
    """The new-space template: a lawn inside a low wall with a path, a
    paved square with a lamp and benches, a pond, a tree, and a stage with
    two steps. `size` is the lawn's width in metres (16 to 128)."""
    from voxel import noise, slabs, stripes
    if not 16 <= size <= 128:
        raise VoxSpaceError("size must be 16 to 128 metres")
    h = float(int(size) // 2)
    pal = Palette()
    grass = [pal.add(f"grass{i}", c) for i, c in enumerate(("#7fb069", "#76a862", "#88b872"))]
    stone = [pal.add(f"stone{i}", c) for i, c in enumerate(("#d9cdb8", "#cfc2ab", "#e2d7c4"))]
    wall = [pal.add(f"wall{i}", c) for i, c in enumerate(("#b9a68c", "#ad9a80"))]
    wood = [pal.add(f"wood{i}", c) for i, c in enumerate(("#a0714a", "#8f6340"))]
    dark = pal.add("iron", "#45464f")
    bark = pal.add("bark", "#6e4c35")
    bed = pal.add("pond_bed", "#7d8c74")
    water = pal.add("water", "#5aa7d6", "water")
    lamp = pal.add("lamp", "#fff0c8", "glow")
    g = VoxelGrid((-h - 1, -0.5, -h - 1), (h + 1, 6.0, h + 1), voxel, pal)

    g.box((-h - 1, -0.25, -h - 1), (h + 1, 0, h + 1), noise(grass, seed=3, cell=2))
    # low wall with a gap to the south, where people arrive
    for x0, z0, x1, z1 in ((-h - 1, -h - 1, h + 1, -h), (-h - 1, h, -1.5, h + 1), (1.5, h, h + 1, h + 1),
                           (-h - 1, -h, -h, h), (h, -h, h + 1, h)):
        g.box((x0, 0, z0), (x1, 0.75, z1), stripes(wall, width=1, axis="y"))
    # path from the gap to a paved square in the middle
    g.box((-1, -0.25, 3), (1, 0, h + 1), slabs(stone, size=4))
    g.cylinder((0, -0.25, 0), 4.0, 0.25, slabs(stone, size=4))
    # lamp in the middle of the square
    g.box((0, 0, 0), (0.25, 2.25, 0.25), dark)
    g.box((-0.25, 0, -0.25), (0.5, 0.25, 0.5), dark)
    g.box((-0.125, 2.25, -0.125), (0.375, 2.75, 0.375), lamp)
    g.box((-0.25, 2.75, -0.25), (0.5, 3.0, 0.5), dark)
    # two benches facing the lamp
    for sx in (-1, 1):
        x = sx * 3.0
        g.box((x - 0.25, 0.25, -1), (x + 0.25, 0.5, 1), stripes(wood, width=1, axis="z"))
        for z in (-0.75, 0.5):
            g.box((x - 0.25, 0, z), (x + 0.25, 0.25, z + 0.25), dark)
    # pond in the north-west: water one cube deep over a bed, in a stone rim
    px, pz = -h / 2, -h / 2
    g.ring((px, 0, pz), 2.5, 3.0, 0.25, stone[0])
    g.cylinder((px, -0.25, pz), 2.5, 0.25, water)
    g.cylinder((px, -0.5, pz), 2.5, 0.25, bed)
    # tree in the north-east (the leaves are their own layer)
    tx, tz = h / 2, -h / 2
    g.cylinder((tx, 0, tz), 0.375, 3.0, bark)
    # stage in the south-west with two 0.25 m steps
    sx0, sz0 = -h / 2 - 2, h / 2 - 2
    g.box((sx0, 0, sz0), (sx0 + 4, 0.5, sz0 + 3), slabs(wood, size=2))
    g.box((sx0 + 1, 0, sz0 + 3), (sx0 + 3, 0.25, sz0 + 3.5), wood[0])
    g.box((sx0 + 1, 0.25, sz0 + 3), (sx0 + 3, 0.5, sz0 + 3.25), wood[1])

    leaves_pal = Palette()
    leaf = [leaves_pal.add(f"leaf{i}", c) for i, c in enumerate(("#5f9e52", "#4f8c46", "#72b162"))]
    lv = VoxelGrid((tx - 3, 2, tz - 3), (tx + 3, 7, tz + 3), 0.5, leaves_pal)
    lv.ellipsoid((tx, 4.5, tz), (2.5, 2.0, 2.5), noise(leaf, seed=5), holes=0.15, seed=5)

    scene = SpaceScene("starter")
    scene.add_voxels("world", g)
    scene.add_voxels("foliage", lv)
    scene.spawn("start", "Start", (0, 0, h - 2))
    scene.view("start", (0, 1.7, h - 2), (0, 1.2, 0))
    scene.view("overview", (h * 0.9, h * 0.8, h * 0.9), (0, 0, 0), fov=55)
    manifest = {
        "title": title,
        "description": "A voxel space made from the starter template",
        "spawn": "start",
        "environment": {
            "gravity": -9.81,
            "sky_colors": {"top": "#7fb2e8", "horizon": "#dcecf7", "ground": "#8a9a7a"},
            "sun": {"yaw": 35, "elevation": 55, "color": "#fff4e0", "energy": 1.2},
            "ambient": {"color": "#e8f0ff", "energy": 0.6},
            "edges": "crisp",
            # The app's drawn sky (v0.2); v0.1 apps use the colours above.
            "skybox": {"preset": "pastel", "horizon": "hills"},
        },
    }
    return scene, manifest


def new_space(folder: Path, title: str = "My space", size: float = 32.0, voxel: float = 0.25,
              force: bool = False) -> None:
    """Writes the starter template into `folder` (a source: voxspace.json,
    voxels/*.vox and a README)."""
    folder = Path(folder)
    if (folder / SOURCE).exists() and not force:
        raise VoxSpaceError(f"{folder / SOURCE} already exists")
    scene, manifest = starter_scene(title, size, voxel)
    scene.name = folder.resolve().name
    export_scene(scene, manifest, folder, tri_max=60_000, collide={"world": "auto"})
    ignore = folder / ".gitignore"
    if not ignore.exists():
        ignore.write_text("# built by: python tools/build.py space <this folder>\nscene.glb\nviews.json\n",
                          encoding="utf-8", newline="\n")
    readme = folder / "README.md"
    if not readme.exists() or force:
        readme.write_text(STARTER_README.format(title=title, path=folder.as_posix(),
                                                parent=folder.parent.as_posix() or "."),
                          encoding="utf-8", newline="\n")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Write the starter voxel space into a folder")
    ap.add_argument("folder", type=Path)
    ap.add_argument("--title", default="My space")
    ap.add_argument("--size", type=float, default=32.0, help="lawn width in metres (16 to 128)")
    ap.add_argument("--voxel", type=float, default=0.25, help="cube size in metres")
    ap.add_argument("--force", action="store_true", help="overwrite an existing source")
    args = ap.parse_args(argv)
    try:
        new_space(args.folder, args.title, args.size, args.voxel, args.force)
    except VoxSpaceError as e:
        print(f"{args.folder}: {e}", file=sys.stderr)
        return 1
    print(f"wrote {args.folder / SOURCE} and {args.folder / 'voxels'}/")
    return 0


if __name__ == "__main__":
    sys.exit(main())
