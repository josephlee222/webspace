"""Greedy meshing for voxel grids (voxel plan, VX-2).

mesh_grid() turns a VoxelGrid's visible cube faces into quads: faces next
to each other with the same colour and the same corner shading merge into
one rectangle. Each corner gets ambient occlusion from its three
neighbours (the usual voxel rule) baked into COLOR_0 with the palette
colour, so a whole space needs one material and no light maps.

The mesh is cut into square chunks (16 m by default) along X and Z, so
the engine culls what is off screen, and each chunk has one part per
material kind (voxel, water, glow, and neon / holo for neon glow colours).

Water carries two more things for the app's water shader (v0.2 M8.7):
TEXCOORD_1.x is 1 at the corners of a water surface that touch a solid
cube at the water's level (shore foam, no depth texture needed), and
TEXCOORD_0 is the colour's flow in metres a second (Palette.flow). Both
sit where v0.1 apps never look (water has no grain texture), so older
apps still draw the water as before.

Neon (0.4.0 M20-A, neon.py) uses TEXCOORD_1 too: (strength, animation
slot) on neon and holo vertices, and, in a grid whose neon spills light,
the baked light at each corner on voxel vertices (neon.pack_light). A grid
with no neon colour is meshed exactly as before.

    chunks = mesh_grid(grid)           # {(cx, cz): {"voxel": VoxMesh, ...}}
    tris = triangles(chunks)

spacegen.SpaceScene.add_voxels() does this and writes the result into the
GLB; generators normally only call that.
"""

from __future__ import annotations

from gltfgen import hash01, png_rgb, r
import numpy as np

from voxel import AIR, VoxelGrid

# Corner brightness by how many of its 3 neighbours are solid (0 to 3).
AO_LEVELS = (1.0, 0.8, 0.64, 0.52)

# The look of each material kind, as glTF material settings. The grain
# texture multiplies every kind but water.
DEFAULT_MATERIALS: dict[str, dict] = {
    "voxel": {"rough": 0.92, "metal": 0.0},
    "water": {"rough": 0.08, "metal": 0.0, "alpha": 0.72, "grain": False},
    "glow": {"rough": 0.6, "metal": 0.0, "emissive": [1.0, 0.86, 0.62]},
}
# Neon and holo look like glow in apps that have no neon shader.
NEON_MATERIALS: dict[str, dict] = {
    "neon": {"rough": 0.6, "metal": 0.0, "emissive": [1.0, 0.86, 0.62]},
    "holo": {"rough": 0.4, "metal": 0.0, "alpha": 0.5, "grain": False, "emissive": [1.0, 0.86, 0.62]},
}
TRANSPARENT = {"water", "holo"}

GRAIN_SIZE = 16  # px; one texel per cube, repeating every 16 cubes


class VoxMesh:
    """Indexed triangles for one material in one chunk."""

    def __init__(self) -> None:
        self.pos: list[tuple[float, float, float]] = []
        self.nrm: list[tuple[float, float, float]] = []
        self.col: list[tuple[float, float, float]] = []
        self.uv: list[tuple[float, float]] = []
        # water: (shore, 0); neon and holo: (strength, anim slot); voxel in a
        # lit grid: baked light (neon.pack_light)
        self.uv2: list[tuple[float, float]] = []
        self.idx: list[int] = []
        self._seen: dict[tuple, int] = {}

    @property
    def triangles(self) -> int:
        return len(self.idx) // 3

    def vert(self, p, n, c, uv, uv2=None) -> int:
        key = (p, n, c, uv, uv2)
        i = self._seen.get(key)
        if i is None:
            i = len(self.pos)
            self._seen[key] = i
            self.pos.append(p)
            self.nrm.append(n)
            self.col.append(c)
            self.uv.append(uv)
            if uv2 is not None:
                self.uv2.append(uv2)
        return i


def grain_png(size: int = GRAIN_SIZE, seed: int = 7) -> bytes:
    """A light grey noise tile (88% to 100%): a little life per cube."""
    out = bytearray()
    for y in range(size):
        for x in range(size):
            g = int(255 * (0.88 + 0.12 * hash01(x, y, seed)))
            out += bytes((g, g, g))
    return png_rgb(size, size, bytes(out))


