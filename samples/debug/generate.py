#!/usr/bin/env python3
"""Generate the "debug" sample space: a test lab for space logic.

One small room with a station for each thing a space can do, so a change
to the app or the server can be tried by walking up to it: toasts, panes
and NPCs (the rules and pane documents are in debug_rules.py). Writes
samples/debug/scene.glb, space.json, logic.json, logic/rules.json,
panes/*.json and the pane pictures; the sound, the hen and the nav graph
are written too but not committed.

    python3 samples/debug/generate.py           # write everything
    python3 samples/debug/generate.py --check   # fail if a committed file is stale

Layout (metres; the start spawn looks north, towards -Z), a 40 x 40 m
checker floor (1 m tiles, to judge distances) inside a low wall:

    centre: the welcome board (teleports to each station), start spawn
            south of it, the portal back to the plaza on the south wall
    west:   orange floor; the Toast lab board on the TOASTS wall, four
            toast buttons beside it and the pad (a zone) south of it
    north:  blue floor; five panes on the PANES wall (layout, live
            values, choices, lists, pictures), a lectern with a walk-up
            pane and a stand that opens a personal pane
    east:   green floor; Ada and Dee by the NPCS wall, Bo wandering, Cy
            walking a loop and a hen in its pen
    south-west: violet floor; a build canvas, the Build lab board and the
            vote board (0.4.0), the build area zone round them
    south-east: a dark corner with a wall of neon (every animation, a
            hologram, a plain lamp) and a pane saying which is which

Contracts the rules rely on (debug_rules.py holds the positions): spawns
start, toasts, panes, npcs; interactables toast_me, toast_all,
toast_long, toast_sound, mine_stand; zones pad, build_area; panes
toasts, layout, live, choices, lists, media, focus, welcome, build, vote,
neon placed in the world, mine, ada_chat and dee_chat sheet-only; NPCs
ada, dee, bo, cy, hen; canvas bench with blueprints/hut.vox; spawns
build, neon.
"""

from __future__ import annotations

import math
import struct
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.append(str(Path(__file__).resolve().parents[1] / "farm"))  # the farm's hen (after this folder)
import debug_rules as dr  # noqa: E402
import hen  # noqa: E402
from canvas_fixtures import hut  # noqa: E402
from gltfgen import png_rgb  # noqa: E402
from spacegen import PANE_LIFT, SpaceScene, run  # noqa: E402
from voxel import Palette, VoxelGrid, checker  # noqa: E402
from voxfont import GLYPHS, HEIGHT, text_rows, text_width  # noqa: E402
from voxspace import write_vox_world  # noqa: E402

HERE = Path(__file__).resolve().parent
GENERATOR = "webspace samples/debug/generate.py"
TRI_MIN, TRI_MAX = 5_000, 60_000
HALF = 20.0  # floor 40 x 40 m
CUBE = 0.25  # the room's cube size
WALL_H = 5.0  # the three station walls
LABEL_Y = 3.6  # bottom of the block letters on them
PANE_Y = 1.9  # centre of the wall panes
WALL_PANE = (3.2, 2.4)
WALL_PANE_X = (-12.0, -6.0, 0.0, 6.0, 12.0)
WALL_PANES = ("layout", "live", "choices", "lists", "media")
NORTH_FACE = -18.0  # the PANES wall's front
WEST_FACE = -18.0  # the TOASTS wall's front
EAST_FACE = 18.0  # the NPCS wall's front
TOAST_BOARD = (2.0, 3.2, 2.0)  # centre z, width, height
TOAST_BUTTONS = (("toast_me", "Toast just me", "btn_red"), ("toast_all", "Toast everyone", "btn_blue"),
                 ("toast_long", "Long toast", "btn_yellow"), ("toast_sound", "Toast with a sound", "btn_green"))
