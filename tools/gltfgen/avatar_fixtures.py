#!/usr/bin/env python3
"""Generate the test avatars for avatar import (v0.2 M9.7).

Small, deterministic stand-ins for the files people import, each one a
humanoid built from one box per bone (every vertex 100 % on its bone):

    vrm1.vrm      VRM 1.0: VRoid bone names (J_Bip_*), T-pose, faces +Z,
                  VRMC_vrm humanoid map, VRMC_springBone hair chain of 3
    vrm0.vrm      VRM 0.x: faces -Z, arms in an A-pose, VRM humanoid map,
                  secondaryAnimation bone group on the hair root
    mixamo.glb    plain glTF from a Mixamo rig: mixamorig:* names, every
                  joint rotated (bone +Y towards its child, as Blender
                  writes them), an Armature node scaled 0.01 (centimetres)
    big.glb       over every budget the importer checks (triangles,
                  materials, textures, texture side)
    unrigged.glb  a mesh with no skin

The files are generated, never committed: tools/build.py assets writes them
to client/tests/fixtures/avatars (which has a .gdignore, so Godot does not
import them; tests read the bytes like a picked file).

    python3 tools/gltfgen/avatar_fixtures.py [--out DIR]
"""

from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from gltfgen import GLB, Mesh, pack_glb, png_rgb, r, sphere  # noqa: E402

DEFAULT_OUT = HERE.parents[1] / "client" / "tests" / "fixtures" / "avatars"

# Humanoid joints in VRM 1.0 names: name, parent, position (metres) for a
# character facing -Z in a T-pose (its left is -X).
SKELETON = [
    ("hips", None, (0.0, 0.92, 0.0)),
    ("spine", "hips", (0.0, 1.02, 0.0)),
    ("chest", "spine", (0.0, 1.16, 0.0)),
    ("upperChest", "chest", (0.0, 1.30, 0.0)),
    ("neck", "upperChest", (0.0, 1.44, 0.0)),
    ("head", "neck", (0.0, 1.52, 0.0)),
    ("leftShoulder", "upperChest", (-0.05, 1.40, 0.0)),
    ("leftUpperArm", "leftShoulder", (-0.17, 1.40, 0.0)),
    ("leftLowerArm", "leftUpperArm", (-0.43, 1.40, 0.0)),
    ("leftHand", "leftLowerArm", (-0.67, 1.40, 0.0)),
    ("rightShoulder", "upperChest", (0.05, 1.40, 0.0)),
    ("rightUpperArm", "rightShoulder", (0.17, 1.40, 0.0)),
    ("rightLowerArm", "rightUpperArm", (0.43, 1.40, 0.0)),
    ("rightHand", "rightLowerArm", (0.67, 1.40, 0.0)),
    ("leftUpperLeg", "hips", (-0.09, 0.88, 0.0)),
    ("leftLowerLeg", "leftUpperLeg", (-0.09, 0.48, 0.0)),
    ("leftFoot", "leftLowerLeg", (-0.09, 0.08, 0.0)),
    ("leftToes", "leftFoot", (-0.09, 0.02, -0.12)),
    ("rightUpperLeg", "hips", (0.09, 0.88, 0.0)),
    ("rightLowerLeg", "rightUpperLeg", (0.09, 0.48, 0.0)),
    ("rightFoot", "rightLowerLeg", (0.09, 0.08, 0.0)),
    ("rightToes", "rightFoot", (0.09, 0.02, -0.12)),
]
HAIR = [("hair1", "head", (0.0, 1.70, 0.08)), ("hair2", "hair1", (0.0, 1.58, 0.12)),
        ("hair3", "hair2", (0.0, 1.46, 0.14))]

VROID = {"hips": "J_Bip_C_Hips", "spine": "J_Bip_C_Spine", "chest": "J_Bip_C_Chest",
         "upperChest": "J_Bip_C_UpperChest", "neck": "J_Bip_C_Neck", "head": "J_Bip_C_Head"}
for _side, _s in (("left", "L"), ("right", "R")):
    VROID.update({f"{_side}Shoulder": f"J_Bip_{_s}_Shoulder", f"{_side}UpperArm": f"J_Bip_{_s}_UpperArm",
                  f"{_side}LowerArm": f"J_Bip_{_s}_LowerArm", f"{_side}Hand": f"J_Bip_{_s}_Hand",
                  f"{_side}UpperLeg": f"J_Bip_{_s}_UpperLeg", f"{_side}LowerLeg": f"J_Bip_{_s}_LowerLeg",
                  f"{_side}Foot": f"J_Bip_{_s}_Foot", f"{_side}Toes": f"J_Bip_{_s}_ToeBase"})
