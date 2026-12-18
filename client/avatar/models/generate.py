#!/usr/bin/env python3
"""Generate the four built-in avatars: client/avatar/models/avatar_*.glb.

Each avatar is a rigged, low-poly humanoid (about 5k triangles, one 1024 px
palette texture) with the shared animation set from the spec: idle, walk,
run, jump, fall, land, sit, wave, clap, cheer. All four use the same skeleton and bone
names, so one AnimationTree drives any of them. The character faces -Z
(Godot's forward) and stands with its feet at the origin.

Standard library only; output is byte-identical on every OS. The .glb files
are generated, not committed: tools/build.py assets (and so CI) runs this script.

    python3 client/avatar/models/generate.py
"""

from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / "tools" / "gltfgen"))
from gltfgen import GLB, Mesh, box, cylinder, pack_glb, png_rgb, r, sphere  # noqa: E402

FPS = 30  # animation sampling rate
TRI_MAX = 15_000  # spec budget per avatar
TEXTURE_SIZE = 1024  # spec: one 1024 px texture per avatar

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
# Palette texture: an 8 x 8 grid of flat swatches. A part's UVs all point at
# the centre of its swatch, so one small texture colours the whole avatar.
# ---------------------------------------------------------------------------

SWATCHES = ["skin", "shirt", "pants", "shoes", "hair", "accent", "eyes", "white"]


