"""Quiz night: a small theatre under the stars, with a curtained stage, rows of
red seats, tables at the front and a host who explains it all."""

from __future__ import annotations

from starters.furniture import chair, round_table
from starters.kit import World, manifest
from voxel import checker, planks, stripes

ABOUT = {
    "title": "Quiz night",
    "line": "Questions on the big screen",
    "about": "A little theatre for a quiz with friends. Everybody answers on the big screen, and there is a point for "
             "each right answer. Write your own questions and you are the quizmaster.",
    "kind": "game",
    "players": [1, 32],
    "yours": [
        {"text": "Write your own questions", "piece": "quiz"},
        {"text": "Give the host something to say", "piece": "host"},
        {"text": "Change the name over the stage", "piece": "name"},
    ],
}

HX, HZ = 12.0, 11.0
QUESTIONS = [
    {"q": "Which planet is the largest?", "answers": ["Jupiter", "Saturn", "Earth", "Mars"], "correct": 0},
    {"q": "How many hearts does an octopus have?", "answers": ["One", "Two", "Three", "Eight"], "correct": 2},
    {"q": "What do bees make?", "answers": ["Silk", "Honey", "Butter"], "correct": 1},
    {"q": "Which is the tallest animal?", "answers": ["Elephant", "Ostrich", "Giraffe", "Camel"], "correct": 2},
    {"q": "How many sides does a hexagon have?", "answers": ["Five", "Six", "Eight"], "correct": 1},
]


def make():
    w = World(HX, HZ, top=7.5, bottom=-0.5, detail_top=6.75)
    g, d = w.g, w.d
    carpet = checker(*g.cols("#6b2538", "#742a3f"), size=3)
    wall = stripes(g.cols("#3b2a52", "#433060"), width=3, axis="x")
    wall_z = stripes(g.cols("#3b2a52", "#433060"), width=3, axis="z")
    wood = planks(g.cols("#8a5a3a", "#7c5033", "#966542"), width=2, length=9, axis="x", seed=51)
    dark, gold = g.col("#4a2f22"), g.col("#d9a93f")
    g.box((-HX, -0.5, -HZ), (HX, 0.0, HZ), carpet)

    # The walls: wainscot, a gold rail, a crown. The front has the doors.
    for x0, z0, x1, z1, p in ((-HX, -HZ, HX, -HZ + 0.5, wall), (-HX, -HZ, -HX + 0.5, HZ, wall_z),
                              (HX - 0.5, -HZ, HX, HZ, wall_z), (-HX, HZ - 0.5, -1.75, HZ, wall), (1.75, HZ - 0.5, HX, HZ, wall)):
        g.box((x0, 0, z0), (x1, 5.5, z1), p)
        g.box((x0, 0, z0), (x1, 1.0, z1), dark)
        g.box((x0, 1.0, z0), (x1, 1.25, z1), gold)
        g.box((x0, 5.5, z0), (x1, 5.75, z1), gold)
    g.box((-1.75, 3.0, HZ - 0.5), (1.75, 5.5, HZ), wall)
    g.box((-1.75, 5.5, HZ - 0.5), (1.75, 5.75, HZ), gold)
    for x in (-2.0, 1.75):
        g.box((x, 0, HZ - 0.75), (x + 0.25, 3.0, HZ - 0.5), gold)
    g.box((-2.0, 3.0, HZ - 0.75), (2.0, 3.25, HZ - 0.5), gold)

    _stage(w, wood)
    _seats(w)
    _tables(w)
    _lights(w)

    # Posters and wall lamps along the sides.
    s = w.finish()
    s.spawn("start", "Doors", (0, 0, 9.0))
    s.piece("quiz_board", "quiz", (0, 0.75, -7.5), title="Quiz night", questions=QUESTIONS, seconds=20,
            size="large")
    s.piece("block_letters", "name", (0, 5.5, -4.0), text="QUIZ NIGHT", colour="#ffd25a", size="medium")
    s.piece("npc", "host", (-4.25, 0.75, -5.75), 170, title="Quinn", look="builtin:bo", lines=[
        "Good evening! Take a seat anywhere you like.", "Press Start on the big screen when everybody is ready.",
        "There is a point for every right answer, and no shame in guessing."])
    s.piece("portal", "home", (9.25, 0, 9.0), 180, address="../plaza", title="Back to the plaza", frame="door",
            surface="stars", colour="#ffc861")
    for i, (image, z) in enumerate((("aurora", -1.5), ("city", 2.0), ("balloons", 5.5)), 1):
        s.piece("picture", f"poster{i}", (-HX + 0.5, 0, z), 90, image=f"builtin:{image}", size=1.75, height=1.5, frame="gold",
                lit=True)
        s.piece("picture", f"poster{i + 3}", (HX - 0.5, 0, z), 270,
                image=f"builtin:{('sunset', 'waves', 'flower')[i - 1]}", size=1.75, height=1.5, frame="gold", lit=True)
    s.view("card", (7.0, 3.5, 2.6), (-1.6, 2.9, -7.0), fov=76)
    s.view("start", (0, 2.4, 10.0), (0, 1.9, -5))
    s.view("stage", (4.0, 2.4, 0.5), (-1.0, 2.4, -8))
    s.view("back", (-8, 4.5, -8), (4, 0.5, 6))
    w.camera((0, 1, -1), 25, -45, 26)
    return s, manifest(ABOUT["title"], "A theatre for a quiz with friends", preset="night", horizon="city",
                       sky_colors={"top": "#0c1230", "horizon": "#33305e", "ground": "#1a1628"},
                       ambient={"color": "#b8a8e0", "energy": 0.55},
                       sun={"yaw": 30, "elevation": 55, "color": "#a9b6ff", "energy": 0.35})


