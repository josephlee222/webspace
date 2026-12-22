#!/usr/bin/env python3
"""Generate the four built-in avatars: client/avatar/models/avatar_*.glb.

Each avatar is a voxel person (v0.3.1 AV.3): 2.5 cm cubes built by the voxel
character kit (tools/gltfgen/voxchar.py person()) from a look in
looks.json, coloured with COLOR_0 vertex colours (no texture), on the shared
17-bone rig with the shared clips from the spec: idle, walk, run, jump,
fall, land, sit, wave, clap, cheer. All four use the same skeleton and bone
names, so one AnimationTree drives any of them, and AvatarMotion samples
Ada's clips to retarget imported avatars. The character faces -Z (Godot's
forward) and stands with its feet at the origin.

Each file also holds `<id>_far`: the same person at 5 cm cubes (about a
quarter of the triangles) on the same skin, hidden (KHR_node_visibility),
for people 30 to 80 m away. Godot's automatic mesh LODs would smear the
cubes, so this script writes avatar_<id>.glb.import with them off before
Godot first imports the file.

Output is byte-identical on every OS. The .glb files are generated, not
committed: tools/build.py assets (and so CI) runs this script.

    python3 client/avatar/models/generate.py [--only ada,bo]
"""

from __future__ import annotations

import argparse
import json
import math
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / "tools" / "gltfgen"))
from gltfgen import GLB, pack_glb, r  # noqa: E402
from voxchar import MATERIALS, person_sculpt, skinned_primitives  # noqa: E402

FPS = 30  # animation sampling rate
TRI_MAX = 15_000  # spec budget per avatar
FAR_TRI_MAX = 2_000  # the far copy
VOXEL = 0.025  # cube size, metres
FAR_FACTOR = 2  # the far copy's cubes are this many times bigger
FAR_MIN_FILLED = 3  # of the 8 small cubes in a big one (thin limbs stay whole)
LOOKS = HERE / "looks.json"

# ---------------------------------------------------------------------------
# Skeleton: name, parent, rest position (world, metres). Arms hang slightly
# out from the body; "L" is the character's left (-X, since it faces -Z).
# ---------------------------------------------------------------------------

BONES = [
    ("hips", None, (0.0, 0.95, 0.0)),
    ("spine", "hips", (0.0, 1.08, 0.0)),
    ("chest", "spine", (0.0, 1.28, 0.0)),
    ("neck", "chest", (0.0, 1.50, 0.0)),
    ("head", "neck", (0.0, 1.58, 0.0)),
    ("upper_arm.L", "chest", (-0.21, 1.45, 0.0)),
    ("lower_arm.L", "upper_arm.L", (-0.24, 1.17, 0.0)),
    ("hand.L", "lower_arm.L", (-0.26, 0.93, 0.0)),
    ("upper_arm.R", "chest", (0.21, 1.45, 0.0)),
    ("lower_arm.R", "upper_arm.R", (0.24, 1.17, 0.0)),
    ("hand.R", "lower_arm.R", (0.26, 0.93, 0.0)),
    ("upper_leg.L", "hips", (-0.10, 0.92, 0.0)),
    ("lower_leg.L", "upper_leg.L", (-0.10, 0.50, 0.0)),
    ("foot.L", "lower_leg.L", (-0.10, 0.08, 0.0)),
    ("upper_leg.R", "hips", (0.10, 0.92, 0.0)),
    ("lower_leg.R", "upper_leg.R", (0.10, 0.50, 0.0)),
    ("foot.R", "lower_leg.R", (0.10, 0.08, 0.0)),
]
BONE_INDEX = {name: i for i, (name, _, _) in enumerate(BONES)}
BONE_POS = {name: pos for name, _, pos in BONES}
BONE_PARENT = {name: parent for name, parent, _ in BONES}

# ---------------------------------------------------------------------------
# Animations: each clip maps bones to functions of the phase p in [0, 1)
# returning (x, y, z) Euler degrees, plus an optional hips offset.
# Sign convention (character faces -Z): +X rotation swings a hanging limb
# forward; a knee bends back with -X; +Z raises the right arm sideways.
# ---------------------------------------------------------------------------


def _s(p: float, phase: float = 0.0) -> float:
    return math.sin(2 * math.pi * (p + phase))


