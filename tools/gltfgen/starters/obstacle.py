"""Obstacle run: a bright course of floats over a swimming pool. Discs, a beam,
a lava trough, spikes and climbing pads lead round to a tower with a flag."""

from __future__ import annotations

import math

from starters.kit import World, manifest
from voxel import checker, noise, stripes

ABOUT = {
    "title": "Obstacle run",
    "line": "Jump, balance, don't fall in",
    "about": "A course of floats over a pool. Hop the discs, walk the beam, cross the lava and climb the tower. Fall in "
             "and you go back to the last checkpoint. First to the flag wins.",
    "kind": "game",
    "players": [1, 16],
    "yours": [
        {"text": "Move the checkpoints", "piece": "check1"},
        {"text": "Add spikes and lava of your own", "piece": "spikes1"},
        {"text": "Set how long a round lasts", "game": "round.seconds"},
    ],
}

HALF = 22.0
POOL = 19.5  # half the water's width
WATER = -0.25

RED, ORANGE, YELLOW, GREEN, BLUE, PURPLE, WHITE = ("#ec5a56", "#f58f3c", "#fbc93f", "#56bf72", "#3f8ff0", "#9668e0",
                                                  "#f7f5ef")


def make():
    w = World(HALF, HALF, top=11.0, bottom=-1.0, detail_top=8.0)
    g = w.g
    tile = g.cols("#6cc7e2", "#62bedb")
    deck = checker(*g.cols("#f1e6cf", "#e8dabd"), size=4)
    g.box((-HALF, -1, -HALF), (HALF, -0.75, HALF), checker(*tile, size=4))
    for x0, z0, x1, z1 in ((-HALF, -HALF, HALF, -POOL), (-HALF, POOL, HALF, HALF),
                           (-HALF, -POOL, -POOL, POOL), (POOL, -POOL, HALF, POOL)):
        g.box((x0, -1, z0), (x1, 0.0, z1), deck)
    rim = g.col(WHITE)
    g.box((-POOL - 0.25, -0.25, -POOL - 0.25), (POOL + 0.25, 0.25, POOL + 0.25), rim, mode="empty")
    g.box((-POOL, -0.75, -POOL), (POOL, 0.25, POOL), 0)
    g.box((-POOL, -0.75, -POOL), (POOL, WATER, POOL), g.col("#2f9fd8", "water", flow=(0.04, 0.03)))

    _start(w)
    for i in range(4):  # discs
        x, z = -9.75 + 3.25 * i, 13.5 if i % 2 else 15.5
        _disc(w, x, z, 1.0, (RED, YELLOW, GREEN, PURPLE)[i])
    _float(w, 1.75, 12.5, 6.0, 16.5, 1.0, BLUE)
    _beam(w)
    _float(w, 12.5, 11.5, 18.0, 17.0, 1.0, GREEN)
    _lava(w)
    _float(w, 12.0, -16.75, 18.0, -4.5, 1.0, PURPLE)
    for z, c in ((-6.75, YELLOW), (-9.0, RED), (-11.25, YELLOW)):  # hurdles
        g.box((12.25, 1.0, z), (17.75, 1.75, z + 0.25), stripes([g.col(c), g.col(WHITE)], width=2, axis="x"))
    _spikes(w)
    _float(w, -6.0, -16.75, -0.5, -11.75, 1.0, ORANGE)
    for i, (x, z, y) in enumerate(((-8.25, -13.5, 1.5), (-10.75, -12.0, 2.0), (-11.75, -9.25, 2.5), (-10.75, -6.5, 3.0),
                                   (-8.25, -4.75, 3.5))):
        _pad(w, x, y, z, (GREEN, BLUE, PURPLE, RED, YELLOW)[i])
    _tower(w)
    _duck(w, 6.0, 5.5)
    _ring(w, -13.0, 5.0, RED)
    _ring(w, 7.5, -6.0, BLUE)
    _ring(w, -15.5, -15.5, GREEN)
    _side(w)

    s = w.finish()
    s.spawn("start", "Start", (-15.5, 1.0, 15.75), 270)
    s.piece("hazard", "water", (0, -0.75, 0), look="hidden", width=39, depth=39, height=0.5)
    s.piece("checkpoint", "check1", (3.75, 1.0, 14.5), colour=ORANGE)
    s.piece("checkpoint", "check2", (15.25, 1.0, 14.25), colour=ORANGE)
    s.piece("checkpoint", "check3", (15.0, 1.0, -13.5), colour=ORANGE)
    s.piece("checkpoint", "check4", (-3.25, 1.0, -14.25), colour=ORANGE)
    s.piece("hazard", "lava", (15.25, 0.5, 3.25), look="lava", width=5, depth=14, height=0.375)
    for i, (x, z, wide, deep) in enumerate(((10.0, -13.25, 1.0, 2.0), (7.5, -15.25, 1.0, 2.0), (2.75, -14.25, 1.0, 1.0)), 1):
        s.piece("hazard", f"spikes{i}", (x, 1.0, z), look="spikes", width=wide, depth=deep, height=0.5)
    s.piece("pickup", "finish", (0.0, 7.0, -1.0), look="star", respawn=0, colour="#ffd84a")
    s.piece("round_board", "scores", (-18.0, 1.0, 13.0), 60)
    s.piece("sign_board", "welcome", (-14.5, 1.0, 12.25), 0, text="Follow the floats to the star on the tower!",
            colour=BLUE, size="small")
    s.piece("portal", "home", (-18.25, 1.0, 16.5), 90, address="../plaza", title="Back to the plaza", frame="ring",
            surface="shimmer")
    s.game = {
        "title": "Obstacle run",
        "round": {"seconds": 300, "players": 1, "wait": 5},
        "win": {"by": "first", "target": 1},
        "keep_wins": True,
        "rules": [
            {"when": {"on": "round_start"}, "then": [{"do": "toast", "text": "Go! First to the star wins."}]},
            {"when": {"on": "touch", "piece": "check4"}, "if": [{"is": "round_on"}],
             "then": [{"do": "toast", "who": "player", "text": "Last checkpoint. Climb!"}]},
        ],
    }
    s.view("card", (-20, 15, 24), (0.5, 0.5, -0.5), fov=50)
    s.view("start", (-16.5, 3.0, 17.0), (-7, 1.4, 13.0))
    s.view("lava", (15.5, 4.0, 14.5), (14.5, 1.0, 0))
    s.view("spikes", (15.5, 3.5, -16.5), (0, 1.5, -12))
    s.view("tower", (-12.0, 4.5, -13.5), (-1, 4.0, -2))
    w.camera((0, 1, 0), -35, -42, 44)
    return s, manifest(ABOUT["title"], "An obstacle course over a pool", horizon="trees",
                       sky_colors={"top": "#5aa9f0", "horizon": "#d4edf8", "ground": "#e2d3b4"},
                       sun={"yaw": 35, "elevation": 54, "color": "#fff3dc", "energy": 1.35})


