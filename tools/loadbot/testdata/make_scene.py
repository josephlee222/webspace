"""Writes an empty glTF binary scene: the load test rooms need a scene file
for their manifest, and bots never download it. Usage: make_scene.py OUT.glb"""
import json
import struct
import sys


def glb(doc: dict) -> bytes:
    js = json.dumps(doc, separators=(",", ":")).encode()
    js += b" " * (-len(js) % 4)
    return struct.pack("<4sII", b"glTF", 2, 12 + 8 + len(js)) + struct.pack("<I4s", len(js), b"JSON") + js


if __name__ == "__main__":
    with open(sys.argv[1], "wb") as f:
        f.write(glb({"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": []}]}))
