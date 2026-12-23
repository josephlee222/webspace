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
import functools
import importlib.util
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import contract
from gltfgen import r

ROOT = Path(__file__).resolve().parents[2]

# How far a pane stands in front of the surface it hangs on: enough that the
# two never fight for the same depth, too little to see as a gap.
PANE_LIFT = 0.02


class SpaceScene:
    """Everything a sample space is made of: build() fills it, and
    voxspace.export_scene() saves it as the source `wsd build` reads. It only
    records; wsd checks the values and names what is wrong."""

    def __init__(self, name: str) -> None:
        self.name = name
        self.colliders: list[dict] = []  # {"name", "shape", "t", "yaw"}
        self.hulls: list[tuple[str, list]] = []  # convex collider point sets
        # "wall": invisible walls round the colliders keep avatars on the
        # world; "open" leaves the edges open.
        self.edges = "wall"
        self.spawns: list[dict] = []  # {"name", "title", "t", "yaw"}
        self.credits: list[dict] = []  # the spaces this one was remixed from: {"title", "by", "address"}, newest first
        self.pictures: list[dict] = []  # picture(): {"name", "file", "t", "yaw", "size", "frame", "lit"}
        self.pieces: list[dict] = []  # piece(): {"kind", "name", "position", "yaw"?, "settings"?}
        self.game: dict | None = None  # the space's game (docs/game-rules.md), written as it is
        self.editor: dict | None = None  # where the app's editor starts: {"camera", "grid", "layer"}
        self.seats: list[dict] = []  # seat(): {"name", "t", "yaw", "height"}
        self.links: list[dict] = []  # {"name", "uri", "t", "yaw", "title"?, "size"?, "style"?}
        self.voxel_layers: list[dict] = []  # add_voxels()
        self.voxel_materials: dict[str, dict] | None = None  # the looks of "voxel", "glow" and "water" (None: wsd's)
        self.views: list[dict] = []  # {"name", "eye", "target", "fov"} for build.py shots
        self.lights: list[dict] = []  # light(); wsd adds the glow cubes' own
        # Space logic (docs/logic.md): props are voxel models with their own
        # node (logic shows, hides and moves them), zones and interactables are
        # placed in metres, `logic` holds the other public sections of
        # logic.json (things, lights, panes, sounds), and `logic_files` the
        # files the logic needs, by their path in the space folder
        # ("logic/rules.json", "sounds/click.wav").
        self.props: list[dict] = []  # add_prop()
        self.logic: dict = {}
        self.zones: list[dict] = []  # zone(): {"name", "lo", "hi"}
        self.interactables: list[dict] = []  # interactable(): {"name", "at", "range", "prompt", "nodes"}
        self.logic_files: dict[str, bytes] = {}
        self.panes: list[dict] = []  # pane(): {"name", "t", "yaw", "pitch", "size"}
        # NPCs: npc() places them; `nav` is None, "auto" (made from the
        # colliders by wsd) or a graph {"points", "links"}; either way it goes
        # to logic/nav.json, which the server keeps.
        self.npcs: list[dict] = []
        self.nav: str | dict | None = None
        # Prop sets: prop_set() places many copies of a few small voxel models;
        # the build makes a small .glb of each. logic["hud"] and
        # logic["min_app"] go to logic.json as they are.
        self.sets: list[dict] = []
        # Build canvases (0.4.0, docs/logic.md#canvases): canvas() places
        # them; logic["palettes"] holds the named colour lists they use.
        self.canvases: list[dict] = []
        self.districts: list[dict] = []  # district()
        self.lanes: list[dict] = []  # traffic()

    def build(self) -> None:
        raise NotImplementedError

    # voxels -----------------------------------------------------------------
    def add_voxels(self, name: str, grid, visible_from: float | None = None, visible_until: float | None = None,
                   chunk: float = 16.0) -> None:
        """A layer of the world: a VoxelGrid that becomes node `name`, with
        one mesh per `chunk` metres. visible_from / visible_until (metres) become the
        ws:visible_* extras: pair a grid with its downsampled() copy for a
        far-away level of detail."""
        self.voxel_layers.append({"name": name, "grid": grid, "from": visible_from, "until": visible_until,
                                  "chunk": chunk})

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
                           "collide": collide})

    def zone(self, name: str, lo, hi, drum: bool = False) -> None:
        """A box (metres) the room watches avatars enter and leave; `drum`: only
        the upright cylinder that fills it, so a ring on the floor has no corners."""
        self.zones.append({"name": name, "lo": [r(float(v)) for v in lo], "hi": [r(float(v)) for v in hi],
                           "round": drum})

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
        """Where logic pane `name` is drawn: a WS_pane node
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
        unknown = set(settings) - set(contract.SOURCE_NPC_FIELDS)
        if unknown:
            raise ValueError(f"npc {name}: unknown setting {sorted(unknown)[0]!r}")
        self.npcs.append({"name": name, "t": [r(float(v)) for v in position], "yaw": float(yaw), **settings})

    def prop_set(self, name: str, models: dict, positions=None, grid: dict | None = None, **settings) -> None:
        """Many copies of a few small voxel models (docs/games.md): `models`
        maps a model name to its VoxelGrid (the grid's origin is the item's
        point), `positions` lists every item's point or `grid` lays them out
        ({"at", "columns", "rows", "step": [x, z]}); settings are the rest of
        logic.json's set fields (yaw, initial, labels, prompts, range,
        touch, spin)."""
        unknown = set(settings) - set(contract.SOURCE_SET_FIELDS)
        if unknown:
            raise ValueError(f"set {name}: unknown setting {sorted(unknown)[0]!r}")
        if (positions is None) == (grid is None):
            raise ValueError(f"set {name}: give positions or grid")
        if any(x["name"] == name for x in self.sets):
            raise ValueError(f"set {name} is added twice")
        entry = {"name": name, "models": dict(models), **settings}
        if positions is not None:
            entry["positions"] = [[r(float(v)) for v in p] for p in positions]
        else:
            entry["grid"] = {"at": [r(float(v)) for v in grid["at"]], "columns": int(grid["columns"]),
                             "rows": int(grid["rows"]), "step": [r(float(v)) for v in grid["step"]]}
        self.sets.append(entry)

    def has_logic(self) -> bool:
        return bool(self.logic or self.zones or self.interactables or self.npcs or self.sets or self.canvases
                    or self.nav is not None)

    # lights -----------------------------------------------------------------
    def light(self, name: str, position, **settings) -> None:
        """A light: `type` "point" (the default) or "spot", and the settings
        of docs/voxel-spaces.md's `lights[]` (color, energy, range...)."""
        self.lights.append({"name": name, "type": "point", "position": [r(float(v)) for v in position], **settings})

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
        self.lanes.append({"name": name, "path": [[r(float(v)) for v in p] for p in path], "loop": bool(loop),
                           "speed": float(speed), "count": count, "models": dict(models)})

    # districts ----------------------------------------------------------------
    def district(self, id: str, make, load: float | None = None, free: float | None = None, covers=(),
                 tri_max: int = contract.MAX_DISTRICT_TRIANGLES) -> None:
        """A part of a big space streamed on its own: districts/<id>.glb,
        listed as a manifest chunk (docs/voxel-spaces.md#districts).
        `make()` returns an unbuilt SpaceScene holding only world (cubes,
        props, lights, colliders, traffic); it must pickle (a class or a
        functools.partial of module-level things), because districts are
        laid out in parallel processes. `load` and `free` are its
        streaming radii in metres from its box (the app's defaults: 60, and
        1.5 x load); `covers` names coarser districts it stands in for,
        which the app hides while every district covering them is shown."""
        self.districts.append({"id": id, "make": make, "load": load, "free": free, "covers": list(covers),
                               "tri_max": int(tri_max)})

    # people and links -------------------------------------------------------
    def spawn(self, name: str, title: str, t, yaw: float = 0.0) -> None:
        """A spawn point; yaw 0 looks towards -Z."""
        self.spawns.append({"name": name, "title": title, "t": t, "yaw": yaw})

    def seat(self, name: str, t, yaw: float = 0.0, height: float = contract.DEFAULT_SEAT_HEIGHT) -> None:
        """A seat people can sit on (0.4.0, OMI_seat): `t` is the middle of
        its top, the sitter faces `yaw` (0 looks towards -Z, like a spawn)
        and the floor is `height` metres under `t`. A bench is a row of
        seats about 0.6 m apart."""
        self.seats.append({"name": name, "t": t, "yaw": yaw, "height": height})

    def picture(self, name: str, file: str | Path, t, size: float, yaw: float = 0.0, frame: str = "",
                lit: bool = False) -> None:
        """A picture on a wall (0.5.0): `file` is a PNG or JPEG, or one of the
        built-in ones ("builtin:hills"); `t` is the middle of its bottom edge
        at the wall, `size` its longer side in metres. It faces +Z and turns
        by `yaw`. `frame` is a colour, "" for none; `lit` lets it glow a
        little."""
        self.pictures.append({"name": name, "file": file, "t": t, "yaw": yaw, "size": size, "frame": frame, "lit": lit})

    def piece(self, kind: str, name: str, t, yaw: float = 0.0, **settings) -> None:
        """A piece of the library (docs/pieces.md) at `t`; `settings` that
        are its defaults may be left out."""
        self.pieces.append({"kind": kind, "name": name, "position": [r(float(v)) for v in t],
                            **({"yaw": r(float(yaw))} if yaw else {}), **({"settings": settings} if settings else {})})

    def link(self, name: str, uri: str, t, yaw: float = 0.0, title: str = "", size=None, style=None) -> None:
        """An OMI_link portal standing on t. Its front (+Z after yaw) is where
        people come back out, so face it towards the room. `style` is a
        portal style (frame, surface, particles, label...;
        docs/portals.md#styles)."""
        self.links.append({"name": name, "uri": uri, "t": t, "yaw": yaw, "title": title, "size": size,
                           "style": dict(style) if style else None})


@functools.cache
def _wsd_bin() -> str:
    # Found by its path: with tools/ on sys.path, a worker process would
    # look for the kit's modules there first.
    folder = ROOT / "tools" / "buildkit"
    spec = importlib.util.spec_from_file_location("buildkit", folder / "__init__.py",
                                                  submodule_search_locations=[str(folder)])
    sys.modules["buildkit"] = importlib.util.module_from_spec(spec)
    return str(importlib.import_module("buildkit.server").wsd_bin())


def wsd(*args: str | Path) -> int:
    """Runs wsd (WSD_BIN when set, otherwise built here, which needs Go)
    and returns its exit code. It builds voxel space sources (`wsd build`)
    and draws .vox pictures (`wsd picture`)."""
    return subprocess.run([_wsd_bin(), *map(str, args)], check=False).returncode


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
            export_scene(scene, manifest, source, tri_max=tri_max)
        except VoxSpaceError as e:
            print(f"{scene.name}: {e}", file=sys.stderr)
            return 1
        if export:
            shutil.copytree(source, export, dirs_exist_ok=True)
        folder.mkdir(parents=True, exist_ok=True)
        code = wsd("build", *(["--check"] if check else []), "--out", folder, source)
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

