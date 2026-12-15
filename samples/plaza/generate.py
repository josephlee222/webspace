#!/usr/bin/env python3
"""Generate the "plaza" sample space.

Writes samples/plaza/scene.glb and samples/plaza/space.json. The script is the
source of truth for the space: it uses only the Python standard library, and
its output is byte-for-byte reproducible on every OS (all floats are rounded
before they are written), so space.json can carry the scene's sha256.

    python3 samples/plaza/generate.py           # write scene.glb + space.json
    python3 samples/plaza/generate.py --check   # fail if space.json is stale

Layout (metres, glTF +Y up, the lobby spawn looks towards -Z):

    north: domed pavilion on a 0.6 m plinth
    centre: fountain (spawn "fountain" in front of it)
    east: stairs (0.3 m steps) up to a 3 m terrace
    west: a 30 degree ramp (walkable) and a 50 degree ramp (too steep)
    south: lobby spawn; a crate tagged ws:collide (fallback collider test)
    around: colonnade, benches, lamps, trees, low perimeter wall

Collision uses OMI_physics_body / OMI_physics_shape; spawn points use
OMI_spawn_point. Textures are embedded PNGs for now; KTX2 (KHR_texture_basisu)
and meshopt compression come with tools/pack (build plan M5.3).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from gltfgen import (GLB, Mesh, Xform, box, cylinder, disc, hash01, pack_glb, png_rgb, r,  # noqa: E402
                     ring, sphere, value_noise, wedge, wedge_hull, yaw_quat)

HERE = Path(__file__).resolve().parent
SCENE = HERE / "scene.glb"
MANIFEST = HERE / "space.json"

# Triangle budget from the build plan (about 50k). The generator refuses to
# write a scene outside this range so later edits keep the perf test honest.
TRI_MIN, TRI_MAX = 45_000, 55_000

def texture_paving(size: int = 256) -> bytes:
    """Square paving slabs (4 per side) with grout; one texel row per 2 cm at 2 m/tile."""
    out = bytearray()
    slab = size // 4
    for y in range(size):
        for x in range(size):
            gx, gy = x % slab, y % slab
            grout = gx < 3 or gy < 3
            tone = hash01(x // slab, y // slab, 7) * 0.12
            n = value_noise(x, y, 8, 3, size) * 0.25 + value_noise(x, y, 32, 5, size) * 0.15
            if grout:
                v = 0.30 + n * 0.3
                out += bytes((int(v * 255), int(v * 245), int(v * 230)))
            else:
                v = 0.62 + tone + n - 0.2
                out += bytes((min(255, int(v * 255)), min(255, int(v * 240)), min(255, int(v * 215))))
    return png_rgb(size, size, bytes(out))


def texture_stone(size: int = 256) -> bytes:
    """Light sandstone for walls, pillars and the fountain."""
    out = bytearray()
    for y in range(size):
        for x in range(size):
            n = (value_noise(x, y, 4, 11, size) * 0.15 + value_noise(x, y, 16, 13, size) * 0.25 +
                 value_noise(x, y, 64, 17, size) * 0.2)
            v = 0.55 + n
            out += bytes((min(255, int(v * 255)), min(255, int(v * 232)), min(255, int(v * 200))))
    return png_rgb(size, size, bytes(out))


# ---------------------------------------------------------------------------
# The plaza
# ---------------------------------------------------------------------------

MATERIALS = {
    # name: (base colour RGBA, metallic, roughness, texture name or None, emissive)
    "paving": ((1, 1, 1, 1), 0.0, 0.9, "paving", None),
    "stone": ((1, 1, 1, 1), 0.0, 0.8, "stone", None),
    "wood": ((0.45, 0.30, 0.18, 1), 0.0, 0.7, None, None),
    "bark": ((0.30, 0.22, 0.15, 1), 0.0, 0.95, None, None),
    "foliage": ((0.20, 0.42, 0.16, 1), 0.0, 0.85, None, None),
    "metal": ((0.15, 0.16, 0.17, 1), 0.9, 0.4, None, None),
    "water": ((0.12, 0.35, 0.50, 1), 0.0, 0.08, None, None),
    "glow": ((1.0, 0.92, 0.75, 1), 0.0, 0.5, None, (1.0, 0.85, 0.6)),
    "grass": ((0.28, 0.45, 0.20, 1), 0.0, 1.0, None, None),
}

PLAZA_HALF = 32.0  # paved area is 64 x 64 m
GRASS_HALF = 44.0  # grass border out to 88 x 88 m


class Plaza:
    def __init__(self) -> None:
        self.meshes = {name: Mesh() for name in MATERIALS}
        self.colliders: list[dict] = []  # {"name", "shape", "t", "yaw"}
        self.hulls: list[tuple[str, list]] = []  # convex collider meshes
        self.spawns: list[dict] = []
        self.extra_nodes: list[dict] = []  # separate meshes (ws:collide test)

    # collider helpers -------------------------------------------------------
    def col_box(self, name, center, size, yaw=0.0):
        self.colliders.append({"name": name, "shape": {"type": "box", "box": {"size": [r(s) for s in size]}},
                               "t": center, "yaw": yaw})

    def col_cyl(self, name, base, radius, height):
        c = (base[0], base[1] + height / 2, base[2])
        self.colliders.append({"name": name, "shape": {"type": "cylinder",
                                                       "cylinder": {"radius": r(radius), "height": r(height)}},
                               "t": c, "yaw": 0.0})

    def col_sphere(self, name, center, radius):
        self.colliders.append({"name": name, "shape": {"type": "sphere", "sphere": {"radius": r(radius)}},
                               "t": center, "yaw": 0.0})

    def col_hull(self, name, center, points, yaw=0.0):
        self.hulls.append((name, points))
        self.colliders.append({"name": name, "shape": {"type": "convex", "hull": len(self.hulls) - 1},
                               "t": center, "yaw": yaw})

    # building ---------------------------------------------------------------
    def build(self) -> None:
        M = self.meshes
        # Ground: paved square inside a grass border. Top surface at y = 0.
        box(M["paving"], (0, -0.25, 0), (2 * PLAZA_HALF, 0.5, 2 * PLAZA_HALF), uv_scale=0.5)
        for sx, sz, w, d in ((0, 1, 2 * GRASS_HALF, GRASS_HALF - PLAZA_HALF), (0, -1, 2 * GRASS_HALF,
                                                                                GRASS_HALF - PLAZA_HALF),
                             (1, 0, GRASS_HALF - PLAZA_HALF, 2 * PLAZA_HALF), (-1, 0, GRASS_HALF - PLAZA_HALF,
                                                                               2 * PLAZA_HALF)):
            off = (PLAZA_HALF + GRASS_HALF) / 2
            box(M["grass"], (sx * off, -0.27, sz * off), (w, 0.5, d))
        self.col_box("ground", (0, -0.25, 0), (2 * GRASS_HALF, 0.5, 2 * GRASS_HALF))

        self._perimeter_wall()
        self._fountain()
        self._colonnade()
        self._pavilion()
        self._terrace()
        self._ramps()
        self._benches()
        self._lamps()
        self._trees()
        self._crate()

        self.spawns.append({"name": "lobby", "title": "Lobby", "t": (0, 0, 24), "yaw": 0.0})
        self.spawns.append({"name": "fountain", "title": "Fountain", "t": (0, 0, 7.5), "yaw": 0.0})

    def _perimeter_wall(self):
        # Low wall at the grass edge; gaps in the middle of each side.
        h, t = 0.8, 0.5
        e = GRASS_HALF - t / 2
        seg = GRASS_HALF - 3  # each half-side, leaving a 6 m gap
        for i, (cx, cz, sx, sz) in enumerate((
                (-(3 + seg / 2), e, seg, t), ((3 + seg / 2), e, seg, t),
                (-(3 + seg / 2), -e, seg, t), ((3 + seg / 2), -e, seg, t),
                (e, -(3 + seg / 2), t, seg), (e, (3 + seg / 2), t, seg),
                (-e, -(3 + seg / 2), t, seg), (-e, (3 + seg / 2), t, seg))):
            box(self.meshes["stone"], (cx, h / 2, cz), (sx, h, sz))
            self.col_box(f"wall_{i}", (cx, h / 2, cz), (sx, h, sz))

    def _fountain(self):
        M = self.meshes
        ring(M["stone"], (0, 0, 0), 4.0, 4.6, 0.7, 96)
        self.col_cyl("fountain_rim", (0, 0, 0), 4.6, 0.7)
        disc(M["water"], (0, 0.5, 0), 4.0, 96)
        cylinder(M["stone"], (0, 0, 0), 0.6, 2.2, 48)
        sphere(M["stone"], (0, 2.2, 0), 1.6, 48, 16, y_scale=0.35)  # bowl
        disc(M["water"], (0, 2.62, 0), 1.45, 48)
        cylinder(M["stone"], (0, 2.6, 0), 0.25, 1.0, 32)
        sphere(M["stone"], (0, 3.75, 0), 0.4, 32, 16)
        self.col_cyl("fountain_column", (0, 0.7, 0), 0.6, 1.5)

    def _colonnade(self):
        # 28 pillars on a 20 m circle, with a gap in front of each spawn path.
        M = self.meshes
        n = 28
        for k in range(n):
            if k in (0, n // 2):  # open walkways to the south (lobby) and north
                continue
            a = 2 * math.pi * k / n
            x, z = 20 * math.sin(a), 20 * math.cos(a)
            box(M["stone"], (x, 0.15, z), (1.0, 0.3, 1.0), yaw=math.degrees(a))
            cylinder(M["stone"], (x, 0.3, z), 0.35, 4.4, 32, caps=False)
            box(M["stone"], (x, 4.85, z), (1.0, 0.3, 1.0), yaw=math.degrees(a))
            self.col_cyl(f"pillar_{k}", (x, 0, z), 0.5, 5.0)

    def _pavilion(self):
        M = self.meshes
        cx, cz = 0.0, -14.0
        cylinder(M["stone"], (cx, 0, cz), 5.0, 0.6, 64)
        self.col_cyl("pavilion_plinth", (cx, 0, cz), 5.0, 0.6)
        for k in range(8):
            a = 2 * math.pi * k / 8 + math.pi / 8
            px, pz = cx + 4.2 * math.cos(a), cz + 4.2 * math.sin(a)
            cylinder(M["stone"], (px, 0.6, pz), 0.3, 3.6, 32, caps=False)
            self.col_cyl(f"pavilion_pillar_{k}", (px, 0.6, pz), 0.3, 3.6)
        ring(M["stone"], (cx, 4.2, cz), 4.0, 4.8, 0.5, 64)
        sphere(M["stone"], (cx, 4.7, cz), 4.6, 64, 32, hemi=True, y_scale=0.7)

    def _terrace(self):
        # East: 10 steps of 0.3 m up to a 3 m high terrace, 6 m wide.
        M = self.meshes
        step_h, step_d, width = 0.3, 0.4, 6.0
        x0 = 22.0
        for i in range(10):
            h = step_h * (i + 1)
            cx = x0 + step_d * i + step_d / 2
            box(M["stone"], (cx, h / 2, 0), (step_d, h, width), uv_scale=0.5)
            self.col_box(f"step_{i}", (cx, h / 2, 0), (step_d, h, width))
        tx = x0 + step_d * 10 + 3.0
        box(M["stone"], (tx, 1.5, 0), (6.0, 3.0, 12.0), uv_scale=0.5)
        self.col_box("terrace", (tx, 1.5, 0), (6.0, 3.0, 12.0))
        # metal railings along the terrace's open sides
        for z in (-6.0, 6.0):
            box(M["metal"], (tx, 3.5, z), (6.0, 0.06, 0.06))
            for k in range(7):
                cylinder(M["metal"], (tx - 3 + k, 3.0, z), 0.03, 0.5, 8, caps=False)
            self.col_box(f"rail_{z:+.0f}", (tx, 3.5, z), (6.0, 1.0, 0.1))

    def _ramps(self):
        # West: a 30 degree ramp (walkable, max slope is 45) and a 50 degree
        # ramp (must not be climbable). Both 2 m high, 3 m wide, rising to -Z.
        M = self.meshes
        for name, deg, x in (("ramp_30", 30.0, -24.0), ("ramp_50", 50.0, -28.0)):
            h = 2.0
            length = h / math.tan(math.radians(deg))
            wedge(M["stone"], (x, 0, 4.0), 3.0, length, h)
            self.col_hull(name, (x, 0, 4.0), wedge_hull(3.0, length, h))
            # landing block behind each ramp so the top is a place to stand
            box(M["stone"], (x, h / 2, 4.0 - length / 2 - 1.5), (3.0, h, 3.0))
            self.col_box(f"{name}_landing", (x, h / 2, 4.0 - length / 2 - 1.5), (3.0, h, 3.0))

    def _benches(self):
        M = self.meshes
        n = 12
        for k in range(n):
            a = 2 * math.pi * (k + 0.5) / n
            x, z = 9.0 * math.sin(a), 9.0 * math.cos(a)
            yaw = math.degrees(a)
            xf = Xform((x, 0, z), yaw)
            box(M["wood"], xf.p((0, 0.45, 0)), (1.8, 0.08, 0.45), yaw)
            box(M["wood"], xf.p((0, 0.75, 0.22)), (1.8, 0.4, 0.06), yaw)
            for lx in (-0.8, 0.8):
                for lz in (-0.18, 0.18):
                    box(M["metal"], xf.p((lx, 0.21, lz)), (0.06, 0.42, 0.06), yaw)
            self.col_box(f"bench_{k}", xf.p((0, 0.45, 0.02)), (1.8, 0.9, 0.5), yaw)

    def _lamps(self):
        M = self.meshes
        spots = [(x, z) for x in (-26, -13, 13, 26) for z in (-26, -13, 13, 26)]
        spots += [(-3, 20), (3, 20), (-3, -22), (3, -22)]
        for i, (x, z) in enumerate(spots):
            cylinder(M["metal"], (x, 0, z), 0.08, 3.6, 16)
            cylinder(M["metal"], (x, 0, z), 0.2, 0.3, 16)
            sphere(M["glow"], (x, 3.85, z), 0.28, 16, 8)
            self.col_cyl(f"lamp_{i}", (x, 0, z), 0.2, 4.0)

    def _trees(self):
        M = self.meshes
        spots = []
        for k in range(18):  # inner ring of trees on the paving
            a = 2 * math.pi * (k + 0.5) / 18
            spots.append((28.5 * math.sin(a), 28.5 * math.cos(a), 1.0 + 0.3 * hash01(k, 0, 23)))
        for k in range(30):  # outer ring on the grass
            a = 2 * math.pi * k / 30
            rr = 38 + 3 * hash01(k, 1, 29)
            spots.append((rr * math.sin(a), rr * math.cos(a), 1.2 + 0.4 * hash01(k, 2, 31)))
        for i, (x, z, s) in enumerate(spots):
            if 18 <= i and abs(x) < 6:  # keep the north/south gaps clear
                x += 8 if x >= 0 else -8
            cylinder(M["bark"], (x, 0, z), 0.18 * s, 2.4 * s, 12, caps=False)
            sphere(M["foliage"], (x, 3.2 * s, z), 1.5 * s, 20, 12, y_scale=1.15)
            sphere(M["foliage"], (x + 0.6 * s, 2.6 * s, z + 0.3 * s), 1.0 * s, 12, 8)
            self.col_cyl(f"tree_{i}", (x, 0, z), 0.25 * s, 2.4 * s)

    def _crate(self):
        # A crate with no OMI collider, only extras {"ws:collide": true}:
        # the client must give it a trimesh collider (build plan M1.3).
        m = Mesh()
        box(m, (0, 0, 0), (1.0, 1.0, 1.0))
        self.extra_nodes.append({"name": "crate_ws_collide", "mesh": m, "material": "wood",
                                 "t": (5.0, 0.5, 18.0), "extras": {"ws:collide": True}})


# ---------------------------------------------------------------------------
# glTF writer
# ---------------------------------------------------------------------------


def build_gltf(p: Plaza) -> bytes:
    g = GLB()
    images, textures = [], []
    tex_index = {}
    for name, png in (("paving", texture_paving()), ("stone", texture_stone())):
        images.append({"name": name, "bufferView": g.image(png), "mimeType": "image/png"})
        textures.append({"sampler": 0, "source": len(images) - 1})
        tex_index[name] = len(textures) - 1

    materials, mat_index = [], {}
    for name, (color, metal, rough, tex, emissive) in MATERIALS.items():
        pbr = {"baseColorFactor": list(color), "metallicFactor": metal, "roughnessFactor": rough}
        if tex:
            pbr["baseColorTexture"] = {"index": tex_index[tex]}
        m = {"name": name, "pbrMetallicRoughness": pbr}
        if emissive:
            m["emissiveFactor"] = list(emissive)
        materials.append(m)
        mat_index[name] = len(materials) - 1

    meshes, nodes = [], []
    scene_children = []

    def add_mesh(name, mesh: Mesh, material: str | None) -> int:
        attrs = {"POSITION": g.accessor_vec(mesh.pos, "VEC3", minmax=True)}
        prim = {"attributes": attrs}
        if material is not None:  # collider hulls only need positions
            attrs["NORMAL"] = g.accessor_vec(mesh.nrm, "VEC3")
            if MATERIALS[material][3]:  # UVs only where a texture uses them
                attrs["TEXCOORD_0"] = g.accessor_vec(mesh.uv, "VEC2")
            prim["material"] = mat_index[material]
        prim["indices"] = g.accessor_idx(mesh.idx)
        meshes.append({"name": name, "primitives": [prim]})
        return len(meshes) - 1

    def add_node(node: dict) -> int:
        nodes.append(node)
        return len(nodes) - 1

    # Visual geometry: one mesh per material keeps draw calls to ~10.
    visual = []
    for name, mesh in p.meshes.items():
        if mesh.triangles:
            visual.append(add_node({"name": f"visual_{name}", "mesh": add_mesh(name, mesh, name)}))
    scene_children.append(add_node({"name": "Visual", "children": visual}))

    for extra in p.extra_nodes:
        scene_children.append(add_node({
            "name": extra["name"], "mesh": add_mesh(extra["name"], extra["mesh"], extra["material"]),
            "translation": [r(v) for v in extra["t"]], "extras": extra["extras"]}))

    # Collision: one static body with a child node per shape.
    shapes = []
    hull_meshes = []
    for name, pts in p.hulls:
        # Only POSITION matters for a convex shape (importers take the hull
        # of the points); the triangles keep the mesh valid glTF.
        hm = Mesh()
        for q in pts:
            hm.vert(q, (0, 1, 0), (0, 0))
        hm.idx = [0, 1, 4, 1, 5, 4, 0, 2, 1, 1, 2, 3, 2, 4, 5, 2, 5, 3, 0, 4, 2, 1, 3, 5]
        hull_meshes.append(add_mesh(f"{name}_hull", hm, None))

    col_children = []
    for c in p.colliders:
        shape = dict(c["shape"])
        if shape["type"] == "convex":
            shape = {"type": "convex", "convex": {"mesh": hull_meshes[shape.pop("hull")]}}
        shapes.append(shape)
        node = {"name": f"col_{c['name']}", "translation": [r(v) for v in c["t"]],
                "extensions": {"OMI_physics_body": {"collider": {"shape": len(shapes) - 1}}}}
        if c["yaw"]:
            node["rotation"] = yaw_quat(c["yaw"])
        col_children.append(add_node(node))
    scene_children.append(add_node({
        "name": "Colliders", "children": col_children,
        "extensions": {"OMI_physics_body": {"motion": {"type": "static"}}}}))

    for s in p.spawns:
        scene_children.append(add_node({
            "name": s["name"], "translation": [r(v) for v in s["t"]], "rotation": yaw_quat(s["yaw"]),
            "extensions": {"OMI_spawn_point": {"title": s["title"]}}}))

    while len(g.bin) % 4:
        g.bin += b"\x00"

    doc = {
        "asset": {"version": "2.0", "generator": "webspace samples/plaza/generate.py"},
        "extensionsUsed": ["OMI_physics_body", "OMI_physics_shape", "OMI_spawn_point"],
        "extensions": {"OMI_physics_shape": {"shapes": shapes}},
        "scene": 0,
        "scenes": [{"name": "plaza", "nodes": scene_children}],
        "nodes": nodes,
        "meshes": meshes,
        "materials": materials,
        "textures": textures,
        "images": images,
        "samplers": [{"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}],
        "accessors": g.accessors,
        "bufferViews": g.views,
        "buffers": [{"byteLength": len(g.bin)}],
    }
    return pack_glb(doc, g.bin)


def manifest(scene: bytes) -> str:
    m = {
        "format": "webspace/1",
        "title": "Plaza",
        "description": "Sample space: a paved square with a fountain, stairs, ramps and a pavilion",
        "scene": {"url": "scene.glb", "sha256": hashlib.sha256(scene).hexdigest(), "bytes": len(scene)},
        "spawn": "lobby",
        "environment": {"gravity": -9.81},
    }
    return json.dumps(m, indent=2) + "\n"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--check", action="store_true", help="fail if the committed space.json does not match")
    args = ap.parse_args()

    plaza = Plaza()
    plaza.build()
    tris = sum(m.triangles for m in plaza.meshes.values()) + sum(e["mesh"].triangles for e in plaza.extra_nodes)
    if not TRI_MIN <= tris <= TRI_MAX:
        print(f"plaza: {tris} triangles, outside the {TRI_MIN}-{TRI_MAX} budget", file=sys.stderr)
        return 1
    glb = build_gltf(plaza)
    text = manifest(glb)

    SCENE.write_bytes(glb)
    if args.check:
        if not MANIFEST.exists() or MANIFEST.read_text(encoding="utf-8") != text:
            print("plaza: space.json is stale; run samples/plaza/generate.py and commit it", file=sys.stderr)
            return 1
    else:
        MANIFEST.write_text(text, encoding="utf-8", newline="\n")
    print(f"plaza: {tris} triangles, {len(plaza.colliders)} colliders, {len(glb)} bytes, "
          f"sha256 {hashlib.sha256(glb).hexdigest()[:12]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