def _shift(a: np.ndarray, axis: int, step: int, fill: bool) -> np.ndarray:
    """a moved by `step` along axis: out[i] = a[i + step], `fill` past the edge."""
    out = np.full_like(a, fill)
    src = [slice(None)] * 3
    dst = [slice(None)] * 3
    if step > 0:
        src[axis], dst[axis] = slice(step, None), slice(None, -step)
    else:
        src[axis], dst[axis] = slice(None, step), slice(-step, None)
    out[tuple(dst)] = a[tuple(src)]
    return out


def _neighbour(v: np.ndarray, d: tuple[int, int, int]) -> np.ndarray:
    """v[i + d] for each cube, AIR past the grid."""
    out = v
    for axis, step in enumerate(d):
        if step:
            out = _shift(out, axis, step, AIR)
    return out


def material_settings(materials: dict[str, dict] | None) -> dict[str, dict]:
    """The look of every kind: the given settings, neon and holo from
    NEON_MATERIALS where they are not given."""
    return {**NEON_MATERIALS, **(materials or DEFAULT_MATERIALS)}


def mesh_grid(grid: VoxelGrid, chunk: float = 16.0, materials: dict[str, dict] | None = None,
              hide_bottom: bool = True, anims=None, spill: list[dict] = ()) -> dict[tuple[int, int], dict[str, VoxMesh]]:
    """The grid's visible faces, merged, per chunk and material kind.
    hide_bottom: faces looking down out of the grid's lowest layer are
    never seen (the ground), so they are left out. anims: the file's
    neon.AnimTable (one is made when the grid has neon and none is given).
    spill: neon.sources() of other layers whose light reaches this one."""
    mats = material_settings(materials)
    pal = grid.palette
    v = grid.v
    n_chunk = max(1, int(round(chunk / grid.voxel)))

    kind = np.array([""] + [pal.kind(i) for i in range(1, len(pal))], dtype=object)
    kinds = sorted(set(kind[1:]))
    kind_id = np.zeros(len(pal), np.int16)
    transparent = np.zeros(len(pal), bool)
    for i in range(1, len(pal)):
        kind_id[i] = kinds.index(kind[i]) + 1
        transparent[i] = kind[i] in TRANSPARENT
    for k in kinds:
        if k not in mats:
            raise ValueError(f"palette uses material {k!r} but no material settings are given for it")

    solid = v != AIR
    opaque = solid & ~transparent[v]
    v_kind = kind_id[v]
    neon_uv2: list = [None] * len(pal)
    if pal.neon:
        from neon import AnimTable
        table = anims if anims is not None else AnimTable()
        for i, settings in sorted(pal.neon.items()):
            neon_uv2[i] = (r(settings["strength"]), float(table.slot(settings)))
    lit = None  # (light field, passable) when neon spill reaches this grid
    if pal.neon or spill:
        from neon import LIGHT_CELL, bake
        field = bake(grid, ~opaque, spill)
        if field is not None:
            is_voxel = np.array([False] + [k == "voxel" for k in kind[1:]], bool)
            lit = (field, ~opaque)
            n_light = max(1, int(round(LIGHT_CELL / grid.voxel)))  # cubes per light cell side
    linear = [(0.0, 0.0, 0.0)] + [pal.linear(i) for i in range(1, len(pal))]
    is_water = np.array([False] + [m == "water" for m in pal.material[1:]], bool)
    flow = [(0.0, 0.0)] * len(pal)
    for i, f in pal.flow.items():
        flow[i] = (r(f[0]), r(f[1]))

    out: dict[tuple[int, int], dict[str, VoxMesh]] = {}
    lo, vs = grid.lo, grid.voxel

    for axis in range(3):
        b_ax, c_ax = [k for k in range(3) if k != axis]
        for sign in (1, -1):
            d = [0, 0, 0]
            d[axis] = sign
            nv = _neighbour(v, tuple(d))
            nb_kind = kind_id[nv]
            # A face shows when the cube in front is air, or see-through and
            # of another kind (the bed under water, but not water inside water).
            exposed = solid & ((nv == AIR) | (transparent[nv] & (nb_kind != v_kind)))
            if hide_bottom and axis == 1 and sign < 0:
                exposed[:, 0, :] = False
            if not exposed.any():
                continue

            # Ambient occlusion: opaque cubes around each corner, in the
            # layer in front of the face.
            def occ(db: int, dc: int) -> np.ndarray:
                e = list(d)
                e[b_ax] += db
                e[c_ax] += dc
                return _neighbour(opaque, tuple(e)).astype(np.uint8)

            side_b = {-1: occ(-1, 0), 1: occ(1, 0)}
            side_c = {-1: occ(0, -1), 1: occ(0, 1)}
            corners = []
            for db, dc in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                s1, s2 = side_b[db], side_c[dc]
                level = np.where((s1 == 1) & (s2 == 1), 3, s1 + s2 + occ(db, dc))
                corners.append(level.astype(np.int32))
            ao = corners[0] | (corners[1] << 2) | (corners[2] << 4) | (corners[3] << 6)
            uniform = (corners[0] == corners[1]) & (corners[1] == corners[2]) & (corners[2] == corners[3])
            if axis == 1 and sign > 0 and is_water.any():
                # Shore: a solid cube beside the water, at its level, at a corner.
                def beside(db: int, dc: int) -> np.ndarray:
                    e = [0, 0, 0]
                    e[b_ax] = db
                    e[c_ax] = dc
                    return _neighbour(opaque, tuple(e))

                shore = []
                for db, dc in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                    near = beside(db, 0) | beside(0, dc) | beside(db, dc)
                    shore.append((near & is_water[v]).astype(np.int32))
                ao = ao | (shore[0] << 8) | (shore[1] << 9) | (shore[2] << 10) | (shore[3] << 11)
                uniform &= (shore[0] == shore[1]) & (shore[1] == shore[2]) & (shore[2] == shore[3])
            corner_light = None  # (flat cube indexes, sorted; (N, 7) light cell rows), see _light_cells
            if lit is not None:
                corner_light = _light_cells(lit, exposed & is_voxel[v], d, b_ax, c_ax, n_light)
                if corner_light is not None:
                    cells = np.unravel_index(corner_light[0], v.shape)
            # The merge key: light at the first corner (all four match where
            # quads merge), colour, then corner shading and shore bits.
            key = v.astype(np.int64) << 12 | ao
            if corner_light is not None:  # lit quads stay inside one light cell
                key[cells] |= corner_light[1][:, 6] << 20
            key = np.where(exposed, key, -1)

            # Slices across the face direction; rows along b, runs along c.
            order = (axis, b_ax, c_ax)
            K = np.transpose(key, order)
            U = np.transpose(uniform | ~exposed, order)
            E = K >= 0
            S, B, C = K.shape
            brk = np.ones_like(E)
            brk[:, :, 1:] = (K[:, :, 1:] != K[:, :, :-1]) | ~U[:, :, 1:] | ~U[:, :, :-1]
            if c_ax != 1:  # quads stop at chunk borders along X and Z
                brk[:, :, ::n_chunk] = True
            start = E & brk
            run_id = np.cumsum(start.ravel()).reshape(K.shape) - 1
            lengths = np.bincount(run_id[E], minlength=int(start.sum()))
            ss, bb, cc = np.nonzero(start)
            keys = K[ss, bb, cc]
            unis = U[ss, bb, cc]

            normal = tuple(float(x) for x in d)
            # Corners go (b0,c0) (b1,c0) (b1,c1) (b0,c1): counter-clockwise
            # seen from the side e_b x e_c points to; flip for the other side.
            e_b, e_c = np.eye(3)[b_ax], np.eye(3)[c_ax]
            flip = float(np.dot(np.cross(e_b, e_c), d)) < 0
            plane_off = 1 if sign > 0 else 0

            def emit(s: int, b0: int, b1: int, c0: int, c1: int, k: int) -> None:
                colour = (k >> 12) & 255
                aokey = k & 4095
                levels = [(aokey >> (2 * q)) & 3 for q in range(4)]
                shores = [(aokey >> (8 + q)) & 1 for q in range(4)]
                water = bool(is_water[colour])
                q = [0, 0, 0]
                q[axis] = s
                q[b_ax] = b0
                q[c_ax] = c0
                cx, cz = q[0] // n_chunk, q[2] // n_chunk
                mesh = out.setdefault((cx, cz), {}).setdefault(kind[colour], VoxMesh())
                rgb = linear[colour]
                extra = [neon_uv2[colour]] * 4
                if corner_light is not None and kind[colour] == "voxel":
                    flat, cells_light = corner_light
                    row = cells_light[int(np.searchsorted(flat, np.ravel_multi_index(q, v.shape)))]
                    extra = _quad_light(row, b0, b1, c0, c1, n_light)
                ids = []
                for (bi, ci), lev, shore, uv2 in zip(((b0, c0), (b1, c0), (b1, c1), (b0, c1)), levels, shores, extra):
                    p = [0, 0, 0]
                    p[axis] = s + plane_off
                    p[b_ax] = bi
                    p[c_ax] = ci
                    pos = (r(lo[0] + p[0] * vs), r(lo[1] + p[1] * vs), r(lo[2] + p[2] * vs))
                    shade = AO_LEVELS[lev]
                    col = (r(rgb[0] * shade), r(rgb[1] * shade), r(rgb[2] * shade))
                    if water:  # UV: flow, UV2: shore (the water shader has no grain)
                        ids.append(mesh.vert(pos, normal, col, flow[colour], (float(shore), 0.0)))
                    else:
                        ids.append(mesh.vert(pos, normal, col, (r(bi / GRAIN_SIZE), r(ci / GRAIN_SIZE)), uv2))
                a0, a1, a2, a3 = ids
                # Split along the diagonal with the closer shading, so the
                # darkening doesn't streak across the quad.
                if levels[0] + levels[2] > levels[1] + levels[3]:
                    tris = (a1, a2, a3, a1, a3, a0)
                else:
                    tris = (a0, a1, a2, a0, a2, a3)
                if flip:
                    tris = (tris[0], tris[2], tris[1], tris[3], tris[5], tris[4])
                mesh.idx.extend(tris)

            # Merge equal runs of consecutive rows into rectangles.
            open_runs: dict[tuple[int, int, int], int] = {}  # (c0, c1, key) -> first row
            cur_s, cur_b = -1, -1
            row_runs: list[tuple[int, int, int, bool]] = []

            def close_row(s: int, b: int, runs) -> None:
                nonlocal open_runs
                nxt: dict[tuple[int, int, int], int] = {}
                for c0, c1, k, uni in runs:
                    if not uni:
                        emit(s, b, b + 1, c0, c1, k)  # shading varies: no merging
                        continue
                    first = open_runs.pop((c0, c1, k), b)
                    nxt[(c0, c1, k)] = first
                for (c0, c1, k), first in open_runs.items():
                    emit(s, first, b, c0, c1, k)
                open_runs = nxt

            def flush(s: int, b_end: int) -> None:
                nonlocal open_runs
                for (c0, c1, k), first in open_runs.items():
                    emit(s, first, b_end, c0, c1, k)
                open_runs = {}

            chunked_b = b_ax != 1
            for idx in range(len(ss)):
                s, b = int(ss[idx]), int(bb[idx])
                if (s, b) != (cur_s, cur_b):
                    if cur_s >= 0:
                        close_row(cur_s, cur_b, row_runs)
                        # A gap of rows, a new slice or a chunk border ends
                        # every open rectangle.
                        if s != cur_s or b != cur_b + 1 or (chunked_b and b % n_chunk == 0):
                            flush(cur_s, cur_b + 1)
                    cur_s, cur_b = s, b
                    row_runs = []
                c0 = int(cc[idx])
                row_runs.append((c0, c0 + int(lengths[idx]), int(keys[idx]), bool(unis[idx])))
            if cur_s >= 0:
                close_row(cur_s, cur_b, row_runs)
                flush(cur_s, cur_b + 1)
    return out


