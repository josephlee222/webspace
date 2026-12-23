"""Furniture several templates share, made of 0.125 m cubes, with the places to
sit that go with it. `yaw` is where a sitter looks (0 is -Z), in quarter turns."""

from __future__ import annotations

from starters.kit import World
from voxel import Pattern


def chair(w: World, x: float, z: float, yaw: int, seat: str, frame: str, y: float = 0.0) -> None:
    d = w.d
    pad, wood = d.col(seat), d.col(frame)
    d.box((x - 0.375, y + 0.375, z - 0.375), (x + 0.375, y + 0.5, z + 0.375), pad)
    for lx in (-0.375, 0.25):
        for lz in (-0.375, 0.25):
            d.box((x + lx, y, z + lz), (x + lx + 0.125, y + 0.375, z + lz + 0.125), wood)
    # The back stands behind the sitter.
    lo, hi = {0: ((-0.375, 0.25), (0.375, 0.375)), 180: ((-0.375, -0.375), (0.375, -0.25)),
              90: ((0.25, -0.375), (0.375, 0.375)), 270: ((-0.375, -0.375), (-0.25, 0.375))}[yaw]
    d.box((x + lo[0], y + 0.5, z + lo[1]), (x + hi[0], y + 1.125, z + hi[1]), wood)
    w.seat(x, y + 0.5, z, yaw, y)


def round_table(w: World, x: float, z: float, r: float, top: str, foot: str, y: float = 0.0) -> float:
    """Returns the height of its top."""
    d = w.d
    d.cylinder((x, y, z), r * 0.45, 0.125, d.col(foot))
    d.box((x - 0.125, y + 0.125, z - 0.125), (x + 0.125, y + 0.75, z + 0.125), d.col(foot))
    d.cylinder((x, y + 0.75, z), r, 0.125, d.col(top))
    return y + 0.875


def cup(w: World, x: float, y: float, z: float, colour: str = "#f4efe6", drink: str = "#5a3a26") -> None:
    d = w.d
    d.box((x, y, z), (x + 0.25, y + 0.25, z + 0.25), d.col(colour))
    d.box((x, y + 0.125, z), (x + 0.125, y + 0.25, z + 0.125), d.col(drink))


def hanging_lamp(w: World, x: float, z: float, top: float, bottom: float, shade: str, light: dict | None = None) -> None:
    d = w.d
    d.box((x - 0.0625, bottom + 0.375, z - 0.0625), (x + 0.0625, top, z + 0.0625), d.col("#3a3532"))
    d.cylinder((x, bottom + 0.125, z), 0.375, 0.125, d.col(shade))
    d.cylinder((x, bottom + 0.25, z), 0.25, 0.125, d.col(shade))
    lamp = d.glow("#ffd694", light=light) if light else d.glow("#ffd694")
    d.box((x - 0.125, bottom, z - 0.125), (x + 0.125, bottom + 0.125, z + 0.125), lamp)


def shelf(w: World, x0: float, y: float, z0: float, x1: float, z1: float, board: str) -> None:
    w.d.box((x0, y, z0), (x1, y + 0.125, z1), w.d.col(board))


def sofa(w: World, x0: float, z0: float, x1: float, z1: float, yaw: int, fill: Pattern | int, y: float = 0.0) -> None:
    """A sofa over the box; a seat for every 0.75 m of it."""
    g = w.g
    g.box((x0, y, z0), (x1, y + 0.5, z1), fill)
    along = yaw in (0, 180)
    if along:
        back = (z1 - 0.25, z1) if yaw == 0 else (z0, z0 + 0.25)
        g.box((x0, y, back[0]), (x1, y + 1.0, back[1]), fill)
        for a in (x0, x1 - 0.25):
            g.box((a, y, z0), (a + 0.25, y + 0.75, z1), fill)
    else:
        back = (x1 - 0.25, x1) if yaw == 90 else (x0, x0 + 0.25)
        g.box((back[0], y, z0), (back[1], y + 1.0, z1), fill)
        for a in (z0, z1 - 0.25):
            g.box((x0, y, a), (x1, y + 0.75, a + 0.25), fill)
    lo, hi = (x0 + 0.25, x1 - 0.25) if along else (z0 + 0.25, z1 - 0.25)
    n = max(int((hi - lo) / 0.75), 1)
    for i in range(n):
        at = lo + (hi - lo) * (i + 0.5) / n
        cx, cz = (at, (z0 + z1) / 2) if along else ((x0 + x1) / 2, at)
        w.seat(cx, y + 0.5, cz, yaw, y)
