#!/usr/bin/env python3
"""A space as the in-app editor makes it, with only pieces older apps know
(docs/compatibility.md): a lawn with the button, door, sign board and coin
hunt examples of the piece library. Their oldest app is 0.3.0, so a 0.3.1
app may join its room. `python tools/build.py compat` writes it, builds it
with wsd and serves it next to the samples as /made.

    python tools/compat/made_space.py OUT_FOLDER
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "gltfgen"))

from pieces import example_doc, load_library  # noqa: E402
from spacegen import SpaceScene  # noqa: E402
from voxel import Palette, VoxelGrid  # noqa: E402
from voxspace import dumps, export_scene, load  # noqa: E402

# Pieces whose oldest app is 0.3.0 or older (no build bench, no neon sign).
KINDS = ("button", "sign_board", "coin_hunt")


def main() -> int:
    out = Path(sys.argv[1])
    pal = Palette()
    grass = pal.add("grass", "#7fb069")
    g = VoxelGrid((-16.0, -0.5, -16.0), (16.0, 0.0, 16.0), 0.5, pal)
    g.box((-16.0, -0.5, -16.0), (16.0, 0.0, 16.0), grass)
    scene = SpaceScene("made", {})
    scene.add_voxels("ground", g)
    scene.spawn("start", "Start", (0.0, 0.0, 8.0))
    export_scene(scene, {"title": "Made in the editor", "description": "Pieces older apps know", "spawn": "start"},
                 out, collide={"ground": "auto"})
    doc = load(out)
    lib = load_library()
    pieces: list[dict] = []
    for kind in KINDS:
        for p in example_doc(kind, lib)["pieces"]:
            if all(q["name"] != p["name"] for q in pieces):
                pieces.append(p)
    doc["pieces"] = pieces
    (out / "voxspace.json").write_text(dumps(doc), encoding="utf-8")
    load(out)
    print(f"made_space: {len(pieces)} pieces in {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
