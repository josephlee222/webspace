"""Where Neon City's life happens (0.4.0 M24-E): the shared numbers of the
maglev, the Sky Deck and its lift, the stations' platforms, the zones, the
NPCs' homes and walks, the data shards and the courier run, and the nav
graph the NPCs walk on.

generate.py and life.py build the world from these, city_rules.py writes
the rules round them, and the kit tests check them against the districts'
drawings (every shard and spot has a floor under it and headroom above).
Metres, glTF +Y up, -Z north; spawn yaw 0 looks -Z, 90 looks -X.
"""

from __future__ import annotations

import math

# --- the maglev (generate.py draws it) ------------------------------------------

TRACK = 96.0  # the loop's half width (the avenues between the inner and outer cells)
TRACK_Y = 14.0  # the deck's top
TRACK_W = 3.0
PLATFORM_W = 4.0
# (key, title, sign, axis the side runs along, the side's line, along from,
# along to, which way the stairs run down: +1 on from `to`, -1 back from `from`).
STATIONS = (("market", "Market", "MARKET", "z", -TRACK, -16.0, 16.0, 1),
            ("stacks", "Stacks", "STACKS", "x", -TRACK, 4.0, 36.0, 1),
            ("corporate", "Corporate", "CORP", "z", TRACK, 4.0, 36.0, 1),
            ("canal", "Canal", "CANAL", "x", TRACK, -36.0, -4.0, -1))
STAIR_STEP = 0.5


def station(key: str) -> dict:
    """A station's platform box, where its metro pane hangs (pane, yaw) and
    where people arrive on it (spawn, look: a spawn yaw), all facing the
    track; and the foot of its stairs."""
    _k, title, _sign, axis, line, a, c, down = next(s for s in STATIONS if s[0] == key)
    inner = 1 if line < 0 else -1  # towards the Spire
    near = line + inner * TRACK_W / 2
    far = near + inner * PLATFORM_W
    p0, p1 = sorted((near, far))
    mid_across = (near + far) / 2
    back = far - inner * 0.4  # just in front of the back rail

    def pt(along: float, across: float, y: float) -> tuple[float, float, float]:
        return (along, y, across) if axis == "x" else (across, y, along)

    if axis == "z":
        pane_yaw, look = -90.0 * inner, 90.0 * inner
    else:
        pane_yaw, look = (180.0 if inner > 0 else 0.0), (0.0 if inner > 0 else 180.0)
    run = 2 * STAIR_STEP * round(TRACK_Y / STAIR_STEP)
    foot = c + run + 1.5 if down > 0 else a - run - 1.5
    lo, hi = pt(a, p0, TRACK_Y - 0.5), pt(c, p1, TRACK_Y + 3.0)
    return {
        "key": key, "title": title, "axis": axis,
        "centre": pt((a + c) / 2, line, TRACK_Y),
        "zone": ([min(lo[i], hi[i]) for i in range(3)], [max(lo[i], hi[i]) for i in range(3)]),
        "pane": pt(a + 13.0, back, TRACK_Y + 1.6), "pane_yaw": pane_yaw,
        "spawn": pt(a + 21.0, mid_across, TRACK_Y), "look": look,
        "foot": pt(foot, near + inner * 1.0, 0.0),
    }


# --- the train: a loop of waypoints (centres on the track) --------------------------
# Clockwise seen from above: north up the west side, east along the north
# side, south down the east side, west along the south side. Stations stop
# the train for DWELL seconds; at the corners the pod that runs along X
# takes over from the one that runs along Z (two props, one shown).
TRAIN_SPEED = 16.0  # metres a second
DWELL = 10.0
WAYPOINTS = (("market", (-TRACK, 0.0)), ("nw", (-TRACK, -TRACK)), ("stacks", (20.0, -TRACK)),
             ("ne", (TRACK, -TRACK)), ("corporate", (TRACK, 20.0)), ("se", (TRACK, TRACK)),
             ("canal", (-20.0, TRACK)), ("sw", (-TRACK, TRACK)))
# Where each pod's node stands (moves are relative to it): the X pod at the
# Stacks station, the Z pod at the Market station, where the loop starts.
TRAIN_AT = {"train_x": (20.0, TRACK_Y, -TRACK), "train_z": (-TRACK, TRACK_Y, 0.0)}
TRAIN_LEN = 16.0


def train_offset(pod: str, xz: tuple[float, float]) -> list[float]:
    x0, _y, z0 = TRAIN_AT[pod]
    return [xz[0] - x0, 0.0, xz[1] - z0]


