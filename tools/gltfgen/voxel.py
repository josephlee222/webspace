"""Voxel grids for the sample-space generators (voxel plan).

A generator fills a VoxelGrid with shape brushes and colour patterns, and
voxmesh.py turns the visible cube faces into a few large quads. Each cube
holds a palette index (0 is air).

    pal = Palette()
    stone = pal.add("stone", "#d8cbb4")
    grid = VoxelGrid((-8, 0, -8), (8, 6, 8), 0.25, pal)
    grid.box((-8, 0, -8), (8, 0.25, 8), slabs([stone, pal.add("stone2", "#cbbda3")], size=4))
    grid.cylinder((0, 0.25, 0), radius=1.5, height=0.5, fill="stone")

Positions are metres in world space; the grid snaps them to its cubes.
Everything after that snap is integer maths (numpy int64/uint64), so a
generator writes the same bytes on every OS and numpy build, and the
committed space.json can carry the scene's sha256.

Brush coordinates use "doubled" voxel units internally: a cube's centre is
at 2*i + 1, so a shape centred between cubes or with a half-cube radius is
still exact.
"""

from __future__ import annotations

import math
from collections.abc import Callable, Sequence

import numpy as np

import contract

AIR = 0

# Materials a palette entry can use; wsd draws them (a source may restyle them).
MATERIALS = ("voxel", "water", "glow")

# A fill is a palette index, a palette name, or a pattern: a function of the
# cube indexes (broadcastable int64 arrays) giving palette indexes.
Pattern = Callable[[np.ndarray, np.ndarray, np.ndarray], np.ndarray]


def srgb_to_linear(hex_colour: str) -> tuple[float, float, float]:
    """#rrggbb (sRGB, as artists write it) to linear RGB for COLOR_0."""
    s = hex_colour.lstrip("#")
    if len(s) != 6:
        raise ValueError(f"colour {hex_colour!r} is not #rrggbb")

    def lin(c: int) -> float:
        v = c / 255
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4

    return tuple(lin(int(s[i:i + 2], 16)) for i in (0, 2, 4))


class Palette:
    """Named colours. Index 0 is air; up to 255 colours."""

    def __init__(self) -> None:
        self.hex: list[str] = [""]
        self.material: list[str] = [""]
        self.names: dict[str, int] = {}
        # Water that flows: colour index -> (x, z) in metres a second. Side
        # faces of any water scroll down (falling water) in the app.
        self.flow: dict[int, tuple[float, float]] = {}
        # Glow that lights its surroundings: colour index -> light settings
        # (docs/voxel-spaces.md): the build puts one point light on each
        # cluster of these cubes.
        self.light: dict[int, dict] = {}
        # Neon glow: colour index -> settings (strength, spill, anim,
        # holo; docs/voxel-spaces.md); the colour glows in its own colour.
        self.neon: dict[int, dict] = {}

    def add(self, name: str, hex_colour: str, material: str = "voxel", flow=None, light: dict | None = None,
            neon: dict | None = None) -> int:
        if name in self.names:
            raise ValueError(f"palette already has {name!r}")
        if material not in MATERIALS:
            raise ValueError(f"material {material!r} is not one of {MATERIALS}")
        if flow is not None and material != "water":
            raise ValueError(f"{name}: only water flows")
        if light is not None and material != "glow":
            raise ValueError(f"{name}: only glow cubes give light")
        if neon is not None and material != "glow":
            raise ValueError(f"{name}: only glow cubes are neon")
        srgb_to_linear(hex_colour)  # validates
        if len(self.hex) > contract.MAX_VOX_COLOURS:
            raise ValueError(f"a palette holds at most {contract.MAX_VOX_COLOURS} colours")
        self.hex.append(hex_colour.lower())
        self.material.append(material)
        self.names[name] = len(self.hex) - 1
        if flow is not None:
            self.flow[self.names[name]] = (float(flow[0]), float(flow[1]))
        if light is not None:
            self.light[self.names[name]] = dict(light)
        if neon is not None:
            self.neon[self.names[name]] = dict(neon)
        return self.names[name]

    def __getitem__(self, name: str) -> int:
        return self.names[name]

    def __len__(self) -> int:
        return len(self.hex)

    def find_hex(self, hex_colour: str, material: str = "voxel") -> int | None:
        h = hex_colour.lower()
        for i in range(1, len(self.hex)):
            if self.hex[i] == h and self.material[i] == material:
                return i
        return None

    def linear(self, index: int) -> tuple[float, float, float]:
        return srgb_to_linear(self.hex[index])


