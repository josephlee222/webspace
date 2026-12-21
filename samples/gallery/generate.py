#!/usr/bin/env python3
"""Generate the "gallery" sample space (voxel style, voxel plan VX-4).

Writes samples/gallery/scene.glb and samples/gallery/space.json. Built with
the voxel kit in tools/gltfgen like the plaza, and byte-identical on every
OS, so space.json can carry the scene's sha256.

    python3 samples/gallery/generate.py           # write scene.glb + space.json
    python3 samples/gallery/generate.py --check   # fail if space.json is stale

The second sample space (build plan M3.7): a walled hall used by Gate M3 with
a portal back to the plaza, whose north gate leads here.

Layout (metres, glTF +Y up; the hall runs along Z, entrance at +Z):

    south (z = +9): portal to ../plaza#gallery_door under a PLAZA sign;
    west (z = 2.5): a doorway under a QUIZ sign to the quiz (v0.2 M11.9);
            spawn "entrance" in front; a reception desk to the east
    middle: six exhibits behind rope barriers (bust, bronze ring, twisted
            tower, marble spheres, vase, block sculpture), each with a
            label on a stand by the aisle; two benches (a seat facing each wall); nine paintings on
            the long walls, each with a label under it
    north:  a 2.5 m mezzanine with stairs on the east side and two more
            paintings (labels to their right), and a floor pad linking "#mezzanine" (a same-space
            portal: teleports without leaving the space)
    above:  a coffered ceiling with skylights; space.json sets warm light

Contracts other code relies on: spawns "entrance" (0,0,4), "mezzanine"
(0,2.5,-17.5) and "quiz_door" (-4,0,2.5) looking +X; portal "plaza_gate" to
../plaza#gallery_door at (0,0,9) facing into the hall; portal "quiz_gate" to
../quiz#entrance in a doorway on the west wall at z 2.5 (v0.2 M11.9); pad
"mezzanine_pad" to #mezzanine at (-3,0,-13). Stair steps
are 0.25 m (the avatar climbs 0.35 m).

Labels: every artwork has a title and a description (ARTWORKS), shown on
a small pane "label_<name>" next to it (logic.json panes, visible from the
start; no rules). Tapping a label opens it in the app's sheet to read.

Cubes are 0.125 m (seen up close indoors). Colliders are authored per
feature, never per cube.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from spacegen import SpaceScene, run  # noqa: E402
from voxel import AIR, Palette, VoxelGrid, hash3, noise, planks  # noqa: E402
from voxfont import text_rows, text_width  # noqa: E402

HERE = Path(__file__).resolve().parent

# Triangle budget (voxel plan: at most 60k).
TRI_MIN, TRI_MAX = 20_000, 60_000

HALF_X = 8.0  # hall is 16 m wide
Z_SOUTH, Z_NORTH = 10.0, -20.0  # and 30 m long
WALL_H = 5.0
DECK_H, DECK_D = 2.5, 5.0  # mezzanine top and depth
V = 0.125  # cube size
SPOT_OUT = 1.6  # painting spotlights hang this far out from the wall
QUIZ_DOOR_Z = 2.5  # the door to the quiz, in place of a west-wall painting

COLOURS = {
    "plank": ("#b98552", "#a8763f", "#c49160", "#9c6c3c"),
    "plaster": ("#f1ebdf", "#ece4d5"), "wainscot": ("#6b4a36", "#5c3f2e"), "rail": "#7e5a42",
    "marble": ("#f4f1ea", "#e4dfd5", "#d3cdc1"), "dark": "#3b3b44", "beam": "#5a3f2d", "coffer": "#e9dfcc",
    "bronze": ("#a8743a", "#8c5e2d"), "gold": "#d9ad48", "rope": "#b02a3a", "cream": "#f6efdc",
    "leaf": ("#5f9e52", "#4f8c46", "#72b162"), "pot": "#c2693f", "soil": "#6e4c35",
    "glaze": ("#4f7fb8", "#f2ead8", "#2f5c94"), "book": "#a8323e", "desk": ("#8a5a3a", "#7a4e32"),
    "seat": ("#6a4330", "#5e3b2a"),  # walnut, so benches stand out from the floor
}

# Picture palettes, 6 colours each (sRGB), indexed by the painting makers.
ART = {
    "sunset": ("#2b1d4f", "#7d2a68", "#e0604a", "#f6b24c", "#fde68a", "#1f4e79"),
    "hills": ("#9fd3f2", "#ffffff", "#7cc06a", "#4f9a4c", "#2f6b3a", "#d9c48a"),
    "mondrian": ("#f5f1e6", "#1c1c1c", "#d93a2b", "#2a5ab8", "#f2c230", "#f5f1e6"),
    "night": ("#0f1838", "#1f2d5c", "#fff3b0", "#f8f8ff", "#141a24", "#33456e"),
    "portrait": ("#6d7a4a", "#f1c9a5", "#5b3a26", "#2a2a2a", "#3f6fb0", "#c9786a"),
    "still": ("#e9dcc0", "#7a4f30", "#f7f4ee", "#d8433a", "#f19a33", "#8cc04a"),
    "peaks": ("#a9d4f5", "#ffffff", "#7d8794", "#5f6b78", "#5aa05a", "#3d7fc4"),
    "flower": ("#3f8f8a", "#4caf50", "#f48fb1", "#ec6f9b", "#ffd54f", "#2f6f6b"),
    "waves": ("#f3e8cf", "#1e3a6e", "#2f5ea8", "#ffffff", "#7fa7d9", "#e8d3a8"),
    "city": ("#2c2a5a", "#a0527a", "#f0a868", "#1b1b2a", "#ffd966", "#3b3a6e"),
    "rings": ("#efe6d2", "#d94f3d", "#2f6db5", "#f2c14e", "#3a3a3a", "#6aa86a"),
    "forest": ("#dfeee0", "#2f7d4a", "#4fa063", "#6b4a32", "#a5d6a7", "#f2e9c9"),
}

# Every artwork's label: (title, description), by painting kind (ART) or
# exhibit. A label is 384 x 160 dp (LABEL_DOC at 160 dp a metre): keep a
# title to one line and a description to three (about 100 characters).
ARTWORKS = {
    "sunset": ("Harbour at Dusk", "The sun sinks into a calm sea and lays a path of gold across the water."),
    "hills": ("Summer Hills", "Green hills roll under a bright sky, with a path winding up between the fields."),
    "mondrian": ("Red, Blue, Yellow", "Black lines cut the canvas into blocks of pure colour, a nod to early "
                                      "abstract art."),
    "night": ("Moonrise", "A full moon climbs over dark hills while the first stars come out."),
    "portrait": ("Portrait in Blue", "A calm sitter in a blue coat, painted with just six colours."),
    "still": ("Fruit Bowl", "Three ripe fruits in a white bowl on a wooden table: a classic still life."),
    "peaks": ("Mountain Lake", "Two snowy peaks rise over a blue lake and a green shore."),
    "flower": ("Pink Bloom", "One flower on a tall stem, its petals in two shades of pink."),
    "waves": ("Rolling Surf", "Row after row of waves breaks into white foam under a pale sky."),
    "city": ("City at Night", "Towers stand against the evening sky, their windows lit one by one."),
    "rings": ("Three Circles", "Overlapping rings of red, blue and yellow, crossed by a single dark line."),
    "forest": ("Pine Wood", "Five pines stand in a row on a pale winter morning."),
    "bust": ("The Listener", "A marble head and shoulders, turned to face the middle of the hall."),
    "ring": ("Bronze Halo", "An upright bronze ring on a thin stem. Look through it to frame the hall."),
    "tower": ("Turning Tower", "Eight marble slabs, each turned 12 degrees more than the one below."),
    "spheres": ("Balance", "Three marble spheres stacked from largest to smallest, each resting on the last."),
    "vase": ("Blue Vase", "A tall vase glazed in blue and cream, its curves built cube by cube."),
    "blocks": ("Missing Pieces", "A cube of blocks in gold, bronze, slate and marble, with a few left out."),
}
EXHIBITS = ("bust", "ring", "tower", "spheres", "vase", "blocks")
LABEL_DOC = (2.4, 1.0)  # the label document's size (metres at 160 dp a metre)
LABEL = (0.96, 0.4)  # a label on a wall: the document at 0.4 times its size
LECTERN = (0.72, 0.3)  # a label on an exhibit's stand: 0.3 times


def label_document(name: str) -> dict:
    """The pane document for an artwork's label (docs/panes.md)."""
    title, text = ARTWORKS[name]
    return {"format": "webspace-pane/1", "size": list(LABEL_DOC), "pixels_per_metre": 256, "title": title,
            "blocks": [{"heading": title}, {"text": text}]}


