#!/usr/bin/env python3
"""Generate the "quiz" sample space (voxel style, v0.2 M11-B).

Writes samples/quiz/scene.glb and space.json, and the quiz's logic: the
public logic.json, the pane documents in panes/, the sounds in sounds/,
and the server-only rules and questions in logic/. Built with the voxel
kit in tools/gltfgen like the gallery, and byte-identical on every OS.

    python3 samples/quiz/generate.py           # write the space
    python3 samples/quiz/generate.py --check   # fail if a committed file is stale

The rules, questions and pane documents are committed (the Go tests and
`wsd logic test` read them without building the space), so --check also
fails when they differ from what this script writes.

A quiz room off the gallery (v0.2 plan: the scripting end goal). Everyone
in the room plays together: 8 questions picked from logic/questions.json,
20 seconds each, up to 1 000 points for a quick right answer, timed by the
room. Answers stay on the server until the reveal.

Layout (metres, glTF +Y up; the hall runs along Z, entrance at +Z):

    south (z = +12): portal back to ../gallery#quiz_door under a GALLERY
            sign; spawn "entrance" in front, looking at the stage
    middle: the lobby pad, a glowing ring with the start podium (press it,
            or the lobby screen's button, to start a game); benches
    north:  four answer columns A to D (red circle, blue triangle, yellow
            square, green diamond, like the app's answer buttons), each
            under its own coloured spotlight, then a stage with curtains
            and the big screen
    walls:  a scoreboard on each long wall

Panes (panes/*.json): "lobby", "question" and "results" share the big
screen (one shows at a time); "scores" is on both side walls; "answer" has
no place in the scene: it is each player's own sheet (a personal pane) with
the question, their pick and, after the reveal, how they did.

Contracts other code relies on: spawn "entrance" (0,0,7); portal
"gallery_gate" to ../gallery#quiz_door at (0,0,11) facing into the hall;
interactables start (0,1.1,5) and answer_a..answer_d at x -6, -2, 2, 6,
z -4; machine "quiz" with states lobby, starting, asking, reveal, results;
pane "answer" with button "answer" (values a to d) and pane "lobby" with
button "start" (the load bot plays with them).
"""

from __future__ import annotations

import json
import math
import struct
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from spacegen import PANE_LIFT, SpaceScene, run  # noqa: E402
from voxel import AIR, Palette, VoxelGrid, noise, planks, stripes  # noqa: E402
from voxfont import GLYPHS, text_rows, text_width  # noqa: E402

HERE = Path(__file__).resolve().parent

TRI_MIN, TRI_MAX = 8_000, 60_000

HALF_X = 9.0  # the hall is 18 m wide
Z_SOUTH, Z_NORTH = 12.0, -12.0  # and 24 m long
WALL_H = 6.0
V = 0.125
STAGE_FRONT, STAGE_H = -9.0, 0.5
COLUMN_Z = -4.0
COLUMN_XS = (-6.0, -2.0, 2.0, 6.0)
LETTERS = "abcd"
SCREEN = (0.0, 3.0, Z_NORTH + V + PANE_LIFT)  # the big screen's centre, on its frame
SCREEN_SIZE = (7.2, 4.05)
SCORES_Z = 0.0

COLOURS = {
    "tile": ("#e8e0f4", "#d5c9ea"), "wall": ("#5f5390", "#584c86"), "wainscot": ("#3d335f", "#352c54"),
    "rail": "#c9a24a", "ceiling": "#2f2948", "beam": "#3d335f", "stage": ("#f3efe8", "#e5dfd4"),
    "stage_front": "#3d335f", "curtain": ("#b3263c", "#9c1f33", "#c43048"), "gold": "#d9ad48",
    "frame": "#1f1b2e", "dark": "#2a2540", "seat": ("#6a4330", "#5e3b2a"), "pot": "#c2693f",
    "leaf": ("#5f9e52", "#4f8c46", "#72b162"), "soil": "#6e4c35", "white": "#f8f6f2", "marble": ("#f4f1ea", "#e4dfd5"),
    "button": "#e0453a", "metal": "#8c8f99",
}
# The answer colours and shapes of the app's ChoiceButton (client/ui/tokens.gd
# choice_1..4 on dark): A red circle, B blue triangle, C yellow square,
# D green diamond.
ANSWER_COLOURS = ("#ff6b6b", "#5b9cff", "#ffc94d", "#5fd38d")
SHAPES = ("circle", "triangle", "square", "diamond")


