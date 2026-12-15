"""Small helpers for writing glTF 2.0 binaries (.glb) from Python.

Standard library only. Used by the sample and avatar generators, so their
output is byte-identical on every OS: every float is rounded with r()
before it is written.

    from gltfgen import Mesh, box, cylinder, sphere, GLB, png_rgb, pack_glb
"""

from __future__ import annotations

import json
import math
import struct
import zlib

ROUND = 5  # decimal places kept for every float, for cross-platform hashes


def r(x: float) -> float:
    v = round(x, ROUND)
    return 0.0 if v == 0 else v  # no -0.0


# ---------------------------------------------------------------------------
# Geometry
# ---------------------------------------------------------------------------


class Mesh:
    """Triangle list for one material. Positions, normals, UVs, indices."""

    def __init__(self) -> None:
        self.pos: list[tuple[float, float, float]] = []
        self.nrm: list[tuple[float, float, float]] = []
        self.uv: list[tuple[float, float]] = []
        self.idx: list[int] = []

    @property
    def triangles(self) -> int:
        return len(self.idx) // 3

    def vert(self, p, n, uv) -> int:
        self.pos.append((r(p[0]), r(p[1]), r(p[2])))
        self.nrm.append((r(n[0]), r(n[1]), r(n[2])))
        self.uv.append((r(uv[0]), r(uv[1])))
        return len(self.pos) - 1

    def tri(self, a: int, b: int, c: int) -> None:
        self.idx += (a, b, c)


class Xform:
    """Yaw rotation (degrees, about +Y) then translation."""

    def __init__(self, t=(0.0, 0.0, 0.0), yaw: float = 0.0) -> None:
        self.t = t
        a = math.radians(yaw)
        self.c, self.s = math.cos(a), math.sin(a)

    def p(self, v):
        x, y, z = v
        return (self.c * x + self.s * z + self.t[0], y + self.t[1], -self.s * x + self.c * z + self.t[2])

    def n(self, v):
        x, y, z = v
        return (self.c * x + self.s * z, y, -self.s * x + self.c * z)


def quad(m: Mesh, xf: Xform, corners, normal, uvs) -> None:
    n = xf.n(normal)
    i = [m.vert(xf.p(c), n, uv) for c, uv in zip(corners, uvs)]
    m.tri(i[0], i[1], i[2])
    m.tri(i[0], i[2], i[3])


def box(m: Mesh, center, size, yaw: float = 0.0, uv_scale: float = 1.0) -> None:
    """Axis-aligned (before yaw) box with flat faces; UVs in metres * uv_scale."""
    xf = Xform(center, yaw)
    hx, hy, hz = (s / 2 for s in size)
    sx, sy, sz = (s * uv_scale for s in size)
    faces = [
        # normal, 4 corners counter-clockwise seen from outside, uv extent
        ((1, 0, 0), [(hx, -hy, hz), (hx, -hy, -hz), (hx, hy, -hz), (hx, hy, hz)], (sz, sy)),
        ((-1, 0, 0), [(-hx, -hy, -hz), (-hx, -hy, hz), (-hx, hy, hz), (-hx, hy, -hz)], (sz, sy)),
        ((0, 1, 0), [(-hx, hy, hz), (hx, hy, hz), (hx, hy, -hz), (-hx, hy, -hz)], (sx, sz)),
        ((0, -1, 0), [(-hx, -hy, -hz), (hx, -hy, -hz), (hx, -hy, hz), (-hx, -hy, hz)], (sx, sz)),
        ((0, 0, 1), [(-hx, -hy, hz), (hx, -hy, hz), (hx, hy, hz), (-hx, hy, hz)], (sx, sy)),
        ((0, 0, -1), [(hx, -hy, -hz), (-hx, -hy, -hz), (-hx, hy, -hz), (hx, hy, -hz)], (sx, sy)),
    ]
    for normal, corners, (u, v) in faces:
        quad(m, xf, corners, normal, [(0, v), (u, v), (u, 0), (0, 0)])


def cylinder(m: Mesh, base, radius: float, height: float, segs: int, caps: bool = True) -> None:
    bx, by, bz = base
    ring = []
    for k in range(segs + 1):
        a = 2 * math.pi * k / segs
        ring.append((math.cos(a), math.sin(a), k / segs))
    circ = 2 * math.pi * radius
    for k in range(segs):
        (c0, s0, u0), (c1, s1, u1) = ring[k], ring[k + 1]
        a = m.vert((bx + radius * c0, by, bz - radius * s0), (c0, 0, -s0), (u0 * circ, height))
        b = m.vert((bx + radius * c1, by, bz - radius * s1), (c1, 0, -s1), (u1 * circ, height))
        c = m.vert((bx + radius * c1, by + height, bz - radius * s1), (c1, 0, -s1), (u1 * circ, 0))
        d = m.vert((bx + radius * c0, by + height, bz - radius * s0), (c0, 0, -s0), (u0 * circ, 0))
        m.tri(a, b, c)
        m.tri(a, c, d)
    if caps:
        disc(m, (bx, by + height, bz), radius, segs, up=True)
        disc(m, (bx, by, bz), radius, segs, up=False)


