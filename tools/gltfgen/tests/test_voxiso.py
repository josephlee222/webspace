"""Isometric blueprint pictures (voxiso.py, 0.4.0 M21.2).
Run: python tools/build.py test py"""

from __future__ import annotations

import struct
import tempfile
import unittest
import zlib
from pathlib import Path

import numpy as np

import voxiso
from canvas_fixtures import hut
from voxspace import write_vox_world

RED, BLUE = (200, 40, 40), (40, 60, 220)


def as_file(cells: np.ndarray) -> bytes:
    """Canvas cells as a .vox, the way generators write blueprints (canvas
    cell x, y, z is file cube x, size_z - 1 - z, y)."""
    return write_vox_world(np.ascontiguousarray(cells.transpose(0, 2, 1)[:, ::-1, :]), (0, 0, 0),
                           [RED + (255,), BLUE + (255,)] + [(0, 0, 0, 255)] * 253)


def decode_png(data: bytes) -> np.ndarray:
    """Just enough PNG reading for the files png_rgba writes (filter 0)."""
    w, h = struct.unpack(">II", data[16:24])
    pos, idat = 8, b""
    while pos < len(data):
        n = struct.unpack(">I", data[pos:pos + 4])[0]
        if data[pos + 4:pos + 8] == b"IDAT":
            idat += data[pos + 8:pos + 8 + n]
        pos += 12 + n
    raw = np.frombuffer(zlib.decompress(idat), np.uint8).reshape(h, 1 + w * 4)
    assert not raw[:, 0].any()
    return raw[:, 1:].reshape(h, w, 4)


