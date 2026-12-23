"""Treasure trail: a forest camp, a winding path past five clues, a stream, a
ruin and a treasure chest on the hill."""

from __future__ import annotations

import numpy as np

from starters.kit import World, blobs, manifest
from voxel import noise, planks

ABOUT = {
    "title": "Treasure trail",
    "line": "Five clues to a hidden chest",
    "about": "A walk through a forest with a clue at every stop. Each one leads to the next, and the last one opens the "
             "treasure. Good for one person or a whole party.",
    "kind": "place",
    "players": [1, 16],
    "yours": [
        {"text": "Write your own clues", "piece": "clue1"},
        {"text": "Hide the stops somewhere new", "piece": "stop3"},
        {"text": "Change what the ranger says", "piece": "ranger"},
    ],
}

HALF = 24.0
# The path, by way of every stop: x, z and the height it has there.
PATH = ((0, 19.5, 0), (0, 13.5, 0), (-6, 10.5, 0.5), (-12.5, 8, 0.75), (-14.5, 1.5, 1.0), (-9.5, -2.5, 0.75), (-3.5, 0.5, 0.25),
        (3.0, 1.0, 0.25), (8.5, 3.5, 0.5), (14, 1.0, 1.0), (16.0, -5.5, 1.75), (11.5, -10.5, 2.5), (5.0, -12.5, 3.25),
        (-1.0, -14.0, 4.0))
STOPS = (
    ((-6.5, 9.0), "Clue 1. Look for the ring of mushrooms."),
    ((-15.25, 3.5), "Clue 2. Something old is still standing past the bend."),
    ((-9.75, -4.75), "Clue 3. Cross the water and turn left at the big tree."),
    ((9.5, 5.5), "Clue 4. Follow the lanterns up the hill."),
    ((12.75, -8.5), "Clue 5. The highest place has the best view."),
)
NEXT = ("Found it! Now for the mushrooms.", "Well spotted. An old ruin is next.", "Good eyes. Over the bridge with you!",
        "Nearly there. Follow the lanterns.", "That was the last clue. Climb to the top and open the chest!")