def clip_idle(p):
    breathe = _s(p) * 2
    return {"chest": (breathe, 0, 0), "upper_arm.L": (0, 0, -4 - breathe), "upper_arm.R": (0, 0, 4 + breathe),
            "head": (_s(p, 0.25) * 2, _s(p * 0.5) * 3, 0)}, (0, _s(p) * 0.005, 0)


def clip_walk(p):
    leg, arm = 25, 20
    rot = {
        "upper_leg.L": (leg * _s(p), 0, 0), "upper_leg.R": (-leg * _s(p), 0, 0),
        "lower_leg.L": (-max(0, 35 * _s(p, 0.25)), 0, 0), "lower_leg.R": (-max(0, 35 * _s(p, 0.75)), 0, 0),
        "upper_arm.L": (-arm * _s(p), 0, -5), "upper_arm.R": (arm * _s(p), 0, 5),
        "lower_arm.L": (15, 0, 0), "lower_arm.R": (15, 0, 0),
        "spine": (0, 4 * _s(p), 0), "foot.L": (-10 * _s(p), 0, 0), "foot.R": (10 * _s(p), 0, 0),
    }
    return rot, (0, -0.02 + 0.02 * abs(_s(p)), 0)


def clip_run(p):
    leg, arm = 45, 50
    rot = {
        "upper_leg.L": (leg * _s(p) + 10, 0, 0), "upper_leg.R": (-leg * _s(p) + 10, 0, 0),
        "lower_leg.L": (-20 - max(0, 80 * _s(p, 0.25)), 0, 0), "lower_leg.R": (-20 - max(0, 80 * _s(p, 0.75)), 0, 0),
        "upper_arm.L": (-arm * _s(p), 0, -8), "upper_arm.R": (arm * _s(p), 0, 8),
        "lower_arm.L": (70, 0, 0), "lower_arm.R": (70, 0, 0),
        "spine": (12, 8 * _s(p), 0), "head": (-10, 0, 0),
    }
    return rot, (0, -0.06 + 0.05 * abs(_s(p)), 0)


def _crouch(amount: float):
    """amount 0 = standing, 1 = deep crouch (used by jump and land)."""
    return {
        "upper_leg.L": (40 * amount, 0, 0), "upper_leg.R": (40 * amount, 0, 0),
        "lower_leg.L": (-80 * amount, 0, 0), "lower_leg.R": (-80 * amount, 0, 0),
        "foot.L": (40 * amount, 0, 0), "foot.R": (40 * amount, 0, 0),
        "spine": (15 * amount, 0, 0),
    }, (0, -0.18 * amount, 0)


def clip_jump(p):
    # crouch then extend, arms swinging up
    amount = math.sin(math.pi * min(1.0, p / 0.5)) if p < 0.5 else 0.0
    rot, off = _crouch(amount)
    raise_ = 60 * min(1.0, p / 0.6)
    rot.update({"upper_arm.L": (raise_, 0, -10), "upper_arm.R": (raise_, 0, 10)})
    return rot, off


def clip_fall(p):
    flail = _s(p) * 8
    return {"upper_arm.L": (10, 0, -70 + flail), "upper_arm.R": (10, 0, 70 - flail),
            "lower_arm.L": (20, 0, 0), "lower_arm.R": (20, 0, 0),
            "upper_leg.L": (15 + flail, 0, 0), "upper_leg.R": (5 - flail, 0, 0),
            "lower_leg.L": (-30, 0, 0), "lower_leg.R": (-15, 0, 0)}, (0, 0, 0)


def clip_land(p):
    amount = math.sin(math.pi * p) * 0.8
    return _crouch(amount)


def clip_sit(p):
    # seat height about 0.45 m (plaza benches): hips drop, thighs forward
    return {"upper_leg.L": (90, 0, 0), "upper_leg.R": (90, 0, 0),
            "lower_leg.L": (-90, 0, 0), "lower_leg.R": (-90, 0, 0),
            "upper_arm.L": (20, 0, -5), "upper_arm.R": (20, 0, 5),
            "lower_arm.L": (40, 0, 0), "lower_arm.R": (40, 0, 0),
            "chest": (_s(p) * 1.5, 0, 0)}, (0, -0.45, 0.05)


def clip_wave(p):
    return {"upper_arm.R": (0, 0, 150), "lower_arm.R": (0, 0, 25 * _s(p * 2)),
            "upper_arm.L": (0, 0, -4), "head": (0, -8, 4)}, (0, 0, 0)