VROID.update({"hair1": "J_Sec_Hair1", "hair2": "J_Sec_Hair2", "hair3": "J_Sec_Hair3"})

MIXAMO = {"hips": "Hips", "spine": "Spine", "chest": "Spine1", "upperChest": "Spine2", "neck": "Neck",
          "head": "Head"}
for _side, _s in (("left", "Left"), ("right", "Right")):
    MIXAMO.update({f"{_side}Shoulder": f"{_s}Shoulder", f"{_side}UpperArm": f"{_s}Arm",
                   f"{_side}LowerArm": f"{_s}ForeArm", f"{_side}Hand": f"{_s}Hand",
                   f"{_side}UpperLeg": f"{_s}UpLeg", f"{_side}LowerLeg": f"{_s}Leg",
                   f"{_side}Foot": f"{_s}Foot", f"{_side}Toes": f"{_s}ToeBase"})
MIXAMO = {k: "mixamorig:" + v for k, v in MIXAMO.items()}


# --- small vector and quaternion maths (x, y, z, w) -------------------------

def sub(a, b):
    return tuple(a[i] - b[i] for i in range(3))


def norm(v):
    n = math.sqrt(sum(c * c for c in v))
    return tuple(c / n for c in v)


def q_mul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz)


def q_inv(q):
    return (-q[0], -q[1], -q[2], q[3])


def q_rot(q, v):
    p = q_mul(q_mul(q, (v[0], v[1], v[2], 0.0)), q_inv(q))
    return p[:3]


def q_arc(a, b):
    """Shortest rotation taking unit vector a to unit vector b."""
    d = sum(a[i] * b[i] for i in range(3))
    if d < -0.999999:
        return (1.0, 0.0, 0.0, 0.0) if abs(a[0]) < 0.9 else (0.0, 0.0, 1.0, 0.0)
    c = (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])
    q = (c[0], c[1], c[2], 1.0 + d)
    n = math.sqrt(sum(x * x for x in q))
    return tuple(x / n for x in q)


def q_matrix(q, t, s=1.0):
    """Column-major 4x4 of translate(t) * rotate(q) * scale(s)."""
    x, y, z, w = q
    m = [1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w), 0,
         2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w), 0,
         2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y), 0,
         t[0], t[1], t[2], 1]
    for i in range(12):  # the 3x3 part only
        if i % 4 != 3:
            m[i] *= s
    return m


def inverse_rigid(q, t, s=1.0):
    """Inverse of translate(t) * rotate(q) * scale(s), column-major."""
    qi = q_inv(q)
    ti = q_rot(qi, t)
    return q_matrix(qi, tuple(-c / s for c in ti), 1.0 / s)


def limb_box(m: Mesh, a, b, thick: float) -> None:
    """A box of side `thick` from point a to point b (any direction)."""
    axis = norm(sub(b, a))
    side = norm((axis[1] * 0 - axis[2] * 1, axis[2] * 0 - axis[0] * 0, axis[0] * 1 - axis[1] * 0)) \
        if abs(axis[1]) < 0.9 else (1.0, 0.0, 0.0)
    up = (axis[1] * side[2] - axis[2] * side[1], axis[2] * side[0] - axis[0] * side[2],
          axis[0] * side[1] - axis[1] * side[0])
    h = thick / 2

    def corner(end, i, j):
        return tuple(end[k] + side[k] * h * i + up[k] * h * j for k in range(3))

    faces = [
        ([corner(a, -1, -1), corner(a, 1, -1), corner(a, 1, 1), corner(a, -1, 1)], tuple(-c for c in axis)),
        ([corner(b, -1, -1), corner(b, -1, 1), corner(b, 1, 1), corner(b, 1, -1)], axis),
        ([corner(a, 1, -1), corner(b, 1, -1), corner(b, 1, 1), corner(a, 1, 1)], side),
        ([corner(a, -1, -1), corner(a, -1, 1), corner(b, -1, 1), corner(b, -1, -1)], tuple(-c for c in side)),
        ([corner(a, -1, 1), corner(a, 1, 1), corner(b, 1, 1), corner(b, -1, 1)], up),
        ([corner(a, -1, -1), corner(b, -1, -1), corner(b, 1, -1), corner(a, 1, -1)], tuple(-c for c in up)),
    ]
    for quad, n in faces:
        idx = [m.vert(p, n, (0.5, 0.5)) for p in quad]
        m.tri(idx[0], idx[2], idx[1])  # counter-clockwise seen from outside
        m.tri(idx[0], idx[3], idx[2])