# ---------------------------------------------------------------------------
# Hashing and patterns
# ---------------------------------------------------------------------------


def hash3(ix, iy, iz, seed: int = 0) -> np.ndarray:
    """A 16-bit hash of integer cube coordinates (uint64 wraps, so it is
    the same everywhere)."""
    with np.errstate(over="ignore"):
        x = np.asarray(ix).astype(np.uint64)
        y = np.asarray(iy).astype(np.uint64)
        z = np.asarray(iz).astype(np.uint64)
        h = (x * np.uint64(73856093)) ^ (y * np.uint64(19349663)) ^ (z * np.uint64(83492791))
        h ^= np.uint64((seed * 2654435761) & 0xFFFFFFFFFFFFFFFF)
        h = (h ^ (h >> np.uint64(13))) * np.uint64(1274126177)
        h ^= h >> np.uint64(16)
        return (h & np.uint64(0xFFFF)).astype(np.int64)


def _pick(colours: Sequence[int], h: np.ndarray, weights: Sequence[int] | None = None) -> np.ndarray:
    """Chooses from `colours` by a 16-bit hash, by integer weights."""
    cols = np.asarray(colours, np.uint8)
    w = np.asarray(weights if weights is not None else [1] * len(cols), np.int64)
    if len(w) != len(cols) or (w <= 0).any():
        raise ValueError("weights must be positive, one per colour")
    edges = np.cumsum(w) * 65536 // w.sum()  # integer thresholds in [0, 65536]
    return cols[np.searchsorted(edges, h, side="right").clip(0, len(cols) - 1)]


def solid(colour: int) -> Pattern:
    return lambda ix, iy, iz: np.full(np.broadcast(ix, iy, iz).shape, colour, np.uint8)


