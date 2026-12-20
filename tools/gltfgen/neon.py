"""Neon for voxel spaces (0.4.0 M20-A): per-colour glow, baked light
spill and animated signs.

A glow colour may add neon settings (voxspace 9):

    {"strength": 2.5,                          # 0.2 to 4: how bright it glows
     "spill": {"radius": 3, "strength": 1},    # light it throws on nearby cubes
     "anim": {"kind": "blink", "speed": 1.5},  # blink, pulse, scroll, flicker
     "holo": true}                             # a see-through hologram look

A neon colour glows in its own colour (plain glow cubes all glow one warm
tint) and goes in the "neon" material, or "holo" for holograms, so the app
swaps in its neon shader (WS_material kind "neon" / "holo"). Each vertex
carries TEXCOORD_1 = (strength, animation slot); the slot picks a row of
the material's animation table, so animation costs no CPU work.

Spill is baked at build time: an integer flood fill from the colour's
cubes through air (solid cubes block it, see-through ones let it pass),
falling off linearly to nothing at `radius`. The light reaching each cube
face is sampled on a lattice LIGHT_CELL apart and blended to each quad
corner, written into TEXCOORD_1 of the voxel material as three 6-bit
levels in two small whole numbers (pack_light); the app adds it as
emission (WS_material kind "voxel", "light": "TEXCOORD_1"). Lit quads
stay inside one lattice cell, so spill costs few extra triangles. Spill crosses
layers that show at the same distances (the same ws:visible_* range), so
fine signs light coarse walls; props (which logic may move) neither give
nor take it.

Older apps draw neon as plain glow and ignore spill and animation: paler,
still readable. Nothing here runs for a palette with no neon colour, so
the bytes of every older space stay the same.
"""

from __future__ import annotations

import numpy as np

STRENGTH = (0.2, 4.0)
SPILL_RADIUS = (0.25, 8.0)  # metres
SPILL_STRENGTH = (0.0, 4.0)
ANIM_KINDS = ("blink", "pulse", "scroll", "flicker")
# Hz. Blink and flicker stay at or under 3 flashes a second (the WCAG
# limit for flashing content); pulse and scroll may run a little faster.
ANIM_SPEED = {"blink": (0.05, 3.0), "pulse": (0.05, 4.0), "scroll": (0.05, 4.0), "flicker": (0.05, 3.0)}
MAX_ANIMS = 15  # table rows per material (slot 0 is "still")
KEYS = ("strength", "spill", "anim", "holo")

# Baked light: each channel is a level 0 to 63 in steps of LIGHT_STEP
# (linear light, so up to almost 4 times a white lamp at the source).
LIGHT_BITS = 6
LIGHT_MAX = (1 << LIGHT_BITS) - 1
LIGHT_STEP = 1.0 / 16.0
# Faces take baked light from a lattice this many metres apart (at least
# one cube), blended across each quad: lit quads merge up to this size.
LIGHT_CELL = 1.0
MAX_SPILL_STEPS = 64  # radius in cubes, whatever the cube size


class NeonError(ValueError):
    pass


def _num(v, lo: float, hi: float, where: str) -> float:
    if isinstance(v, bool) or not isinstance(v, (int, float)) or not lo <= v <= hi:
        raise NeonError(f"{where} must be a number from {lo:g} to {hi:g}")
    return float(v)


def check(settings: dict, where: str) -> dict:
    """Neon settings with shorthands expanded ("spill": 3 is a radius,
    "anim": "pulse" a kind at 1 Hz); raises NeonError naming the field."""
    if not isinstance(settings, dict):
        raise NeonError(f"{where} must be an object")
    extra = set(settings) - set(KEYS)
    if extra:
        raise NeonError(f"{where}: neon takes {', '.join(KEYS)}, not {', '.join(sorted(extra))}")
    out: dict = {"strength": _num(settings.get("strength", 1.0), *STRENGTH, f"{where}.strength")}
    if "spill" in settings:
        sp = settings["spill"]
        if not isinstance(sp, dict):
            sp = {"radius": sp}
        if set(sp) - {"radius", "strength"}:
            raise NeonError(f"{where}.spill takes radius and strength")
        out["spill"] = {"radius": _num(sp.get("radius"), *SPILL_RADIUS, f"{where}.spill.radius"),
                        "strength": _num(sp.get("strength", 1.0), *SPILL_STRENGTH, f"{where}.spill.strength")}
    if "anim" in settings:
        an = settings["anim"]
        if not isinstance(an, dict):
            an = {"kind": an}
        if set(an) - {"kind", "speed", "phase"}:
            raise NeonError(f"{where}.anim takes kind, speed and phase")
        kind = an.get("kind")
        if kind not in ANIM_KINDS:
            raise NeonError(f"{where}.anim.kind must be one of {', '.join(ANIM_KINDS)}")
        out["anim"] = {"kind": kind, "speed": _num(an.get("speed", 1.0), *ANIM_SPEED[kind], f"{where}.anim.speed"),
                       "phase": _num(an.get("phase", 0.0), 0.0, 1.0, f"{where}.anim.phase")}
    if "holo" in settings:
        if not isinstance(settings["holo"], bool):
            raise NeonError(f"{where}.holo must be true or false")
        if settings["holo"]:
            out["holo"] = True
    return out