def disc(m: Mesh, center, radius: float, segs: int, up: bool = True) -> None:
    cx, cy, cz = center
    n = (0, 1, 0) if up else (0, -1, 0)
    mid = m.vert(center, n, (cx, cz))
    for k in range(segs):
        a0, a1 = 2 * math.pi * k / segs, 2 * math.pi * (k + 1) / segs
        p0 = (cx + radius * math.cos(a0), cy, cz - radius * math.sin(a0))
        p1 = (cx + radius * math.cos(a1), cy, cz - radius * math.sin(a1))
        i0, i1 = m.vert(p0, n, (p0[0], p0[2])), m.vert(p1, n, (p1[0], p1[2]))
        if up:
            m.tri(mid, i0, i1)
        else:
            m.tri(mid, i1, i0)


def ring(m: Mesh, base, r_in: float, r_out: float, height: float, segs: int) -> None:
    """A round wall: outer side, inner side and a flat top (fountain rim)."""
    bx, by, bz = base
    top = by + height
    for k in range(segs):
        a0, a1 = 2 * math.pi * k / segs, 2 * math.pi * (k + 1) / segs
        c0, s0, c1, s1 = math.cos(a0), math.sin(a0), math.cos(a1), math.sin(a1)

        def P(rad, c, s, y):
            return (bx + rad * c, y, bz - rad * s)

        # outer
        a = m.vert(P(r_out, c0, s0, by), (c0, 0, -s0), (k, height))
        b = m.vert(P(r_out, c1, s1, by), (c1, 0, -s1), (k + 1, height))
        c = m.vert(P(r_out, c1, s1, top), (c1, 0, -s1), (k + 1, 0))
        d = m.vert(P(r_out, c0, s0, top), (c0, 0, -s0), (k, 0))
        m.tri(a, b, c)
        m.tri(a, c, d)
        # inner (faces the centre)
        a = m.vert(P(r_in, c1, s1, by), (-c1, 0, s1), (k + 1, height))
        b = m.vert(P(r_in, c0, s0, by), (-c0, 0, s0), (k, height))
        c = m.vert(P(r_in, c0, s0, top), (-c0, 0, s0), (k, 0))
        d = m.vert(P(r_in, c1, s1, top), (-c1, 0, s1), (k + 1, 0))
        m.tri(a, b, c)
        m.tri(a, c, d)
        # top
        up = (0, 1, 0)
        a = m.vert(P(r_in, c0, s0, top), up, (k, 0))
        b = m.vert(P(r_out, c0, s0, top), up, (k, 1))
        c = m.vert(P(r_out, c1, s1, top), up, (k + 1, 1))
        d = m.vert(P(r_in, c1, s1, top), up, (k + 1, 0))
        m.tri(a, b, c)
        m.tri(a, c, d)


def sphere(m: Mesh, center, radius: float, segs: int, rings: int, y_scale: float = 1.0, hemi: bool = False) -> None:
    """UV sphere. hemi=True keeps the upper half only (pavilion dome)."""
    cx, cy, cz = center
    top_ring = rings // 2 if hemi else rings
    grid = []
    for j in range(top_ring + 1):
        # j=0 is the top pole; for a hemisphere stop at the equator
        phi = math.pi * j / rings
        row = []
        for k in range(segs + 1):
            th = 2 * math.pi * k / segs
            nx, ny, nz = math.sin(phi) * math.cos(th), math.cos(phi), -math.sin(phi) * math.sin(th)
            p = (cx + radius * nx, cy + radius * ny * y_scale, cz + radius * nz)
            row.append(m.vert(p, (nx, ny, nz), (k / segs * 4, j / rings * 2)))
        grid.append(row)
    for j in range(top_ring):
        for k in range(segs):
            a, b = grid[j][k], grid[j][k + 1]
            c, d = grid[j + 1][k + 1], grid[j + 1][k]
            if j == 0:
                m.tri(a, d, c)  # pole: one triangle
            elif j == rings - 1:
                m.tri(a, d, b)
            else:
                m.tri(a, d, c)
                m.tri(a, c, b)


def wedge(m: Mesh, center, width: float, length: float, height: float, yaw: float = 0.0) -> None:
    """A ramp rising along local -Z from 0 at +length/2 to `height` at -length/2."""
    xf = Xform(center, yaw)
    hw, hl = width / 2, length / 2
    slope_n = (0, length, height)
    ln = math.hypot(length, height)
    slope_n = (0, slope_n[1] / ln, slope_n[2] / ln)
    quad(m, xf, [(-hw, 0, hl), (hw, 0, hl), (hw, height, -hl), (-hw, height, -hl)], slope_n,
          [(0, ln), (width, ln), (width, 0), (0, 0)])
    quad(m, xf, [(-hw, 0, -hl), (hw, 0, -hl), (hw, 0, hl), (-hw, 0, hl)], (0, -1, 0),
          [(0, 0), (width, 0), (width, length), (0, length)])
    quad(m, xf, [(hw, 0, -hl), (-hw, 0, -hl), (-hw, height, -hl), (hw, height, -hl)], (0, 0, -1),
          [(0, height), (width, height), (width, 0), (0, 0)])
    for sx, n in ((hw, (1, 0, 0)), (-hw, (-1, 0, 0))):
        nn = xf.n(n)
        pts = [(sx, 0, hl), (sx, 0, -hl), (sx, height, -hl)]
        uvs = [(0, height), (length, height), (length, 0)]
        i = [m.vert(xf.p(p), nn, uv) for p, uv in zip(pts, uvs)]
        if sx > 0:
            m.tri(i[0], i[1], i[2])
        else:
            m.tri(i[0], i[2], i[1])


