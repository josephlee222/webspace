"""Material extensions through gltfpack (v0.4.0 M20.1): gltfpack keeps no
material extension it does not know and drops texture coordinates that no
texture reads, so WS_material (water, neon, baked light) is saved before
packing and given back after. With a gltfpack on PATH or in GLTFPACK, a
real file goes through it too."""

import contextlib
import io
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

WATER = {"WS_material": {"kind": "water", "flow": "TEXCOORD_1", "shore": "TEXCOORD_2"}}
NEON = {"WS_material": {"kind": "neon", "strength": "TEXCOORD_1", "anims": [{"kind": "blink", "speed": 1.0}]}}


def doc_with(materials: list[dict], textures: bool = True) -> dict:
    doc = {"asset": {"version": "2.0"}, "materials": materials,
           "meshes": [{"primitives": [{"attributes": {"POSITION": 0, "TEXCOORD_0": 1, "TEXCOORD_1": 2,
                                                       "TEXCOORD_2": 3}, "material": i}]}
                      for i in range(len(materials))]}
    if textures:
        doc["textures"] = [{"source": 0}]
    return doc


class MaterialStreamsTest(unittest.TestCase):
    def test_streams_a_material_reads(self):
        self.assertEqual(pack.material_streams(WATER), [1, 2])
        self.assertEqual(pack.material_streams(NEON), [1])
        self.assertEqual(pack.material_streams({"WS_material": {"kind": "voxel", "light": "TEXCOORD_1"}}), [1])
        self.assertEqual(pack.material_streams({"KHR_materials_emissive_strength": {}}), [])

    def test_keeps_and_gives_back(self):
        doc = doc_with([{"name": "water", "extensions": WATER},
                        {"extensions": NEON, "occlusionTexture": {"index": 0}},
                        {"name": "plain"}])
        saved = pack.keep_material_streams(doc)
        water, neon, plain = doc["materials"]
        self.assertNotIn("extensions", water)
        self.assertEqual(water["occlusionTexture"], {"index": 0, "texCoord": 1})
        self.assertEqual(water["emissiveTexture"], {"index": 0, "texCoord": 2})
        # Its own occlusion texture stays; the stream borrows the next slot.
        self.assertEqual(neon["occlusionTexture"], {"index": 0})
        self.assertEqual(neon["emissiveTexture"], {"index": 0, "texCoord": 1})
        self.assertTrue(neon["name"].startswith(pack.TEMP_MATERIAL_PREFIX))
        self.assertEqual(plain, {"name": "plain"})

        pack.restore_materials(doc, saved)
        self.assertEqual(doc["materials"][0], {"name": "water", "extensions": WATER})
        self.assertEqual(doc["materials"][1], {"extensions": NEON, "occlusionTexture": {"index": 0}})
        self.assertEqual(doc["materials"][2], {"name": "plain"})

    def test_a_dropped_stream_is_an_error(self):
        doc = doc_with([{"name": "water", "extensions": WATER}])
        saved = pack.keep_material_streams(doc)
        del doc["meshes"][0]["primitives"][0]["attributes"]["TEXCOORD_2"]
        with self.assertRaisesRegex(pack.PackError, "TEXCOORD_2"):
            pack.restore_materials(doc, saved)

    def test_a_material_shared_with_meshes_without_the_stream(self):
        # A lit voxel layer (TEXCOORD_1 = baked light) and an unlit prop
        # share voxel_voxel: the prop never had the stream.
        lit = {"WS_material": {"kind": "voxel", "light": "TEXCOORD_1"}}
        doc = doc_with([{"name": "voxel_voxel", "extensions": lit}])
        doc["meshes"].append({"primitives": [{"attributes": {"POSITION": 0, "TEXCOORD_0": 1}, "material": 0}]})
        saved = pack.keep_material_streams(doc)
        pack.restore_materials(doc, saved)
        self.assertEqual(doc["materials"][0]["extensions"], lit)
        del doc["meshes"][0]["primitives"][0]["attributes"]["TEXCOORD_1"]
        with self.assertRaisesRegex(pack.PackError, "TEXCOORD_1"):
            pack.restore_materials(doc, saved)  # the layer lost it too

    def test_an_unused_material_may_go(self):
        doc = doc_with([{"name": "water", "extensions": WATER}])
        saved = pack.keep_material_streams(doc)
        doc["materials"], doc["meshes"] = [], []
        pack.restore_materials(doc, saved)  # gltfpack left it out: nothing to give back

    def test_names_must_be_unique(self):
        doc = doc_with([{"name": "a", "extensions": WATER}, {"name": "a"}])
        with self.assertRaisesRegex(pack.PackError, "used 2 times"):
            pack.keep_material_streams(doc)

    def test_too_many_streams(self):
        ext = {"WS_material": {"a": "TEXCOORD_1", "b": "TEXCOORD_2", "c": "TEXCOORD_3"}}
        with self.assertRaisesRegex(pack.PackError, "at most 2"):
            pack.keep_material_streams(doc_with([{"name": "m", "extensions": ext}]))

    def test_without_textures_the_extension_still_comes_back(self):
        doc = doc_with([{"name": "neon", "extensions": NEON}], textures=False)
        with contextlib.redirect_stderr(io.StringIO()) as err:
            saved = pack.keep_material_streams(doc)
        self.assertIn("no texture", err.getvalue())
        self.assertNotIn("emissiveTexture", doc["materials"][0])
        pack.restore_materials(doc, saved)
        self.assertEqual(doc["materials"][0]["extensions"], NEON)


