"""Team arena: a walled court between two forts. Two teams hold the round dais
in the middle; walls and crates to hide behind, and a bridge along each side to
come at it from above."""

from __future__ import annotations

from starters.kit import World, blobs, manifest
from voxel import planks, slabs, stripes

ABOUT = {
    "title": "Team arena",
    "line": "Two teams, hold the middle",
    "about": "Red and blue race to the middle and hold it. The team with more time in the ring when the clock runs out wins.",
    "kind": "game",
    "players": [2, 16],
    "yours": [
        {"text": "Name your two teams", "game": "teams"},
        {"text": "Set how long a round lasts", "game": "round.seconds"},
        {"text": "Write your own welcome sign", "piece": "welcome"},
    ],
}

RED = {"main": "#d9464b", "dark": "#a8343c", "floor": ("#c9706a", "#c26660"), "wood": ("#8a4a40", "#7c4038")}
BLUE = {"main": "#3e78e6", "dark": "#2c58b4", "floor": ("#6f8fcb", "#6686c2"), "wood": ("#41558a", "#394c7e")}
HX, HZ = 27.0, 20.0  # the ground
CX, CZ = 18.0, 11.0  # the court inside the walls


def make():
    w = World(HX, HZ, top=9.0)
    g = w.g
    grass = g.cols("#7fb069", "#86b56e", "#78a963")
    stone = g.cols("#d8cbb4", "#cfc1a8")
    wall = g.cols("#c4b498", "#b9a88b")
    cap = g.col("#e9dfcb")
    sand = g.cols("#e4d2a0", "#dfcc98")
    iron = g.col("#3f434d")

    g.box((-HX, -0.25, -HZ), (HX, 0, HZ), blobs(grass, 7, seed=1))
    # The court: red and blue halves, sand between them, white lines.
    g.box((-CX, -0.25, -CZ), (CX, 0, CZ), blobs(sand, 5, seed=2))
    for s, team in ((-1, RED), (1, BLUE)):
        g.box((s * 6, -0.25, -CZ), (s * CX, 0, CZ), slabs(g.cols(*team["floor"]), size=8, seed=3))
        g.box((s * 6, -0.25, -CZ), (s * 6.25, 0, CZ), cap)
    g.box((-2, -0.25, CZ), (2, 0, HZ), slabs(stone, size=4, seed=4))

    # The wall round it, with a gate to the south.
    for x0, z0, x1, z1 in ((-CX - 0.5, -CZ - 0.5, CX + 0.5, -CZ), (-CX - 0.5, CZ, -2, CZ + 0.5), (2, CZ, CX + 0.5, CZ + 0.5),
                           (-CX - 0.5, -CZ, -CX, CZ), (CX, -CZ, CX + 0.5, CZ)):
        g.box((x0, 0, z0), (x1, 1.0, z1), slabs(wall, size=4, seed=5))
        g.box((x0, 1.0, z0), (x1, 1.25, z1), cap)

    _dais(w)
    for s, team in ((-1, RED), (1, BLUE)):
        _fort(w, s, team)
        _cover(w, s)
        _stand(w, s)
    _bridge(w, -1)
    _bridge(w, 1)
    _gate(w)

    # Light masts at the corners of the court.
    lamp = g.glow("#fff3d6")
    for sx in (-1, 1):
        for sz in (-1, 1):
            x, z = sx * (CX + 1.5), sz * (CZ + 1.5)
            g.box((x - 0.5, 0, z - 0.5), (x + 0.5, 0.5, z + 0.5), wall[1])
            g.box((x - 0.25, 0.5, z - 0.25), (x + 0.25, 7.0, z + 0.25), iron)
            g.box((x - 1.25, 7.0, z - 0.25), (x + 1.25, 8.25, z + 0.25), iron)
            g.box((x - 1.0, 7.25, z - sz * 0.25), (x + 1.0, 8.0, z - sz * 0.5), lamp)

    for name, x, z in (("oak", -23.5, -16), ("oak", 23.5, 15.5), ("birch", 24.5, -15), ("birch", -24.5, 13),
                       ("pine", -24, 4), ("pine", 24.5, 3), ("small_tree", -23, -7), ("small_tree", 23, -6),
                       ("oak", -8.5, 17.25), ("small_tree", 9, 17.5), ("birch", 13.5, 17.25), ("pine", -15, 17)):
        w.stamp(name, x, 0, z)
    for x, z in ((-22, 17.5), (21, -17), (-5, 14), (6.75, 13.5), (18, 17.5), (-21.5, -1)):
        w.stamp("bush", x, 0, z)
    for x, z, name in ((-6.5, 15.5, "flowers_red"), (6.5, 15.5, "flowers_blue"), (-4, 17.5, "flowers_yellow"),
                       (3.75, 17.5, "flowers_yellow")):
        w.stamp(name, x, 0, z)

    s = w.finish()
    s.spawn("start", "Gate", (0, 0, 17.5))
    s.piece("round_board", "scores", (0, 0.0, -CZ - 1.0))
    s.piece("zone", "middle", (0, 0.5, 0), width=6, height=4)
    for team, sx, yaw in (("team1", -1, 270), ("team2", 1, 90)):
        colour = "red" if sx < 0 else "blue"
        for i, z in enumerate((-3.0, 3.0)):
            s.piece("team_start", f"{colour}{i + 1}", (sx * 15.5, 1.0, z), yaw, team=team)
    s.piece("sign_board", "welcome", (4.5, 0, 14.25), 0, text="Hold the middle! Stand in the ring to score.",
            colour="#2f3a4a")
    s.piece("portal", "home", (-4.75, 0, 18.75), 180, address="../plaza", title="Back to the plaza", frame="arch")
    s.game = {
        "title": "Hold the middle",
        "teams": [{"name": "Red", "colour": "#e5484d"}, {"name": "Blue", "colour": "#3e7bfa"}],
        "round": {"seconds": 180, "players": 2},
        "rules": [
            {"when": {"on": "round_start"}, "then": [{"do": "toast", "text": "Get to the ring!"}]},
            {"when": {"on": "every", "seconds": 1}, "if": [{"is": "only_in", "zone": "middle"}],
             "then": [{"do": "points", "who": "team", "by": 1}]},
        ],
    }
    s.view("card", (11, 17, 27), (0, -1.0, 0.5), fov=48)
    s.view("start", (0, 1.7, 18.5), (0, 1.6, 0))
    s.view("middle", (-13, 3.2, 5.0), (0, 0.8, -1.0))
    s.view("fort", (3, 2.2, 7), (15, 2.0, -1))
    w.camera((0, 0, 0), 35, -42, 40)
    sun = {"yaw": 48, "elevation": 38, "color": "#ffe2b8", "energy": 1.35}
    return s, manifest(ABOUT["title"], "Two teams hold the ring in the middle of the court", horizon="trees", sun=sun,
                       ambient={"color": "#dfe6ff", "energy": 0.65})