def wedge_hull(width: float, length: float, height: float) -> list[tuple[float, float, float]]:
    """The six corners of wedge() in local space, for a convex collider mesh."""
    hw, hl = width / 2, length / 2
    return [(-hw, 0, hl), (hw, 0, hl), (-hw, 0, -hl), (hw, 0, -hl), (-hw, height, -hl), (hw, height, -hl)]


# ---------------------------------------------------------------------------
# Textures (procedural, PNG written with zlib)
# ---------------------------------------------------------------------------


def hash01(x: int, y: int, seed: int) -> float:
    h = (x * 374761393 + y * 668265263 + seed * 2147483647) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((h ^ (h >> 16)) & 0xFFFF) / 0xFFFF


def value_noise(x: float, y: float, cell: int, seed: int, size: int) -> float:
    """Tileable value noise with period `size` pixels."""
    n = size // cell
    gx, gy = x / cell, y / cell
    x0, y0 = int(gx), int(gy)
    fx, fy = gx - x0, gy - y0
    fx, fy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)

    def h(i, j):
        return hash01(i % n, j % n, seed)

    a = h(x0, y0) + (h(x0 + 1, y0) - h(x0, y0)) * fx
    b = h(x0, y0 + 1) + (h(x0 + 1, y0 + 1) - h(x0, y0 + 1)) * fx
    return a + (b - a) * fy


def png_rgb(width: int, height: int, rgb: bytes) -> bytes:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    stride = width * 3
    raw = b"".join(b"\x00" + rgb[y * stride:(y + 1) * stride] for y in range(height))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def yaw_quat(yaw_deg: float):
    h = math.radians(yaw_deg) / 2
    return [0.0, r(math.sin(h)), 0.0, r(math.cos(h))]


class GLB:
    def __init__(self) -> None:
        self.bin = bytearray()
        self.views: list[dict] = []
        self.accessors: list[dict] = []

    def _view(self, data: bytes, target: int | None = None) -> int:
        while len(self.bin) % 4:
            self.bin += b"\x00"
        v = {"buffer": 0, "byteOffset": len(self.bin), "byteLength": len(data)}
        if target:
            v["target"] = target
        self.bin += data
        self.views.append(v)
        return len(self.views) - 1

    def accessor_vec(self, rows, kind: str, minmax: bool = False, target: int | None = 34962) -> int:
        """Float rows (VEC2/3/4, MAT4, or 1-tuples for SCALAR). target=None
        for data that is not a vertex attribute (animation, bind matrices)."""
        n = len(rows[0])
        data = b"".join(struct.pack(f"<{n}f", *row) for row in rows)
        a = {"bufferView": self._view(data, target), "componentType": 5126, "count": len(rows), "type": kind}
        if minmax:
            a["min"] = [min(row[i] for row in rows) for i in range(n)]
            a["max"] = [max(row[i] for row in rows) for i in range(n)]
        self.accessors.append(a)
        return len(self.accessors) - 1

    def accessor_u8(self, rows, kind: str) -> int:
        """Unsigned-byte vertex attribute rows (JOINTS_0 with < 256 joints)."""
        n = len(rows[0])
        data = b"".join(struct.pack(f"<{n}B", *row) for row in rows)
        self.accessors.append({"bufferView": self._view(data, 34962), "componentType": 5121,
                               "count": len(rows), "type": kind})
        return len(self.accessors) - 1

    def accessor_idx(self, idx) -> int:
        big = max(idx) > 65535
        fmt, ctype = ("<I", 5125) if big else ("<H", 5123)
        data = b"".join(struct.pack(fmt, i) for i in idx)
        self.accessors.append({"bufferView": self._view(data, 34963), "componentType": ctype,
                               "count": len(idx), "type": "SCALAR"})
        return len(self.accessors) - 1

    def image(self, png: bytes) -> int:
        return self._view(png)


def pack_glb(doc: dict, binary: bytes) -> bytes:
    """GLB container: 12-byte header, JSON chunk, BIN chunk (both 4-aligned)."""
    js = json.dumps(doc, separators=(",", ":")).encode()
    js += b" " * (-len(js) % 4)
    binary = bytes(binary) + b"\x00" * (-len(binary) % 4)
    total = 12 + 8 + len(js) + 8 + len(binary)
    return (struct.pack("<III", 0x46546C67, 2, total) + struct.pack("<II", len(js), 0x4E4F534A) + js +
            struct.pack("<II", len(binary), 0x004E4942) + binary)