TOAST_BUTTON_X = -15.5
TOAST_BUTTON_Z = (-1.5, -3.5, -5.5, -7.5)
PAD = (-15.5, 7.0, 1.0)  # centre x, z, half size
LECTERN = (-6.0, -11.0)
MINE_STAND = (6.0, -11.0)
WELCOME = (0.0, 10.0)
PEN = (13.5, 8.5, 17.5, 11.5)  # x0, z0, x1, z1
BUILD_AREA = (-19.5, 12.75, -6.0, 19.5)  # x0, z0, x1, z1 (the zone)
BUILD_BOARD = (-15.5, 13.0)  # the Build lab pane's board, facing south
VOTE_BOARD = (-9.5, 13.0)
NEON_AREA = (6.0, 13.0, 19.5, 19.5)
NEON_FACE = 18.5  # the neon wall's front, facing north
NEON_X = (8.0, 17.0)

COLOURS = {
    "floor": ("#a3aab4", "#959ca7"), "toast_floor": ("#e0a271", "#d69563"),
    "pane_floor": ("#93b1dc", "#84a4d2"), "npc_floor": ("#a2cf92", "#93c483"),
    "wall": "#e2ddd2", "trim": "#8b93a1", "board": "#3d4a5c", "letter_toast": "#e0803a",
    "letter_pane": "#4a7fc8", "letter_npc": "#4f9e57", "post": "#6b7380", "stand": "#e4e0d6",
    "btn_red": "#e0605a", "btn_blue": "#5a8fe0", "btn_yellow": "#f1c84b", "btn_green": "#5cc26a",
    "btn_violet": "#a77ee0", "metal": "#5b6675", "fence": "#c69567", "straw": "#e9c95f",
    "build_floor": ("#bba9d8", "#ae9bce"), "plinth": "#6b6f80", "night": ("#262a36", "#2c303d"),
    "night_wall": "#1f2330",
}
# The neon wall, top to bottom (0.4.0 M20-A, tools/gltfgen/neon.py).
NEON = {
    "neon_pink": ("#ff2bd6", {"strength": 2.5, "spill": {"radius": 3, "strength": 1.2}, "anim": "pulse"}),
    "neon_cyan": ("#19f0ff", {"strength": 2.0, "spill": 3, "anim": {"kind": "blink", "speed": 1.2}}),
    "neon_purple": ("#a24bff", {"strength": 2.0, "spill": 2, "anim": {"kind": "scroll", "speed": 0.8}}),
    "neon_amber": ("#ffb020", {"strength": 1.6, "spill": 2, "anim": "flicker"}),
    "neon_holo": ("#3a7bff", {"strength": 1.5, "holo": True}),
}

MATERIALS: dict = {}  # voxels only


def _add_palette(p: Palette) -> dict:
    out = {}
    for name, value in COLOURS.items():
        if isinstance(value, tuple):
            out[name] = [p.add(f"{name}{i}", hexc) for i, hexc in enumerate(value)]
        else:
            out[name] = p.add(name, value)
    out["pad"] = p.add("pad", "#ffe58a", "glow")
    out["lamp"] = p.add("lamp", "#fff0c8", "glow")
    for name, (hexc, neon) in NEON.items():
        out[name] = p.add(name, hexc, "glow", neon=neon)
    return out