def swatch_uv(name: str) -> tuple[float, float]:
    i = SWATCHES.index(name)
    return ((i % 8 + 0.5) / 8, (i // 8 + 0.5) / 8)


def palette_png(colors: dict[str, tuple[int, int, int]]) -> bytes:
    cell = TEXTURE_SIZE // 8
    grey = (128, 128, 128)
    row_bytes = []
    for gy in range(8):
        row = b"".join(bytes(colors.get(SWATCHES[gy * 8 + gx], grey) if gy * 8 + gx < len(SWATCHES) else grey) * cell
                       for gx in range(8))
        row_bytes.append(row * cell)
    return png_rgb(TEXTURE_SIZE, TEXTURE_SIZE, b"".join(row_bytes))


# ---------------------------------------------------------------------------
# Avatars
# ---------------------------------------------------------------------------

AVATARS = {
    "ada": {"skin": (233, 190, 160), "shirt": (38, 150, 160), "pants": (50, 55, 70), "shoes": (230, 230, 230),
            "hair": (60, 35, 25), "accent": (240, 200, 60), "eyes": (25, 25, 30), "white": (245, 245, 245),
            "hair_style": "ponytail"},
    "bo": {"skin": (150, 100, 70), "shirt": (230, 120, 40), "pants": (60, 80, 120), "shoes": (40, 40, 40),
           "hair": (20, 20, 20), "accent": (40, 40, 40), "eyes": (20, 20, 20), "white": (245, 245, 245),
           "hair_style": "cap"},
    "cy": {"skin": (250, 215, 190), "shirt": (120, 80, 170), "pants": (35, 35, 40), "shoes": (180, 60, 60),
           "hair": (200, 160, 90), "accent": (250, 250, 250), "eyes": (40, 70, 110), "white": (245, 245, 245),
           "hair_style": "short"},
    "dee": {"skin": (110, 75, 55), "shirt": (70, 130, 70), "pants": (150, 130, 100), "shoes": (90, 60, 40),
            "hair": (35, 25, 20), "accent": (220, 70, 90), "eyes": (20, 15, 15), "white": (245, 245, 245),
            "hair_style": "bun"},
}


class SkinnedMesh(Mesh):
    """Mesh where every vertex is bound rigidly to one joint."""

    def __init__(self) -> None:
        super().__init__()
        self.joint: list[int] = []
        self._bone = 0
        self._color = (0.5, 0.5)

    def part(self, bone: str, color: str) -> "SkinnedMesh":
        self._bone = BONE_INDEX[bone]
        self._color = swatch_uv(color)
        return self

    def vert(self, p, n, uv) -> int:
        self.joint.append(self._bone)
        return super().vert(p, n, self._color)


def limb(m: SkinnedMesh, bone: str, child: str, radius: float, color: str, segs: int = 12) -> None:
    """A cylinder from a bone to its child joint (limbs hang straight down)."""
    top, bottom = BONE_POS[bone], BONE_POS[child]
    m.part(bone, color)
    # Built as a vertical cylinder between the two joints; arms are only
    # slightly splayed, so a vertical segment centred between them is fine.
    cx, cz = (top[0] + bottom[0]) / 2, (top[2] + bottom[2]) / 2
    cylinder(m, (cx, bottom[1], cz), radius, top[1] - bottom[1], segs)
    sphere(m, top, radius * 1.05, segs, 8)  # rounded joint


def build_mesh(style: str) -> SkinnedMesh:
    m = SkinnedMesh()
    # torso
    box(m.part("hips", "pants"), (0, 0.95, 0), (0.32, 0.16, 0.20))
    box(m.part("spine", "shirt"), (0, 1.15, 0), (0.33, 0.22, 0.20))
    box(m.part("chest", "shirt"), (0, 1.37, 0), (0.40, 0.24, 0.23))
    cylinder(m.part("neck", "skin"), (0, 1.48, 0), 0.05, 0.12, 12)
    # head with eyes and nose on the -Z (front) side
    sphere(m.part("head", "skin"), (0, 1.71, 0), 0.125, 20, 14)
    for ex in (-0.045, 0.045):
        sphere(m.part("head", "white"), (ex, 1.73, -0.105), 0.025, 10, 6)
        sphere(m.part("head", "eyes"), (ex, 1.73, -0.124), 0.012, 8, 5)
    box(m.part("head", "skin"), (0, 1.69, -0.125), (0.03, 0.04, 0.03))
    _hair(m, style)
    # arms and hands
    for side in ("L", "R"):
        limb(m, f"upper_arm.{side}", f"lower_arm.{side}", 0.055, "shirt")
        limb(m, f"lower_arm.{side}", f"hand.{side}", 0.045, "skin")
        hx, hy, hz = BONE_POS[f"hand.{side}"]
        sphere(m.part(f"hand.{side}", "skin"), (hx, hy - 0.06, hz), 0.055, 12, 8, y_scale=1.3)
    # legs and feet (feet point forward, -Z)
    for side in ("L", "R"):
        limb(m, f"upper_leg.{side}", f"lower_leg.{side}", 0.075, "pants")
        limb(m, f"lower_leg.{side}", f"foot.{side}", 0.06, "pants")
        fx, _, _ = BONE_POS[f"foot.{side}"]
        box(m.part(f"foot.{side}", "shoes"), (fx, 0.04, -0.05), (0.11, 0.08, 0.26))
    return m


def _hair(m: SkinnedMesh, style: str) -> None:
    m.part("head", "hair")
    # a cap of hair over the top and back of the head
    sphere(m, (0, 1.73, 0.01), 0.135, 20, 14, hemi=True, y_scale=0.9)
    if style == "ponytail":
        sphere(m, (0, 1.70, 0.15), 0.05, 10, 8)
        cylinder(m, (0, 1.48, 0.17), 0.035, 0.22, 10)
    elif style == "bun":
        sphere(m, (0, 1.86, 0.04), 0.065, 12, 10)
    elif style == "cap":
        m.part("head", "accent")
        sphere(m, (0, 1.74, 0.0), 0.14, 20, 14, hemi=True, y_scale=0.75)
        box(m, (0, 1.765, -0.17), (0.2, 0.02, 0.12))  # visor
    elif style == "short":
        box(m, (0, 1.80, -0.06), (0.2, 0.05, 0.1))  # fringe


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
    # hands meet in front of the chest twice a second (v0.3 M13.20)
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


def build_glb(name: str, spec: dict) -> tuple[bytes, int]:
    mesh = build_mesh(spec["hair_style"])
    g = GLB()
    tex_view = g.image(palette_png({k: v for k, v in spec.items() if k != "hair_style"}))

    # Nodes: 0 = mesh, 1.. = joints. Both the skinned mesh and the skeleton
    # root sit at the scene root, as glTF recommends for skins.
    joint_node = {b: 1 + i for i, (b, _, _) in enumerate(BONES)}
    nodes = [{"name": f"{name}_mesh", "mesh": 0, "skin": 0}]
    for b, parent, pos in BONES:
        local = pos if parent is None else tuple(pos[i] - BONE_POS[parent][i] for i in range(3))
        node = {"name": b, "translation": [r(v) for v in local]}
        kids = [joint_node[c] for c, p, _ in BONES if p == b]
        if kids:
            node["children"] = kids
        nodes.append(node)

    prim = {
        "attributes": {
            "POSITION": g.accessor_vec(mesh.pos, "VEC3", minmax=True),
            "NORMAL": g.accessor_vec(mesh.nrm, "VEC3"),
            "TEXCOORD_0": g.accessor_vec(mesh.uv, "VEC2"),
            "JOINTS_0": g.accessor_u8([(j, 0, 0, 0) for j in mesh.joint], "VEC4"),
            "WEIGHTS_0": g.accessor_vec([(1.0, 0.0, 0.0, 0.0)] * len(mesh.joint), "VEC4"),
        },
        "indices": g.accessor_idx(mesh.idx),
        "material": 0,
    }
    # Inverse bind matrices: joints have no rest rotation, so each is a
    # translation by minus the joint's world position (column-major).
    ibm = []
    for b, _, (x, y, z) in BONES:
        ibm.append((1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, r(-x), r(-y), r(-z), 1))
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
        "scene": 0,
        "scenes": [{"name": name, "nodes": [0, joint_node["hips"]]}],
        "nodes": nodes,
        "meshes": [{"name": f"{name}_body", "primitives": [prim]}],
        "skins": [skin],
        "animations": animations,
        "materials": [{"name": f"{name}_palette",
                       "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicFactor": 0.0,
                                                "roughnessFactor": 0.8}}],
        "textures": [{"sampler": 0, "source": 0}],
        # Nearest filtering keeps the flat swatches crisp; mipmaps stay on.
        "images": [{"name": f"{name}_palette", "bufferView": tex_view, "mimeType": "image/png"}],
        "samplers": [{"magFilter": 9728, "minFilter": 9984, "wrapS": 33071, "wrapT": 33071}],
        "accessors": g.accessors,
        "bufferViews": g.views,
        "buffers": [{"byteLength": len(g.bin) + (-len(g.bin) % 4)}],
    }
    return pack_glb(doc, g.bin), mesh.triangles


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", type=Path, default=HERE, help="output folder (default: this folder)")
    args = ap.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    for name, spec in AVATARS.items():
        glb, tris = build_glb(name, spec)
        if tris > TRI_MAX:
            print(f"{name}: {tris} triangles, over the {TRI_MAX} budget", file=sys.stderr)
            return 1
        path = args.out / f"avatar_{name}.glb"
        if not path.exists() or path.read_bytes() != glb:  # leave unchanged files alone (no re-import)
            path.write_bytes(glb)
        print(f"avatar_{name}: {tris} triangles, {len(CLIPS)} animations, {len(glb)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