# --- the Spire, its lift and the Sky Deck --------------------------------------------
SPIRE = 10.0  # half width of the Spire's foot
SPIRE_TOP = 320.0
# The Spire narrows as it climbs: (half width, from, to).
SPIRE_TIERS = ((SPIRE, 0.0, 120.0), (8.0, 120.0, 200.0), (6.0, 200.0, 260.0), (4.0, 260.0, SPIRE_TOP))
# The deck's floor: high enough to look out over the whole city (its edge
# 32 degrees down, the skyline's 17), low enough that the mid tiles round
# the plaza stream in (MID load 250 m) and the streets read below. Not on a
# tier's edge, where the tier's neon ring runs.
SKY_DECK = 180.0
DECK_CORE = next(hw for hw, y0, y1 in SPIRE_TIERS if y0 <= SKY_DECK < y1)  # the Spire's half width there
DECK_OUT = DECK_CORE + 6.0  # the deck's half width
LIFT_DOOR = (0.0, 0.25, SPIRE + 0.35)  # the express lift, on the lobby's south face
DECK_DOOR = (0.0, SKY_DECK, DECK_CORE + 0.35)
LIFT_CALL = (3.75, 1.2, SPIRE + 0.125)  # the call button beside the doors
SPAWN_LOBBY = (0.0, 0.25, SPIRE + 4.5)
SPAWN_DECK = (0.0, SKY_DECK, DECK_CORE + 4.5)
DECK_PANE = (-5.0, SKY_DECK + 1.6, DECK_CORE + 0.3)  # on the core's south face, west of the doors

# --- the plaza -----------------------------------------------------------------------
PLAZA = 30.0
FOUNTAINS = [(sx * 21.0, sz * 21.0) for sx in (-1, 1) for sz in (-1, 1)]
KIOSK = (-5.0, 0.25, 20.0)  # the City Pass kiosk, near where people arrive
GUIDE_HOME = (4.0, 0.25, 20.0)
GUIDE_YAW = 180.0  # looks south, towards the portal people arrive from

# --- the market square (B3), the noodle bar and the arcade ------------------------------
SQUARE = (-145.0, -49.0, -133.0, -37.0)  # the B3 square (districts._market_square)
CHEF_HOME = (-139.4, 0.25, -39.5)  # beside the noodle cart
CHEF_YAW = 90.0  # looks west over the square
ARCADE_AT = (-140.0, 1.0, -46.5)  # in front of the cabinets
ARCADE_BOARD = (-144.45, 1.9, -40.0)  # the high-score board on the square's west side
VENDING_AT = (-171.75, 1.0, -66.0)  # B3's first vending machine (faces east)

# --- the courier run -----------------------------------------------------------------
COURIER_SECONDS = 90
COURIER_DROP = (48.0, 0.0, -117.0)  # the Stacks drop point (D2's middle street)
COURIER_PAD = 1.5  # the pad's half width

# --- the substation (F6) ---------------------------------------------------------------
SWITCH_AT = (243.5, 0.25, 254.5)  # by the substation's gate
SURGE_SECONDS = 900  # a blackout every 15 minutes
BLACKOUT_SECONDS = 180  # the power comes back by itself after this

# --- Corporate Row's news ticker (on a gantry over the avenue in E3) ----------------------
NEWS_AT = (144.0, 10.25, -30.0)  # the gantry's beam; the pane hangs just south of it
NEWS_SIZE = (8.0, 1.5)

# --- districts -------------------------------------------------------------------------
# (key, title, zones): boxes in metres, y from -5 to 250 (the Sky Deck is its own zone).
DISTRICTS = (
    ("spire", "Spire Plaza", [((-96, -96), (96, 96))]),
    ("market", "Neon Market", [((-288, -96), (-96, 96))]),
    ("stacks", "Arcology Stacks", [((-96, -288), (288, -192)), ((-288, -192), (288, -96))]),
    ("gardens", "Rooftop Gardens", [((-288, -288), (-96, -192))]),
    ("corporate", "Corporate Row", [((96, -96), (288, 96))]),
    ("canal", "Canal Quarter", [((-288, 96), (96, 288))]),
    ("docks", "The Docks", [((96, 96), (288, 288))]),
)
CLUB = ((-42.0, -1.0, 253.0), (-8.0, 8.0, 280.0))  # the club's lot in C6
DECK_ZONE = ((-DECK_OUT, SKY_DECK - 1.0, -DECK_OUT), (DECK_OUT, SKY_DECK + 4.0, DECK_OUT))

