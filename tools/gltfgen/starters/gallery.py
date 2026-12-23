"""Gallery: a white museum with a skylit hall, a dark room of glowing pictures
and a sculpture court with a pool."""

from __future__ import annotations

import math

from starters.kit import World, blobs, manifest
from voxel import checker, noise, planks

ABOUT = {
    "title": "Gallery",
    "line": "White walls for your pictures",
    "about": "A bright museum for whatever you want to show: photos, drawings, a trip. Swap the pictures for your own and "
             "write a line under each.",
    "kind": "place",
    "players": [1, 32],
    "yours": [
        {"text": "Hang your own photos", "piece": "picture1"},
        {"text": "Write a welcome for visitors", "piece": "welcome"},
        {"text": "Change the name over the door", "piece": "name"},
    ],
}

HX, HZ = 15.0, 13.0
N, S, W, M, E = -11.0, 4.0, -13.0, 5.0, 13.0  # walls: north, south, west, between the rooms, east
TALL = 4.5
WHITE, GREY, INK = "#f6f4ef", "#d5d3cd", "#2c3038"


def make():
    w = World(HX, HZ, top=7.0, bottom=-0.5, detail_top=6.0)
    _shell(w)
    _hall(w)
    _dark_room(w)
    _court(w)

    s = w.finish()
    s.spawn("start", "Court", (-4, 0, 11.0))
    wall = 0.5
    hung = [  # image, x, z, yaw, size, height, caption
        ("hills", -9.0, N + wall, 0, 3.0, 1.25, "Hills in the morning"),
        ("sunset", -4.0, N + wall, 0, 3.0, 1.25, "Evening on the water"),
        ("waves", 1.0, N + wall, 0, 3.0, 1.25, "The great wave"),
        ("blocks", W + wall, -4.0, 90, 2.5, 1.5, "Blocks"),
        ("flower", -4.0, -4.5, 0, 1.5, 1.25, "Three flowers"),
        ("balloons", -4.0, -5.5, 180, 1.5, 1.25, "Up and away"),
    ]
    for i, (image, x, z, yaw, size, height, caption) in enumerate(hung, 1):
        s.piece("picture", f"picture{i}", (x, 0, z), yaw, image=f"builtin:{image}", size=size, height=height, caption=caption,
                frame="black" if i % 2 else "wood")
    s.piece("picture", "picture7", (9.0, 0, N + wall), 0, image="builtin:aurora", size=4.0, height=1.0, frame="none", lit=True,
            caption="Aurora")
    s.piece("picture", "picture8", (E - wall, 0, -4.0), 270, image="builtin:city", size=2.25, height=0.75, frame="none", lit=True,
            caption="The city at night")
    s.piece("sign_board", "welcome", (-1.25, 0, 6.5), -15, text="Welcome! The dark room is on the right.", colour=INK, size="small")
    s.piece("block_letters", "name", (-4, TALL - 1.0, S + 0.125), text="GALLERY", colour=INK, size="medium")
    s.piece("npc", "guide", (1.75, 0, 1.75), 45, title="Iris", look="builtin:bo", lines=[
        "Hello! Take your time, there is no wrong way round.", "Tap a picture to see it large.",
        "The dark room is my favourite. Let your eyes get used to it."])
    s.piece("portal", "home", (6.0, 0, 9.5), 200, address="../plaza", title="Back to the plaza", frame="gate", surface="clear",
            colour="#8fb8d8")
    s.view("card", (-11.8, 3.2, 2.6), (-1.6, 1.0, -8.0), fov=66)
    s.view("start", (-6.5, 2.2, 12.6), (-3, 2.0, 2))
    s.view("hall", (-11.5, 2.3, 2.0), (-1, 1.3, -8.5))
    s.view("dark", (6.4, 2.0, 2.0), (10.5, 1.7, -8))
    s.view("above", (13, 15, 17), (-1, 0, -1), fov=50)
    w.camera((-1, 1, -2), 30, -48, 34)
    return s, manifest(ABOUT["title"], "A bright museum for your pictures", horizon="trees",
                       sky_colors={"top": "#7db4e6", "horizon": "#e3eff5", "ground": "#a9b39b"},
                       sun={"yaw": 28, "elevation": 58, "color": "#fff4e2", "energy": 0.8},
                       ambient={"color": "#eef1f6", "energy": 0.7})


