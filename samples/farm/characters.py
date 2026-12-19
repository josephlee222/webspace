"""Voxel characters for the farm (v0.3 M18.9): a person as a VRM 1.0 avatar
and an animal as a glTF creature with `idle` and `walk` clips.

Both are sculpted the same way: a `Sculpt` holds a cube grid (colour and
which part each cube belongs to) over model space, and shapes are numpy
masks over the cube centres (`box`, `ellipsoid`, `capsule`). Model space
faces -Z with feet at y = 0, like a space; the writers turn the model to
face +Z where the format wants it.

    s = Sculpt(lo, hi, 0.025, palette)
    s.put(s.capsule(a, b, 0.05), "skin", "leftLowerArm")
    write_vrm(s, BONES, "Mabel")              # bytes of a .vrm
    write_creature(s, PARTS, CLIPS, "Hen")    # bytes of a .glb

Everything is integer-free numpy over fixed grids, so the bytes are the
same on every OS (the sample's space.json does not list these files, but
`generate.py --check` compares them like the other written files).
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from gltfgen import GLB, pack_glb, r  # noqa: E402
from voxel import Palette, VoxelGrid  # noqa: E402
from voxmesh import mesh_grid  # noqa: E402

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

    @property
    def cubes(self) -> int:
        return int((self.col != 0).sum())


def _primitives(g: GLB, kinds: dict, joints: int | None = None) -> tuple[list, int]:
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
    merged = {}
    for i in range(len(names)):
        for kind, d in s.mesh_part(i, flip=True).items():
            m = merged.setdefault(kind, {"pos": [], "nrm": [], "col": [], "idx": [], "jnt": []})
            base = len(m["pos"])
            m["pos"] += d["pos"]
            m["nrm"] += d["nrm"]
            m["col"] += d["col"]
            m["jnt"] += [(i, 0, 0, 0)] * len(d["pos"])
            m["idx"] += [k + base for k in d["idx"]]
    prims, tris = _primitives(g, merged, joints=len(names))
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
        prims, n = _primitives(g, s.mesh_part(i, offset=pivots[p], flip=True))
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
