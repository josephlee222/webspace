"""Voxel characters (v0.3.1 AV.1, moved from the farm sample): a cube
grid sculpted with numpy masks, written as a skinned person (VRM 1.0, or a
plain skinned glTF by the built-in avatar generator) or as a creature with
node clips.

A `Sculpt` holds a cube grid (colour and which part each cube belongs to)
over model space, and shapes are numpy masks over the cube centres (`box`,
`ellipsoid`, `capsule`). Model space faces -Z with feet at y = 0, like a
space; the writers turn the model to face +Z where the format wants it.

    s = Sculpt(lo, hi, 0.025, palette, parts)
    s.put(s.capsule(a, b, 0.05), "skin", "leftLowerArm")
    write_vrm(s, BONES, "Mabel", generator)              # bytes of a .vrm
    write_creature(s, pivots, parents, clips, "Hen", generator)

People are built from parts by `person()` (voxchar_person.py): shoes,
legs, torso, arms, head, face and hair, each style one small function in
a table, coloured from a look (client/avatar/models/looks.json).

Everything is numpy over fixed grids with rounded output, so the bytes are
the same on every OS.
"""

from __future__ import annotations

import math

import numpy as np

from gltfgen import GLB, pack_glb, r
from voxel import Palette, VoxelGrid
from voxmesh import mesh_grid

NONE = 255  # part index of an empty cube

MATERIALS = [
    {"name": "voxel", "pbrMetallicRoughness": {"baseColorFactor": [1, 1, 1, 1], "metallicFactor": 0.0,
                                               "roughnessFactor": 0.85}},
    {"name": "glow", "pbrMetallicRoughness": {"baseColorFactor": [1, 1, 1, 1], "metallicFactor": 0.0,
                                              "roughnessFactor": 0.4},
     "emissiveFactor": [0.25, 0.25, 0.25]},
]


