"""The piece library's built-in pictures: small pixel art a new picture piece
shows until its maker picks their own, and what the Gallery template hangs.

    python tools/gltfgen/pictures.py     # rewrites server/internal/pieces/library/pictures

Drawn here, so they need no artwork from anywhere else and weigh a few
kilobytes each. Colours come from one short ramp a picture, blended with an
ordered dither, which keeps them crisp when the wall is close. The PNGs are
committed; run this only to change them.
"""

from __future__ import annotations

import math
import struct
import zlib
from pathlib import Path

import numpy as np

OUT = Path(__file__).resolve().parents[2] / "server" / "internal" / "pieces" / "library" / "pictures"
BAYER = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]) / 16.0


def rgb(hexes: str) -> np.ndarray:
    return np.array([[int(h[i:i + 2], 16) for i in (0, 2, 4)] for h in hexes.split()], dtype=np.uint8)


class Picture:
    """w x h pixels, (0, 0) at the top left."""

    def __init__(self, w: int, h: int) -> None:
        self.px = np.zeros((h, w, 3), dtype=np.uint8)
        self.y, self.x = np.mgrid[0:h, 0:w]
        self.dither = BAYER[self.y % 4, self.x % 4]

    def ramp(self, where, t, hexes: str) -> None:
        """Colours where `where` holds along a ramp, t from 0 to 1, dithered."""
        ramp = rgb(hexes)
        i = np.clip(np.broadcast_to(t, self.x.shape) * (len(ramp) - 1) + self.dither - 0.5, 0, len(ramp) - 1)
        self.px[where] = ramp[np.rint(i).astype(int)][where]

    def fill(self, where, colour: str) -> None:
        self.px[where] = rgb(colour)[0]

    def disc(self, cx: float, cy: float, r: float):
        return (self.x + 0.5 - cx) ** 2 + (self.y + 0.5 - cy) ** 2 < r * r

    def box(self, x0: int, y0: int, x1: int, y1: int):
        return (self.x >= x0) & (self.x < x1) & (self.y >= y0) & (self.y < y1)


def ridge(x, seed: int, *waves: tuple[float, float]):
    """A skyline: the sum of (height, length) waves, shifted by the seed."""
    return sum(a * np.sin(x / n + seed * (k + 1) * 1.7) for k, (a, n) in enumerate(waves))


def hills() -> Picture:
    p = Picture(96, 64)
    p.ramp(p.y >= 0, p.y / 44, "6fb4e8 8cc6ee aad6f2 cfe8f4 f4efd8")
    p.fill(p.disc(70, 17, 7.5), "fff3b8")
    p.fill(p.disc(70, 17, 6), "ffe27a")
    for cx, cy, r in ((18, 14, 5), (25, 12, 6), (32, 15, 4), (46, 24, 3), (51, 23, 4)):
        p.fill(p.disc(cx, cy, r) & (p.y < cy + 3), "ffffff")
    for base, ramp, seed, waves in ((34, "8fb8c8 7aa8bd", 1, ((4, 9), (2, 4))), (42, "7fb87a 5f9e66", 2, ((4, 13), (1.5, 5))),
                                    (50, "6fae52 4f8c46 3f7a3e", 3, ((3, 11), (1, 4)))):
        top = base + ridge(p.x, seed, *waves)
        p.ramp(p.y >= top, (p.y - top) / 16, ramp)
    path = np.abs(p.x - (44 + 9 * np.sin(p.y / 5.5))) < (p.y - 47) / 5 + 0.6
    p.fill(path & (p.y > 48), "e6d3a3")
    for x, y in ((14, 47), (20, 49), (80, 48), (74, 51), (87, 52)):
        p.fill(p.box(x, y, x + 2, y + 5), "6e4c35")
        p.fill(p.disc(x + 1, y - 2, 4.4), "2f6b3a")
        p.fill(p.disc(x, y - 3, 2.4), "4a8f4c")
    return p


def sunset() -> Picture:
    p = Picture(96, 64)
    sea = 36
    p.ramp(p.y < sea, p.y / sea, "3b2a5e 6b3a78 b04a7a e8705c f7a052 fcd07a")
    p.fill(p.disc(48, 32, 11) & (p.y < sea), "fff0b0")
    for y in (25, 29, 32):
        p.ramp(p.disc(48, 32, 11) & (p.y == y), 0.8, "e8705c f7a052 fcd07a")
    p.ramp(p.y >= sea, (p.y - sea) / 28, "b85a78 7a3f78 46305f 2c2148")
    glint = np.abs(p.x - 48 + 2 * np.sin(p.y * 2.1)) < 10 - (p.y - sea) * 0.22 + 3 * np.sin(p.y * 1.3)
    p.fill((p.y >= sea) & glint & (p.y % 3 != 1), "f7a052")
    p.fill((p.y >= sea) & glint & (np.abs(p.x - 48) < 4) & (p.y % 3 == 0), "ffe9a0")
    hull = (np.abs(p.x - 22) < 7 - (p.y - 40)) & (p.y >= 40) & (p.y < 43)
    p.fill(hull, "241a38")
    p.fill(p.box(22, 27, 23, 40), "241a38")
    p.fill((p.x < 22) & (p.x > 22 - (p.y - 27) * 0.55) & (p.y < 39) & (p.y > 27), "3b2a5e")
    p.fill((p.x > 22) & (p.x < 23 + (p.y - 29) * 0.4) & (p.y < 39) & (p.y > 29), "2c2148")
    return p


