"""A plain greedy voxel mesher: solid cubes only (no water, neon or light).

The kit's characters (voxchar.py: the built-in avatars, NPCs, creatures) and
the app's canvas mesher fixtures (canvas_fixtures.py) mesh with it. Spaces
are meshed by wsd (server/internal/voxbuild), whose mesher grew out of this
one and also does water, neon and baked light.

mesh_grid() makes quads from the faces of a VoxelGrid that show, merges
equal neighbours, and shades corners by the cubes around them. Output is
split into square chunks and by material kind, in glTF's axes and winding.
"""

from __future__ import annotations

from gltfgen import r
import numpy as np

from voxel import AIR, VoxelGrid

# Corner brightness by how many of its 3 neighbours are solid (0 to 3).
AO_LEVELS = (1.0, 0.8, 0.64, 0.52)

GRAIN_SIZE = 16  # the grain texture repeats every 16 cubes, one texel each


class VoxMesh:
    """Indexed triangles for one material in one chunk."""

    def __init__(self) -> None:
        self.pos: list[tuple[float, float, float]] = []
        self.nrm: list[tuple[float, float, float]] = []
        self.col: list[tuple[float, float, float]] = []
        self.uv: list[tuple[float, float]] = []
        self.idx: list[int] = []
        self._seen: dict[tuple, int] = {}

    @property
    def triangles(self) -> int:
        return len(self.idx) // 3

    def vert(self, p, n, c, uv) -> int:
        key = (p, n, c, uv)
        i = self._seen.get(key)
        if i is None:
            i = len(self.pos)
            self._seen[key] = i
            self.pos.append(p)
            self.nrm.append(n)
            self.col.append(c)
            self.uv.append(uv)
        return i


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


def mesh_grid(grid: VoxelGrid, chunk: float = 16.0,
              hide_bottom: bool = True) -> dict[tuple[int, int], dict[str, VoxMesh]]:
    """The grid's visible faces, merged, per chunk and material kind.
    hide_bottom: faces looking down out of the grid's lowest layer are
    never seen (the ground), so they are left out."""
    pal = grid.palette
    v = grid.v
    n_chunk = max(1, int(round(chunk / grid.voxel)))

    solid = v != AIR
    linear = [(0.0, 0.0, 0.0)] + [pal.linear(i) for i in range(1, len(pal))]
    out: dict[tuple[int, int], dict[str, VoxMesh]] = {}
    lo, vs = grid.lo, grid.voxel

    for axis in range(3):
        b_ax, c_ax = [k for k in range(3) if k != axis]
        for sign in (1, -1):
            d = [0, 0, 0]
            d[axis] = sign
            nv = _neighbour(v, tuple(d))
            exposed = solid & (nv == AIR)
            if hide_bottom and axis == 1 and sign < 0:
                exposed[:, 0, :] = False
            if not exposed.any():
                continue

            # Ambient occlusion: cubes around each corner, in the
            # layer in front of the face.
            def occ(db: int, dc: int) -> np.ndarray:
                e = list(d)
                e[b_ax] += db
                e[c_ax] += dc
                return _neighbour(solid, tuple(e)).astype(np.uint8)

            side_b = {-1: occ(-1, 0), 1: occ(1, 0)}
            side_c = {-1: occ(0, -1), 1: occ(0, 1)}
            corners = []
            for db, dc in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                s1, s2 = side_b[db], side_c[dc]
                level = np.where((s1 == 1) & (s2 == 1), 3, s1 + s2 + occ(db, dc))
                corners.append(level.astype(np.int32))
            ao = corners[0] | (corners[1] << 2) | (corners[2] << 4) | (corners[3] << 6)
            uniform = (corners[0] == corners[1]) & (corners[1] == corners[2]) & (corners[2] == corners[3])
            # The merge key: colour, then corner shading.
            key = v.astype(np.int64) << 8 | ao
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
                colour = k >> 8
                levels = [(k >> (2 * q)) & 3 for q in range(4)]
                q = [0, 0, 0]
                q[axis] = s
                q[b_ax] = b0
                q[c_ax] = c0
                cx, cz = q[0] // n_chunk, q[2] // n_chunk
                mesh = out.setdefault((cx, cz), {}).setdefault(pal.material[colour], VoxMesh())
                rgb = linear[colour]
                ids = []
                for (bi, ci), lev in zip(((b0, c0), (b1, c0), (b1, c1), (b0, c1)), levels):
                    p = [0, 0, 0]
                    p[axis] = s + plane_off
                    p[b_ax] = bi
                    p[c_ax] = ci
                    pos = (r(lo[0] + p[0] * vs), r(lo[1] + p[1] * vs), r(lo[2] + p[2] * vs))
                    shade = AO_LEVELS[lev]
                    col = (r(rgb[0] * shade), r(rgb[1] * shade), r(rgb[2] * shade))
                    ids.append(mesh.vert(pos, normal, col, (r(bi / GRAIN_SIZE), r(ci / GRAIN_SIZE))))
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


def triangles(chunks: dict[tuple[int, int], dict[str, VoxMesh]]) -> int:
    return sum(m.triangles for parts in chunks.values() for m in parts.values())