# --- data shards -----------------------------------------------------------------------
# 24 shards, three or so a district, each on a floor with headroom (the kit
# tests check them against the drawings). The label names the district.
SHARDS = (
    ((DECK_CORE + 3.0, SKY_DECK, -DECK_CORE - 3.0), "Sky Deck"),
    ((-12.5, 0.25, -5.0), "Spire Plaza"),
    ((-92.5, TRACK_Y, 10.0), "Market station"),
    ((-143.5, 0.25, -38.5), "Neon Market"),
    ((-265.5, 0.0, -46.0), "Neon Market"),
    ((-225.5, 0.0, 48.0), "Neon Market"),
    ((-170.0, 0.0, 30.0), "Neon Market"),
    ((-48.0, 8.0, -176.5), "Arcology Stacks"),
    ((48.0, 0.0, -250.0), "Arcology Stacks"),
    ((144.0, 0.0, -150.0), "Arcology Stacks"),
    ((285.0, 0.0, -250.0), "Arcology Stacks"),
    ((-240.0, 0.0, -144.0), "Arcology Stacks"),
    ((-264.25, 11.0, -273.0), "Rooftop Gardens"),
    ((-144.0, 0.0, -240.0), "Rooftop Gardens"),
    ((144.0, 0.0, 48.0), "Corporate Row"),
    ((240.0, 0.0, -30.0), "Corporate Row"),
    ((240.0, 0.0, 70.0), "Corporate Row"),
    ((-170.0, 0.25, 134.5), "Canal Quarter"),
    ((-30.0, 0.25, 266.0), "Canal Quarter"),
    ((48.0, 0.0, 144.0), "Canal Quarter"),
    ((-262.0, 0.25, 249.5), "Canal Quarter"),
    ((189.0, 0.0, 175.0), "The Docks"),
    ((230.0, 0.25, 255.0), "The Docks"),
    ((285.0, 0.0, 144.0), "The Docks"),
)
SHARD_BACK_SECONDS = 30  # a taken shard comes back for the next visitor

# --- NPCs --------------------------------------------------------------------------------
ROBOT_LOOP = [[36.0, 0.0, 36.0], [36.0, 0.0, -36.0], [-36.0, 0.0, -36.0], [-36.0, 0.0, 36.0]]
MUSICIAN_HOME = (-172.0, 0.25, 134.0)
CATS = (("cat_ginger", "ginger", (-134.5, 0.25, -45.0)), ("cat_black", "black", (-60.0, 0.25, 250.0)),
        ("cat_grey", "grey", (48.0, 0.0, -150.0)))
WANDERERS = (("kai", "Kai", "builtin:bo", (36.0, 0.0, -20.0)), ("noor", "Noor", "builtin:ada", (-149.0, 0.0, 20.0)),
             ("rin", "Rin", "builtin:cy", (144.0, 0.0, -20.0)), ("sol", "Sol", "builtin:dee", (-120.0, 0.25, 154.0)),
             ("tam", "Tam", "builtin:bo", (0.0, 0.0, -150.0)), ("uma", "Uma", "builtin:ada", (192.0, 0.0, 120.0)))
# Where the guide leads: (button value, title, where).
GUIDE_TRIPS = (("noodles", "the noodle bar", (-144.0, 0.25, -45.0)),
               ("metro", "the Market station", station("market")["foot"]),
               ("lift", "the Sky Deck lift", (0.0, 0.25, SPIRE + 3.0)),
               ("club", "the canal club", (-25.0, 0.25, 250.0)))

# --- the nav graph -------------------------------------------------------------------------
NAV_STEP = 16.0  # metres between points along a street
CANAL_BRIDGES = ((-288.0, -282.0), (-244.0, -236.0), (-198.0, -186.0), (-148.0, -140.0), (-102.0, -90.0),
                 (-52.0, -44.0), (-6.0, 6.0), (44.0, 52.0), (90.0, 102.0), (186.0, 198.0), (282.0, 288.0))
PROMENADES = (134.0, 154.0, 230.0, 250.0)  # z of the canals' quayside walks
EDGE = 285.0
# Streets along Z: (x, z from, z to) and along X: (z, x from, x to). The
# loop's avenues are walked 3 m outside the track (its pillars stand in the
# middle, its stations' stairs on the inner side).
ALONG_Z = ((-192.0, -EDGE, EDGE), (-TRACK - 3, -EDGE, EDGE), (TRACK + 3, -EDGE, EDGE), (192.0, -EDGE, EDGE),
           (0.0, -EDGE, -TRACK - 3), (0.0, TRACK + 3, EDGE), (-36.0, -TRACK - 3, 36.0), (36.0, -36.0, TRACK + 3),
           (144.0, -TRACK - 3, TRACK + 3), (-149.0, -TRACK - 3, TRACK + 3), (48.0, -EDGE, -TRACK - 3))
ALONG_X = ((-192.0, -EDGE, EDGE), (-TRACK - 3, -EDGE, EDGE), (TRACK + 3, -EDGE, EDGE), (192.0, -EDGE, EDGE),
           (0.0, -EDGE, -TRACK - 3), (0.0, TRACK + 3, EDGE), (-36.0, -TRACK - 3, TRACK + 3), (36.0, -36.0, 36.0),
           (-53.0, -192.0, -TRACK - 3)) + tuple((z, -EDGE, EDGE) for z in PROMENADES)
