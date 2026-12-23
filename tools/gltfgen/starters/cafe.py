"""Cafe: a corner cafe with a brick bar, a reading corner by the fire, window
tables and a terrace under parasols and string lights."""

from __future__ import annotations

from starters.furniture import chair, cup, hanging_lamp, round_table, shelf, sofa
from starters.kit import World, blobs, courses, manifest
from voxel import checker, noise, planks, stripes

ABOUT = {
    "title": "Café",
    "line": "Tables, a bar and a jukebox",
    "about": "A warm café with a bar, a fire to read by and a terrace in the sun. Somewhere to meet, talk and put on a tune.",
    "kind": "place",
    "players": [1, 32],
    "yours": [
        {"text": "Write your own menu", "piece": "menu"},
        {"text": "Hang your own pictures", "piece": "picture1"},
        {"text": "Give the barista a name and a story", "piece": "barista"},
    ],
}

HX, HZ = 12.0, 11.0
W0, W1, N, S = -9.0, 9.0, -9.0, 2.0  # the walls' outsides
TALL = 3.75
WOOD, DARK, CREAM, SAGE, RUST = "#a9774c", "#5d4030", "#f3ead9", "#8fae8b", "#c4623c"


def make():
    w = World(HX, HZ, top=6.5, bottom=-0.25, detail_top=5.5)
    _ground(w)
    _walls(w)
    _bar(w)
    _fireside(w)
    _tables(w)
    _terrace(w)

    s = w.finish()
    s.spawn("start", "Street", (0, 0, 8.5))
    s.piece("sign_board", "menu", (-3.5, 1.0, N + 0.55), 0, text="Coffee 2 · Tea 2 · Cocoa 3\nCarrot cake 4", colour=DARK,
            size="medium", mount="wall")
    s.piece("npc", "barista", (-3.0, 0, -7.6), 180, title="Milo", look="builtin:bo", lines=[
        "Morning! What can I get you?", "The carrot cake came out of the oven ten minutes ago.",
        "Sit anywhere you like. The fire is nicest when it rains."])
    s.piece("button", "jukebox", (8.0, 0, -7.5), 270, prompt="Play a tune", colour=RUST,
            press=[{"do": "sound", "sound": "tune"}])
    s.piece("picture", "picture1", (W0 + 0.5, 0, 0.5), 90, image="builtin:flower", size=1.25, height=1.25, frame="wood")
    s.piece("picture", "picture2", (W1 - 0.5, 0, -4.75), 270, image="builtin:hills", size=2.0, height=1.5, frame="wood")
    s.piece("picture", "picture3", (W1 - 0.5, 0, -1.75), 270, image="builtin:balloons", size=1.25, height=1.5, frame="wood")
    s.piece("block_letters", "name", (0, 3.0, 3.5), text="CAFE", colour=CREAM, size="medium")
    s.piece("portal", "home", (10.5, 0, 8.5), 225, address="../plaza", title="Back to the plaza", frame="door",
            surface="shimmer", colour=SAGE)
    s.view("card", (2.6, 2.0, -0.9), (-5.0, 1.15, -7.0), fov=64)
    s.view("start", (1.0, 2.0, 10.4), (-0.5, 1.9, 0))
    s.view("bar", (2.5, 2.0, -0.5), (-4.5, 1.2, -8))
    s.view("fire", (-1.5, 2.2, -4.5), (-8.5, 0.8, -1.0))
    s.view("tables", (-1.5, 2.2, -5.5), (7.5, 0.8, -1.5))
    w.camera((0, 0.5, -1), 35, -45, 28)
    return s, manifest(ABOUT["title"], "A café with a bar, a fire and a terrace", horizon="trees",
                       sky_colors={"top": "#7cb8ec", "horizon": "#ffeeda", "ground": "#b9b2a4"},
                       sun={"yaw": 35, "elevation": 46, "color": "#ffedcc", "energy": 1.1},
                       ambient={"color": "#fff0dc", "energy": 0.8})


def _ground(w: World) -> None:
    g = w.g
    paving = checker(*g.cols("#b9ab97", "#afa18c"), size=3)
    g.box((-HX, -0.25, -HZ), (HX, 0, HZ), paving)
    g.box((-HX, -0.25, 9.75), (HX, 0, HZ), g.col("#8f8676"))
    grass = blobs(g.cols("#7fb560", "#88bf69"), 5, seed=81)
    g.box((-HX, -0.25, -HZ), (HX, 0, N), grass)
    g.box((-HX, -0.25, N), (W0, 0, S), grass)
    g.box((W1, -0.25, N), (HX, 0, S), grass)
    g.box((W0, -0.25, N), (W1, 0, S), planks(g.cols(WOOD, "#9d6d44", "#b38255"), width=1, length=9, axis="x", seed=82))
    g.box((W0 + 0.5, -0.25, N + 0.5), (2.0, 0, -5.5), checker(*g.cols("#f1e9db", "#50655a"), size=2))