def _light_cells(lit, faces: np.ndarray, d, b_ax: int, c_ax: int, n: int):
    """Baked light for the faces in `faces` (cubes whose face looking
    along d shows), on a lattice of light cells n cubes a side in the
    face's plane: the light at each lattice point is the mean over the
    passable cubes of the 2 x 2 in front of the face round it, and the app
    blends it across each quad. Lit quads stay inside one light cell (so
    light breaks merging at most every n cubes); quads where all four
    lattice points are dark merge freely. Worked out for the faces only, so
    memory follows the surface, not the volume.
    Returns (flat cube indexes, sorted; rows of (lb, lc, the four lattice
    points' packed light in quad corner order, merge id)) or None."""
    from neon import LIGHT_BITS, LIGHT_MAX
    field, passable = lit
    shape = np.array(passable.shape)
    base = np.argwhere(faces)  # C order: flat indexes come out sorted
    if not len(base):
        return None
    lo = np.array(field.lo)
    size = np.array(field.levels.shape[:3])
    lb, lc = base[:, b_ax] // n, base[:, c_ax] // n

    def sample(pb: np.ndarray, pc: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
        at = base + np.array(d)
        at[:, b_ax] = pb
        at[:, c_ax] = pc
        inside = ((at >= 0) & (at < shape)).all(axis=1)
        pas = np.zeros(len(at), bool)
        pas[inside] = passable[tuple(at[inside].T)]
        rel = at - lo
        boxed = pas & ((rel >= 0) & (rel < size)).all(axis=1)
        light = np.zeros((len(at), 3), np.int32)
        light[boxed] = field.levels[tuple(rel[boxed].T)]
        return light, pas.astype(np.int32)

    rows = np.zeros((len(base), 7), np.int64)
    rows[:, 0], rows[:, 1] = lb, lc
    for k, (ob, oc) in enumerate(((0, 0), (1, 0), (1, 1), (0, 1))):  # quad corner order
        pb, pc = (lb + ob) * n, (lc + oc) * n  # the lattice point, between cubes p - 1 and p
        four = [sample(pb + eb, pc + ec) for eb in (-1, 0) for ec in (-1, 0)]
        total = sum(c[0] for c in four)
        count = np.maximum(sum(c[1] for c in four), 1)[:, None]
        mean = np.minimum((total + count // 2) // count, LIGHT_MAX)
        rows[:, 2 + k] = mean[:, 0] | (mean[:, 1] << LIGHT_BITS) | (mean[:, 2] << (2 * LIGHT_BITS))
    # Neighbouring light cells differ in the parity of lb or lc, so 1 to 4
    # keeps lit quads from crossing a lattice line; 0 is dark.
    rows[:, 6] = np.where(rows[:, 2:6].any(axis=1), 1 + (lb % 2) * 2 + (lc % 2), 0)
    return np.ravel_multi_index(tuple(base.T), passable.shape), rows


def _quad_light(row, b0: int, b1: int, c0: int, c1: int, n: int) -> list[tuple[float, float]]:
    """TEXCOORD_1 (neon.pack_light) at a quad's corners: its light cell's
    lattice light, blended to each corner."""
    from neon import LIGHT_BITS, LIGHT_MAX
    if not row[6]:
        return [(0.0, 0.0)] * 4
    lb, lc = int(row[0]) * n, int(row[1]) * n
    pts = [[(int(row[2 + k]) >> (LIGHT_BITS * ch)) & LIGHT_MAX for ch in range(3)] for k in range(4)]
    out = []
    for b, c in ((b0, c0), (b1, c0), (b1, c1), (b0, c1)):
        u, w = (b - lb) / n, (c - lc) / n
        rgb = [int(round((1 - u) * (1 - w) * pts[0][ch] + u * (1 - w) * pts[1][ch] + u * w * pts[2][ch]
                         + (1 - u) * w * pts[3][ch])) for ch in range(3)]
        out.append((float(rgb[0] | (rgb[1] << LIGHT_BITS)), float(rgb[2])))
    return out


def triangles(chunks: dict[tuple[int, int], dict[str, VoxMesh]]) -> int:
    return sum(m.triangles for parts in chunks.values() for m in parts.values())


def chunk_triangles(chunks: dict[tuple[int, int], dict[str, VoxMesh]]) -> dict[tuple[int, int], int]:
    return {c: sum(m.triangles for m in parts.values()) for c, parts in sorted(chunks.items())}
