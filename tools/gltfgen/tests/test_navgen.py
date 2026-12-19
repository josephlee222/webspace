"""navgen.py: walking graphs made from colliders (v0.3 M17.6)."""

from __future__ import annotations

import json
import math
import unittest

import navgen
from spacegen import SpaceScene


def room() -> SpaceScene:
    """A 20 x 20 m floor with a wall across the middle and a 2 m door at its
    east end, a table (an island on top), a 0.25 m step up to a stage and a
    roof over the stage's back."""
    s = SpaceScene("t", {})
    s.col_box("floor", (0, -0.25, 0), (20, 0.5, 20))
    s.col_box("wall", (-1.5, 1.5, 0), (17, 3, 0.4))  # x -10..7; the door is x 7..10
    s.col_box("table", (-5, 0.4, 5), (2, 0.8, 1.5))
    s.col_box("stage", (5, 0.125, 6), (6, 0.25, 4))
    s.col_box("roof", (5, 3.5, 7), (6, 0.2, 2))
    s.spawn("start", "Start", (0, 0, 8))
    return s


def links_of(graph: dict) -> dict[int, set[int]]:
    out: dict[int, set[int]] = {i: set() for i in range(len(graph["points"]))}
    for a, b in graph["links"]:
        out[a].add(b)
        out[b].add(a)
    return out


def way(graph: dict, a: int, b: int) -> list[int] | None:
    """Dijkstra over the links (the server runs A*)."""
    pts, adj = graph["points"], links_of(graph)
    dist, came, todo = {a: 0.0}, {a: -1}, {a}
    while todo:
        c = min(todo, key=dist.get)
        todo.discard(c)
        if c == b:
            path = [b]
            while came[path[-1]] >= 0:
                path.append(came[path[-1]])
            return path[::-1]
        for n in adj[c]:
            d = dist[c] + math.dist(pts[c], pts[n])
            if d < dist.get(n, math.inf):
                dist[n], came[n] = d, c
                todo.add(n)
    return None


def nearest(graph: dict, p) -> int:
    return min(range(len(graph["points"])), key=lambda i: math.dist(graph["points"][i], p))


class NavGenTest(unittest.TestCase):
    def graph(self) -> dict:
        s = room()
        return navgen.generate(s.colliders, s.hulls, [sp["t"] for sp in s.spawns])

    def test_points_stand_on_reachable_floor_only(self):
        g = self.graph()
        self.assertLess(len(g["points"]), navgen.MAX_POINTS)
        for x, y, z in g["points"]:
            self.assertIn(round(y, 2), (0.0, 0.25), "the floor or the stage, never the table, wall or roof")
            self.assertFalse(x < 7.3 and -0.5 < z < 0.5, f"inside the wall: {x, z}")
            self.assertFalse(-6.3 < x < -3.7 and 4 < z < 6, f"under or on the table: {x, z}")
        self.assertTrue(any(y == 0.25 for _, y, _ in g["points"]), "the stage is one step up")

    def test_the_way_through_the_wall_goes_by_the_door(self):
        g = self.graph()
        a, b = nearest(g, (-6, 0, -6)), nearest(g, (-6, 0, 6))
        path = way(g, a, b)
        self.assertIsNotNone(path)
        self.assertTrue(any(g["points"][i][0] > 7 for i in path), "round the wall's end")
        for i, j in zip(path, path[1:]):
            (x0, _, z0), (x1, _, z1) = g["points"][i], g["points"][j]
            if (z0 < 0) != (z1 < 0):  # this link crosses the wall's line
                t = -z0 / (z1 - z0)
                self.assertGreater(x0 + (x1 - x0) * t, 7.2, "links cross only at the door")

    def test_links_never_cross_obstacles(self):
        g = self.graph()
        for a, b in g["links"]:
            pa, pb = g["points"][a], g["points"][b]
            for f in (0.25, 0.5, 0.75):
                x, z = pa[0] + (pb[0] - pa[0]) * f, pa[2] + (pb[2] - pa[2]) * f
                self.assertFalse(-6 < x < -4 and 4.25 < z < 5.75, f"link {a}-{b} crosses the table")

    def test_same_colliders_same_bytes(self):
        self.assertEqual(navgen.dumps(self.graph()), navgen.dumps(self.graph()))
        text = navgen.dumps(self.graph())
        self.assertEqual(json.loads(text), self.graph())
        self.assertEqual(navgen.check(json.loads(text)), [])

    def test_without_starts_every_island_is_kept(self):
        s = room()
        g = navgen.generate(s.colliders, s.hulls)
        self.assertTrue(any(round(y, 2) == 0.8 for _, y, _ in g["points"]), "the table top is an island")
        self.assertEqual(navgen.generate([], []), {"points": [], "links": []})

    def test_turned_and_round_colliders_block(self):
        s = SpaceScene("t", {})
        s.col_box("floor", (0, -0.25, 0), (12, 0.5, 12))
        s.col_box("crate", (0, 0.5, 0), (2, 1, 2), yaw=45.0)
        s.col_cyl("tree", (3, 0, 3), 0.5, 3)
        g = navgen.generate(s.colliders, s.hulls, [(-5, 0, -5)])
        for x, y, z in g["points"]:
            self.assertGreater(abs(x) + abs(z), 1.4, "outside the turned crate")
            self.assertGreater(math.hypot(x - 3, z - 3), 0.5, "outside the tree")

    def test_hand_graphs_are_checked(self):
        self.assertEqual(navgen.check({"points": [[0, 0, 0], [1, 0, 0]], "links": [[0, 1]]}), [])
        for bad in ({"points": []}, {"points": [[0, 0]], "links": []}, {"points": [[0, 0, 0]], "links": [[0, 1]]},
                    {"points": [[0, 0, 0], [1, 0, 0]], "links": [[1, 1]]}):
            with self.subTest(bad=bad):
                self.assertTrue(navgen.check(bad))


if __name__ == "__main__":
    unittest.main()