def to_source(settings: dict) -> dict:
    """The settings as voxspace.json keeps them: only what differs from the
    defaults, shorthands where they say everything."""
    out: dict = {}
    if settings["strength"] != 1.0:
        out["strength"] = settings["strength"]
    if "spill" in settings:
        sp = settings["spill"]
        out["spill"] = sp["radius"] if sp["strength"] == 1.0 else dict(sp)
    if "anim" in settings:
        an = settings["anim"]
        out["anim"] = an["kind"] if an["speed"] == 1.0 and an["phase"] == 0.0 else {
            k: an[k] for k in ("kind", "speed", "phase") if k == "kind" or an[k] != (1.0 if k == "speed" else 0.0)}
    if settings.get("holo"):
        out["holo"] = True
    return out


def kind_of(settings: dict | None) -> str:
    """The material kind a glow colour's cubes go in."""
    if settings is None:
        return "glow"
    return "holo" if settings.get("holo") else "neon"


class AnimTable:
    """The animation rows of one file's neon materials. Slot 0 is still;
    equal settings share a slot, in the order they are first met (the
    build meshes layers in order, so the table is the same every build)."""

    def __init__(self) -> None:
        self.rows: list[dict] = []

    def slot(self, settings: dict) -> int:
        an = settings.get("anim")
        if an is None:
            return 0
        if an in self.rows:
            return self.rows.index(an) + 1
        if len(self.rows) >= MAX_ANIMS:
            raise NeonError(f"a space may use at most {MAX_ANIMS} different neon animations")
        self.rows.append(dict(an))
        return len(self.rows)


def pack_light(r: int, g: int, b: int) -> tuple[float, float]:
    """Three light levels (0 to LIGHT_MAX) as the two TEXCOORD_1 floats:
    (r + 64 g, b). Both stay under 4096, so they survive Godot's 16-bit
    attribute compression on import exactly (one float holding all 18
    bits would not)."""
    return float(r | (g << LIGHT_BITS)), float(b)


def unpack_light(uv: tuple[float, float]) -> tuple[int, int, int]:
    x = int(round(uv[0]))
    return x & LIGHT_MAX, (x >> LIGHT_BITS) & LIGHT_MAX, int(round(uv[1]))


def _dilate(level: np.ndarray, passable: np.ndarray, steps: int) -> np.ndarray:
    """Spreads each cell's level to its 6 neighbours, one less per step,
    only through passable cells (an integer flood fill)."""
    for _ in range(steps):
        nxt = level.copy()
        for axis in range(3):
            for sl_dst, sl_src in ((slice(1, None), slice(None, -1)), (slice(None, -1), slice(1, None))):
                dst = [slice(None)] * 3
                src = [slice(None)] * 3
                dst[axis], src[axis] = sl_dst, sl_src
                np.maximum(nxt[tuple(dst)], level[tuple(src)] - 1, out=nxt[tuple(dst)])
        nxt[~passable] = 0
        if np.array_equal(nxt, level):
            break
        level = nxt
    return level


class LightField:
    """Baked spill light of one grid: levels (X, Y, Z, 3) uint8 for the box
    of cells from `lo` (cube indices) that any spill reaches; zero outside."""

    def __init__(self, lo: tuple[int, int, int], levels: np.ndarray) -> None:
        self.lo = lo
        self.levels = levels

    def full(self, shape) -> np.ndarray:
        """The levels over the whole grid shape (for the mesher's shifts)."""
        out = np.zeros(tuple(shape) + (3,), np.uint8)
        x, y, z = self.lo
        sx, sy, sz = self.levels.shape[:3]
        out[x:x + sx, y:y + sy, z:z + sz] = self.levels
        return out


