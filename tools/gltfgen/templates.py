#!/usr/bin/env python3
"""The in-app editor's start templates (docs/creating.md).

New space in the app starts from one of twelve sources, made here with the
voxel kit and bundled with the app (client/creator/templates/<name>/,
voxspace.json + voxels/*.vox; exports include the folder). Eight are finished
spaces to change, each drawn by its module in starters/:

    arena, coins, obstacle, quiz      games to play
    cafe, gallery, neon, trail        places to be

and four are blank ground:

    lawn     Empty lawn: grass inside a low hedge, room to build
    garden   Garden: the first starter (voxspace.starter_scene)
    island   Island: a sandy island with palms in a shallow sea
    room     Indoor room: a plank floor, walls with windows and a door, lamps

templates.json beside them says what New space shows for each: its title, a
line, who it is for and the "Make it yours" list. New layers follow the
editor's defaults: ground (0.25 m cubes, collide), details (0.125 m, collide)
and foliage (walk-through). The app sets the title when it copies a template.
The files are committed; tools/gltfgen/tests/test_templates.py fails when they
are out of date. Regenerate with:

    python3 tools/gltfgen/templates.py

The finished ones' pictures are drawn by the app itself:

    python3 tools/build.py template-pictures
"""

from __future__ import annotations

import argparse
import importlib
import json
import shutil
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from spacegen import SpaceScene, wsd  # noqa: E402
from voxel import Palette, VoxelGrid, noise, planks, slabs, stripes  # noqa: E402
from voxspace import export_scene, starter_scene  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "client" / "creator" / "templates"
# Pictures for the New space sheet, beside the templates (not copied into
# a project): the first layer, at most 48 blocks across.
THUMBS = ROOT / "client" / "creator" / "thumbs"
THUMB = ("--size", "192", "--cubes", "48")
# Finished spaces, one module each in starters/, and blank ground, in the
# order New space shows them.
STARTERS = ("arena", "coins", "obstacle", "quiz", "cafe", "gallery", "neon", "trail")
BLANK = {
    "lawn": ("Empty lawn", "32 m of grass"),
    "garden": ("Garden", "A pond, a stage and a tree"),
    "island": ("Island", "Sand, sea, a jetty"),
    "room": ("Indoor room", "Walls, floor, a door"),
}
NAMES = STARTERS + tuple(BLANK)
INDEX = "templates.json"
COLLIDE = {"ground": "auto", "details": "auto"}
TITLE = "My space"  # the app writes the creator's own

SKY = {"top": "#7fb2e8", "horizon": "#dcecf7", "ground": "#8a9a7a"}


def _manifest(description: str, **environment) -> dict:
    env = {
        "gravity": -9.81,
        "sky_colors": dict(SKY),
        "sun": {"yaw": 35, "elevation": 55, "color": "#fff4e0", "energy": 1.2},
        "ambient": {"color": "#e8f0ff", "energy": 0.6},
        "edges": "crisp",
        "skybox": {"preset": "pastel", "horizon": "hills"},
    }
    env.update(environment)
    return {"title": TITLE, "description": description, "spawn": "start", "environment": env}