class Quiz(SpaceScene):
    def __init__(self) -> None:
        super().__init__("quiz", {})

    def build(self) -> None:
        pal = Palette()
        c = {}
        for name, value in COLOURS.items():
            c[name] = [pal.add(f"{name}{i}", h) for i, h in enumerate(value)] if isinstance(value, tuple) \
                else pal.add(name, value)
        c["glow"] = pal.add("glow", "#fff0c8", "glow")
        c["strip"] = pal.add("strip", "#ffe08a", "glow")
        c["pad"] = pal.add("pad", "#a8dcff", "glow")
        c["answer"] = [pal.add(f"answer{i}", h) for i, h in enumerate(ANSWER_COLOURS)]
        self.c = c
        self.g = VoxelGrid((-HALF_X - 0.5, -0.25, Z_NORTH - 0.5), (HALF_X + 0.5, WALL_H + 0.25, Z_SOUTH + 0.5), V, pal)

        self._shell()
        self._ceiling()
        self._stage()
        self._columns()
        self._lobby_pad()
        self._scoreboards()
        self._benches()
        self._plants()
        self._portal_gate()
        self.add_voxels("quiz", self.g)
        self._logic()

        self.spawn("entrance", "Entrance", (0, 0, Z_SOUTH - 5.0))
        # Cameras for `build.py shots` (pictures for pull requests).
        self.view("entrance", (0, 1.7, Z_SOUTH - 5.0), (0, 2.6, Z_NORTH))
        self.view("stage", (0, 2.0, 1.0), (0, 3.0, Z_NORTH))
        self.view("columns", (-1.0, 3.0, 4.0), (0, 1.2, COLUMN_Z))
        self.view("scores", (-3.0, 1.8, 4.0), (HALF_X, 2.6, SCORES_Z))
        self.view("lobby", (3.0, 2.2, 9.5), (0, 0.8, 5.0), fov=55)

    # shell -------------------------------------------------------------------
    def _shell(self):
        g, c = self.g, self.c
        hx, zs, zn = HALF_X, Z_SOUTH, Z_NORTH
        tiles = lambda ix, iy, iz: np.where(((ix // 8) + (iz // 8)) % 2 == 0,  # noqa: E731  1 m tiles
                                            np.uint8(c["tile"][0]), np.uint8(c["tile"][1]))
        g.box((-hx - 0.5, -0.25, zn - 0.5), (hx + 0.5, 0, zs + 0.5), tiles)
        self.col_box("floor", (0, -0.1, (zs + zn) / 2), (2 * hx + 2, 0.2, zs - zn + 2))
        wall = stripes(c["wall"], width=8, axis="x")
        for p0, p1 in (((hx, 0, zn - 0.5), (hx + 0.5, WALL_H, zs + 0.5)), ((-hx - 0.5, 0, zn - 0.5), (-hx, WALL_H, zs + 0.5))):
            g.box(p0, p1, stripes(c["wall"], width=8, axis="z"))
        for p0, p1 in (((-hx, 0, zn - 0.5), (hx, WALL_H, zn)), ((-hx, 0, zs), (hx, WALL_H, zs + 0.5))):
            g.box(p0, p1, wall)
        t = 0.5 + V
        self.col_box("wall_e", (hx + 0.5 - t / 2, WALL_H / 2, (zs + zn) / 2), (t, WALL_H, zs - zn + 1))
        self.col_box("wall_w", (-hx - 0.5 + t / 2, WALL_H / 2, (zs + zn) / 2), (t, WALL_H, zs - zn + 1))
        self.col_box("wall_n", (0, WALL_H / 2, zn - 0.5 + t / 2), (2 * hx, WALL_H, t))
        self.col_box("wall_s", (0, WALL_H / 2, zs + 0.5 - t / 2), (2 * hx, WALL_H, t))
        # A dark wainscot with a gold rail on all four walls.
        for p0, p1 in (((hx - V, 0, zn), (hx, 1.0, zs)), ((-hx, 0, zn), (-hx + V, 1.0, zs)),
                       ((-hx, 0, zn), (hx, 1.0, zn + V)), ((-hx, 0, zs - V), (hx, 1.0, zs))):
            g.box(p0, p1, c["wainscot"][0])
        for (ax, az), (bx, bz) in (((hx - 2 * V, zn), (hx, zs)), ((-hx, zn), (-hx + 2 * V, zs)),
                                   ((-hx, zn), (hx, zn + 2 * V)), ((-hx, zs - 2 * V), (hx, zs))):
            g.box((ax, 1.0, az), (bx, 1.125, bz), c["rail"])

    def _ceiling(self):
        # A dark roof with a grid of beams and glowing light panels between.
        g, c = self.g, self.c
        hx, zs, zn = HALF_X, Z_SOUTH, Z_NORTH
        g.box((-hx - 0.5, WALL_H, zn - 0.5), (hx + 0.5, WALL_H + 0.25, zs + 0.5), c["ceiling"])
        for k in range(9):  # cross beams every 3 m
            z = zn + 3.0 * k
            g.box((-hx, WALL_H - 0.375, max(zn, z - 0.1875)), (hx, WALL_H, min(zs, z + 0.1875)), c["beam"])
        for x in (-4.5, 0.0, 4.5):
            g.box((x - 0.1875, WALL_H - 0.375, zn), (x + 0.1875, WALL_H, zs), c["beam"])
        for k in range(8):
            zc = zn + 3.0 * k + 1.5
            for xc in (-6.75, -2.25, 2.25, 6.75):
                g.box((xc - 1.0, WALL_H - V, zc - 0.5), (xc + 1.0, WALL_H, zc + 0.5), c["glow"])

    # stage and screen ----------------------------------------------------------
    def _stage(self):
        g, c = self.g, self.c
        hx, zn = HALF_X, Z_NORTH
        # A 0.5 m stage across the north end, two 0.25 m steps up its front,
        # a glowing strip along each edge.
        g.box((-7.0, 0, zn), (7.0, STAGE_H, STAGE_FRONT), noise(c["stage"], seed=5, cell=2))
        g.box((-7.0, 0, STAGE_FRONT - V), (7.0, STAGE_H - V, STAGE_FRONT), c["stage_front"])
        g.box((-7.0, 0.25, STAGE_FRONT), (7.0, 0.25 + V, STAGE_FRONT + 0.5), c["strip"])
        g.box((-7.0, 0, STAGE_FRONT), (7.0, 0.25, STAGE_FRONT + 0.5), c["stage_front"])
        g.box((-7.0, STAGE_H - V, STAGE_FRONT - V), (7.0, STAGE_H, STAGE_FRONT), c["strip"])
        self.col_box("stage", (0, STAGE_H / 2, (zn + STAGE_FRONT) / 2), (14.0, STAGE_H, STAGE_FRONT - zn))
        self.col_box("stage_step", (0, 0.125, STAGE_FRONT + 0.25), (14.0, 0.25, 0.5))
        # The screen's frame on the north wall (the pane sits just in front).
        w, h = SCREEN_SIZE
        x0, x1, y0, y1 = -w / 2 - 0.25, w / 2 + 0.25, SCREEN[1] - h / 2 - 0.25, SCREEN[1] + h / 2 + 0.25
        g.box((x0, y0, zn), (x1, y1, zn + V), c["frame"])
        g.box((x0 - V, y0 - V, zn), (x1 + V, y0, zn + 2 * V), c["gold"])
        g.box((x0 - V, y1, zn), (x1 + V, y1 + V, zn + 2 * V), c["gold"])
        for x in (x0 - V, x1):
            g.box((x, y0, zn), (x + V, y1, zn + 2 * V), c["gold"])
        self.pane("lobby", SCREEN, SCREEN_SIZE)
        self.pane("question", SCREEN, SCREEN_SIZE)
        self.pane("results", SCREEN, SCREEN_SIZE)
        # Curtains either side, gathered in folds, with gold tie-backs.
        for sx in (-1, 1):
            xa, xb = sorted((sx * (w / 2 + 0.625), sx * 7.0))
            fold = lambda ix, iy, iz: np.asarray(c["curtain"], np.uint8)[(ix // 2 + iz) % 3]  # noqa: E731
            g.box((xa, STAGE_H, zn), (xb, WALL_H - 0.375, zn + 0.5), fold)
            g.box((xa, 2.0, zn + 0.5), (xb, 2.125, zn + 0.625), c["gold"])
            self.col_box(f"curtain_{sx:+d}", ((xa + xb) / 2, (WALL_H + STAGE_H) / 2, zn + 0.25),
                         (xb - xa, WALL_H - STAGE_H, 0.5))
        g.box((-7.0, WALL_H - 0.875, zn), (7.0, WALL_H - 0.375, zn + 0.75), noise(c["curtain"], seed=9, cell=2))
        # Two warm stage lights on the screen's edges.
        for sx in (-1, 1):
            self.light(f"stage_{'w' if sx < 0 else 'e'}", (sx * 3.0, WALL_H - 0.6, zn + 4.0), type="spot",
                       yaw=0.0, pitch=-35.0, angle=40.0, range=8.0, energy=3.0, color="#ffe2c4")

    # answer columns ------------------------------------------------------------
    def _columns(self):
        g, c = self.g, self.c
        for i, x in enumerate(COLUMN_XS):
            z = COLUMN_Z
            colour = c["answer"][i]
            g.box((x - 0.625, 0, z - 0.625), (x + 0.625, 0.125, z + 0.625), c["gold"])
            g.box((x - 0.5, 0.125, z - 0.5), (x + 0.5, 0.875, z + 0.5), c["dark"])
            g.box((x - 0.5, 0.375, z - 0.5), (x + 0.5, 0.5, z + 0.5), colour)  # a band of its colour
            g.box((x - 0.5625, 0.875, z - 0.5625), (x + 0.5625, 1.0, z + 0.5625), c["marble"][0])
            self.col_box(f"column_{LETTERS[i]}", (x, 0.5, z), (1.25, 1.0, 1.25))
            name = f"Answer{LETTERS[i].upper()}"
            self.add_prop(name, self._sign(i), (x, 1.0, z))
            self.interactable(f"answer_{LETTERS[i]}", (x, 1.1, z), 2.0, f"Answer {LETTERS[i].upper()}", [name])
            self.light(f"spot_{LETTERS[i]}", (x, WALL_H - 0.5, z), type="spot", pitch=-90.0, angle=22.0,
                       range=7.0, energy=4.0, color=ANSWER_COLOURS[i])

    def _sign(self, i: int) -> VoxelGrid:
        """The answer's shape (1 m, in its colour) with its letter on both
        faces, upright, two cubes thick (seen from either side)."""
        s = 0.0625
        grid = VoxelGrid((-0.5, 0, -0.0625), (0.5, 1.0, 0.0625), s, self.g.palette)
        n = 16  # cubes a side
        cx = cy = (n - 1) / 2
        y, x = np.mgrid[0:n, 0:n]  # y rows from the bottom
        dx, dy = np.abs(x - cx), np.abs(y - cy)
        shape = SHAPES[i]
        if shape == "circle":
            mask = (x - cx) ** 2 + (y - cy) ** 2 <= 7.6 ** 2
        elif shape == "triangle":
            mask = (y >= 1) & (dx * 2 <= (n - 1 - y) * 1.15)
        elif shape == "square":
            mask = (dx <= 6.5) & (dy <= 6.5)
        else:
            mask = dx + dy <= 8.0
        cubes = np.where(mask, np.uint8(self.c["answer"][i]), np.uint8(0))
        # The letter (3 x 5 glyph, 2 x 2 cubes a cell) in white, centred; a
        # triangle's sits low like its middle.
        glyph = GLYPHS[LETTERS[i].upper()]
        lx, ly = 5, 2 if shape == "triangle" else 3
        for r, row in enumerate(glyph):
            for col, ch in enumerate(row):
                if ch == "#":
                    yy = ly + (4 - r) * 2
                    cubes[yy:yy + 2, lx + col * 2:lx + col * 2 + 2] = self.c["white"]
        front = cubes.T[:, :, None]  # (x, y, 1), +z face
        back = cubes[:, ::-1].T[:, :, None]  # read from -z: mirrored in x
        grid.place(np.concatenate([back, front], axis=2), (0, 0, 0))
        return grid

    # lobby pad -------------------------------------------------------------------
    def _lobby_pad(self):
        g, c = self.g, self.c
        x, z = 0.0, 5.0
        g.ring((x, -V, z), 2.0, 2.25, V, c["pad"])
        g.ring((x, -V, z), 2.25, 2.375, V, c["gold"])
        # The start podium: a marble post with a big red button on top.
        g.cylinder((x, 0, z), 0.375, 0.875, noise(c["marble"], seed=13, cell=2))
        g.cylinder((x, 0.875, z), 0.5, 0.125, c["gold"])
        self.col_cyl("start_podium", (x, 0, z), 0.5, 1.0)
        cap = VoxelGrid((-0.25, 0, -0.25), (0.25, 0.25, 0.25), 0.0625, g.palette)
        cap.cylinder((0, 0, 0), 0.25, 0.0625, c["metal"])
        cap.cylinder((0, 0.0625, 0), 0.1875, 0.125, c["button"])
        self.add_prop("StartButton", cap, (x, 1.0, z))
        self.interactable("start", (x, 1.1, z), 2.5, "Start the quiz", ["StartButton"])

    # scoreboards ------------------------------------------------------------------
    def _scoreboards(self):
        g, c = self.g, self.c
        w, h = 3.0, 3.0
        y = 2.75
        for sx in (-1, 1):
            face = sx * HALF_X
            a, b = sorted((face, face - sx * V))
            g.box((a, y - h / 2 - 0.25, SCORES_Z - w / 2 - 0.25), (b, y + h / 2 + 0.25, SCORES_Z + w / 2 + 0.25), c["frame"])
            a2, b2 = sorted((face - sx * V, face - sx * 2 * V))
            # A glowing strip over the board lights it from above (v0.3.1).
            g.box((a2, y + h / 2 + 0.25, SCORES_Z - w / 2 - 0.375), (b2, y + h / 2 + 0.375, SCORES_Z + w / 2 + 0.375),
                  c["strip"])
            self.pane("scores", (face - sx * (V + PANE_LIFT), y, SCORES_Z), (w, h), yaw=-90.0 * sx)

    # furniture --------------------------------------------------------------------
    def _benches(self):
        g, c = self.g, self.c
        for i, (x, z) in enumerate(((-6.5, 6.0), (6.5, 6.0), (-6.5, 9.0), (6.5, 9.0))):
            g.box((x - 1.25, 0.375, z - 0.25), (x + 1.25, 0.5, z + 0.25), planks(c["seat"], width=1, length=40, axis="x"))
            for dx in (-1.0, 0.875):
                g.box((x + dx, 0, z - 0.25), (x + dx + V, 0.375, z + 0.25), c["dark"])
            self.col_box(f"bench_{i}", (x, 0.25, z), (2.5, 0.5, 0.5))

    def _plants(self):
        g, c = self.g, self.c
        for i, (x, z) in enumerate(((-8.0, -8.0), (8.0, -8.0), (-8.0, 11.0), (8.0, 11.0))):
            g.cylinder((x, 0, z), 0.35, 0.625, c["pot"])
            g.cylinder((x, 0.5, z), 0.3, V, c["soil"])
            g.ellipsoid((x, 1.3, z), (0.55, 0.7, 0.55), noise(c["leaf"], seed=31 + i, cell=2), holes=0.12,
                        seed=i, mode="empty")
            self.col_cyl(f"plant_{i}", (x, 0, z), 0.4, 1.0)

    def _portal_gate(self):
        # South end: the way back to the gallery, facing into the hall (-Z),
        # with a GALLERY sign over the frame.
        g, c = self.g, self.c
        z = Z_SOUTH - 1.0
        marble = noise(c["marble"], seed=41, cell=2)
        for dx in (-1.125, 1.125):
            g.box((dx - 0.25, 0, z - 0.25), (dx + 0.25, 3.0, z + 0.25), marble)
            self.col_box(f"frame_{dx:+.0f}", (dx, 1.5, z), (0.5, 3.0, 0.5))
        g.box((-1.625, 3.0, z - 0.25), (1.625, 3.375, z + 0.25), c["marble"][0])
        width = text_width("GALLERY") * V
        g.box((-width / 2 - V, 3.375, z - 0.125), (width / 2 + V, 4.25, z + 0.125), c["beam"])
        # read from the hall (looking +z), so the letters are mirrored in x
        g.extrude(text_rows("GALLERY", mirror=True), {"#": c["gold"]}, at=(-width / 2, 3.5, z - 0.25), plane="xy")
        self.link("gallery_gate", "../gallery#quiz_door", (0, 0, z), yaw=180.0, title="Gallery")

    # logic ----------------------------------------------------------------------
    def _logic(self):
        self.logic = {
            "lights": {f"light_{k}": {"nodes": [f"spot_{k}"]} for k in LETTERS},
            "panes": {
                "lobby": {"document": "panes/lobby.json", "visible": True},
                "question": {"document": "panes/question.json"},
                "results": {"document": "panes/results.json"},
                "scores": {"document": "panes/scores.json", "visible": True},
                "answer": {"document": "panes/answer.json"},
            },
            "sounds": {name: {"file": f"sounds/{name}.wav", "volume": vol} for name, vol in
                       (("tick", 0.6), ("right", 0.8), ("wrong", 0.7), ("fanfare", 0.8))},
        }
        files = {"logic/rules.json": RULES, "logic/questions.json": questions()}
        files.update({f"panes/{name}.json": doc for name, doc in PANES.items()})
        for rel, doc in files.items():
            self.logic_files[rel] = (json.dumps(doc, indent=2, ensure_ascii=False) + "\n").encode()
        for name, wav in SOUNDS.items():
            self.logic_files[f"sounds/{name}.wav"] = wav()


# ---- the questions (logic/questions.json, never served) ---------------------
# The right answer first; questions() moves it so the four places are used
# evenly (and the same way on every run).
QUESTIONS = [
    ("Which planet is known as the Red Planet?", "Mars", "Venus", "Jupiter", "Mercury"),
    ("How many legs does a spider have?", "8", "6", "10", "12"),
    ("What is the largest ocean on Earth?", "Pacific", "Atlantic", "Indian", "Arctic"),
    ("Which gas do plants take from the air to make their food?", "Carbon dioxide", "Oxygen", "Nitrogen", "Helium"),
    ("What is the capital of Japan?", "Tokyo", "Osaka", "Kyoto", "Seoul"),
    ("How many sides does a hexagon have?", "6", "5", "7", "8"),
    ("What is the smallest prime number?", "2", "0", "1", "3"),
    ("What do bees make?", "Honey", "Silk", "Butter", "Pearls"),
    ("At what temperature does water boil at sea level?", "100 °C", "90 °C", "110 °C", "120 °C"),
    ("Which is the largest mammal?", "Blue whale", "Elephant", "Giraffe", "Hippo"),
    ("On which continent is the Sahara Desert?", "Africa", "Asia", "Australia", "South America"),
    ("Which colour do you get by mixing blue and yellow?", "Green", "Purple", "Orange", "Brown"),
    ("How many minutes are there in two hours?", "120", "100", "140", "160"),
    ("Which instrument usually has 88 keys?", "Piano", "Guitar", "Violin", "Flute"),
    ("What is the chemical symbol for gold?", "Au", "Ag", "Go", "Gd"),
    ("How many continents are there?", "7", "5", "6", "8"),
    ("Who painted the Mona Lisa?", "Leonardo da Vinci", "Vincent van Gogh", "Pablo Picasso", "Claude Monet"),
    ("Which planet has the best-known rings?", "Saturn", "Mars", "Mercury", "Venus"),
    ("What is 9 × 7?", "63", "56", "72", "49"),
    ("Where do kangaroos live in the wild?", "Australia", "Brazil", "Canada", "India"),
    ("How many days are there in a leap year?", "366", "364", "365", "367"),
    ("Which metal is liquid at room temperature?", "Mercury", "Iron", "Copper", "Aluminium"),
    ("What is the tallest mountain above sea level?", "Mount Everest", "K2", "Kilimanjaro", "Denali"),
    ("About how long does sunlight take to reach Earth?", "8 minutes", "8 seconds", "8 hours", "8 days"),
    ("How many strings does a violin have?", "4", "3", "5", "6"),
    ("What is a baby cat called?", "A kitten", "A puppy", "A cub", "A foal"),
    ("Which is the longest river in South America?", "Amazon", "Paraná", "Orinoco", "Magdalena"),
    ("How many hours are there in a week?", "168", "144", "156", "172"),
    ("Which part of a plant takes in water from the soil?", "The roots", "The petals", "The leaves", "The seeds"),
    ("Which shape has three sides?", "Triangle", "Square", "Pentagon", "Circle"),
    ("What is the freezing point of water?", "0 °C", "10 °C", "-10 °C", "32 °C"),
    ("Which ocean lies between Africa and Australia?", "Indian", "Atlantic", "Pacific", "Southern"),
]


def questions() -> list:
    """The pool as the rules read it: each question with four options
    ({text, value a-d}, as a pane's choices take them) and the index of the
    right one."""
    out = []
    for i, (q, right, *wrong) in enumerate(QUESTIONS):
        at = (i * 3 + 1) % 4
        texts = wrong[:at] + [right] + wrong[at:]
        out.append({"question": q, "options": [{"text": t, "value": LETTERS[k]} for k, t in enumerate(texts)],
                    "answer": at})
    return out


# ---- the rules (logic/rules.json, docs/logic.md) ----------------------------
# Answers stay on the server until the reveal: a pick, the points it earns
# and the right answer are private; the public score changes only at the
# reveal, and each player's pick goes only to their own answer sheet. Kept
# players (a dropped phone, 60 s) keep their score; `asked` counts every
# question ever asked, so a pick from an earlier question never counts.
Q = "game[round - 1]"
QUESTION_DATA = {"number": "round", "of": "rounds", "question": f"{Q}.question", "options": f"{Q}.options"}
# The big screen shows the question and, after the reveal, the right answer
# (no options: four long ones don't fit under a long question; everyone
# reads them on their own sheet).
SCREEN_DATA = {"number": "round", "of": "rounds", "question": f"{Q}.question"}
ASK_LINE = "'Pick your answer on your sheet or at a column.'"
PICK = "'Pick an answer before the time runs out.'"
SHOW_ANSWER_SHEET = {"show_pane": "answer", "to": "player.id",
                     "data": {**QUESTION_DATA, "picked": "''", "correct": "''", "status": PICK}}
ANSWERED = "players_with('answered_in', asked)"
SCORE_ROWS = 6
SCORES = {"set_pane": "scores", "data": {"rows": f"ranking('score', {SCORE_ROWS})"}}
LIGHTS_ON = [{"light": f"light_{k}", "on": True} for k in LETTERS]


def answer(value: str) -> list:
    """What a pick does, from a column (value 'a') or a sheet (event.value)."""
    return [
        {"set_player": "answer", "to": value},
        {"set_player": "answered_in", "to": "asked"},
        {"set_player": "gain", "to": 0},
        # Up to 1 000 points: 500 for being right, the rest for time left.
        {"if": f"{value} == correct", "then": [
            {"set_player": "gain", "to": "round(500 + 500 * timer.left('question') / 20)"}]},
        {"set_pane": "answer", "to": "player.id",
         "data": {"picked": value, "status": "'Locked in. Waiting for the others…'"}},
        {"set_pane": "question", "data": {"answered": ANSWERED}},
        {"sound": "tick", "to": "player.id"},
        {"if": f"{ANSWERED} >= room.players", "then": [{"goto": "reveal"}]},
    ]


def answer_rule(when: dict, value: str) -> dict:
    return {**when, "if": f"state.quiz == 'asking' and player.answered_in != asked and "
                          f"contains(['a', 'b', 'c', 'd'], {value})", "do": answer(value)}


def start_rule(when: dict, state: str, line: str) -> dict:
    return {**when, "if": f"state.quiz == '{state}'", "do": [{"chat": line}, {"goto": "starting"}]}


RULES = {
    "format": "webspace-rules/1",
    "vars": {"round": 0, "rounds": 8, "games": 0},
    "player_vars": {"score": 0, "last": 0},
    "private": {"game": [], "asked": 0, "correct": "", "correct_text": ""},
    "private_player_vars": {"answer": "", "gain": 0, "answered_in": 0, "game_no": 0, "right": 0},
    "data": {"questions": "questions.json"},
    "timers": ["phase", "question", "refresh"],
    "keep_players_seconds": 60,
    "machines": {"quiz": {"initial": "lobby", "states": {
        "lobby": {"on_enter": [
            {"set": "round", "to": 0},
            {"hide_pane": "question"},
            {"hide_pane": "results"},
            {"show_pane": "lobby", "data": {"status": "'Press Start when everyone is here.'", "players": "room.players"}},
            {"each_player": [{"hide_pane": "answer", "to": "player.id"}]},
            *LIGHTS_ON,
        ]},
        "starting": {"on_enter": [
            {"add": "games"},
            {"set": "game", "to": "pick(data.questions, rounds)"},
            {"set": "round", "to": 0},
            {"each_player": [{"set_player": "score", "to": 0}, {"set_player": "last", "to": 0},
                             {"set_player": "right", "to": 0}, {"set_player": "game_no", "to": "games"}]},
            {"hide_pane": "results"},
            {"show_pane": "lobby", "data": {"status": "'Get ready: the first question comes in 5 seconds.'"}},
            SCORES,
            {"sound": "fanfare"},
            {"start_timer": "phase", "seconds": 5},
        ]},
        "asking": {"on_enter": [
            {"add": "round"},
            {"add": "asked"},
            {"set": "correct", "to": f"{Q}.options[{Q}.answer].value"},
            {"set": "correct_text", "to": f"{Q}.options[{Q}.answer].text"},
            {"hide_pane": "lobby"},
            {"show_pane": "question",
             "data": {**SCREEN_DATA, "line": ASK_LINE, "answered": 0, "players": "room.players"}},
            {"each_player": [SHOW_ANSWER_SHEET]},
            *LIGHTS_ON,
            {"sound": "tick"},
            {"start_timer": "question", "seconds": 20},
        ]},
        "reveal": {"on_enter": [
            {"stop_timer": "question"},
            {"set_pane": "question", "data": {"line": "'The answer: ' + correct_text"}},
            *[{"light": f"light_{k}", "on": f"correct == '{k}'"} for k in LETTERS],
            {"each_player": [{"add_player": "score", "by": "player.gain"}, {"set_player": "last", "to": "player.gain"},
                             {"add_player": "right", "by": 1},
                             {"set_pane": "answer", "to": "player.id", "data": {
                                 "correct": "correct",
                                 "status": "'Right! +' + text(player.gain) + ' points.'"}},
                             {"sound": "right", "to": "player.id"}],
             "if": "player.answered_in == asked and player.gain > 0"},
            {"each_player": [{"set_player": "last", "to": 0},
                             {"set_pane": "answer", "to": "player.id", "data": {
                                 "correct": "correct",
                                 "status": "'Not this time: the answer was ' + correct_text + '.'"}},
                             {"sound": "wrong", "to": "player.id"}],
             "if": "player.answered_in == asked and player.gain == 0"},
            {"each_player": [{"set_player": "last", "to": 0},
                             {"set_pane": "answer", "to": "player.id", "data": {
                                 "correct": "correct",
                                 "status": "'Too late: the answer was ' + correct_text + '.'"}}],
             "if": "player.answered_in != asked"},
            SCORES,
            {"start_timer": "phase", "seconds": 5},
        ]},
        "results": {"on_enter": [
            {"hide_pane": "question"},
            {"each_player": [{"hide_pane": "answer", "to": "player.id"}]},
            {"show_pane": "results", "data": {"rows": "ranking('score', 5)", "winner": "''"}},
            # Alone, nobody "wins": the player hears how they did (v0.3.1).
            {"if": "room.players == 1", "then": [{"each_player": [{"set_pane": "results", "data": {
                "winner": "'You scored ' + text(player.right) + ' of ' + text(rounds) + ', '"
                          " + text(player.score) + ' points!'"}}]}],
             "else": [{"if": "room.players > 1", "then": [
                {"set_pane": "results", "data": {
                    "winner": "ranking('score', 1)[0].name + ' wins with ' + text(ranking('score', 1)[0].value) "
                              "+ ' points!'"}},
                {"chat": "{{ranking('score', 1)[0].name}} wins the quiz with {{ranking('score', 1)[0].value}} "
                         "points!"}]}]},
            SCORES,
            *LIGHTS_ON,
            {"sound": "fanfare"},
            {"start_timer": "phase", "seconds": 20},
        ]},
    }}},
    "rules": [
        start_rule({"when": "interact", "target": "start"}, "lobby", "{{player.name}} started the quiz"),
        start_rule({"when": "pane.button", "pane": "lobby", "button": "start"}, "lobby",
                   "{{player.name}} started the quiz"),
        start_rule({"when": "pane.button", "pane": "results", "button": "again"}, "results",
                   "{{player.name}} started another game"),
        answer_rule({"when": "pane.button", "button": "answer"}, "event.value"),
        *[answer_rule({"when": "interact", "target": f"answer_{k}"}, f"'{k}'") for k in LETTERS],
        # The phase timer moves the game on (one step: a goto changes state.quiz).
        {"when": "timer.done", "timer": "phase", "do": [
            {"if": "state.quiz == 'results'", "then": [{"goto": "lobby"}], "else": [
                {"if": "state.quiz == 'starting' or (state.quiz == 'reveal' and round < rounds)",
                 "then": [{"goto": "asking"}],
                 "else": [{"if": "state.quiz == 'reveal'", "then": [{"goto": "results"}]}]}]}]},
        {"when": "timer.done", "timer": "question", "if": "state.quiz == 'asking'", "do": [{"goto": "reveal"}]},
        # Someone new plays from the next game (or this question, if there
        # is time); someone back within 60 s keeps their score and pick.
        {"when": "player.join", "do": [
            {"if": "player.game_no != games", "then": [
                {"set_player": "score", "to": 0}, {"set_player": "last", "to": 0},
                {"set_player": "game_no", "to": "games"}]},
            {"if": "state.quiz == 'asking' and player.answered_in != asked", "then": [SHOW_ANSWER_SHEET]},
            {"start_timer": "refresh", "seconds": 0.1},
        ]},
        # A leaver still counts while player.leave runs: count a moment later.
        {"when": "player.leave", "do": [{"start_timer": "refresh", "seconds": 0.1}]},
        {"when": "timer.done", "timer": "refresh", "do": [
            {"set_pane": "lobby", "data": {"players": "room.players"}},
            {"set_pane": "question", "data": {"players": "room.players", "answered": ANSWERED}},
            SCORES,
            {"if": f"state.quiz == 'asking' and room.players > 0 and {ANSWERED} >= room.players",
             "then": [{"goto": "reveal"}]},
        ]},
    ],
}

# ---- the panes (docs/panes.md) ------------------------------------------------
# The screen's documents are made 3.2 m wide for the 7.2 m screen: everything
# shows 2.25 times as big, so it reads from the back of the hall.
SCREEN_DOC = [3.2, 1.8]
TABLE = {"columns": ["place", "name", "value"], "titles": ["#", "Player", "Points"]}
PANES = {
    "lobby": {
        "format": "webspace-pane/1", "size": SCREEN_DOC, "pixels_per_metre": 256, "title": "Quiz night",
        "blocks": [
            {"row": [{"icon": "trophy", "size": 40}, {"heading": "Quiz night"}], "valign": "center", "gap": "md"},
            {"text": "**{{data.status}}**", "style": "accent"},
            {"text": "8 questions, 20 seconds each. Be right and quick for up to a thousand points. Answer on your "
                     "sheet or at a column."},
            {"row": [{"button": "Start the quiz", "name": "start", "width": 0.4},
                     {"badge": "Players here: {{data.players}}"}], "valign": "center", "gap": "lg"},
        ],
    },
    "question": {
        "format": "webspace-pane/1", "size": SCREEN_DOC, "pixels_per_metre": 256,
        "title": "Question {{data.number}} of {{data.of}}",
        "blocks": [
            {"row": [
                {"column": [{"badge": "Question {{data.number}} of {{data.of}}"},
                            {"text": "{{data.answered}} of {{data.players}} answered"}], "gap": "sm"},
                {"countdown": "question", "seconds": 20}], "valign": "center"},
            {"divider": ""},
            {"heading": "{{data.question}}"},
            {"text": "**{{data.line}}**"},
        ],
    },
    "results": {
        "format": "webspace-pane/1", "size": SCREEN_DOC, "pixels_per_metre": 256, "title": "Final scores",
        "blocks": [
            {"row": [{"icon": "trophy", "size": 40}, {"heading": "Final scores"}], "valign": "center", "gap": "md"},
            {"text": "**{{data.winner}}**", "style": "accent"},
            {"table": "data.rows", **TABLE},
            {"button": "Play again", "name": "again"},
        ],
    },
    # Made smaller than its 3 m board (v0.3.1), so its text reads from the
    # far side of the hall; SCORE_ROWS rows fit.
    "scores": {
        "format": "webspace-pane/1", "size": [1.6, 1.6], "title": "Scores",
        "blocks": [
            {"row": [{"icon": "trophy"}, {"heading": "Scores"}], "valign": "center"},
            {"divider": ""},
            {"table": "data.rows", **TABLE},
        ],
    },
    # Each player's own sheet: it opens by itself when a question starts.
    "answer": {
        "format": "webspace-pane/1", "size": [2.0, 2.25], "title": "Question {{data.number}} of {{data.of}}",
        "blocks": [
            {"row": [{"heading": "{{data.question}}"}, {"countdown": "question", "seconds": 20}]},
            {"choices": "data.options", "name": "answer", "columns": 2, "selected": "data.picked",
             "correct": "data.correct"},
            {"text": "**{{data.status}}**", "align": "center"},
        ],
    },
}


# ---- sounds (16-bit mono WAV, made here) --------------------------------------
RATE = 22050


def _wav(samples: list[float]) -> bytes:
    frames = b"".join(struct.pack("<h", int(round(max(-1.0, min(1.0, s)) * 12000))) for s in samples)
    head = struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36 + len(frames), b"WAVE", b"fmt ", 16, 1, 1, RATE, RATE * 2, 2,
                       16, b"data", len(frames))
    return head + frames


def _notes(notes: list[tuple[float, float]], decay: float = 6.0) -> bytes:
    """Notes (Hz, seconds) one after another, each a soft bell that dies away."""
    out: list[float] = []
    for hz, seconds in notes:
        n = int(RATE * seconds)
        for i in range(n):
            t = i / RATE
            env = math.exp(-decay * t) * min(1.0, i / 80)
            out.append(env * (0.8 * math.sin(2 * math.pi * hz * t) + 0.2 * math.sin(4 * math.pi * hz * t)))
    return _wav(out)


SOUNDS = {
    "tick": lambda: _notes([(1320.0, 0.08)], decay=40.0),
    "right": lambda: _notes([(659.25, 0.12), (987.77, 0.35)]),
    "wrong": lambda: _notes([(311.13, 0.18), (233.08, 0.4)], decay=5.0),
    "fanfare": lambda: _notes([(523.25, 0.14), (659.25, 0.14), (783.99, 0.14), (1046.5, 0.6)], decay=3.0),
}


def main() -> int:
    return run(Quiz(), HERE, {
        "title": "Quiz",
        "description": "Sample space: a voxel quiz hall off the gallery where everyone in the room plays together",
        "spawn": "entrance",
        "environment": {
            "gravity": -9.81,
            "sky_colors": {"top": "#4a3f7a", "horizon": "#d9a7c7", "ground": "#3b3260"},
            "sun": {"yaw": 20, "elevation": 55, "color": "#ffe9d6", "energy": 0.8},
            "ambient": {"color": "#e6dcff", "energy": 1.0},
            "edges": "crisp",
            "accent": "#7c5cff",
        },
    }, (TRI_MIN, TRI_MAX), __doc__)


if __name__ == "__main__":
    sys.exit(main())