# --- the files --------------------------------------------------------------

def a_pose(pos, name):
    """Lowers a T-pose arm joint 40 degrees around its shoulder (VRM 0 file)."""
    if "Arm" not in name and "Hand" not in name:
        return pos
    side = -1 if name.startswith("left") else 1
    pivot = (side * 0.17, 1.40, 0.0)
    a = math.radians(-40 * side)
    d = sub(pos, pivot)
    return (pivot[0] + d[0] * math.cos(a) - d[1] * math.sin(a), pivot[1] + d[0] * math.sin(a) + d[1] * math.cos(a),
            pos[2])


def build(kind: str) -> bytes:
    bones = SKELETON + (HAIR if kind in ("vrm1", "vrm0") else [])
    names = {"vrm1": VROID, "vrm0": VROID, "mixamo": MIXAMO}.get(kind, {b: b for b, _, _ in bones})
    face_plus_z = kind in ("vrm1", "mixamo")
    pos = {}
    for b, _, p in bones:
        if kind == "vrm0":
            p = a_pose(p, b)
        pos[b] = (-p[0], p[1], -p[2]) if face_plus_z else p
    parent = {b: p for b, p, _ in bones}
    children = {b: [c for c, p, _ in bones if p == b] for b, _, _ in bones}

    # World rotation per joint: identity, or (Mixamo) the joint's +Y turned
    # towards its first child, like Blender's exporter writes bones.
    rot = {}
    for b, _, _ in bones:
        if kind != "mixamo":
            rot[b] = (0.0, 0.0, 0.0, 1.0)
        elif children[b]:
            rot[b] = q_arc((0.0, 1.0, 0.0), norm(sub(pos[children[b][0]], pos[b])))
        else:
            rot[b] = rot[parent[b]]

    g = GLB()
    mesh = Mesh()
    joint_of: list[int] = []
    order = [b for b, _, _ in bones]
    for i, b in enumerate(order):
        start = len(mesh.pos)
        tip = pos[children[b][0]] if children[b] else (pos[b][0], pos[b][1] + 0.08, pos[b][2])
        if b == "head":
            sphere(mesh, (pos[b][0], pos[b][1] + 0.12, pos[b][2]), 0.11, 12, 8)
        else:
            limb_box(mesh, pos[b], tip, 0.07)
        joint_of += [i] * (len(mesh.pos) - start)
    if kind == "big":
        for k in range(36):  # about 40k triangles of spheres
            sphere(mesh, (0.0, 0.2 + 0.04 * k, 0.3), 0.05, 36, 18)
        joint_of += [0] * (len(mesh.pos) - len(joint_of))

    attrs = {"POSITION": g.accessor_vec(mesh.pos, "VEC3", minmax=True), "NORMAL": g.accessor_vec(mesh.nrm, "VEC3"),
             "TEXCOORD_0": g.accessor_vec(mesh.uv, "VEC2")}
    if kind != "unrigged":
        attrs["JOINTS_0"] = g.accessor_u8([(j, 0, 0, 0) for j in joint_of], "VEC4")
        attrs["WEIGHTS_0"] = g.accessor_vec([(1.0, 0.0, 0.0, 0.0)] * len(joint_of), "VEC4")
    n_mat = 9 if kind == "big" else 1
    indices = mesh.idx
    per = (len(indices) // 3 // n_mat) * 3
    prims = []
    for m in range(n_mat):
        part = indices[m * per:] if m == n_mat - 1 else indices[m * per:(m + 1) * per]
        prims.append({"attributes": attrs, "indices": g.accessor_idx(part), "material": m})

    shade = (200, 170, 150)
    sides = [8] * (5 if kind == "big" else 1)
    if kind == "big":
        sides[0] = 2304  # over the 2048 px texture side
    images = []
    for i, side in enumerate(sides):
        view = g.image(png_rgb(side, 8 if side > 8 else side, bytes(shade) * side * (8 if side > 8 else side)))
        images.append({"name": f"tex{i}", "bufferView": view, "mimeType": "image/png"})
    materials = [{"name": f"mat{m}", "pbrMetallicRoughness": {"baseColorTexture": {"index": m % len(images)},
                                                             "metallicFactor": 0.0}} for m in range(n_mat)]

    title = {"vrm1": "Test VRM 1", "vrm0": "Test VRM 0", "mixamo": "Test Mixamo", "big": "Too big",
             "unrigged": "No rig"}[kind]
    nodes = [{"name": "Body", "mesh": 0}]
    scene_nodes = [0]
    doc_ext: dict = {}
    if kind != "unrigged":
        nodes[0]["skin"] = 0
        armature = None
        scale = 1.0
        if kind == "mixamo":  # Mixamo rigs are in centimetres under a 0.01 armature
            armature = len(nodes)
            scale = 0.01
            nodes.append({"name": "Armature", "scale": [0.01, 0.01, 0.01], "children": []})
            scene_nodes.append(armature)
        first = len(nodes)
        node_of = {b: first + i for i, b in enumerate(order)}
        for b in order:
            p = parent[b]
            if p is None:
                lt, lr = tuple(c / scale for c in pos[b]), rot[b]
            else:
                lt = tuple(c / scale for c in q_rot(q_inv(rot[p]), sub(pos[b], pos[p])))
                lr = q_mul(q_inv(rot[p]), rot[b])
            node = {"name": names[b], "translation": [r(c) for c in lt]}
            if any(abs(c) > 1e-9 for c in lr[:3]):
                node["rotation"] = [r(c) for c in lr]
            if children[b]:
                node["children"] = [node_of[c] for c in children[b]]
            nodes.append(node)
        if armature is not None:
            nodes[armature]["children"] = [node_of["hips"]]
        else:
            scene_nodes.append(node_of["hips"])
        ibm = [tuple(r(c) for c in inverse_rigid(rot[b], pos[b], scale)) for b in order]
        skin = {"joints": [node_of[b] for b in order], "skeleton": node_of["hips"],
                "inverseBindMatrices": g.accessor_vec(ibm, "MAT4", target=None)}
        human = [b for b, _, _ in SKELETON]
        if kind == "vrm1":
            doc_ext["VRMC_vrm"] = {
                "specVersion": "1.0", "meta": {"name": title, "authors": ["webspace tests"], "licenseUrl": ""},
                "humanoid": {"humanBones": {b: {"node": node_of[b]} for b in human}}}
            doc_ext["VRMC_springBone"] = {"specVersion": "1.0", "springs": [{
                "name": "hair", "joints": [{"node": node_of[h], "hitRadius": 0.02, "stiffness": 1.0,
                                            "gravityPower": 0.2, "gravityDir": [0, -1, 0], "dragForce": 0.4}
                                           for h, _, _ in HAIR]}]}
        elif kind == "vrm0":
            doc_ext["VRM"] = {
                "specVersion": "0.0", "meta": {"title": title, "author": "webspace tests"},
                "humanoid": {"humanBones": [{"bone": b, "node": node_of[b]} for b in human]},
                "secondaryAnimation": {"boneGroups": [{
                    "comment": "hair", "stiffiness": 1.0, "gravityPower": 0.2,
                    "gravityDir": {"x": 0, "y": -1, "z": 0}, "dragForce": 0.4, "hitRadius": 0.02,
                    "bones": [node_of["hair1"]]}]}}
    doc = {
        "asset": {"version": "2.0", "generator": "webspace tools/gltfgen/avatar_fixtures.py"},
        "scene": 0,
        "scenes": [{"name": title, "nodes": scene_nodes}],
        "nodes": nodes,
        "meshes": [{"name": "Body", "primitives": prims}],
        "materials": materials,
        "textures": [{"source": i} for i in range(len(images))],
        "images": images,
        "accessors": g.accessors,
        "bufferViews": g.views,
        "buffers": [{"byteLength": len(g.bin) + (-len(g.bin) % 4)}],
    }
    if kind != "unrigged":
        doc["skins"] = [skin]
    if doc_ext:
        doc["extensionsUsed"] = sorted(doc_ext)
        doc["extensions"] = doc_ext
    return pack_glb(doc, g.bin)


FILES = {"vrm1": "vrm1.vrm", "vrm0": "vrm0.vrm", "mixamo": "mixamo.glb", "big": "big.glb",
         "unrigged": "unrigged.glb"}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT)
    args = ap.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    for kind, name in FILES.items():
        data = build(kind)
        path = args.out / name
        if not path.exists() or path.read_bytes() != data:
            path.write_bytes(data)
        print(f"{name}: {len(data)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
