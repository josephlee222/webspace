"""Nav graphs for NPCs from a scene's colliders (v0.3 M17.6).

`"nav": "auto"` in voxspace.json (or SpaceScene.nav = "auto") makes the
room's walking graph (logic/nav.json, docs/npcs.md#nav) from the colliders
the scene already has, so it works the same for voxel layers (auto boxes)
and generators (boxes, cylinders, spheres, wedges):

1. A grid of columns (0.5 m, coarser on very large spaces) lists, for
   each column, the solid spans of every collider over it (its box around
   it, turned ones included), and the same spans widened by the walker's
   radius.
2. The top of each solid span is a floor where a walker fits: nothing of
   the widened spans in the 1.8 m above it, apart from what is low
   enough to step onto.
3. Floors next to each other join when the step between them is at most
   0.35 m, an avatar's step (a diagonal also needs both of its sides). Tiny islands (wall
   tops, a crate) are dropped.
4. The kept points are the cells beside obstacle corners (where shortest
   ways bend) and a sparse lattice (for snapping and wandering), at most
   MAX_POINTS. Points join when the straight line between them crosses
   only joined floor; a part of the floor whose points did not all join
   gets the way between them added.

The result is deterministic: the same colliders give the same file.
"""

from __future__ import annotations

import json
import math
from collections import deque

import numpy as np

CELL = 0.25  # metres: an avatar climbs stairs of 0.25 m deep or more
MAX_COLUMNS = 160_000  # coarser cells past this (a 200 m space at 0.5 m)
RADIUS = 0.3  # a walker's half width
HEADROOM = 1.8
STEP = 0.35  # the highest step a walker takes (the app's avatar_controller.gd step_height)
LATTICE = 4.0  # metres between lattice points (grows when there are too many)
MAX_POINTS = 960  # under the server's 1,024
MAX_LINKS_PER_POINT = 8
MIN_AREA = 2.0  # square metres; smaller islands get no points
CORNER_GAP = 1.0  # corners closer than this to a kept corner are skipped
START_REACH = 2.0  # metres from a start to the floor it stands on

_DIRS = ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1))


def _rot(p, yaw_deg: float):
    a = math.radians(yaw_deg)
    c, s = math.cos(a), math.sin(a)
    return (p[0] * c + p[2] * s, p[1], -p[0] * s + p[2] * c)