def _float(w: World, x0: float, z0: float, x1: float, z1: float, top: float, colour: str) -> None:
    """A platform on the water: a soft coloured edge round a white top, on
    dark floats."""
    g = w.g
    edge, white = g.col(colour), checker(g.col(WHITE), g.col("#e9eef2"), size=4)
    g.box((x0, top - 0.5, z0), (x1, top, z1), edge)
    g.box((x0 + 0.5, top - 0.25, z0 + 0.5), (x1 - 0.5, top, z1 - 0.5), white)
    dark = g.col("#394250")
    for x in (x0 + 0.5, x1 - 1.0):
        for z in (z0 + 0.5, z1 - 1.0):
            g.box((x, -0.75, z), (x + 0.5, top - 0.5, z + 0.5), dark)


def _disc(w: World, x: float, z: float, r: float, colour: str) -> None:
    g = w.g
    g.cylinder((x, 0.75, z), r + 0.25, 0.25, g.col(colour))
    g.cylinder((x, 0.75, z), r - 0.375, 0.25, g.col(WHITE))
    g.cylinder((x, -0.75, z), 0.4, 1.5, g.col("#394250"))


def _pad(w: World, x: float, y: float, z: float, colour: str) -> None:
    g = w.g
    x, z = round(x * 4) / 4, round(z * 4) / 4
    g.box((x - 1, y - 0.25, z - 1), (x + 1, y, z + 1), g.col(colour))
    g.box((x - 0.5, y - 0.25, z - 0.5), (x + 0.5, y, z + 0.5), g.col(WHITE))
    g.box((x - 0.25, -0.75, z - 0.25), (x + 0.25, y - 0.25, z + 0.25),
          stripes([g.col(colour), g.col(WHITE)], width=2, axis="y"))


