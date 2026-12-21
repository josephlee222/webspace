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

and (0.4.0) pieces[]: signs, doors, NPCs, a coin hunt, ... from the piece
library (pieces.py, docs/pieces.md), which the build expands into the
lists above, logic files and logic/pieces.json; editor (the in-app
editor's own settings) and props[].stamp (the stamp a prop came from).

`build()` turns it into the files wsd serves (scene.glb + space.json) with
the same voxel kit the generators use (voxel.py, voxmesh.py, spacegen.py).
Generators can save their scene as a source (`generate.py
--export-voxspace DIR`), and `new_space()` writes the starter template
(`python tools/build.py new-space DIR`).

    python tools/gltfgen/voxspace.py new my-space --title "My space"
    python tools/gltfgen/voxspace.py build my-space [--check]

Layers are stored in .vox world space: one file cube is one layer cube, a
file may hold several models placed by the scene graph (translations
only), and big layers are split into models of at most 256 cubes a side.
File axes are Z up and Y away from the viewer; in a space Y is up and -Z
is forward, so what faces the viewer in the editor faces +Z (south).

Everything is deterministic: the same source builds the same bytes on
every OS, and load() then save() rewrites voxspace.json byte for byte.
"""

from __future__ import annotations

import argparse
import functools
import json
import math
import os
import pickle
import re
import struct
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path, PurePosixPath

import numpy as np

from gltfgen import r
import navgen
import pieces
import portalstyle
from lights import DEFAULTS as LIGHT_DEFAULTS, LightError, check as check_light
from neon import KEYS as NEON_KEYS, NeonError, check as check_neon, to_source as neon_source
from spacegen import (DISTRICT_FOLDER, DISTRICT_JOBS_MAX, DISTRICT_TRI_MAX, EDGES, NPC_FIELDS, SEAT_HEIGHT, SET_FIELDS,
                      SET_MAX_ITEMS,
                      TRAFFIC_MAX_LANES, SpaceScene, check_districts, traffic_problem, write_space)
from vox_import import MAX_SIDE, VoxError
from voxel import AIR, MATERIALS, Palette, VoxelGrid

FORMAT = "webspace-voxspace"
# 2 (v0.2 M8): lights[], material entries that are objects (water flow,
# light-giving glow). 3 (v0.2 M10): props[], zones[], interactables[] and
# logic{} (the public parts of logic.json). 4 (v0.2 M11): panes[], and
# keys this kit does not know are refused instead of dropped, so an older
# kit can never lose part of a newer file. 5 (v0.3 M16): portals[].style
# (portalstyle.py) and logic.portals (rules open and close them). 6 (v0.3
# M17): npcs[] (characters the room walks) and nav ("auto", or a graph
# by hand) for their walking routes. 7 (v0.3 M18): sets[] (prop sets: a
# .vox per model, many copies at points or on a grid) and logic.hud /
# logic.min_app. 8 (v0.3.1): edges ("wall", the default for every
# version, or "open"): invisible walls round the colliders keep people on
# the world. 9 (0.4.0, open until 0.4.0 ships: later 0.4.0 bundles add
# their fields to it): neon glow colours (strength, spill, anim, holo;
# neon.py); canvases[] (build canvases placed in the world) with
# logic.palettes, their .vox files (initial blocks, blueprints/) beside
# the layers; logic.hud up to 6 stats with if and timer; pieces[] (a piece
# library kind, name, position, yaw and settings: pieces.py), editor (an
# object the in-app editor keeps) and props[].stamp. Older files still
# districts[] (parts of a big space streamed on their own, each a source
# folder of world only: district_doc); traffic[] (lanes of small models
# the app moves along a path, a .vox per model like a set's). Older files
# still load; the kit writes 9.
VERSION = 9
READS = (1, 2, 3, 4, 5, 6, 7, 8, 9)
KEYS = ("format", "version", "manifest", "budget", "materials", "layers", "lights", "colliders", "spawns",
        "portals", "views", "props", "zones", "interactables", "logic", "panes", "npcs", "nav", "sets", "edges",
        "canvases", "pieces", "editor", "districts", "traffic", "seats")
# What a district's own voxspace.json may hold (0.4.0 M24-A): world only.
DISTRICT_KEYS = ("format", "version", "budget", "materials", "layers", "lights", "colliders", "props", "traffic")
DISTRICT_ENTRY_KEYS = ("id", "folder", "load", "free", "covers")
TRAFFIC_KEYS = ("name", "path", "speed", "count", "loop", "models")
_FOLDER = re.compile(r"^(?!/)(?!.*(?:^|/)\.\.(?:/|$))[A-Za-z0-9_./-]+$")
SOURCE = "voxspace.json"
DEFAULT_TRI_MAX = 160_000  # the plaza's budget: a full space on a 2020 phone
MAX_AUTO_BOXES = 2_000  # per layer; more means the layer is decoration
COLLIDE = ("auto", "none")
# logic{} holds these sections of logic.json; zones and interactables are
# placed with their own keys (an editor moves them like spawns).
LOGIC_KEYS = ("things", "lights", "panes", "sounds", "portals")  # portals: version 5
# logic{} also holds these, which are not named sections (version 7;
# palettes, named colour lists for canvases, version 9).
LOGIC_VALUES = ("hud", "min_app", "palettes")
# Canvas limits, as the server keeps them (server/internal/logic/canvas.go).
MAX_CANVASES = 32
MAX_CANVAS_SIDE = 32
MAX_CANVAS_CELLS = 32768
MAX_ALL_CELLS = 131072
MAX_PALETTE = 63
MAX_PALETTES = 16
CANVAS_VOXEL = (0.0625, 1.0)
CANVAS_BUILDERS = ("nobody", "everyone")
CANVAS_FIELDS = ("size", "voxel", "palette", "initial", "builders", "prompt", "range")
# HUD stats (logic.json "hud"): declared, and shown at once.
MAX_HUD = 6
HUD_KEYS = ("icon", "label", "value", "timer", "if")
_COLOUR = re.compile(r"^#[0-9a-fA-F]{6}$")
_VOX_FILE = re.compile(r"^(?!/)(?!.*(?:^|/)\.\.(?:/|$))[A-Za-z0-9_./-]+\.vox$")
_LOGIC_NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]{0,31}$")
_NAME = re.compile(r"^[A-Za-z0-9_.+-]{1,64}$")
_IDENTITY = 4  # .vox packed rotation of the identity matrix


class VoxSpaceError(ValueError):
    """A source folder that cannot be built; the message says what to fix."""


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
    for x0 in range(0, sx, MAX_SIDE):
        for y0 in range(0, sy, MAX_SIDE):
            for z0 in range(0, sz, MAX_SIDE):
                tile = cubes[x0:x0 + MAX_SIDE, y0:y0 + MAX_SIDE, z0:z0 + MAX_SIDE]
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


class _Reader:
    def __init__(self, body: bytes) -> None:
        self.b, self.i = body, 0

    def int(self) -> int:
        if self.i + 4 > len(self.b):
            raise VoxError("a scene-graph chunk ends too early")
        v = struct.unpack_from("<i", self.b, self.i)[0]
        self.i += 4
        return v

    def str(self) -> str:
        n = self.int()
        if n < 0 or self.i + n > len(self.b):
            raise VoxError("a scene-graph string runs past its chunk")
        s = self.b[self.i:self.i + n].decode("utf-8", "replace")
        self.i += n
        return s

    def dict(self) -> dict[str, str]:
        n = self.int()
        if n < 0 or n > 4096:
            raise VoxError("a scene-graph dictionary is too big")
        return {self.str(): self.str() for _ in range(n)}


def read_vox_world(data: bytes) -> tuple[np.ndarray, tuple[int, int, int], list[tuple[int, int, int, int]]]:
    """The cubes of a .vox file in world space: a (x, y, z-up) array of
    colour indexes, the world cube of its low corner, and the 256 RGBA
    palette entries (entry i - 1 is colour i). Models are placed by the
    scene graph (translations; rotated or mirrored models are refused);
    a file without one may hold a single model, at the origin. Hidden
    nodes are skipped."""
    from vox_import import _chunks
    if len(data) < 20 or data[:4] != b"VOX ":
        raise VoxError("not a .vox file")
    if struct.unpack_from("<i", data, 4)[0] not in (150, 200):
        raise VoxError("the .vox version is not 150 or 200")
    main = list(_chunks(data, 8, len(data)))
    if not main or main[0][0] != b"MAIN":
        raise VoxError("no MAIN chunk")
    sizes, models, nodes, palette = [], [], {}, None
    for cid, body, _, _ in _chunks(data, main[0][2], main[0][3]):
        if cid == b"SIZE":
            size = struct.unpack_from("<3i", body)
            if not all(0 < s <= MAX_SIDE for s in size):
                raise VoxError(f"model size {size} is outside 1..{MAX_SIDE}")
            sizes.append(size)
        elif cid == b"XYZI":
            if len(models) >= len(sizes):
                raise VoxError("XYZI without a SIZE before it")
            n = struct.unpack_from("<i", body)[0]
            if n < 0 or 4 + 4 * n > len(body):
                raise VoxError("XYZI count runs past the chunk")
            rows = np.frombuffer(body, np.uint8, 4 * n, 4).reshape(n, 4)
            s = sizes[len(models)]
            if n and ((rows[:, 0] >= s[0]).any() or (rows[:, 1] >= s[1]).any() or (rows[:, 2] >= s[2]).any()):
                raise VoxError("a cube lies outside its model")
            models.append(rows[rows[:, 3] != AIR])
        elif cid == b"RGBA":
            raw = struct.unpack_from("<1024B", body)
            palette = [tuple(raw[i:i + 4]) for i in range(0, 1024, 4)]
        elif cid in (b"nTRN", b"nGRP", b"nSHP"):
            rd = _Reader(body)
            nid, attrs = rd.int(), rd.dict()
            if cid == b"nTRN":
                child = rd.int()
                rd.int(), rd.int()  # reserved, layer
                frames = [rd.dict() for _ in range(max(0, min(rd.int(), 1024)))]
                nodes[nid] = ("t", attrs, child, frames[0] if frames else {})
            elif cid == b"nGRP":
                nodes[nid] = ("g", attrs, [rd.int() for _ in range(max(0, min(rd.int(), 65536)))])
            else:  # nSHP: model count, then (model id, attributes) pairs
                ids = []
                for _ in range(max(0, min(rd.int(), 1024))):
                    ids.append(rd.int())
                    rd.dict()
                nodes[nid] = ("s", attrs, ids)
    if not models:
        raise VoxError("no models in the file")
    if palette is None:
        raise VoxError("the file has no palette (RGBA chunk); save it from Goxel or MagicaVoxel with its palette")

    placed: list[tuple[int, tuple[int, int, int]]] = []  # (model, world low corner)
    if not nodes:
        if len(models) != 1:
            raise VoxError("several models but no scene graph to place them")
        placed.append((0, (0, 0, 0)))
    else:
        def walk(nid: int, t: tuple[int, int, int], depth: int) -> None:
            if depth > 64 or nid not in nodes:
                raise VoxError(f"the scene graph points at a missing node {nid}")
            node = nodes[nid]
            if node[1].get("_hidden") == "1":
                return
            if node[0] == "t":
                frame = node[3]
                if int(frame.get("_r", _IDENTITY)) != _IDENTITY:
                    raise VoxError("a model is rotated or mirrored; apply the rotation to the model in the editor "
                                   "(voxel spaces place models by translation only)")
                try:
                    d = tuple(int(v) for v in frame.get("_t", "0 0 0").split())
                except ValueError:
                    raise VoxError("a model translation is not three whole numbers") from None
                if len(d) != 3:
                    raise VoxError("a model translation is not three whole numbers")
                walk(node[2], (t[0] + d[0], t[1] + d[1], t[2] + d[2]), depth + 1)
            elif node[0] == "g":
                for child in node[2]:
                    walk(child, t, depth + 1)
            else:
                for m in node[2]:
                    if not 0 <= m < len(models):
                        raise VoxError(f"a shape uses model {m}, which the file does not have")
                    placed.append((m, tuple(t[k] - sizes[m][k] // 2 for k in range(3))))
        walk(0, (0, 0, 0), 0)
    placed = [(m, c) for m, c in placed if len(models[m])]
    if not placed:
        return np.zeros((0, 0, 0), np.uint8), (0, 0, 0), palette
    lo = [min(c[k] for _, c in placed) for k in range(3)]
    hi = [max(c[k] + sizes[m][k] for m, c in placed) for k in range(3)]
    out = np.zeros(tuple(hi[k] - lo[k] for k in range(3)), np.uint8)
    for m, c in placed:  # later models win where two overlap, as in the editor
        rows = models[m].astype(np.int64)
        out[rows[:, 0] + c[0] - lo[0], rows[:, 1] + c[1] - lo[1], rows[:, 2] + c[2] - lo[2]] = rows[:, 3]
    return out, (lo[0], lo[1], lo[2]), palette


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


def vox_to_grid(data: bytes, voxel: float, lo, hi, origin, materials: dict[str, list], where: str) -> VoxelGrid:
    cubes, corner, rgba = read_vox_world(data)
    pal = Palette()
    kind, extras = {}, {}
    for name, entries in materials.items():
        for j, entry in enumerate(entries):
            i, extra = _material_entry(entry, name, f"{where} materials.{name}[{j}]")
            kind[i], extras[i] = name, extra
    used = int(cubes.max()) if cubes.size else 0
    top = max([used] + list(kind))
    for i in range(1, top + 1):
        rr, gg, bb, _ = rgba[i - 1]
        pal.add(f"c{i}", f"#{rr:02x}{gg:02x}{bb:02x}", kind.get(i, "voxel"), **extras.get(i, {}))
    grid = VoxelGrid(lo, hi, voxel, pal)
    if not cubes.size:
        return grid
    off = _grid_offsets(grid.lo, origin, voxel)
    space = cubes.transpose(0, 2, 1)[:, :, ::-1]  # (x, y-up, z) with z rising as Y falls
    ymax = corner[1] + cubes.shape[1] - 1
    at = (corner[0] - off[0], corner[2] - off[1], -1 - off[2] - ymax)
    over = [k for k in range(3) if at[k] < 0 or at[k] + space.shape[k] > grid.shape[k]]
    if over:
        lo_m = [grid.lo[k] + at[k] * voxel for k in range(3)]
        hi_m = [lo_m[k] + space.shape[k] * voxel for k in range(3)]
        raise VoxSpaceError(f"{where}: cubes reach from {[r(v) for v in lo_m]} to {[r(v) for v in hi_m]} m, outside "
                            f"the layer's bounds {list(grid.lo)} to {[r(v) for v in hi]}; widen bounds in {SOURCE}")
    grid.place(space, at)
    return grid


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
    if len(boxes) > MAX_AUTO_BOXES:
        raise VoxSpaceError(f"layer {name}: {len(boxes)} collider boxes (at most {MAX_AUTO_BOXES}); set its collide "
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


def _vec(value, where: str, n: int = 3) -> list[float]:
    if not (isinstance(value, list) and len(value) == n and all(isinstance(v, (int, float)) and not isinstance(v, bool)
                                                                for v in value)):
        raise VoxSpaceError(f"{where} must be a list of {n} numbers")
    return [float(v) for v in value]


def _num(value, where: str, positive: bool = False) -> float:
    if not isinstance(value, (int, float)) or isinstance(value, bool) or (positive and value <= 0):
        raise VoxSpaceError(f"{where} must be a {'positive ' if positive else ''}number")
    return float(value)


def _name(value, where: str) -> str:
    if not isinstance(value, str) or not _NAME.fullmatch(value):
        raise VoxSpaceError(f"{where} must be 1-64 letters, digits, _ . + or -")
    return value


def _str(value, where: str) -> str:
    if not isinstance(value, str):
        raise VoxSpaceError(f"{where} must be text")
    return value


# Settings a light-giving glow colour may set ("light": {...} or true).
GLOW_LIGHT_KEYS = ("color", "energy", "range", "flicker", "pulse", "night_only")


def _material_entry(entry, kind: str, where: str, version: int = VERSION) -> tuple[int, dict]:
    """(colour number, extras) of a layer material entry: a colour number,
    or (version 2) {"index": n, "flow": [x, z]} for water or
    {"index": n, "light": true | {settings}} for glow, which (version 9)
    may also be neon: "strength", "spill", "anim", "holo" (neon.py)."""
    if isinstance(entry, int) and not isinstance(entry, bool):
        if not 1 <= entry <= 255:
            raise VoxSpaceError(f"{where} must be a colour number 1-255")
        return entry, {}
    if not isinstance(entry, dict) or version < 2:
        raise VoxSpaceError(f"{where} must be a colour number 1-255" + (
            "" if version >= 2 else f" (objects need {SOURCE} version 2)"))
    index = entry.get("index")
    if not isinstance(index, int) or isinstance(index, bool) or not 1 <= index <= 255:
        raise VoxSpaceError(f"{where}.index must be a colour number 1-255")
    allowed = {"index", "flow"} if kind == "water" else {"index", "light", *NEON_KEYS}
    extra = set(entry) - allowed
    if extra:
        raise VoxSpaceError(f"{where}: {kind} entries take {sorted(allowed)}, not {sorted(extra)}")
    out = {}
    neon = {k: entry[k] for k in NEON_KEYS if k in entry}
    if neon:
        if version < 9:
            raise VoxSpaceError(f"{where}: neon ({', '.join(neon)}) needs {SOURCE} version 9")
        try:
            out["neon"] = check_neon(neon, where)
        except NeonError as e:
            raise VoxSpaceError(str(e)) from None
    if "flow" in entry:
        f = entry["flow"]
        if not isinstance(f, list) or len(f) != 2 or not all(
                isinstance(v, (int, float)) and not isinstance(v, bool) and abs(v) <= 20 for v in f):
            raise VoxSpaceError(f"{where}.flow must be [x, z] in metres a second (-20 to 20)")
        out["flow"] = (float(f[0]), float(f[1]))
    if "light" in entry:
        lt = entry["light"]
        if lt is True:
            lt = {}
        if not isinstance(lt, dict) or set(lt) - set(GLOW_LIGHT_KEYS):
            raise VoxSpaceError(f"{where}.light must be true or an object of {', '.join(GLOW_LIGHT_KEYS)}")
        try:
            check_light({"name": "glow", "position": [0, 0, 0], **lt}, f"{where}.light")
        except LightError as e:
            raise VoxSpaceError(str(e)) from None
        out["light"] = dict(lt)
    return index, out


def check(doc) -> dict:
    """Validates a parsed voxspace.json; raises VoxSpaceError naming the field."""
    if not isinstance(doc, dict):
        raise VoxSpaceError(f"{SOURCE} must hold a JSON object")
    if doc.get("format") != FORMAT:
        raise VoxSpaceError(f"{SOURCE}: format must be \"{FORMAT}\"")
    version = doc.get("version")
    if version not in READS:
        raise VoxSpaceError(f"{SOURCE}: version {version!r} is not supported (this kit reads {', '.join(map(str, READS))})")
    unknown = sorted(set(doc) - set(KEYS))
    if unknown and version >= 4:
        raise VoxSpaceError(f"{SOURCE}: unknown key {unknown[0]!r} (made by a newer kit? this one writes version "
                            f"{VERSION})")
    if "edges" in doc and (version < 8 or doc["edges"] not in EDGES):
        raise VoxSpaceError(f"edges must be \"wall\" or \"open\" (needs {SOURCE} version 8)")
    man = doc.get("manifest", {})
    if not isinstance(man, dict) or "scene" in man or "format" in man:
        raise VoxSpaceError("manifest must be an object of space.json fields, without format or scene")
    budget = doc.get("budget", {})
    if not isinstance(budget, dict):
        raise VoxSpaceError("budget must be an object")
    if "triangles" in budget:
        _num(budget["triangles"], "budget.triangles", positive=True)
    if "materials" in doc and not isinstance(doc["materials"], dict):
        raise VoxSpaceError("materials must be an object of material settings")
    layers = doc.get("layers")
    if not isinstance(layers, list) or not layers:
        raise VoxSpaceError("layers must list at least one layer")
    seen = set()
    for i, layer in enumerate(layers):
        _check_grid_entry(layer, f"layers[{i}]", seen, version, "voxels")
        w = f"layers[{i}]"
        for k in ("visible_from", "visible_until", "chunk"):
            if k in layer:
                _num(layer[k], f"{w}.{k}", positive=k == "chunk")
    _check_logic(doc, version, seen)
    _check_canvases(doc, version)
    _check_districts(doc, version)
    _check_traffic(doc, version)
    for key in ("pieces", "editor"):
        if key in doc and version < 9:
            raise VoxSpaceError(f"{key} needs {SOURCE} version 9")
    if "editor" in doc and not isinstance(doc["editor"], dict):
        raise VoxSpaceError("editor must be an object (the in-app editor's own settings)")
    lights = doc.get("lights", [])
    if lights and version < 2:
        raise VoxSpaceError(f"lights needs {SOURCE} version 2")
    if not isinstance(lights, list):
        raise VoxSpaceError("lights must be a list")
    seen_lights = set()
    for i, lt in enumerate(lights):
        if not isinstance(lt, dict):
            raise VoxSpaceError(f"lights[{i}] must be an object")
        try:
            check_light(lt, f"lights[{i}]")
        except LightError as e:
            raise VoxSpaceError(str(e)) from None
        if lt["name"] in seen_lights:
            raise VoxSpaceError(f"lights[{i}].name {lt['name']!r} is used twice")
        seen_lights.add(lt["name"])
    if "seats" in doc and version < 9:
        raise VoxSpaceError(f"seats needs {SOURCE} version 9")
    for kind in ("colliders", "spawns", "portals", "views", "seats"):
        items = doc.get(kind, [])
        if not isinstance(items, list):
            raise VoxSpaceError(f"{kind} must be a list")
        names = set()
        for i, item in enumerate(items):
            w = f"{kind}[{i}]"
            if not isinstance(item, dict):
                raise VoxSpaceError(f"{w} must be an object")
            name = _name(item.get("name"), f"{w}.name")
            if name in names:
                raise VoxSpaceError(f"{w}.name {name!r} is used twice")
            names.add(name)
            if "yaw" in item:
                _num(item["yaw"], f"{w}.yaw")
            if kind == "colliders":
                shapes = [s for s in ("box", "cylinder", "sphere", "hull") if s in item]
                if len(shapes) != 1:
                    raise VoxSpaceError(f"{w} needs exactly one of box, cylinder, sphere or hull")
                s = item[shapes[0]]
                if not isinstance(s, dict):
                    raise VoxSpaceError(f"{w}.{shapes[0]} must be an object")
                if shapes[0] == "box":
                    _vec(s.get("center"), f"{w}.box.center"), _vec(s.get("size"), f"{w}.box.size")
                elif shapes[0] == "cylinder":
                    _vec(s.get("base"), f"{w}.cylinder.base")
                    _num(s.get("radius"), f"{w}.cylinder.radius", True), _num(s.get("height"), f"{w}.cylinder.height", True)
                elif shapes[0] == "sphere":
                    _vec(s.get("center"), f"{w}.sphere.center"), _num(s.get("radius"), f"{w}.sphere.radius", True)
                else:
                    _vec(s.get("center"), f"{w}.hull.center")
                    pts = s.get("points")
                    if not isinstance(pts, list) or len(pts) != 6:
                        raise VoxSpaceError(f"{w}.hull.points must list 6 points (a wedge, gltfgen.wedge_hull)")
                    for j, p in enumerate(pts):
                        _vec(p, f"{w}.hull.points[{j}]")
            elif kind == "spawns":
                _vec(item.get("position"), f"{w}.position")
                _str(item.get("title", ""), f"{w}.title")
            elif kind == "seats":
                _vec(item.get("position"), f"{w}.position")
                if "height" in item and not 0.1 <= _num(item["height"], f"{w}.height") <= 2.0:
                    raise VoxSpaceError(f"{w}.height must be 0.1 to 2 metres")
            elif kind == "portals":
                _vec(item.get("position"), f"{w}.position")
                _str(item.get("uri"), f"{w}.uri")
                _str(item.get("title", ""), f"{w}.title")
                if "size" in item:
                    _vec(item["size"], f"{w}.size")
                if "style" in item:
                    if version < 5:
                        raise VoxSpaceError(f"{w}.style needs version 5 (this file is version {version})")
                    problems = portalstyle.check(item["style"])
                    if problems:
                        raise VoxSpaceError(f"{w}.style: {problems[0]}")
            else:
                _vec(item.get("eye"), f"{w}.eye"), _vec(item.get("target"), f"{w}.target")
                if "fov" in item:
                    _num(item["fov"], f"{w}.fov", True)
    return doc


def _check_grid_entry(entry, w: str, seen: set, version: int, folder: str) -> None:
    """A layer or a prop: name, .vox file, cube size, bounds, materials, collide."""
    if not isinstance(entry, dict):
        raise VoxSpaceError(f"{w} must be an object")
    name = _name(entry.get("name"), f"{w}.name")
    if name in seen:
        raise VoxSpaceError(f"{w}.name {name!r} is used twice")
    seen.add(name)
    f = _str(entry.get("file"), f"{w}.file")
    pf = PurePosixPath(f)
    if pf.is_absolute() or ".." in pf.parts or "\\" in f or pf.suffix != ".vox":
        raise VoxSpaceError(f"{w}.file must be a .vox path inside the folder, like {folder}/{name}.vox")
    _num(entry.get("voxel"), f"{w}.voxel", positive=True)
    b = entry.get("bounds")
    if not isinstance(b, dict):
        raise VoxSpaceError(f"{w}.bounds must be {{\"lo\": [x, y, z], \"hi\": [x, y, z]}} in metres")
    lo, hi = _vec(b.get("lo"), f"{w}.bounds.lo"), _vec(b.get("hi"), f"{w}.bounds.hi")
    if any(hi[k] <= lo[k] for k in range(3)):
        raise VoxSpaceError(f"{w}.bounds.hi must be above bounds.lo on every axis")
    if "origin" in entry:
        _vec(entry["origin"], f"{w}.origin")
    mats = entry.get("materials", {})
    if not isinstance(mats, dict) or any(k not in MATERIALS or k == "voxel" for k in mats):
        raise VoxSpaceError(f"{w}.materials maps \"glow\" or \"water\" to lists of colour numbers (1-255)")
    for k, v in mats.items():
        if not isinstance(v, list):
            raise VoxSpaceError(f"{w}.materials.{k} must list colour numbers 1-255")
        for j, item in enumerate(v):
            _material_entry(item, k, f"{w}.materials.{k}[{j}]", version)
    if entry.get("collide", "auto") not in COLLIDE:
        raise VoxSpaceError(f"{w}.collide must be \"auto\" or \"none\"")


def _logic_name(value, where: str) -> str:
    if not isinstance(value, str) or not _LOGIC_NAME.fullmatch(value):
        raise VoxSpaceError(f"{where} must be letters, digits and _, starting with a letter or _, at most 32 long")
    return value


def _check_logic(doc: dict, version: int, layer_names: set) -> None:
    """props[], zones[], interactables[] and logic{} (v0.2 M10.14)."""
    for key in ("props", "zones", "interactables", "logic"):
        if key in doc and version < 3:
            raise VoxSpaceError(f"{key} needs {SOURCE} version 3")
    if "panes" in doc and version < 4:
        raise VoxSpaceError(f"panes needs {SOURCE} version 4")
    panes = doc.get("panes", [])
    if not isinstance(panes, list):
        raise VoxSpaceError("panes must be a list")
    for i, pn in enumerate(panes):
        w = f"panes[{i}]"
        if not isinstance(pn, dict):
            raise VoxSpaceError(f"{w} must be an object")
        _logic_name(pn.get("name"), f"{w}.name")
        _vec(pn.get("position"), f"{w}.position")
        size = pn.get("size")
        if (not isinstance(size, list) or len(size) != 2
                or not all(isinstance(v, (int, float)) and not isinstance(v, bool) and 0.25 <= v <= 16 for v in size)):
            raise VoxSpaceError(f"{w}.size must be [width, height], each 0.25 to 16 metres")
        for k in ("yaw", "pitch"):
            if k in pn:
                _num(pn[k], f"{w}.{k}")
    props = doc.get("props", [])
    if not isinstance(props, list):
        raise VoxSpaceError("props must be a list")
    for i, p in enumerate(props):
        w = f"props[{i}]"
        _check_grid_entry(p, w, layer_names, version, "props")
        _vec(p.get("position", [0, 0, 0]), f"{w}.position")
        if "yaw" in p:
            _num(p["yaw"], f"{w}.yaw")
        if p.get("collide", "none") == "auto" and p.get("yaw", 0):
            raise VoxSpaceError(f"{w}: collide \"auto\" needs yaw 0 (add colliders by hand for a turned prop)")
        if "stamp" in p:
            if version < 9:
                raise VoxSpaceError(f"{w}.stamp needs {SOURCE} version 9")
            _name(p["stamp"], f"{w}.stamp")
    for key in ("zones", "interactables"):
        items = doc.get(key, [])
        if not isinstance(items, list):
            raise VoxSpaceError(f"{key} must be a list")
        names = set()
        for i, item in enumerate(items):
            w = f"{key}[{i}]"
            if not isinstance(item, dict):
                raise VoxSpaceError(f"{w} must be an object")
            name = _logic_name(item.get("name"), f"{w}.name")
            if name in names:
                raise VoxSpaceError(f"{w}.name {name!r} is used twice")
            names.add(name)
            if key == "zones":
                b = item.get("box")
                if not isinstance(b, dict):
                    raise VoxSpaceError(f"{w}.box must be {{\"lo\": [x, y, z], \"hi\": [x, y, z]}} in metres")
                lo, hi = _vec(b.get("lo"), f"{w}.box.lo"), _vec(b.get("hi"), f"{w}.box.hi")
                if any(hi[k] <= lo[k] for k in range(3)):
                    raise VoxSpaceError(f"{w}.box.hi must be above box.lo on every axis")
            else:
                _vec(item.get("position"), f"{w}.position")
                if "range" in item:
                    _num(item["range"], f"{w}.range", positive=True)
                if len(_str(item.get("prompt", ""), f"{w}.prompt")) > 40:
                    raise VoxSpaceError(f"{w}.prompt is at most 40 characters")
                nodes = item.get("nodes", [])
                if not isinstance(nodes, list) or not all(isinstance(n, str) and n for n in nodes):
                    raise VoxSpaceError(f"{w}.nodes must list node names (props, layers)")
    _check_npcs(doc, version)
    _check_sets(doc, version)
    logic = doc.get("logic", {})
    if not isinstance(logic, dict) or set(logic) - set(LOGIC_KEYS) - set(LOGIC_VALUES):
        raise VoxSpaceError(f"logic holds logic.json's {', '.join(LOGIC_KEYS + LOGIC_VALUES)} (docs/logic.md); "
                            f"zones, interactables, npcs and sets have their own keys")
    if "portals" in logic and version < 5:
        raise VoxSpaceError(f"logic.portals needs {SOURCE} version 5")
    for k in LOGIC_VALUES:
        if k in logic and version < (9 if k == "palettes" else 7):
            raise VoxSpaceError(f"logic.{k} needs {SOURCE} version {9 if k == 'palettes' else 7}")
    hud = logic.get("hud", [])
    most = MAX_HUD if version >= 9 else 3
    extra = set(HUD_KEYS) if version >= 9 else {"icon", "label", "value"}
    if not isinstance(hud, list) or len(hud) > most or not all(
            isinstance(h, dict) and {"icon", "label"} <= set(h) <= extra and ("value" in h or "timer" in h)
            for h in hud):
        raise VoxSpaceError(f"logic.hud lists at most {most} stats, each {{\"icon\", \"label\", \"value\"}}"
                            + (" (or \"timer\"), and \"if\" if it shows only sometimes" if version >= 9 else ""))
    palettes = logic.get("palettes", {})
    if not isinstance(palettes, dict) or len(palettes) > MAX_PALETTES:
        raise VoxSpaceError(f"logic.palettes holds at most {MAX_PALETTES} named colour lists")
    for name, colours in palettes.items():
        _logic_name(name, f"logic.palettes name {name!r}")
        _check_colours(colours, f"logic.palettes.{name}")
    if "min_app" in logic and not re.fullmatch(r"[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}", _str(logic["min_app"], "logic.min_app")):
        raise VoxSpaceError("logic.min_app must be a version such as 0.3.0")
    for k, v in logic.items():
        if k in LOGIC_VALUES:
            continue
        if not isinstance(v, dict):
            raise VoxSpaceError(f"logic.{k} must be an object")
        for name in v:
            _logic_name(name, f"logic.{k} name {name!r}")


def _check_colours(colours, where: str) -> None:
    if not isinstance(colours, list) or not 1 <= len(colours) <= MAX_PALETTE or not all(
            isinstance(c, str) and _COLOUR.fullmatch(c) for c in colours):
        raise VoxSpaceError(f"{where} lists 1 to {MAX_PALETTE} colours as \"#rrggbb\"")


def _check_canvases(doc: dict, version: int) -> None:
    """canvases[] (version 9): build canvases placed in the world. The
    server checks the rest (wsd validate: names shared with sets, NPCs and
    interactables, faces of the initial blocks)."""
    canvases = doc.get("canvases", [])
    if canvases and version < 9:
        raise VoxSpaceError(f"canvases needs {SOURCE} version 9")
    if not isinstance(canvases, list) or len(canvases) > MAX_CANVASES:
        raise VoxSpaceError(f"canvases lists at most {MAX_CANVASES} canvases")
    palettes = doc.get("logic", {}).get("palettes", {})
    names, cells = set(), 0
    for i, c in enumerate(canvases):
        w = f"canvases[{i}]"
        if not isinstance(c, dict):
            raise VoxSpaceError(f"{w} must be an object")
        unknown = sorted(set(c) - {"name", "position", "yaw", *CANVAS_FIELDS})
        if unknown:
            raise VoxSpaceError(f"{w}: unknown key {unknown[0]!r}")
        name = _logic_name(c.get("name"), f"{w}.name")
        if name in names:
            raise VoxSpaceError(f"{w}.name {name!r} is used twice")
        names.add(name)
        _vec(c.get("position"), f"{w}.position")
        size = c.get("size")
        if not isinstance(size, list) or len(size) != 3 or not all(
                isinstance(v, int) and not isinstance(v, bool) and 1 <= v <= MAX_CANVAS_SIDE for v in size):
            raise VoxSpaceError(f"{w}.size is 3 whole numbers of cells, 1 to {MAX_CANVAS_SIDE} each")
        n = size[0] * size[1] * size[2]
        if n > MAX_CANVAS_CELLS:
            raise VoxSpaceError(f"{w}: {n} cells, more than {MAX_CANVAS_CELLS}")
        cells += n
        voxel = _num(c.get("voxel"), f"{w}.voxel", positive=True)
        if not CANVAS_VOXEL[0] <= voxel <= CANVAS_VOXEL[1]:
            raise VoxSpaceError(f"{w}.voxel is {CANVAS_VOXEL[0]} to {CANVAS_VOXEL[1]} metres")
        if c.get("yaw", 0) not in (0, 90, 180, 270):
            raise VoxSpaceError(f"{w}.yaw is 0, 90, 180 or 270")
        pal = c.get("palette")
        if isinstance(pal, str):
            if pal not in palettes:
                raise VoxSpaceError(f"{w}.palette {pal!r} is not in logic.palettes")
        else:
            _check_colours(pal, f"{w}.palette")
        if "initial" in c and not _VOX_FILE.fullmatch(_str(c["initial"], f"{w}.initial")):
            raise VoxSpaceError(f"{w}.initial is a .vox file in the space folder (\"canvases/bench.vox\")")
        if c.get("builders", "nobody") not in CANVAS_BUILDERS:
            raise VoxSpaceError(f"{w}.builders is \"nobody\" or \"everyone\" (rules change it: canvas_allow)")
        if "prompt" in c:
            _str(c["prompt"], f"{w}.prompt")
        if "range" in c:
            _num(c["range"], f"{w}.range", positive=True)
    if cells > MAX_ALL_CELLS:
        raise VoxSpaceError(f"canvases: {cells} cells in all, more than {MAX_ALL_CELLS}")


def _check_districts(doc: dict, version: int) -> None:
    """districts[] (version 9): {id, folder, load?, free?, covers?}; each
    folder is a source of its own holding only world (district_doc)."""
    districts = doc.get("districts", [])
    if districts and version < 9:
        raise VoxSpaceError(f"districts needs {SOURCE} version 9")
    if not isinstance(districts, list):
        raise VoxSpaceError("districts must be a list")
    for i, d in enumerate(districts):
        w = f"districts[{i}]"
        if not isinstance(d, dict):
            raise VoxSpaceError(f"{w} must be an object")
        unknown = sorted(set(d) - set(DISTRICT_ENTRY_KEYS))
        if unknown:
            raise VoxSpaceError(f"{w}: unknown key {unknown[0]!r}")
        folder = _str(d.get("folder"), f"{w}.folder")
        if not _FOLDER.fullmatch(folder):
            raise VoxSpaceError(f"{w}.folder is a folder in the space folder (\"districts/market\")")
    problems = check_districts(districts)
    if problems:
        raise VoxSpaceError(f"districts: {problems[0]}")


def _check_traffic(doc: dict, version: int) -> None:
    """traffic[] (version 9): {name, path, speed, count, loop?, models}; each
    model is a .vox entry like a set model's (traffic/<lane>/<model>.vox)."""
    lanes = doc.get("traffic", [])
    if lanes and version < 9:
        raise VoxSpaceError(f"traffic needs {SOURCE} version 9")
    if not isinstance(lanes, list) or len(lanes) > TRAFFIC_MAX_LANES:
        raise VoxSpaceError(f"traffic must be a list of at most {TRAFFIC_MAX_LANES} lanes")
    names: set = set()
    for i, t in enumerate(lanes):
        w = f"traffic[{i}]"
        if not isinstance(t, dict):
            raise VoxSpaceError(f"{w} must be an object")
        unknown = sorted(set(t) - set(TRAFFIC_KEYS))
        if unknown:
            raise VoxSpaceError(f"{w}: unknown key {unknown[0]!r}")
        models = t.get("models")
        if not isinstance(models, list):
            raise VoxSpaceError(f"{w}.models lists the lane's models, each a .vox like a prop's")
        problem = traffic_problem(t.get("name"), t.get("path"), t.get("speed"), t.get("count"), t.get("loop", True),
                                  len(models))
        if problem:
            raise VoxSpaceError(f"{w}: {problem}")
        if t["name"] in names:
            raise VoxSpaceError(f"{w}.name {t['name']!r} is used twice")
        names.add(t["name"])
        seen: set = set()
        for j, m in enumerate(models):
            _check_grid_entry(m, f"{w}.models[{j}]", seen, version, f"traffic/{t['name']}")
            if m.get("collide", "none") != "none":
                raise VoxSpaceError(f"{w}.models[{j}]: traffic never collides")


def district_doc(folder: Path) -> dict:
    """A district's voxspace.json: a source holding only world."""
    path = Path(folder) / SOURCE
    if not path.exists():
        raise VoxSpaceError(f"district {Path(folder).name}: {path} not found")
    try:
        doc = check(json.loads(path.read_text(encoding="utf-8")))
    except json.JSONDecodeError as e:
        raise VoxSpaceError(f"{path}: not valid JSON ({e})") from None
    except VoxSpaceError as e:
        raise VoxSpaceError(f"district {Path(folder).name}: {e}") from None
    extra = sorted(set(doc) - set(DISTRICT_KEYS))
    if extra:
        raise VoxSpaceError(f"district {Path(folder).name}: {extra[0]} belongs in the base {SOURCE} (a district "
                            f"holds only {', '.join(DISTRICT_KEYS[3:])})")
    return doc


def district_scene(folder: str) -> SpaceScene:
    """An unbuilt district scene (SpaceScene.district's `make`; module
    level, so it pickles for the parallel build)."""
    return VoxSpaceScene(Path(folder), district_doc(Path(folder)))


_AVATAR = re.compile(r"^builtin:[a-z0-9_-]{1,32}$")
_FILE = re.compile(r"^(?!/)(?!.*(?:^|/)\.\.(?:/|$))[A-Za-z0-9_./-]+\.(glb|vrm)$")


def _check_npcs(doc: dict, version: int) -> None:
    """npcs[] and nav (version 6); the server checks the rest (wsd validate)."""
    for key in ("npcs", "nav"):
        if key in doc and version < 6:
            raise VoxSpaceError(f"{key} needs {SOURCE} version 6")
    npcs = doc.get("npcs", [])
    if not isinstance(npcs, list):
        raise VoxSpaceError("npcs must be a list")
    if len(npcs) > 32:
        raise VoxSpaceError("npcs lists at most 32 characters")
    names = {it.get("name") for it in doc.get("interactables", []) if isinstance(it, dict)}
    for i, n in enumerate(npcs):
        w = f"npcs[{i}]"
        if not isinstance(n, dict):
            raise VoxSpaceError(f"{w} must be an object")
        unknown = sorted(set(n) - {"name", "position", "yaw", *NPC_FIELDS})
        if unknown:
            raise VoxSpaceError(f"{w}: unknown key {unknown[0]!r}")
        name = _logic_name(n.get("name"), f"{w}.name")
        if name in names:
            raise VoxSpaceError(f"{w}.name {name!r} is used twice (npcs and interactables share names)")
        names.add(name)
        _vec(n.get("position"), f"{w}.position")
        if "yaw" in n:
            _num(n["yaw"], f"{w}.yaw")
        if len(_str(n.get("title", ""), f"{w}.title")) > 32:
            raise VoxSpaceError(f"{w}.title is at most 32 characters")
        if "avatar" in n and "model" in n:
            raise VoxSpaceError(f"{w}: give avatar (a person) or model (a creature), not both")
        if "avatar" in n and not (_AVATAR.fullmatch(_str(n["avatar"], f"{w}.avatar")) or _FILE.fullmatch(n["avatar"])):
            raise VoxSpaceError(f"{w}.avatar must be builtin:<id>, or a .vrm or .glb file in the space")
        if "model" in n and not (_FILE.fullmatch(_str(n["model"], f"{w}.model")) and n["model"].endswith(".glb")):
            raise VoxSpaceError(f"{w}.model must be a .glb file in the space")
        for k, top in (("speed", 6), ("range", 10), ("notice", 20)):
            if k in n and not 0 < _num(n[k], f"{w}.{k}") <= top:
                raise VoxSpaceError(f"{w}.{k} must be above 0 and at most {top}")
        if len(_str(n.get("prompt", ""), f"{w}.prompt")) > 40:
            raise VoxSpaceError(f"{w}.prompt is at most 40 characters")
        for k in ("look_at_players", "visible"):
            if k in n and not isinstance(n[k], bool):
                raise VoxSpaceError(f"{w}.{k} must be true or false")
    if "nav" in doc and doc["nav"] != "auto":
        problems = navgen.check(doc["nav"])
        if problems:
            raise VoxSpaceError(problems[0])


def _check_sets(doc: dict, version: int) -> None:
    """sets[] (version 7): a .vox per model, and where the items stand; the
    server checks the rest (wsd validate)."""
    if "sets" in doc and version < 7:
        raise VoxSpaceError(f"sets needs {SOURCE} version 7")
    sets = doc.get("sets", [])
    if not isinstance(sets, list) or len(sets) > 16:
        raise VoxSpaceError("sets must be a list of at most 16 sets")
    taken = {it.get("name") for key in ("interactables", "npcs") for it in doc.get(key, []) if isinstance(it, dict)}
    for i, st in enumerate(sets):
        w = f"sets[{i}]"
        if not isinstance(st, dict):
            raise VoxSpaceError(f"{w} must be an object")
        unknown = sorted(set(st) - {"name", "models", *SET_FIELDS})
        if unknown:
            raise VoxSpaceError(f"{w}: unknown key {unknown[0]!r}")
        name = _logic_name(st.get("name"), f"{w}.name")
        if name in taken:
            raise VoxSpaceError(f"{w}.name {name!r} is used twice (sets, npcs and interactables share names)")
        taken.add(name)
        models = st.get("models")
        if not isinstance(models, list) or not 1 <= len(models) <= 16:
            raise VoxSpaceError(f"{w}.models lists 1 to 16 models, each a .vox like a prop's")
        seen: set = set()
        for j, m in enumerate(models):
            _check_grid_entry(m, f"{w}.models[{j}]", seen, version, f"sets/{name}")
            _logic_name(m["name"], f"{w}.models[{j}].name")
            if m.get("collide", "none") != "none":
                raise VoxSpaceError(f"{w}.models[{j}]: set models never collide")
        if ("positions" in st) == ("grid" in st):
            raise VoxSpaceError(f"{w}: give positions or grid")
        if "positions" in st:
            pts = st["positions"]
            if not isinstance(pts, list) or not 1 <= len(pts) <= SET_MAX_ITEMS:
                raise VoxSpaceError(f"{w}.positions lists 1 to {SET_MAX_ITEMS} points")
            for j, p in enumerate(pts):
                _vec(p, f"{w}.positions[{j}]")
        else:
            g = st["grid"]
            if not isinstance(g, dict) or set(g) != {"at", "columns", "rows", "step"}:
                raise VoxSpaceError(f"{w}.grid is {{\"at\", \"columns\", \"rows\", \"step\": [x, z]}}")
            _vec(g["at"], f"{w}.grid.at")
            _vec(g["step"], f"{w}.grid.step", 2)
            cols, rows = g["columns"], g["rows"]
            if not (isinstance(cols, int) and isinstance(rows, int) and cols >= 1 and rows >= 1
                    and cols * rows <= SET_MAX_ITEMS):
                raise VoxSpaceError(f"{w}.grid: columns and rows are whole numbers, {SET_MAX_ITEMS} items at most")
        names = {m["name"] for m in models}
        if st.get("initial", "") not in ("", *names):
            raise VoxSpaceError(f"{w}.initial must name one of its models")
        prompts = st.get("prompts", {})
        if not isinstance(prompts, dict) or set(prompts) - names or any(
                not isinstance(v, str) or len(v) > 40 for v in prompts.values()):
            raise VoxSpaceError(f"{w}.prompts maps its model names to prompts of at most 40 characters")
        labels = st.get("labels", [])
        if not isinstance(labels, list) or any(not isinstance(v, str) or len(v) > 40 for v in labels):
            raise VoxSpaceError(f"{w}.labels lists texts of at most 40 characters")
        for k in ("yaw", "range"):
            if k in st:
                _num(st[k], f"{w}.{k}")


def load(folder: Path) -> dict:
    path = Path(folder) / SOURCE
    if not path.exists():
        raise VoxSpaceError(f"{path}: not found (make one with: python tools/build.py new-space {folder})")
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        raise VoxSpaceError(f"{path}: not valid JSON ({e})") from None
    check(doc)
    try:
        pieces.check_pieces(doc)
    except pieces.PieceError as e:
        raise VoxSpaceError(str(e)) from None
    return doc


def expand(folder: Path, doc: dict) -> pieces.Expansion:
    """The source with its pieces expanded (pieces.py), checked again so a
    piece's entries meet every rule the source's own entries do."""
    try:
        exp = pieces.expand(doc, folder)
    except pieces.PieceError as e:
        raise VoxSpaceError(str(e)) from None
    try:
        check(exp.doc)
    except VoxSpaceError as e:
        raise VoxSpaceError(f"{e} (made by the pieces)" if doc.get("pieces") else str(e)) from None
    return exp


def dumps(doc: dict) -> str:
    """voxspace.json text: 2-space JSON, short number lists on one line."""
    text = json.dumps(doc, indent=2, ensure_ascii=False)
    # [\n  1.0,\n  2.0\n] -> [1.0, 2.0] for lists of numbers (positions, colour numbers)
    return re.sub(r"\[\s+(-?[\d.e+-]+(?:,\s+-?[\d.e+-]+)*)\s+\]",
                  lambda m: "[" + ", ".join(p.strip() for p in m.group(1).split(",")) + "]", text) + "\n"


def save(folder: Path, doc: dict) -> None:
    check(doc)
    Path(folder).mkdir(parents=True, exist_ok=True)
    (Path(folder) / SOURCE).write_text(dumps(doc), encoding="utf-8", newline="\n")


# ---------------------------------------------------------------------------
# Building
# ---------------------------------------------------------------------------


class VoxSpaceScene(SpaceScene):
    """A SpaceScene filled from a source folder."""

    def __init__(self, folder: Path, doc: dict, models: dict[str, bytes] | None = None) -> None:
        super().__init__(Path(folder).resolve().name, {})
        self.folder, self.doc = Path(folder), doc
        self.models = models or {}  # the pieces' generated .vox files, by path
        self.voxel_materials = doc.get("materials")
        self.edges = doc.get("edges", "wall")
        self.auto_colliders = 0

    def build(self) -> None:
        d = self.doc
        for layer in d["layers"]:
            grid = self._grid(layer, "layer")
            self.add_voxels(layer["name"], grid, layer.get("visible_from"), layer.get("visible_until"),
                            layer.get("chunk", 16.0))
            if layer.get("collide", "auto") == "auto":
                self.auto_colliders += add_auto_colliders(self, layer["name"], grid)
        for lt in d.get("lights", []):
            self.light(lt["name"], lt["position"], **{k: v for k, v in lt.items() if k not in ("name", "position")})
        for c in d.get("colliders", []):
            yaw = c.get("yaw", 0.0)
            if "box" in c:
                self.col_box(c["name"], c["box"]["center"], c["box"]["size"], yaw)
            elif "cylinder" in c:
                self.col_cyl(c["name"], c["cylinder"]["base"], c["cylinder"]["radius"], c["cylinder"]["height"])
            elif "sphere" in c:
                self.col_sphere(c["name"], c["sphere"]["center"], c["sphere"]["radius"])
            else:
                self.col_hull(c["name"], c["hull"]["center"], [tuple(p) for p in c["hull"]["points"]], yaw)
        for s in d.get("spawns", []):
            self.spawn(s["name"], s.get("title", ""), s["position"], s.get("yaw", 0.0))
        for s in d.get("seats", []):
            self.seat(s["name"], s["position"], s.get("yaw", 0.0), s.get("height", SEAT_HEIGHT))
        for p in d.get("portals", []):
            self.link(p["name"], p["uri"], p["position"], p.get("yaw", 0.0), p.get("title", ""), p.get("size"),
                      p.get("style"))
        for v in d.get("views", []):
            self.view(v["name"], v["eye"], v["target"], v.get("fov", 60.0))
        for p in d.get("props", []):
            self.add_prop(p["name"], self._grid(p, "prop"), p.get("position", [0, 0, 0]), p.get("yaw", 0.0),
                          p.get("collide", "none"))
        for z in d.get("zones", []):
            self.zone(z["name"], z["box"]["lo"], z["box"]["hi"])
        for it in d.get("interactables", []):
            self.interactable(it["name"], it["position"], it.get("range"), it.get("prompt", ""), it.get("nodes"))
        for pn in d.get("panes", []):
            self.pane(pn["name"], pn["position"], pn["size"], pn.get("yaw", 0.0), pn.get("pitch", 0.0))
        self.logic = dict(d.get("logic", {}))
        for n in d.get("npcs", []):
            self.npc(n["name"], n["position"], n.get("yaw", 0.0),
                     **{k: v for k, v in n.items() if k not in ("name", "position", "yaw")})
        self.nav = d.get("nav")
        for st in d.get("sets", []):
            self.prop_set(st["name"], {m["name"]: self._grid(m, "set model") for m in st["models"]},
                          **{k: v for k, v in st.items() if k in SET_FIELDS})
        for c in d.get("canvases", []):
            if c.get("initial") and not (self.folder / c["initial"]).exists():
                raise VoxSpaceError(f"canvas {c['name']}: {c['initial']} not found")
            self.canvas(c["name"], c["position"], c["size"], c["voxel"], c["palette"], c.get("yaw", 0.0),
                        c.get("initial", ""), c.get("builders", ""), c.get("prompt", ""), c.get("range"))
        for t in d.get("traffic", []):
            self.traffic(t["name"], t["path"], {m["name"]: self._grid(m, "traffic model") for m in t["models"]},
                         t["speed"], t["count"], t.get("loop", True))
        for dd in d.get("districts", []):
            sub = self.folder / dd["folder"]
            tri_max = int(district_doc(sub).get("budget", {}).get("triangles", DISTRICT_TRI_MAX))  # fails early
            self.district(dd["id"], functools.partial(district_scene, str(sub)), dd.get("load"), dd.get("free"),
                          dd.get("covers", []), tri_max)

    def _grid(self, entry: dict, kind: str) -> VoxelGrid:
        data = self.models.get(entry["file"])
        path = self.folder / entry["file"]
        if data is None and not path.exists():
            raise VoxSpaceError(f"{kind} {entry['name']}: {entry['file']} not found")
        try:
            return vox_to_grid(data if data is not None else path.read_bytes(), entry["voxel"], entry["bounds"]["lo"], entry["bounds"]["hi"],
                               entry.get("origin", [0, 0, 0]), entry.get("materials", {}), entry["file"])
        except VoxError as e:
            raise VoxSpaceError(f"{entry['file']}: {e}") from None


def build(folder: Path, check_only: bool = False) -> int:
    """Builds a source folder into scene.glb + space.json (same folder)."""
    folder = Path(folder)
    try:
        exp = expand(folder, load(folder))
        doc = exp.doc
        scene = VoxSpaceScene(folder, doc, exp.models)
        scene.build()
        scene.logic_files.update(exp.files)
    except VoxSpaceError as e:
        print(f"{folder}: {e}", file=sys.stderr)
        return 1
    tri_max = int(doc.get("budget", {}).get("triangles", DEFAULT_TRI_MAX))
    manifest = dict(doc.get("manifest", {}))
    if scene.spawns and "spawn" not in manifest:
        manifest["spawn"] = scene.spawns[0]["name"]
    if scene.auto_colliders:
        print(f"  {scene.auto_colliders} collider boxes made from voxels")
    return write_space(scene, folder, manifest, (1, tri_max), check=check_only,
                       generator=f"webspace voxspace {folder.resolve().name}",
                       fix_hint=f"run python tools/build.py space {folder.as_posix()} and commit it")


# ---------------------------------------------------------------------------
# Saving a scene as a source (generators, the template)
# ---------------------------------------------------------------------------


def _clean(values) -> list[float]:
    return [r(float(v)) for v in values]


def export_scene(scene: SpaceScene, manifest: dict, folder: Path, tri_max: int = DEFAULT_TRI_MAX,
                 collide: dict[str, str] | None = None, district: bool = False) -> list[str]:
    """Saves a built SpaceScene as a source folder. Voxel layers and props
    become .vox files; colliders, spawns, portals, cameras, lights, zones,
    interactables and logic go to voxspace.json, and the logic's files
    (rules, sounds) are copied.
    `collide` picks "auto" per layer name (default "none": the scene's own
    colliders are saved). Returns notes on what a source cannot hold
    (plain meshes, extra nodes), which are left out."""
    folder = Path(folder)
    notes = []
    if district:
        held = [what for what, has in (("spawn points", scene.spawns), ("portals", scene.links), ("views", scene.views),
                                       ("logic", scene.has_logic()), ("panes", scene.panes),
                                       ("districts", scene.districts)) if has]
        if held:
            raise VoxSpaceError(f"district {folder.name} holds {', '.join(held)}: a district holds only world")
    if any(m.triangles for m in scene.meshes.values()):
        notes.append("plain (non-voxel) meshes are not part of voxel sources and were left out")
    for e in scene.extra_nodes:
        notes.append(f"extra node {e['name']} is not part of voxel sources and was left out")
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

    doc = {"format": FORMAT, "version": VERSION,
           "manifest": {k: v for k, v in manifest.items() if k not in ("format", "scene")},
           "budget": {"triangles": int(tri_max)}}
    if scene.voxel_materials is not None:
        doc["materials"] = scene.voxel_materials
    if scene.edges != "wall":
        doc["edges"] = scene.edges
    doc["layers"] = layers
    doc["colliders"] = colliders
    doc["spawns"] = [placed(s, {"title": s["title"]}) for s in scene.spawns]
    if scene.seats:
        doc["seats"] = [placed(st, {} if st["height"] == SEAT_HEIGHT else {"height": r(st["height"])})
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
        doc["lights"] = [_light_source(lt) for lt in scene.lights]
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
    if scene.zones:
        doc["zones"] = [{"name": z["name"], "box": {"lo": _clean(z["lo"]), "hi": _clean(z["hi"])}} for z in scene.zones]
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
        doc["logic"] = {k: scene.logic[k] for k in LOGIC_KEYS + LOGIC_VALUES if scene.logic.get(k)}
    if scene.npcs:
        doc["npcs"] = [{"name": n["name"], "position": _clean(n["t"]), **({"yaw": r(n["yaw"])} if n["yaw"] else {}),
                        **{k: n[k] for k in NPC_FIELDS if k in n}} for n in scene.npcs]
    if scene.nav is not None:
        doc["nav"] = scene.nav  # "auto" is made again on every build
    if scene.canvases:
        doc["canvases"] = [{"name": c["name"], "position": c["at"], **({"yaw": r(c["yaw"])} if c["yaw"] else {}),
                            **{k: v for k, v in scene.canvas_entry(c).items() if k in CANVAS_FIELDS}}
                           for c in scene.canvases]
    if scene.sets:
        doc["sets"] = [{"name": st["name"],
                        "models": [_grid_entry(folder, f"sets/{st['name']}", m, grid) for m, grid in st["models"].items()],
                        **{k: st[k] for k in SET_FIELDS if k in st}} for st in scene.sets]
    if scene.lanes:
        lanes = []
        for t in scene.lanes:
            models = []
            for m in t["models"]:
                entry = _grid_entry(folder, f"traffic/{t['name']}", m["model"], m["grid"])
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
        work = [(d["make"], folder / sub, d["tri_max"]) for d, sub in zip(scene.districts, subs)]
        for d, sub, found in zip(scene.districts, subs, _export_districts(work)):
            notes += [f"district {d['id']}: {n}" for n in found]
            entry = {"id": d["id"], "folder": sub}
            entry.update({k: r(float(d[k])) for k in ("load", "free") if d[k] is not None})
            if d["covers"]:
                entry["covers"] = list(d["covers"])
            entries.append(entry)
        doc["districts"] = entries
    if district:
        doc = {k: doc[k] for k in DISTRICT_KEYS if k in doc}
    for rel, data in sorted(scene.logic_files.items()):
        (folder / rel).parent.mkdir(parents=True, exist_ok=True)
        (folder / rel).write_bytes(data)
    save(folder, doc)
    return notes


def _export_district(args: tuple) -> list[str]:
    make, folder, tri_max = args
    scene = make()
    scene.build()
    return export_scene(scene, {}, folder, tri_max, district=True)


def _export_districts(work: list[tuple]) -> list[list[str]]:
    """_export_district for each, a few processes at a time (each holds its
    own voxels), in order; a `make` that does not pickle runs here."""
    jobs = min(len(work), DISTRICT_JOBS_MAX, os.cpu_count() or 1)
    if jobs > 1:
        try:
            pickle.dumps([w[0] for w in work])
        except (pickle.PicklingError, AttributeError, TypeError):
            jobs = 1
    if jobs < 2:
        return [_export_district(w) for w in work]
    with ProcessPoolExecutor(max_workers=jobs) as pool:
        return list(pool.map(_export_district, work))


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
                    item.update(neon_source(pal.neon[i]))
            mats.setdefault(kind, []).append(item)
    if mats:
        entry["materials"] = dict(sorted(mats.items()))
    return entry


def _light_source(lt: dict) -> dict:
    """A light as voxspace.json lists it: only what differs from the defaults."""
    out = {"name": lt["name"], "type": lt["type"], "position": _clean(lt["position"])}
    keys = [k for k in LIGHT_DEFAULTS if lt["type"] == "spot" or k not in ("yaw", "pitch", "angle")]
    out.update({k: lt[k] for k in keys if lt[k] != LIGHT_DEFAULTS[k]})
    return out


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

    scene = SpaceScene("starter", {})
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
    ap = argparse.ArgumentParser(description="Voxel space sources: make, build and check them")
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build", help="build voxspace.json + voxels/*.vox into scene.glb + space.json")
    b.add_argument("folder", type=Path)
    b.add_argument("--check", action="store_true", help="fail if the committed space.json does not match")
    n = sub.add_parser("new", help="write the starter template into a folder")
    n.add_argument("folder", type=Path)
    n.add_argument("--title", default="My space")
    n.add_argument("--size", type=float, default=32.0, help="lawn width in metres (16 to 128)")
    n.add_argument("--voxel", type=float, default=0.25, help="cube size in metres")
    n.add_argument("--force", action="store_true", help="overwrite an existing source")
    args = ap.parse_args(argv)
    if args.cmd == "new":
        try:
            new_space(args.folder, args.title, args.size, args.voxel, args.force)
        except VoxSpaceError as e:
            print(f"{args.folder}: {e}", file=sys.stderr)
            return 1
        print(f"wrote {args.folder / SOURCE} and {args.folder / 'voxels'}/")
        return 0
    return build(args.folder, args.check)


if __name__ == "__main__":
    sys.exit(main())
