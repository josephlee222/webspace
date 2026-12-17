"""Sky images in pack.py (v0.2 M8.4): which manifest entries are packed,
and (with a gltfpack on PATH or in GLTFPACK) that they become KTX2 with
mipmaps and the manifest points at them."""

import json
import os
import shutil
import struct
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import pack  # noqa: E402

FACES = ["px", "nx", "py", "ny", "pz", "nz"]


def png(w: int, h: int, rgb: tuple[int, int, int]) -> bytes:
    raw = b"".join(b"\0" + bytes(rgb) * w for _ in range(h))

    def chunk(t: bytes, d: bytes) -> bytes:
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


class SkyImagesTest(unittest.TestCase):
    def test_finds_local_images_only(self):
        m = {"environment": {"sky": "old.png", "skybox": {
            "image": "pano.jpg",
            "cubemap": [f"sky/{f}.png" for f in FACES[:5]] + ["https://cdn.example/nz.png"]}}}
        found = [c[k] for c, k in pack.sky_images(m)]
        self.assertEqual(found, ["pano.jpg"] + [f"sky/{f}.png" for f in FACES[:5]])

    def test_ktx2_and_missing_skybox(self):
        self.assertEqual(pack.sky_images({"environment": {"skybox": {"image": "a.ktx2"}}}), [])
        self.assertEqual(pack.sky_images({"environment": {"sky": "a.png"}}), [])
        self.assertEqual(pack.sky_images({}), [])


GLTFPACK = os.environ.get("GLTFPACK") or shutil.which("gltfpack")


@unittest.skipUnless(GLTFPACK, "needs gltfpack (python tools/build.py pack fetches it; set GLTFPACK)")
class PackSkyTest(unittest.TestCase):
    def test_faces_become_ktx2(self):
        with tempfile.TemporaryDirectory() as tmp:
            space, out = Path(tmp) / "space", Path(tmp) / "out"
            (space / "sky").mkdir(parents=True)
            for f in FACES:
                (space / "sky" / f"{f}.png").write_bytes(png(32, 32, (200, 120, 40)))
            (space / "old.png").write_bytes(png(8, 4, (1, 2, 3)))
            manifest = {"format": "webspace/1", "title": "T", "environment": {
                "sky": "old.png", "skybox": {"cubemap": [f"sky/{f}.png" for f in FACES]}}}
            (space / "space.json").write_text(json.dumps(manifest))
            report = pack.pack_space(space, out, GLTFPACK)
            self.assertEqual(len(report), 6)
            got = json.loads((out / "space.json").read_text())
            self.assertEqual(got["environment"]["skybox"]["cubemap"], [f"sky/{f}.ktx2" for f in FACES])
            self.assertEqual(got["environment"]["sky"], "old.png")  # v0.1 apps read it
            self.assertTrue((out / "old.png").exists())
            self.assertFalse((out / "sky" / "px.png").exists())
            data = (out / "sky" / "px.ktx2").read_bytes()
            self.assertEqual(data[:12], b"\xabKTX 20\xbb\r\n\x1a\n")
            self.assertEqual(struct.unpack_from("<I", data, 40)[0], 6)  # 32 px down to 1: six mip levels


if __name__ == "__main__":
    unittest.main()