def _start(w: World) -> None:
    g = w.g
    _float(w, -19.25, 11.25, -12.0, 18.0, 1.0, RED)
    for z in (12.0, 17.0):  # the arch
        g.box((-12.75, 1.0, z), (-12.25, 4.0, z + 0.5), stripes([g.col(RED), g.col(WHITE)], width=2, axis="y"))
    g.box((-12.75, 4.0, 11.5), (-12.25, 5.0, 18.0), g.col(BLUE))
    g.box((-12.75, 5.0, 12.0), (-12.25, 5.25, 17.5), g.col(YELLOW))
    d = w.d
    for side in (-12.875, -12.25):  # a chequered band
        d.box((side, 4.25, 11.75), (side + 0.125, 4.75, 17.75), checker(d.col("#20242c"), d.col(WHITE), size=2))
    g.box((-13.0, 0.75, 11.75), (-12.5, 1.0, 17.5), checker(g.col("#20242c"), g.col(WHITE), size=1))


def _beam(w: World) -> None:
    g = w.g
    wood = stripes([g.col(YELLOW), g.col(ORANGE)], width=4, axis="x")
    g.box((6.0, 0.75, 13.5), (9.25, 1.0, 14.0), wood)
    g.box((8.75, 0.75, 13.5), (9.25, 1.0, 15.5), wood)
    g.box((8.75, 0.75, 15.0), (12.5, 1.0, 15.5), wood)
    for x, z in ((7.5, 13.5), (8.75, 15.0), (11.0, 15.0)):
        g.box((x, -0.75, z), (x + 0.5, 0.75, z + 0.5), g.col("#394250"))


def _lava(w: World) -> None:
    """A trough of lava with rocks to hop across."""
    g = w.g
    wall = noise(g.cols("#5b5560", "#665f6b", "#524c57"), seed=41)
    g.box((12.25, -0.75, -4.5), (18.25, 1.0, 11.5), wall)
    g.box((12.75, 0.5, -3.75), (17.75, 1.0, 10.25), 0)
    rock = noise(g.cols("#8b8390", "#7c7481"), seed=42)
    for x, z, y in ((14.0, 8.5, 1.0), (16.25, 6.25, 1.25), (14.25, 4.0, 1.5), (16.0, 1.5, 1.25), (14.25, -0.75, 1.5),
                    (15.75, -2.75, 1.25)):
        g.box((x - 0.75, 0.5, z - 0.5), (x + 0.75, y, z + 0.5), rock)
        g.box((x - 0.5, 0.5, z - 0.75), (x + 0.5, y, z + 0.75), rock)


def _spikes(w: World) -> None:
    """A walkway to the west with a gap in the middle and spikes to weave past."""
    g = w.g
    floor = stripes([g.col("#dfe5ea"), g.col("#cdd6de")], width=2, axis="x")
    for x0, x1 in ((5.5, 12.0), (1.5, 4.0)):
        g.box((x0, 0.5, -16.25), (x1, 1.0, -12.25), g.col(BLUE))
        g.box((x0, 0.75, -16.0), (x1, 1.0, -12.5), floor)
        mid = round((x0 + x1) * 2) / 4
        g.box((mid - 0.25, -0.75, -14.5), (mid + 0.25, 0.5, -14.0), g.col("#394250"))