class Debug(SpaceScene):
    def __init__(self) -> None:
        super().__init__("debug", MATERIALS)

    def build(self) -> None:
        pal = Palette()
        self.c = _add_palette(pal)
        self.g = VoxelGrid((-HALF, -0.25, -HALF), (HALF, WALL_H + 0.5, HALF), 0.25, pal)
        self.logic = {"panes": {}, "sounds": {"ding": {"file": "sounds/ding.wav", "volume": 0.8}},
                      "hud": dr.HUD, "min_app": "0.3.0"}

        self._floor()
        self._perimeter()
        self._hub()
        self._toasts()
        self._panes()
        self._npcs()
        self._build()
        self._neon()

        self.add_voxels("debug", self.g)
        self.spawn("start", "Start", (0, 0, 14.5))
        self.spawn("toasts", "Toasts", (-12, 0, 2), yaw=90.0)
        self.spawn("panes", "Panes", (0, 0, -12))
        self.spawn("npcs", "NPCs", (8, 0, 3), yaw=-90.0)
        self.spawn("build", "Build", (-12.75, 0, 19.0))
        self.spawn("neon", "Neon", (12.5, 0, 14.0), yaw=180.0)
        self.view("above", (26, 24, 26), (0, 0, 0), fov=55)
        self.view("start", (0, 1.7, 17), (0, 1.5, 0))
        self.view("toasts", (-10, 1.8, 0), (-18, 1.6, -1.5), fov=65)
        self.view("panes", (0, 1.8, -9), (0, 1.9, -18), fov=70)
        self.view("npcs", (8, 1.8, 3), (16, 1.0, 4), fov=65)
        self.view("build", (-12.0, 2.4, 19.2), (-12.5, 1.0, 14.5), fov=65)
        self.view("neon", (12.5, 1.8, 13.5), (12.5, 2.2, 18.5), fov=70)

        for name, doc in dr.PANES.items():
            self.logic_files[f"panes/{name}.json"] = _json(doc)
        self.logic_files["logic/rules.json"] = _json(dr.RULES)
        self.logic_files["sounds/ding.wav"] = ding_wav()
        for rel, png in pane_pictures().items():
            self.logic_files[rel] = png
        self.logic_files["npcs/hen.glb"] = hen.make(GENERATOR)[0]
        self.logic_files[dr.BLUEPRINT] = blueprint_vox()
        self.logic_files[dr.BENCH_INITIAL] = blueprint_vox(floor_only=True)

    # ground and walls ---------------------------------------------------------
    def _floor(self):
        g, c = self.g, self.c
        g.box((-HALF, -0.25, -HALF), (HALF, 0, HALF), checker(*c["floor"], size=4))
        self.col_box("ground", (0, -0.25, 0), (2 * HALF, 0.5, 2 * HALF))
        g.box((-18, -0.25, -8.5), (-8, 0, 12.5), checker(*c["toast_floor"], size=4))
        g.box((-15.5, -0.25, -18), (15.5, 0, -9), checker(*c["pane_floor"], size=4))
        g.box((6, -0.25, -10.5), (18, 0, 12.5), checker(*c["npc_floor"], size=4))
        x, z, h = PAD
        g.box((x - h, -0.25, z - h), (x + h, 0, z + h), c["pad"])
        self.zone("pad", (x - h, 0, z - h), (x + h, 2, z + h))

    def _perimeter(self):
        g, c = self.g, self.c
        t, h = 0.5, 0.75
        for name, lo, hi in (("wall_n", (-HALF, 0, -HALF), (HALF, h, -HALF + t)),
                             ("wall_s", (-HALF, 0, HALF - t), (HALF, h, HALF)),
                             ("wall_w", (-HALF, 0, -HALF), (-HALF + t, h, HALF)),
                             ("wall_e", (HALF - t, 0, -HALF), (HALF, h, HALF))):
            g.box(lo, hi, c["trim"])
            self._col(name, lo, hi)
        # The station walls, each with its name in block letters.
        self._wall("panes_wall", (-15.5, 0, NORTH_FACE - 0.5), (15.5, WALL_H, NORTH_FACE))
        self._wall("toasts_wall", (WEST_FACE - 0.5, 0, -8.5), (WEST_FACE, WALL_H, 12.5))
        self._wall("npcs_wall", (EAST_FACE, 0, -10.5), (EAST_FACE + 0.5, WALL_H, 12.5))
        g.extrude(text_rows("PANES"), {"#": c["letter_pane"]},
                  at=(-(text_width("PANES") // 2) * CUBE, LABEL_Y, NORTH_FACE), plane="xy")
        # Read from the east, so the letters run towards -z: mirrored.
        tz = TOAST_BOARD[0] - (text_width("TOASTS") // 2) * CUBE
        g.extrude(text_rows("TOASTS", mirror=True), {"#": c["letter_toast"]}, at=(WEST_FACE, LABEL_Y, tz), plane="zy")
        nz = 1.0 - (text_width("NPCS") // 2) * CUBE
        g.extrude(text_rows("NPCS"), {"#": c["letter_npc"]}, at=(EAST_FACE - 0.25, LABEL_Y, nz), plane="zy")
        # The way back: a portal on the south wall, facing the room.
        self.link("plaza_gate", "../plaza#lobby", (0, 0, HALF - 0.6), yaw=180.0, title="Plaza", size=(2.0, 3.0, 0.6),
                  style={"frame": "gate", "surface": "shimmer", "color": "#7cc25d", "arrive": "ring"})

    def _wall(self, name, lo, hi):
        self.g.box(lo, hi, self.c["wall"])
        self.g.box((lo[0], hi[1] - 0.25, lo[2]), (hi[0], hi[1], hi[2]), self.c["trim"])
        self._col(name, lo, hi)

    def _col(self, name, lo, hi):
        self.col_box(name, [(a + b) / 2 for a, b in zip(lo, hi)], [b - a for a, b in zip(lo, hi)])

    def _board(self, lo, hi):
        """A dark board a pane hangs on, grown out to whole cubes (no
        collider: it is flat on a wall or on a stand that has one)."""
        self.g.box([math.floor(v / CUBE) * CUBE for v in lo], [math.ceil(v / CUBE) * CUBE for v in hi], self.c["board"])

    def _pedestal(self, name: str, x: float, z: float, cap_colour: str, prompt: str):
        """A waist-high stand with a round button on top (a prop, so it dips
        when pressed) that presses interactable `name`."""
        g, c = self.g, self.c
        g.box((x - 0.25, 0, z - 0.25), (x + 0.25, 1.0, z + 0.25), c["stand"])
        g.box((x - 0.5, 1.0, z - 0.5), (x + 0.5, 1.25, z + 0.5), c["trim"])
        self.col_box(f"{name}_stand", (x, 0.625, z), (1.0, 1.25, 1.0))
        cap = VoxelGrid((-0.25, 0, -0.25), (0.25, 0.25, 0.25), 0.125, g.palette)
        cap.cylinder((0, 0, 0), 0.25, 0.125, c["metal"])
        cap.cylinder((0, 0.125, 0), 0.1875, 0.125, c[cap_colour])
        node = "Btn_" + name
        self.add_prop(node, cap, (x, 1.25, z))
        self.interactable(name, (x, 1.3, z), 1.8, prompt, [node])

    # stations -----------------------------------------------------------------
    def _hub(self):
        g, c = self.g, self.c
        # Two posts and a board, 0.25 m deep from z, the pane on its south face.
        x, z = WELCOME
        w, h = dr.WELCOME_PANE["size"]
        y = 1.65
        half = math.ceil((w / 2 + 0.05) / CUBE) * CUBE  # the board's half width, whole cubes
        for px in (x - half - CUBE, x + half):
            g.box((px, 0, z), (px + CUBE, 2.75, z + CUBE), c["post"])
        self._board((x - half, y - h / 2 - 0.1, z), (x + half, y + h / 2 + 0.1, z + CUBE))
        self.col_box("welcome_stand", (x, 1.375, z + CUBE / 2), (2 * half + 2 * CUBE, 2.75, CUBE))
        self.pane("welcome", (x, y, z + CUBE + PANE_LIFT), (w, h))
        self.logic["panes"]["welcome"] = {"document": "panes/welcome.json", "visible": True}

    def _toasts(self):
        zc, w, h = TOAST_BOARD
        self._board((WEST_FACE, PANE_Y - h / 2 - 0.125, zc - w / 2 - 0.125),
                    (WEST_FACE + 0.25, PANE_Y + h / 2 + 0.125, zc + w / 2 + 0.125))
        self.pane("toasts", (WEST_FACE + 0.25 + PANE_LIFT, PANE_Y, zc), (w, h), yaw=90.0)
        self.logic["panes"]["toasts"] = {"document": "panes/toasts.json", "visible": True}
        for (name, prompt, colour), z in zip(TOAST_BUTTONS, TOAST_BUTTON_Z):
            self._pedestal(name, TOAST_BUTTON_X, z, colour, prompt)

    def _panes(self):
        g, c = self.g, self.c
        w, h = WALL_PANE
        for name, x in zip(WALL_PANES, WALL_PANE_X):
            self._board((x - w / 2 - 0.125, PANE_Y - h / 2 - 0.125, NORTH_FACE),
                        (x + w / 2 + 0.125, PANE_Y + h / 2 + 0.125, NORTH_FACE + 0.25))
            self.pane(name, (x, PANE_Y, NORTH_FACE + 0.25 + PANE_LIFT), (w, h))
            self.logic["panes"][name] = {"document": f"panes/{name}.json", "visible": True}
        # A lectern whose pane opens as a sheet when someone walks up (focus).
        x, z = LECTERN
        g.box((x - 0.25, 0, z - 0.25), (x + 0.25, 1.0, z + 0.25), c["stand"])
        g.box((x - 0.75, 1.0, z - 0.5), (x + 0.75, 1.25, z + 0.5), c["board"])
        self.col_box("lectern", (x, 0.625, z), (1.5, 1.25, 1.0))
        fw, fh = dr.FOCUS_PANE["size"]
        self.pane("focus", (x, 1.25 + 0.2 + PANE_LIFT, z), (fw, fh), pitch=60.0)
        self.logic["panes"]["focus"] = {"document": "panes/focus.json", "focus": 2.5, "visible": True}
        # A stand that opens a pane only the presser sees.
        self._pedestal("mine_stand", *MINE_STAND, "btn_violet", "Open my own pane")
        self.logic["panes"]["mine"] = {"document": "panes/mine.json"}

    def _npcs(self):
        g, c = self.g, self.c
        self.npc("ada", dr.ADA_HOME, yaw=dr.ADA_YAW, title="Ada", avatar="builtin:ada", prompt="Talk", range=3,
                 notice=5, look_at_players=True)
        self.npc("dee", dr.DEE_HOME, yaw=dr.DEE_YAW, title="Dee", avatar="builtin:dee", prompt="Talk", range=3,
                 look_at_players=True)
        self.npc("bo", dr.BO_HOME, yaw=-90.0, title="Bo (wanders)", avatar="builtin:bo", speed=1.0)
        self.npc("cy", dr.CY_LOOP[0], yaw=-90.0, title="Cy (patrols)", avatar="builtin:cy", speed=1.6)
        self.npc("hen", dr.HEN_HOME, title="Hen", model="npcs/hen.glb", speed=0.6)
        self.nav = "auto"
        self.logic["panes"]["ada_chat"] = {"document": "panes/ada_chat.json", "style": "dialogue", "npc": "ada"}
        self.logic["panes"]["dee_chat"] = {"document": "panes/dee_chat.json", "style": "dialogue", "npc": "dee"}
        # The hen's pen: a low fence with straw inside.
        x0, z0, x1, z1 = PEN
        g.box((x0, -0.25, z0), (x1, 0, z1), c["straw"])
        for name, lo, hi in (("pen_n", (x0, 0, z0), (x1, 0.75, z0 + 0.25)), ("pen_s", (x0, 0, z1 - 0.25), (x1, 0.75, z1)),
                             ("pen_w", (x0, 0, z0), (x0 + 0.25, 0.75, z1)), ("pen_e", (x1 - 0.25, 0, z0), (x1, 0.75, z1))):
            g.box(lo, hi, c["fence"])
            self._col(name, lo, hi)

    def _stand_board(self, name: str, x: float, z: float, doc: dict, y: float = 1.6):
        """A board on two posts, 0.25 m deep from z, its pane on the south face."""
        g, c = self.g, self.c
        w, h = doc["size"]
        half = math.ceil((w / 2 + 0.05) / CUBE) * CUBE
        for px in (x - half - CUBE, x + half):
            g.box((px, 0, z), (px + CUBE, y + h / 2 + 0.35, z + CUBE), c["post"])
        self._board((x - half, y - h / 2 - 0.1, z), (x + half, y + h / 2 + 0.1, z + CUBE))
        self.col_box(f"{name}_stand", (x, (y + h / 2 + 0.35) / 2, z + CUBE / 2),
                     (2 * half + 2 * CUBE, y + h / 2 + 0.35, CUBE))
        self.pane(name, (x, y, z + CUBE + PANE_LIFT), (w, h))
        self.logic["panes"][name] = {"document": f"panes/{name}.json", "visible": True}

    def _build(self):
        """0.4.0: a canvas, the Build lab and the vote, in the build area."""
        g, c = self.g, self.c
        x0, z0, x1, z1 = BUILD_AREA
        g.box((x0, -0.25, z0), (x1, 0, z1 - 0.5), checker(*c["build_floor"], size=4))
        self.zone("build_area", (x0, 0, z0), (x1, 3, z1))
        bx, _, bz = dr.BENCH_AT
        sx, _, sz = dr.BENCH_SIZE
        v = dr.BENCH_VOXEL
        g.box((bx - 0.25, -0.25, bz - 0.25), (bx + sx * v + 0.25, 0, bz + sz * v + 0.25), c["plinth"])
        self.logic.setdefault("palettes", {})["build"] = dr.BUILD_COLOURS
        self.logic["canvases"] = {dr.BENCH: {
            "at": dr.BENCH_AT, "size": dr.BENCH_SIZE, "voxel": v, "palette": "build", "builders": "everyone",
            "prompt": "Build", "range": 4, "initial": dr.BENCH_INITIAL}}
        self._stand_board("build", *BUILD_BOARD, dr.BUILD_PANE)
        self._stand_board("vote", *VOTE_BOARD, dr.VOTE_PANE)

    def _neon(self):
        """0.4.0: a dark corner with a wall of neon, each animation on its
        own strip, so the glow and the baked spill can be compared."""
        g, c = self.g, self.c
        x0, z0, x1, z1 = NEON_AREA
        g.box((x0, -0.25, z0), (x1, 0, z1 - 0.5), checker(*c["night"], size=4))
        nx0, nx1 = NEON_X
        top = 4.5
        for name, lo, hi in (("neon_wall", (nx0 - 0.5, 0, NEON_FACE), (nx1 + 0.5, top, NEON_FACE + 0.5)),
                             ("neon_side_w", (nx0 - 0.5, 0, NEON_FACE - 3.0), (nx0, top, NEON_FACE)),
                             ("neon_side_e", (nx1, 0, NEON_FACE - 3.0), (nx1 + 0.5, top, NEON_FACE))):
            g.box(lo, hi, c["night_wall"])
            self._col(name, lo, hi)
        # NEON in pulsing pink, read from the north (letters mirrored).
        width = text_width("NEON") * CUBE
        g.extrude(text_rows("NEON", mirror=True), {"#": c["neon_pink"]},
                  at=(12.5 - width / 2, 3.0, NEON_FACE - CUBE), plane="xy")
        # Strips under it: blink, scroll, flicker; a hologram panel; a lamp.
        for i, name in enumerate(("neon_cyan", "neon_purple", "neon_amber")):
            y = 2.5 - i * 0.5
            g.box((nx0 + 2.0, y, NEON_FACE - CUBE), (nx1 - 2.0, y + CUBE, NEON_FACE), c[name])
        g.box((nx0 + 3.0, 0.5, NEON_FACE - CUBE), (nx0 + 5.0, 1.25, NEON_FACE), c["neon_holo"])
        g.box((nx1 - 3.0, 0.75, NEON_FACE - CUBE), (nx1 - 1.0, 1.0, NEON_FACE), c["lamp"])
        # Which is which, on a small pane on the west side wall.
        w, h = dr.NEON_PANE["size"]
        zc = NEON_FACE - 1.5
        self._board((nx0, 1.6 - h / 2 - 0.1, zc - w / 2 - 0.1), (nx0 + CUBE, 1.6 + h / 2 + 0.1, zc + w / 2 + 0.1))
        self.pane("neon", (nx0 + CUBE + PANE_LIFT, 1.6, zc), (w, h), yaw=90.0)
        self.logic["panes"]["neon"] = {"document": "panes/neon.json", "visible": True}


def blueprint_vox(floor_only: bool = False) -> bytes:
    """The hut the build station copies, as a .vox (canvas cell x, y, z is
    file x, size_z - 1 - z, y: MagicaVoxel's z is up). The bench starts
    with its floor, so the canvas is easy to find."""
    sx, sy, sz = 8, 6, 8
    v = hut(sx, sy, sz)
    if floor_only:
        v[:, 1:, :] = 0
    rgba = [tuple(int(h[i:i + 2], 16) for i in (1, 3, 5)) + (255,) for h in dr.BUILD_COLOURS]
    return write_vox_world(np.ascontiguousarray(v.transpose(0, 2, 1)[:, ::-1, :]), (0, 0, 0), rgba)


def _json(doc) -> bytes:
    import json
    return (json.dumps(doc, indent=2) + "\n").encode()


# Pane pictures: a test card for the image block and three numbered slides.
PICTURE = (256, 144)


def _card(width: int, height: int) -> np.ndarray:
    """Colour bars over a grey ramp with a 16 px grid: easy to spot scaling,
    colour or crop problems."""
    img = np.zeros((height, width, 3), np.uint8)
    bars = [(235, 235, 235), (240, 200, 75), (90, 200, 220), (92, 194, 106), (167, 126, 224), (224, 96, 90),
            (90, 143, 224), (40, 44, 52)]
    top = height * 2 // 3
    for i, colour in enumerate(bars):
        img[:top, i * width // len(bars):(i + 1) * width // len(bars)] = colour
    ramp = np.linspace(0, 255, width).astype(np.uint8)
    img[top:] = ramp[None, :, None]
    img[::16, :] = (255, 255, 255)
    img[:, ::16] = (255, 255, 255)
    return img


def _slide(width: int, height: int, digit: str, colour: tuple) -> np.ndarray:
    """A big block digit on a coloured ground."""
    img = np.empty((height, width, 3), np.uint8)
    img[:] = colour
    glyph = GLYPHS[digit]
    cell = height // (HEIGHT + 2)
    gx = (width - len(glyph[0]) * cell) // 2
    for row, line in enumerate(glyph):
        for col, ch in enumerate(line):
            if ch == "#":
                y, x = (row + 1) * cell, gx + col * cell
                img[y:y + cell, x:x + cell] = (255, 255, 255)
    return img


def pane_pictures() -> dict[str, bytes]:
    w, h = PICTURE
    out = {"panes/images/test_card.png": png_rgb(w, h, _card(w, h).tobytes())}
    for i, (path, colour) in enumerate(zip(dr.SLIDES, ((224, 96, 90), (90, 143, 224), (92, 194, 106)))):
        out[path] = png_rgb(w, h, _slide(w, h, str(i + 1), colour).tobytes())
    return out


def ding_wav(rate: int = 22050, seconds: float = 0.35) -> bytes:
    """A soft bell (16-bit mono WAV), for the toast with a sound."""
    n = int(rate * seconds)
    frames = bytearray()
    for i in range(n):
        t = i / rate
        v = math.sin(2 * math.pi * 1046.5 * t) + 0.35 * math.sin(2 * math.pi * 2093.0 * t)
        frames += struct.pack("<h", int(round(7000 * math.exp(-t * 9) * v)))
    head = struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36 + len(frames), b"WAVE", b"fmt ", 16, 1, 1, rate, rate * 2, 2,
                       16, b"data", len(frames))
    return head + bytes(frames)


def main() -> int:
    return run(Debug(), HERE, {
        "title": "Debug space",
        "description": "Test lab: toasts, every kind of pane, sample NPCs, a build canvas and neon",
        "spawn": "start",
        "environment": {
            "gravity": -9.81,
            "sky_colors": {"top": "#7fb2e8", "horizon": "#fbe6cc", "ground": "#93a383"},
            "sun": {"yaw": -35, "elevation": 55, "color": "#fff0d8", "energy": 1.1},
            "ambient": {"color": "#d6e2ff", "energy": 0.6},
            "edges": "crisp",
            # Always midday: light that never changes is easier to compare.
            "skybox": {"preset": "pastel", "horizon": "hills", "clouds": {"cover": 0.3}},
        },
    }, (TRI_MIN, TRI_MAX), __doc__)


if __name__ == "__main__":
    sys.exit(main())