# The plaza: a square round the Spire (clear of the fountains and benches)
# with ways out east, west and north (south is the portal home).
PLAZA_RING = 12.0
PLAZA_PATHS = (((PLAZA_RING, 0.25, 0.0), (36.0, 0.0, 0.0)), ((-PLAZA_RING, 0.25, 0.0), (-36.0, 0.0, 0.0)),
               ((0.0, 0.25, -PLAZA_RING), (0.0, 0.0, -36.0)))
# Spots off the streets and what they join: (spot, the point it walks to).
SPOTS = (
    (GUIDE_HOME, (6.0, 0.25, PLAZA_RING)),
    ((0.0, 0.25, SPIRE + 3.0), (0.0, 0.25, PLAZA_RING)),
    ((-144.0, 0.25, -45.0), (-149.0, 0.0, -45.0)),
    ((-139.5, 0.25, -45.0), (-144.0, 0.25, -45.0)),
    ((-134.5, 0.25, -45.0), (-139.5, 0.25, -45.0)),
    (CHEF_HOME, (-139.5, 0.25, -45.0)),
    (station("market")["foot"], (-TRACK - 3, 0.0, station("market")["foot"][2])),
    ((-25.0, 0.25, 258.0), (-25.0, 0.25, 250.0)),
)


def _bridge(x: float) -> bool:
    return any(a <= x <= c for a, c in CANAL_BRIDGES)


def _street_y(x: float, z: float) -> float:
    """The floor of a walked point: the canals' promenades are pavement
    (0.25 m), streets and bridges asphalt (0)."""
    return 0.25 if z in PROMENADES and not _bridge(x) else 0.0


def nav_graph() -> dict:
    """logic/nav.json: the streets above as lines of points NAV_STEP apart,
    meeting where they cross, the plaza's ring and the spots."""
    points: list[list[float]] = []
    index: dict[tuple, int] = {}
    links: set[tuple[int, int]] = set()

    def at(p) -> int:
        key = tuple(int(round(v * 4)) for v in p)
        if key not in index:
            index[key] = len(points)
            points.append([round(float(v), 2) for v in p])
        return index[key]

    def join(a, b) -> None:
        i, j = at(a), at(b)
        if i != j:
            links.add((min(i, j), max(i, j)))

    def stops(lo: float, hi: float, crossings) -> list[float]:
        out = {lo, hi} | {c for c in crossings if lo < c < hi}
        n = max(1, math.ceil((hi - lo) / NAV_STEP))
        out |= {lo + (hi - lo) * k / n for k in range(n)}
        return sorted(out)

    xs = [x for x, _a, _b in ALONG_Z]
    zs = [z for z, _a, _b in ALONG_X]
    spot_z = [s[1][2] for s in SPOTS] + [s[0][2] for s in SPOTS]
    spot_x = [s[1][0] for s in SPOTS] + [s[0][0] for s in SPOTS]
    for x, a, b in ALONG_Z:
        cross = [z for z, xa, xb in ALONG_X if xa <= x <= xb] + [z for z in spot_z]
        ts = stops(a, b, cross)
        for t0, t1 in zip(ts, ts[1:]):
            join((x, _street_y(x, t0), t0), (x, _street_y(x, t1), t1))
    for z, a, b in ALONG_X:
        cross = [x for x, za, zb in ALONG_Z if za <= z <= zb] + [x for x in spot_x] + [
            v for c in CANAL_BRIDGES for v in c] if z in PROMENADES else [
            x for x, za, zb in ALONG_Z if za <= z <= zb] + [x for x in spot_x]
        ts = stops(a, b, cross)
        for t0, t1 in zip(ts, ts[1:]):
            join((t0, _street_y(t0, z), z), (t1, _street_y(t1, z), z))
    r = PLAZA_RING
    ring = [(t, 0.25, -r) for t in (-r, -6, 0, 6)] + [(r, 0.25, t) for t in (-r, -6, 0, 6)] + [
        (t, 0.25, r) for t in (r, 6, 0, -6)] + [(-r, 0.25, t) for t in (r, 6, 0, -6)]
    for p, q in zip(ring, ring[1:] + ring[:1]):
        join(p, q)
    for p, q in PLAZA_PATHS:
        join(p, q)
    for spot, to in SPOTS:
        if tuple(int(round(v * 4)) for v in to) not in index:
            raise ValueError(f"nav spot {spot} joins {to}, which is not on the graph")
        join(spot, to)
    return {"points": points, "links": [list(link) for link in sorted(links)]}