def _dais(w: World) -> None:
    g = w.g
    pale, mid = g.cols("#efe4cc", "#e6d9bd"), g.cols("#cdbb98", "#c4b18d")
    g.cylinder((0, 0, 0), 4.75, 0.25, blobs(mid, 4, seed=8))
    g.cylinder((0, 0, 0), 4.0, 0.5, blobs(pale, 4, seed=9))
    g.ring((0, 0.25, 0), 3.0, 3.25, 0.25, g.col("#d9a441"))
    # Four stubs with a gold cap to duck behind, clear of the ways in.
    for sx in (-1, 1):
        for sz in (-1, 1):
            x, z = sx * 3.75, sz * 3.75
            g.box((x - 0.5, 0, z - 0.5), (x + 0.5, 1.5, z + 0.5), slabs(g.cols("#c4b498", "#b9a88b"), size=2, seed=6))
            g.box((x - 0.5, 1.5, z - 0.5), (x + 0.5, 1.75, z + 0.5), g.col("#d9a441"))


def _fort(w: World, s: int, team: dict) -> None:
    """A team's end: a deck they start on, steps down to the court, a wall behind
    with battlements, a tower at each corner and long banners."""
    g, d = w.g, w.d
    stone = slabs(g.cols("#b7aa94", "#ab9e87"), size=4, seed=11)
    main, dark = g.col(team["main"]), g.col(team["dark"])
    deck = planks(g.cols(*team["wood"]), width=2, length=14, axis="z", seed=12)

    def box(x0, y0, z0, x1, y1, z1, fill):  # x counts from the middle outwards
        g.box((s * x0, y0, z0), (s * x1, y1, z1), fill)

    box(13.5, 0, -6, 18, 0.75, 6, stone)
    box(13.5, 0.75, -6, 18, 1.0, 6, deck)
    for i in range(3):  # wide steps in front
        box(12.75 + 0.25 * i, 0, -2.5, 13.5, 0.25 + 0.25 * i, 2.5, stone)
    for z0, z1 in ((-6, -2.5), (2.5, 6)):  # rails beside the steps
        box(13.5, 1.0, z0, 13.75, 1.75, z1, dark)
        box(13.5, 1.75, z0, 13.75, 2.0, z1, main)
    box(17.5, 1.0, -6, 18.5, 4.0, 6, stone)
    for k in range(6):
        z = -5.75 + 2.25 * k
        box(17.5, 4.0, z - 0.25, 18.5, 4.75, z + 0.75, stone)
    for z in (-6.5, 6.5):
        box(16.5, 0, z - 1.25, 19, 5.5, z + 1.25, stone)
        box(16.25, 5.5, z - 1.5, 19.25, 5.75, z + 1.5, g.col("#e9dfcb"))
        for j in range(5):  # a stepped roof in the team's colour
            box(16.5 + 0.25 * j, 5.75 + 0.25 * j, z - 1.25 + 0.25 * j, 19 - 0.25 * j, 6.0 + 0.25 * j, z + 1.25 - 0.25 * j,
                main if j % 2 == 0 else dark)
        box(16.25, 2.75, z - 0.25, 16.5, 4.0, z + 0.25, g.col("#2f3340"))  # an arrow slit
    # Banners between the towers, with a pale mark: a circle or a square.
    pale = d.col("#fff6e2")
    cloth, hem = d.col(team["main"]), d.col(team["dark"])
    x0, x1 = s * 17.5, s * 17.375
    for z in (-3.0, 0.0, 3.0):
        d.box((x0, 1.5, z - 0.75), (x1, 3.75, z + 0.75), cloth)
        d.box((x0, 1.25, z - 0.75), (x1, 1.5, z - 0.25), cloth)
        d.box((x0, 1.25, z + 0.25), (x1, 1.5, z + 0.75), cloth)
        d.box((x0, 3.625, z - 0.875), (x1, 3.875, z + 0.875), hem)
        for y in range(6):
            for k in range(6):
                corner = (y in (0, 5) and k in (0, 5)) if s < 0 else False
                if not corner:
                    d.box((x0, 2.25 + y * 0.125, z - 0.375 + k * 0.125),
                          (x1, 2.375 + y * 0.125, z - 0.25 + k * 0.125), pale)