def make():
    w = World(HALF, HALF, top=12.0, bottom=-1.25, detail_top=8.0, detail_bottom=-0.5)
    g = w.g
    x, z = w.columns()
    shape = np.broadcast(x, z).shape

    def dist(cx, cz):
        return np.hypot(x - cx, z - cz)

    # The land, in metres: soft hills, a high one at the back, a stream bed.
    land = np.zeros(shape) + 0.25
    for cx, cz, r, up in ((-1.5, -15, 12.5, 4.6), (15, -9, 10, 2.4), (-16, 3, 10, 1.4), (-14, 17, 8, 1.6), (15, 15, 9, 1.5),
                          (-17, -15, 10, 2.6), (20, 3, 6, 1.0)):
        land = np.maximum(land, up * (1 - np.clip(dist(cx, cz) / r, 0, 1) ** 2) ** 1.0)
    near = np.full(shape, 99.0)
    level = np.zeros(shape)
    for (x0, z0, y0), (x1, z1, y1) in zip(PATH, PATH[1:]):
        t = np.clip(((x - x0) * (x1 - x0) + (z - z0) * (z1 - z0)) / ((x1 - x0) ** 2 + (z1 - z0) ** 2), 0, 1)
        off = np.hypot(x - x0 - t * (x1 - x0), z - z0 - t * (z1 - z0))
        level = np.where(off < near, y0 + t * (y1 - y0), level)
        near = np.minimum(near, off)
    # Beside the path the land comes down (or up) to it gently.
    blend = np.clip((near - 1.25) / 3.0, 0, 1)
    land = level * (1 - blend) + land * blend
    clearing = dist(0, 16.5) < 5.5
    land = np.where(clearing, np.clip(land, 0, 0.12), land)
    top = dist(-1.5, -15.0) < 3.4
    land = np.where(top, 4.0, land)
    bend = 1.6 * np.sin(z * 0.22) + 0.8 * np.sin(z * 0.5 + 1)
    stream = np.abs(x - 0.25 - bend * np.clip((z + 12) / 6, 0, 1))
    wet = (z < 12.0) & (z > -9.0)
    land = np.where(wet & (stream < 2.6), np.minimum(land, 0.0), land)
    bed = wet & (stream < 1.6)
    bed = np.repeat(np.repeat(bed[1::2, 1::2], 2, axis=0), 2, axis=1)
    land = np.where(bed, -0.75, land)
    # Steps of half a metre across: a hill people climb without thinking, and
    # a quarter of the boxes for them to stand on.
    h = np.round((land + 1.25) / 0.25).astype(int)
    h = np.repeat(np.repeat(h[1::2, 1::2], 2, axis=0), 2, axis=1)

    grass = g.cols("#5f9a4c", "#6aa556", "#568f46")
    soil = g.cols("#7a5b40", "#6d5038")
    path = g.cols("#c9a878", "#bd9b6b")
    stone = g.cols("#8f8a80", "#827d74")
    onpath = (near < 0.95) & ~bed
    pebbles = bed | (wet & (stream < 2.0))

    def crown(ix, iy, iz):
        full = np.broadcast(ix, iy, iz).shape
        ix, iz = ix // 2, iz // 2
        out = np.where(np.broadcast_to(onpath[:, None, :], full), blobs(path, 3, seed=62)(ix, iy, iz),
                       blobs(grass, 4, seed=61)(ix, iy, iz))
        return np.where(np.broadcast_to(pebbles[:, None, :], full), noise(stone, seed=63)(ix, iy, iz), out)

    w.terrain(h, crown, blobs(soil, 5, seed=64))
    water = g.col("#3a9cc0", "water", flow=(0.0, 0.35))
    iy = slice(g.index((0, -0.5, 0))[1], g.index((0, -0.25, 0))[1])
    column = g.v[:, iy, :]
    column[(column == 0) & bed[:, None, :]] = water

    _bridge(w)
    _camp(w)
    _ruin(w, -8.5, -6.5)
    _great_tree(w, 5.75, 6.5)
    _lookout(w)
    _wood(w, near, stream, wet)

    s = w.finish()
    s.spawn("start", "Camp", w.on(1.5, 17.5))
    s.game = {
        "title": "Treasure trail",
        "round": {"seconds": 1800, "players": 1, "wait": 3},
        "win": {"by": "first", "target": 1},
        "counters": [{"name": "clues", "title": "Clues", "icon": "map", "each": True}],
        "rules": [
            {"when": {"on": "round_start"}, "then": [
                {"do": "toast", "text": "Follow the path and stand on the stones to collect five clues."}]},
            {"when": {"on": "press", "button": "chest"},
             "if": [{"is": "counter", "counter": "clues", "than": "below", "value": len(STOPS)}],
             "then": [{"do": "toast", "who": "player", "text": "It is locked. Find all five clues first."}]}],
    }
    for i, ((cx, cz), text) in enumerate(STOPS):
        nx, nz = _path_beside(cx, cz)
        turn = round(float(np.degrees(np.arctan2(nx - cx, nz - cz))) / 45) * 45 % 360
        s.piece("sign_board", f"clue{i + 1}", w.on(cx, cz), turn, text=text, colour="#6e4c35")
        s.piece("pad", f"stop{i + 1}", w.on(nx, nz), colour="#f0c850", step_on={
            "if": [{"is": "counter", "counter": "clues", "than": "exactly", "value": i}],
            "then": [{"do": "counter", "counter": "clues", "change": "add", "by": 1}, {"do": "sound", "sound": "coin"},
                     {"do": "toast", "who": "player", "text": NEXT[i]}]})
    s.piece("button", "chest", w.on(-1.5, -14.5), 0, prompt="Open the chest", colour="#f0c850", press={
        "if": [{"is": "counter", "counter": "clues", "than": "above", "value": len(STOPS) - 1}],
        "then": [{"do": "sound", "sound": "fanfare"}, {"do": "points", "who": "player", "by": 1}]})
    s.piece("npc", "ranger", w.on(-2.0, 15.0), 200, title="Fern", look="builtin:bo", lines=[
        "Welcome to the trail! There are five clues out there.", "Stand on the yellow stone beside each sign to collect it.",
        "The chest at the top opens when you have all five."])
    s.piece("portal", "home", w.on(4.0, 19.5), 215, address="../plaza", title="Back to the plaza", frame="arch",
            surface="shimmer")
    s.view("card", (15, 11, 20), (-0.5, 0.5, -2), fov=50)
    s.view("start", (2.0, 2.2, 21.5), (-2, 1.2, 10))
    s.view("bridge", (-7.5, 3.0, 2.5), (4, 0.2, 1.5))
    s.view("ruin", (-12.5, 3.2, 0.5), (-8, 1.5, -7))
    s.view("top", (3.5, 6.4, -9.0), (-2, 4.4, -16))
    s.view("tree", (12, 3.0, 9.5), (5, 2.0, 4))
    w.camera((0, 1, 0), 30, -45, 44)
    return s, manifest(ABOUT["title"], "A walk through a forest to a hidden chest", preset="sunset", horizon="hills",
                       sky_colors={"top": "#7fb6e6", "horizon": "#ffe2bd", "ground": "#6f8f5a"},
                       sun={"yaw": 50, "elevation": 38, "color": "#ffe3b0", "energy": 1.35},
                       ambient={"color": "#dfe9d8", "energy": 0.85})


