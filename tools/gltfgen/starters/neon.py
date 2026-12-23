"""Neon street: a rainy night market between shops with lit windows, a noodle
bar, lanterns overhead and signs in every colour."""

from __future__ import annotations

import numpy as np

from starters.furniture import chair, round_table
from starters.kit import World, courses, manifest
from voxel import Pattern, checker, hash3, noise, planks, stripes

ABOUT = {
    "title": "Neon street",
    "line": "A rainy night market",
    "about": "A narrow street at night, wet with rain and bright with signs. Take a stool at the noodle bar, or open a shop "
             "of your own.",
    "kind": "place",
    "players": [1, 32],
    "yours": [
        {"text": "Change the neon signs", "piece": "sign1"},
        {"text": "Give the cook something to say", "piece": "cook"},
        {"text": "Build something in the empty shop", "tool": "blocks"},
    ],
}

HX, HZ = 20.0, 11.0
CURB = 0.25
FRONT = 4.0  # shop fronts stand at z = -4 and 4
PINK, CYAN, AMBER, GREEN, VIOLET, RED = "#ff4fb8", "#35e0ff", "#ffb03a", "#4dffa0", "#a06bff", "#ff4a4a"


def make():
    w = World(HX, HZ, top=11.0, bottom=-0.5, detail_top=9.0)
    _road(w)
    # Each building: x from, to, side (-1 north, 1 south), height, wall colours, trim, window seed.
    shops = [
        (-20.0, -12.5, -1, 8.0, ("#4a4358", "#51495f"), PINK, 1, _arcade),
        (-12.5, -4.5, -1, 6.5, ("#5a4238", "#64493e"), AMBER, 2, _noodles),
        (-4.5, 2.5, -1, 9.5, ("#3c4a5c", "#435266"), CYAN, 3, _grocer),
        (2.5, 11.0, -1, 7.0, ("#54414f", "#5d4858"), VIOLET, 4, _records),
        (11.0, 20.0, -1, 10.0, ("#3a4350", "#414b59"), GREEN, 5, _empty),
        (-20.0, -11.0, 1, 9.5, ("#46505c", "#4d5865"), CYAN, 6, _plants),
        (-11.0, -3.0, 1, 7.0, ("#5a3d45", "#64444d"), RED, 7, _tea),
        (3.0, 11.5, 1, 8.5, ("#443f5e", "#4b4668"), PINK, 8, _toys),
        (11.5, 20.0, 1, 6.5, ("#514839", "#5a5040"), AMBER, 9, _garage),
    ]
    for x0, x1, side, tall, walls, trim, seed, inside in shops:
        _building(w, x0, x1, side, tall, walls, trim, seed)
        inside(w, x0, x1, side)
    _yard(w)
    _overhead(w)
    _ends(w)

    s = w.finish()
    s.spawn("start", "Street", (-16.0, 0, 0.5), 270)
    signs = [  # text, colour, x, y, side, anim
        ("ARCADE", PINK, -16.25, 3.5, -1, "pulse"), ("NOODLES", AMBER, -8.5, 3.5, -1, "still"), ("FRESH", GREEN, -1.0, 3.5, -1, "still"),
        ("RECORDS", VIOLET, 6.75, 3.5, -1, "still"), ("TO LET", CYAN, 15.5, 3.5, -1, "flicker"), ("PLANTS", GREEN, -15.5, 3.5, 1, "still"),
        ("TEA", RED, -7.0, 3.5, 1, "still"), ("TOYS", AMBER, 7.25, 3.5, 1, "blink"), ("GARAGE", CYAN, 15.75, 3.5, 1, "still"),
    ]
    for i, (text, colour, x, y, side, anim) in enumerate(signs, 1):
        s.piece("neon_sign", f"sign{i}", (x, y, side * (FRONT - 0.375)), 0 if side < 0 else 180, text=text, colour=colour, anim=anim)
    s.piece("npc", "cook", (-8.5, CURB, -6.5), 180, title="Ren", look="builtin:bo", lines=[
        "Sit, sit! Noodles in two minutes.", "The rain is good for business. Everybody wants something hot.",
        "That shop on the corner has stood empty for a year. You should open something."])
    s.piece("sound_spot", "chimes", (-7.0, CURB, 5.0), sound="chime", volume=0.5, radius=1.5)
    s.piece("picture", "mural", (-19.5, 0, 0.0), 90, image="builtin:city", size=2.25, height=0.5, frame="black", lit=True)
    s.piece("portal", "home", (18.75, 0, 0.0), 270, address="../plaza", title="Back to the plaza", frame="gate", surface="swirl",
            colour=VIOLET)
    s.view("card", (-13.5, 2.3, 2.6), (2.0, 2.7, -2.4), fov=68)
    s.view("start", (-18.8, 2.4, 0.8), (-6, 2.2, -0.5))
    s.view("noodles", (-5.8, 2.0, -0.6), (-9.6, 1.3, -6.0))
    s.view("east", (13.5, 2.2, -1.5), (-4, 2.4, 1.0))
    s.view("yard", (3.0, 2.4, -2.5), (-1.0, 1.2, 9.0))
    s.view("corner", (9.0, 2.2, 2.0), (16, 1.6, -6.5))
    w.camera((-2, 1, 0), 30, -40, 34)
    return s, manifest(ABOUT["title"], "A rainy night market with neon signs", preset="night", horizon="city",
                       skybox={"preset": "night", "horizon": "city", "skyline": "megacity"},
                       sky_colors={"top": "#0a0d24", "horizon": "#43285e", "ground": "#141522"},
                       sun={"yaw": 30, "elevation": 55, "color": "#9fb0ff", "energy": 0.35},
                       ambient={"color": "#9a90d8", "energy": 0.55},
                       fog={"color": "#2a1c4c", "density": 0.006},
                       weather={"rain": 0.35, "wet": 0.75, "wind": 2.0, "wind_yaw": 20.0})


