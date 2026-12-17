"""Test avatars for avatar import (v0.2 M9.7): deterministic, and each one
shaped like the files it stands for. Run: python tools/build.py test py"""

from __future__ import annotations

import json
import struct
import unittest

from avatar_fixtures import FILES, build


def doc_of(glb: bytes) -> dict:
    length = struct.unpack_from("<I", glb, 12)[0]
    return json.loads(glb[20:20 + length])


class AvatarFixturesTest(unittest.TestCase):
    def test_bytes_are_the_same_every_run(self) -> None:
        for kind in FILES:
            self.assertEqual(build(kind), build(kind), kind)

    def test_each_file_carries_what_it_stands_for(self) -> None:
        vrm1 = doc_of(build("vrm1"))
        self.assertEqual(len(vrm1["extensions"]["VRMC_vrm"]["humanoid"]["humanBones"]), 22)
        self.assertEqual(len(vrm1["extensions"]["VRMC_springBone"]["springs"][0]["joints"]), 3)
        vrm0 = doc_of(build("vrm0"))
        self.assertIn("secondaryAnimation", vrm0["extensions"]["VRM"])
        mixamo = doc_of(build("mixamo"))
        names = [n["name"] for n in mixamo["nodes"]]
        self.assertIn("mixamorig:LeftForeArm", names)
        self.assertEqual(mixamo["nodes"][names.index("Armature")]["scale"], [0.01, 0.01, 0.01])
        self.assertTrue(any("rotation" in n for n in mixamo["nodes"]), "joints are rotated")
        big = doc_of(build("big"))
        self.assertGreater(len(big["materials"]), 8)
        self.assertGreater(len(big["images"]), 4)
        self.assertNotIn("skins", doc_of(build("unrigged")))


if __name__ == "__main__":
    unittest.main()