def _shell(w: World) -> None:
    g, d = w.g, w.d
    grass = blobs(g.cols("#7fae66", "#88b76e"), 6, seed=91)
    g.box((-HX, -0.5, -HZ), (HX, 0, HZ), grass)
    white = noise(g.cols(WHITE, "#f3f1ec"), seed=92, cell=4)
    dark = noise(g.cols("#22252e", "#262933"), seed=93, cell=2)
    g.box((W, -0.5, N), (M, 0, S), planks(g.cols("#c9a57c", "#c19c72", "#d1ae86"), width=1, length=8, axis="x", seed=94))
    g.box((M, -0.5, N), (E, 0, S), checker(*g.cols("#1c1f27", "#20232c"), size=4))
    for x0, z0, x1, z1, fill in ((W, N, M, N + 0.5, white), (W, N, W + 0.5, S, white), (M, N, E, N + 0.5, dark),
                                 (E - 0.5, N, E, S, dark), (M, S - 0.5, E, S, dark)):
        g.box((x0, 0, z0), (x1, TALL, z1), fill)
    g.box((M - 0.25, 0, N), (M, TALL, S), white)
    g.box((M, 0, N), (M + 0.25, TALL, S), dark)
    g.box((M - 0.25, 0, 0.25), (M + 0.25, 2.75, 2.75), 0)  # the way into the dark room
    # White outside too, where the dark room shows.
    g.box((E - 0.25, 0, N), (E, TALL, S), white)
    g.box((M, 0, S - 0.25), (E, TALL, S), white)
    g.box((M, 0, N), (E, TALL, N + 0.25), white)
    # The front: a tall glass wall of black frames, open in the middle.
    g.box((W, 3.25, S - 0.5), (M, TALL, S), white)
    g.box((W, 0, S - 0.5), (W + 1.0, TALL, S), white)
    g.box((M - 1.0, 0, S - 0.5), (M, TALL, S), white)
    ink = d.col(INK)
    for i in range(13):
        x = W + 1.0 + 1.25 * i
        if -5.5 < x < -2.5:
            continue
        d.box((x, 0, S - 0.375), (x + 0.125, 3.25, S - 0.25), ink)
    for x0, x1 in ((W + 1.0, -5.5), (-2.5, M - 1.0)):
        for y in (0, 2.25, 3.125):
            d.box((x0, y, S - 0.375), (x1, y + 0.125, S - 0.25), ink)
    for x in (-5.625, -2.5):
        d.box((x, 0, S - 0.5), (x + 0.125, 3.25, S), ink)
    # A crown of shadow and light, and the skylight's ribs.
    for x0, z0, x1, z1 in ((W, N, E, N + 0.5), (W, S - 0.5, E, S), (W, N, W + 0.5, S), (E - 0.5, N, E, S), (M - 0.25, N, M + 0.25, S)):
        g.box((x0, TALL, z0), (x1, TALL + 0.25, z1), g.col(GREY))
    for i in range(7):
        x = W + 2.25 + 2.5 * i
        g.box((x, TALL, N + 0.5), (x + 0.25, TALL + 0.25, S - 0.5), g.col(WHITE))
    g.box((W + 0.5, TALL, -3.5), (M - 0.25, TALL + 0.25, -3.25), g.col(WHITE))
    g.box((M + 0.25, TALL, N + 0.5), (E - 0.5, TALL + 0.25, S - 0.5), g.col("#171a21"))  # the dark room has a lid
    for z0, x0, x1 in ((N + 0.5, W + 0.5, M - 0.25),):  # a line of light washes the long wall
        d.box((x0, TALL - 0.25, z0 + 0.5), (x1, TALL - 0.125, z0 + 0.625), d.glow("#fff3dc", 1.3))
    for x in (-9.0, -4.0, 1.0):
        d.box((x - 0.125, TALL - 0.125, N + 1.0), (x + 0.125, TALL, N + 1.125), d.glow("#fff0d8", light={"energy": 0.6, "range": 5.0}))


def _hall(w: World) -> None:
    g, d = w.g, w.d
    g.box((-5.5, 0, -5.25), (-2.5, 3.25, -4.75), g.col(WHITE))  # a wall that stands by itself
    g.box((-5.5, 0, -5.25), (-2.5, 0.25, -4.75), g.col(GREY))
    for x, z in ((-9.0, -7.0), (1.0, -7.0)):  # benches in front of the large ones
        g.box((x - 1.0, 0.25, z - 0.25), (x + 1.0, 0.5, z + 0.25), g.col("#a9774c"))
        for a in (-0.75, 0.5):
            g.box((x + a, 0, z - 0.25), (x + a + 0.25, 0.25, z + 0.25), g.col(INK))
        for a in (-0.5, 0.5):
            w.seat(x + a, 0.5, z, 0)
    for x, z in ((-9.5, -1.0), (0.5, -2.0), (-4.0, 0.25)):
        g.box((x - 0.5, 0, z - 0.5), (x + 0.5, 1.0, z + 0.5), g.col(WHITE))
        g.box((x - 0.5, 0, z - 0.5), (x + 0.5, 0.25, z + 0.5), g.col(GREY))
    rainbow = ("#e5544f", "#f08c3a", "#f4c53d", "#5bb56b", "#3f8fe0", "#8c64d8")
    x, y, z = -9.5, 1.0, -1.0  # an arc of colours
    for i, c in enumerate(rainbow):
        r1 = 0.875 - 0.125 * i
        for k in range(-7, 7):
            for j in range(8):
                a = math.hypot(k * 0.125 + 0.0625, j * 0.125 + 0.0625)
                if r1 - 0.125 <= a < r1:
                    d.box((x + k * 0.125, y + j * 0.125, z - 0.125), (x + k * 0.125 + 0.125, y + j * 0.125 + 0.125, z + 0.125), d.col(c))
    x, z = 0.5, -2.0  # a twisted column
    for j in range(14):
        a = j * 0.22
        for k in (-1, 0, 1):
            dx, dz = round(math.cos(a) * k * 2) * 0.125, round(math.sin(a) * k * 2) * 0.125
            d.box((x + dx - 0.125, y + 0.125 * j, z + dz - 0.125), (x + dx + 0.125, y + 0.125 * j + 0.125, z + dz + 0.125),
                  d.cols("#2f9e94", "#38b3a8")[j % 2])
    x, z = -4.0, 0.25  # a hare with long ears
    clay = d.col("#c98a5e")
    d.ellipsoid((x, y + 0.32, z), (0.3, 0.32, 0.36), clay)
    d.ellipsoid((x, y + 0.75, z + 0.18), (0.2, 0.2, 0.22), clay)
    for a in (-0.125, 0.0625):
        d.box((x + a - 0.0625, y + 0.875, z + 0.0625), (x + a + 0.0625, y + 1.375, z + 0.1875), clay)
    d.box((x - 0.125, y + 0.25, z - 0.5), (x + 0.125, y + 0.5, z - 0.25), d.col("#f4efe6"))