def _cover(w: World, s: int) -> None:
    g = w.g
    stone, cap = slabs(g.cols("#c4b498", "#b9a88b"), size=2, seed=14), g.col("#e9dfcb")
    for z in (-1, 1):
        # A corner of wall each side of the way to the dais.
        for x0, z0, x1, z1 in ((8.0, 2.5, 8.5, 5.0), (8.5, 4.5, 10.0, 5.0)):
            a, b = (s * x0, 0, z * z0), (s * x1, 1.25, z * z1)
            g.box(a, b, stone)
            g.box((a[0], 1.25, a[2]), (b[0], 1.5, b[2]), cap)
    w.stamp("crate_stack", s * 10.75, 0, -0.25, turns=1 if s < 0 else 3)
    w.stamp("crate", s * 7.25, 0, 7.0)
    w.stamp("barrel", s * 11.5, 0, 8.5)
    w.stamp("crate", s * 12.0, 0, -8.0)
    w.stamp("barrel", s * 6.75, 0, -6.5)


def _bridge(w: World, s: int) -> None:
    """A plank bridge along a side of the court, high enough to walk under,
    with steps at both ends."""
    g = w.g
    deck = planks(g.cols("#a0714a", "#94673f", "#ab7c54"), width=1, length=2, axis="z", seed=16)
    post, z0, z1, top = g.col("#6e4c35"), s * 8.25, s * 10.25, 2.5
    g.box((-3.5, top - 0.25, z0), (3.5, top, z1), deck)
    for sx in (-1, 1):
        for i in range(9):
            y = top - 0.25 * (i + 1)
            g.box((sx * (3.5 + 0.5 * i), y - 0.25, z0), (sx * (4.0 + 0.5 * i), y, z1), deck)
            g.box((sx * (3.5 + 0.5 * i), max(y - 0.5, 0), z1 - s * 0.25), (sx * (4.0 + 0.5 * i), max(y, 0.25), z1), post)
        for z in (z0, z1 - s * 0.25):
            g.box((sx * 3.25, 0, z), (sx * 3.5, top - 0.25, z + s * 0.25), post)
    for x in (-3.5, -1.25, 1.0, 3.25):  # a rail on the wall's side only: jump off the other
        g.box((x, top, z1 - s * 0.25), (x + 0.25, top + 0.75, z1), post)
    g.box((-3.5, top + 0.75, z1 - s * 0.25), (3.5, top + 1.0, z1), post)