def sources(grid) -> list[dict]:
    """The spill of a grid's neon colours, for other layers to bake:
    {"hex", "radius" (m), "strength", "at": (N, 3) cube centres in metres}."""
    out = []
    pal = grid.palette
    for index, settings in sorted(pal.neon.items()):
        sp = settings.get("spill")
        if not sp or sp["strength"] <= 0:
            continue
        cells = np.argwhere(grid.v == index)
        if len(cells):
            at = np.asarray(grid.lo, np.float64) + (cells + 0.5) * grid.voxel
            out.append({"hex": pal.hex[index], "radius": sp["radius"], "strength": sp["strength"], "at": at})
    return out


def bake(grid, passable: np.ndarray, extra: list[dict] = ()) -> LightField | None:
    """The spill light reaching a grid, or None when none does: from its
    own neon colours, and from `extra` (sources() of the other layers that
    show at the same distances, so 0.125 m signs light 0.25 m walls).
    passable: cells light passes through (air and see-through cubes)."""
    pal = grid.palette
    shape = np.array(grid.v.shape)
    groups: dict[tuple, dict] = {}  # (hex, steps, strength) -> own colours, cells of other layers' cubes

    def group(hexc: str, radius: float, strength: float) -> dict:
        steps = max(1, min(MAX_SPILL_STEPS, int(round(radius / grid.voxel))))
        return groups.setdefault((hexc, steps, strength), {"own": [], "cells": []})

    for index, settings in sorted(pal.neon.items()):
        sp = settings.get("spill")
        if sp and sp["strength"] > 0:
            group(pal.hex[index], sp["radius"], sp["strength"])["own"].append(index)
    for src in extra:
        cells = np.floor((np.asarray(src["at"]) - np.asarray(grid.lo)) / grid.voxel).astype(np.int64)
        cells = cells[((cells >= 0) & (cells < shape)).all(axis=1)]
        if len(cells):
            group(src["hex"], src["radius"], src["strength"])["cells"].append(cells)
    boxes = []
    for (hexc, steps, strength), g in groups.items():
        own = np.argwhere(np.isin(grid.v, g["own"])) if g["own"] else np.zeros((0, 3), np.int64)
        other = np.unique(np.concatenate(g["cells"]), axis=0) if g["cells"] else np.zeros((0, 3), np.int64)
        every = np.concatenate([own, other])
        if len(every):
            lo = np.maximum(every.min(axis=0) - steps, 0)
            hi = np.minimum(every.max(axis=0) + steps + 1, shape)
            boxes.append((lo, hi, hexc, steps, strength, g["own"], other))
    if not boxes:
        return None
    union_lo = np.min([b[0] for b in boxes], axis=0)
    union_hi = np.max([b[1] for b in boxes], axis=0)
    light = np.zeros(tuple(union_hi - union_lo) + (3,), np.float32)
    for lo, hi, hexc, steps, strength, own, other in boxes:
        box = tuple(slice(int(a), int(b)) for a, b in zip(lo, hi))
        pas = passable[box]
        src = np.isin(grid.v[box], own) if own else np.zeros(pas.shape, bool)
        start = np.zeros(pas.shape, bool)  # another layer's cube in this cell's air
        if len(other):
            o = other - lo
            open_ = pas[o[:, 0], o[:, 1], o[:, 2]]
            start[tuple(o[open_].T)] = True
            src[tuple(o[~open_].T)] = True  # inside a cube here: light starts beside it
        # Cells beside a source start at full strength.
        level = np.where(start, steps, 0).astype(np.int16)
        for axis in range(3):
            for sl_dst, sl_src in ((slice(1, None), slice(None, -1)), (slice(None, -1), slice(1, None))):
                dst = [slice(None)] * 3
                srcs = [slice(None)] * 3
                dst[axis], srcs[axis] = sl_dst, sl_src
                level[tuple(dst)] = np.where(src[tuple(srcs)], steps, level[tuple(dst)])
        level[~pas] = 0
        level = _dilate(level, pas, steps - 1)
        rgb = np.asarray(_linear(hexc), np.float32) * np.float32(strength)
        at = tuple(slice(int(a - u), int(b - u)) for a, b, u in zip(lo, hi, union_lo))
        light[at] += (level.astype(np.float32) / np.float32(steps))[..., None] * rgb
    levels = np.clip(np.rint(light / np.float32(LIGHT_STEP)), 0, LIGHT_MAX).astype(np.uint8)
    return LightField(tuple(int(v) for v in union_lo), levels)


def _linear(hexc: str) -> tuple[float, float, float]:
    from voxel import srgb_to_linear
    return srgb_to_linear(hexc)