def _walls(w: World) -> None:
    g, d = w.g, w.d
    brick = courses(g.cols("#b8694a", "#ad5f42", "#c27553", "#b3644a"), 2, seed=88)
    plaster, sage, wood = g.col(CREAM), stripes(g.cols(SAGE, "#87a683"), width=2, axis="z"), g.col(DARK)
    sage_x = stripes(g.cols(SAGE, "#87a683"), width=2, axis="x")
    g.box((W0, 0, N), (W1, TALL, N + 0.5), brick)
    for x in (W0, W1 - 0.5):
        g.box((x, 0, N), (x + 0.5, TALL, S), plaster)
        g.box((x, 0, N), (x + 0.5, 1.0, S), sage)
        g.box((x, 1.0, N), (x + 0.5, 1.25, S), wood)
    g.box((W0, 0, S - 0.5), (W1, TALL, S), plaster)
    g.box((W0, 0, S - 0.5), (W1, 0.75, S), sage_x)
    for x0, x1 in ((-8.0, -5.25), (-4.75, -2.0), (2.0, 4.75), (5.25, 8.0)):  # the shop windows
        g.box((x0, 0.75, S - 0.5), (x1, 3.0, S), 0)
        for a, b, y0, y1 in ((x0, x0 + 0.125, 0.75, 3.0), (x1 - 0.125, x1, 0.75, 3.0), (x0, x1, 0.75, 0.875),
                             (x0, x1, 2.875, 3.0), ((x0 + x1) / 2 - 0.0625, (x0 + x1) / 2 + 0.0625, 0.75, 3.0), (x0, x1, 2.25, 2.375)):
            d.box((a, y0, S - 0.375), (b, y1, S - 0.125), d.col(DARK))
    g.box((-1.0, 0, S - 0.5), (1.0, 2.75, S), 0)  # the way in, its doors folded back
    for sx in (-1.0, 0.875):
        d.box((sx, 0, S), (sx + 0.125, 2.75, S + 1.0), d.col("#c4623c"))
        d.box((sx, 1.0, S + 0.25), (sx + 0.125, 2.5, S + 0.75), d.col("#cfe3ea"))
    d.box((-1.125, 0, S - 0.5), (-1.0, 2.875, S), d.col(DARK))
    d.box((1.0, 0, S - 0.5), (1.125, 2.875, S), d.col(DARK))
    d.box((-1.125, 2.75, S - 0.5), (1.125, 2.875, S), d.col(DARK))
    g.box((W0, 1.25, -7.0), (W0 + 0.5, 3.0, -4.5), 0)  # a window on the left, over the bar's end
    d.box((W0 + 0.125, 1.25, -7.0), (W0 + 0.25, 3.0, -4.5), d.col(DARK))
    d.box((W0 + 0.125, 1.375, -6.875), (W0 + 0.25, 2.875, -5.8125), 0)
    d.box((W0 + 0.125, 1.375, -5.6875), (W0 + 0.25, 2.875, -4.625), 0)
    # A crown, and beams across: the roof is left off, so the sun and the
    # builder can both come in.
    for x0, z0, x1, z1 in ((W0 - 0.25, N - 0.25, W1 + 0.25, N + 0.5), (W0 - 0.25, S - 0.5, W1 + 0.25, S + 0.25),
                           (W0 - 0.25, N, W0 + 0.5, S), (W1 - 0.5, N, W1 + 0.25, S)):
        g.box((x0, TALL, z0), (x1, TALL + 0.25, z1), wood)
    for x in (-6.0, -2.0, 2.0, 6.0):
        g.box((x - 0.125, TALL, N + 0.5), (x + 0.125, TALL + 0.25, S - 0.5), wood)
    # The awning over the front.
    canvas = stripes(g.cols(RUST, CREAM), width=3, axis="x")
    for i in range(6):
        y = 3.5 - 0.25 * (i // 2)
        g.box((W0 + 0.25, y - 0.25, S + 0.25 * i), (W1 - 0.25, y, S + 0.25 * i + 0.25), canvas)
    g.box((W0 + 0.25, 2.5, S + 1.5), (W1 - 0.25, 3.0, S + 1.75), canvas)
    g.box((-2.75, 2.75, S + 1.5), (2.75, 4.25, S + 1.75), g.col(DARK))


def _bar(w: World) -> None:
    g, d = w.g, w.d
    front, top = stripes(g.cols("#5d7a68", "#557160"), width=2, axis="x"), g.col("#dcc7a4")
    g.box((-7.0, 0, -6.25), (1.0, 1.0, -5.5), front)
    g.box((-7.0, 0, -8.5), (-6.25, 1.0, -5.5), front)
    g.box((-7.25, 1.0, -6.5), (1.25, 1.25, -5.25), top)
    g.box((-7.25, 1.0, -8.5), (-6.0, 1.25, -5.25), top)
    g.box((-7.0, 0, -5.5), (1.0, 0.25, -5.25), g.col("#3f4a44"))
    g.box((-5.0, 0, N + 0.5), (1.5, 1.0, N + 1.0), g.col(DARK))  # the back counter
    g.box((-5.0, 1.0, N + 0.5), (1.5, 1.25, N + 1.125), top)
    # The espresso machine, with its cups warming on top.
    x, z = -0.5, N + 0.5
    steel, black = d.col("#c9d0d6"), d.col("#2c3036")
    d.box((x - 0.75, 1.25, z), (x + 0.75, 1.5, z + 0.625), black)
    d.box((x - 0.75, 1.5, z), (x + 0.75, 2.125, z + 0.375), steel)
    d.box((x - 0.75, 1.875, z + 0.375), (x + 0.75, 2.125, z + 0.625), d.col(RUST))
    for i in range(4):
        cup(w, x - 0.625 + 0.375 * i, 2.125, z + 0.125)
    for a in (-0.375, 0.25):
        d.box((x + a, 1.75, z + 0.375), (x + a + 0.125, 1.875, z + 0.5), black)
    d.box((x + 0.5, 1.625, z + 0.375), (x + 0.625, 1.75, z + 0.5), d.glow("#7dff9a", 1.5))
    # Shelves of jars and bottles, on both sides of the menu.
    jars = ("#d98e4a", "#7fa77b", "#c4623c", "#e8c86a", "#6f8fb0", "#b4627c")
    for x0, x1 in ((-8.25, -5.0), (-1.75, 1.75)):
        for k, y in enumerate((2.375 if x0 > -5 else 1.75, 3.0 if x0 > -5 else 2.5)):
            shelf(w, x0, y, N + 0.5, x1, N + 0.875, DARK)
            n = int((x1 - x0) / 0.375)
            for i in range(n):
                if (i * 7 + k * 3) % 5 == 0:
                    continue
                a, tall = x0 + 0.125 + 0.375 * i, (0.375, 0.25, 0.5)[(i + k) % 3]
                d.box((a, y + 0.125, N + 0.5), (a + 0.25, y + 0.125 + tall, N + 0.75), d.col(jars[(i * 5 + k) % 6]))
                d.box((a, y + 0.125 + tall, N + 0.5), (a + 0.25, y + 0.25 + tall, N + 0.75), d.col("#e9dcc3"))
    # On the bar: cakes under a glass-fronted case, the till and a plant.
    x = -5.0
    d.box((x, 1.25, -6.375), (x + 2.0, 1.375, -5.5), d.col(DARK))
    for i, c in enumerate(("#e08a3c", "#f0d9e0", "#7a4a2e", "#f3e3b0")):
        d.cylinder((x + 0.25 + 0.5 * i, 1.375, -5.9375), 0.2, 0.25, d.col(c))
        d.box((x + 0.1875 + 0.5 * i, 1.625, -6.0), (x + 0.3125 + 0.5 * i, 1.75, -5.875), d.col("#d23c3c"))
    for a in (x, x + 1.875):
        d.box((a, 1.375, -5.625), (a + 0.125, 1.875, -5.5), d.col("#c9d0d6"))
        d.box((a, 1.375, -6.375), (a + 0.125, 1.875, -6.25), d.col("#c9d0d6"))
    d.box((x, 1.875, -6.375), (x + 2.0, 2.0, -5.5), d.col("#d9e6ea"))
    d.box((-0.75, 1.25, -6.25), (-0.125, 1.5, -5.75), black)
    d.box((-0.75, 1.5, -6.0), (-0.125, 1.875, -5.875), black)
    d.box((-0.625, 1.625, -6.125), (-0.25, 1.8125, -6.0), d.glow("#9fe0ff", 1.2))
    d.box((0.25, 1.25, -6.125), (0.5, 1.5, -5.875), d.col("#e9e2d4"))
    d.ellipsoid((0.375, 1.75, -6.0), (0.3, 0.3, 0.3), noise(d.cols("#4f8c46", "#6aa85a"), seed=85))
    for x in (-5.5, -3.5, -1.5, 0.25):  # stools
        d.cylinder((x, 0, -4.5), 0.25, 0.125, d.col("#3f4a44"))
        d.box((x - 0.0625, 0.125, -4.5625), (x + 0.0625, 0.625, -4.4375), d.col("#3f4a44"))
        d.cylinder((x, 0.625, -4.5), 0.33, 0.125, d.col(RUST))
        w.seat(x, 0.75, -4.5, 0)
    for x in (-5.0, -3.0, -1.0):
        hanging_lamp(w, x, -5.875, TALL, 2.625, "#c4623c", {"energy": 1.0, "range": 5.0})


def _fireside(w: World) -> None:
    g, d = w.g, w.d
    stone = courses(g.cols("#9d968c", "#8d867c", "#aaa399"), 2, seed=89)
    x, z = W0 + 0.5, -2.25  # the hearth on the left wall
    g.box((x, 0, z - 1.25), (x + 0.75, 1.5, z + 1.25), stone)
    g.box((x, 1.5, z - 0.75), (x + 0.5, TALL, z + 0.75), stone)
    g.box((x, 1.5, z - 1.5), (x + 1.0, 1.75, z + 1.5), g.col(DARK))
    g.box((x + 0.25, 0.25, z - 0.75), (x + 0.75, 1.25, z + 0.75), 0)
    g.box((x + 0.25, 0.25, z - 0.75), (x + 0.5, 1.25, z + 0.75), g.col("#2f2a28"))
    d.box((x + 0.5, 0.25, z - 0.5), (x + 0.75, 0.375, z + 0.5), d.col("#4a3324"))
    for dz, tall, c in ((-0.375, 0.375, "#ff8a2c"), (-0.125, 0.625, "#ffb23c"), (0.125, 0.5, "#ff7a26"), (0.375, 0.25, "#ffb23c")):
        flame = d.glow(c, 1.8)
        d.box((x + 0.5, 0.375, z + dz - 0.125), (x + 0.625, 0.375 + tall, z + dz + 0.125), flame)
    d.box((x + 0.625, 0.375, z - 0.125), (x + 0.75, 0.625, z + 0.125), d.glow("#ffd27a", light={"energy": 1.4, "range": 5.0}))
    rug = stripes(g.cols("#a8443e", "#c4623c", "#e8d8b8"), width=2, axis="x")
    g.box((x + 1.25, -0.25, z - 1.75), (x + 4.5, 0.0, z + 1.75), rug)
    sofa(w, x + 3.75, z - 1.25, x + 4.75, z + 1.25, 90, noise(g.cols("#5d7a68", "#668573"), seed=86))
    sofa(w, x + 1.25, z + 2.0, x + 2.75, z + 3.0, 0, g.col("#c4623c"))
    top = 0.5
    d.cylinder((x + 2.5, 0, z), 0.15, 0.375, d.col(DARK))
    d.cylinder((x + 2.5, 0.375, z), 0.6, 0.125, d.col(WOOD))
    cup(w, x + 2.25, top, z - 0.25)
    d.box((x + 2.5, top, z + 0.125), (x + 2.875, top + 0.125, z + 0.375), d.col("#6f8fb0"))
    # Books on both sides of the hearth.
    books = ("#a8443e", "#4f7a9a", "#d9a93f", "#5d7a68", "#7a4a6e", "#e0d2b4")
    z0, z1 = -0.75, 1.25
    for k in range(3):
        y = 0.125 + 0.625 * k
        d.box((W0 + 0.5, y - 0.125, z0), (W0 + 0.875, y, z1), d.col(DARK))
        for i in range(int((z1 - z0) / 0.125) - 2):
            if (i + 3 * k) % 9 == 8:
                continue
            tall = (0.375, 0.5, 0.4375)[(i * 5 + k) % 3]
            d.box((W0 + 0.5, y, z0 + 0.125 * (i + 1)), (W0 + 0.75, y + tall, z0 + 0.125 * (i + 2)),
                  d.col(books[(i * 7 + 2 * k) % 6]))
    d.box((W0 + 0.5, 0, z0), (W0 + 0.875, 2.0, z0 + 0.125), d.col(DARK))
    d.box((W0 + 0.5, 0, z1 - 0.125), (W0 + 0.875, 2.0, z1), d.col(DARK))
    d.box((W0 + 0.5, 1.875, z0), (W0 + 0.875, 2.0, z1), d.col(DARK))


def _tables(w: World) -> None:
    for x, z in ((3.5, -0.25), (6.75, -0.25), (3.75, -3.5), (6.75, -3.5)):
        top = round_table(w, x, z, 0.65, WOOD, "#3f4a44")
        chair(w, x - 1.125, z, 270, SAGE, DARK)
        chair(w, x + 1.125, z, 90, SAGE, DARK)
        cup(w, x - 0.375, top, z - 0.125)
        cup(w, x + 0.125, top, z, drink="#c98a4a")
        w.d.box((x - 0.0625, top, z - 0.4375), (x + 0.0625, top + 0.25, z - 0.3125), w.d.col("#5f9f50"))
        w.d.box((x - 0.125, top + 0.25, z - 0.5), (x + 0.125, top + 0.375, z - 0.25), w.d.col("#e8c86a"))
        hanging_lamp(w, x, z, TALL, 2.5, "#50655a")
    # The jukebox, in the corner behind its button.
    g, d = w.g, w.d
    x, z = W1 - 0.5, -8.0
    g.box((x - 1.0, 0, z - 0.5), (x, 1.75, z), g.col("#8c2f2a"))
    d.box((x - 0.875, 1.0, z), (x - 0.125, 1.625, z + 0.125), d.glow("#ffb65a", 1.5))
    d.box((x - 0.875, 0.25, z), (x - 0.125, 0.875, z + 0.125), d.col("#e8c86a"))
    for a in (x - 1.0, x - 0.125):
        d.box((a, 0, z), (a + 0.125, 1.75, z + 0.125), d.glow("#5fd0ff", 1.4))


def _terrace(w: World) -> None:
    g, d = w.g, w.d
    for x, z, c in ((-6.5, 6.25, RUST), (6.5, 6.25, "#7fa77b"), (-9.75, 8.0, "#e8b84a")):
        round_table(w, x, z, 0.75, "#f1e9db", "#3f4a44")
        for dx, dz, yaw in ((-1.25, 0, 270), (1.25, 0, 90), (0, -1.25, 180)):
            chair(w, x + dx, z + dz, yaw, "#f1e9db", "#50655a")
        g.box((x - 0.125, 0.75, z - 0.125), (x + 0.125, 2.75, z + 0.125), g.col("#f1e9db"))
        shade = stripes([g.col(c), g.col(CREAM)], width=2, axis="x")
        for i, r in enumerate((1.5, 1.0, 0.5)):
            g.box((x - r, 2.5 + 0.25 * i, z - r), (x + r, 2.75 + 0.25 * i, z + r), shade)
    leaf = noise(w.f.cols("#4f8c46", "#5f9f50", "#6fae5c"), seed=87)
    for x0, x1, z0, z1 in ((-9.0, -1.75, 3.0, 3.5), (1.75, 9.0, 3.0, 3.5), (-3.75, -2.25, 9.0, 9.5), (2.25, 3.75, 9.0, 9.5)):
        g.box((x0, 0, z0), (x1, 0.5, z1), g.col(DARK))  # planters
        w.f.box((x0, 0.5, z0), (x1, 0.75, z1), leaf)
        for i in range(int((x1 - x0) / 0.5)):
            if i % 3 != 1:
                w.p.box((x0 + 0.125 + 0.5 * i, 0.75, z0 + 0.125), (x0 + 0.375 + 0.5 * i, 1.0, z0 + 0.375),
                        w.p.col(("#f2a7c3", "#f7e27a", "#e5674a", "#ffffff")[i % 4]))
    for x in (-11.0, 11.0):  # poles for the string lights
        g.box((x - 0.125, 0, 9.0), (x + 0.125, 3.75, 9.25), g.col(DARK))
        w.stamp("small_tree", x, 0, 3.0 if x < 0 else 4.0)
    for x0, z0, x1, z1 in ((-11.0, 9.0, -8.5, 2.25), (11.0, 9.0, 8.5, 2.25), (-11.0, 9.0, 11.0, 9.0)):
        n = int(max(abs(x1 - x0), abs(z1 - z0)) / 0.25)
        for i in range(n + 1):
            t = i / n
            sag = 0.75 * (1 - (2 * t - 1) ** 2)
            x, z, y = x0 + (x1 - x0) * t, z0 + (z1 - z0) * t, round((3.625 - sag) * 8) / 8
            wire = 0.25 if abs(x1 - x0) > abs(z1 - z0) else 0.125
            d.box((x, y, z), (x + wire, y + 0.125, z + (0.125 if wire > 0.2 else 0.25)), d.col("#4a4038"), mode="empty")
            if i % 4 == 2:
                d.box((x, y - 0.25, z), (x + 0.125, y, z + 0.125), d.glow("#ffc24d", 1.7))
