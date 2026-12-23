"""Coin rush: an island with a hill, a waterfall into a rock pool, an islet over
a plank bridge and a jetty. Everyone for themselves, first to 20 coins."""

from __future__ import annotations

import numpy as np

from starters.kit import World, blobs, manifest
from voxel import noise, planks, stripes

ABOUT = {
    "title": "Coin rush",
    "line": "First to 20 coins",
    "about": "An island full of coins and everyone for themselves. Climb the hill, run out on the jetty, look behind "
             "the waterfall: the first to 20 wins.",
    "kind": "game",
    "players": [2, 16],
    "yours": [
        {"text": "Move the coins and add more", "piece": "coins"},
        {"text": "Set how many coins win", "game": "win.target"},
        {"text": "Build your own hiding places", "tool": "blocks"},
    ],
}

HALF = 21.0
SEA = -0.25  # the water's top
STAIR = ((3.0, -4.5, 0.25), (0.0, -7.5, 1.75), (-2.5, -9.75, 2.5), (-4.75, -8.75, 3.25))

COINS = [(0, 9), (-3, 10.5), (3.5, 10), (0.25, 14), (0.25, 17), (0.25, 19.5), (-8, 7.5), (-10.5, 4), (-12.5, 0.5),
         (-13, -4), (-3.25, -6.5), (-7.25, -6), (-5, -3), (-1.25, -8.75), (2.5, -11), (6.5, -8.5), (4.0, -3.5), (8.0, -4), (10, 0),
         (8, 4.5), (5.5, 6.5), (12.5, 4.25), (14.25, 4.25), (16, 4.25), (18, 3), (18, 6), (-8.5, 2.5), (-3, 4), (3, 3.0),
         (0, 0.25), (-9.5, -9.5), (-5, -12.5), (10.5, -3.0), (5.25, 1.0), (-6.5, 11), (7, 9.5)]