def clip_clap(p):
    # hands meet in front of the chest twice a second
    meet = 0.5 + 0.5 * _s(p * 2)  # 0 apart, 1 together
    turn = 14 + 8 * meet
    return {"upper_arm.L": (70, -turn, 0), "upper_arm.R": (70, turn, 0),
            "lower_arm.L": (25, -(8 + 30 * meet), 0), "lower_arm.R": (25, 8 + 30 * meet, 0),
            "head": (-4, 0, 0)}, (0, 0, 0)


def clip_cheer(p):
    # both arms up, a small bounce on the knees
    bounce = abs(_s(p))
    rot, off = _crouch(0.25 * bounce)
    rot.update({"upper_arm.L": (0, 0, -155 - 10 * bounce), "upper_arm.R": (0, 0, 155 + 10 * bounce),
                "lower_arm.L": (0, 0, -15), "lower_arm.R": (0, 0, 15), "head": (-10, 0, 0)})
    return rot, off


# name: (function, seconds, loops)
CLIPS = {
    "idle": (clip_idle, 3.0, True),
    "walk": (clip_walk, 1.0, True),  # 1.6 m/s: one 1.6 m stride cycle per second
    "run": (clip_run, 0.66, True),
    "jump": (clip_jump, 0.4, False),
    "fall": (clip_fall, 0.6, True),
    "land": (clip_land, 0.25, False),
    "sit": (clip_sit, 4.0, True),
    "wave": (clip_wave, 1.2, True),
    "clap": (clip_clap, 1.0, True),
    "cheer": (clip_cheer, 0.8, True),
}


def euler_quat(deg) -> tuple[float, float, float, float]:
    """XYZ Euler degrees (applied X, then Y, then Z) to a glTF quaternion."""
    x, y, z = (math.radians(d) / 2 for d in deg)
    cx, sx, cy, sy, cz, sz = math.cos(x), math.sin(x), math.cos(y), math.sin(y), math.cos(z), math.sin(z)
    # q = qz * qy * qx
    qw = cz * cy * cx + sz * sy * sx
    qx = cz * cy * sx - sz * sy * cx
    qy = cz * sy * cx + sz * cy * sx
    qz = sz * cy * cx - cz * sy * sx
    return (r(qx), r(qy), r(qz), r(qw))


# ---------------------------------------------------------------------------
# glTF
# ---------------------------------------------------------------------------


def load_looks(path: Path = LOOKS) -> dict[str, dict]:
    return json.loads(path.read_text(encoding="utf-8"))["looks"]