def _tower(w: World) -> None:
    """Four round floors of a cake, each a jump above the last, with a flag."""
    g, d = w.g, w.d
    cx, cz = 0.0, -1.0
    for r, y0, y1, c in ((6.0, -0.75, 4.0, RED), (4.5, 4.0, 4.75, YELLOW), (3.25, 4.75, 5.5, GREEN), (2.0, 5.5, 6.25, BLUE)):
        g.cylinder((cx, y0, cz), r, y1 - y0, g.col(c))
        g.ring((cx, y1 - 0.25, cz), r - 0.5, r + 0.25, 0.25, g.col(WHITE))
        g.cylinder((cx, y1 - 0.25, cz), r - 0.5, 0.25, g.col("#ffe9a8" if c == YELLOW else WHITE))
    for y in (0.5, 1.75, 3.0):  # stripes round the foot
        g.ring((cx, y, cz), 5.5, 6.05, 0.5, g.col(WHITE))
    for i in range(12):  # lights under the first floor's edge
        a = i * math.pi / 6
        d.box((cx + 6.1 * math.cos(a) - 0.125, 3.5, cz + 6.1 * math.sin(a) - 0.125),
              (cx + 6.1 * math.cos(a) + 0.125, 3.75, cz + 6.1 * math.sin(a) + 0.125), d.glow("#fff0b8"))
    for sx in (-1.5, 1.25):  # a gate over the star
        g.box((cx + sx, 6.25, cz - 0.25), (cx + sx + 0.25, 9.0, cz), g.col(WHITE))
    g.box((cx - 1.5, 9.0, cz - 0.25), (cx + 1.5, 9.25, cz), g.col(PURPLE))
    g.box((cx - 0.25, 9.25, cz - 0.25), (cx, 10.75, cz), g.col("#d9dde3"))
    for i in range(5):
        g.box((cx + 0.25 * i, 9.75, cz - 0.25), (cx + 0.25 * i + 0.25, 10.75 - 0.125 * i, cz), g.col(RED))


def _duck(w: World, x: float, z: float) -> None:
    """A rubber duck, larger than anybody in the pool."""
    g = w.g
    y, yellow, bill = g.col("#ffd23c"), g.col("#ffe06a"), g.col("#f58a2c")
    g.ellipsoid((x, 0.75, z), (2.4, 1.5, 1.8), y)
    g.ellipsoid((x + 2.1, 1.7, z), (0.9, 0.7, 0.8), y)
    g.ellipsoid((x - 1.2, 3.0, z), (1.35, 1.3, 1.25), y)
    g.box((x - 3.25, 2.5, z - 0.5), (x - 2.25, 3.0, z + 0.5), bill)
    for s in (-1, 1):
        g.ellipsoid((x + 0.4, 1.4, z + s * 1.7), (1.2, 0.7, 0.4), yellow)
        a, b = sorted((z + s * 0.75, z + s * 1.0))
        g.box((x - 2.25, 3.25, a), (x - 1.75, 3.75, b), g.col("#22262e"))


def _ring(w: World, x: float, z: float, colour: str) -> None:
    """A swimming ring adrift."""
    g = w.g
    g.ring((x, -0.25, z), 0.75, 1.5, 0.5, g.col(colour))
    for dx, dz in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        g.box((x + dx * 1.125 - 0.375, -0.25, z + dz * 1.125 - 0.375), (x + dx * 1.125 + 0.375, 0.25, z + dz * 1.125 + 0.375),
              g.col(WHITE), mode="replace")


def _side(w: World) -> None:
    """The poolside: parasols, chairs and palms on the deck."""
    g = w.g
    pole = g.col("#e9e4da")
    for x, z, c in ((-9, 20.75, RED), (3, 20.75, YELLOW), (13, 20.75, BLUE), (20.75, 8, GREEN), (20.75, -8, RED),
                    (-20.75, 0, BLUE), (-20.75, -11, YELLOW), (-7, -20.75, GREEN), (7, -20.75, PURPLE)):
        g.box((x - 0.125, 0, z - 0.125), (x + 0.125, 2.5, z + 0.125), pole)
        shade = stripes([g.col(c), g.col(WHITE)], width=2, axis="x" if abs(z) > 20 else "z")
        for i, r in enumerate((1.25, 1.0, 0.5)):
            g.box((x - r, 2.25 + 0.25 * i, z - r), (x + r, 2.5 + 0.25 * i, z + r), shade)
    for x, z, t in ((-11, 20.75, 0), (1, 20.75, 0), (15, 20.75, 0), (20.75, 6, 3), (20.75, -6, 3), (-20.75, 2.25, 1),
                    (-20.75, -9, 1), (-5, -20.75, 2), (9, -20.75, 2)):
        w.stamp("deck_chair", x, 0, z, t)
    for x, z in ((-20.75, 20.5), (20.5, 20.5), (20.5, -20.5), (-20.5, -20.5)):
        w.stamp("palm", x, 0, z)