def make():
    w = World(HALF, HALF, top=8.0, bottom=-1.0)
    g = w.g
    sand = g.cols("#ecdcae", "#e6d3a0", "#f1e3ba")
    grass = g.cols("#7fb560", "#88bf69", "#74a956")
    rock = g.cols("#9a938a", "#8b847c", "#a59e94")
    bed = g.cols("#d9c998", "#9fc3b0", "#5fa9b8", "#3f93b4")
    sea = g.col("#2388bf", "water", flow=(0.05, 0.02))
    fall = g.col("#8fd8f0", "water", flow=(0.0, 0.6))

    # Heights in cubes over y = -1: 4 is the ground people stand on.
    x, z = w.columns()

    def dist(cx, cz, sx=1.0, sz=1.0):
        return np.sqrt(((x - cx) / sx) ** 2 + ((z - cz) / sz) ** 2)

    shore = np.minimum.reduce([dist(0, 0, 1.2, 1.0) / 11.5, dist(-8, 3) / 8.0, dist(7, 5) / 7.5, dist(2, 8) / 6.0,
                               dist(5, -8) / 6.5, dist(-5, -8) / 8.5])
    islet = dist(18, 4.5) / 3.4
    h = np.full(np.broadcast(x, z).shape, 1)
    for edge, level in ((1.14, 2), (1.05, 3), (0.94, 4)):
        h = np.where((shore < edge) | (islet < edge * 1.05), level, h)
    h = np.where((shore < 0.74), 5, h)  # the grass is a step up from the beach
    # The hill: two rock shelves whose south edges make one sheer cliff for the
    # waterfall, and a stair cut into the east side.
    turn = np.arctan2(z + 7, x + 5.5)
    wobble = 0.35 * np.sin(3 * turn + 1) + 0.25 * np.sin(5 * turn)
    h = np.where(dist(-5.75, -8.0) < 6.3 + wobble, 11, h)
    h = np.where(dist(-5.25, -5.75) < 3.8 + 0.6 * wobble, 17, h)
    for (x0, z0, y0), (x1, z1, y1) in zip(STAIR, STAIR[1:]):
        along = np.clip(((x - x0) * (x1 - x0) + (z - z0) * (z1 - z0)) / ((x1 - x0) ** 2 + (z1 - z0) ** 2), 0, 1)
        off = np.hypot(x - x0 - along * (x1 - x0), z - z0 - along * (z1 - z0))
        h = np.where(off < 0.9, np.round((y0 + along * (y1 - y0) + 1) / 0.25).astype(int), h)
    grassy = shore < 0.74

    def top(ix, iy, iz):
        s = blobs(sand, 6, seed=31)(ix, iy, iz)
        green = blobs(grass, 6, seed=32)(ix, iy, iz)
        return np.where(np.broadcast_to(grassy[:, None, :], np.broadcast(ix, iy, iz).shape), green, s)

    def side(ix, iy, iz):
        r = blobs(rock, 3, seed=33)(ix, iy, iz)
        s = blobs(sand, 6, seed=31)(ix, iy, iz)
        return np.where(iy >= 5, r, np.broadcast_to(s, np.broadcast(ix, iy, iz).shape))

    w.terrain(h, top, side)
    deep = np.minimum(shore, islet)
    floor = g.v[:, 0, :]
    for edge, c in ((1.14, bed[0]), (1.3, bed[1]), (1.55, bed[2]), (99, bed[3])):  # deeper blue further out
        floor[(floor == 0) & (deep < edge)] = c
    g.box((-HALF, -0.75, -HALF), (HALF, SEA, HALF), sea, mode="empty")

    _waterfall(w, rock, fall)
    _jetty(w)
    _bridge(w)

    # Rocks along the shore and a cairn on top.
    for cx, cz, r in ((-14.25, -3, 1.2), (12.5, -6.5, 1.0), (-11, 10, 0.9), (9.5, 11.25, 0.8), (-1.5, -14.75, 1.3),
                      (15.5, 7.5, 0.6), (19.75, 1.75, 0.6), (-16.5, 6, 0.7), (14.5, -12, 0.9)):
        y = w.on(cx, cz)[1]
        g.ellipsoid((cx, y, cz), (r, r * 0.9, r * 0.85), blobs(rock, 3, seed=35))
    for name, cx, cz, t in (("palm", -8.5, 9.0, 0), ("palm", 5.5, 11.0, 1), ("palm", 12.25, 1.5, 2), ("palm", -14, 3.5, 3),
                            ("palm", 8.5, -11.0, 0), ("palm", 19.0, 4.75, 1), ("palm", 10.75, 7.5, 3), ("palm", -12.5, -9.5, 2),
                            ("bush", -10, 1.0, 0), ("bush", 8, 1.75, 0), ("bush", 3.0, -8.0, 0), ("bush", 4.5, 4.5, 0),
                            ("hut", 8.25, -1.0, 3), ("campfire", 3.25, 0.25, 0), ("deck_chair", -5.25, 10.25, 0),
                            ("deck_chair", -3.25, 10.75, 0), ("crate_stack", 2.75, 12.5, 1), ("barrel", 4.25, 12.75, 0),
                            ("flowers_red", -4, 5.0, 0), ("flowers_yellow", 1.5, 5.5, 0), ("flowers_red", 5.5, -5.5, 1),
                            ("tall_grass", -10, -0.5, 0), ("tall_grass", 6.5, 3, 0), ("tall_grass", -1.5, 7, 0)):
        w.stamp(name, *w.on(cx, cz), turns=t)

    s = w.finish()
    s.spawn("start", "Beach", w.on(0, 11.5))
    first, *more = [w.on(cx, cz, below=2.0 if (cx, cz) == (-5, -3) else 99) for cx, cz in COINS]
    s.piece("pickup", "coins", first, respawn=12, more=[list(p) for p in more])
    s.piece("round_board", "scores", w.on(-7.0, 6.75), 40)
    s.piece("sign_board", "welcome", w.on(4.0, 7.5), -40, text="First to 20 coins wins. There are some behind the waterfall!",
            colour="#8a5a3a")
    s.piece("portal", "home", w.on(-9.25, 11.25), 135, address="../plaza", title="Back to the plaza", frame="arch",
            surface="shimmer")
    s.game = {
        "title": "Coin rush",
        "round": {"seconds": 240, "players": 2},
        "win": {"by": "first", "target": 20},
        "rules": [{"when": {"on": "round_start"}, "then": [{"do": "toast", "text": "Grab the coins!"}]}],
    }
    s.view("card", (2, 9.5, 22), (-1, 0, 0), fov=50)
    s.view("start", (0, 2.2, 14.5), (-1, 2.4, 0))
    s.view("pool", (-0.5, 2.6, 5.5), (-5, 1.6, -2))
    s.view("jetty", (-6, 2.5, 13), (6, 0.5, 14))
    w.camera((0, 0, 0), 38, -40, 38)
    return s, manifest(ABOUT["title"], "An island race to 20 coins", horizon="none",
                       sky_colors={"top": "#58a8ee", "horizon": "#b4e0f4", "ground": "#4aa6d0"},
                       sun={"yaw": 40, "elevation": 52, "color": "#fff3dc", "energy": 1.4})