def _picture(kind: str, w: int, h: int) -> np.ndarray:
    """A w x h picture (rows top to bottom) of colour numbers 0-5 for ART[kind].
    Integer maths only, so it is the same on every OS."""
    y, x = np.mgrid[0:h, 0:w].astype(np.int64)
    yb = h - 1 - y  # rows from the bottom
    out = np.zeros((h, w), np.int64)
    if kind == "sunset":
        out = np.clip(y * 4 // h, 0, 3)
        sun = (2 * x - w * 13 // 10) ** 2 + (2 * y - h * 9 // 10) ** 2 <= (w // 5) ** 2
        out = np.where(sun, 4, out)
        sea = y >= h * 3 // 5
        glint = sea & (np.abs(2 * x - w * 13 // 10) <= w // 6) & ((x + y) % 3 == 0)
        out = np.where(sea, np.where(glint, 4, 5), out)
    elif kind == "hills":
        ridge1 = h // 2 + (hash3(x // 3, 0, 0, 5) % 3).astype(np.int64) - 1
        ridge2 = h * 2 // 3 + (hash3(x // 4, 1, 0, 6) % 3).astype(np.int64) - 1
        out = np.where(y >= ridge2, 4, np.where(y >= ridge1, 3, 0))
        out = np.where((y >= ridge1) & (y < ridge2) & ((x + y) % 5 == 0), 2, out)
        cloud = (y == h // 5) & (x % 7 < 3) | (y == h // 5 + 1) & (x % 7 < 2)
        out = np.where(cloud & (out == 0), 1, out)
        path = (y >= ridge2) & (np.abs(x - w // 2 - (h - y) // 2) <= 0)
        out = np.where(path, 5, out)
    elif kind == "mondrian":
        lines = (x == w // 3) | (x == w * 3 // 4) | (y == h // 3) | (y == h * 2 // 3)
        out = np.where((x < w // 3) & (y < h // 3), 2, 0)
        out = np.where((x > w * 3 // 4) & (y > h * 2 // 3), 3, out)
        out = np.where((x > w // 3) & (x < w * 3 // 4) & (y > h * 2 // 3), 4, out)
        out = np.where(lines, 1, out)
    elif kind == "night":
        out = np.where(y < h // 2, 0, 1)
        stars = (hash3(x, y, 0, 9) % 100 < 6) & (y < h * 2 // 3)
        out = np.where(stars, 3, out)
        moon = (2 * x - w * 3 // 2) ** 2 + (2 * y - h // 2) ** 2 <= (h // 4) ** 2
        out = np.where(moon, 2, out)
        hill = yb <= 1 + (hash3(x // 3, 2, 0, 3) % 3).astype(np.int64)
        out = np.where(hill, 4, out)
    elif kind == "portrait":
        out[:] = 0
        face = (3 * (2 * x - w)) ** 2 + (2 * (2 * y - h * 9 // 10)) ** 2 <= (w * 3 // 2) ** 2
        hair = (3 * (2 * x - w)) ** 2 + (2 * (2 * y - h * 8 // 10)) ** 2 <= (w * 17 // 10) ** 2
        out = np.where(hair & (y < h * 2 // 3), 2, out)
        out = np.where(face, 1, out)
        eyes = (y == h * 2 // 5) & ((x == w // 2 - 2) | (x == w // 2 + 1))
        out = np.where(eyes, 3, out)
        mouth = (y == h * 3 // 5) & (np.abs(2 * x - w + 1) <= 2)
        out = np.where(mouth, 5, out)
        out = np.where(y >= h * 4 // 5, 4, out)
    elif kind == "still":
        out = np.where(y >= h * 2 // 3, 1, 0)
        bowl = (y >= h // 2) & (y < h * 3 // 4) & (np.abs(2 * x - w) <= w * 3 // 4 - (y - h // 2) * 2)
        out = np.where(bowl, 2, out)
        for k, (cx, cy) in enumerate(((w * 2 // 5, h * 2 // 5), (w // 2, h // 3), (w * 3 // 5, h * 2 // 5))):
            out = np.where((x - cx) ** 2 + (y - cy) ** 2 <= 4, 3 + k, out)
    elif kind == "peaks":
        out[:] = 0
        for cx, top in ((w // 3, h // 5), (w * 3 // 4, h // 3)):
            mount = y >= top + np.abs(x - cx)
            out = np.where(mount, np.where(y <= top + 2, 1, 2 + (x > cx)), out)
        out = np.where(y >= h * 3 // 4, 4, out)
        out = np.where((y >= h * 4 // 5) & (np.abs(2 * x - w) <= w // 2), 5, out)
    elif kind == "flower":
        out[:] = 0
        cx, cy = w // 2, h // 3
        stem = (x == cx) & (y > cy)
        leaf = (y == h * 2 // 3) & (np.abs(x - cx - 2) <= 1) & (x != cx)
        petal = (x - cx) ** 2 + (y - cy) ** 2 <= 9
        out = np.where(stem | leaf, 1, out)
        out = np.where(petal, 2 + (x + y) % 2, out)
        out = np.where((x - cx) ** 2 + (y - cy) ** 2 <= 1, 4, out)
        out = np.where(yb == 0, 5, out)
    elif kind == "waves":
        crest = (y - h // 3 - (x * 3 // 2) % 5) % 4
        out = np.where(y < h // 3, 0, np.where(crest == 0, 3, np.where(crest == 1, 4, 1 + (y > h * 2 // 3))))
        out = np.where((y < h // 3) & ((x - w * 4 // 5) ** 2 + (y - h // 6) ** 2 <= 2), 5, out)
    elif kind == "city":
        out = np.where(y < h // 3, 0, np.where(y < h // 2, 1, 2))
        height = (h // 3 + (hash3(x // 2, 0, 0, 12) % (h // 2)).astype(np.int64))
        building = yb < height
        windows = building & (x % 2 == 0) & (y % 2 == 0) & (hash3(x, y, 0, 13) % 3 == 0)
        out = np.where(building, np.where(windows, 4, 3), out)
    elif kind == "rings":
        out[:] = 0
        for k, (cx, cy, r) in enumerate(((w // 3, h // 2, h // 3), (w * 2 // 3, h // 3, h // 5),
                                         (w * 3 // 4, h * 2 // 3, h // 6))):
            d = (x - cx) ** 2 + (y - cy) ** 2
            out = np.where(d <= r * r, 1 + (k + (d * 3 // max(1, r * r))) % 3, out)
        out = np.where((x == y + w // 4) | (x == y + w // 4 + 1), 4, out)
    else:  # forest
        out[:] = 0
        for k in range(5):
            cx = 1 + k * (w - 2) // 4
            tree = (y >= h // 6 + (k % 2) * 2) & (np.abs(x - cx) <= (y - h // 6 - (k % 2) * 2) // 2) & (yb >= 2)
            out = np.where(tree, 1 + (k % 2), out)
            out = np.where((np.abs(x - cx) == 0) & (yb < 3), 3, out)
        out = np.where(yb == 0, 4, out)
    return out


class Gallery(SpaceScene):
    def __init__(self) -> None:
        super().__init__("gallery", {})

    def build(self) -> None:
        pal = Palette()
        c = {}
        for name, value in COLOURS.items():
            c[name] = [pal.add(f"{name}{i}", h) for i, h in enumerate(value)] if isinstance(value, tuple) \
                else pal.add(name, value)
        c["glow"] = pal.add("glow", "#fff0c8", "glow")
        c["pad"] = pal.add("pad", "#a8dcff", "glow")
        c["quiz"] = pal.add("quiz", "#6a58c8")  # the quiz door: the quiz hall's purple
        self.art = {k: np.asarray([pal.add(f"{k}{i}", h) for i, h in enumerate(v)], np.uint8) for k, v in ART.items()}
        self.c = c
        self.labels: list[str] = []  # label(): artworks with a label, in order
        self.g = VoxelGrid((-HALF_X - 0.5, -0.25, Z_NORTH - 0.5), (HALF_X + 0.5, WALL_H + 0.25, Z_SOUTH + 0.5), V, pal)

        self._shell()
        self._ceiling()
        self._exhibits()
        self._paintings()
        self._benches()
        self._mezzanine()
        self._reception()
        self._plants()
        self._portal_gate()
        self._quiz_door()
        self.add_voxels("gallery", self.g)
        self.logic = {"panes": {f"label_{n}": {"document": f"panes/label_{n}.json", "visible": True}
                                for n in self.labels}}
        for n in self.labels:
            self.logic_files[f"panes/label_{n}.json"] = (json.dumps(label_document(n), indent=2) + "\n").encode()

        self.spawn("entrance", "Entrance", (0, 0, Z_SOUTH - 6.0))
        self.spawn("mezzanine", "Mezzanine", (0, DECK_H, Z_NORTH + 2.5))
        self.spawn("quiz_door", "Quiz door", (-HALF_X + 4.0, 0, QUIZ_DOOR_Z), yaw=-90.0)
        # Cameras for `build.py shots` (pictures for pull requests).
        self.view("entrance", (0, 1.7, Z_SOUTH - 6.0), (0, 1.6, Z_NORTH))
        self.view("mezzanine", (0, DECK_H + 1.7, Z_NORTH + 2.5), (0, 1.2, Z_SOUTH - 6.0))
        self.view("paintings", (-3.0, 1.6, -0.5), (HALF_X, 2.2, -6.0), fov=60)
        self.view("bust", (-1.4, 1.7, -10.4), (-4.0, 1.6, -10.0), fov=50)
        self.view("desk", (-1.5, 1.7, 1.0), (4.0, 1.4, Z_SOUTH - 1.0), fov=65)
        self.view("quiz_door", (1.5, 1.7, QUIZ_DOOR_Z + 3.5), (-HALF_X, 1.8, QUIZ_DOOR_Z), fov=60)
        self.view("label", (5.6, 1.6, -1.4), (HALF_X, 1.45, -2.4), fov=50)
        self.view("lectern", (-1.6, 1.6, -3.0), (-2.8, 1.0, -4.0), fov=50)
        self.view("plaza_gate", (1.5, 1.7, Z_SOUTH - 6.5), (0, 1.8, Z_SOUTH - 1.0), fov=55)
        self.view("mezzanine_art", (3.0, DECK_H + 1.7, -17.5), (4.6, DECK_H + 1.4, Z_NORTH), fov=60)

    # shell -------------------------------------------------------------------
    def _shell(self):
        g, c = self.g, self.c
        hx, zs, zn = HALF_X, Z_SOUTH, Z_NORTH
        g.box((-hx - 0.5, -0.25, zn - 0.5), (hx + 0.5, 0, zs + 0.5), planks(c["plank"], width=2, length=16, axis="z"))
        self.col_box("floor", (0, -0.1, (zs + zn) / 2), (2 * hx + 2, 0.2, zs - zn + 2))
        plaster = c["plaster"][0]  # one colour: the grain texture gives the plaster its texture
        for name, p0, p1 in (("wall_e", (hx, 0, zn - 0.5), (hx + 0.5, WALL_H, zs + 0.5)),
                             ("wall_w", (-hx - 0.5, 0, zn - 0.5), (-hx, WALL_H, zs + 0.5)),
                             ("wall_n", (-hx, 0, zn - 0.5), (hx, WALL_H, zn)),
                             ("wall_s", (-hx, 0, zs), (hx, WALL_H, zs + 0.5))):
            g.box(p0, p1, plaster)
        # Colliders include the wainscot, which stands one cube proud.
        t = 0.5 + V
        self.col_box("wall_e", (hx + 0.5 - t / 2, WALL_H / 2, (zs + zn) / 2), (t, WALL_H, zs - zn + 1))
        self.col_box("wall_w", (-hx - 0.5 + t / 2, WALL_H / 2, (zs + zn) / 2), (t, WALL_H, zs - zn + 1))
        self.col_box("wall_n", (0, WALL_H / 2, zn - 0.5 + t / 2), (2 * hx, WALL_H, t))
        self.col_box("wall_s", (0, WALL_H / 2, zs + 0.5 - t / 2), (2 * hx, WALL_H, t))
        # Wainscot panels with a dado rail on all four walls.
        panel = lambda ix, iy, iz: np.where((ix + iz) % 12 == 0, np.uint8(c["wainscot"][1]),  # noqa: E731
                                            np.uint8(c["wainscot"][0]))
        for p0, p1 in (((hx - V, 0, zn), (hx, 1.0, zs)), ((-hx, 0, zn), (-hx + V, 1.0, zs)),
                       ((-hx, 0, zn), (hx, 1.0, zn + V)), ((-hx, 0, zs - V), (hx, 1.0, zs))):
            g.box(p0, p1, panel)
        for (ax, az), (bx, bz) in (((hx - 2 * V, zn), (hx, zs)), ((-hx, zn), (-hx + 2 * V, zs)),
                                   ((-hx, zn), (hx, zn + 2 * V)), ((-hx, zs - 2 * V), (hx, zs))):
            g.box((ax, 1.0, az), (bx, 1.125, bz), c["rail"])
        # Pilasters every 5 m on the long walls, with plinths and capitals.
        for z in range(int(zn) + 5, int(zs), 5):
            for sx in (-1, 1):
                x0, x1 = (hx - 0.375, hx) if sx > 0 else (-hx, -hx + 0.375)
                g.box((x0, 0, z - 0.375), (x1, WALL_H, z + 0.375), c["plaster"][0])
                xa, xb = (hx - 0.5, hx) if sx > 0 else (-hx, -hx + 0.5)
                g.box((xa, 0, z - 0.5), (xb, 0.5, z + 0.5), c["marble"][1])
                g.box((xa, WALL_H - 0.5, z - 0.5), (xb, WALL_H - 0.25, z + 0.5), c["marble"][1])
                self.col_box(f"pilaster_{sx:+d}_{z}", ((xa + xb) / 2, WALL_H / 2, z), (0.5, WALL_H, 1.0))

    def _ceiling(self):
        # A roof slab with a skylight in every coffer, and a grid of beams
        # (across every 3 m, along the middle and the edges) below it.
        g, c = self.g, self.c
        hx, zs, zn = HALF_X, Z_SOUTH, Z_NORTH
        g.box((-hx - 0.5, WALL_H, zn - 0.5), (hx + 0.5, WALL_H + 0.25, zs + 0.5), c["coffer"])
        g.box((-hx, WALL_H - 0.125, zn), (hx, WALL_H, zs), c["coffer"])
        for k in range(11):  # cross beams at z = -20, -17, ..., 10
            z = zn + 3.0 * k
            g.box((-hx, WALL_H - 0.5, max(zn, z - 0.25)), (hx, WALL_H, min(zs, z + 0.25)), c["beam"])
        for x0, x1 in ((-hx, -hx + 0.5), (-0.25, 0.25), (hx - 0.5, hx)):
            g.box((x0, WALL_H - 0.5, zn), (x1, WALL_H, zs), c["beam"])
        for k in range(10):  # skylights: open to the sky, with a gold trim
            zc = zn + 3.0 * k + 1.5
            for sx in (-1, 1):
                xa, xb = sorted((sx * 1.75, sx * 6.25))
                g.box((xa - 0.125, WALL_H - 0.125, zc - 0.75), (xb + 0.125, WALL_H, zc + 0.75), c["gold"])
                g.box((xa, WALL_H - 0.125, zc - 0.625), (xb, WALL_H + 0.25, zc + 0.625), AIR)

    # exhibits ----------------------------------------------------------------
    def _exhibits(self):
        g, c = self.g, self.c
        spots = [(-4.0, z) for z in (-10.0, -4.0, 2.0)] + [(4.0, z) for z in (-10.0, -4.0, 2.0)]
        makers = (self._bust, self._ring, self._tower, self._spheres, self._vase_exhibit, self._blocks)
        for i, (x, z) in enumerate(spots):
            self._lectern(EXHIBITS[i], x, z)
            g.box((x - 0.5, 0, z - 0.5), (x + 0.5, 0.875, z + 0.5), c["dark"])
            g.box((x - 0.625, 0.875, z - 0.625), (x + 0.625, 1.0, z + 0.625), c["marble"][2])
            self.col_box(f"pedestal_{i}", (x, 0.5, z), (1.25, 1.0, 1.25))
            makers[i](x, z)
            # rope barrier: gold posts at the corners, red rope between
            r = 1.0
            for dx in (-r, r - V):
                for dz in (-r, r - V):
                    g.box((x + dx, 0, z + dz), (x + dx + V, 0.875, z + dz + V), c["gold"])
                    g.box((x + dx - V, 0.875, z + dz - V), (x + dx + 2 * V, 1.0, z + dz + 2 * V), c["gold"])
            for p0, p1 in (((x - r, z - r), (x + r, z - r + V)), ((x - r, z + r - V), (x + r, z + r)),
                           ((x - r, z - r), (x - r + V, z + r)), ((x + r - V, z - r), (x + r, z + r))):
                g.box((p0[0], 0.75, p0[1]), (p1[0], 0.875, p1[1]), c["rope"], mode="empty")
            self.col_box(f"rope_{i}", (x, 0.5, z), (2 * r, 1.0, 2 * r))

    def _lectern(self, name: str, x: float, z: float):
        """A label on a slim stand just outside the exhibit's rope, on the
        aisle side, tilted back like a lectern."""
        side = 1 if x < 0 else -1  # towards the aisle (x = 0)
        post = (x + side * 1.25, x + side * 1.375)
        self.g.box((min(post), 0, z - 0.125), (max(post), 0.875, z + 0.125), self.c["dark"])
        self.col_box(f"lectern_{name}", (sum(post) / 2, 0.4375, z), (0.125, 0.875, 0.25))
        self.label(name, (x + side * 1.2, 1.0, z), 90.0 * side, LECTERN, pitch=30.0)

    def label(self, name: str, at, yaw: float, size=LABEL, pitch: float = 0.0):
        """Artwork `name`'s label pane at `at`, facing +Z after `yaw`."""
        self.pane(f"label_{name}", at, size, yaw=yaw, pitch=pitch)
        self.labels.append(name)

    def _bust(self, x, z):
        # A marble head and shoulders looking at the middle of the hall.
        g, c = self.g, self.c
        face = -1 if x > 0 else 1  # +x or -x towards the centre
        marble = noise(c["marble"][:2], [3, 1], seed=11, cell=2)
        g.box((x - 0.25, 1.0, z - 0.25), (x + 0.25, 1.125, z + 0.25), c["marble"][1])
        g.ellipsoid((x, 1.3, z), (0.26, 0.2, 0.44), marble)
        g.cylinder((x, 1.45, z), 0.12, 0.25, c["marble"][0])
        g.ellipsoid((x, 1.88, z), (0.25, 0.31, 0.22), marble)
        # hair: the back half and the crown, recoloured
        back = (x - face * 0.3, x) if face > 0 else (x, x - face * 0.3)
        g.box((min(back), 1.7, z - 0.3), (max(back), 2.25, z + 0.3), c["marble"][2], mode="replace")
        g.box((x - 0.3, 2.05, z - 0.3), (x + 0.3, 2.25, z + 0.3), c["marble"][2], mode="replace")
        nx = x + face * 0.25
        g.box((min(nx, nx + face * V), 1.75, z - 0.0625), (max(nx, nx + face * V), 1.9375, z + 0.0625),
              c["marble"][1])

    def _ring(self, x, z):
        g, c = self.g, self.c
        g.box((x - 0.0625, 1.0, z - 0.0625), (x + 0.0625, 1.5, z + 0.0625), c["bronze"][1])
        # an upright ring facing the middle of the hall (in the z-y plane)
        cx, cy, r_in, r_out, half = g.units(x), g.units(1.875), g.units(0.3), g.units(0.47), g.units(0.0625)
        cz = g.units(z)
        g.region((x - 0.125, 1.25, z - 0.5), (x + 0.125, 2.5, z + 0.5),
                 lambda u, v, w: ((w - cz) ** 2 + (v - cy) ** 2 >= r_in * r_in)
                 & ((w - cz) ** 2 + (v - cy) ** 2 <= r_out * r_out) & (np.abs(u - cx) <= half),
                 noise(c["bronze"], seed=13))

    def _tower(self, x, z):
        # Square slabs, each turned 12 degrees more and a little smaller.
        g, c = self.g, self.c
        cx, cz = g.units(x), g.units(z)
        for j in range(8):
            half = g.units(0.32 - j * 0.03)
            ca, sa = ((1024, 0), (1002, 213), (935, 416), (828, 602), (685, 761), (512, 887), (316, 974),
                      (107, 1018))[j]  # cos and sin of 12 j degrees, times 1024
            y0 = 1.0 + j * 0.125

            def mask(u, v, w, ca=ca, sa=sa, half=half):
                du, dw = u - cx, w - cz
                return (np.abs(du * ca + dw * sa) <= half * 1024) & (np.abs(dw * ca - du * sa) <= half * 1024)

            g.region((x - 0.5, y0, z - 0.5), (x + 0.5, y0 + V, z + 0.5), mask, c["marble"][j % 2])

    def _spheres(self, x, z):
        g, c = self.g, self.c
        for j, rad in enumerate((0.42, 0.32, 0.22)):
            y = 1.0 + 0.42 + j * 0.62
            g.ellipsoid((x, y, z), (rad, rad, rad), noise(c["marble"], [4, 2, 1], seed=21 + j))

    def _vase_shape(self, x, y0, z, profile, colours):
        """A turned vase: one radius (metres) per cube layer, bottom up."""
        g = self.g
        for k, rad in enumerate(profile):
            fill = colours[0] if k % 4 != 2 else colours[1]
            g.cylinder((x, y0 + k * V, z), rad, V, fill)
        top = y0 + len(profile) * V
        g.cylinder((x, top - V, z), max(0.06, profile[-1] - 0.06), V, AIR)  # open mouth

    def _vase_exhibit(self, x, z):
        c = self.c
        prof = (0.12, 0.18, 0.24, 0.28, 0.3, 0.3, 0.28, 0.24, 0.19, 0.14, 0.12, 0.12, 0.15)
        self._vase_shape(x, 1.0, z, prof, (c["glaze"][0], c["glaze"][1]))

    def _blocks(self, x, z):
        # A 3x3x3 block sculpture with a few cubes missing.
        g, c = self.g, self.c
        cols = (c["gold"], c["bronze"][0], c["dark"], c["marble"][0])
        for i in range(3):
            for j in range(3):
                for k in range(3):
                    if hash3(i, j, k, 41) % 5 == 0 and j > 0:
                        continue
                    p = (x - 0.375 + i * 0.25, 1.0 + j * 0.25, z - 0.375 + k * 0.25)
                    g.box(p, (p[0] + 0.25, p[1] + 0.25, p[2] + 0.25), cols[(i + 2 * j + k) % 4])

    # paintings ---------------------------------------------------------------
    def _paintings(self):
        kinds = list(ART)
        n = 0
        for i, z in enumerate((-12.5, -7.5, -2.5, 2.5, 7.5)):
            for wall in ("west", "east"):
                w = 16 if (i + (wall == "east")) % 2 else 14
                if (wall, z) != ("west", QUIZ_DOOR_Z):  # the quiz door is there
                    self._painting(kinds[n], wall, z, 2.5, w, 12)
                n += 1
        for x in (-3.5, 3.5):  # over the mezzanine, on the north wall
            self._painting(kinds[n], "north", x, DECK_H + 1.6, 14, 10)
            n += 1

    def _painting(self, kind: str, wall: str, along: float, y: float, w: int, h: int):
        """Frame, picture, plaque and lamp on a wall. `along` is the centre
        (z on the long walls, x on the north wall), y the centre height."""
        g, c = self.g, self.c
        pic = self.art[kind][_picture(kind, w, h)]
        half_w, half_h = w * V / 2, h * V / 2
        a0, a1 = along - half_w, along + half_w
        y0, y1 = y - half_h, y + half_h
        if wall == "north":
            face = Z_NORTH
            g.box((a0 - V, y0 - V, face), (a1 + V, y1 + V, face + 2 * V), c["gold"])
            g.place(pic[::-1, :].T[:, :, None], g.index((a0, y0, face + V)))
            g.box((along - 0.375, y1 + 0.25, face), (along + 0.375, y1 + 0.375, face + 2 * V), c["glow"])
            # The label to the right at eye height on the deck (below would be knee high).
            self.label(kind, (a1 + V + 0.25 + LABEL[0] / 2, DECK_H + 1.35, face + 0.02), 0.0)
            self._spotlight(kind, (along, y1 + 0.45, face + SPOT_OUT), 0.0)
            return
        sx = 1 if wall == "east" else -1
        face = sx * HALF_X
        inner, outer = (face - 2 * V, face) if sx > 0 else (face, face + 2 * V)
        g.box((inner, y0 - V, a0 - V), (outer, y1 + V, a1 + V), c["gold"])
        # the picture sits one cube back from the frame's front
        px = face - V if sx > 0 else face
        cubes = pic[::-1, :] if sx > 0 else pic[::-1, ::-1]  # columns run to the viewer's right
        front = (face - 2 * V, face - V) if sx > 0 else (face + V, face + 2 * V)
        g.box((front[0], y0, a0), (front[1], y1, a1), AIR)
        g.place(cubes[None, :, :], g.index((px, y0, a0)))
        # The label under the frame, clear of the dado rail (top 1.125 m).
        self.label(kind, (face - sx * 0.02, y0 - V - 0.05 - LABEL[1] / 2, along), -90.0 * sx)
        g.box((inner, y1 + 0.25, along - 0.375), (outer, y1 + 0.375, along + 0.375), c["glow"])
        self._spotlight(kind, (face - sx * SPOT_OUT, y1 + 0.45, along), -90.0 * sx)

    def _spotlight(self, kind: str, at, yaw: float):
        """A warm spot from just under the lamp bar onto the picture (v0.2
        M8.12): lights add no triangles, and no chunk gets more than 8."""
        self.light(f"spot_{kind}", at, type="spot", yaw=yaw, pitch=-40.0, angle=45.0,
                   range=5.0, energy=6.0, color="#ffeccc")

    # furniture ---------------------------------------------------------------
    def _benches(self):
        g, c = self.g, self.c
        for i, z in enumerate((-7.0, -1.0)):
            g.box((-0.25, 0.375, z - 1.25), (0.25, 0.5, z + 1.25), planks(c["seat"], width=1, length=40, axis="z"))
            for dz in (-1.0, 0.875):
                g.box((-0.25, 0, z + dz), (0.25, 0.375, z + dz + V), c["dark"])
            self.col_box(f"bench_{i}", (0, 0.25, z), (0.5, 0.5, 2.5))
            # no back: one seat looks at each wall (0.4.0 M25.4: Sit)
            self.seat(f"bench_{i}_east", (0.0, 0.5, z - 0.6), -90.0, height=0.5)
            self.seat(f"bench_{i}_west", (0.0, 0.5, z + 0.6), 90.0, height=0.5)

    def _mezzanine(self):
        # A deck across the north end, reached by stairs on the east side or
        # by the floor pad in front of it (a "#mezzanine" link).
        g, c = self.g, self.c
        hx, zn = HALF_X, Z_NORTH
        edge = zn + DECK_D  # z = -15
        g.box((-hx, DECK_H - 0.25, zn), (hx, DECK_H, edge), planks(c["plank"], width=2, length=16, axis="x", seed=3))
        g.box((-hx, DECK_H - 0.5, edge - 0.25), (hx, DECK_H - 0.25, edge), c["beam"])
        self.col_box("mezzanine", (0, DECK_H - 0.125, zn + DECK_D / 2), (2 * hx, 0.25, DECK_D))
        for x in (-5.0, 0.0):
            g.cylinder((x, 0, edge - 0.25), 0.2, DECK_H - 0.5, c["marble"][0])
            self.col_cyl(f"mezz_post_{x:+.0f}", (x, 0, edge - 0.25), 0.2, DECK_H - 0.5)
        # gold balustrade along the edge, open where the stairs arrive (x 5 to 7)
        for name, x0, x1 in (("mezz_rail", -hx, 5.0), ("mezz_rail_e", 7.0, hx)):
            for k in range(int((x1 - x0) / 0.375) + 1):
                bx = min(x0 + k * 0.375, x1 - V)
                g.box((bx, DECK_H, edge - V), (bx + V, DECK_H + 0.875, edge), c["gold"])
            g.box((x0, DECK_H + 0.875, edge - 2 * V), (x1, DECK_H + 1.0, edge), c["gold"])
            self.col_box(name, ((x0 + x1) / 2, DECK_H + 0.5, edge - V), (x1 - x0, 1.0, 2 * V))
        # stairs: 10 steps of 0.25 m, 0.375 m deep, from z = -11.25 up to the deck
        steps, rise, run_ = 10, 0.25, 0.375
        for k in range(steps):
            top = rise * (k + 1)
            za, zb = edge + run_ * (steps - 1 - k), edge + run_ * (steps - k)
            g.box((5.0, 0, za), (7.0, top, zb), noise(c["marble"][:2], seed=23, cell=2))
            g.box((5.0, top - V, za), (7.0, top, zb), c["marble"][2])
            self.col_box(f"mezz_step_{k}", (6.0, top / 2, (za + zb) / 2), (2.0, top, run_))
        # the pad: a glowing disc set into the floor
        pad = (-3.0, 0.0, edge + 2.0)
        g.cylinder((pad[0], -V, pad[2]), 0.75, V, c["pad"])
        g.ring((pad[0], -V, pad[2]), 0.75, 0.875, V, c["gold"])
        self.link("mezzanine_pad", "#mezzanine", pad, title="Mezzanine", size=(1.2, 0.6, 1.2))

    def _reception(self):
        # By the entrance, east side: a desk with a lamp and a guest book.
        g, c = self.g, self.c
        x0, x1, z0, z1 = 4.75, 6.75, 4.5, 6.0
        g.box((x0, 0, z0), (x1, 1.0, z1), lambda ix, iy, iz: np.where(
            (iz % 4 == 0) | (ix % 8 == 0), np.uint8(c["desk"][1]), np.uint8(c["desk"][0])).astype(np.uint8))
        g.box((x0 - V, 1.0, z0 - V), (x1 + V, 1.125, z1 + V), c["marble"][0])
        g.box((x1 - 0.5, 1.125, z0 + 0.25), (x1 - 0.375, 1.5, z0 + 0.375), c["gold"])
        g.box((x1 - 0.625, 1.5, z0 + 0.125), (x1 - 0.25, 1.625, z0 + 0.5), c["glow"])
        g.box((x0 + 0.375, 1.125, z0 + 0.5), (x0 + 0.875, 1.1875 + 0.0625, z0 + 0.875), c["book"])
        g.box((x0 + 0.375, 1.25, z0 + 0.5), (x0 + 0.875, 1.25 + V, z0 + 0.875), c["cream"], mode="empty")
        self.col_box("desk", ((x0 + x1) / 2, 0.5625, (z0 + z1) / 2), (x1 - x0 + 0.25, 1.125, z1 - z0 + 0.25))
        # floor vases either side of the way out
        for x in (-2.5, 2.5):
            prof = (0.14, 0.2, 0.25, 0.28, 0.3, 0.3, 0.29, 0.27, 0.24, 0.2, 0.16, 0.13, 0.12, 0.12, 0.14, 0.17)
            self._vase_shape(x, 0.0, Z_SOUTH - 0.75, prof, (c["glaze"][2], c["glaze"][1]))
            self.col_cyl(f"vase_{x:+.0f}", (x, 0, Z_SOUTH - 0.75), 0.3, 2.0)

    def _plants(self):
        g, c = self.g, self.c
        for i, (x, z) in enumerate(((-7.25, -13.5), (7.25, -13.5), (-7.25, 8.0), (7.25, 8.0))):
            g.cylinder((x, 0, z), 0.35, 0.625, c["pot"])
            g.ring((x, 0.5, z), 0.3, 0.4, V, c["pot"])
            g.cylinder((x, 0.5, z), 0.3, V, c["soil"])
            g.ellipsoid((x, 1.3, z), (0.55, 0.7, 0.55), noise(c["leaf"], seed=31 + i, cell=2), holes=0.12,
                        seed=i, mode="empty")
            self.col_cyl(f"plant_{i}", (x, 0, z), 0.4, 1.0)

    def _portal_gate(self):
        # South end: the way back to the plaza, facing into the hall (-Z),
        # with a PLAZA sign over the frame.
        g, c = self.g, self.c
        z = Z_SOUTH - 1.0
        marble = noise(c["marble"][:2], seed=41, cell=2)
        for dx in (-1.125, 1.125):
            g.box((dx - 0.25, 0, z - 0.25), (dx + 0.25, 3.0, z + 0.25), marble)
            self.col_box(f"frame_{dx:+.0f}_{z:.0f}", (dx, 1.5, z), (0.5, 3.0, 0.5))
        g.box((-1.625, 3.0, z - 0.25), (1.625, 3.375, z + 0.25), c["marble"][0])
        width = text_width("PLAZA") * V
        g.box((-width / 2 - V, 3.375, z - 0.125), (width / 2 + V, 4.25, z + 0.125), c["beam"])
        # read from the hall (looking +z), so the letters are mirrored in x
        g.extrude(text_rows("PLAZA", mirror=True), {"#": c["gold"]}, at=(-width / 2, 3.5, z - 0.25), plane="xy")
        # Styled (v0.3 M16): the plaza's own picture, once you have been there.
        self.link("plaza_gate", "../plaza#gallery_door", (0, 0, z), yaw=180.0, title="Plaza", size=(1.75, 3.0, 0.6),
                  style={"surface": "preview", "particles": "sparkles", "color": "#ffd27a", "arrive": "ring",
                         "sound": "wind", "enter_sound": "bell", "transition": "iris"})

    def _quiz_door(self):
        # West wall (v0.2 M11.9): a glowing doorway to the quiz hall in a
        # marble frame, a QUIZ sign over it, facing into the hall (+X).
        g, c = self.g, self.c
        x, z = -HALF_X, QUIZ_DOOR_Z
        z0, z1 = z - 1.0, z + 1.0
        # The opening: three cubes deep into the wall, its back aglow.
        g.box((x - 3 * V, 0, z0), (x + 2 * V, 3.0, z1), AIR)  # the wainscot and its rail too
        g.box((x - 3 * V, 0, z0), (x - 2 * V, 3.0, z1), c["quiz"])
        g.box((x - 3 * V, 0, z0), (x + 2 * V, V, z1), c["marble"][1])  # threshold
        for za, zb in ((z0 - 0.375, z0), (z1, z1 + 0.375)):
            g.box((x, 0, za), (x + 0.25, 3.25, zb), c["marble"][1])
        g.box((x, 3.0, z0 - 0.375), (x + 0.25, 3.375, z1 + 0.375), c["marble"][0])
        # The sign, read from the hall (looking -x): letters run along -z.
        width = text_width("QUIZ") * V
        g.box((x, 3.5, z - width / 2 - V), (x + 2 * V, 4.375, z + width / 2 + V), c["beam"])
        g.extrude(text_rows("QUIZ", mirror=True), {"#": c["gold"]}, at=(x + V, 3.625, z - width / 2), plane="zy",
                  mode="replace")  # inlaid, so no sides to draw
        self.light("quiz_door_light", (x + 1.4, 3.6, z), type="spot", yaw=90.0, pitch=-50.0, angle=45.0,
                   range=5.0, energy=2.5, color="#e2dcff")
        # On the frame's plane, so the styled surface fills the opening (v0.3 M16).
        self.link("quiz_gate", "../quiz#entrance", (x + V, 0, z), yaw=90.0, title="Quiz",
                  size=(2.0, 2.8, 0.8), style={"surface": "shimmer", "color": "#8f7bff", "arrive": "ring",
                         "enter_sound": "pop", "transition": "white"})


def main() -> int:
    return run(Gallery(), HERE, {
        "title": "Gallery",
        "description": "Sample space: a voxel art gallery with a mezzanine, linked to the plaza",
        "spawn": "entrance",
        "environment": {
            "gravity": -9.81,
            "sky_colors": {"top": "#8fb8e8", "horizon": "#f6e3c6", "ground": "#6b5a48"},
            "sun": {"yaw": 30, "elevation": 62, "color": "#fff0d6", "energy": 1.3},
            "ambient": {"color": "#ffe4c2", "energy": 0.9},
            "edges": "crisp",
        },
    }, (TRI_MIN, TRI_MAX), __doc__)


if __name__ == "__main__":
    sys.exit(main())