class Sculpt:
    """A cube grid over model space: `col` (palette index, 0 empty) and
    `part` (index into `parts`, NONE empty)."""

    def __init__(self, lo, hi, voxel: float, palette: Palette, parts: list[str]) -> None:
        self.lo, self.hi, self.vs, self.pal = tuple(lo), tuple(hi), float(voxel), palette
        self.parts = list(parts)
        self.shape = tuple(int(round((hi[k] - lo[k]) / voxel)) for k in range(3))
        self.X, self.Y, self.Z = np.meshgrid(*[lo[k] + (np.arange(self.shape[k]) + 0.5) * voxel for k in range(3)],
                                             indexing="ij")
        self.col = np.zeros(self.shape, np.uint8)
        self.part = np.full(self.shape, NONE, np.uint8)

    # shapes ----------------------------------------------------------------
    def box(self, lo, hi) -> np.ndarray:
        X, Y, Z = self.X, self.Y, self.Z
        return (X >= lo[0]) & (X < hi[0]) & (Y >= lo[1]) & (Y < hi[1]) & (Z >= lo[2]) & (Z < hi[2])

    def ellipsoid(self, c, rad, p: float = 2.0) -> np.ndarray:
        return (np.abs((self.X - c[0]) / rad[0]) ** p + np.abs((self.Y - c[1]) / rad[1]) ** p
                + np.abs((self.Z - c[2]) / rad[2]) ** p) <= 1.0

    def capsule(self, a, b, ra: float, rb: float | None = None) -> np.ndarray:
        """Cubes within a radius (ra at a, rb at b) of the segment a-b."""
        rb = ra if rb is None else rb
        a, b = np.asarray(a, float), np.asarray(b, float)
        d = b - a
        t = np.clip(((self.X - a[0]) * d[0] + (self.Y - a[1]) * d[1] + (self.Z - a[2]) * d[2]) / float(d @ d), 0, 1)
        rr = ra + (rb - ra) * t
        return ((self.X - a[0] - t * d[0]) ** 2 + (self.Y - a[1] - t * d[1]) ** 2
                + (self.Z - a[2] - t * d[2]) ** 2) <= rr * rr

    def front(self, region: np.ndarray, depth: int = 1) -> np.ndarray:
        """Of the filled cubes, the `depth` frontmost (-Z) of each column,
        where they are inside `region`: for painting faces."""
        zs = np.arange(self.shape[2])
        first = np.where(self.col != 0, zs[None, None, :], 10 ** 6).min(axis=2)
        out = np.zeros(self.shape, bool)
        for k in range(depth):
            zi = first + k
            ok = zi < self.shape[2]
            xi, yi = np.nonzero(ok)
            out[xi, yi, zi[ok]] = True
        return out & region

    def hash(self, seed: int = 0) -> np.ndarray:
        """0..1 per cube, the same on every OS."""
        ix, iy, iz = (np.round((a - self.lo[k]) / self.vs).astype(np.int64)
                      for k, a in enumerate((self.X, self.Y, self.Z)))
        h = (ix * 73856093) ^ (iy * 19349663) ^ (iz * 83492791) ^ (seed * 2654435761)
        h = (h ^ (h >> 13)) * 1274126177
        return ((h ^ (h >> 16)) & 0xFFFF) / 65535.0

    # painting --------------------------------------------------------------
    def put(self, mask: np.ndarray, colour, part: str | None, mode: str = "set") -> None:
        """Fills `mask` with a colour name (or an array of indexes). mode
        "empty" only fills empty cubes, "replace" only filled ones; part
        None keeps the cubes' part."""
        if mode == "empty":
            mask = mask & (self.col == 0)
        elif mode == "replace":
            mask = mask & (self.col != 0)
        if isinstance(colour, str):
            self.col[mask] = self.pal[colour]
        else:
            self.col[mask] = np.asarray(colour, np.uint8)[mask]
        if part is not None:
            self.part[mask] = self.parts.index(part)

    def tone(self, names, idx) -> np.ndarray:
        lut = np.array([self.pal[n] for n in names], np.uint8)
        return lut[np.clip(idx, 0, len(names) - 1)]

    # meshing ---------------------------------------------------------------
    def mesh_part(self, i: int, offset=(0.0, 0.0, 0.0), flip: bool = False) -> dict:
        """The cubes of part i as vertex lists per material kind, moved by
        -offset (to the part's pivot) and, with flip, turned 180 degrees
        about Y (to face +Z)."""
        grid = VoxelGrid(self.lo, self.hi, self.vs, self.pal)
        grid.v = np.where(self.part == i, self.col, 0).astype(np.uint8)
        out = {}
        for parts in mesh_grid(grid, chunk=50.0, hide_bottom=False).values():
            for kind, vm in parts.items():
                d = out.setdefault(kind, {"pos": [], "nrm": [], "col": [], "idx": []})
                base = len(d["pos"])
                s = -1.0 if flip else 1.0
                d["pos"] += [(r(s * (p[0] - offset[0])), r(p[1] - offset[1]), r(s * (p[2] - offset[2]))) for p in vm.pos]
                d["nrm"] += [(r(s * n[0]), r(n[1]), r(s * n[2])) for n in vm.nrm]
                d["col"] += [tuple(r(c) for c in cc) for cc in vm.col]
                d["idx"] += [i + base for i in vm.idx]
        return out

    def coarsen(self, factor: int = 2, min_filled: int = 2) -> "Sculpt":
        """The same sculpt at `factor` times the cube size, such as a far
        copy: a big cube is filled where at least `min_filled` of its small
        cubes are, with their most common colour and most common part (ties
        go to the first in x, y, z order, so the result is the same
        everywhere). The grid must divide evenly."""
        if any(n % factor for n in self.shape):
            raise ValueError(f"a {self.shape} grid does not divide by {factor}")
        out = Sculpt(self.lo, self.hi, self.vs * factor, self.pal, self.parts)

        def blocks(a: np.ndarray) -> np.ndarray:
            nx, ny, nz = (n // factor for n in self.shape)
            b = a.reshape(nx, factor, ny, factor, nz, factor).transpose(0, 2, 4, 1, 3, 5)
            return b.reshape(nx, ny, nz, factor ** 3)

        col, part = blocks(self.col), blocks(self.part)
        filled = col != 0

        def most_common(v: np.ndarray) -> np.ndarray:
            same = (v[..., :, None] == v[..., None, :]) & filled[..., None, :] & filled[..., :, None]
            return np.take_along_axis(v, same.sum(-1).argmax(-1)[..., None], -1)[..., 0]

        keep = filled.sum(-1) >= min_filled
        out.col = np.where(keep, most_common(col), 0).astype(np.uint8)
        out.part = np.where(keep, most_common(part), NONE).astype(np.uint8)
        return out

    @property
    def cubes(self) -> int:
        return int((self.col != 0).sum())


def primitives(g: GLB, kinds: dict, joints: int | None = None) -> tuple[list, int]:
    prims, tris = [], 0
    for mi, kind in enumerate(("voxel", "glow")):
        d = kinds.get(kind)
        if not d or not d["idx"]:
            continue
        attrs = {"POSITION": g.accessor_vec(d["pos"], "VEC3", minmax=True),
                 "NORMAL": g.accessor_vec(d["nrm"], "VEC3"), "COLOR_0": g.accessor_vec(d["col"], "VEC3")}
        if joints is not None:
            attrs["JOINTS_0"] = g.accessor_u8(d["jnt"], "VEC4")
            attrs["WEIGHTS_0"] = g.accessor_vec([(1.0, 0.0, 0.0, 0.0)] * len(d["pos"]), "VEC4")
        prims.append({"attributes": attrs, "indices": g.accessor_idx(d["idx"]), "material": mi})
        tris += len(d["idx"]) // 3
    return prims, tris


def skinned_primitives(g: GLB, s: Sculpt, flip: bool = False) -> tuple[list, int]:
    """The whole sculpt as skinned primitives: each cube rides the joint of
    its part (part i = joint i, weight 1). With flip, turned to face +Z."""
    merged: dict[str, dict] = {}
    for i in range(len(s.parts)):
        for kind, d in s.mesh_part(i, flip=flip).items():
            m = merged.setdefault(kind, {"pos": [], "nrm": [], "col": [], "idx": [], "jnt": []})
            base = len(m["pos"])
            m["pos"] += d["pos"]
            m["nrm"] += d["nrm"]
            m["col"] += d["col"]
            m["jnt"] += [(i, 0, 0, 0)] * len(d["pos"])
            m["idx"] += [k + base for k in d["idx"]]
    return primitives(g, merged, joints=len(s.parts))


def _doc(g: GLB, generator: str, name: str, roots: list[int], nodes: list, meshes: list, **extra) -> bytes:
    doc = {"asset": {"version": "2.0", "generator": generator}, **extra.pop("head", {}),
           "scene": 0, "scenes": [{"name": name, "nodes": roots}], "nodes": nodes, "meshes": meshes,
           "materials": MATERIALS, **extra,
           "accessors": g.accessors, "bufferViews": g.views,
           "buffers": [{"byteLength": len(g.bin) + (-len(g.bin) % 4)}]}
    return pack_glb(doc, g.bin)


# ---------------------------------------------------------------------------
# A person: VRM 1.0 (humanoid bones, one skinned mesh, each cube on one bone)
# ---------------------------------------------------------------------------

HUMAN_BONES = ("hips", "spine", "chest", "neck", "head", "leftUpperArm", "leftLowerArm", "leftHand",
               "rightUpperArm", "rightLowerArm", "rightHand", "leftUpperLeg", "leftLowerLeg", "leftFoot",
               "rightUpperLeg", "rightLowerLeg", "rightFoot")


def write_vrm(s: Sculpt, bones: list[tuple[str, str | None, tuple]], title: str, generator: str) -> tuple[bytes, int]:
    """A VRM 1.0 file of the sculpt: `bones` is (name, parent, joint
    position in model space) with the humanoid bones first; s.parts must
    be the bone names. Returns the bytes and the triangle count."""
    names = [b for b, _, _ in bones]
    if s.parts != names:
        raise ValueError("the sculpt's parts must be the bone names, in order")
    g = GLB()
    prims, tris = skinned_primitives(g, s, flip=True)
    flip = {b: (-p[0], p[1], -p[2]) for b, _, p in bones}
    parent = {b: p for b, p, _ in bones}
    node_of = {b: 1 + i for i, b in enumerate(names)}
    nodes = [{"name": title, "mesh": 0, "skin": 0}]
    for b, p, _ in bones:
        t = flip[b] if p is None else tuple(flip[b][k] - flip[p][k] for k in range(3))
        node = {"name": b, "translation": [r(c) for c in t]}
        kids = [node_of[c] for c in names if parent[c] == b]
        if kids:
            node["children"] = kids
        nodes.append(node)
    ibm = [tuple(r(c) for c in (1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -flip[b][0], -flip[b][1], -flip[b][2], 1))
           for b in names]
    skin = {"joints": [node_of[b] for b in names], "skeleton": node_of[names[0]],
            "inverseBindMatrices": g.accessor_vec(ibm, "MAT4", target=None)}
    vrm = {"VRMC_vrm": {
        "specVersion": "1.0",
        "meta": {"name": title, "version": "1.0", "authors": ["3D Webspace farm sample"],
                 "licenseUrl": "https://vrm.dev/licenses/1.0/", "avatarPermission": "everyone",
                 "commercialUsage": "personalNonProfit", "allowExcessivelyViolentUsage": False,
                 "allowExcessivelySexualUsage": False, "allowPoliticalOrReligiousUsage": False,
                 "allowAntisocialOrHateUsage": False, "creditNotation": "unnecessary", "allowRedistribution": True,
                 "modification": "allowModification"},
        "humanoid": {"humanBones": {b: {"node": node_of[b]} for b in names if b in HUMAN_BONES}},
    }}
    data = _doc(g, generator, title, [0, node_of[names[0]]], nodes, [{"name": title, "primitives": prims}],
                head={"extensionsUsed": ["VRMC_vrm"], "extensions": vrm}, skins=[skin])
    return data, tris


# ---------------------------------------------------------------------------
# An animal: a glTF creature (one node per moving part, clips that turn and
# move those nodes)
# ---------------------------------------------------------------------------


def _quat(axis: str, degrees: float) -> list[float]:
    h = math.radians(degrees) / 2
    q = {"x": [math.sin(h), 0.0, 0.0], "y": [0.0, math.sin(h), 0.0], "z": [0.0, 0.0, math.sin(h)]}[axis]
    return [r(q[0]), r(q[1]), r(q[2]), r(math.cos(h))]


def write_creature(s: Sculpt, pivots: dict[str, tuple], parents: dict[str, str | None],
                   clips: dict[str, dict[str, list]], title: str, generator: str) -> tuple[bytes, int]:
    """A creature .glb facing +Z: one node per part of the sculpt, placed at
    its pivot (model space) under its parent. `clips` maps a clip name to
    {part: [(time, kind, value)]}, kind "rot" (axis, degrees) or "move"
    (x, y, z offset from the pivot, model space). Returns bytes, triangles."""
    g = GLB()
    names = s.parts
    flip = {p: (-v[0], v[1], -v[2]) for p, v in pivots.items()}
    nodes, meshes, tris = [], [], 0
    node_of = {p: i + 1 for i, p in enumerate(names)}
    nodes.append({"name": title, "children": [node_of[p] for p in names if parents[p] is None]})
    for i, p in enumerate(names):
        prims, n = primitives(g, s.mesh_part(i, offset=pivots[p], flip=True))
        tris += n
        node = {"name": p}
        par = parents[p]
        t = flip[p] if par is None else tuple(flip[p][k] - flip[par][k] for k in range(3))
        node["translation"] = [r(c) for c in t]
        if prims:
            node["mesh"] = len(meshes)
            meshes.append({"name": p, "primitives": prims})
        kids = [node_of[c] for c in names if parents[c] == p]
        if kids:
            node["children"] = kids
        nodes.append(node)
    anims = []
    for clip, tracks in clips.items():
        samplers, channels = [], []
        for p, keys in tracks.items():
            par = parents[p]
            base = flip[p] if par is None else tuple(flip[p][k] - flip[par][k] for k in range(3))
            for kind in ("rot", "move"):
                ks = [(t, v) for t, k, v in keys if k == kind]
                if not ks:
                    continue
                times = g.accessor_vec([(r(t),) for t, _ in ks], "SCALAR", minmax=True, target=None)
                if kind == "rot":
                    # turned with the model: a turn about x or z flips sign
                    rows = [_quat(v[0], -v[1] if v[0] in "xz" else v[1]) for _, v in ks]
                    out, path = g.accessor_vec(rows, "VEC4", target=None), "rotation"
                else:
                    rows = [tuple(r(base[k] + (-v[k] if k != 1 else v[k])) for k in range(3)) for _, v in ks]
                    out, path = g.accessor_vec(rows, "VEC3", target=None), "translation"
                samplers.append({"input": times, "output": out, "interpolation": "LINEAR"})
                channels.append({"sampler": len(samplers) - 1, "target": {"node": node_of[p], "path": path}})
        anims.append({"name": clip, "samplers": samplers, "channels": channels})
    return _doc(g, generator, title, [0], nodes, meshes, animations=anims), tris


# ---------------------------------------------------------------------------
# A person from parts (v0.3.1 AV.2): the built-in avatars' body, on the
# built-in rig's bone names (client/avatar/models/generate.py BONES). Each
# style is one function in a table, so a new hairstyle or top is one
# function; a look picks a style per table and names the colours.
# ---------------------------------------------------------------------------

SIDES = ((-1, "L"), (1, "R"))  # L = the character's left = -X (it faces -Z)

# Colours every look names (sRGB hex); styles may need more (STYLE_COLOURS).
LOOK_COLOURS = ("skin", "skin_d", "hair", "hair_d", "top", "top_d", "top_l", "legs", "legs_d", "shoe", "shoe_d",
                "sole", "accent", "eye", "blush", "lip")
# Fixed colours every person has.
BASE_COLOURS = {"eye_w": "#fbf8f2"}

# The person's box in model space (metres): even cube counts at 2.5 cm, so
# the 5 cm far copy (Sculpt.coarsen) lines up. The shapes are tuned to this
# grid: moving it by part of a cube changes which cubes they catch.
PERSON_LO = (-0.45, 0.0, -0.385)
PERSON_HI = (0.45, 2.0, 0.365)


class Body:
    """What the part functions share while a person is built: the sculpt,
    joint positions, the look, a cloth grain mask, and the torso and head
    masks once those are made."""

    def __init__(self, s: Sculpt, bones, look: dict) -> None:
        self.s, self.look = s, look
        self.bp = {b: np.array(p, float) for b, _, p in bones}
        self.grain = s.hash(1) > 0.9  # about 1 cube in 10 a shade darker: cloth is not flat
        self.torso = np.zeros(s.shape, bool)
        self.head = np.zeros(s.shape, bool)
        self.head_c = np.array((0.0, 1.72, -0.005))

    def tones(self, a: str, b: str, mask: np.ndarray) -> np.ndarray:
        """Colour `a`, or `b` where `mask` is set."""
        return np.where(mask, self.s.pal[b], self.s.pal[a]).astype(np.uint8)

    def front(self, mask: np.ndarray) -> np.ndarray:
        return self.s.front(mask)


# shoes ----------------------------------------------------------------------

def _feet(b: Body, paint) -> None:
    s, X, Y, Z = b.s, b.s.X, b.s.Y, b.s.Z
    for k, side in SIDES:
        fx = k * 0.10
        foot = s.box((fx - 0.058, 0.0, -0.16), (fx + 0.058, 0.11, 0.065))
        foot &= ~((Y > 0.07) & (Z < -0.10))  # the toe slopes down
        s.put(foot, paint(fx, side).astype(np.uint8), f"foot.{side}")


def shoe_sneaker(b: Body) -> None:
    """Trainers: a light sole, a darker toe cap and laces."""
    s, X, Y, Z = b.s, b.s.X, b.s.Y, b.s.Z

    def paint(fx, _side):
        col = np.where(Y < 0.03, s.pal["sole"], np.where(Z < -0.12, s.pal["shoe_d"], s.pal["shoe"]))
        lace = (np.abs(X - fx) < 0.02) & (Z > -0.10) & (Z < -0.02) & (Y > 0.07)
        return np.where(lace, s.pal["sole"], col)

    _feet(b, paint)


def shoe_boot(b: Body) -> None:
    """Boots: a dark sole and a shaft up the shin."""
    s, X, Y, Z = b.s, b.s.X, b.s.Y, b.s.Z
    _feet(b, lambda fx, side: np.where(Y < 0.03, s.pal["sole"], np.where(b.grain, s.pal["shoe_d"], s.pal["shoe"])))
    for k, side in SIDES:
        shaft = ((X - k * 0.10) ** 2 + Z ** 2 <= 0.064 ** 2) & (Y >= 0.10) & (Y < 0.26)
        s.put(shaft, b.tones("shoe", "shoe_d", Y >= 0.235), f"lower_leg.{side}")


SHOES = {"sneaker": shoe_sneaker, "boot": shoe_boot}


# legs -----------------------------------------------------------------------

def _legs(b: Body, seam: bool = False, cuff: bool = False, pocket: bool = False) -> None:
    s, X, Y = b.s, b.s.X, b.s.Y
    none = np.zeros(s.shape, bool)
    for k, side in SIDES:
        hip, knee, ankle = b.bp[f"upper_leg.{side}"], b.bp[f"lower_leg.{side}"], b.bp[f"foot.{side}"]
        shin = s.capsule(ankle + (0, 0.02, 0), knee, 0.052, 0.06)
        thigh = s.capsule(knee + (0, 0.01, 0), hip, 0.064, 0.078)
        seams = np.abs(X - k * 0.155) < 0.013 if seam else none
        cuffs = Y < 0.16 if cuff else none
        s.put(shin, b.tones("legs", "legs_d", seams | cuffs | b.grain), f"lower_leg.{side}", mode="empty")
        s.put(thigh, b.tones("legs", "legs_d", seams | b.grain), f"upper_leg.{side}", mode="empty")
        if pocket:  # a side pocket on each thigh
            s.put(thigh & (np.abs(X) > abs(hip[0]) + 0.035) & (Y > 0.60) & (Y < 0.72), "legs_d", None,
                  mode="replace")
    pelvis = (np.abs(X / 0.165) ** 2.6 + np.abs(b.s.Z / 0.11) ** 2.6 <= 1.0) & (Y >= 0.82) & (Y < 1.0)
    s.put(pelvis, b.tones("legs", "legs_d", b.grain), "hips")


def legs_trousers(b: Body) -> None:
    _legs(b)


def legs_jeans(b: Body) -> None:
    """Jeans: an outer seam and turned-up cuffs."""
    _legs(b, seam=True, cuff=True)


def legs_cargo(b: Body) -> None:
    """Cargo trousers: cuffs and side pockets."""
    _legs(b, cuff=True, pocket=True)


LEGS = {"trousers": legs_trousers, "jeans": legs_jeans, "cargo": legs_cargo}


# tops -----------------------------------------------------------------------

def _torso(b: Body, hem_dark: bool = False, belt: str | None = "legs_d") -> None:
    s, X, Y, Z = b.s, b.s.X, b.s.Y, b.s.Z
    w = np.interp(Y, [0.96, 1.08, 1.22, 1.34, 1.42, 1.47], [0.158, 0.150, 0.162, 0.178, 0.175, 0.12])
    d = np.interp(Y, [0.96, 1.12, 1.26, 1.38, 1.47], [0.108, 0.104, 0.118, 0.112, 0.07])
    b.torso = (np.abs(X / w) ** 2.4 + np.abs(Z / d) ** 2.4 <= 1.0) & (Y >= 0.96) & (Y < 1.47)
    col = b.tones("top", "top_d", b.grain)
    if hem_dark:
        col = np.where(Y < 1.01, s.pal["top_d"], col).astype(np.uint8)
    s.put(b.torso & (Y >= 1.18), col, "chest")
    s.put(b.torso & (Y < 1.18), col, "spine")
    if belt:
        ring = (np.abs(X / 0.170) ** 2.6 + np.abs(Z / 0.118) ** 2.6 <= 1.0) & (Y >= 0.95) & (Y < 0.985)
        s.put(ring, belt, "hips")


def top_tee(b: Body) -> None:
    """A tee: a stripe across the chest and a round collar."""
    _torso(b)
    s, X, Y = b.s, b.s.X, b.s.Y
    s.put(b.front(b.torso & (Y >= 1.27) & (Y < 1.31)), "accent", None, mode="replace")
    s.put(b.front(b.torso & (np.abs(X) < 0.055) & (Y >= 1.40)), "skin", None, mode="replace")


def top_hoodie(b: Body) -> None:
    """A hoodie: a dark hem, a pouch pocket, drawstrings, the hood behind."""
    _torso(b, hem_dark=True, belt=None)
    s, X, Y = b.s, b.s.X, b.s.Y
    pouch = b.torso & (np.abs(X) < 0.10 - (Y - 1.03).clip(0) * 0.4) & (Y >= 1.03) & (Y < 1.15)
    s.put(b.front(pouch), "top_d", None, mode="replace")
    for k in (-1, 1):
        s.put(b.front(b.torso & (np.abs(X - k * 0.035) < 0.012) & (Y >= 1.30) & (Y < 1.42)), "string", None,
              mode="replace")
    hood = s.ellipsoid((0, 1.43, 0.08), (0.16, 0.07, 0.08)) & ~b.torso
    s.put(hood, b.tones("top_l", "top", b.grain), "chest", mode="empty")


def top_jacket(b: Body) -> None:
    """A zip jacket: the zip, a collar and two pockets."""
    _torso(b)
    s, X, Y = b.s, b.s.X, b.s.Y
    s.put(b.front(b.torso & (np.abs(X) <= 0.013)), "accent", None, mode="replace")
    collar = s.ellipsoid((0, 1.46, 0.0), (0.12, 0.035, 0.095)) & ~s.ellipsoid((0, 1.46, -0.005), (0.07, 0.05, 0.06))
    s.put(collar, "top_l", "chest", mode="empty")
    for k in (-1, 1):
        s.put(b.front(b.torso & (np.abs(X - k * 0.085) < 0.035) & (Y >= 1.04) & (Y < 1.07)), "top_d", None,
              mode="replace")


def top_vest(b: Body) -> None:
    """A vest top: a neck band, a pendant and an accent belt."""
    _torso(b, belt="accent")
    s, X, Y = b.s, b.s.X, b.s.Y
    s.put(b.front(b.torso & (Y >= 1.425)), "accent", None, mode="replace")
    s.put(b.front(b.torso & (np.abs(X) <= 0.013) & (Y >= 1.33) & (Y < 1.37)), "gold", None, mode="replace")


# A top and how far its sleeves reach: "none", "half" or "long".
TOPS = {"tee": (top_tee, "half"), "hoodie": (top_hoodie, "long"), "jacket": (top_jacket, "long"),
        "vest": (top_vest, "none")}


# arms -----------------------------------------------------------------------

def arms(b: Body) -> None:
    """Arms and hands; sleeves as the top says. A vest gets a bracelet."""
    s, Y = b.s, b.s.Y
    top = b.look["top"]
    sleeve = TOPS[top][1]
    for k, side in SIDES:
        sh, el, wr = b.bp[f"upper_arm.{side}"], b.bp[f"lower_arm.{side}"], b.bp[f"hand.{side}"]
        upper = s.capsule(sh + (k * 0.005, -0.01, 0), el + (0, 0.02, 0), 0.062, 0.054) & ~b.torso
        lower = s.capsule(el, wr + (0, 0.02, 0), 0.05, 0.043)
        if sleeve == "none":
            s.put(upper, "skin", f"upper_arm.{side}")
        elif sleeve == "half":
            mid = (sh[1] + el[1]) / 2
            col = np.where(Y > mid, np.where(Y < mid + 0.025, s.pal["top_d"], s.pal["top"]), s.pal["skin"])
            s.put(upper, col.astype(np.uint8), f"upper_arm.{side}")
        else:
            s.put(upper, b.tones("top", "top_d", b.grain), f"upper_arm.{side}")
        if sleeve == "long":
            cuff = "top_d" if top == "hoodie" else "accent"
            col = np.where(Y < wr[1] + 0.05, s.pal[cuff], np.where(b.grain, s.pal["top_d"], s.pal["top"]))
            s.put(lower, col.astype(np.uint8), f"lower_arm.{side}", mode="empty")
        else:
            s.put(lower, "skin", f"lower_arm.{side}", mode="empty")
            if top == "vest" and side == "R":
                s.put(lower & (Y < wr[1] + 0.05) & (Y >= wr[1] + 0.025), "gold", None, mode="replace")
        hx = wr[0] + k * 0.008
        s.put(s.ellipsoid((hx, wr[1] - 0.06, 0.0), (0.036, 0.072, 0.05)), "skin", f"hand.{side}")
        thumb = s.capsule((hx, wr[1] - 0.03, -0.04), (hx, wr[1] - 0.08, -0.058), 0.017)
        s.put(thumb, "skin_d", f"hand.{side}", mode="empty")


# head and face --------------------------------------------------------------

def head(b: Body) -> None:
    """Neck, a head about 10% bigger than the old built-ins', and ears."""
    s, hc = b.s, b.head_c
    s.put(s.capsule((0, 1.44, 0.0), (0, 1.58, 0.0), 0.05), "skin", "neck", mode="empty")
    b.head = s.ellipsoid(hc, (0.14, 0.15, 0.14), 2.6) | s.ellipsoid(hc + (0, -0.055, -0.012),
                                                                     (0.125, 0.105, 0.125), 2.2)
    s.put(b.head, "skin", "head")
    for k, _ in SIDES:
        s.put(s.ellipsoid(hc + (k * 0.145, -0.01, 0.01), (0.02, 0.035, 0.025)), "skin_d", "head", mode="empty")


def face(b: Body) -> None:
    """Painted on the front cubes: 2 x 2 eyes with a catch-light on the same
    side, brows in the hair's dark tone, a nose cube standing out, cheeks
    and a small smile."""
    s, X, Y, Z, hc = b.s, b.s.X, b.s.Y, b.s.Z, b.head_c
    area = (np.abs(X) < 0.13) & (Y > hc[1] - 0.12) & (Y < hc[1] + 0.10) & (Z < -0.04)
    ey = hc[1]
    for k, _ in SIDES:
        x0, x1 = sorted((k * 0.025, k * 0.075))
        eye = area & s.box((x0, ey - 0.005, -1), (x1, ey + 0.05, 0))
        s.put(b.front(eye), "eye", None, mode="replace")
        s.put(b.front(eye & (X < (x0 + x1) / 2) & (Y >= ey + 0.025)), "eye_w", None, mode="replace")
        brow = area & s.box((x0 - 0.005, ey + 0.07, -1), (x1 + 0.005, ey + 0.09, 0))
        s.put(b.front(brow), "hair_d", None, mode="replace")
        c0, c1 = sorted((k * 0.075, k * 0.115))
        s.put(b.front(area & s.box((c0, ey - 0.05, -1), (c1, ey - 0.025, 0))), "blush", None, mode="replace")
    nose = b.front(area & s.box((-0.0125, ey - 0.035, -1), (0.0125, ey + 0.005, 0)))
    xi, yi, zi = np.nonzero(nose)
    zi = np.maximum(zi - 1, 0)  # one cube out in front
    s.col[xi, yi, zi] = s.pal["skin_d"]
    s.part[xi, yi, zi] = s.parts.index("head")
    my = ey - 0.095
    smile = area & (((np.abs(X) < 0.025) & (Y >= my) & (Y < my + 0.025))
                    | ((np.abs(X) >= 0.025) & (np.abs(X) < 0.05) & (Y >= my + 0.02) & (Y < my + 0.045)))
    s.put(b.front(smile), "lip", None, mode="replace")


# hair -----------------------------------------------------------------------

def _hair_cap(b: Body, short: bool) -> np.ndarray:
    """The hair over the skull, kept off the face; short ends higher at the back."""
    s, Y, Z, hc = b.s, b.s.Y, b.s.Z, b.head_c
    cap = s.ellipsoid(hc + (0, 0.03, 0.012), (0.155, 0.16, 0.16), 2.4) & ~b.head
    cap &= (Y > hc[1] + 0.05) | (Z > hc[2] + 0.02)
    cap &= ~((Z < -0.05) & (Y < hc[1] + 0.09))
    if short:
        cap &= Y > hc[1] - 0.07
    s.put(cap, _hair_tones(b), "head", mode="empty")
    return cap


def _hair_tones(b: Body) -> np.ndarray:
    return b.tones("hair", "hair_d", b.s.hash(5) > 0.7)


def hair_ponytail(b: Body) -> None:
    """A side fringe and a ponytail with an accent hair tie."""
    s, hc = b.s, b.head_c
    _hair_cap(b, short=False)
    s.put(s.ellipsoid(hc + (0.03, 0.105, -0.11), (0.12, 0.045, 0.045)) & ~b.head, _hair_tones(b), "head",
          mode="empty")
    s.put(s.capsule(hc + (0, 0.07, 0.165), hc + (0, -0.22, 0.19), 0.055, 0.03), _hair_tones(b), "head", mode="empty")
    s.put(s.capsule(hc + (0, 0.05, 0.16), hc + (0, 0.02, 0.17), 0.05), "accent", "head")


def hair_bun(b: Body) -> None:
    """A top bun, an accent hair band and gold ear studs."""
    s, Y, Z, hc = b.s, b.s.Y, b.s.Z, b.head_c
    cap = _hair_cap(b, short=False)
    s.put(s.ellipsoid(hc + (0, 0.17, 0.05), (0.085, 0.08, 0.085)), _hair_tones(b), "head", mode="empty")
    s.put(cap & (np.abs(Y - (hc[1] + 0.11)) < 0.0125) & (Z < 0.06), "accent", None, mode="replace")
    for k in (-1, 1):
        stud = s.box((k * 0.16 - 0.0125, hc[1] - 0.07, -0.005), (k * 0.16 + 0.0125, hc[1] - 0.045, 0.02))
        s.put(stud, "gold", "head", mode="empty")


def hair_short(b: Body) -> None:
    """Short spiky hair with a fringe."""
    s, hc = b.s, b.head_c
    _hair_cap(b, short=True)
    s.put(s.ellipsoid(hc + (-0.04, 0.105, -0.11), (0.13, 0.05, 0.05)) & ~b.head, _hair_tones(b), "head",
          mode="empty")
    s.put(s.ellipsoid(hc + (0, 0.16, 0.0), (0.13, 0.055, 0.14)) & (s.hash(8) > 0.55), _hair_tones(b), "head",
          mode="empty")


def hair_cap(b: Body) -> None:
    """Short hair under a two-tone cap with a visor and a button."""
    s, X, Y, Z, hc = b.s, b.s.X, b.s.Y, b.s.Z, b.head_c
    _hair_cap(b, short=True)
    dome = s.ellipsoid(hc + (0, 0.055, 0.0), (0.165, 0.14, 0.165), 2.2) & (Y > hc[1] + 0.07)
    s.put(dome, np.where((np.abs(X) < 0.03) & (Z < 0), s.pal["cap_l"], s.pal["accent"]).astype(np.uint8), "head")
    visor = s.box((-0.11, hc[1] + 0.065, -0.29), (0.11, hc[1] + 0.095, -0.09))
    visor &= X ** 2 / 0.12 ** 2 + (Z + 0.11) ** 2 / 0.16 ** 2 <= 1
    s.put(visor, "cap_l", "head")
    s.put(s.box((-0.0125, hc[1] + 0.19, -0.0125), (0.0125, hc[1] + 0.215, 0.0125)), "cap_l", "head")


HAIR = {"ponytail": hair_ponytail, "cap": hair_cap, "short": hair_short, "bun": hair_bun}

# Colours a style needs beyond LOOK_COLOURS.
STYLE_COLOURS = {("hair", "cap"): ("cap_l",), ("hair", "bun"): ("gold",), ("top", "hoodie"): ("string",),
                 ("top", "vest"): ("gold",)}


def person_stages(look: dict) -> list[tuple[str, object]]:
    """The build steps of a person in order, as (part, function): shoes,
    legs, top, arms, head, face, hair. Tests check each step's bones."""
    try:
        return [("shoes", SHOES[look["shoe"]]), ("legs", LEGS[look["legs"]]), ("top", TOPS[look["top"]][0]),
                ("arms", arms), ("head", head), ("face", face), ("hair", HAIR[look["hair"]])]
    except KeyError as e:
        raise ValueError(f"unknown style {e.args[0]!r}") from None


def look_palette(look: dict) -> Palette:
    """The palette of a look: BASE_COLOURS and the look's colours. Refuses a
    look that lacks a colour its styles need."""
    colours = look.get("colours", {})
    need = list(LOOK_COLOURS)
    for table in ("hair", "top", "legs", "shoe"):
        need += STYLE_COLOURS.get((table, look.get(table)), ())
    missing = [c for c in need if c not in colours]
    if missing:
        raise ValueError(f"the look lacks colours {', '.join(missing)}")
    pal = Palette()
    for name, hexc in {**BASE_COLOURS, **colours}.items():
        pal.add(name, hexc)
    return pal


def person(s: Sculpt, bones, look: dict) -> Sculpt:
    """Fills `s` (parts = the bone names) with a person in `look`: a dict
    with "hair", "top", "legs", "shoe" (style names in HAIR, TOPS, LEGS,
    SHOES) and "colours" (look_palette). `bones` is (name, parent, joint
    position) on the built-in rig."""
    b = Body(s, bones, look)
    for _, step in person_stages(look):
        step(b)
    return s


def person_sculpt(bones, look: dict, voxel: float = 0.025) -> Sculpt:
    """A new sculpt over PERSON_LO..PERSON_HI holding a person in `look`."""
    s = Sculpt(PERSON_LO, PERSON_HI, voxel, look_palette(look), [n for n, _, _ in bones])
    return person(s, bones, look)
