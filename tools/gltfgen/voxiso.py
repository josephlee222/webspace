"""Isometric pictures of voxel models (0.4.0 M21.2): blueprint thumbnails
for panes and the admin page, drawn with numpy alone (no GPU, no Godot).

A model is a (x, y up, z) array of colour indexes in canvas axes, colour i
is palette entry i - 1, 0 is air. The view looks from the +x, +y, +z
corner, so a canvas shows its top, east (+x) and south (+z) faces, as the
build view first does. Pictures are RGBA with a clear background, sized to
fit and centred.

    python tools/gltfgen/voxiso.py blueprints/hut.vox --out hut.png --size 256
    python tools/build.py blueprints samples/yard   # every blueprints/*.vox

Building a space (write_space: generators and voxel sources) makes
blueprints/thumbs/<name>.png for each blueprints/<name>.vox on its own.

Drawing: each cube is a 2:1 pixel-art sprite (a top rhombus over two side
faces) laid down in x + y + z order, which is a correct painter's order for
unit cubes on a grid. Faces hidden by a neighbour are skipped. The picture
is drawn at SUPERSAMPLE times its size and averaged down, for clean edges.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

import numpy as np

SHADE = {"top": 1.0, "east": 0.80, "south": 0.64}  # a light from above, a little to the right
EDGE = 0.82  # face borders darken by this much: blocks stay countable
SUPERSAMPLE = 2
THUMB_SIZE = 256  # pixels, square: what panes and the admin page show
THUMB_DIR = "thumbs"  # under blueprints/: blueprints/thumbs/<name>.png


def _sprites(a: int) -> dict[str, np.ndarray]:
    """Masks of one cube's three faces in a (2a, 2a) box: 1 inside a face,
    EDGE on its border, 0 outside. `a` is half a cube's width in pixels."""
    h = a // 2  # the rhombus is 2:1
    ys, xs = np.mgrid[0:2 * a, 0:2 * a].astype(np.float64) + 0.5
    # Top: the rhombus centred at (a, h) with half sizes (a, h).
    top = np.abs(xs - a) / a + np.abs(ys - h) / h <= 1.0
    # Sides: below the rhombus's lower edges, down by a.
    left_edge = h + (xs / a) * h  # the rhombus's lower-left edge, from (0, h) to (a, 2h)
    right_edge = 2 * h - ((xs - a) / a) * h  # lower-right, from (a, 2h) to (2a, h)
    south = (xs < a) & (ys >= left_edge) & (ys < left_edge + a) & ~top
    east = (xs >= a) & (ys >= right_edge) & (ys < right_edge + a) & ~top
    out = {}
    for name, m in (("top", top), ("south", south), ("east", east)):
        inner = m.copy()
        inner[1:, :] &= m[:-1, :]
        inner[:-1, :] &= m[1:, :]
        inner[:, 1:] &= m[:, :-1]
        inner[:, :-1] &= m[:, 1:]
        out[name] = np.where(inner, 1.0, np.where(m, EDGE, 0.0))
    return out


def _visible(cells: np.ndarray) -> tuple[np.ndarray, dict[str, np.ndarray]]:
    """The filled cells in drawing order, and which of their faces show."""
    filled = cells != 0
    pad = np.pad(filled, 1)
    open_face = {"top": ~pad[1:-1, 2:, 1:-1], "east": ~pad[2:, 1:-1, 1:-1], "south": ~pad[1:-1, 1:-1, 2:]}
    pts = np.argwhere(filled & (open_face["top"] | open_face["east"] | open_face["south"]))
    pts = pts[np.argsort(pts.sum(axis=1), kind="stable")]
    return pts, {k: v[pts[:, 0], pts[:, 1], pts[:, 2]] for k, v in open_face.items()}