def _road(w: World) -> None:
    g = w.g
    asphalt = noise(g.cols("#2e323c", "#323641", "#2b2f38"), seed=101, cell=2)
    g.box((-HX, -0.5, -HZ), (HX, 0, HZ), asphalt)
    slab = checker(*g.cols("#565c68", "#5d6370"), size=4)
    for s in (-1, 1):
        a, b = sorted((s * 2.5, s * HZ))
        g.box((-HX, 0, a), (HX, CURB, b), slab)
        a, b = sorted((s * 2.5, s * 2.75))
        g.box((-HX, 0, a), (HX, CURB, b), g.col("#767d8a"))
    for i in range(10):  # a dashed line down the middle
        g.box((-19.0 + 4 * i, -0.25, -0.125), (-17.0 + 4 * i, 0, 0.125), g.col("#8d7a3c"))
    for i in range(7):  # and a crossing by the yard
        g.box((-1.75, -0.25, -2.25 + 0.75 * i), (1.75, 0, -1.875 + 0.75 * i), g.col("#9aa0ab"))


def _windows(g, walls: list[int], lit: list[int], dark: int, frame: int, seed: int) -> Pattern:
    """Rows of windows from 4.5 m up: 1 m wide in every 2 m, some lit."""

    def f(ix, iy, iz):
        u, v = ix % 8, (iy - 20) % 10
        n = hash3(ix // 8, (iy - 20) // 10, iz // 64, seed)
        glass = (u >= 2) & (u < 6) & (v >= 3) & (v < 8) & (iy >= 20)
        sill = (u >= 2) & (u < 6) & (v == 2) & (iy >= 20)
        light = np.asarray(lit, np.uint8)[(n >> 8) % len(lit)]
        wall = np.asarray(walls, np.uint8)[hash3(ix // 2, iy, 0, seed) % len(walls)]
        out = np.where(glass, np.where(n % 100 < 55, light, np.uint8(dark)), np.where(sill, np.uint8(frame), wall))
        return np.broadcast_to(out, np.broadcast(ix, iy, iz).shape)

    return f


def _building(w: World, x0: float, x1: float, side: int, tall: float, walls, trim: str, seed: int) -> None:
    """A block with an open shop 3 m deep below and lit windows above."""
    g, d = w.g, w.d
    lit = [g.glow("#ffca7a", 1.1), g.glow("#ffe2b0", 1.1), g.glow("#8fd0ff", 0.9)]
    face = _windows(g, g.cols(*walls), lit, g.col("#1d2230"), g.col("#7b8190"), seed)
    metal = g.col("#2a2e38")

    def box(a, b, fill, depth0: float, depth1: float, x_from: float = x0, x_to: float = x1) -> None:
        z = sorted((side * depth0, side * depth1))
        g.box((x_from, a, z[0]), (x_to, b, z[1]), fill)

    brick = courses(g.cols(*walls), 2, seed)
    box(CURB, 3.25, brick, 7.25, 7.75)  # the shop's back wall
    for a, b in ((x0, x0 + 0.5), (x1 - 0.5, x1)):
        box(CURB, 3.25, brick, FRONT, 7.75, a, b)
    box(3.0, 4.5, brick, FRONT, FRONT + 0.5)
    box(3.0, 3.25, g.col("#23262f"), FRONT, 7.75)  # its ceiling
    box(4.5, tall, face, FRONT, FRONT + 0.5)
    for a, b in ((x0, x0 + 0.25), (x1 - 0.25, x1)):
        box(3.25, tall, brick, FRONT, 7.75, a, b)
    box(tall, tall + 0.25, metal, FRONT - 0.25, 7.75)  # the roof
    box(3.25, 3.5, metal, FRONT - 0.5, FRONT)  # a ledge the sign stands on
    z = sorted((side * (FRONT - 0.5), side * (FRONT - 0.375)))
    d.box((x0 + 0.25, 3.125, z[0]), (x1 - 0.25, 3.25, z[1]), d.glow(trim, 1.7, spill=1.6))
    # Light inside, so the shop spills out on the wet street.
    mid = (x0 + x1) / 2
    z = sorted((side * 5.5, side * 5.75))
    d.box((mid - 0.5, 2.875, z[0]), (mid + 0.5, 3.0, z[1]), d.glow("#ffd9a0", light={"energy": 1.8, "range": 5.5}))
    for x in (mid - 2.25, mid + 1.25):  # tubes on both sides, whose light is baked
        d.box((x, 2.875, z[0]), (x + 1.0, 3.0, z[1]), d.glow("#ffd9a0", 1.4, spill=1.8))
    # Air conditioners, pipes and a tank on the roof.
    for i in range(int((x1 - x0) // 4)):
        x = x0 + 1.0 + 4 * i + (seed % 2)
        y = 4.5 + 2.5 * ((i + seed) % 2)
        if y + 1 < tall and x + 1 < x1:
            z = sorted((side * (FRONT - 0.5), side * FRONT))
            d.box((x, y, z[0]), (x + 1.0, y + 0.625, z[1]), d.col("#9aa1ad"))
            z = sorted((side * (FRONT - 0.625), side * (FRONT - 0.5)))
            d.box((x + 0.25, y + 0.125, z[0]), (x + 0.75, y + 0.5, z[1]), d.col("#4a505c"))
    z = sorted((side * (FRONT - 0.25), side * FRONT))
    g.box((x1 - 0.5, 3.5, z[0]), (x1 - 0.25, tall, z[1]), g.col("#6c7280"))
    if seed % 3 == 0:
        g.cylinder((mid, tall + 0.25, side * 6.0), 0.9, 1.25, stripes(g.cols("#6a4a3a", "#5e4133"), width=1, axis="x"))


def _span(side: int, a: float, b: float) -> tuple[float, float]:
    lo, hi = sorted((side * a, side * b))
    return lo, hi


def _goods(w: World, x0: float, x1: float, side: int, colours, seed: int, rows: int = 3) -> None:
    """Shelves on the back wall, full of small bright boxes."""
    d = w.d
    z0, z1 = _span(side, 6.875, 7.25)
    for k in range(rows):
        y = 0.75 + 0.75 * k
        d.box((x0, y, z0), (x1, y + 0.125, z1), d.col("#6e4c35"))
        n = int((x1 - x0) / 0.25)
        for i in range(n):
            h = int(hash3(np.int64(i), np.int64(k), np.int64(seed), 7))
            if h % 7 == 0:
                continue
            tall = (0.25, 0.375, 0.5)[h // 7 % 3]
            d.box((x0 + 0.25 * i, y + 0.125, z0), (x0 + 0.25 * i + 0.25, y + 0.125 + tall, z1), d.col(colours[h // 21 % len(colours)]))


def _arcade(w: World, x0: float, x1: float, side: int) -> None:
    d = w.d
    for i, (body, screen) in enumerate(((PINK, "#58e0ff"), ("#3c6cf0", "#ffd04a"), ("#38c07a", "#ff6fb5"), ("#f0803a", "#8dff9a"))):
        x = x0 + 1.0 + 1.5 * i
        z0, z1 = _span(side, 6.25, 7.25)
        d.box((x, CURB, z0), (x + 1.0, 2.25, z1), d.col("#262a36"))
        for a in (x, x + 0.875):
            d.box((a, CURB, z0), (a + 0.125, 2.25, z1), d.col(body))
        f0, f1 = _span(side, 6.125, 6.25)
        d.box((x + 0.125, 1.25, f0), (x + 0.875, 1.875, f1), d.glow(screen, 1.5, spill=1.0))
        d.box((x + 0.125, 1.0, f0), (x + 0.875, 1.125, f1), d.col(body))
        d.box((x + 0.125, 2.0, f0), (x + 0.875, 2.25, f1), d.glow(body, 1.4))
        chair_z = side * 5.5
        d.cylinder((x + 0.5, CURB, chair_z), 0.3, 0.5, d.col(body))
        w.seat(x + 0.5, CURB + 0.5, chair_z, 0 if side < 0 else 180, CURB)


def _noodles(w: World, x0: float, x1: float, side: int) -> None:
    g, d = w.g, w.d
    z0, z1 = _span(side, 4.75, 5.5)
    g.box((x0 + 0.75, CURB, z0), (x1 - 0.75, 1.0, z1), planks(g.cols("#8a4a34", "#7c412d"), width=1, length=5, axis="x", seed=103))
    z0, z1 = _span(side, 4.5, 5.75)
    g.box((x0 + 0.5, 1.0, z0), (x1 - 0.5, 1.25, z1), g.col("#c99a62"))
    for i in range(5):
        x = x0 + 1.5 + 1.25 * i
        d.cylinder((x, 1.25, side * 5.0), 0.22, 0.125, d.col("#d8dfe6"))
        d.cylinder((x, 1.375, side * 5.0), 0.28, 0.125, d.col("#c03a34"))
        d.cylinder((x, 1.375, side * 5.0), 0.18, 0.125, d.col("#f2d68a"))
        d.cylinder((x, CURB, side * 3.75), 0.25, 0.125, d.col("#2a2e38"))
        d.box((x - 0.0625, CURB, side * 3.75 - 0.0625), (x + 0.0625, 0.875, side * 3.75 + 0.0625), d.col("#2a2e38"))
        d.cylinder((x, 0.875, side * 3.75), 0.3, 0.125, d.col("#c03a34"))
        w.seat(x, 1.0, side * 3.75, 0 if side < 0 else 180, CURB)
    z0, z1 = _span(side, 6.5, 7.25)
    g.box((x0 + 0.5, CURB, z0), (x1 - 0.5, 1.25, z1), g.col("#8f97a3"))
    for x in (x0 + 2.0, x0 + 3.5, x0 + 5.5):  # steaming pots
        d.cylinder((x, 1.25, side * 6.875), 0.375, 0.5, d.col("#b9c1cb"))
        d.cylinder((x, 1.75, side * 6.875), 0.25, 0.125, d.col("#f2d68a"))
    cloth = stripes(d.cols("#c03a34", "#b23430"), width=3, axis="x")
    z0, z1 = _span(side, FRONT - 0.125, FRONT)
    for i in range(6):  # short curtains over the counter
        a = x0 + 0.75 + 1.125 * i
        d.box((a, 2.375, z0), (a + 1.0, 3.0, z1), cloth)


def _grocer(w: World, x0: float, x1: float, side: int) -> None:
    g, d = w.g, w.d
    fruit = ("#e5503f", "#f08c3a", "#f4c53d", "#7fc04a", "#8c4fa0")
    for i in range(4):  # crates of fruit, tilted to the street
        x = x0 + 0.75 + 1.5 * i
        z0, z1 = _span(side, 4.25, 5.25)
        g.box((x, CURB, z0), (x + 1.25, 0.75, z1), g.col("#8a6242"))
        for a in range(5):
            for b in range(4):
                h = 0.125 * (1 + (a * 3 + b * 5 + i) % 2)
                za = z0 + 0.25 * b
                d.box((x + 0.25 * a, 0.75, za), (x + 0.25 * a + 0.25, 0.75 + h, za + 0.25), d.col(fruit[(i + (a * b) % 4 // 3) % 5]))
    _goods(w, x0 + 0.75, x1 - 0.75, side, ("#e5503f", "#f4c53d", "#5bb56b", "#3f8fe0", "#f0ece2"), 3)


def _records(w: World, x0: float, x1: float, side: int) -> None:
    g, d = w.g, w.d
    sleeves = ("#e5544f", "#f4c53d", "#3f8fe0", "#8c64d8", "#5bb56b", "#f0ece2", "#f08c3a")
    for k in range(2):
        z0, z1 = _span(side, 5.0, 6.0)
        x = x0 + 1.0 + 3.5 * k
        g.box((x, CURB, z0), (x + 2.75, 1.0, z1), g.col("#5c4334"))
        for i in range(11):
            d.box((x + 0.25 * i, 1.0, z0 + 0.125), (x + 0.25 * i + 0.125, 1.375 + 0.125 * (i % 2), z1 - 0.125), d.col(sleeves[(i * 3 + k) % 7]))
    z0, z1 = _span(side, 7.125, 7.25)
    for i in range(6):  # sleeves on the wall
        x = x0 + 1.0 + 1.125 * i
        d.box((x, 1.75, z0), (x + 0.875, 2.625, z1), d.col(sleeves[i]))
        m0, m1 = _span(side, 7.0, 7.125)
        d.box((x + 0.25, 2.0, m0), (x + 0.625, 2.375, m1), d.col("#1c1f27"))


def _empty(w: World, x0: float, x1: float, side: int) -> None:
    """Swept and waiting: a ladder, two paint pots and a box."""
    d = w.d
    z = side * 6.75
    for a in (0.0, 0.625):
        d.box((x0 + 1.25 + a, CURB, z), (x0 + 1.375 + a, 2.75, z + 0.125), d.col("#b98d58"))
    for k in range(5):
        d.box((x0 + 1.25, 0.625 + 0.5 * k, z), (x0 + 2.0, 0.75 + 0.5 * k, z + 0.125), d.col("#b98d58"))
    for i, c in enumerate((PINK, CYAN)):
        d.cylinder((x0 + 2.75 + 0.625 * i, CURB, side * 6.25), 0.22, 0.375, d.col("#c9cfd8"))
        d.cylinder((x0 + 2.75 + 0.625 * i, CURB + 0.375, side * 6.25), 0.16, 0.125, d.col(c))
    w.stamp("crate", x1 - 1.5, CURB, side * 6.5)


def _plants(w: World, x0: float, x1: float, side: int) -> None:
    g, d, p = w.g, w.d, w.p
    leaf = [p.cols("#4fa85a", "#3f9450"), p.cols("#7cc45c", "#6ab24e"), p.cols("#3c8f7a", "#48a08a")]
    pots = ("#c4623c", "#e8dcc4", "#4a6a8a")
    for row, (dist, y) in enumerate(((4.5, 0.25), (5.5, 0.75), (6.5, 1.25))):  # steps of pots
        if y > 0.25:
            z0, z1 = _span(side, dist - 0.5, dist + 0.5)
            g.box((x0 + 0.75, CURB, z0), (x1 - 0.75, y, z1), g.col("#6e4c35"))
        for i in range(8):
            x = x0 + 1.25 + 0.9375 * i
            x = round(x * 8) / 8
            z = side * dist
            d.box((x - 0.1875, y, z - 0.1875), (x + 0.1875, y + 0.375, z + 0.1875), d.col(pots[(i + row) % 3]))
            r = 0.3 + 0.06 * ((i * 5 + row) % 3)
            p.ellipsoid((x, y + 0.375 + r, z), (r, r * 1.25, r), noise(leaf[(i + 2 * row) % 3], seed=105 + i))
            if (i + row) % 4 == 1:
                p.box((x - 0.125, y + 0.5 + 2 * r, z - 0.125), (x + 0.125, y + 0.75 + 2 * r, z + 0.125), p.col(("#ff8fc0", "#ffd45c")[i % 2]))


def _tea(w: World, x0: float, x1: float, side: int) -> None:
    d = w.d
    for x in (x0 + 2.25, x1 - 2.25):
        z = side * 5.25
        top = round_table(w, x, z, 0.65, "#7c412d", "#2a2e38", CURB)
        d.box((x - 0.1875, top, z - 0.125), (x + 0.1875, top + 0.25, z + 0.125), d.col("#3c8f7a"))
        d.box((x + 0.25, top, z), (x + 0.375, top + 0.125, z + 0.125), d.col("#f0ece2"))
        chair(w, x - 1.125, z, 270, "#c03a34", "#4a3228", CURB)
        chair(w, x + 1.125, z, 90, "#c03a34", "#4a3228", CURB)
    _goods(w, x0 + 0.75, x1 - 0.75, side, ("#3c8f7a", "#c03a34", "#d9a93f", "#f0ece2", "#4a3228"), 7)


def _toys(w: World, x0: float, x1: float, side: int) -> None:
    g, d = w.g, w.d
    _goods(w, x0 + 0.75, x1 - 0.75, side, (PINK, "#35c0f0", "#ffd04a", "#5fe08a", "#ff7a4a", "#a06bff"), 8)
    for i, (body, belly) in enumerate((("#b98a5a", "#e8cfa8"), ("#e8e4ee", "#ffb6d0"), ("#6a7fd8", "#cfd8ff"))):  # large bears
        x, z = x0 + 1.75 + 2.5 * i, side * 5.5
        g.box((x - 0.75, CURB, z - 0.5), (x + 0.75, 0.75, z + 0.5), g.col("#ffd04a" if i % 2 else "#35c0f0"))
        fur, tum = d.col(body), d.col(belly)
        f = -side * 0.25
        d.ellipsoid((x, 1.2, z), (0.42, 0.45, 0.38), fur)
        d.ellipsoid((x, 1.15, z + f), (0.26, 0.3, 0.2), tum)
        d.ellipsoid((x, 1.85, z), (0.36, 0.34, 0.33), fur)
        d.ellipsoid((x, 1.78, z + f), (0.18, 0.14, 0.18), tum)
        for a in (-0.3, 0.3):
            d.ellipsoid((x + a, 2.18, z), (0.14, 0.14, 0.12), fur)
            d.ellipsoid((x + a * 1.2, 0.95, z + f), (0.17, 0.17, 0.3), fur)
            lo, hi = sorted((z + f * 1.25, z + f * 1.75))
            d.box((x + a * 0.5 - 0.0625, 1.875, lo), (x + a * 0.5 + 0.0625, 2.0, hi), d.col("#1c1f27"))


def _garage(w: World, x0: float, x1: float, side: int) -> None:
    """A small car being mended, and tyres."""
    g, d = w.g, w.d
    x, z = (x0 + x1) / 2, side * 5.75
    body, glass = g.col("#e0463c"), g.col("#1d2a38")
    g.box((x - 1.75, 0.5, z - 0.75), (x + 1.75, 1.0, z + 0.75), body)
    g.box((x - 1.0, 1.0, z - 0.75), (x + 1.0, 1.5, z + 0.75), glass)
    g.box((x - 0.75, 1.5, z - 0.75), (x + 0.75, 1.75, z + 0.75), body)
    for a in (-1.25, 0.75):
        g.box((x + a, CURB, z - 1.0), (x + a + 0.5, 0.75, z + 1.0), g.col("#15171d"))
    f0, f1 = _span(side, 4.875, 5.0)
    for a in (-1.625, 1.375):
        d.box((x + a, 0.625, f0), (x + a + 0.25, 0.875, f1), d.glow("#fff0c0", 1.5))
    for i in range(3):
        g.cylinder((x1 - 1.25, CURB + 0.25 * i, side * 5.0), 0.5, 0.25, g.col("#15171d" if i % 2 else "#22252e"), inner=0.2)


def _yard(w: World) -> None:
    """A gap between the southern houses: a small court with a glowing tree."""
    g, d = w.g, w.d
    g.box((-3.0, CURB, 9.5), (3.0, 4.0, 10.0), courses(g.cols("#4a4252", "#544b5d"), 2, 111))
    g.box((-3.0, 4.0, 9.25), (3.0, 4.25, 10.25), g.col("#2a2e38"))
    g.ring((0, CURB, 7.0), 1.25, 1.75, 0.5, g.col("#5d6370"))
    g.cylinder((0, CURB, 7.0), 1.25, 0.25, g.col("#3a2c24"))
    g.box((-0.25, CURB, 6.75), (0.25, 2.75, 7.25), g.col("#5a4238"))
    leaf = noise(w.f.cols("#ff9ccb", "#f683ba", "#ffb8da"), seed=112, cell=2)
    for x, y, z, r in ((0, 4.0, 7.0, 1.6), (1.0, 3.4, 6.5, 1.0), (-1.0, 3.5, 7.4, 1.1)):
        w.f.ellipsoid((x, y, z), (r, r * 0.8, r), leaf)
    for a in range(6):
        x, z = 1.5 * np.cos(a * np.pi / 3), 7.0 + 1.5 * np.sin(a * np.pi / 3)
        x, z = round(float(x) * 8) / 8, round(float(z) * 8) / 8
        d.box((x - 0.0625, 0.75, z - 0.0625), (x + 0.0625, 0.875, z + 0.0625), d.glow(PINK, 1.8, spill=1.5))
    d.box((-0.125, 1.0, 6.5), (0.125, 1.25, 6.75), d.glow("#ffc0de", light={"energy": 1.6, "range": 5.0}))
    for x, c in ((-2.25, CYAN), (-1.0, PINK), (0.25, AMBER)):  # vending machines
        g.box((x, CURB, 8.75), (x + 1.0, 2.25, 9.5), g.col("#e8ecf2"))
        d.box((x + 0.125, 1.0, 8.625), (x + 0.875, 2.125, 8.75), d.glow(c, 1.3, spill=1.4))
        d.box((x + 0.25, 0.5, 8.625), (x + 0.75, 0.75, 8.75), d.col("#15171d"))
    g.box((1.75, CURB, 8.0), (2.5, 0.75, 9.25), g.col("#6e4c35"))
    w.seat(2.0, 0.75, 8.625, 90, CURB)


def _ends(w: World) -> None:
    """A hoarding across each end of the street, so nobody walks off it."""
    g, d = w.g, w.d
    board = stripes(g.cols("#3a4152", "#424a5d"), width=4, axis="z")
    for x0, x1 in ((-20.0, -19.5), (19.5, 20.0)):
        g.box((x0, 0, -4.0), (x1, 4.0, 4.0), board, mode="empty")
        g.box((x0, 4.0, -4.0), (x1, 4.25, 4.0), g.col("#2a2e38"), mode="empty")
        inner = x1 if x0 < 0 else x0 - 0.125
        d.box((inner, 3.75, -4.0), (inner + 0.125, 3.875, 4.0), d.glow(CYAN if x0 < 0 else VIOLET, 1.7, spill=1.6))


def _overhead(w: World) -> None:
    """Lanterns and cables across the street, and lamps along it."""
    d = w.d
    wire = d.col("#15171d")
    for k, x in enumerate((-17.0, -12.0, -7.5, 5.0, 9.5, 14.0)):
        n = 64
        for i in range(n):
            t = i / (n - 1)
            z = -FRONT + 2 * FRONT * t
            y = round((5.5 - 0.9 * (1 - (2 * t - 1) ** 2)) * 8) / 8
            z = round(z * 8) / 8
            d.box((x, y, z - 0.0625), (x + 0.125, y + 0.125, z + 0.125), wire)
            if i % 13 == 6:
                c = (RED, AMBER, PINK)[(i // 13 + k) % 3]
                d.cylinder((x + 0.0625, y - 0.625, z), 0.27, 0.5, d.glow(c, 1.5, spill=1.2))
                d.cylinder((x + 0.0625, y - 0.125, z), 0.15, 0.125, d.col("#3a2c24"))
                d.cylinder((x + 0.0625, y - 0.75, z), 0.15, 0.125, d.col("#d9a93f"))