def collider_box(c: dict, hulls: list) -> tuple[tuple, tuple]:
    """The world box (lo, hi) around a SpaceScene collider."""
    shape, t, yaw = c["shape"], c["t"], c.get("yaw", 0.0) or 0.0
    kind = shape["type"]
    if kind == "box":
        h = [v / 2 for v in shape["box"]["size"]]
        corners = [(sx * h[0], sy * h[1], sz * h[2]) for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
    elif kind == "cylinder":
        rr, hh = shape["cylinder"]["radius"], shape["cylinder"]["height"] / 2
        return (t[0] - rr, t[1] - hh, t[2] - rr), (t[0] + rr, t[1] + hh, t[2] + rr)
    elif kind == "sphere":
        rr = shape["sphere"]["radius"]
        return tuple(v - rr for v in t), tuple(v + rr for v in t)
    else:
        corners = [tuple(p) for p in hulls[shape["hull"]][1]]
    pts = [_rot(p, yaw) for p in corners] if yaw else corners
    lo = tuple(t[k] + min(p[k] for p in pts) for k in range(3))
    hi = tuple(t[k] + max(p[k] for p in pts) for k in range(3))
    return lo, hi


class _Floor:
    """Walkable cells: ids by (i, k, level), their heights and links."""

    def __init__(self, x0: float, z0: float, cell: float, nx: int, nz: int) -> None:
        self.x0, self.z0, self.cell, self.nx, self.nz = x0, z0, cell, nx, nz
        self.levels: dict[tuple[int, int], list[tuple[float, int]]] = {}  # column -> [(y, id)]
        self.cells: list[tuple[int, int, float]] = []
        self.adj: list[list[int]] = []
        self.joined: list[set] = []  # the (di, dk) directions each cell joins

    def add(self, i: int, k: int, y: float) -> None:
        self.levels.setdefault((i, k), []).append((y, len(self.cells)))
        self.cells.append((i, k, y))
        self.adj.append([])
        self.joined.append(set())

    def at(self, i: int, k: int, y: float) -> int:
        """The cell of column (i, k) a step away from height y, or -1."""
        levels = self.levels.get((i, k))
        if not levels:
            return -1
        if len(levels) == 1:
            ly, cid = levels[0]
            return cid if abs(ly - y) <= STEP + 1e-6 else -1
        best, gap = -1, STEP + 1e-6
        for ly, cid in levels:
            if abs(ly - y) <= gap:
                best, gap = cid, abs(ly - y)
        return best

    def pos(self, cid: int) -> list[float]:
        i, k, y = self.cells[cid]
        return [round(self.x0 + (i + 0.5) * self.cell, 2), round(y, 2), round(self.z0 + (k + 0.5) * self.cell, 2)]


def _floors(colliders: list, hulls: list) -> _Floor | None:
    boxes = [collider_box(c, hulls) for c in colliders]
    if not boxes:
        return None
    lo = np.array([b[0] for b in boxes])
    hi = np.array([b[1] for b in boxes])
    x0, z0 = float(lo[:, 0].min()), float(lo[:, 2].min())
    x1, z1 = float(hi[:, 0].max()), float(hi[:, 2].max())
    cell = CELL
    while math.ceil((x1 - x0) / cell) * math.ceil((z1 - z0) / cell) > MAX_COLUMNS:
        cell *= 2
    nx, nz = max(1, math.ceil((x1 - x0) / cell)), max(1, math.ceil((z1 - z0) / cell))
    solid: dict[tuple[int, int], list] = {}
    wide: dict[tuple[int, int], list] = {}

    def span(a: float, b: float, origin: float, n: int) -> range:
        # columns whose centre lies inside [a, b]
        first = max(0, math.ceil((a - origin) / cell - 0.5))
        last = min(n - 1, math.floor((b - origin) / cell - 0.5))
        return range(first, last + 1)

    for (bl, bh) in boxes:
        for i in span(bl[0], bh[0], x0, nx):
            for k in span(bl[2], bh[2], z0, nz):
                solid.setdefault((i, k), []).append((bl[1], bh[1]))
        for i in span(bl[0] - RADIUS, bh[0] + RADIUS, x0, nx):
            for k in span(bl[2] - RADIUS, bh[2] + RADIUS, z0, nz):
                wide.setdefault((i, k), []).append((bl[1], bh[1]))
    floor = _Floor(x0, z0, cell, nx, nz)
    for key in sorted(solid):
        spans = sorted(solid[key])
        tops, cur = [], list(spans[0])
        for a, b in spans[1:]:
            if a <= cur[1] + 1e-6:
                cur[1] = max(cur[1], b)
            else:
                tops.append(cur[1])
                cur = [a, b]
        tops.append(cur[1])
        blocks = wide.get(key, ())
        for y in tops:
            if not any(a < y + HEADROOM and b > y + STEP for a, b in blocks):
                floor.add(key[0], key[1], y)
    return floor


def _join(floor: _Floor) -> None:
    at = floor.at
    for cid, (i, k, y) in enumerate(floor.cells):
        side = {(di, dk): at(i + di, k + dk, y) for di, dk in _DIRS[:4]}
        adj = [n for n in side.values() if n >= 0]
        for di, dk in _DIRS[4:]:
            if side[(di, 0)] >= 0 and side[(0, dk)] >= 0:  # a diagonal needs both of its sides
                n = at(i + di, k + dk, y)
                if n >= 0:
                    adj.append(n)
        floor.adj[cid] = adj
    cells = floor.cells
    for cid in range(len(cells)):  # both ways only (a step down may not be a step up)
        floor.adj[cid] = [n for n in floor.adj[cid] if cid in floor.adj[n]]
        i, k, _ = cells[cid]
        floor.joined[cid] = {(cells[n][0] - i, cells[n][1] - k) for n in floor.adj[cid]}


def _components(floor: _Floor) -> list[int]:
    comp = [-1] * len(floor.cells)
    count = 0
    for start in range(len(floor.cells)):
        if comp[start] >= 0:
            continue
        comp[start] = count
        todo = [start]
        while todo:
            c = todo.pop()
            for n in floor.adj[c]:
                if comp[n] < 0:
                    comp[n] = count
                    todo.append(n)
        count += 1
    return comp


def _sees(floor: _Floor, a: int, b: int) -> bool:
    """Walks the cells under the line a-b: every step joined floor."""
    ai, ak, ay = floor.cells[a]
    bi, bk, _ = floor.cells[b]
    steps = max(abs(bi - ai), abs(bk - ak)) * 2
    cur = a
    for s in range(1, steps + 1):
        f = s / steps
        i, k = math.floor(ai + (bi - ai) * f + 0.5), math.floor(ak + (bk - ak) * f + 0.5)
        ci, ck, cy = floor.cells[cur]
        if (i, k) == (ci, ck):
            continue
        nxt = floor.at(i, k, cy)
        if nxt < 0 or nxt not in floor.adj[cur]:
            return False
        cur = nxt
    return cur == b


def _pick(floor: _Floor, comp: list[int], keep_comp: set, lattice: float) -> list[int]:
    cells = floor.cells
    corners = []
    for cid, joined in enumerate(floor.joined):
        if comp[cid] not in keep_comp or len(joined) == 8:
            continue
        for di, dk in _DIRS[4:]:
            if (di, dk) not in joined and (di, 0) in joined and (0, dk) in joined:
                corners.append(cid)  # an obstacle's corner: ways bend here
                break
    step = max(1, round(lattice / floor.cell))
    grid = [cid for cid, (i, k, _) in enumerate(cells)
            if comp[cid] in keep_comp and i % step == step // 2 and k % step == step // 2]
    chosen: list[int] = []
    taken: dict[tuple[int, int], list[int]] = {}
    gap = max(1, round(CORNER_GAP / floor.cell))

    def near_taken(cid: int) -> bool:
        i, k, y = cells[cid]
        for di in range(-1, 2):
            for dk in range(-1, 2):
                for o in taken.get((i // gap + di, k // gap + dk), ()):
                    oi, ok, oy = cells[o]
                    if max(abs(oi - i), abs(ok - k)) < gap and abs(oy - y) <= STEP:
                        return True
        return False

    for cid in corners + grid:
        if not near_taken(cid):
            i, k, _ = cells[cid]
            taken.setdefault((i // gap, k // gap), []).append(cid)
            chosen.append(cid)
    have = {comp[c] for c in chosen}
    for c in sorted(keep_comp - have):  # every kept island gets a point
        members = [cid for cid in range(len(cells)) if comp[cid] == c]
        chosen.append(members[len(members) // 2])
    return chosen


def _link(floor: _Floor, comp: list[int], pts: list[int], reach: float) -> list[tuple[int, int]]:
    cells = floor.cells
    bucket = max(1, math.ceil(reach / floor.cell))
    buckets: dict[tuple[int, int], list[int]] = {}
    for n, cid in enumerate(pts):
        i, k, _ = cells[cid]
        buckets.setdefault((i // bucket, k // bucket), []).append(n)
    links: set[tuple[int, int]] = set()
    for n, cid in enumerate(pts):
        i, k, y = cells[cid]
        near = []
        for di in (-1, 0, 1):
            for dk in (-1, 0, 1):
                for m in buckets.get((i // bucket + di, k // bucket + dk), ()):
                    if m == n or comp[pts[m]] != comp[cid]:
                        continue
                    mi, mk, my = cells[pts[m]]
                    d = math.hypot(mi - i, mk - k) * floor.cell
                    if d <= reach:
                        near.append((d, m))
        made = 0
        for _, m in sorted(near):
            if made >= MAX_LINKS_PER_POINT:
                break
            pair = (min(n, m), max(n, m))
            if pair in links:
                made += 1
                continue
            if _sees(floor, cid, pts[m]):
                links.add(pair)
                made += 1
    return sorted(links)


def _bridge(floor: _Floor, comp: list[int], pts: list[int], links: list[tuple[int, int]]) -> tuple[list[int], list]:
    """Joins the points of one floor part that the straight links left in
    separate groups: the shortest way between groups over the cells,
    pulled tight, adds its bends as points."""
    pts, links = list(pts), set(links)
    while True:
        parent = list(range(len(pts)))

        def find(a: int) -> int:
            while parent[a] != a:
                parent[a] = parent[parent[a]]
                a = parent[a]
            return a

        for a, b in sorted(links):  # in order: which point is a group's root picks the bridge
            parent[find(a)] = find(b)
        index = {cid: n for n, cid in enumerate(pts)}
        groups: dict[int, list[int]] = {}
        for n, cid in enumerate(pts):
            groups.setdefault((comp[cid], find(n)), []).append(n)
        by_comp: dict[int, list[list[int]]] = {}
        for (c, _), members in sorted(groups.items()):
            by_comp.setdefault(c, []).append(members)
        split = next((g for g in by_comp.values() if len(g) > 1), None)
        if split is None:
            return pts, sorted(links)
        start = {pts[n] for n in split[0]}
        came = {c: -1 for c in start}
        todo = deque(sorted(start))
        end = -1
        while todo:
            c = todo.popleft()
            if c in index and c not in start:
                end = c
                break
            for nb in floor.adj[c]:
                if nb not in came:
                    came[nb] = c
                    todo.append(nb)
        path = [end]
        while came[path[-1]] >= 0:
            path.append(came[path[-1]])
        path.reverse()  # from a point of the first group to another point
        at = 0
        while at < len(path) - 1:
            far = at + 1
            for j in range(len(path) - 1, at, -1):
                if _sees(floor, path[at], path[j]):
                    far = j
                    break
            a = path[at]
            b = path[far]
            for cid in (a, b):
                if cid not in index:
                    index[cid] = len(pts)
                    pts.append(cid)
            links.add((min(index[a], index[b]), max(index[a], index[b])))
            at = far


def _start_parts(floor: _Floor, comp: list[int], starts) -> set[int]:
    """The floor parts under the given positions (spawns, NPCs)."""
    parts = set()
    reach = max(1, math.ceil(START_REACH / floor.cell))
    for p in starts:
        ci = math.floor((p[0] - floor.x0) / floor.cell)
        ck = math.floor((p[2] - floor.z0) / floor.cell)
        best, bd = -1, math.inf
        for di in range(-reach, reach + 1):
            for dk in range(-reach, reach + 1):
                for y, cid in floor.levels.get((ci + di, ck + dk), ()):
                    if abs(y - p[1]) <= 1.0 and math.hypot(di, dk) < bd:
                        best, bd = cid, math.hypot(di, dk)
        if best >= 0:
            parts.add(comp[best])
    return parts


def generate(colliders: list, hulls: list | None = None, starts=None) -> dict:
    """The nav graph {"points": [[x, y, z]...], "links": [[a, b]...]} for a
    scene's colliders (SpaceScene.colliders and .hulls). With `starts`
    (spawn points, NPC positions), only the floor reachable on foot from
    one of them gets points (not roofs, wall tops or tables)."""
    floor = _floors(colliders, hulls or [])
    if floor is None:
        return {"points": [], "links": []}
    _join(floor)
    comp = _components(floor)
    sizes: dict[int, int] = {}
    for c in comp:
        sizes[c] = sizes.get(c, 0) + 1
    keep = {c for c, n in sizes.items() if n * floor.cell * floor.cell >= MIN_AREA}
    if starts:
        keep = _start_parts(floor, comp, starts) or keep
    lattice = LATTICE
    while True:
        pts = _pick(floor, comp, keep, lattice)
        if len(pts) <= MAX_POINTS * 0.8 or lattice > 64:
            break
        lattice *= 1.5
    links = _link(floor, comp, pts, max(lattice * 1.6, 6.0))
    pts, links = _bridge(floor, comp, pts, links)
    if len(pts) > MAX_POINTS:
        raise ValueError(f"nav auto: {len(pts)} points, more than {MAX_POINTS} (split the space or give nav by hand)")
    return {"points": [floor.pos(c) for c in pts], "links": [list(link) for link in links]}


def dumps(graph: dict) -> str:
    """logic/nav.json text: one point or a row of links per line."""
    pts = ",\n    ".join(json.dumps(p) for p in graph["points"])
    rows = [graph["links"][i:i + 8] for i in range(0, len(graph["links"]), 8)]
    links = ",\n    ".join(", ".join(json.dumps(link) for link in row) for row in rows)
    return f'{{\n  "points": [\n    {pts}\n  ],\n  "links": [\n    {links}\n  ]\n}}\n'


def check(graph, where: str = "nav") -> list[str]:
    """Problems with a hand-made graph (the server checks the same)."""
    if not isinstance(graph, dict) or set(graph) != {"points", "links"}:
        return [f"{where} must be \"auto\" or {{\"points\": [[x, y, z]...], \"links\": [[a, b]...]}}"]
    pts, links = graph["points"], graph["links"]
    if not isinstance(pts, list) or len(pts) > 1024:
        return [f"{where}.points must list at most 1024 points"]
    for n, p in enumerate(pts):
        if (not isinstance(p, list) or len(p) != 3
                or not all(isinstance(v, (int, float)) and not isinstance(v, bool) for v in p)):
            return [f"{where}.points[{n}] must be [x, y, z] in metres"]
    if not isinstance(links, list) or len(links) > 8192:
        return [f"{where}.links must list at most 8192 links"]
    for n, link in enumerate(links):
        if (not isinstance(link, list) or len(link) != 2
                or not all(isinstance(v, int) and not isinstance(v, bool) and 0 <= v < len(pts) for v in link)
                or link[0] == link[1]):
            return [f"{where}.links[{n}] must join two different points by index"]
    return []