def city() -> Picture:
    p = Picture(64, 96)
    p.ramp(p.y >= 0, p.y / 80, "0d1230 161a44 2a2360 4d2f7c 8a3f8c d85f8a")
    rng = np.random.RandomState(7)
    for _ in range(34):
        p.fill((p.x == rng.randint(64)) & (p.y == rng.randint(44)), "cfd6ff")
    p.fill(p.disc(47, 17, 7), "f4f0d8")
    p.fill(p.disc(50, 15, 6), "161a44")
    for depth, (wall, lit) in enumerate((("3a2a68", "7a5a9c"), ("241d4c", "f2b45a"), ("12122e", "6fe0f0"))):
        x = -3
        while x < 64:
            w = int(rng.randint(8, 14))
            top = int(rng.randint(34, 56)) + depth * 9
            p.fill(p.box(x, top, x + w, 96), wall)
            if rng.rand() < 0.5:
                p.fill(p.box(x + w // 2, top - 5, x + w // 2 + 1, top), wall)
            for wy in range(top + 3, 94, 4):
                for wx in range(x + 2, x + w - 2, 3):
                    if rng.rand() < (0.35 if depth else 0.6):
                        p.fill(p.box(wx, wy, wx + 1 + (depth > 0), wy + 2), lit if rng.rand() < 0.8 else "f58fc0")
            x += w + int(rng.randint(0, 3))
    return p


def waves() -> Picture:
    p = Picture(96, 64)
    p.ramp(p.y >= 0, p.y / 40, "f3e6c4 efd9ae e8c998")
    p.fill(p.disc(24, 20, 9), "d8503e")
    for k, (base, ramp) in enumerate(((30, "9cc9cf 5fa3b4"), (38, "4f94ac 2f6f92"), (47, "2f6f92 1f4f78"), (56, "1f4f78 153a5e"))):
        u = p.x / (15 - k) + k * 1.9
        top = base - 6 * np.abs(np.sin(u)) ** 1.6
        p.ramp(p.y >= top, (p.y - top) / 12, ramp)
        p.fill((p.y >= top) & (p.y < top + 1.6), "f7f4ea")
        p.fill((p.y >= top + 3) & (p.y < top + 4) & ((p.x + 5 * k) % 9 < 5), "cfe5e4")
    return p


def flower() -> Picture:
    p = Picture(64, 80)
    p.ramp(p.y >= 0, (p.y + np.abs(p.x - 32) * 0.5) / 80, "f6e2c8 f0d2b4 e4bd9c")
    p.fill(p.y >= 64, "8a5a48")
    p.ramp(p.y >= 65, (p.y - 65) / 15, "a87058 8a5a48")
    for x0, x1 in ((32, 20), (32, 33), (32, 45)):
        stem = np.abs(p.x + 0.5 - (x0 + (x1 - x0) * (52 - p.y) / 30)) < 1
        p.fill(stem & (p.y < 52) & (p.y > 20), "4f8c46")
    for cx, cy in ((25, 42), (40, 40), (29, 34)):
        p.fill(((p.x - cx) / 5.5) ** 2 + ((p.y - cy + (p.x - cx) * 0.4) / 2.4) ** 2 < 1, "5fae52")
    for cx, cy, petal, inner in ((19, 24, "e87ab4", "c4487e"), (33, 16, "f2c84b", "d88a2c"), (46, 26, "8a7ae0", "5a48b0")):
        for a in range(7):
            t = 2 * math.pi * a / 7
            p.fill(p.disc(cx + 6 * math.cos(t), cy + 6 * math.sin(t), 4), petal)
        p.fill(p.disc(cx, cy, 5), petal)
        p.fill(p.disc(cx, cy, 3.4), inner)
        p.fill(p.disc(cx - 1, cy - 1, 1.3), "fff3b8")
    vase = np.abs(p.x + 0.5 - 32) < 8 + 3 * np.sin((p.y - 48) / 6.5)
    p.ramp(vase & (p.y >= 48) & (p.y < 70), (p.x - 20) / 24, "9cc9e8 5f9ed0 3a6ea5")
    p.fill(vase & (p.y >= 55) & (p.y < 57), "f7f4ea")
    return p


def aurora() -> Picture:
    p = Picture(96, 64)
    p.ramp(p.y >= 0, p.y / 50, "0a1030 101a44 16305c 1f4a6e")
    rng = np.random.RandomState(3)
    for _ in range(46):
        p.fill((p.x == rng.randint(96)) & (p.y == rng.randint(36)), "dfe8ff")
    for shift, ramp in ((0, "16305c 2f9e8a 7af0b0"), (13, "16305c 5a4aa8 c07ae0")):
        foot = 27 + shift * 0.4 + 6 * np.sin(p.x / 13 + shift) + 2 * np.sin(p.x / 5)
        t = 1 - (foot - p.y) / (15 + 4 * np.sin(p.x / 7 + shift))
        p.ramp((p.y < foot) & (t > 0.15), t, ramp)
    top = 40 - 11 * np.abs(((p.x + 8) / 22) % 2 - 1) - 2 * np.sin(p.x / 3)
    p.ramp(p.y >= top, (p.y - top) / 22, "e8f2ff a8c0dc 6f8cb4 3a4f7c")
    p.ramp(p.y >= 52 + 2 * np.sin(p.x / 9), (p.y - 52) / 12, "1c3a4c 122836")
    for x in range(3, 96, 7):
        h = 7 + (x * 5) % 6
        p.fill((np.abs(p.x - x) < (p.y - (56 - h)) * 0.42) & (p.y < 58) & (p.y >= 56 - h), "0c1c26")
    return p


def balloons() -> Picture:
    p = Picture(80, 80)
    p.ramp(p.y >= 0, p.y / 80, "8ed0f0 aee0f4 d4eef6 fbeedd")
    for cx, cy, r in ((10, 62, 7), (20, 65, 9), (33, 68, 7), (62, 70, 9), (74, 67, 7)):
        p.fill(p.disc(cx, cy, r), "ffffff")
    for cx, cy, r, a, b in ((30, 27, 17, "d8503e", "f7d9a0"), (61, 45, 11, "3a6ea5", "f2c84b"), (64, 15, 6, "5fae52", "f7f4ea")):
        body = p.disc(cx, cy, r) | ((np.abs(p.x + 0.5 - cx) < r * 0.9 - (p.y - cy) * 0.62) & (p.y >= cy) & (p.y < cy + r * 1.25))
        p.fill(body, a)
        for k in (-0.62, 0.0, 0.62):
            p.fill(body & (np.abs(p.x + 0.5 - cx - k * np.sqrt(np.maximum(r * r - (p.y - cy) ** 2 * 0.62, 0))) < r * 0.16), b)
        basket = p.box(round(cx - r * 0.2), round(cy + r * 1.5), round(cx + r * 0.2) + 1, round(cy + r * 1.8))
        p.fill(basket, "6e4c35")
        for s in (-1, 1):
            p.fill((p.x == round(cx + s * r * 0.2)) & (p.y >= cy + r * 1.2) & (p.y < cy + r * 1.5), "6e4c35")
    return p


def blocks() -> Picture:
    p = Picture(64, 64)
    p.fill(p.y >= 0, "f3efe4")
    for x0, y0, x1, y1, c in ((0, 0, 20, 26, "d8443c"), (44, 0, 64, 14, "2f5fa8"), (20, 42, 46, 64, "f0c33c"),
                              (46, 30, 64, 42, "20242c"), (0, 50, 20, 64, "2f5fa8"), (46, 52, 64, 64, "d8443c")):
        p.fill(p.box(x0, y0, x1, y1), c)
    for line in (p.box(20, 0, 22, 64), p.box(44, 0, 46, 64), p.box(0, 26, 64, 28), p.box(20, 42, 64, 44),
                 p.box(0, 50, 20, 52), p.box(44, 14, 64, 16), p.box(46, 52, 64, 54)):
        p.fill(line, "20242c")
    return p


PICTURES = {"aurora": aurora, "balloons": balloons, "blocks": blocks, "city": city, "flower": flower, "hills": hills,
            "sunset": sunset, "waves": waves}


def png(px: np.ndarray) -> bytes:
    """An indexed PNG: every picture has far fewer than 256 colours."""
    h, w, _ = px.shape
    colours, index = np.unique(px.reshape(-1, 3), axis=0, return_inverse=True)
    rows = index.reshape(h, w).astype(np.uint8)
    raw = b"".join(b"\0" + row.tobytes() for row in rows)

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 3, 0, 0, 0))
            + chunk(b"PLTE", colours.astype(np.uint8).tobytes()) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for name, make in PICTURES.items():
        (OUT / f"{name}.png").write_bytes(png(make().px))


if __name__ == "__main__":
    main()