def _path_beside(cx: float, cz: float) -> tuple[float, float]:
    """The point of the path a sign stands by."""
    best, at = 99.0, (0.0, 0.0)
    for (x0, z0, _), (x1, z1, _) in zip(PATH, PATH[1:]):
        t = min(max(((cx - x0) * (x1 - x0) + (cz - z0) * (z1 - z0)) / ((x1 - x0) ** 2 + (z1 - z0) ** 2), 0), 1)
        px, pz = x0 + t * (x1 - x0), z0 + t * (z1 - z0)
        if float(np.hypot(cx - px, cz - pz)) < best:
            best, at = float(np.hypot(cx - px, cz - pz)), (round(px * 4) / 4, round(pz * 4) / 4)
    return at


def _bridge(w: World) -> None:
    g, d = w.g, w.d
    deck = planks(g.cols("#a0714a", "#94673f"), width=1, length=2, axis="z", seed=65)
    post = g.col("#6e4c35")
    x0, x1 = -2.5, 4.5
    n = round((x1 - x0) / 0.25)
    for i in range(n):  # a little hump
        up = 0.25 * round(2.4 * np.sin(np.pi * (i + 0.5) / n))
        x = x0 + 0.25 * i
        g.box((x, 0.0 + up, -0.25), (x + 0.25, 0.25 + up, 1.75), deck)
        for z in (-0.25, 1.625):
            d.box((x, 1.0 + up, z), (x + 0.25, 1.125 + up, z + 0.125), d.col("#7a5439"))
        if i % 6 == 2 or i in (0, n - 1):
            for z in (-0.25, 1.5):
                g.box((x, up, z), (x + 0.25, 1.0 + up, z + 0.25), post)


def _camp(w: World) -> None:
    for name, x, z, t in (("tent", -4.5, 18.0, 1), ("tent", -5.0, 13.5, 1), ("campfire", 0.75, 14.75, 0), ("crate_stack", 4.5, 14.5, 0),
                          ("barrel", 5.0, 16.0, 0), ("lantern", -2.75, 19.25, 0), ("signpost", 1.5, 12.0, 0)):
        w.stamp(name, *w.on(x, z), turns=t)
    log = w.g.cols("#7a5439", "#6b4930")
    for x, z, a, b, yaw in ((0.75, 13.25, 1.0, 0.25, 180), (2.5, 14.75, 0.25, 1.0, 90)):  # logs round the fire
        y = w.on(x, z)[1]
        w.g.box((x - a, y, z - b), (x + a, y + 0.5, z + b), noise(log, seed=66))
        w.seat(x, y + 0.5, z, yaw, y)