def _waterfall(w: World, rock, fall) -> None:
    """A spring on top spills over the cliff into a round pool. Behind the
    water is a cave to hide in."""
    g, f = w.g, w.f
    stone = blobs(rock, 3, seed=36)
    front = -1.75
    g.box((-7.75, 0.0, -5.0), (-2.25, 2.75, front), stone)  # the cliff is a shell: fill it, then dig the cave
    g.box((-6.5, 0.25, -4.25), (-3.5, 2.25, front), 0)
    g.box((-6.25, 2.25, -3.75), (-3.75, 2.5, front), 0)
    for x0, x1, top in ((-7.0, -5.75, 3.75), (-4.25, -3.0, 3.5)):  # rocks the water runs between
        g.box((x0, 0.25 if top > 3.6 else 2.25, front - 1.0), (x1, top, front + 0.25), stone)
    g.ellipsoid((-7.25, 0.25, front + 0.5), (1.0, 1.0, 0.8), stone, mode="empty")
    g.ellipsoid((-2.5, 0.25, front + 0.25), (0.9, 0.7, 0.7), stone, mode="empty")
    g.box((-5.75, 3.0, -5.75), (-4.25, 3.25, front), fall)
    g.cylinder((-5.0, 3.0, -6.0), 1.0, 0.25, fall)
    px, pz = -5.0, 0.5  # the pool
    g.cylinder((px, -0.25, pz), 2.75, 0.25, stone)
    g.ring((px, 0.0, pz), 2.25, 2.75, 0.5, stone)
    g.cylinder((px, 0.0, pz), 2.25, 0.5, 0)
    g.box((-6.5, 0.0, front), (-3.5, 0.25, -1.0), stone)
    g.cylinder((px, 0.0, pz), 2.25, 0.25, fall)
    g.box((-5.75, 0.25, front), (-4.25, 3.25, front + 0.25), fall)
    vine = noise(f.cols("#4f8c46", "#5f9f50"), seed=39)
    for x, drop in ((-8.5, 1.0), (-8.0, 1.75), (-7.5, 1.25), (-2.5, 1.5), (-2.0, 1.0), (-3.0, 0.75)):
        top = w.on(x + 0.125, front - 0.625)[1]
        f.box((x, max(top - drop, 0.25), front), (x + 0.25, top, front + 0.25), vine)


def _jetty(w: World) -> None:
    g, d = w.g, w.d
    deck = planks(g.cols("#a8794f", "#9a6c44", "#b38659"), width=1, length=3, axis="x", seed=37)
    post = g.col("#6e4c35")
    g.box((-0.75, -0.25, 11.75), (1.25, 0.0, 20.5), deck)
    g.box((-2.25, -0.25, 18.5), (2.75, 0.0, 20.5), deck)
    for z in (13.0, 15.5, 18.0):
        for x in (-1.0, 1.25):
            g.box((x, -1, z), (x + 0.25, 0.75, z + 0.25), post)
    # A little sailing boat tied up beside it.
    hull, trim, sail = g.col("#c4483e"), g.col("#f4ecdc"), stripes(g.cols("#f8f3e6", "#f0b440"), width=3, axis="y")
    x, z = 4.75, 16.0
    for i, (half, dz) in enumerate(((0.5, 1.5), (0.75, 1.75), (1.0, 2.0))):
        g.box((x - half, -0.5 + 0.25 * i, z - dz), (x + half, -0.25 + 0.25 * i, z + dz), hull if i < 2 else trim)
    g.box((x - 0.5, -0.0, z - 1.5), (x + 0.5, 0.25, z + 1.5), 0)
    g.box((x - 0.25, -0.25, z - 0.25), (x, 4.5, z), post)
    for i in range(10):
        g.box((x - 0.25, 1.0 + 0.3125 * i, z), (x, 1.375 + 0.3125 * i, z + 0.25 + 0.1875 * (10 - i)), sail)
    d.box((1.25, 0.5, 15.5), (3.875, 0.625, 15.625), d.col("#e8dcc0"))


def _bridge(w: World) -> None:
    """Planks and rope over to the islet."""
    g, d = w.g, w.d
    deck = planks(g.cols("#a8794f", "#9a6c44"), width=1, length=2, axis="z", seed=38)
    post, rope = g.col("#6e4c35"), d.col("#e0cfa4")
    x0, x1, z0, z1 = 10.75, 15.75, 3.5, 5.0
    g.box((x0, 0.0, z0), (x1, 0.25, z1), deck)
    for z in (z0 - 0.25, z1):
        for x in (x0, x0 + 2.375, x1 - 0.25):
            g.box((x, -0.5, z), (x + 0.25, 1.25, z + 0.25), post)
        d.box((x0, 1.0, z + 0.0625), (x1, 1.125, z + 0.1875), rope)
        d.box((x0, 0.625, z + 0.0625), (x1, 0.75, z + 0.1875), rope)