def lawn() -> tuple[SpaceScene, dict, dict]:
    pal = Palette()
    grass = [pal.add(f"grass{i}", c) for i, c in enumerate(("#7fb069", "#76a862", "#88b872"))]
    hedge = [pal.add(f"hedge{i}", c) for i, c in enumerate(("#4f8c46", "#5a9a4f"))]
    path = [pal.add(f"path{i}", c) for i, c in enumerate(("#d9cdb8", "#cfc2ab"))]
    g = VoxelGrid((-17.0, -0.25, -17.0), (17.0, 1.0, 17.0), 0.25, pal)
    g.box((-17.0, -0.25, -17.0), (17.0, 0.0, 17.0), noise(grass, seed=11, cell=2))
    for x0, z0, x1, z1 in ((-17.0, -17.0, 17.0, -16.5), (-17.0, 16.5, -1.0, 17.0), (1.0, 16.5, 17.0, 17.0),
                           (-17.0, -16.5, -16.5, 16.5), (16.5, -16.5, 17.0, 16.5)):
        g.box((x0, 0.0, z0), (x1, 0.75, z1), noise(hedge, seed=12))
    g.box((-1.0, -0.25, 12.0), (1.0, 0.0, 17.0), slabs(path, size=4))

    dpal = Palette()
    petals = [dpal.add(f"petal{i}", c) for i, c in enumerate(("#f2c84b", "#f3f0e8", "#d97aa8"))]
    stem = dpal.add("stem", "#4f8c46")
    d = VoxelGrid((-16.0, 0.0, -16.0), (16.0, 0.5, 16.0), 0.125, dpal)
    for i, (x, z) in enumerate(((-12.0, -10.0), (-9.5, 6.0), (7.0, -12.5), (11.0, 9.0), (-3.0, -14.0))):
        for k in range(5):
            fx, fz = x + 0.5 * (k % 3), z + 0.375 * (k // 3) + 0.125 * (k % 2)
            d.box((fx, 0.0, fz), (fx + 0.125, 0.25, fz + 0.125), stem)
            d.box((fx - 0.125, 0.25, fz - 0.125), (fx + 0.25, 0.375, fz + 0.25), petals[(i + k) % 3])

    scene = SpaceScene("lawn")
    scene.add_voxels("ground", g)
    scene.add_voxels("details", d)
    scene.spawn("start", "Start", (0.0, 0.0, 14.0))
    scene.view("start", (0.0, 1.7, 14.0), (0.0, 1.2, 0.0))
    scene.view("overview", (15.0, 13.0, 15.0), (0.0, 0.0, 0.0), fov=55)
    return scene, _manifest("A lawn to build on"), {"ground": "auto", "details": "auto"}


def garden() -> tuple[SpaceScene, dict, dict]:
    scene, manifest = starter_scene(TITLE)
    manifest["description"] = "A garden with a pond, a stage and a tree"
    return scene, manifest, {"world": "auto"}


def island() -> tuple[SpaceScene, dict, dict]:
    pal = Palette()
    sand = [pal.add(f"sand{i}", c) for i, c in enumerate(("#e8d7a8", "#dfcc98", "#f0e2b8"))]
    grass = [pal.add(f"grass{i}", c) for i, c in enumerate(("#7fb069", "#88b872"))]
    rock = [pal.add(f"rock{i}", c) for i, c in enumerate(("#8d8a84", "#7a7772"))]
    bed = pal.add("sea_bed", "#c9b98d")
    water = pal.add("sea", "#4fa8d8", "water", flow=(0.05, 0.02))
    bark = pal.add("bark", "#8a6a48")
    g = VoxelGrid((-16.0, -1.0, -16.0), (16.0, 4.0, 16.0), 0.25, pal)
    g.box((-16.0, -1.0, -16.0), (16.0, -0.75, 16.0), bed)
    g.box((-16.0, -0.75, -16.0), (16.0, -0.5, 16.0), water)
    g.cylinder((0.0, -0.75, 0.0), 10.0, 0.75, noise(sand, seed=21))
    g.cylinder((0.0, -0.5, 0.0), 8.5, 0.5, noise(sand, seed=22))
    g.cylinder((-1.0, -0.25, -1.0), 6.5, 0.25, noise(grass, seed=23, cell=2))
    for x, z, rr in ((7.0, -4.0, 1.0), (-6.5, 5.5, 0.75), (4.5, 7.0, 0.5)):
        g.ellipsoid((x, -0.25, z), (rr, rr * 0.8, rr), noise(rock, seed=24))
    for x, z in ((-4.0, -5.0), (5.0, 2.5)):
        for k in range(12):
            y = -0.25 + 0.25 * k
            g.box((x + 0.0625 * (k // 4), y, z), (x + 0.0625 * (k // 4) + 0.25, y + 0.25, z + 0.25), bark)

    lpal = Palette()
    leaf = [lpal.add(f"frond{i}", c) for i, c in enumerate(("#4f9a48", "#5fae52"))]
    lv = VoxelGrid((-8.0, 1.5, -9.0), (9.0, 4.5, 6.0), 0.5, lpal)
    for x, z in ((-3.875, -4.875), (5.25, 2.75)):
        lv.ellipsoid((x, 3.0, z), (2.0, 0.75, 2.0), noise(leaf, seed=25), holes=0.25, seed=25)

    scene = SpaceScene("island")
    scene.add_voxels("ground", g)
    scene.add_voxels("foliage", lv)
    scene.spawn("start", "Start", (0.0, 0.0, 6.0))
    scene.view("start", (0.0, 1.7, 9.0), (0.0, 0.5, 0.0))
    scene.view("overview", (15.0, 12.0, 15.0), (0.0, 0.0, 0.0), fov=55)
    sky = {"top": "#6fb0f0", "horizon": "#d8f0fa", "ground": "#9ab8c8"}
    return scene, _manifest("An island in a shallow sea", sky_colors=sky), {"ground": "auto"}


def room() -> tuple[SpaceScene, dict, dict]:
    pal = Palette()
    wood = [pal.add(f"plank{i}", c) for i, c in enumerate(("#a0714a", "#8f6340", "#b07e54"))]
    wall = [pal.add(f"wall{i}", c) for i, c in enumerate(("#efe6d6", "#e6dccb"))]
    trim = pal.add("trim", "#6e4c35")
    rug = [pal.add(f"rug{i}", c) for i, c in enumerate(("#a8443e", "#c4483e"))]
    glass = pal.add("window", "#bfe3f2", "glow")
    g = VoxelGrid((-9.0, -0.25, -7.0), (9.0, 3.5, 7.0), 0.25, pal)
    g.box((-9.0, -0.25, -7.0), (9.0, 0.0, 7.0), planks(wood, width=2, length=12, axis="x", seed=31))
    # walls with a door gap to the south and two windows on each long side
    for x0, z0, x1, z1 in ((-9.0, -7.0, 9.0, -6.75), (-9.0, 6.75, -1.0, 7.0), (1.0, 6.75, 9.0, 7.0),
                           (-9.0, -6.75, -8.75, 6.75), (8.75, -6.75, 9.0, 6.75)):
        g.box((x0, 0.0, z0), (x1, 3.0, z1), stripes(wall, width=4, axis="y"))
        g.box((x0, 0.0, z0), (x1, 0.25, z1), trim)
        g.box((x0, 3.0, z0), (x1, 3.25, z1), trim)
    g.box((-1.0, 2.25, 6.75), (1.0, 3.0, 7.0), stripes(wall, width=4, axis="y"))
    for z in (-3.5, 2.0):
        g.box((-9.0, 1.0, z), (-8.75, 2.25, z + 1.5), glass)
        g.box((8.75, 1.0, z), (9.0, 2.25, z + 1.5), glass)
    g.box((-3.0, 0.0, -2.0), (3.0, 0.25, 2.0), stripes(rug, width=2, axis="x"), mode="empty")

    dpal = Palette()
    brass = dpal.add("brass", "#c9a24a")
    lamp = dpal.add("lamp", "#fff0c8", "glow", light={"energy": 1.5, "range": 7.0})
    d = VoxelGrid((-8.0, 0.0, -6.0), (8.0, 3.0, 6.0), 0.125, dpal)
    for x, z in ((-6.0, -4.5), (6.0, -4.5), (-6.0, 4.5), (6.0, 4.5)):
        d.box((x, 0.0, z), (x + 0.125, 1.5, z + 0.125), brass)
        d.box((x - 0.125, 1.5, z - 0.125), (x + 0.25, 1.75, z + 0.25), lamp)

    scene = SpaceScene("room")
    scene.add_voxels("ground", g)
    scene.add_voxels("details", d)
    scene.spawn("start", "Start", (0.0, 0.0, 4.5))
    scene.view("start", (0.0, 1.7, 5.5), (0.0, 1.2, 0.0))
    scene.view("overview", (0.0, 14.0, 12.0), (0.0, 0.0, 0.0), fov=55)
    warm = {"color": "#ffe8cc", "energy": 0.8}
    return scene, _manifest("A room with windows, a door and lamps", ambient=warm), {"ground": "auto",
                                                                                     "details": "auto"}


def build() -> dict[str, bytes]:
    """Every template's files, by path under OUT."""
    out: dict[str, bytes] = {}
    entries = []
    with tempfile.TemporaryDirectory() as tmp:
        for name in NAMES:
            folder = Path(tmp) / name
            if name in BLANK:
                scene, manifest, collide = globals()[name]()
                export_scene(scene, manifest, folder, tri_max=60_000, collide=collide)
                title, line = BLANK[name]
                entries.append({"name": name, "kind": "blank", "title": title, "line": line})
            else:
                about = importlib.import_module(f"starters.{name}").ABOUT
                scene, manifest = importlib.import_module(f"starters.{name}").make()
                export_scene(scene, {**manifest, "title": TITLE}, folder, collide=COLLIDE)
                entries.append(_entry(name, about, scene))
            for path in sorted(folder.rglob("*")):
                if path.is_file():
                    out[f"{name}/{path.relative_to(folder).as_posix()}"] = path.read_bytes()
    index = {"format": "webspace-templates/1", "templates": entries}
    out[INDEX] = (json.dumps(index, indent=2, ensure_ascii=False) + "\n").encode()
    return out


def _entry(name: str, about: dict, scene: SpaceScene) -> dict:
    """What New space shows for a finished template, and its "Make it yours"
    list: each line names the piece, tool or setting of the game it is about
    ("round.seconds"), which must exist."""
    kinds = {p["name"]: p["kind"] for p in scene.pieces}
    game = scene.game or {}
    for line in about["yours"]:
        where = [k for k in ("piece", "tool", "game") if k in line]
        found = len(where) == 1 and ("piece" not in line or line["piece"] in kinds)
        setting = game
        for key in line["game"].split(".") if "game" in line else []:
            setting = setting.get(key, {})
        if not found or ("game" in line and not setting):
            raise ValueError(f"{name}: {line['text']!r} has nothing to show")
    entry = {"name": name, "kind": about["kind"], "title": about["title"], "line": about["line"], "about": about["about"],
             "players": about["players"], "pieces": len(scene.pieces),
             "yours": [{**line, "kind": kinds[line["piece"]]} if "piece" in line else line for line in about["yours"]]}
    if game and about["kind"] == "game":
        entry["seconds"] = game["round"]["seconds"]
    return entry


def pictures(out: Path = OUT, thumbs: Path = THUMBS, check: bool = False) -> int:
    """Draws each blank template's picture from its files in `out` (`wsd
    picture`); check only says which are out of date. Returns wsd's exit code."""
    pairs: list[Path] = []
    for name in BLANK:
        doc = json.loads((out / name / "voxspace.json").read_text(encoding="utf-8"))
        pairs += [out / name / doc["layers"][0]["file"], thumbs / f"{name}.png"]
    return wsd("picture", *(["--check"] if check else []), *THUMB, *pairs)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", type=Path, default=OUT)
    ap.add_argument("--thumbs", type=Path, default=THUMBS)
    args = ap.parse_args()
    files = build()
    for name in NAMES:
        if (args.out / name).exists():
            shutil.rmtree(args.out / name)
    for rel, data in files.items():
        path = args.out / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    total = sum(len(d) for d in files.values())
    print(f"wrote {len(files)} files ({total // 1024} KB) under {args.out}")
    return pictures(args.out, args.thumbs)


if __name__ == "__main__":
    sys.exit(main())