def build_glb(name: str, look: dict) -> tuple[bytes, int, int]:
    """avatar_<name>.glb for `look`: the bytes, the full mesh's triangles and
    the far copy's."""
    near = person_sculpt(BONES, look, VOXEL)
    far = near.coarsen(FAR_FACTOR, FAR_MIN_FILLED)
    g = GLB()
    prims, tris = skinned_primitives(g, near)
    far_prims, far_tris = skinned_primitives(g, far)

    # Nodes: 0 = mesh, 1..17 = joints, 18 = the far copy. The skinned meshes
    # and the skeleton root sit at the scene root, as glTF recommends.
    joint_node = {b: 1 + i for i, (b, _, _) in enumerate(BONES)}
    far_node = 1 + len(BONES)
    nodes = [{"name": f"{name}_mesh", "mesh": 0, "skin": 0}]
    for b, parent, pos in BONES:
        local = pos if parent is None else tuple(pos[i] - BONE_POS[parent][i] for i in range(3))
        node = {"name": b, "translation": [r(v) for v in local]}
        kids = [joint_node[c] for c, p, _ in BONES if p == b]
        if kids:
            node["children"] = kids
        nodes.append(node)
    nodes.append({"name": f"{name}_far", "mesh": 1, "skin": 0,
                  "extensions": {"KHR_node_visibility": {"visible": False}}})

    # Inverse bind matrices: joints have no rest rotation, so each is a
    # translation by minus the joint's world position (column-major).
    ibm = [(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, r(-x), r(-y), r(-z), 1) for _, _, (x, y, z) in BONES]
    skin = {"name": f"{name}_skin", "joints": [joint_node[b] for b, _, _ in BONES],
            "skeleton": joint_node["hips"],
            "inverseBindMatrices": g.accessor_vec(ibm, "MAT4", target=None)}

    animations = []
    hips_rest = BONE_POS["hips"]
    for clip, (fn, seconds, loops) in CLIPS.items():
        frames = max(2, round(seconds * FPS))
        # Loops repeat their first key at the end so the wrap is seamless.
        count = frames + 1
        times = [(r(i * seconds / frames),) for i in range(count)]
        poses = [fn((i / frames) % 1.0 if loops else i / frames) for i in range(count)]
        t_acc = g.accessor_vec(times, "SCALAR", minmax=True, target=None)
        samplers, channels = [], []
        # Every clip keys every bone (rest pose where the clip does not move
        # it), so switching or blending clips never leaves a stale pose.
        for b, _, _ in BONES:
            q = [euler_quat(rot.get(b, (0, 0, 0))) for rot, _ in poses]
            samplers.append({"input": t_acc, "output": g.accessor_vec(q, "VEC4", target=None)})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": joint_node[b], "path": "rotation"}})
        tr = [tuple(r(hips_rest[i] + off[i]) for i in range(3)) for _, off in poses]
        samplers.append({"input": t_acc, "output": g.accessor_vec(tr, "VEC3", target=None)})
        channels.append({"sampler": len(samplers) - 1, "target": {"node": joint_node["hips"], "path": "translation"}})
        animations.append({"name": clip, "samplers": samplers, "channels": channels})

    doc = {
        "asset": {"version": "2.0", "generator": "webspace client/avatar/models/generate.py"},
        "extensionsUsed": ["KHR_node_visibility"],
        "scene": 0,
        "scenes": [{"name": name, "nodes": [0, joint_node["hips"], far_node]}],
        "nodes": nodes,
        "meshes": [{"name": f"{name}_body", "primitives": prims}, {"name": f"{name}_far", "primitives": far_prims}],
        "skins": [skin],
        "animations": animations,
        "materials": MATERIALS,
        "accessors": g.accessors,
        "bufferViews": g.views,
        "buffers": [{"byteLength": len(g.bin) + (-len(g.bin) % 4)}],
    }
    return pack_glb(doc, g.bin), tris, far_tris


# The import settings Godot needs for a voxel avatar: no automatic LODs
# (a simplifier smears cubes; the far copy stands in for them), and mesh
# colours stored the way every renderer reads them (the script says why).
IMPORT_PARAMS = {
    "meshes/generate_lods": "false",
    "import_script/path": '"res://avatar/models/srgb_colours.gd"',
}
IMPORT_STUB = """[remap]

importer="scene"
importer_version=1
type="PackedScene"

[params]

""" + "".join(f"{k}={v}\n" for k, v in IMPORT_PARAMS.items())


def write_import_settings(glb: Path) -> bool:
    """Makes `glb`.import hold IMPORT_PARAMS, keeping everything else Godot
    wrote there (its uid and cache paths). True if the file changed."""
    path = glb.with_name(glb.name + ".import")
    text = path.read_text(encoding="utf-8") if path.exists() else IMPORT_STUB
    new = text
    for key, value in IMPORT_PARAMS.items():
        line = f"{key}={value}"
        if re.search(rf"(?m)^{re.escape(key)}=", new):
            new = re.sub(rf"(?m)^{re.escape(key)}=.*$", line, new)
        else:
            new = new.replace("[params]\n\n", f"[params]\n\n{line}\n", 1) if "[params]" in new else \
                new + f"\n[params]\n\n{line}\n"
    if path.exists() and new == text:
        return False
    path.write_text(new, encoding="utf-8")
    return True


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", type=Path, default=HERE, help="output folder (default: this folder)")
    ap.add_argument("--only", default="", help="comma-separated ids (default: every look)")
    args = ap.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    only = {n for n in args.only.split(",") if n}
    for name, look in load_looks().items():
        if only and name not in only:
            continue
        glb, tris, far_tris = build_glb(name, look)
        if tris > TRI_MAX or far_tris > FAR_TRI_MAX:
            print(f"{name}: {tris} triangles (far {far_tris}), over the {TRI_MAX} ({FAR_TRI_MAX}) budget",
                  file=sys.stderr)
            return 1
        path = args.out / f"avatar_{name}.glb"
        write_import_settings(path)  # before Godot sees a new file
        if not path.exists() or path.read_bytes() != glb:  # leave unchanged files alone (no re-import)
            path.write_bytes(glb)
        print(f"avatar_{name}: {tris} triangles (far {far_tris}), {len(CLIPS)} animations, {len(glb)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