def noise(colours: Sequence[int], weights: Sequence[int] | None = None, seed: int = 0, cell: int = 1) -> Pattern:
    """Random colour per cube (or per cell of cell^3 cubes): weathered stone,
    grass, gravel."""

    def f(ix, iy, iz):
        return _pick(colours, hash3(ix // cell, iy // cell, iz // cell, seed), weights)

    return f


def stripes(colours: Sequence[int], width: int = 1, axis: str = "y") -> Pattern:
    """Bands `width` cubes thick across an axis (awnings, wainscot)."""
    k = "xyz".index(axis)

    def f(ix, iy, iz):
        band = np.asarray(colours, np.uint8)[((ix, iy, iz)[k] // width) % len(colours)]
        return np.broadcast_to(band, np.broadcast(ix, iy, iz).shape)

    return f


def checker(a: int, b: int, size: int = 1) -> Pattern:
    def f(ix, iy, iz):
        odd = ((ix // size) + (iy // size) + (iz // size)) % 2
        return np.where(odd == 0, np.uint8(a), np.uint8(b)).astype(np.uint8)

    return f


def bricks(brick: Sequence[int] | int, mortar: int, length: int = 4, height: int = 2, seed: int = 0) -> Pattern:
    """Running-bond brickwork on walls facing X or Z: each course is `height`
    cubes (the top one mortar), each brick `length` cubes (the last one
    mortar), every other course shifted by half a brick. `brick` may be a
    list of colours, chosen per brick."""
    colours = [brick] if isinstance(brick, int) else list(brick)

    def f(ix, iy, iz):
        along = ix + iz  # walls are axis-aligned, so only one of them varies
        course = iy // height
        shifted = along + (course % 2) * (length // 2)
        unit = shifted // length
        is_mortar = ((iy % height) == height - 1) | ((shifted % length) == length - 1)
        col = _pick(colours, hash3(unit, course, 0, seed))
        return np.where(is_mortar, np.uint8(mortar), col).astype(np.uint8)

    return f


def planks(colours: Sequence[int], width: int = 2, length: int = 12, axis: str = "x", seed: int = 0) -> Pattern:
    """Floorboards (or panelling) running along `axis` ("x" or "z"): boards
    `width` cubes wide, ends staggered, a colour per board piece."""
    if axis not in ("x", "z"):
        raise ValueError("planks run along x or z")

    def f(ix, iy, iz):
        along, across = (ix, iz) if axis == "x" else (iz, ix)
        board = across // width
        offset = (hash3(board, 0, 0, seed + 1) % length)
        piece = (along + offset) // length
        return _pick(colours, hash3(board, piece, iy, seed))

    return f


def slabs(colours: Sequence[int], size: int = 4, grout: int | None = None, seed: int = 0) -> Pattern:
    """Paving: square slabs of size x size cubes, a colour per slab, with an
    optional grout line on the slab's -x and -z edges."""

    def f(ix, iy, iz):
        tx, tz = ix // size, iz // size
        col = _pick(colours, hash3(tx, 0, tz, seed))
        if grout is None:
            return np.broadcast_to(col, np.broadcast(ix, iy, iz).shape).astype(np.uint8)
        edge = ((ix % size) == 0) | ((iz % size) == 0)
        return np.where(edge, np.uint8(grout), col).astype(np.uint8)

    return f


# ---------------------------------------------------------------------------
# The grid
# ---------------------------------------------------------------------------


class VoxelGrid:
    """A box of cubes from `lo` to `hi` (metres), `voxel` metres each.

    Brushes take metres and a fill, and a mode:
      "set"     overwrite (default)
      "empty"   only fill air (grow leaves around a trunk)
      "replace" only recolour cubes that are already there (paint)
    Use fill=AIR (0) to carve.
    """

    def __init__(self, lo: Sequence[float], hi: Sequence[float], voxel: float, palette: Palette) -> None:
        if voxel <= 0:
            raise ValueError("voxel size must be positive")
        self.voxel = float(voxel)
        self.lo = tuple(float(v) for v in lo)
        self.shape = tuple(self._steps(top - low) for low, top in zip(self.lo, hi))
        if min(self.shape) <= 0:
            raise ValueError("grid has no cubes")
        self.palette = palette
        self.v = np.zeros(self.shape, np.uint8)

    # coordinates ------------------------------------------------------------
    def _steps(self, metres: float) -> int:
        """Whole cubes in a length or position. Half a cube always goes up
        (round() would go to the even one), so a shape is as many cubes wide
        wherever it stands; the small extra takes up float error."""
        return math.floor(metres / self.voxel + 0.5 + 1e-6)

    def _span(self, p0, p1) -> tuple[list[int], list[int]]:
        """The cubes [a, b) between corners p0 and p1 (metres). A span too
        thin to hold a cube is an error: the caller meant to draw something
        and nothing would show."""
        a = [self._steps(min(p0[k], p1[k]) - self.lo[k]) for k in range(3)]
        b = [self._steps(max(p0[k], p1[k]) - self.lo[k]) for k in range(3)]
        for k in range(3):
            size = abs(p1[k] - p0[k])
            if a[k] == b[k] and size > 1e-6:
                raise ValueError(f"{size:g} m along {'xyz'[k]} at {min(p0[k], p1[k]):g} holds no {self.voxel:g} m cube, "
                                 "so nothing would be drawn (paint a surface with mark())")
        return a, b

    def index(self, p: Sequence[float]) -> tuple[int, int, int]:
        """The cube whose low corner is nearest to point p (metres)."""
        return tuple(self._steps(p[k] - self.lo[k]) for k in range(3))

    def _d(self, value: float, axis: int) -> int:
        """A position in doubled cube units (cube centres are odd)."""
        return int(round(2 * (value - self.lo[axis]) / self.voxel))

    def _dl(self, length: float) -> int:
        """A length in doubled cube units."""
        return int(round(2 * length / self.voxel))

    def world(self, index: Sequence[int]) -> tuple[float, float, float]:
        """Low corner of a cube in metres."""
        return tuple(self.lo[k] + index[k] * self.voxel for k in range(3))

    def _clip(self, a, b):
        a = [max(0, min(self.shape[k], a[k])) for k in range(3)]
        b = [max(0, min(self.shape[k], b[k])) for k in range(3)]
        return a, b

    # painting ---------------------------------------------------------------
    def _resolve(self, fill) -> Pattern:
        if callable(fill):
            return fill
        if isinstance(fill, str):
            return solid(self.palette[fill])
        if isinstance(fill, (int, np.integer)) and 0 <= int(fill) < len(self.palette):
            return solid(int(fill))
        raise ValueError(f"fill {fill!r} is not a palette index, name or pattern")

    def paint(self, a, b, mask_fn, fill, mode: str = "set") -> int:
        """Core of every brush: in index box [a, b), where mask_fn(ix, iy, iz)
        is true, write `fill`. ix/iy/iz are broadcastable int64 index arrays.
        Returns the number of cubes written."""
        a, b = self._clip(a, b)
        if any(b[k] <= a[k] for k in range(3)):
            return 0
        ix, iy, iz = np.ogrid[a[0]:b[0], a[1]:b[1], a[2]:b[2]]
        ix, iy, iz = ix.astype(np.int64), iy.astype(np.int64), iz.astype(np.int64)
        shape = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
        mask = np.broadcast_to(np.asarray(mask_fn(ix, iy, iz), bool), shape)
        view = self.v[a[0]:b[0], a[1]:b[1], a[2]:b[2]]
        if mode == "empty":
            mask = mask & (view == AIR)
        elif mode == "replace":
            mask = mask & (view != AIR)
        elif mode != "set":
            raise ValueError(f"mode {mode!r} is not set, empty or replace")
        if not mask.any():
            return 0
        colours = np.broadcast_to(np.asarray(self._resolve(fill)(ix, iy, iz), np.uint8), shape)
        view[mask] = colours[mask]
        return int(mask.sum())

    # brushes ----------------------------------------------------------------
    def box(self, p0, p1, fill, mode: str = "set") -> int:
        """Every cube between corners p0 and p1 (metres)."""
        a, b = self._span(p0, p1)
        return self.paint(a, b, lambda ix, iy, iz: True, fill, mode)

    def mark(self, p0, p1, y: float, fill) -> int:
        """Paint on a floor whose top is at height y: recolours the cubes
        under the surface between corners p0 and p1 (x, z in metres). Road
        lines and tiles have no height of their own."""
        return self.box((p0[0], y - self.voxel, p0[1]), (p1[0], y, p1[1]), fill, mode="replace")

    def cylinder(self, base, radius: float, height: float, fill, inner: float = 0.0, mode: str = "set") -> int:
        """Upright cylinder (or a tube with `inner` > 0) standing on base."""
        cx, cz = self._d(base[0], 0), self._d(base[2], 2)
        ro, ri = self._dl(radius), self._dl(inner)
        y0 = self._steps(base[1] - self.lo[1])
        a = [(cx - ro) // 2 - 1, y0, (cz - ro) // 2 - 1]
        b = [(cx + ro) // 2 + 1, y0 + self._steps(height), (cz + ro) // 2 + 1]

        def m(ix, iy, iz):
            d2 = (2 * ix + 1 - cx) ** 2 + (2 * iz + 1 - cz) ** 2
            return (d2 <= ro * ro) & (d2 >= ri * ri) if ri > 0 else d2 <= ro * ro

        return self.paint(a, b, m, fill, mode)

    def ring(self, base, inner: float, outer: float, height: float, fill, mode: str = "set") -> int:
        """A round wall: a fountain rim, a column's moulding."""
        return self.cylinder(base, outer, height, fill, inner=inner, mode=mode)

    def ellipsoid(self, centre, radii, fill, mode: str = "set", holes: float = 0.0, seed: int = 0) -> int:
        """A sphere or ellipsoid. `holes` (0 to 1) drops that share of the
        cubes in its outer shell, by a hash: leafy canopies."""
        c = [self._d(centre[k], k) for k in range(3)]
        rx, ry, rz = (max(1, self._dl(r)) for r in radii)
        lim = (rx * ry * rz) ** 2
        cut = int(round(holes * 65536))
        a = [(c[0] - rx) // 2 - 1, (c[1] - ry) // 2 - 1, (c[2] - rz) // 2 - 1]
        b = [(c[0] + rx) // 2 + 1, (c[1] + ry) // 2 + 1, (c[2] + rz) // 2 + 1]

        def m(ix, iy, iz):
            dx, dy, dz = 2 * ix + 1 - c[0], 2 * iy + 1 - c[1], 2 * iz + 1 - c[2]
            d = dx * dx * (ry * rz) ** 2 + dy * dy * (rx * rz) ** 2 + dz * dz * (rx * ry) ** 2
            inside = d <= lim
            if cut:
                shell = d * 10 > lim * 6
                inside = inside & ~(shell & (hash3(ix, iy, iz, seed) < cut))
            return inside

        return self.paint(a, b, m, fill, mode)

    def cone(self, base, radius: float, height: float, fill, top_radius: float = 0.0, mode: str = "set") -> int:
        """Upright cone or frustum: conifers, roofs, finials."""
        cx, cz = self._d(base[0], 0), self._d(base[2], 2)
        rb, rt = self._dl(radius), self._dl(top_radius)
        y0 = self._steps(base[1] - self.lo[1])
        h = self._steps(height)
        if h <= 0:
            return 0
        big = max(rb, rt)
        a = [(cx - big) // 2 - 1, y0, (cz - big) // 2 - 1]
        b = [(cx + big) // 2 + 1, y0 + h, (cz + big) // 2 + 1]

        def m(ix, iy, iz):
            yy = 2 * (iy - y0) + 1  # doubled height of the cube centre
            rad = rb * 2 * h + (rt - rb) * yy  # radius at yy, times 2h
            d2 = (2 * ix + 1 - cx) ** 2 + (2 * iz + 1 - cz) ** 2
            return (rad >= 0) & (d2 * (2 * h) ** 2 <= rad * rad)

        return self.paint(a, b, m, fill, mode)

    def slope(self, p0, p1, fill, rise: str = "-z", mode: str = "set") -> int:
        """A wedge in box p0..p1, empty at one end and full height at the
        end `rise` points to ("+x", "-x", "+z", "-z"): ramps, roofs."""
        if rise not in ("+x", "-x", "+z", "-z"):
            raise ValueError("rise is +x, -x, +z or -z")
        a, b = self._span(p0, p1)
        k = 0 if rise[1] == "x" else 2
        length, height = b[k] - a[k], b[1] - a[1]

        def m(ix, iy, iz):
            along = (ix, iy, iz)[k] - a[k]
            if rise[0] == "-":
                along = length - 1 - along
            return (2 * (iy - a[1]) + 1) * length <= (2 * along + 1) * height

        return self.paint(a, b, m, fill, mode)

    def units(self, metres: float) -> int:
        """A length in the doubled cube units region() masks use (a cube is 2)."""
        return self._dl(metres)

    def region(self, p0, p1, mask: Callable, fill, mode: str = "set") -> int:
        """Any shape: paints cubes in box p0..p1 (metres) where mask(u, v, w)
        is true. u, v, w are the cube's centre in doubled cube units from
        the world origin (x = u * voxel / 2), so masks stay integer: compare
        against units(metres). The grid's lo should be a multiple of half a
        cube for exact centres."""
        off = [int(round(2 * self.lo[k] / self.voxel)) + 1 for k in range(3)]
        a, b = self._span(p0, p1)

        def m(ix, iy, iz):
            return mask(2 * ix + off[0], 2 * iy + off[1], 2 * iz + off[2])

        return self.paint(a, b, m, fill, mode)

    def extrude(self, rows: Sequence[str], key: dict[str, object], at, plane: str = "xy", depth: float | None = None,
                mode: str = "set") -> int:
        """Draws a picture made of characters, one cube each, and pushes it
        `depth` metres (default one cube) out of its plane:
          "xy": upright, facing +z; rows[0] is the top row, columns go +x
          "zy": upright, facing +x; rows[0] is the top row, columns go +z
          "xz": lying flat; rows go +z, columns go +x
        `at` is the picture's low corner in metres. Characters missing from
        `key` (spaces, dots) are left alone; `key` maps characters to
        palette indexes or names (AIR carves)."""
        if plane not in ("xy", "zy", "xz"):
            raise ValueError("plane is xy, zy or xz")
        if not rows:
            return 0
        width = max(len(row) for row in rows)
        n = len(rows)
        d = 1 if depth is None else max(1, self._steps(depth))
        o = self.index(at)
        lut = np.zeros(256, np.uint8)
        known = np.zeros(256, bool)
        for ch, fill in key.items():
            known[ord(ch)] = True
            lut[ord(ch)] = self.palette[fill] if isinstance(fill, str) else int(fill)
        pic = np.zeros((n, width), np.uint8)
        for i, row in enumerate(rows):
            pic[i, :len(row)] = np.frombuffer(row.encode("latin-1"), np.uint8)
        if plane == "xy":
            # x = column, y = (n - 1 - row), z = depth
            cube = np.broadcast_to(pic[::-1].T[:, :, None], (width, n, d))
        elif plane == "zy":
            # x = depth, y = (n - 1 - row), z = column
            cube = np.broadcast_to(pic[::-1][None, :, :], (d, n, width))
        else:
            # x = column, y = depth, z = row
            cube = np.broadcast_to(pic.T[:, None, :], (width, d, n))
        return self.place(cube.copy(), o, lut=lut, known=known, mode=mode)

    def place(self, cubes: np.ndarray, at_index: Sequence[int], lut: np.ndarray | None = None,
              known: np.ndarray | None = None, mode: str = "set") -> int:
        """Copies a block of palette indexes (0 = leave alone) into the grid
        with its low corner at cube `at_index`. With `lut`, cube values are
        first mapped through it (and `known` says which values count)."""
        cubes = np.asarray(cubes)
        a = list(at_index)
        b = [a[k] + cubes.shape[k] for k in range(3)]
        ca, cb = self._clip(a, b)
        if any(cb[k] <= ca[k] for k in range(3)):
            return 0
        src = cubes[ca[0] - a[0]:cb[0] - a[0], ca[1] - a[1]:cb[1] - a[1], ca[2] - a[2]:cb[2] - a[2]]
        if lut is not None:
            mask = known[src] if known is not None else src != 0
            src = lut[src]
        else:
            src = src.astype(np.uint8)
            mask = src != AIR
        view = self.v[ca[0]:cb[0], ca[1]:cb[1], ca[2]:cb[2]]
        if mode == "empty":
            mask = mask & (view == AIR)
        elif mode == "replace":
            mask = mask & (view != AIR)
        view[mask] = src[mask]
        return int(mask.sum())

    # whole-grid helpers -----------------------------------------------------
    def count(self, fill: int | str | None = None) -> int:
        if fill is None:
            return int(np.count_nonzero(self.v))
        i = self.palette[fill] if isinstance(fill, str) else int(fill)
        return int(np.count_nonzero(self.v == i))

    def downsampled(self, factor: int = 2, min_filled: int | None = None) -> "VoxelGrid":
        """A coarser copy (cubes `factor` times bigger), for far-away LOD
        meshes. A big cube is filled when at least `min_filled` of its small
        cubes are (default half), with their most common colour (ties go to
        the lower palette index)."""
        f = int(factor)
        need = (f ** 3) // 2 if min_filled is None else int(min_filled)
        shape = tuple(-(-s // f) for s in self.shape)
        padded = np.zeros(tuple(s * f for s in shape), np.uint8)
        padded[:self.shape[0], :self.shape[1], :self.shape[2]] = self.v
        blocks = padded.reshape(shape[0], f, shape[1], f, shape[2], f).transpose(0, 2, 4, 1, 3, 5).reshape(*shape, -1)
        filled = np.count_nonzero(blocks, axis=-1)
        best = np.zeros(shape, np.uint8)
        best_n = np.zeros(shape, np.int64)
        for colour in np.unique(blocks):
            if colour == AIR:
                continue
            n = np.count_nonzero(blocks == colour, axis=-1)
            better = n > best_n
            best[better] = colour
            best_n[better] = n[better]
        out = VoxelGrid.__new__(VoxelGrid)
        out.voxel = self.voxel * f
        out.lo = self.lo
        out.shape = shape
        out.palette = self.palette
        out.v = np.where(filled >= need, best, np.uint8(AIR)).astype(np.uint8)
        return out
