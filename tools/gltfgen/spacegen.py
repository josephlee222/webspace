"""Shared scaffolding for sample-space generators (samples/<name>/generate.py).

A generator subclasses SpaceScene, adds voxel layers and props, colliders, spawn points and portals in build(), and calls
run(), which saves the scene as a voxel space source (voxspace.py) and has
`wsd build` make the space from it. Output is byte-identical on every OS
(floats go through r()), so the committed space.json can carry the scene's
sha256.

Voxel spaces fill VoxelGrids (voxel.py) and hand them to add_voxels(); wsd
meshes them into chunks with baked corner shading. view() records camera
positions for `build.py shots`.

    class Gallery(SpaceScene):
        def build(self): ...

    sys.exit(run(Gallery(...), HERE, manifest_fields, tri_max=20_000))
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import pickle
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from gltfgen import GLB, Mesh, pack_glb, r, yaw_quat
import portalstyle

ROOT = Path(__file__).resolve().parents[2]

# Edge walls (v0.3.1, edge_walls()): the extra the app reads to put a body
# on its avatars-only layer, how thick the walls are and how far they reach
# over the highest collider, metres.
# How far a pane stands in front of the surface it hangs on: enough that the
# two never fight for the same depth, too little to see as a gap.
PANE_LIFT = 0.02
EDGE_EXTRA = "ws:blocks"
# Seats (0.4.0 M25.4, OMI_seat): how high a seat's top is over the floor
# by default (the app's sit clip fits 0.45 m), how deep it is front to
# back, and how far in front of the seat the feet go.
SEAT_HEIGHT = 0.45
SEAT_DEPTH = 0.4
SEAT_FEET = 0.1
EDGE_THICK = 1.0
EDGE_ABOVE = 6.0
EDGES = ("wall", "open")
NAV_FILE = "logic/nav.json"  # the server reads it; apps never download it
NPC_FIELDS = ("title", "avatar", "model", "speed", "prompt", "range", "notice", "look_at_players", "visible")
# Prop sets (v0.3 M18): logic.json's sets fields besides models, and the
# server's limits (server/internal/logic/sets.go).
SET_FIELDS = ("positions", "grid", "yaw", "initial", "labels", "prompts", "range")
SET_MODEL_TRI_MAX = 1500  # a set model is drawn once for every item
SET_MAX_ITEMS = 256
# Traffic lanes (0.4.0 M24-B, traffic()): cars, boats and drones the app
# moves along a path from the shared clock. Each model is drawn once per
# car, so it stays small; a lane's models sit under a node with these extras.
TRAFFIC_EXTRA = "ws:traffic"
TRAFFIC_MODEL_TRI_MAX = 800
TRAFFIC_MAX_POINTS = 64
TRAFFIC_MAX_COUNT = 256
TRAFFIC_MAX_MODELS = 4
TRAFFIC_MAX_LANES = 64
TRAFFIC_SPEED = (0.5, 80.0)
TRAFFIC_CHUNK = 64.0  # one mesh per model (models are at most a few metres)
# Older apps hide a lane's models: they show only within this many metres.
TRAFFIC_HIDE = 0.01
# Districts (0.4.0 M24-A): parts of a big space streamed on their own, as
# manifest chunks. The limits are the app's and wsd's (manifest.hpp,
# space/validate.go); each district is held to a phone's budget alone.
DISTRICT_FOLDER = "districts"
DISTRICT_TRI_MAX = 160_000
DISTRICT_MAX = 4096
DISTRICT_RADIUS_MAX = 10_000.0
DISTRICT_COVERS_MAX = 64
DISTRICT_JOBS_MAX = 4  # districts built at once: each holds its own voxels
_DISTRICT_ID = re.compile(r"^[A-Za-z0-9_-]{1,64}$")

# name: (base colour RGBA, metallic, roughness, texture name or None, emissive RGB or None)
Material = tuple



def seat_points(height: float) -> dict:
    """OMI_seat's points for a seat facing -Z whose top middle is the node
    and whose floor is `height` under it: the back at the rear edge, the
    knees at the front edge, the feet on the floor a little ahead."""
    half = SEAT_DEPTH / 2
    return {"back": [0.0, 0.0, r(half)], "foot": [0.0, r(-height), r(-half - SEAT_FEET)], "knee": [0.0, 0.0, r(-half)]}

class SpaceScene:
    """Everything a sample space is made of, written out by to_glb()."""

    def __init__(self, name: str, materials: dict[str, Material], textures: dict[str, bytes] | None = None) -> None:
        self.name = name
        self.materials = materials
        self.textures = textures or {}  # texture name -> PNG bytes
        self.meshes = {m: Mesh() for m in materials}
        self.colliders: list[dict] = []  # {"name", "shape", "t", "yaw"}
        self.hulls: list[tuple[str, list]] = []  # convex collider point sets
        # "wall": invisible walls round the colliders keep avatars on the
        # world (edge_walls()); "open" leaves the edges open.
        self.edges = "wall"
        self.spawns: list[dict] = []  # {"name", "title", "t", "yaw"}
        self.seats: list[dict] = []  # seat(): {"name", "t", "yaw", "height"}
        self.links: list[dict] = []  # {"name", "uri", "t", "yaw", "title"?, "size"?, "style"?}
        self.extra_nodes: list[dict] = []  # {"name", "mesh", "material", "t", "extras"}
        self.voxel_layers: list[dict] = []  # add_voxels()
        self.voxel_materials: dict[str, dict] | None = None  # None: voxmesh.DEFAULT_MATERIALS
        self._anims = None  # neon.AnimTable shared by every layer and prop (made when needed)
        self.views: list[dict] = []  # {"name", "eye", "target", "fov"} for build.py shots
        self.lights: list[dict] = []  # light(); glow lights come from the voxel layers
        # Space logic (v0.2 M10-C, docs/logic.md): props are voxel models
        # with their own node (logic shows, hides and moves them), zones
        # and interactables are placed in metres, `logic` holds the other
        # public sections of logic.json (things, lights, panes, sounds),
        # and `logic_files` the files the logic needs, by their path in the
        # space folder ("logic/rules.json", "sounds/click.wav").
        self.props: list[dict] = []  # add_prop()
        self.logic: dict = {}
        self.zones: list[dict] = []  # zone(): {"name", "lo", "hi"}
        self.interactables: list[dict] = []  # interactable(): {"name", "at", "range", "prompt", "nodes"}
        self.logic_files: dict[str, bytes] = {}
        self.panes: list[dict] = []  # pane(): {"name", "t", "yaw", "pitch", "size"}
        # NPCs (v0.3 M17): npc() places them; `nav` is None, "auto" (made
        # from the colliders by navgen.py) or a graph {"points", "links"};
        # either way it goes to logic/nav.json, which the server keeps.
        self.npcs: list[dict] = []
        self.nav: str | dict | None = None
        # Prop sets (v0.3 M18): prop_set() places many copies of a few
        # small voxel models; each model is its own small .glb (set_model_file).
        # logic["hud"] and logic["min_app"] go to logic.json as they are.
        self.sets: list[dict] = []
        # Build canvases (0.4.0, docs/logic.md#canvases): canvas() places
        # them; logic["palettes"] holds the named colour lists they use.
        self.canvases: list[dict] = []
        # Glow cubes give lights (all_lights); a set model's glow only glows,
        # or a field of 256 lamps would be 256 lights.
        self.glow_lights = True
        # Districts (0.4.0 M24-A, district()). write_space builds them and
        # fills `edge_boxes` (their collider boxes, so the edge walls go
        # round the whole city) and `nav_extra` (their colliders and hulls,
        # so nav "auto" walks them too).
        self.districts: list[dict] = []
        self.edge_boxes: list[tuple] = []
        # Traffic lanes (0.4.0 M24-B, traffic()).
        self.lanes: list[dict] = []
        self.nav_extra: list[tuple[list, list]] = []

    def build(self) -> None:
        raise NotImplementedError

    @property
    def triangles(self) -> int:
        return (sum(m.triangles for m in self.meshes.values()) + sum(e["mesh"].triangles for e in self.extra_nodes)
                + sum(sum(self.chunk_triangles(layer).values())
                      for layer in [*self.voxel_layers, *self.props, *self.traffic_models()]))

    # voxels -----------------------------------------------------------------
    def add_voxels(self, name: str, grid, visible_from: float | None = None, visible_until: float | None = None,
                   chunk: float = 16.0) -> None:
        """Meshes a VoxelGrid into the scene as node `name`, one child per
        chunk. visible_from / visible_until (metres) become the
        ws:visible_* extras: pair a grid with its downsampled() copy for a
        far-away level of detail."""
        if visible_from is not None and visible_until is not None and visible_until <= visible_from:
            raise ValueError(f"{name}: visible_until must be greater than visible_from")
        self.voxel_layers.append({"name": name, "grid": grid, "from": visible_from, "until": visible_until,
                                  "chunk": chunk, "mesh": None})

    def _voxel_mesh(self, layer: dict):
        if layer["mesh"] is None:
            from voxmesh import DEFAULT_MATERIALS, mesh_grid
            if layer["grid"].palette.neon and self._anims is None:
                from neon import AnimTable
                self._anims = AnimTable()
            layer["mesh"] = mesh_grid(layer["grid"], layer["chunk"], self.voxel_materials or DEFAULT_MATERIALS,
                                      hide_bottom=not layer.get("bottom"), anims=self._anims,
                                      spill=self._spill_into(layer))
        return layer["mesh"]

    def _spill_into(self, layer: dict) -> list[dict]:
        """Neon spill from the other layers shown at the same distances
        (neon.py); props neither give nor take it (logic may move them)."""
        if layer not in self.voxel_layers:
            return []
        from neon import sources
        out = []
        for other in self.voxel_layers:
            if other is not layer and (other["from"], other["until"]) == (layer["from"], layer["until"]) \
                    and other["grid"].palette.neon:
                out += sources(other["grid"])
        return out

    def chunk_triangles(self, layer: dict) -> dict[tuple[int, int], int]:
        from voxmesh import chunk_triangles
        return chunk_triangles(self._voxel_mesh(layer))

    def mesh_boxes(self) -> list[tuple[str, tuple, tuple]]:
        """(name, lo, hi) of every mesh the file will hold, as written: the
        plain meshes and each voxel chunk (lights.check_lights)."""
        boxes = []

        def add(name, positions):
            if positions:
                xs, ys, zs = zip(*positions)
                boxes.append((name, (min(xs), min(ys), min(zs)), (max(xs), max(ys), max(zs))))

        for name, mesh in self.meshes.items():
            add(name, mesh.pos)
        for layer in self.voxel_layers:
            for (cx, cz), parts in sorted(self._voxel_mesh(layer).items()):
                add(f"{layer['name']}_{cx}_{cz}", [p for vm in parts.values() for p in vm.pos])
        for prop in self.props:  # where they start (yaw left out: props are small)
            t = prop["t"]
            add(prop["name"], [(p[0] + t[0], p[1] + t[1], p[2] + t[2])
                               for parts in self._voxel_mesh(prop).values() for vm in parts.values() for p in vm.pos])
        return boxes

    # props and logic -----------------------------------------------------------
    def add_prop(self, name: str, grid, position=(0.0, 0.0, 0.0), yaw: float = 0.0, collide: str = "none") -> None:
        """A small voxel model as its own node `name` at `position` (metres,
        the grid's own frame is relative to it), so space logic can show,
        hide, move and animate it. collide "auto" adds boxes from its cubes
        where it starts (they do not follow a move)."""
        if any(p["name"] == name for p in self.props):
            raise ValueError(f"prop {name} is added twice")
        if collide not in ("auto", "none") or (collide == "auto" and yaw):
            raise ValueError(f"prop {name}: collide is \"auto\" or \"none\", and \"auto\" needs yaw 0")
        if collide == "auto":
            from voxspace import add_auto_colliders
            add_auto_colliders(self, name, grid, position)
        self.props.append({"name": name, "grid": grid, "t": [r(float(v)) for v in position], "yaw": float(yaw),
                           "collide": collide, "mesh": None, "chunk": 16.0, "from": None, "until": None})

    def zone(self, name: str, lo, hi) -> None:
        """A box (metres) the room watches avatars enter and leave."""
        self.zones.append({"name": name, "lo": [r(float(v)) for v in lo], "hi": [r(float(v)) for v in hi]})

    def canvas(self, name: str, at, size, voxel: float, palette, yaw: float = 0.0, initial: str = "",
               builders: str = "", prompt: str = "", range_m: float | None = None) -> None:
        """A build canvas (0.4.0): `size` cells of `voxel` metres along x, y
        (up) and z from its low corner `at`, turned by `yaw` (0, 90, 180,
        270) about it. `palette` is a list of "#rrggbb" colours or the name
        of one in logic["palettes"]; `initial` a .vox file of the space with
        the starting blocks; `builders` "everyone" or "nobody" (default);
        `prompt` shows to builders within `range_m` of its box."""
        self.canvases.append({"name": name, "at": [r(float(v)) for v in at], "size": [int(v) for v in size],
                              "voxel": float(voxel), "yaw": float(yaw), "palette": palette, "initial": initial,
                              "builders": builders, "prompt": prompt, "range": range_m})

    def canvas_entry(self, c: dict) -> dict:
        """logic.json's entry for canvas `c` (canvas())."""
        e = {"at": c["at"], "size": c["size"], "voxel": r(c["voxel"])}
        if c["yaw"]:
            e["yaw"] = r(c["yaw"])
        e["palette"] = c["palette"]
        for k in ("builders", "prompt"):
            if c[k]:
                e[k] = c[k]
        if c["range"] is not None:
            e["range"] = c["range"]
        if c["initial"]:
            e["initial"] = c["initial"]
        return e

    def interactable(self, name: str, at, range_m: float | None = None, prompt: str = "",
                     nodes: list[str] | None = None) -> None:
        """Something to press at `at` (metres): the prompt and the nodes a
        visitor can tap (docs/logic.md)."""
        self.interactables.append({"name": name, "at": [r(float(v)) for v in at], "range": range_m,
                                   "prompt": prompt, "nodes": list(nodes or [])})

    def pane(self, name: str, position, size, yaw: float = 0.0, pitch: float = 0.0) -> None:
        """Where logic pane `name` is drawn (v0.2 M11.2): a WS_pane node
        centred on `position` (metres), `size` [width, height] metres,
        facing +Z after `yaw` (so like a portal, face it into the room) and
        tilted by `pitch` degrees (positive leans the top back). The same
        pane may be placed more than once. A pane on a board or a wall goes
        PANE_LIFT in front of its face, so it looks fixed to it."""
        w, h = (float(v) for v in size)
        if not (0.25 <= w <= 16 and 0.25 <= h <= 16):
            raise ValueError(f"pane {name}: size must be 0.25 to 16 m a side")
        self.panes.append({"name": name, "t": [r(float(v)) for v in position], "yaw": float(yaw),
                           "pitch": float(pitch), "size": [r(w), r(h)]})

    def npc(self, name: str, position, yaw: float = 0.0, **settings) -> None:
        """A character the room walks (docs/npcs.md): `name` is its logic
        name; settings are logic.json's npc fields (title -> "name",
        avatar or model, speed, prompt, range, notice, look_at_players,
        visible)."""
        unknown = set(settings) - set(NPC_FIELDS)
        if unknown:
            raise ValueError(f"npc {name}: unknown setting {sorted(unknown)[0]!r}")
        self.npcs.append({"name": name, "t": [r(float(v)) for v in position], "yaw": float(yaw), **settings})

    def prop_set(self, name: str, models: dict, positions=None, grid: dict | None = None, **settings) -> None:
        """Many copies of a few small voxel models (docs/games.md): `models`
        maps a model name to its VoxelGrid (the grid's origin is the item's
        point), `positions` lists every item's point or `grid` lays them out
        ({"at", "columns", "rows", "step": [x, z]}); settings are the rest of
        logic.json's set fields (yaw, initial, labels, prompts, range)."""
        unknown = set(settings) - set(SET_FIELDS)
        if unknown:
            raise ValueError(f"set {name}: unknown setting {sorted(unknown)[0]!r}")
        if (positions is None) == (grid is None):
            raise ValueError(f"set {name}: give positions or grid")
        if any(x["name"] == name for x in self.sets):
            raise ValueError(f"set {name} is added twice")
        if not models:
            raise ValueError(f"set {name}: needs a model")
        count = len(positions) if positions is not None else int(grid["columns"]) * int(grid["rows"])
        if not 1 <= count <= SET_MAX_ITEMS:
            raise ValueError(f"set {name}: 1 to {SET_MAX_ITEMS} items")
        entry = {"name": name, "models": dict(models), **settings}
        if positions is not None:
            entry["positions"] = [[r(float(v)) for v in p] for p in positions]
        else:
            entry["grid"] = {"at": [r(float(v)) for v in grid["at"]], "columns": int(grid["columns"]),
                             "rows": int(grid["rows"]), "step": [r(float(v)) for v in grid["step"]]}
        self.sets.append(entry)

    @staticmethod
    def set_model_file(set_name: str, model: str) -> str:
        """Where a set model's .glb goes in the space folder."""
        return f"sets/{set_name}/{model}.glb"

    def set_model_glbs(self, generator: str) -> dict[str, bytes]:
        """Each set model as a small .glb, by its path in the space folder.
        Raises ValueError for a model over SET_MODEL_TRI_MAX triangles."""
        out = {}
        for st in self.sets:
            for m, grid in st["models"].items():
                model = SpaceScene(f"{st['name']}_{m}", {})
                model.voxel_materials = self.voxel_materials
                model.glow_lights = False
                model.add_voxels(m, grid)
                if model.triangles > SET_MODEL_TRI_MAX:
                    raise ValueError(f"set {st['name']} model {m}: {model.triangles} triangles, more than "
                                     f"{SET_MODEL_TRI_MAX} (it is drawn once for every item)")
                out[self.set_model_file(st["name"], m)] = model.to_glb(generator)
        return out

    def nav_text(self) -> str:
        """logic/nav.json for `nav` ("" without one)."""
        import navgen
        if self.nav is None:
            return ""
        if self.nav == "auto":
            starts = [s["t"] for s in self.spawns] + [n["t"] for n in self.npcs]
            colliders, hulls = list(self.colliders), list(self.hulls)
            for extra, extra_hulls in self.nav_extra:  # districts' colliders, hull numbers moved past ours
                base = len(hulls)
                hulls += extra_hulls
                colliders += [{**c, "shape": {**c["shape"], "hull": c["shape"]["hull"] + base}}
                              if c["shape"]["type"] == "convex" else c for c in extra]
            return navgen.dumps(navgen.generate(colliders, hulls, starts))
        return navgen.dumps(self.nav)

    def has_logic(self) -> bool:
        return bool(self.logic or self.zones or self.interactables or self.npcs or self.sets or self.canvases
                    or self.nav is not None)

    def logic_document(self) -> dict:
        """logic.json ("webspace-logic/1") from the parts above."""
        doc = {"format": "webspace-logic/1"}
        for key in ("things", "lights"):
            if self.logic.get(key):
                doc[key] = self.logic[key]
        if self.zones:
            doc["zones"] = {z["name"]: {"box": [z["lo"], z["hi"]]} for z in self.zones}
        if self.interactables:
            items = {}
            for it in self.interactables:
                e = {"at": it["at"]}
                if it["range"] is not None:
                    e["range"] = r(float(it["range"]))
                if it["prompt"]:
                    e["prompt"] = it["prompt"]
                if it["nodes"]:
                    e["nodes"] = it["nodes"]
                items[it["name"]] = e
            doc["interactables"] = items
        for key in ("panes", "sounds", "portals"):
            if self.logic.get(key):
                doc[key] = self.logic[key]
        if self.npcs:
            items = {}
            for n in self.npcs:
                e = {"name": n["title"]} if n.get("title") else {}
                for k in ("avatar", "model"):
                    if n.get(k):
                        e[k] = n[k]
                e["at"] = n["t"]
                if n["yaw"]:
                    e["yaw"] = r(n["yaw"])
                for k in ("speed", "range", "notice"):
                    if n.get(k) is not None:
                        e[k] = r(float(n[k]))
                if n.get("prompt"):
                    e["prompt"] = n["prompt"]
                if n.get("visible") is False:
                    e["visible"] = False
                if n.get("look_at_players"):
                    e["look_at_players"] = True
                items[n["name"]] = e
            doc["npcs"] = items
        if self.sets:
            doc["sets"] = {st["name"]: {
                **{k: st[k] for k in ("positions", "grid") if k in st},
                "models": {m: self.set_model_file(st["name"], m) for m in st["models"]},
                **{k: st[k] for k in SET_FIELDS[2:] if st.get(k) not in (None, "", [], {}, 0, 0.0)},
            } for st in self.sets}
        for key in ("hud", "min_app", "palettes"):
            if self.logic.get(key):
                doc[key] = self.logic[key]
        if self.canvases:
            doc["canvases"] = {c["name"]: self.canvas_entry(c) for c in self.canvases}
        if self.nav is not None:
            doc["nav"] = NAV_FILE
        return doc

    # lights -----------------------------------------------------------------
    def light(self, name: str, position, **settings) -> None:
        """A point or spot light (lights.py lists the settings)."""
        from lights import check
        self.lights.append(check({"name": name, "position": [r(v) for v in position], **settings},
                                 f"light {name}"))

    def all_lights(self) -> list[dict]:
        """The authored lights, then one per cluster of light-giving glow
        cubes in each voxel layer (not in far level-of-detail copies, which
        share the palette)."""
        from lights import glow_lights
        out = list(self.lights)
        for layer in self.voxel_layers if self.glow_lights else []:
            if layer["from"] is None:
                out += glow_lights(layer["grid"], layer["name"])
        return out

    def view(self, name: str, eye, target, fov: float = 60.0) -> None:
        """A camera for `build.py shots` (PR pictures): eye and target in metres."""
        self.views.append({"name": name, "eye": [r(v) for v in eye], "target": [r(v) for v in target],
                           "fov": r(fov)})

    # colliders --------------------------------------------------------------
    def col_box(self, name, center, size, yaw=0.0):
        self.colliders.append({"name": name, "shape": {"type": "box", "box": {"size": [r(s) for s in size]}},
                               "t": center, "yaw": yaw})

    def col_cyl(self, name, base, radius, height):
        c = (base[0], base[1] + height / 2, base[2])
        self.colliders.append({"name": name, "shape": {"type": "cylinder",
                                                       "cylinder": {"radius": r(radius), "height": r(height)}},
                               "t": c, "yaw": 0.0})

    def col_sphere(self, name, center, radius):
        self.colliders.append({"name": name, "shape": {"type": "sphere", "sphere": {"radius": r(radius)}},
                               "t": center, "yaw": 0.0})

    def col_hull(self, name, center, points, yaw=0.0):
        self.hulls.append((name, points))
        self.colliders.append({"name": name, "shape": {"type": "convex", "hull": len(self.hulls) - 1},
                               "t": center, "yaw": yaw})

    def collider_bounds(self) -> tuple[list[float], list[float]] | None:
        """The box round every collider (lo, hi), in metres; None without any.
        Yawed shapes count with their rotated corners."""
        lo, hi = [math.inf] * 3, [-math.inf] * 3
        for c in self.colliders:
            sh = c["shape"]
            if sh["type"] == "box":
                sx, sy, sz = sh["box"]["size"]
                pts = [(x, y, z) for x in (-sx / 2, sx / 2) for y in (-sy / 2, sy / 2) for z in (-sz / 2, sz / 2)]
            elif sh["type"] == "cylinder":
                rad, h = sh["cylinder"]["radius"], sh["cylinder"]["height"]
                pts = [(x, y, z) for x in (-rad, rad) for y in (-h / 2, h / 2) for z in (-rad, rad)]
            elif sh["type"] == "sphere":
                rad = sh["sphere"]["radius"]
                pts = [(x, y, z) for x in (-rad, rad) for y in (-rad, rad) for z in (-rad, rad)]
            else:
                pts = [tuple(q) for q in self.hulls[sh["hull"]][1]]
            cy, sy_ = math.cos(math.radians(c["yaw"])), math.sin(math.radians(c["yaw"]))
            for x, y, z in pts:
                w = (c["t"][0] + x * cy + z * sy_, c["t"][1] + y, c["t"][2] - x * sy_ + z * cy)
                for k in range(3):
                    lo[k], hi[k] = min(lo[k], w[k]), max(hi[k], w[k])
        return (lo, hi) if self.colliders else None

    def edge_walls(self) -> list[dict]:
        """Four invisible walls just outside collider_bounds() when `edges` is
        "wall" (the default): EDGE_THICK thick, from the bottom of the lowest
        collider (so the respawn floor, SpaceInfo.lowest_collider_y, stays
        where the ground is) to EDGE_ABOVE over the highest. [] when "open"."""
        if self.edges != "wall":
            return []
        boxes = [b for b in (self.collider_bounds(), *self.edge_boxes) if b is not None]
        if not boxes:
            return []
        x0, y0, z0 = (min(b[0][k] for b in boxes) for k in range(3))
        x1, y1, z1 = (max(b[1][k] for b in boxes) for k in range(3))
        t = EDGE_THICK
        ylo, yhi = y0, y1 + EDGE_ABOVE
        cy, h = (ylo + yhi) / 2, yhi - ylo
        w, d = x1 - x0 + 2 * t, z1 - z0
        cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
        return [{"name": n, "t": (px, cy, pz), "shape": {"type": "box", "box": {"size": [r(sx), r(h), r(sz)]}}}
                for n, px, pz, sx, sz in (("north", cx, z0 - t / 2, w, t), ("south", cx, z1 + t / 2, w, t),
                                          ("west", x0 - t / 2, cz, t, d), ("east", x1 + t / 2, cz, t, d))]

    # traffic ------------------------------------------------------------------
    def traffic(self, name: str, path, models: dict, speed: float, count: int, loop: bool = True) -> None:
        """A traffic lane (docs/voxel-spaces.md#traffic): `count` copies of
        small voxel models (a model's world point (0, 0, 0) rides the path,
        its front facing -Z) spaced evenly along `path` (2 to 64 points,
        metres) at `speed` m/s, round and round (`loop`) or back and forth.
        The app moves them on the GPU from the shared clock, so every
        visitor sees the same cars; older apps show none."""
        if any(t["name"] == name for t in self.lanes):
            raise ValueError(f"traffic {name!r}: a lane name is used once")
        if len(self.lanes) >= TRAFFIC_MAX_LANES:
            raise ValueError(f"at most {TRAFFIC_MAX_LANES} traffic lanes")
        problem = traffic_problem(name, path, speed, count, loop, len(models))
        if problem:
            raise ValueError(f"traffic {name}: {problem}")
        pts = [[r(float(v)) for v in p] for p in path]
        self.lanes.append({
            "name": name, "path": pts, "loop": bool(loop), "speed": float(speed), "count": count,
            "models": [{"name": f"traffic_{name}_{m}", "model": m, "grid": g, "from": None, "until": None,
                        "chunk": TRAFFIC_CHUNK, "mesh": None,
                        "bottom": True}  # a drone's underside is seen
                       for m, g in models.items()]})

    def traffic_models(self) -> list[dict]:
        return [m for t in self.lanes for m in t["models"]]

    # districts ----------------------------------------------------------------
    def district(self, id: str, make, load: float | None = None, free: float | None = None, covers=(),
                 tri_max: int = DISTRICT_TRI_MAX) -> None:
        """A part of a big space streamed on its own: districts/<id>.glb,
        listed as a manifest chunk (docs/voxel-spaces.md#districts).
        `make()` returns an unbuilt SpaceScene holding only world (cubes,
        meshes, props, lights, colliders); it must pickle (a class or a
        functools.partial of module-level things), because write_space
        builds districts in parallel processes. `load` and `free` are its
        streaming radii in metres from its box (the app's defaults: 60, and
        1.5 x load); `covers` names coarser districts it stands in for,
        which the app hides while every district covering them is shown."""
        self.districts.append({"id": id, "make": make, "load": load, "free": free, "covers": list(covers),
                               "tri_max": int(tri_max)})

    # people and links -------------------------------------------------------
    def spawn(self, name: str, title: str, t, yaw: float = 0.0) -> None:
        """A spawn point; yaw 0 looks towards -Z."""
        self.spawns.append({"name": name, "title": title, "t": t, "yaw": yaw})

    def seat(self, name: str, t, yaw: float = 0.0, height: float = SEAT_HEIGHT) -> None:
        """A seat people can sit on (0.4.0, OMI_seat): `t` is the middle of
        its top, the sitter faces `yaw` (0 looks towards -Z, like a spawn)
        and the floor is `height` metres under `t`. A bench is a row of
        seats about 0.6 m apart."""
        if not 0.1 <= height <= 2.0:
            raise ValueError(f"seat {name!r}: height {height} must be 0.1 to 2 metres")
        self.seats.append({"name": name, "t": t, "yaw": yaw, "height": height})

    def link(self, name: str, uri: str, t, yaw: float = 0.0, title: str = "", size=None, style=None) -> None:
        """An OMI_link portal standing on t. Its front (+Z after yaw) is where
        people come back out, so face it towards the room. `style` is a
        portal style (frame, surface, particles, label...; portalstyle.py,
        docs/portals.md#styles)."""
        if style:
            problems = portalstyle.check(style)
            if problems:
                raise ValueError(f"portal {name!r}: style {problems[0]}")
        self.links.append({"name": name, "uri": uri, "t": t, "yaw": yaw, "title": title, "size": size,
                           "style": dict(style) if style else None})

    # writer -----------------------------------------------------------------
    def to_glb(self, generator: str) -> bytes:
        g = GLB()
        images, textures, tex_index = [], [], {}
        # Sampler 0: smooth, for painted textures. Sampler 1: nearest with
        # mipmaps, for the voxel grain (one texel per cube).
        samplers = [{"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}]

        def add_texture(name: str, png: bytes, sampler: int) -> None:
            images.append({"name": name, "bufferView": g.image(png), "mimeType": "image/png"})
            textures.append({"sampler": sampler, "source": len(images) - 1})
            tex_index[name] = len(textures) - 1

        for name, png in self.textures.items():
            add_texture(name, png, 0)
        if self.voxel_layers or self.props or self.lanes:
            from voxmesh import grain_png
            samplers.append({"magFilter": 9728, "minFilter": 9986, "wrapS": 10497, "wrapT": 10497})
            add_texture("voxel_grain", grain_png(), 1)

        materials, mat_index = [], {}
        for name, (color, metal, rough, tex, emissive) in self.materials.items():
            pbr = {"baseColorFactor": list(color), "metallicFactor": metal, "roughnessFactor": rough}
            if tex:
                pbr["baseColorTexture"] = {"index": tex_index[tex]}
            m = {"name": name, "pbrMetallicRoughness": pbr}
            if emissive:
                m["emissiveFactor"] = list(emissive)
            materials.append(m)
            mat_index[name] = len(materials) - 1

        vox_mat_index = {}
        ws_material = False
        if self.voxel_layers or self.props or self.lanes:
            from voxmesh import DEFAULT_MATERIALS, material_settings
            # Mesh everything first: neon kinds, baked light and the
            # animation table are known once every layer and prop is meshed.
            parts = [vm for layer in self.voxel_layers + self.props + self.traffic_models()
                     for chunk in self._voxel_mesh(layer).values() for vm in chunk.items()]  # (kind, VoxMesh)
            used = {k for k, vm in parts if vm.triangles}
            lit = any(k == "voxel" and vm.uv2 for k, vm in parts)
            kinds = dict(self.voxel_materials or DEFAULT_MATERIALS)
            settings = material_settings(self.voxel_materials)
            kinds.update({k: settings[k] for k in ("neon", "holo") if k in used and k not in kinds})
            for kind, spec in kinds.items():
                pbr = {"baseColorFactor": [1.0, 1.0, 1.0, spec.get("alpha", 1.0)],
                       "metallicFactor": spec.get("metal", 0.0), "roughnessFactor": spec.get("rough", 0.9)}
                if spec.get("grain", True):
                    pbr["baseColorTexture"] = {"index": tex_index["voxel_grain"]}
                m = {"name": f"voxel_{kind}", "pbrMetallicRoughness": pbr}
                if spec.get("emissive"):
                    m["emissiveFactor"] = list(spec["emissive"])
                if spec.get("alpha", 1.0) < 1.0:
                    m["alphaMode"] = "BLEND"
                if kind == "water":  # the app's water shader (v0.2 M8.8), fed by voxmesh
                    m["extensions"] = {"WS_material": {"kind": "water", "flow": "TEXCOORD_0", "shore": "TEXCOORD_1"}}
                    ws_material = True
                elif kind in ("neon", "holo"):  # the app's neon shader (0.4.0 M20-A, neon.py)
                    ws = {"kind": kind, "strength": "TEXCOORD_1"}
                    if self._anims is not None and self._anims.rows:
                        ws["anims"] = [{k: r(v) if isinstance(v, float) else v for k, v in row.items()}
                                       for row in self._anims.rows]
                    m["extensions"] = {"WS_material": ws}
                    ws_material = True
                elif kind == "voxel" and lit:  # baked neon light (neon.bake)
                    m["extensions"] = {"WS_material": {"kind": "voxel", "light": "TEXCOORD_1"}}
                    ws_material = True
                materials.append(m)
                vox_mat_index[kind] = len(materials) - 1

        meshes, nodes, roots = [], [], []

        def add_mesh(name, mesh: Mesh, material: str | None) -> int:
            attrs = {"POSITION": g.accessor_vec(mesh.pos, "VEC3", minmax=True)}
            prim = {"attributes": attrs}
            if material is not None:  # collider hulls only need positions
                attrs["NORMAL"] = g.accessor_vec(mesh.nrm, "VEC3")
                if self.materials[material][3]:  # UVs only where a texture uses them
                    attrs["TEXCOORD_0"] = g.accessor_vec(mesh.uv, "VEC2")
                prim["material"] = mat_index[material]
            prim["indices"] = g.accessor_idx(mesh.idx)
            meshes.append({"name": name, "primitives": [prim]})
            return len(meshes) - 1

        def add_node(node: dict) -> int:
            nodes.append(node)
            return len(nodes) - 1

        visual = [add_node({"name": f"visual_{name}", "mesh": add_mesh(name, mesh, name)})
                  for name, mesh in self.meshes.items() if mesh.triangles]
        if visual:  # glTF forbids an empty children array (all-voxel spaces have none)
            roots.append(add_node({"name": "Visual", "children": visual}))

        def voxel_children(layer: dict) -> list[int]:
            children = []
            for (cx, cz), parts in sorted(self._voxel_mesh(layer).items()):
                prims = []
                for kind, vm in sorted(parts.items()):
                    if not vm.triangles:
                        continue
                    prims.append({
                        "attributes": {
                            "POSITION": g.accessor_vec(vm.pos, "VEC3", minmax=True),
                            "NORMAL": g.accessor_vec(vm.nrm, "VEC3"),
                            "COLOR_0": g.accessor_vec(vm.col, "VEC3"),
                            "TEXCOORD_0": g.accessor_vec(vm.uv, "VEC2"),
                        },
                        "indices": g.accessor_idx(vm.idx),
                        "material": vox_mat_index[kind],
                    })
                    if vm.uv2:
                        prims[-1]["attributes"]["TEXCOORD_1"] = g.accessor_vec(vm.uv2, "VEC2")
                if prims:
                    meshes.append({"name": f"{layer['name']}_{cx}_{cz}", "primitives": prims})
                    children.append(add_node({"name": f"{layer['name']}_{cx}_{cz}", "mesh": len(meshes) - 1}))
            return children

        for layer in self.voxel_layers:
            children = voxel_children(layer)
            node = {"name": layer["name"]}
            if children:
                node["children"] = children
            extras = {}
            if layer["from"] is not None:
                extras["ws:visible_from"] = r(layer["from"])
            if layer["until"] is not None:
                extras["ws:visible_until"] = r(layer["until"])
            if extras:
                node["extras"] = extras
            roots.append(add_node(node))

        for prop in self.props:
            node = {"name": prop["name"]}
            if any(prop["t"]):
                node["translation"] = prop["t"]
            if prop["yaw"]:
                node["rotation"] = yaw_quat(prop["yaw"])
            children = voxel_children(prop)
            if children:
                node["children"] = children
            roots.append(add_node(node))

        for lane in self.lanes:
            models = []
            for m in lane["models"]:
                node = {"name": m["name"], "extras": {"ws:visible_until": TRAFFIC_HIDE}}
                children = voxel_children(m)
                if children:
                    node["children"] = children
                models.append(add_node(node))
            roots.append(add_node({"name": f"traffic_{lane['name']}", "children": models, "extras": {
                TRAFFIC_EXTRA: {"path": lane["path"], "loop": lane["loop"], "speed": r(lane["speed"]),
                                "count": lane["count"]}}}))

        for extra in self.extra_nodes:
            roots.append(add_node({
                "name": extra["name"], "mesh": add_mesh(extra["name"], extra["mesh"], extra["material"]),
                "translation": [r(v) for v in extra["t"]], "extras": extra["extras"]}))

        # Collision: one static body with a child node per shape.
        hull_meshes = []
        for name, pts in self.hulls:
            # Only POSITION matters for a convex shape; the triangles keep the
            # mesh valid glTF (6-point wedge hulls from gltfgen.wedge_hull).
            hm = Mesh()
            for q in pts:
                hm.vert(q, (0, 1, 0), (0, 0))
            hm.idx = [0, 1, 4, 1, 5, 4, 0, 2, 1, 1, 2, 3, 2, 4, 5, 2, 5, 3, 0, 4, 2, 1, 3, 5]
            hull_meshes.append(add_mesh(f"{name}_hull", hm, None))
        shapes, col_children = [], []
        for c in self.colliders:
            shape = dict(c["shape"])
            if shape["type"] == "convex":
                shape = {"type": "convex", "convex": {"mesh": hull_meshes[shape.pop("hull")]}}
            shapes.append(shape)
            node = {"name": f"col_{c['name']}", "translation": [r(v) for v in c["t"]],
                    "extensions": {"OMI_physics_body": {"collider": {"shape": len(shapes) - 1}}}}
            if c["yaw"]:
                node["rotation"] = yaw_quat(c["yaw"])
            col_children.append(add_node(node))
        if col_children:
            roots.append(add_node({"name": "Colliders", "children": col_children,
                                   "extensions": {"OMI_physics_body": {"motion": {"type": "static"}}}}))

        # Edge walls (v0.3.1): invisible, avatars only (the app puts bodies
        # with "ws:blocks": "avatars" on a layer the camera ignores), so
        # nobody walks or runs off the world.
        wall_children = []
        for w in self.edge_walls():
            shapes.append(w["shape"])
            wall_children.append(add_node({"name": f"edge_{w['name']}", "translation": [r(v) for v in w["t"]],
                                           "extensions": {"OMI_physics_body": {"collider": {"shape": len(shapes) - 1}}}}))
        if wall_children:
            roots.append(add_node({"name": "EdgeWalls", "children": wall_children, "extras": {EDGE_EXTRA: "avatars"},
                                   "extensions": {"OMI_physics_body": {"motion": {"type": "static"}}}}))

        for s in self.spawns:
            roots.append(add_node({
                "name": s["name"], "translation": [r(v) for v in s["t"]], "rotation": yaw_quat(s["yaw"]),
                "extensions": {"OMI_spawn_point": {"title": s["title"]}}}))

        for ln in self.links:
            node = {"name": ln["name"], "translation": [r(v) for v in ln["t"]],
                    "extensions": {"OMI_link": {"uri": ln["uri"]}}}
            if ln["yaw"]:
                node["rotation"] = yaw_quat(ln["yaw"])
            extras = {}
            if ln["title"]:
                extras["ws:title"] = ln["title"]
            if ln["size"]:
                extras["ws:portal_size"] = [r(v) for v in ln["size"]]
            if ln.get("style"):
                extras[portalstyle.EXTRA] = ln["style"]
            if extras:
                node["extras"] = extras
            roots.append(add_node(node))

        for i, pn in enumerate(self.panes):
            from lights import yaw_pitch_quat
            node = {"name": f"Pane_{pn['name']}_{i}", "translation": [r(v) for v in pn["t"]],
                    "extensions": {"WS_pane": {"pane": pn["name"], "size": pn["size"]}}}
            if pn["yaw"] or pn["pitch"]:
                node["rotation"] = yaw_pitch_quat(pn["yaw"], -pn["pitch"])
            roots.append(add_node(node))

        for st in self.seats:
            node = {"name": st["name"], "translation": [r(v) for v in st["t"]],
                    "extensions": {"OMI_seat": seat_points(st["height"])}}
            if st["yaw"]:
                node["rotation"] = yaw_quat(st["yaw"])
            roots.append(add_node(node))

        root_ext = {"OMI_physics_shape": {"shapes": shapes}}
        lights = self.all_lights()
        if lights:
            from lights import to_gltf
            defs, light_nodes = to_gltf(lights)
            root_ext["KHR_lights_punctual"] = {"lights": defs}
            roots.append(add_node({"name": "Lights", "children": [add_node(n) for n in light_nodes]}))

        used = ["OMI_physics_body", "OMI_physics_shape", "OMI_spawn_point"]
        if self.links:
            used.append("OMI_link")
        if lights:
            used.append("KHR_lights_punctual")
        if ws_material:
            used.append("WS_material")
        if self.panes:
            used.append("WS_pane")
        if self.seats:
            used.append("OMI_seat")
        _check_node_names(nodes)
        doc = {
            "asset": {"version": "2.0", "generator": generator},
            "extensionsUsed": used,
            "extensions": root_ext,
            "scene": 0,
            "scenes": [{"name": self.name, "nodes": roots}],
            "nodes": nodes,
            "meshes": meshes,
            "materials": materials,
        }
        if textures:
            doc["textures"] = textures
            doc["images"] = images
            doc["samplers"] = samplers
        doc["accessors"] = g.accessors
        doc["bufferViews"] = g.views
        doc["buffers"] = [{"byteLength": len(g.bin) + (-len(g.bin) % 4)}]
        return pack_glb(doc, g.bin)


# Most triangles one voxel chunk may hold: about what a 2020 phone draws
# comfortably for the part of a space in view.
CHUNK_TRI_MAX = 40_000


def traffic_problem(name, path, speed, count, loop, models: int) -> str:
    """What is wrong with a traffic lane, or "" (SpaceScene.traffic and
    voxspace's traffic[] share it; wsd's builder says the same)."""
    if not isinstance(name, str) or not _DISTRICT_ID.fullmatch(name):
        return "name is letters, digits, _ or -"
    if not isinstance(path, (list, tuple)) or not 2 <= len(path) <= TRAFFIC_MAX_POINTS or any(
            not isinstance(p, (list, tuple)) or len(p) != 3
            or any(isinstance(v, bool) or not isinstance(v, (int, float)) for v in p) for p in path):
        return f"path lists 2 to {TRAFFIC_MAX_POINTS} points [x, y, z]"
    pts = [[r(float(v)) for v in p] for p in path]
    if any(pts[i] == pts[i + 1] for i in range(len(pts) - 1)) or (loop and pts[0] == pts[-1]):
        return "two path points in a row are the same"
    if isinstance(speed, bool) or not isinstance(speed, (int, float)) or not TRAFFIC_SPEED[0] <= speed <= TRAFFIC_SPEED[1]:
        return f"speed is {TRAFFIC_SPEED[0]:g} to {TRAFFIC_SPEED[1]:g} m/s"
    if isinstance(count, bool) or not isinstance(count, int) or not 1 <= count <= TRAFFIC_MAX_COUNT:
        return f"count is a whole number, 1 to {TRAFFIC_MAX_COUNT}"
    if not isinstance(loop, bool):
        return "loop is true or false"
    if not 1 <= models <= TRAFFIC_MAX_MODELS:
        return f"1 to {TRAFFIC_MAX_MODELS} models"
    return ""


def check_districts(districts: list[dict]) -> list[str]:
    """Problems with a district list ({id, load, free, covers}): ids are
    file names used once, radii in range with free >= load, and covers
    name other districts, once each, never looping back (the app and wsd
    refuse the same, manifest.cpp and space/validate.go)."""
    problems = []
    if len(districts) > DISTRICT_MAX:
        problems.append(f"more than {DISTRICT_MAX} districts")
    ids = {}
    for i, d in enumerate(districts):
        did = d.get("id")
        if not isinstance(did, str) or not _DISTRICT_ID.fullmatch(did):
            problems.append(f"district {i}: id {did!r} must be 1-64 letters, digits, _ or -")
        elif did in ids:
            problems.append(f"district {did!r} is listed twice")
        else:
            ids[did] = i
        for key in ("load", "free"):
            v = d.get(key)
            if v is not None and (isinstance(v, bool) or not isinstance(v, (int, float))
                                  or not 1 <= v <= DISTRICT_RADIUS_MAX):
                problems.append(f"district {did}: {key} must be a number from 1 to {DISTRICT_RADIUS_MAX:g}")
        if isinstance(d.get("load"), (int, float)) and isinstance(d.get("free"), (int, float)) \
                and d["free"] < d["load"]:
            problems.append(f"district {did}: free must be at least load")
        covers = d.get("covers", [])
        if not isinstance(covers, list) or not all(isinstance(c, str) for c in covers):
            problems.append(f"district {did}: covers must be a list of district ids")
        elif len(covers) > DISTRICT_COVERS_MAX:
            problems.append(f"district {did}: covers more than {DISTRICT_COVERS_MAX} districts")
        elif len(set(covers)) != len(covers):
            problems.append(f"district {did}: covers names a district twice")
        elif did in covers:
            problems.append(f"district {did}: covers itself")
    if problems:
        return problems
    for d in districts:
        for c in d.get("covers", []):
            if c not in ids:
                problems.append(f"district {d['id']}: covers unknown district {c!r}")
    if problems:
        return problems
    state = {}  # id -> 1 on the path, 2 done

    def visit(did: str) -> str | None:
        state[did] = 1
        for c in districts[ids[did]].get("covers", []):
            if state.get(c) == 1:
                return c
            if c not in state and (loop := visit(c)):
                return loop
        state[did] = 2
        return None

    sys.setrecursionlimit(max(sys.getrecursionlimit(), DISTRICT_MAX + 100))
    for d in districts:
        if d["id"] not in state and (loop := visit(d["id"])):
            return [f"district covers loop back to {loop!r}"]
    return []


def _union(boxes) -> tuple[list[float], list[float]] | None:
    boxes = [b for b in boxes if b is not None]
    if not boxes:
        return None
    return ([min(b[0][k] for b in boxes) for k in range(3)], [max(b[1][k] for b in boxes) for k in range(3)])


def build_district(id: str, make, generator: str, chunk_tri_max: int = CHUNK_TRI_MAX,
                   tri_max: int = DISTRICT_TRI_MAX) -> dict:
    """Builds one district (in a worker process): its .glb bytes, box,
    collider box, colliders and hulls, report lines, and problems."""
    scene = make()
    scene.build()
    scene.name = id  # the file's scene is named after the district, however it was made
    scene.edges = "open"  # the base scene's edge walls go round every district
    out = {"glb": b"", "triangles": scene.triangles, "bounds": None, "collider_bounds": scene.collider_bounds(),
           "colliders": (scene.colliders, scene.hulls), "lines": [], "problems": []}
    held = [what for what, has in (("spawn points", scene.spawns), ("portals", scene.links),
                                   ("logic", scene.has_logic()), ("panes", scene.panes), ("seats", scene.seats),
                                   ("districts", scene.districts)) if has]
    if held:
        out["problems"].append(f"holds {', '.join(held)}: a district holds only world (cubes, meshes, props, "
                               f"lights, colliders); put the rest in the base scene")
    if not 1 <= scene.triangles <= tri_max:
        out["problems"].append(f"{scene.triangles} triangles, outside the 1-{tri_max} budget")
    for layer in [*scene.voxel_layers, *scene.props]:
        per_chunk = scene.chunk_triangles(layer)
        worst = max(per_chunk.items(), key=lambda kv: kv[1], default=((0, 0), 0))
        if worst[1] > chunk_tri_max:
            out["problems"].append(f"voxel layer {layer['name']} chunk {worst[0]} has {worst[1]} triangles, "
                                   f"more than {chunk_tri_max}")
    from lights import check_lights
    lights = scene.all_lights()
    boxes = scene.mesh_boxes()
    out["problems"] += check_lights(lights, boxes if lights else [])
    out["bounds"] = _union([(lo, hi) for _, lo, hi in boxes] + [out["collider_bounds"]])
    if out["bounds"] is None:
        out["problems"].append("is empty")
    if not out["problems"]:
        out["glb"] = scene.to_glb(generator)
        out["lines"].append(f"{scene.triangles} triangles, {len(scene.colliders)} colliders, {len(lights)} lights, "
                            f"{len(out['glb'])} bytes")
    return out


def _build_district_args(args: tuple) -> dict:
    return build_district(*args)


def build_districts(districts: list[dict], generator: str, chunk_tri_max: int = CHUNK_TRI_MAX,
                    jobs: int = 0) -> list[dict]:
    """build_district for each, `jobs` processes at a time (0: one per
    core, at most DISTRICT_JOBS_MAX), in order. Each build is deterministic,
    so the bytes are the same however many run at once; a `make` that does
    not pickle builds here, one at a time."""
    work = [(d["id"], d["make"], generator, chunk_tri_max, d["tri_max"]) for d in districts]
    jobs = jobs or min(len(work), DISTRICT_JOBS_MAX, os.cpu_count() or 1)
    if jobs > 1:
        from concurrent.futures import ProcessPoolExecutor
        from concurrent.futures.process import BrokenProcessPool
        try:
            pickle.dumps([w[1] for w in work])
            with ProcessPoolExecutor(max_workers=jobs) as pool:
                return list(pool.map(_build_district_args, work))
        except (pickle.PicklingError, AttributeError, TypeError, BrokenProcessPool, OSError) as e:
            print(f"  districts: building one at a time ({type(e).__name__}: {e})", flush=True)
    return [build_district(*w) for w in work]


def _write_districts(scene: SpaceScene, folder: Path, generator: str, chunk_tri_max: int) -> list[dict] | None:
    """Builds and writes districts/<id>.glb; their manifest chunk entries,
    or None (with the problems printed)."""
    problems = check_districts(scene.districts)
    for p in problems:
        print(f"{scene.name}: {p}", file=sys.stderr)
    if problems:
        return None
    results = build_districts(scene.districts, generator, chunk_tri_max)
    bad = False
    for d, res in zip(scene.districts, results):
        for p in res["problems"]:
            print(f"{scene.name}: district {d['id']}: {p}", file=sys.stderr)
            bad = True
    if bad:
        return None
    out = folder / DISTRICT_FOLDER
    out.mkdir(parents=True, exist_ok=True)
    keep = set()
    chunks = []
    for d, res in zip(scene.districts, results):
        name = f"{d['id']}.glb"
        keep.add(name)
        (out / name).write_bytes(res["glb"])
        lo, hi = res["bounds"]
        entry = {"id": d["id"], "url": f"{DISTRICT_FOLDER}/{name}", "sha256": hashlib.sha256(res["glb"]).hexdigest(),
                 "bytes": len(res["glb"]), "bounds": [[r(v) for v in lo], [r(v) for v in hi]]}
        for key in ("load", "free"):
            if d[key] is not None:
                entry[key] = r(float(d[key]))
        if d["covers"]:
            entry["covers"] = list(d["covers"])
        chunks.append(entry)
        print(f"  district {d['id']}: {res['lines'][0]}")
    for old in out.glob("*.glb"):  # districts renamed or removed since the last build
        if old.name not in keep:
            old.unlink()
    scene.edge_boxes = [res["collider_bounds"] for res in results if res["collider_bounds"] is not None]
    scene.nav_extra = [res["colliders"] for res in results]
    return chunks


def wsd_build() -> list[str]:
    """The command that builds voxel space sources: `wsd build`, from
    WSD_BIN when set, otherwise built here (needs Go)."""
    sys.path.insert(0, str(ROOT / "tools"))
    import build
    return [str(build.wsd_bin()), "build"]


def build_space(scene: SpaceScene, folder: Path, manifest: dict, tri_max: int, check: bool = False,
                export: Path | None = None) -> int:
    """Builds a built scene into the space folder `folder`: saves it as a
    voxel space source (voxspace.export_scene) and runs `wsd build` on that
    (docs/voxel-spaces.md). `manifest` is space.json's fields without format
    and scene, `tri_max` the base scene's triangle budget. With check it
    fails when the committed space.json or logic files are out of date.
    `export` keeps the source there too."""
    from voxspace import VoxSpaceError, export_scene
    folder = Path(folder).resolve()
    scratch = ROOT / "build" / "sources"
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=scratch, prefix=f"{folder.name}-") as tmp:
        source = Path(tmp) / folder.name  # wsd names the scene after its folder
        try:
            notes = export_scene(scene, manifest, source, tri_max=tri_max)
        except VoxSpaceError as e:
            print(f"{scene.name}: {e}", file=sys.stderr)
            return 1
        if notes:  # it would be missing from the space
            for note in notes:
                print(f"{scene.name}: {note}", file=sys.stderr)
            return 1
        if export:
            shutil.copytree(source, export, dirs_exist_ok=True)
        folder.mkdir(parents=True, exist_ok=True)
        code = subprocess.run([*wsd_build(), *(["--check"] if check else []), "--out", str(folder), str(source)],
                              check=False).returncode
    if code == 0 and export:
        print(f"{scene.name}: voxel space source in {export}")
    return code


def run(scene: SpaceScene, folder: Path, manifest: dict, tri_max: int, doc: str = "") -> int:
    """Command line for a generator: builds the scene and its space folder
    with build_space(). --check fails if the committed space.json is stale;
    --export-voxspace DIR also keeps the scene as an editable voxel space
    source (voxspace.json + .vox layers) that `build.py space` builds
    without the generator."""
    ap = argparse.ArgumentParser(description=(doc or "Generate a sample space").splitlines()[0])
    ap.add_argument("--check", action="store_true", help="fail if the committed space.json does not match")
    ap.add_argument("--export-voxspace", metavar="DIR", type=Path,
                    help="also save the scene as a voxel space source folder (voxspace.json + .vox layers)")
    args = ap.parse_args()
    scene.build()
    code = build_space(scene, folder, manifest, tri_max, check=args.check, export=args.export_voxspace)
    if code != 0 and args.check:
        print(f"run samples/{folder.name}/generate.py and commit it", file=sys.stderr)
    return code


def _check_node_names(nodes: list[dict]) -> None:
    """A node with an extension (spawn, link, collider, pane...) is found by
    its name, and tools/pack keeps its extensions by name across gltfpack:
    no other node may share it (a mesh called like a spawn included)."""
    names: dict[str, int] = {}
    for n in nodes:
        if "name" in n:
            names[n["name"]] = names.get(n["name"], 0) + 1
    for n in nodes:
        if n.get("extensions") and names.get(n.get("name"), 0) > 1:
            raise ValueError(f"node name {n['name']!r} is used {names[n['name']]} times; a spawn, link, collider "
                             "or pane needs a name no other node has")


def write_space(scene: SpaceScene, folder: Path, manifest: dict, tri_range: tuple[int, int], check: bool = False,
                generator: str = "webspace", chunk_tri_max: int = CHUNK_TRI_MAX, fix_hint: str = "") -> int:
    """Checks the triangle budget of a built scene (the whole file, and each
    voxel chunk), writes scene.glb and space.json into `folder` (or, with
    check, fails if the committed space.json is stale). `manifest` is
    everything but "scene"; the views for `build.py shots` go to views.json
    (not committed). A thumbnail.png in `folder` (build.py shots
    --thumbnails) is listed as the space's thumbnail. A scene with logic
    also gets logic.json (listed as the manifest's "logic") and its
    logic_files (rules, sounds); with check, a logic file already there
    must match too (a space may commit them). Every blueprints/*.vox gets
    an isometric picture, blueprints/thumbs/<name>.png (voxiso.py)."""
    tris = scene.triangles
    if not tri_range[0] <= tris <= tri_range[1]:
        print(f"{scene.name}: {tris} triangles, outside the {tri_range[0]}-{tri_range[1]} budget", file=sys.stderr)
        return 1
    for layer in [*scene.voxel_layers, *scene.props]:
        per_chunk = scene.chunk_triangles(layer)
        worst = max(per_chunk.items(), key=lambda kv: kv[1], default=((0, 0), 0))
        if worst[1] > chunk_tri_max:
            print(f"{scene.name}: voxel layer {layer['name']} chunk {worst[0]} has {worst[1]} triangles, "
                  f"more than {chunk_tri_max}", file=sys.stderr)
            return 1
        print(f"  {layer['name']}: {sum(per_chunk.values())} triangles in {len(per_chunk)} chunks "
              f"(largest {worst[1]}), {layer['grid'].voxel} m cubes")
    for m in scene.traffic_models():
        model_tris = sum(scene.chunk_triangles(m).values())
        if not 1 <= model_tris <= TRAFFIC_MODEL_TRI_MAX:
            print(f"{scene.name}: traffic model {m['name']}: {model_tris} triangles, outside 1-{TRAFFIC_MODEL_TRI_MAX} "
                  f"(it is drawn once for every car)", file=sys.stderr)
            return 1
    from lights import check_lights
    lights = scene.all_lights()
    problems = check_lights(lights, scene.mesh_boxes() if lights else [])
    if problems:
        for p in problems:
            print(f"{scene.name}: {p}", file=sys.stderr)
        return 1
    if lights:
        print(f"  lights: {len(lights)} ({sum(lt['name'].count('_glow_') > 0 for lt in lights)} from glow cubes)")
    chunks = []
    if scene.districts:
        if "chunks" in manifest:
            print(f"{scene.name}: a space lists its chunks or has districts, not both", file=sys.stderr)
            return 1
        chunks = _write_districts(scene, folder, generator, chunk_tri_max)
        if chunks is None:
            return 1
    glb = scene.to_glb(generator)
    m = {"format": "webspace/1"}
    m.update({k: v for k, v in manifest.items() if k in ("title", "description")})
    m["scene"] = {"url": "scene.glb", "sha256": hashlib.sha256(glb).hexdigest(), "bytes": len(glb)}
    if chunks:
        m["chunks"] = chunks
    if (folder / "thumbnail.png").exists() and "thumbnail" not in manifest:
        m["thumbnail"] = "thumbnail.png"  # build.py shots --thumbnails
    logic_text = ""
    if scene.has_logic():
        logic_text = json.dumps(scene.logic_document(), indent=2) + "\n"
        m.setdefault("logic", manifest.get("logic", "logic.json"))
    m.update({k: v for k, v in manifest.items() if k not in m})
    text = json.dumps(m, indent=2) + "\n"

    try:
        set_models = scene.set_model_glbs(generator)
    except ValueError as e:
        print(f"{scene.name}: {e}", file=sys.stderr)
        return 1
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "scene.glb").write_bytes(glb)
    files = dict(scene.logic_files)
    files.update(set_models)
    if scene.nav is not None:
        files[NAV_FILE] = scene.nav_text().encode()
    if logic_text:
        files[m["logic"]] = logic_text.encode()
    stale = []
    for rel, data in sorted(files.items()):
        path = folder / rel
        if check and path.exists() and path.read_bytes() != data:
            stale.append(rel)  # committed logic files must match the generator
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    if not check:
        from voxiso import thumbnails
        made = thumbnails(folder)  # blueprints/thumbs/*.png for panes and the admin page
        if made:
            print(f"  blueprint pictures: {', '.join(made)}")
    if scene.views:
        (folder / "views.json").write_text(json.dumps({"space": folder.name, "views": scene.views}, indent=2) + "\n",
                                           encoding="utf-8", newline="\n")
    target = folder / "space.json"
    if check:
        if not target.exists() or target.read_text(encoding="utf-8") != text:
            stale.insert(0, "space.json")
        if stale:
            print(f"{scene.name}: stale {', '.join(stale)}; {fix_hint or 'build it again'}", file=sys.stderr)
            return 1
    else:
        target.write_text(text, encoding="utf-8", newline="\n")
    print(f"{scene.name}: {tris} triangles, {len(scene.colliders)} colliders, {len(scene.links)} portals, "
          f"{len(glb)} bytes, sha256 {hashlib.sha256(glb).hexdigest()[:12]}")
    if logic_text:
        print(f"  logic: {len(scene.props)} props, {len(scene.zones)} zones, {len(scene.interactables)} interactables, "
              f"{len(scene.npcs)} npcs, {len(scene.sets)} sets ({len(set_models)} models), "
              f"{len(scene.logic_files)} files")
    if scene.nav is not None:
        graph = json.loads(files[NAV_FILE])
        print(f"  nav: {len(graph['points'])} points, {len(graph['links'])} links ({NAV_FILE})")
    return 0