def render(cells: np.ndarray, colours, size: int | tuple[int, int] = THUMB_SIZE, margin: float = 0.06,
           turn: int = 0) -> np.ndarray:
    """An RGBA picture (height, width, 4) of `cells` ((x, y, z) colour
    indexes) with `colours` (a list of (r, g, b) or "#rrggbb", entry i - 1
    for colour i), fitted into `size` pixels. `turn` quarter turns about
    the up axis look from another corner (1: the north-east one)."""
    w, h = (size, size) if isinstance(size, int) else size
    cells = np.rot90(np.asarray(cells), turn % 4, axes=(0, 2))
    rgb = np.array([_rgb(c) for c in colours] or [(255, 255, 255)], np.float64)
    out = np.zeros((h, w, 4), np.uint8)
    pts, faces = _visible(np.asarray(cells))
    if len(pts) == 0:
        return out
    sx, sy, sz = cells.shape
    # The model's outline in units of a: x - z across, (x + z) / 2 - y down.
    span_x = sx + sz  # from -sz to sx, in a
    span_y = (sx + sz) / 2 + sy  # from -sy to (sx + sz) / 2, in a
    W, H = w * SUPERSAMPLE, h * SUPERSAMPLE
    a = int(min(W * (1 - 2 * margin) / span_x, H * (1 - 2 * margin) / span_y))
    a -= a % 2
    if a < 2:
        raise ValueError(f"{w}x{h} pixels is too small for a {sx}x{sy}x{sz} model")
    sprites = _sprites(a)
    # Screen position of each cube's sprite box (top-left), centred.
    ox = (W - span_x * a) / 2 + sz * a
    oy = (H - span_y * a) / 2 + sy * a
    x0 = np.round(ox + (pts[:, 0] - pts[:, 2] - 1) * a).astype(int)
    y0 = np.round(oy + (pts[:, 0] + pts[:, 2]) * (a // 2) - (pts[:, 1] + 1) * a).astype(int)
    canvas = np.zeros((H + 2 * a, W + 2 * a, 4), np.float64)  # room round the edges for rounding
    x0 += a
    y0 += a
    base = rgb[np.clip(np.asarray(cells)[pts[:, 0], pts[:, 1], pts[:, 2]].astype(int) - 1, 0, len(rgb) - 1)]
    for i in range(len(pts)):
        box = canvas[y0[i]:y0[i] + 2 * a, x0[i]:x0[i] + 2 * a]
        for face in ("top", "east", "south"):
            if not faces[face][i]:
                continue
            m = sprites[face]
            on = m > 0
            box[on, :3] = base[i] * SHADE[face] * m[on, None]
            box[on, 3] = 255.0
    canvas = canvas[a:a + H, a:a + W]
    small = canvas.reshape(h, SUPERSAMPLE, w, SUPERSAMPLE, 4)
    alpha = small[..., 3].mean(axis=(1, 3))
    colour = (small[..., :3] * small[..., 3:4]).sum(axis=(1, 3)) / np.maximum(
        small[..., 3:4].sum(axis=(1, 3)), 1e-9)  # straight alpha: no dark fringe
    out[..., :3] = np.clip(np.round(colour), 0, 255)
    out[..., 3] = np.clip(np.round(alpha), 0, 255)
    return out


def _rgb(c) -> tuple[int, int, int]:
    if isinstance(c, str):
        return int(c[1:3], 16), int(c[3:5], 16), int(c[5:7], 16)
    return int(c[0]), int(c[1]), int(c[2])


def vox_cells(data: bytes) -> tuple[np.ndarray, list[tuple[int, int, int]]]:
    """A .vox file as canvas cells and its palette: canvas cell (x, y, z)
    is file cube (x, size_z - 1 - z, y), as the server and the app read
    blueprints (MagicaVoxel's z is up and its y points north)."""
    from voxspace import read_vox_world
    cubes, _, pal = read_vox_world(data)
    cells = np.ascontiguousarray(cubes[:, ::-1, :].transpose(0, 2, 1))
    return cells, [p[:3] for p in pal]


def png_rgba(img: np.ndarray) -> bytes:
    """An (h, w, 4) uint8 picture as a PNG."""
    import struct
    import zlib

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    h, w = img.shape[:2]
    raw = b"".join(b"\x00" + img[y].tobytes() for y in range(h))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


def png_pixels(data: bytes) -> tuple[int, int, bytes] | None:
    """(width, height, RGBA bytes) of an 8-bit RGBA PNG without interlacing,
    any row filters (what png_rgba and wsd write), or None for anything
    else. wsd's builder draws the same pixels into other PNG bytes."""
    import struct
    import zlib
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    pos, idat, head = 8, [], None
    while pos + 8 <= len(data):
        n, tag = struct.unpack_from(">I4s", data, pos)
        body = data[pos + 8:pos + 8 + n]
        if tag == b"IHDR":
            head = struct.unpack(">IIBBBBB", body)
        elif tag == b"IDAT":
            idat.append(body)
        pos += 12 + n
    if head is None or head[2:] != (8, 6, 0, 0, 0):
        return None
    w, h = head[0], head[1]
    try:
        raw = zlib.decompress(b"".join(idat))
    except zlib.error:
        return None
    stride = w * 4
    if len(raw) != h * (stride + 1):
        return None
    out, prev = bytearray(), bytearray(stride)
    for y in range(h):
        kind, row = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = row[i - 4] if i >= 4 else 0
            b, c = prev[i], (prev[i - 4] if i >= 4 else 0)
            if kind == 1:
                row[i] = (row[i] + a) & 255
            elif kind == 2:
                row[i] = (row[i] + b) & 255
            elif kind == 3:
                row[i] = (row[i] + (a + b) // 2) & 255
            elif kind == 4:
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                row[i] = (row[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
            elif kind != 0:
                return None
        out += row
        prev = row
    return w, h, bytes(out)


def same_picture(a: bytes, b: bytes) -> bool:
    """Whether two PNGs hold the same pixels (byte-equal ones always do)."""
    return a == b or (png_pixels(a) or 0) == (png_pixels(b) or 1)


def thumbnail(data: bytes, colours=None, size: int = THUMB_SIZE, turn: int = 0) -> bytes:
    """A .vox file's isometric picture as a PNG. `colours` replaces the
    file's palette (a canvas palette, "#rrggbb" for colours 1, 2, ...).
    The picture fits the blocks, not the file's box: a blueprint drawn on a
    whole bench floor (an empty margin round it) still fills the picture."""
    cells, pal = vox_cells(data)
    return png_rgba(render(crop(cells), colours or pal, size, turn=turn))


def crop(cells: np.ndarray) -> np.ndarray:
    """cells cut to the box round their blocks (unchanged when empty)."""
    filled = np.argwhere(cells != 0)
    if len(filled) == 0:
        return cells
    lo, hi = filled.min(axis=0), filled.max(axis=0) + 1
    return cells[lo[0]:hi[0], lo[1]:hi[1], lo[2]:hi[2]]


def thumbnails(folder: Path, size: int = THUMB_SIZE, check: bool = False) -> list[str]:
    """Writes blueprints/thumbs/<name>.png for every blueprints/*.vox of a
    space folder (panes show them: {"image": "blueprints/thumbs/hut.png"}),
    and removes pictures whose blueprint is gone. With check, writes
    nothing and returns the pictures that are missing or out of date."""
    src = folder / "blueprints"
    out_dir = src / THUMB_DIR
    want = {}
    for vox in sorted(src.glob("*.vox")) if src.is_dir() else []:
        want[out_dir / (vox.stem + ".png")] = thumbnail(vox.read_bytes(), size=size)
    stale = [p for p in sorted(out_dir.glob("*.png")) if p not in want] if out_dir.is_dir() else []
    changed = [p for p, png in want.items() if not p.exists() or not same_picture(p.read_bytes(), png)] + stale
    if not check:
        if want:
            out_dir.mkdir(parents=True, exist_ok=True)
        for p in changed:
            if p in want:
                p.write_bytes(want[p])
            else:
                p.unlink()
    return [p.relative_to(folder).as_posix() for p in changed]


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("vox", type=Path, nargs="+", help="a .vox file, or space folders (their blueprints/*.vox)")
    ap.add_argument("--out", type=Path, help="the .png to write (for a .vox file)")
    ap.add_argument("--check", action="store_true", help="space folders: fail if a picture is missing or stale")
    ap.add_argument("--size", type=int, default=THUMB_SIZE, help="pixels, square")
    ap.add_argument("--palette", default="", help="colours 1, 2, ... as #rrggbb,#rrggbb (default: the file's)")
    ap.add_argument("--turn", type=int, default=0, help="quarter turns about the up axis (another corner)")
    args = ap.parse_args(argv)
    if all(p.is_dir() for p in args.vox):
        code = 0
        for folder in args.vox:
            changed = thumbnails(folder, args.size, args.check)
            if args.check and changed:
                print(f"{folder}: stale {', '.join(changed)}; run python tools/build.py blueprints {folder.as_posix()}",
                      file=sys.stderr)
                code = 1
            else:
                print(f"{folder}: {', '.join(changed) or 'pictures are up to date'}")
        return code
    if len(args.vox) != 1 or not args.out:
        ap.error("give one .vox file and --out, or space folders")
    colours = [c for c in args.palette.split(",") if c] or None
    args.out.write_bytes(thumbnail(args.vox[0].read_bytes(), colours, args.size, args.turn))
    print(f"{args.out}: {args.size}x{args.size}")
    return 0


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    raise SystemExit(main())
