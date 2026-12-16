"""Shared scaffolding for sample-space generators (samples/<name>/generate.py).

A generator subclasses SpaceScene, fills meshes (one per material, to keep
draw calls low), colliders, spawn points and portals in build(), and calls
run(). Output is byte-identical on every OS (floats go through r()), so the
committed space.json can carry the scene's sha256.

    class Gallery(SpaceScene):
        def build(self): ...

    sys.exit(run(Gallery(...), HERE, manifest_fields, tri_range=(5_000, 20_000)))
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

from gltfgen import GLB, Mesh, pack_glb, r, yaw_quat

# name: (base colour RGBA, metallic, roughness, texture name or None, emissive RGB or None)
Material = tuple


class SpaceScene:
    """Everything a sample space is made of, written out by to_glb()."""

    def __init__(self, name: str, materials: dict[str, Material], textures: dict[str, bytes] | None = None) -> None:
        self.name = name
        self.materials = materials
        self.textures = textures or {}  # texture name -> PNG bytes
        self.meshes = {m: Mesh() for m in materials}
        self.colliders: list[dict] = []  # {"name", "shape", "t", "yaw"}
        self.hulls: list[tuple[str, list]] = []  # convex collider point sets
        self.spawns: list[dict] = []  # {"name", "title", "t", "yaw"}
        self.links: list[dict] = []  # {"name", "uri", "t", "yaw", "title"?, "size"?}
        self.extra_nodes: list[dict] = []  # {"name", "mesh", "material", "t", "extras"}

    def build(self) -> None:
        raise NotImplementedError

    @property
    def triangles(self) -> int:
        return sum(m.triangles for m in self.meshes.values()) + sum(e["mesh"].triangles for e in self.extra_nodes)

    # colliders --------------------------------------------------------------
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

    # people and links -------------------------------------------------------
    def spawn(self, name: str, title: str, t, yaw: float = 0.0) -> None:
        """A spawn point; yaw 0 looks towards -Z."""
        self.spawns.append({"name": name, "title": title, "t": t, "yaw": yaw})

    def link(self, name: str, uri: str, t, yaw: float = 0.0, title: str = "", size=None) -> None:
        """An OMI_link portal standing on t. Its front (+Z after yaw) is where
        people come back out, so face it towards the room."""
        self.links.append({"name": name, "uri": uri, "t": t, "yaw": yaw, "title": title, "size": size})

    # writer -----------------------------------------------------------------
    def to_glb(self, generator: str) -> bytes:
        g = GLB()
        images, textures, tex_index = [], [], {}
        for name, png in self.textures.items():
            images.append({"name": name, "bufferView": g.image(png), "mimeType": "image/png"})
            textures.append({"sampler": 0, "source": len(images) - 1})
            tex_index[name] = len(textures) - 1

        materials, mat_index = [], {}
        for name, (color, metal, rough, tex, emissive) in self.materials.items():
            pbr = {"baseColorFactor": list(color), "metallicFactor": metal, "roughnessFactor": rough}
            if tex:
                pbr["baseColorTexture"] = {"index": tex_index[tex]}
            m = {"name": name, "pbrMetallicRoughness": pbr}
            if emissive:
                m["emissiveFactor"] = list(emissive)
            materials.append(m)
            mat_index[name] = len(materials) - 1

        meshes, nodes, roots = [], [], []

        def add_mesh(name, mesh: Mesh, material: str | None) -> int:
            attrs = {"POSITION": g.accessor_vec(mesh.pos, "VEC3", minmax=True)}
            prim = {"attributes": attrs}
            if material is not None:  # collider hulls only need positions
                attrs["NORMAL"] = g.accessor_vec(mesh.nrm, "VEC3")
                if self.materials[material][3]:  # UVs only where a texture uses them
                    attrs["TEXCOORD_0"] = g.accessor_vec(mesh.uv, "VEC2")
                prim["material"] = mat_index[material]
            prim["indices"] = g.accessor_idx(mesh.idx)
            meshes.append({"name": name, "primitives": [prim]})
            return len(meshes) - 1

        def add_node(node: dict) -> int:
            nodes.append(node)
            return len(nodes) - 1

        visual = [add_node({"name": f"visual_{name}", "mesh": add_mesh(name, mesh, name)})
                  for name, mesh in self.meshes.items() if mesh.triangles]
        roots.append(add_node({"name": "Visual", "children": visual}))

        for extra in self.extra_nodes:
            roots.append(add_node({
                "name": extra["name"], "mesh": add_mesh(extra["name"], extra["mesh"], extra["material"]),
                "translation": [r(v) for v in extra["t"]], "extras": extra["extras"]}))

        # Collision: one static body with a child node per shape.
        hull_meshes = []
        for name, pts in self.hulls:
            # Only POSITION matters for a convex shape; the triangles keep the
            # mesh valid glTF (6-point wedge hulls from gltfgen.wedge_hull).
            hm = Mesh()
            for q in pts:
                hm.vert(q, (0, 1, 0), (0, 0))
            hm.idx = [0, 1, 4, 1, 5, 4, 0, 2, 1, 1, 2, 3, 2, 4, 5, 2, 5, 3, 0, 4, 2, 1, 3, 5]
            hull_meshes.append(add_mesh(f"{name}_hull", hm, None))
        shapes, col_children = [], []
        for c in self.colliders:
            shape = dict(c["shape"])
            if shape["type"] == "convex":
                shape = {"type": "convex", "convex": {"mesh": hull_meshes[shape.pop("hull")]}}
            shapes.append(shape)
            node = {"name": f"col_{c['name']}", "translation": [r(v) for v in c["t"]],
                    "extensions": {"OMI_physics_body": {"collider": {"shape": len(shapes) - 1}}}}
            if c["yaw"]:
                node["rotation"] = yaw_quat(c["yaw"])
            col_children.append(add_node(node))
        roots.append(add_node({"name": "Colliders", "children": col_children,
                               "extensions": {"OMI_physics_body": {"motion": {"type": "static"}}}}))

        for s in self.spawns:
            roots.append(add_node({
                "name": s["name"], "translation": [r(v) for v in s["t"]], "rotation": yaw_quat(s["yaw"]),
                "extensions": {"OMI_spawn_point": {"title": s["title"]}}}))

        for ln in self.links:
            node = {"name": ln["name"], "translation": [r(v) for v in ln["t"]],
                    "extensions": {"OMI_link": {"uri": ln["uri"]}}}
            if ln["yaw"]:
                node["rotation"] = yaw_quat(ln["yaw"])
            extras = {}
            if ln["title"]:
                extras["ws:title"] = ln["title"]
            if ln["size"]:
                extras["ws:portal_size"] = [r(v) for v in ln["size"]]
            if extras:
                node["extras"] = extras
            roots.append(add_node(node))

        used = ["OMI_physics_body", "OMI_physics_shape", "OMI_spawn_point"]
        if self.links:
            used.append("OMI_link")
        doc = {
            "asset": {"version": "2.0", "generator": generator},
            "extensionsUsed": used,
            "extensions": {"OMI_physics_shape": {"shapes": shapes}},
            "scene": 0,
            "scenes": [{"name": self.name, "nodes": roots}],
            "nodes": nodes,
            "meshes": meshes,
            "materials": materials,
        }
        if textures:
            doc["textures"] = textures
            doc["images"] = images
            doc["samplers"] = [{"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}]
        doc["accessors"] = g.accessors
        doc["bufferViews"] = g.views
        doc["buffers"] = [{"byteLength": len(g.bin) + (-len(g.bin) % 4)}]
        return pack_glb(doc, g.bin)


def run(scene: SpaceScene, folder: Path, manifest: dict, tri_range: tuple[int, int], doc: str = "") -> int:
    """Command line for a generator: builds the scene, checks the triangle
    budget, writes scene.glb and space.json (or, with --check, fails if the
    committed space.json is stale). `manifest` is everything but "scene"."""
    ap = argparse.ArgumentParser(description=(doc or "Generate a sample space").splitlines()[0])
    ap.add_argument("--check", action="store_true", help="fail if the committed space.json does not match")
    args = ap.parse_args()

    scene.build()
    tris = scene.triangles
    if not tri_range[0] <= tris <= tri_range[1]:
        print(f"{scene.name}: {tris} triangles, outside the {tri_range[0]}-{tri_range[1]} budget", file=sys.stderr)
        return 1
    glb = scene.to_glb(f"webspace samples/{folder.name}/generate.py")
    m = {"format": "webspace/1"}
    m.update({k: v for k, v in manifest.items() if k in ("title", "description")})
    m["scene"] = {"url": "scene.glb", "sha256": hashlib.sha256(glb).hexdigest(), "bytes": len(glb)}
    m.update({k: v for k, v in manifest.items() if k not in m})
    text = json.dumps(m, indent=2) + "\n"

    (folder / "scene.glb").write_bytes(glb)
    target = folder / "space.json"
    if args.check:
        if not target.exists() or target.read_text(encoding="utf-8") != text:
            print(f"{scene.name}: space.json is stale; run samples/{folder.name}/generate.py and commit it",
                  file=sys.stderr)
            return 1
    else:
        target.write_text(text, encoding="utf-8", newline="\n")
    print(f"{scene.name}: {tris} triangles, {len(scene.colliders)} colliders, {len(scene.links)} portals, "
          f"{len(glb)} bytes, sha256 {hashlib.sha256(glb).hexdigest()[:12]}")
    return 0