def _stage(w: World, wood) -> None:
    g, d = w.g, w.d
    gold, red = g.col("#d9a93f"), stripes(g.cols("#b3233a", "#8f1a2e"), width=1, axis="x")
    g.box((-8.5, 0, -HZ + 0.5), (8.5, 0.75, -4.0), wood)
    g.box((-8.5, 0.5, -4.0), (8.5, 0.75, -3.75), gold)
    g.box((-8.5, 0, -4.0), (8.5, 0.5, -3.75), g.col("#5c2030"))
    for sx in (-1, 1):  # steps up at both ends
        for i in range(2):
            a, b = sorted((sx * 6.0, sx * 8.0))
            g.box((a, 0, -3.75), (b, 0.5 - 0.25 * i, -3.25 + 0.5 * i), wood)
    # The back curtain, folded: every other fold a cube further out.
    for i in range(68):
        x = -8.5 + 0.25 * i
        z = -HZ + (0.75 if i % 4 < 2 else 1.0)
        g.box((x, 0.75, -HZ + 0.5), (x + 0.25, 6.25, z), g.cols("#a81f36", "#861729")[i % 4 // 2])
    # The arch over the stage, and the front curtains drawn to the sides.
    for sx in (-1, 1):
        a, b = sorted((sx * 8.5, sx * 9.25))
        g.box((a, 0, -4.75), (b, 6.75, -4.0), gold)
        for i in range(8):
            x0, x1 = sorted((sx * (8.5 - 0.25 * i), sx * (8.25 - 0.25 * i)))
            bottom = 0.75 if i < 5 else 3.25 + 0.75 * (i - 5)
            tie = i in (3, 4)
            depth = 0.5 if i % 4 < 2 else 0.25
            g.box((x0, bottom, -5.0), (x1, 6.25, -5.0 + depth), red)
            if tie:
                g.box((x0, 1.75, -5.0), (x1, 2.0, -5.0 + depth), gold)
    g.box((-9.25, 5.5, -4.75), (9.25, 6.75, -4.25), g.col("#5a1c38"))
    g.box((-9.25, 6.75, -4.75), (9.25, 7.0, -4.0), gold)
    g.box((-9.25, 5.25, -4.75), (9.25, 5.5, -4.25), gold)
    for i in range(33):  # bulbs along the arch
        x = -8.0 + 0.5 * i
        d.box((x - 0.0625, 5.25, -4.25), (x + 0.0625, 5.375, -4.125), d.glow("#ffc65a", 1.8))
    for i in range(13):  # footlights
        x = -4.5 + 0.75 * i
        d.box((x - 0.125, 0.75, -4.125), (x + 0.125, 0.875, -4.0), d.glow("#ffc65a", 1.8))
    w.stamp("potted_plant", 7.0, 0.75, -9.0)
    w.stamp("potted_plant", -7.0, 0.75, -9.0)


def _seats(w: World) -> None:
    """Three rows of theatre seats, each a step higher, with an aisle."""
    g = w.g
    step, trim = g.col("#54192b"), g.col("#d9a93f")
    seat, back = g.col("#c22f45"), g.col("#a8253a")
    for row in range(3):
        z, y = 3.0 + 1.75 * row, 0.25 * (row + 1)
        for x0, x1 in ((-9.0, -1.25), (1.25, 9.0)):
            g.box((x0, 0, z), (x1, y, z + (1.75 if row < 2 else 2.0)), step)
            g.box((x0, y - 0.25, z), (x1, y, z + 0.25), trim)
            for i in range(6):
                x = x0 + 0.5 + 1.25 * i if x0 < 0 else x1 - 0.5 - 1.25 * i - 0.75
                g.box((x, y, z + 0.75), (x + 0.75, y + 0.5, z + 1.25), seat)
                g.box((x, y, z + 1.25), (x + 0.75, y + 1.25, z + 1.5), back)
                w.seat(x + 0.375, y + 0.5, z + 0.95, 0, y)


def _tables(w: World) -> None:
    """Two round tables with lamps by the stage."""
    d = w.d
    for x in (-5.0, 5.0):
        top = round_table(w, x, 0.0, 1.0, "#efe6d6", "#5a3826")
        d.ring((x, top - 0.25, 0.0), 0.85, 1.0, 0.125, d.col("#efe6d6"))
        d.cylinder((x, top, 0.0), 0.15, 0.25, d.col("#d9a93f"))
        d.cylinder((x, top + 0.25, 0.0), 0.26, 0.25, d.glow("#ffd9a0", light={"energy": 1.2, "range": 5.0}))
        for dx, dz, yaw in ((-1.5, 0, 270), (1.5, 0, 90), (0, 1.5, 0)):
            chair(w, x + dx, dz, yaw, "#c22f45", "#7a4a2e")


def _lights(w: World) -> None:
    """A truss with spotlights over the front rows, and strings of bulbs."""
    g, d = w.g, w.d
    iron = g.col("#2b2f3a")
    g.box((-HX + 0.5, 6.0, 1.0), (HX - 0.5, 6.25, 1.25), iron)
    g.box((-HX + 0.5, 6.5, 1.0), (HX - 0.5, 6.75, 1.25), iron)
    for i in range(24):
        g.box((-HX + 0.5 + i, 6.25, 1.0), (-HX + 0.75 + i, 6.5, 1.25), iron)
    for sx in (-HX, HX - 0.5):
        g.box((sx, 5.75, 1.0), (sx + 0.5, 6.75, 1.25), iron)
    for x, c in ((-7, "#ff9a5a"), (-3.5, "#ffe2a8"), (0, "#ffe2a8"), (3.5, "#ffe2a8"), (7, "#8f9bff")):
        g.box((x - 0.25, 5.25, 0.75), (x + 0.25, 6.0, 1.5), iron)
        g.box((x - 0.25, 5.25, 0.5), (x + 0.25, 5.75, 0.75),
              g.glow(c, light={"energy": 1.6, "range": 11.0}) if x in (-3.5, 3.5) else g.glow(c))
    for z in (3.0, 6.0, 9.0):  # bulbs across the hall, hanging in curves
        for i in range(0, 91):
            x = -11.25 + 0.25 * i
            sag = 1.0 - ((i % 30) - 15) ** 2 / 225
            y = 5.5 - 0.75 * sag
            y = round(y * 8) / 8
            d.box((x, y, z), (x + 0.25, y + 0.125, z + 0.125), d.col("#2b2f3a"))
            if i % 5 == 2:
                d.box((x, y - 0.25, z), (x + 0.125, y, z + 0.125),
                      d.glow(("#ffc24d", "#ff6f6f", "#6fb8ff")[i // 5 % 3], 1.6))