GLTFPACK = os.environ.get("GLTFPACK") or shutil.which("gltfpack")


def png_bytes(w: int, h: int, rgb: tuple[int, int, int]) -> bytes:
    raw = b"".join(b"\0" + bytes(rgb) * w for _ in range(h))

    def chunk(t: bytes, d: bytes) -> bytes:
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def tiny_glb(path: Path) -> None:
    """One textured quad whose material reads TEXCOORD_1 through WS_material."""
    pos = struct.pack("<12f", 0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0)
    uv0 = struct.pack("<8f", 0, 0, 1, 0, 1, 1, 0, 1)
    uv1 = struct.pack("<8f", 2.5, 3.0, 2.5, 3.0, 9.0, 1.0, 9.0, 1.0)
    idx = struct.pack("<6H", 0, 1, 2, 0, 2, 3) + b"\0\0"
    png = png_bytes(4, 4, (255, 60, 160))
    png += b"\0" * (-len(png) % 4)
    blob = pos + uv0 + uv1 + idx + png
    o_uv0, o_uv1, o_idx, o_png = 48, 80, 112, 112 + len(idx)
    doc = {
        "asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "sign", "mesh": 0}],
        "meshes": [{"primitives": [{"attributes": {"POSITION": 0, "TEXCOORD_0": 1, "TEXCOORD_1": 2},
                                    "indices": 3, "material": 0}]}],
        "materials": [{"name": "neon", "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}},
                       "emissiveFactor": [1, 0.2, 0.6], "extensions": NEON}],
        "extensionsUsed": ["WS_material"],
        "textures": [{"source": 0}], "images": [{"bufferView": 4, "mimeType": "image/png"}],
        "buffers": [{"byteLength": len(blob)}],
        "bufferViews": [{"buffer": 0, "byteOffset": 0, "byteLength": 48},
                        {"buffer": 0, "byteOffset": o_uv0, "byteLength": 32},
                        {"buffer": 0, "byteOffset": o_uv1, "byteLength": 32},
                        {"buffer": 0, "byteOffset": o_idx, "byteLength": 12},
                        {"buffer": 0, "byteOffset": o_png, "byteLength": len(png)}],
        "accessors": [{"bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3",
                       "min": [0, 0, 0], "max": [1, 1, 0]},
                      {"bufferView": 1, "componentType": 5126, "count": 4, "type": "VEC2"},
                      {"bufferView": 2, "componentType": 5126, "count": 4, "type": "VEC2"},
                      {"bufferView": 3, "componentType": 5123, "count": 6, "type": "SCALAR"}],
    }
    pack.write_glb(path, doc, blob)


@unittest.skipUnless(GLTFPACK, "needs gltfpack (python tools/build.py pack fetches it; set GLTFPACK)")
class PackMaterialsTest(unittest.TestCase):
    def test_ws_material_and_its_stream_survive(self):
        with tempfile.TemporaryDirectory() as tmp:
            src, dst = Path(tmp) / "in.glb", Path(tmp) / "out.glb"
            tiny_glb(src)
            pack.pack_glb(src, dst, GLTFPACK, 8)
            doc, _ = pack.read_glb(dst)
            mat = doc["materials"][0]
            self.assertEqual(mat["extensions"]["WS_material"], NEON["WS_material"])
            self.assertNotIn("emissiveTexture", mat, "the borrowed slot is given back")
            self.assertNotIn("occlusionTexture", mat)
            attrs = doc["meshes"][0]["primitives"][0]["attributes"]
            self.assertIn("TEXCOORD_1", attrs)
            acc = doc["accessors"][attrs["TEXCOORD_1"]]
            self.assertEqual(acc["componentType"], 5126, "-vtf keeps texture coordinates as floats")


if __name__ == "__main__":
    unittest.main()