def _dark_room(w: World) -> None:
    """A ring of light on the floor, and an orb over it."""
    g, d = w.g, w.d
    cx, cz = 9.0, -4.0
    d.ring((cx, 0, cz), 1.5, 1.625, 0.125, d.glow("#7a6bff", 1.6, spill=1.5))
    g.cylinder((cx, 0, cz), 1.25, 0.25, g.col("#2c3040"))
    for i, (r, h) in enumerate(((0.6, 1.5), (0.35, 2.4), (0.22, 3.0))):
        d.ellipsoid((cx, h, cz), (r, r, r), d.glow(("#ff6fb5", "#ffb35c", "#7de0ff")[i], 1.5, spill=1.5))
    for x0, x1 in ((M + 0.25, E - 0.5),):
        d.box((x0, 0, N + 0.5), (x1, 0.125, N + 0.625), d.glow("#3f6bff", 1.4, spill=1.2))
    d.box((E - 0.625, 0, N + 0.625), (E - 0.5, 0.125, S - 0.5), d.glow("#3f6bff", 1.4, spill=1.2))
    g.box((7.0, 0, -1.0), (8.0, 0.5, -0.5), g.col("#343949"))
    g.box((10.0, 0, -1.0), (11.0, 0.5, -0.5), g.col("#343949"))
    for x in (7.5, 10.5):
        w.seat(x, 0.5, -0.75, 0)


def _court(w: World) -> None:
    g = w.g
    paving = checker(*g.cols("#dedbd3", "#d6d3ca"), size=4)
    g.box((-12, -0.25, S), (8, 0, HZ - 0.25), paving)
    stone = g.col("#c4c1b8")
    g.box((-11.5, 0, 6.0), (-6.5, 0.5, 11.0), stone)  # the pool
    g.box((-11.0, -0.25, 6.5), (-7.0, 0.5, 10.5), 0)
    g.box((-11.0, -0.5, 6.5), (-7.0, -0.25, 10.5), g.col("#4f8ea3"))
    g.box((-11.0, -0.25, 6.5), (-7.0, 0.25, 10.5), g.col("#58b4d2", "water", flow=(0.02, 0.02)))
    red = noise(g.cols("#e5503f", "#dc4837"), seed=95, cell=2)
    for i in range(30):  # a red loop over the water
        a = math.pi * i / 29
        x, y = -9.0 + 1.5 * math.cos(a), 0.25 + 3.5 * math.sin(a)
        g.box((round(x * 4) / 4 - 0.25, round(y * 4) / 4 - 0.25, 8.25), (round(x * 4) / 4 + 0.25, round(y * 4) / 4 + 0.25, 8.75), red)
    x, z = 3.5, 8.5  # yellow cubes, balanced
    g.box((x - 1.25, 0, z - 1.25), (x + 1.25, 0.25, z + 1.25), stone)
    for y0, dx, dz, half, c in ((0.25, 0, 0, 0.75, "#f4c53d"), (1.75, 0.5, 0.25, 0.5, "#3f8fe0"), (2.75, 0.25, 0.0, 0.25, "#e5503f")):
        g.box((x + dx - half, y0, z + dz - half), (x + dx + half, y0 + half * 2, z + dz + half), g.col(c))
    for name, x, z in (("small_tree", 10.5, 7.0), ("birch", 11.5, 10.5), ("small_tree", -13.5, 8.0), ("hedge", 9.5, 5.0), ("birch", -13.25, 11.5)):
        w.stamp(name, x, 0, z)
    leaf = noise(w.f.cols("#5b8f4c", "#679c57"), seed=96, cell=2)
    for x0, x1 in ((-12.0, -6.75), (-1.25, 4.5)):
        g.box((x0, 0, S), (x1, 0.25, S + 0.75), stone)
        w.f.box((x0 + 0.25, 0.25, S + 0.25), (x1 - 0.25, 0.75, S + 0.75), leaf)