class RenderTest(unittest.TestCase):
    def test_nothing_is_a_clear_picture(self):
        img = voxiso.render(np.zeros((4, 4, 4), np.uint8), [RED], 64)
        self.assertEqual(img.shape, (64, 64, 4))
        self.assertFalse(img.any())

    def test_one_cube_shows_three_shaded_faces_centred(self):
        img = voxiso.render(np.ones((1, 1, 1), np.uint8), [RED], 128)
        self.assertEqual(img[0, 0, 3], 0, "the corners are clear")
        ys, xs = np.nonzero(img[..., 3] > 128)
        self.assertLess(abs((xs.min() + xs.max()) / 2 - 64), 2, "centred across")
        self.assertLess(abs((ys.min() + ys.max()) / 2 - 64), 2, "centred down")
        mid_x = int((xs.min() + xs.max()) / 2)
        top = img[ys.min() + 8, mid_x, :3]
        south = img[ys.max() - 8, mid_x - 12, :3]
        east = img[ys.max() - 8, mid_x + 12, :3]
        np.testing.assert_allclose(top, RED, atol=2)
        self.assertGreater(int(top[0]), int(east[0]))
        self.assertGreater(int(east[0]), int(south[0]), "the light comes from above and the east")
        np.testing.assert_allclose(east, np.array(RED) * voxiso.SHADE["east"], atol=2)

    def test_nearer_cubes_cover_farther_ones(self):
        # A red cube at the back corner, a blue one in front (larger x + z):
        # the middle of the picture, where they overlap, is blue.
        cells = np.zeros((2, 1, 2), np.uint8)
        cells[0, 0, 0] = 1
        cells[1, 0, 1] = 2
        img = voxiso.render(cells, [RED, BLUE], 128)
        ys, xs = np.nonzero(img[..., 3] > 128)
        centre = img[(ys.min() + ys.max()) // 2, (xs.min() + xs.max()) // 2, :3]
        self.assertGreater(int(centre[2]), int(centre[0]), f"blue in front, got {centre}")

    def test_turns_look_from_another_corner(self):
        cells = np.zeros((2, 1, 2), np.uint8)
        cells[0, 0, 0] = 1
        cells[1, 0, 1] = 2
        a, b = voxiso.render(cells, [RED, BLUE], 64), voxiso.render(cells, [RED, BLUE], 64, turn=2)
        self.assertFalse(np.array_equal(a, b))
        np.testing.assert_array_equal(voxiso.render(cells, [RED, BLUE], 64, turn=4), a)

    def test_big_canvases_fit_and_tiny_pictures_say_so(self):
        img = voxiso.render(np.ones((32, 32, 32), np.uint8), ["#80c0ff"], 256)
        alpha = img[..., 3] > 0
        self.assertTrue(alpha.any() and not alpha[0].any() and not alpha[-1].any() and not alpha[:, 0].any())
        with self.assertRaisesRegex(ValueError, "too small"):
            voxiso.render(np.ones((32, 32, 32), np.uint8), ["#80c0ff"], 16)


class FileTest(unittest.TestCase):
    def test_vox_files_read_in_canvas_axes(self):
        cells = hut(8, 6, 8)
        back, pal = voxiso.vox_cells(as_file(cells))
        np.testing.assert_array_equal(back, cells[:, :5, :], "the empty top layer is cropped, like any air")
        self.assertEqual(pal[0], RED)

    def test_png_round_trip(self):
        img = voxiso.render(hut(6, 5, 6), [RED, BLUE, RED, BLUE, RED, BLUE], 96)
        np.testing.assert_array_equal(decode_png(voxiso.png_rgba(img)), img)
        png = voxiso.thumbnail(as_file(hut(6, 5, 6)), size=96)
        self.assertEqual(decode_png(png).shape, (96, 96, 4))
        self.assertNotEqual(png, voxiso.thumbnail(as_file(hut(6, 5, 6)), ["#00ff00"] * 6, size=96),
                            "a canvas palette replaces the file's")

    def test_filtered_pngs_read_as_the_same_pixels(self):
        img = voxiso.render(hut(6, 5, 6), [RED, BLUE, RED, BLUE, RED, BLUE], 48)
        h, w = img.shape[:2]
        rows, prev = [], np.zeros(w * 4, np.int64)
        for y in range(h):  # each row filter in turn, as other encoders (wsd's) choose them
            cur, kind = img[y].reshape(-1).astype(np.int64), y % 5
            left = np.concatenate([np.zeros(4, np.int64), cur[:-4]])
            up_left = np.concatenate([np.zeros(4, np.int64), prev[:-4]])
            if kind == 4:
                pa, pb, pc = abs(prev - up_left), abs(left - up_left), abs(left + prev - 2 * up_left)
                pred = np.where((pa <= pb) & (pa <= pc), left, np.where(pb <= pc, prev, up_left))
            else:
                pred = [0, left, prev, (left + prev) // 2][kind]
            rows.append(bytes([kind]) + ((cur - pred) & 255).astype(np.uint8).tobytes())
            prev = cur
        plain = voxiso.png_rgba(img)
        body = zlib.compress(b"".join(rows), 9)
        filtered = (plain[:33] + struct.pack(">I", len(body)) + b"IDAT" + body
                    + struct.pack(">I", zlib.crc32(b"IDAT" + body) & 0xFFFFFFFF) + plain[-12:])
        self.assertNotEqual(filtered, plain)
        self.assertEqual(voxiso.png_pixels(filtered), (w, h, img.tobytes()))
        self.assertTrue(voxiso.same_picture(filtered, plain))
        self.assertFalse(voxiso.same_picture(filtered, voxiso.png_rgba(img[::-1].copy())))
        self.assertIsNone(voxiso.png_pixels(b"not a png"))

    def test_a_space_folder_gets_a_picture_for_each_blueprint(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "blueprints").mkdir()
            (folder / "blueprints" / "hut.vox").write_bytes(as_file(hut(6, 5, 6)))
            self.assertEqual(voxiso.thumbnails(folder, 64, check=True), ["blueprints/thumbs/hut.png"])
            self.assertFalse((folder / "blueprints" / "thumbs").exists(), "check writes nothing")
            self.assertEqual(voxiso.thumbnails(folder, 64), ["blueprints/thumbs/hut.png"])
            self.assertEqual(decode_png((folder / "blueprints/thumbs/hut.png").read_bytes()).shape, (64, 64, 4))
            self.assertEqual(voxiso.thumbnails(folder, 64), [], "up to date")
            (folder / "blueprints" / "hut.vox").unlink()
            self.assertEqual(voxiso.thumbnails(folder, 64), ["blueprints/thumbs/hut.png"])
            self.assertFalse((folder / "blueprints/thumbs/hut.png").exists(), "a gone blueprint's picture goes")
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(voxiso.thumbnails(Path(tmp)), [], "no blueprints folder")


if __name__ == "__main__":
    unittest.main()