def _stand(w: World, s: int) -> None:
    """Benches behind the north wall for people who watch."""
    g = w.g
    x0, x1 = (3.5, 15.5) if s > 0 else (-15.5, -3.5)
    frame = slabs(g.cols("#b7aa94", "#ab9e87"), size=4, seed=17)
    seat = g.col(BLUE["main"] if s > 0 else RED["main"])
    for i in range(3):
        z = -12.75 - i * 1.25
        top = 1.0 + 0.5 * i
        g.box((x0, 0, z - 1.25), (x1, top, z), frame)
        g.box((x0, top, z - 1.0), (x1, top + 0.25, z - 0.5), g.col("#8f6340"))
        for k in range(8):
            x = x0 + 0.75 + 1.5 * k
            g.box((x - 0.25, top + 0.25, z - 1.0), (x + 0.25, top + 0.5, z - 0.5), seat)
            if i < 2 and k % 2 == 0:
                w.seat(x, top + 0.5, z - 0.75, 180, floor=top)
    # The way up at the outer end, and a striped roof on posts.
    out, step = (x1, 1) if s > 0 else (x0, -1)
    for i in range(6):
        g.box((out + step * 0.5 * i, 0, -15.25), (out + step * 0.5 * (i + 1), 1.5 - 0.25 * i, -14.0), frame)
    for x in (x0 + 0.25, x1 - 0.5):
        g.box((x, 0, -16.75), (x + 0.25, 5.0, -16.5), g.col("#3f434d"))
    colours = g.cols(BLUE["main"] if s > 0 else RED["main"], "#f4ecdc")
    for i in range(5):
        g.box((x0 - 0.5, 4.5 + 0.25 * (i // 2), -16.75 + i), (x1 + 0.5, 4.75 + 0.25 * (i // 2), -15.75 + i),
              stripes(colours, width=4, axis="x"))


def _gate(w: World) -> None:
    """The way in from the south: two posts and a beam with pennants."""
    g, d = w.g, w.d
    stone, cap = slabs(g.cols("#c4b498", "#b9a88b"), size=4, seed=19), g.col("#e9dfcb")
    for sx in (-1, 1):
        g.box((sx * 2, 0, CZ - 0.25), (sx * 3.25, 4.0, CZ + 1.0), stone)
        g.box((sx * 1.75, 4.0, CZ - 0.5), (sx * 3.5, 4.25, CZ + 1.25), cap)
        g.box((sx * 2.25, 4.25, CZ), (sx * 3.0, 4.75, CZ + 0.75), g.col(RED["main"] if sx < 0 else BLUE["main"]))
    g.box((-2, 3.25, CZ), (2, 3.75, CZ + 0.75), planks(g.cols("#8f6340", "#83593a"), width=2, length=8, seed=20))
    for k in range(5):
        x = -1.625 + 0.75 * k
        colour = d.col((RED if k % 2 == 0 else BLUE)["main"])
        for j in range(4):
            d.box((x + 0.0625 * j, 3.25 - 0.125 * (j + 1), CZ + 0.25), (x + 0.5 - 0.0625 * j, 3.25 - 0.125 * j, CZ + 0.375),
                  colour)