def _ruin(w: World, x: float, z: float) -> None:
    """Two broken walls, an arch and fallen stones, grown over."""
    g, f = w.g, w.f
    stone = noise(g.cols("#a39d91", "#948e83", "#b1ab9f"), seed=67)
    y = w.on(x, z)[1]
    g.box((x - 4, y - 1.0, z - 3.5), (x + 3, y, z + 0.5), stone)
    for i in range(28):  # the back wall crumbles to the right
        top = (3.5, 3.5, 3.25, 3.0, 3.0, 2.5, 2.5, 2.25, 1.75, 1.75, 1.25, 1.0, 1.0, 0.5)[i // 2]
        g.box((x - 4 + 0.25 * i, y, z - 3.5), (x - 3.75 + 0.25 * i, y + top, z - 3.0), stone)
    g.box((x - 4, y, z - 3.0), (x - 3.5, y + 2.75, z - 1.5), stone)
    g.box((x - 2.5, y + 1.0, z - 3.5), (x - 1.5, y + 2.25, z - 3.0), 0)
    for a in (-1.5, 1.25):  # an arch still up in front
        g.box((x + a, y, z - 0.25), (x + a + 0.5, y + 2.75, z + 0.25), stone)
    g.box((x - 1.75, y + 2.75, z - 0.25), (x + 2.0, y + 3.25, z + 0.25), stone)
    g.box((x - 1.0, y + 2.5, z - 0.25), (x - 0.75, y + 2.75, z + 0.25), stone)
    g.box((x + 1.0, y + 2.5, z - 0.25), (x + 1.25, y + 2.75, z + 0.25), stone)
    for dx, dz, a, b in ((2.5, -1.0, 0.5, 0.5), (0.5, -2.25, 0.75, 0.25), (-2.75, 0.75, 0.5, 0.25)):
        g.box((x + dx, y, z + dz), (x + dx + a, y + 0.5, z + dz + b), stone)
    ivy = noise(f.cols("#4f8c46", "#5f9f50"), seed=68)
    for dx, y0, y1 in ((-3.5, 1.0, 3.5), (-3.25, 2.0, 3.5), (-3.0, 1.5, 3.25), (-0.75, 1.25, 2.5), (-0.5, 1.75, 2.5)):
        f.box((x + dx, y + y0, z - 3.0), (x + dx + 0.25, y + y1, z - 2.75), ivy)
    f.box((x - 1.75, y + 3.25, z - 0.25), (x - 0.25, y + 3.5, z + 0.25), ivy)
    f.box((x - 1.75, y + 2.0, z + 0.25), (x - 1.25, y + 3.25, z + 0.5), ivy)


def _great_tree(w: World, x: float, z: float) -> None:
    """The big tree by the bridge, with roots, a door for somebody small and
    a swing's worth of branches."""
    g, f, d = w.g, w.f, w.d
    y = w.on(x, z)[1]
    bark = noise(g.cols("#7a5738", "#6c4c30", "#85603f"), seed=69)
    for i in range(22):
        r = 1.75 if i < 6 else 1.6 - 0.05 * (i - 6)
        g.cylinder((x, y + 0.25 * i, z), r, 0.25, bark)
    for dx, dz in ((2, 0.5), (-1.75, 1.0), (0.5, -2.0), (-1.0, -1.75)):
        g.box((x + dx * 0.6 - 0.25, y, z + dz * 0.6 - 0.25), (x + dx * 0.6 + 0.5, y + 0.5, z + dz * 0.6 + 0.5), bark)
        g.box((x + dx - 0.25, y, z + dz - 0.25), (x + dx + 0.25, y + 0.25, z + dz + 0.25), bark)
    leaf = f.cols("#4f8f3f", "#5a9d48", "#68ab53")
    for i, (dx, dy, dz, r) in enumerate(((0, 7.2, 0, 3.0), (2.2, 6.0, 0.8, 2.0), (-2.1, 6.2, -0.6, 2.1), (0.4, 6.0, 2.2, 1.8),
                                         (-0.4, 5.9, -2.2, 1.9))):
        f.ellipsoid((x + dx, y + dy, z + dz), (r, r * 0.75, r), blobs(leaf, 3, seed=70 + i))
    d.box((x - 0.5, y, z + 1.25), (x + 0.5, y + 1.25, z + 1.75), d.col("#a8443e"))
    d.box((x + 0.25, y + 0.5, z + 1.75), (x + 0.375, y + 0.625, z + 1.875), d.col("#e8c15a"))
    d.box((x - 0.625, y, z + 1.25), (x - 0.5, y + 1.375, z + 1.875), d.col("#5a3f2a"))
    d.box((x + 0.5, y, z + 1.25), (x + 0.625, y + 1.375, z + 1.875), d.col("#5a3f2a"))
    d.box((x - 0.625, y + 1.25, z + 1.25), (x + 0.625, y + 1.375, z + 1.875), d.col("#5a3f2a"))


def _lookout(w: World) -> None:
    """The hilltop: standing stones round the chest."""
    g = w.g
    stone = noise(g.cols("#a39d91", "#948e83", "#b1ab9f"), seed=71)
    for dx, dz, tall in ((-2.75, 0.5, 2.0), (-2.0, -2.0, 2.75), (0.5, -2.75, 3.0), (2.5, -1.25, 2.25)):
        x, y, z = w.on(-1.5 + dx, -15 + dz)
        g.box((x - 0.375, y, z - 0.25), (x + 0.375, y + tall, z + 0.25), stone)
    x, y, z = w.on(-1.5, -16.0)  # the chest behind the button
    wood, band = planks(g.cols("#8a5a34", "#7b4e2b"), width=1, length=4, axis="x", seed=72), g.col("#e0b04a")
    g.box((x - 1.0, y, z - 0.5), (x + 1.0, y + 0.75, z + 0.25), wood)
    g.box((x - 1.0, y + 0.75, z - 0.5), (x + 1.0, y + 1.0, z + 0.0), wood)
    for a in (-0.75, 0.5):
        g.box((x + a, y, z - 0.5), (x + a + 0.25, y + 1.0, z + 0.25), band, mode="replace")
    g.box((x - 1.0, y + 0.5, z - 0.5), (x + 1.0, y + 0.75, z + 0.25), band, mode="replace")


def _wood(w: World, near, stream, wet) -> None:
    """Trees, bushes and flowers wherever nothing else is, thicker at the rim."""
    rng = np.random.default_rng(640)
    g = w.g
    busy = [(0, 16.5, 5.0), (-8.5, -7.5, 5.0), (5.75, 6.5, 4.5), (-1.5, -15, 4.2)] + [(cx, cz, 1.8) for (cx, cz), _ in STOPS]
    placed: list[tuple[float, float, float]] = []

    def free(x: float, z: float, r: float, path: float) -> bool:
        i, _, k = g.index((x, 0, z))
        return (near[i, k] > path and not (wet[0, k] and stream[i, k] < 2.2 + r * 0.4)
                and all(np.hypot(x - a, z - b) > c + r * 0.6 for a, b, c in busy)
                and all(np.hypot(x - a, z - b) > c + r for a, b, c in placed))

    trees = ("oak", "pine", "pine", "birch", "oak", "small_tree")
    tries = 0
    while len(placed) < 26 and tries < 3000:
        tries += 1
        x, z = (round(float(v) * 4) / 4 for v in rng.uniform(-HALF + 2.5, HALF - 2.5, 2))
        rim = max(abs(x), abs(z)) > 15
        if (rim or rng.random() < 0.35) and free(x, z, 1.7, 2.6):
            w.stamp(trees[int(rng.integers(len(trees)))], *w.on(x, z), turns=int(rng.integers(4)))
            placed.append((x, z, 1.7))
    small = ("bush", "flowers_red", "flowers_yellow", "tall_grass", "tall_grass", "mushrooms", "rock", "flowers_blue")
    count = 0
    while count < 44 and tries < 9000:
        tries += 1
        x, z = (round(float(v) * 4) / 4 for v in rng.uniform(-HALF + 1.5, HALF - 1.5, 2))
        if free(x, z, 0.5, 1.8):
            w.stamp(small[int(rng.integers(len(small)))], *w.on(x, z), turns=int(rng.integers(4)))
            placed.append((x, z, 0.6))
            count += 1
    for a in range(9):  # the ring of mushrooms
        x, z = -16.75 + 1.25 * np.cos(a * 0.698), 5.75 + 1.25 * np.sin(a * 0.698)
        w.stamp("mushrooms", *w.on(round(x * 4) / 4, round(z * 4) / 4), turns=a % 4)
    for x, z in ((14.75, -1.25), (17.0, -3.5), (14.75, -7.75), (9.5, -9.75), (6.5, -11.0), (2.5, -12.0)):
        w.stamp("lantern", *w.on(x, z))
