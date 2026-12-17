"""MagicaVoxel .vox files: read them, and stamp a model into a VoxelGrid
(voxel plan, VX-2). Goxel (open source) and MagicaVoxel both write them,
so a person can hand-make a statue or a sign for a generated space.

    model = read_vox(Path("props/statue.vox").read_bytes())[0]
    stamp(grid, model, at=(4.0, 0.25, -2.0), turns=1)

The format (version 150 and 200): a "VOX " header, then a MAIN chunk
holding SIZE + XYZI pairs (one per model) and an RGBA palette. Scene-graph
chunks (nTRN, nGRP, nSHP, layers, materials) are skipped: each model is
stamped on its own. In the file Z is up and Y points away from the
viewer; in a space Y is up and -Z is forward, so a model keeps its front.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass, field

import numpy as np

from voxel import AIR, VoxelGrid

MAX_SIDE = 256  # MagicaVoxel's own limit per model


class VoxError(ValueError):
    pass


@dataclass
class VoxModel:
    """One model: size in the file's axes (x, y, z-up) and its cubes as
    (x, y, z, colour index 1..255) rows; `palette` holds 256 RGBA tuples,
    where palette[i - 1] is colour index i."""

    size: tuple[int, int, int]
    cubes: np.ndarray  # (n, 4) uint8
    palette: list[tuple[int, int, int, int]] = field(default_factory=list)

    def to_space(self) -> np.ndarray:
        """The cubes as a (x, y-up, z) array of colour indexes, front to -Z."""
        sx, sy, sz = self.size
        out = np.zeros((sx, sz, sy), np.uint8)
        if len(self.cubes):
            x, y, z, c = (self.cubes[:, k].astype(np.int64) for k in range(4))
            out[x, z, sy - 1 - y] = c
        return out


def _chunks(data: bytes, start: int, end: int):
    i = start
    while i < end:
        if i + 12 > end:
            raise VoxError("chunk header past the end of the file")
        cid, n_content, n_children = struct.unpack_from("<4sii", data, i)
        body = i + 12
        if n_content < 0 or n_children < 0 or body + n_content + n_children > end:
            raise VoxError(f"chunk {cid!r} runs past its parent")
        yield cid, data[body:body + n_content], body + n_content, body + n_content + n_children
        i = body + n_content + n_children


def read_vox(data: bytes) -> list[VoxModel]:
    """Every model in a .vox file, with the file's palette."""
    if len(data) < 20 or data[:4] != b"VOX ":
        raise VoxError("not a .vox file")
    version = struct.unpack_from("<i", data, 4)[0]
    if version not in (150, 200):
        raise VoxError(f".vox version {version} is not 150 or 200")
    main = list(_chunks(data, 8, len(data)))
    if not main or main[0][0] != b"MAIN":
        raise VoxError("no MAIN chunk")
    _, _, kids_start, kids_end = main[0]
    sizes: list[tuple[int, int, int]] = []
    cubes: list[np.ndarray] = []
    palette: list[tuple[int, int, int, int]] | None = None
    for cid, body, _, _ in _chunks(data, kids_start, kids_end):
        if cid == b"SIZE":
            size = struct.unpack_from("<3i", body)
            if not all(0 < s <= MAX_SIDE for s in size):
                raise VoxError(f"model size {size} is outside 1..{MAX_SIDE}")
            sizes.append(size)
        elif cid == b"XYZI":
            n = struct.unpack_from("<i", body)[0]
            if n < 0 or 4 + 4 * n > len(body):
                raise VoxError("XYZI count runs past the chunk")
            rows = np.frombuffer(body, np.uint8, 4 * n, 4).reshape(n, 4)
            if len(cubes) >= len(sizes):
                raise VoxError("XYZI without a SIZE before it")
            sx, sy, sz = sizes[len(cubes)]
            if n and ((rows[:, 0] >= sx).any() or (rows[:, 1] >= sy).any() or (rows[:, 2] >= sz).any()):
                raise VoxError("a cube lies outside its model")
            cubes.append(rows[rows[:, 3] != 0].copy())
        elif cid == b"RGBA":
            raw = struct.unpack_from("<1024B", body)
            palette = [tuple(raw[i:i + 4]) for i in range(0, 1024, 4)]
    if not cubes:
        raise VoxError("no models in the file")
    if palette is None:
        raise VoxError("the file has no palette (RGBA chunk); save it from Goxel or MagicaVoxel with its palette")
    return [VoxModel(sizes[i], cubes[i], palette) for i in range(len(cubes))]


def write_vox(models: list[VoxModel], palette: list[tuple[int, int, int, int]]) -> bytes:
    """A version 150 file with these models and palette (tests, tools)."""

    def chunk(cid: bytes, body: bytes, children: bytes = b"") -> bytes:
        return struct.pack("<4sii", cid, len(body), len(children)) + body + children

    pal = list(palette) + [(0, 0, 0, 255)] * (256 - len(palette))
    kids = b""
    if len(models) > 1:
        kids += chunk(b"PACK", struct.pack("<i", len(models)))
    for m in models:
        kids += chunk(b"SIZE", struct.pack("<3i", *m.size))
        rows = np.asarray(m.cubes, np.uint8).reshape(-1, 4)
        kids += chunk(b"XYZI", struct.pack("<i", len(rows)) + rows.tobytes())
    kids += chunk(b"RGBA", bytes(c for rgba in pal[:256] for c in rgba))
    return b"VOX " + struct.pack("<i", 150) + chunk(b"MAIN", b"", kids)


def stamp(grid: VoxelGrid, model: VoxModel, at, turns: int = 0, mode: str = "set",
          material: str = "voxel") -> int:
    """Places a model with its low corner at `at` (metres), turned by
    `turns` quarter turns about +Y (the same way as a spawn's yaw: one
    turn sends +X to -Z). One file cube becomes one grid cube. The model's
    colours join the grid's palette as "vox_rrggbb" (reused when already
    there). Returns the number of cubes written."""
    cubes = model.to_space()
    k = turns % 4
    if k:
        # np.rot90 over (x, z) by -k turns +X towards -Z, like a yaw of k * 90.
        cubes = np.rot90(cubes, -k, axes=(0, 2))
    lut = np.zeros(256, np.uint8)
    for colour in np.unique(cubes):
        if colour == AIR:
            continue
        rgb = model.palette[int(colour) - 1][:3]
        hx = "#%02x%02x%02x" % rgb
        index = grid.palette.find_hex(hx, material)
        if index is None:
            index = grid.palette.add(f"vox_{hx[1:]}", hx, material)
        lut[colour] = index
    return grid.place(cubes, grid.index(at), lut=lut, mode=mode)
