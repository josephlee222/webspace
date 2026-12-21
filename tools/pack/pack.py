#!/usr/bin/env python3
"""Pack a space folder for delivery (plan M5.3).

    python tools/pack/pack.py SPACE_DIR OUT_DIR [--gltfpack PATH] [--texture-quality N]

Every .glb the manifest names (scene, scene_desktop, chunks) goes through
gltfpack: meshopt-compressed geometry (EXT_meshopt_compression +
KHR_mesh_quantization, positions kept as floats so node transforms do not
change) and KTX2/BasisU textures. The client decodes the geometry in core
(webspace::core::glb_decompress) and Godot transcodes KTX2 to the GPU's
native format, so a packed space is smaller on the wire, on disk and in VRAM.

gltfpack does not know the OMI extensions and drops them, together with
meshes that only a physics shape uses. The packer keeps them:

  * before packing, every node that carries extensions gets a unique name if
    it has none (gltfpack -kn keeps named nodes), and each mesh used by a
    convex or trimesh shape gets a placeholder node so it survives;
  * after packing, node extensions are put back by node name, the shapes are
    pointed at the new mesh indices, the placeholders and temporary names are
    removed, and the root extensions and extensionsUsed are restored.

Sky images (environment.skybox.image and the six skybox.cubemap faces) in
PNG or JPEG become KTX2 (UASTC, with mipmaps) through the same gltfpack:
each is wrapped in a one-triangle glTF, packed, and its texture taken out
(v0.2 M8.4). environment.sky, which v0.1 apps read, is left as it is.

Everything else in the folder is copied as is, and space.json gets the new
sha256 and byte counts. Standard library only. build.py fetches the pinned
gltfpack (see VERSIONS.md); pass --gltfpack to use another binary.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path, PurePosixPath

GLB_MAGIC = 0x46546C67
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942

HULL_PREFIX = "__ws_hull_"
TEMP_NAME_PREFIX = "__ws_node_"
TEMP_MATERIAL_PREFIX = "__ws_material_"
# Texture slots a material may borrow while gltfpack runs, so the vertex
# streams WS_material names (TEXCOORD_n) are kept; given back afterwards.
STAND_IN_SLOTS = ("occlusionTexture", "emissiveTexture")
# Extensions gltfpack writes itself; anything else in extensionsUsed came
# from the source and is restored.
GLTFPACK_EXTENSIONS = {
    "EXT_meshopt_compression",
    "KHR_meshopt_compression",
    "KHR_mesh_quantization",
    "KHR_texture_transform",
    "KHR_texture_basisu",
    "EXT_mesh_gpu_instancing",
    "EXT_texture_webp",
}
# Files that belong to the authoring side of a sample, not the served space
# (and any Python next to a generator: a sample's helper modules).
SKIP = {"__pycache__", "generate.py", "README.md"}
SKIP_SUFFIXES = (".py", ".pyc")


class PackError(Exception):
    pass


# --- GLB I/O ------------------------------------------------------------------


def read_glb(path: Path) -> tuple[dict, bytes]:
    data = path.read_bytes()
    if len(data) < 20 or struct.unpack_from("<I", data, 0)[0] != GLB_MAGIC:
        raise PackError(f"{path}: not a binary glTF file")
    json_len, json_type = struct.unpack_from("<II", data, 12)
    if json_type != CHUNK_JSON:
        raise PackError(f"{path}: first chunk is not JSON")
    doc = json.loads(data[20 : 20 + json_len])
    binary = b""
    at = 20 + json_len
    if at + 8 <= len(data):
        bin_len, bin_type = struct.unpack_from("<II", data, at)
        if bin_type == CHUNK_BIN:
            binary = data[at + 8 : at + 8 + bin_len]
    return doc, binary


def write_glb(path: Path, doc: dict, binary: bytes) -> None:
    js = json.dumps(doc, separators=(",", ":"), ensure_ascii=False).encode()
    js += b" " * (-len(js) % 4)
    out = bytearray()
    total = 12 + 8 + len(js) + (8 + len(binary) + (-len(binary) % 4) if binary else 0)
    out += struct.pack("<III", GLB_MAGIC, 2, total)
    out += struct.pack("<II", len(js), CHUNK_JSON) + js
    if binary:
        pad = -len(binary) % 4
        out += struct.pack("<II", len(binary) + pad, CHUNK_BIN) + binary + b"\0" * pad
    path.write_bytes(bytes(out))


# --- extension bookkeeping ----------------------------------------------------


def shape_meshes(doc: dict) -> list[tuple[dict, int]]:
    """(shape body, mesh index) for every OMI_physics_shape that names a mesh."""
    out = []
    shapes = doc.get("extensions", {}).get("OMI_physics_shape", {}).get("shapes", [])
    for shape in shapes:
        body = shape.get(shape.get("type", ""), {})
        if isinstance(body, dict) and isinstance(body.get("mesh"), int):
            out.append((body, body["mesh"]))
    return out


def prepare(doc: dict) -> dict:
    """Mutates doc for gltfpack; returns what restore() needs."""
    nodes = doc.setdefault("nodes", [])
    names = [n.get("name") for n in nodes]
    saved: dict[str, dict] = {}
    temp_names: set[str] = set()
    for i, node in enumerate(nodes):
        if not node.get("extensions"):
            continue
        name = node.get("name")
        if not name:
            name = f"{TEMP_NAME_PREFIX}{i}"
            node["name"] = name
            temp_names.add(name)
        elif names.count(name) > 1:
            raise PackError(f"node name {name!r} is used {names.count(name)} times; nodes with extensions need unique names")
        saved[name] = node["extensions"]
        del node["extensions"]

    if not doc.get("scenes"):
        raise PackError("glTF has no scene")
    scene = doc["scenes"][doc.get("scene", 0)]
    hulls = sorted({mesh for _, mesh in shape_meshes(doc)})
    for mesh in hulls:
        if mesh >= len(doc.get("meshes", [])):
            raise PackError(f"physics shape names mesh {mesh}, which does not exist")
        nodes.append({"name": f"{HULL_PREFIX}{mesh}", "mesh": mesh})
        scene.setdefault("nodes", []).append(len(nodes) - 1)

    materials = keep_material_streams(doc)

    root_ext = doc.pop("extensions", {})
    used = [e for e in doc.get("extensionsUsed", []) if e not in GLTFPACK_EXTENSIONS]
    required = [e for e in doc.get("extensionsRequired", []) if e not in GLTFPACK_EXTENSIONS]
    for key in ("extensionsUsed", "extensionsRequired"):
        doc[key] = [e for e in doc.get(key, []) if e in GLTFPACK_EXTENSIONS]
        if not doc[key]:
            del doc[key]
    return {"nodes": saved, "temp_names": temp_names, "root": root_ext, "used": used, "required": required,
            "materials": materials}


def material_streams(ext: dict) -> list[int]:
    """The TEXCOORD sets a material's WS_material reads (water flow and
    shore, neon strength, baked light), in order."""
    ws = ext.get("WS_material")
    sets = set()
    if isinstance(ws, dict):
        for v in ws.values():
            if isinstance(v, str) and v.startswith("TEXCOORD_") and v[9:].isdigit():
                sets.add(int(v[9:]))
    return sorted(sets)


def keep_material_streams(doc: dict) -> dict:
    """gltfpack keeps no material extension it does not know, and drops
    texture coordinates that no texture reads: the app's WS_material
    shaders (water, neon, baked light) would lose both. Each such material
    is saved by name, and each stream it names borrows a free texture slot
    pointing at an existing texture until restore() gives it back."""
    out: dict[str, dict] = {}
    names = [m.get("name") for m in doc.get("materials", [])]
    for i, mat in enumerate(doc.get("materials", [])):
        ext = mat.get("extensions")
        if not ext:
            continue
        name = mat.get("name")
        if not name:
            name = mat["name"] = f"{TEMP_MATERIAL_PREFIX}{i}"
        elif names.count(name) > 1:
            raise PackError(f"material name {name!r} is used {names.count(name)} times; materials with extensions "
                            "need unique names")
        borrowed = []
        streams = material_streams(ext)
        free = [slot for slot in STAND_IN_SLOTS if slot not in mat]
        if streams and not doc.get("textures"):
            print(f"warning: material {name!r} reads {streams} but the file has no texture to keep them with; "
                  "gltfpack drops them", file=sys.stderr)
            streams = []
        if len(streams) > len(free):
            raise PackError(f"material {name!r} reads {len(streams)} vertex streams; at most {len(free)} can be kept")
        for slot, tex_coord in zip(free, streams):
            mat[slot] = {"index": 0, "texCoord": tex_coord}
            borrowed.append(slot)
        # Which primitives carry each stream now: a material can be shared
        # by meshes that have a stream and meshes that never had it (a lit
        # voxel layer and an unlit prop share voxel_voxel; the shader reads
        # 0 where it is missing), and only a stream that was there can go.
        prims = [p for mesh in doc.get("meshes", []) for p in mesh.get("primitives", []) if p.get("material") == i]
        had = {n: [f"TEXCOORD_{n}" in p.get("attributes", {}) for p in prims] for n in streams}
        out[name] = {"extensions": ext, "borrowed": borrowed, "streams": streams,
                     "some": [n for n in streams if any(had[n])],
                     "every": [n for n in streams if prims and all(had[n])],
                     "temp": name.startswith(TEMP_MATERIAL_PREFIX)}
        del mat["extensions"]
    return out


def restore_materials(doc: dict, saved: dict[str, dict]) -> None:
    by_name = {m.get("name"): (i, m) for i, m in enumerate(doc.get("materials", []))}
    for name, keep in saved.items():
        if name not in by_name:
            continue  # no mesh used it, so gltfpack left it out
        i, mat = by_name[name]
        for slot in keep["borrowed"]:
            mat.pop(slot, None)
        mat.setdefault("extensions", {}).update(keep["extensions"])
        if keep["temp"]:
            del mat["name"]
        prims = [p for mesh in doc.get("meshes", []) for p in mesh.get("primitives", []) if p.get("material") == i]
        for n in keep.get("streams", []):
            has = [f"TEXCOORD_{n}" in p.get("attributes", {}) for p in prims]
            # Every primitive had it before: every one still must. Some did:
            # gltfpack must not have dropped it from all of them.
            if prims and ((n in keep.get("every", keep["streams"]) and not all(has))
                          or (n in keep.get("some", keep["streams"]) and not any(has))):
                raise PackError(f"gltfpack dropped TEXCOORD_{n} of material {name!r}")


def remove_nodes(doc: dict, drop: set[int]) -> None:
    """Deletes nodes and renumbers every node reference in core glTF."""
    if not drop:
        return
    remap, k = {}, 0
    for i in range(len(doc["nodes"])):
        if i not in drop:
            remap[i] = k
            k += 1
    doc["nodes"] = [n for i, n in enumerate(doc["nodes"]) if i not in drop]
    for node in doc["nodes"]:
        if "children" in node:
            node["children"] = [remap[c] for c in node["children"] if c in remap]
            if not node["children"]:
                del node["children"]
    for scene in doc.get("scenes", []):
        scene["nodes"] = [remap[n] for n in scene.get("nodes", []) if n in remap]
    for skin in doc.get("skins", []):
        skin["joints"] = [remap[j] for j in skin["joints"]]
        if "skeleton" in skin:
            skin["skeleton"] = remap[skin["skeleton"]]
    for anim in doc.get("animations", []):
        for ch in anim.get("channels", []):
            target = ch.get("target", {})
            if "node" in target:
                target["node"] = remap[target["node"]]


def restore(doc: dict, saved: dict) -> None:
    by_name = {n.get("name"): i for i, n in enumerate(doc.get("nodes", []))}

    for name, ext in saved["nodes"].items():
        i = by_name.get(name)
        if i is None:
            raise PackError(f"gltfpack dropped node {name!r}")
        doc["nodes"][i].setdefault("extensions", {}).update(ext)

    restore_materials(doc, saved["materials"])
    root = saved["root"]
    if root:
        doc.setdefault("extensions", {}).update(root)
    drop = set()
    for body, mesh in shape_meshes(doc):
        i = by_name.get(f"{HULL_PREFIX}{mesh}")
        if i is None or "mesh" not in doc["nodes"][i]:
            raise PackError(f"gltfpack dropped the physics mesh {mesh}")
        body["mesh"] = doc["nodes"][i]["mesh"]
    for name, i in by_name.items():
        if name and name.startswith(HULL_PREFIX):
            drop.add(i)
        elif name in saved["temp_names"]:
            del doc["nodes"][i]["name"]
    remove_nodes(doc, drop)

    for key, extra in (("extensionsUsed", saved["used"]), ("extensionsRequired", saved["required"])):
        have = doc.get(key, [])
        merged = have + [e for e in extra if e not in have]
        if merged:
            doc[key] = merged


# --- packing ------------------------------------------------------------------


def pack_glb(src: Path, dst: Path, gltfpack: str, texture_quality: int) -> None:
    doc, binary = read_glb(src)
    saved = prepare(doc)
    with tempfile.TemporaryDirectory() as tmp:
        pre, post = Path(tmp) / "in.glb", Path(tmp) / "out.glb"
        write_glb(pre, doc, binary)
        # -kn/-km/-ke keep names, materials and extras (ws:* hints);
        # -vpf keeps float positions so no dequantisation transform is
        # added to nodes (colliders and spawns line up exactly); -vtf keeps
        # texture coordinates as floats, so the streams the app's shaders
        # read (flow, shore, neon, baked light) arrive exactly as written
        # (on the samples it is also a little smaller than 12-bit ones).
        cmd = [gltfpack, "-i", str(pre), "-o", str(post), "-c", "-tc", "-tq", str(texture_quality),
               "-kn", "-km", "-ke", "-vpf", "-vtf"]
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0 or not post.exists():
            raise PackError(f"gltfpack failed on {src}:\n{res.stdout}{res.stderr}")
        doc, binary = read_glb(post)
    restore(doc, saved)
    write_glb(dst, doc, binary)


IMAGE_SUFFIXES = (".png", ".jpg", ".jpeg")


def _image_glb(image: bytes, mime: str) -> tuple[dict, bytes]:
    """A one-triangle glTF whose material uses `image`, so gltfpack keeps it."""
    pos = struct.pack("<9f", 0, 0, 0, 1, 0, 0, 0, 1, 0)
    uv = struct.pack("<6f", 0, 0, 1, 0, 0, 1)
    pad = (-len(image)) % 4
    binary = pos + uv + image + b"\0" * pad
    doc = {
        "asset": {"version": "2.0"},
        "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0, "name": "sky"}],
        "meshes": [{"primitives": [{"attributes": {"POSITION": 0, "TEXCOORD_0": 1}, "material": 0}]}],
        "materials": [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}}],
        "textures": [{"source": 0}],
        "images": [{"bufferView": 2, "mimeType": mime}],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 0]},
            {"bufferView": 1, "componentType": 5126, "count": 3, "type": "VEC2"},
        ],
        "bufferViews": [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(pos)},
            {"buffer": 0, "byteOffset": len(pos), "byteLength": len(uv)},
            {"buffer": 0, "byteOffset": len(pos) + len(uv), "byteLength": len(image)},
        ],
        "buffers": [{"byteLength": len(binary)}],
    }
    return doc, binary


def pack_image(src: Path, dst: Path, gltfpack: str) -> None:
    """A PNG or JPEG sky image as KTX2 (UASTC, mipmaps), through gltfpack."""
    mime = "image/png" if src.suffix.lower() == ".png" else "image/jpeg"
    doc, binary = _image_glb(src.read_bytes(), mime)
    with tempfile.TemporaryDirectory() as tmp:
        pre, post = Path(tmp) / "in.glb", Path(tmp) / "out.glb"
        write_glb(pre, doc, binary)
        res = subprocess.run([gltfpack, "-i", str(pre), "-o", str(post), "-tc", "-tu"], capture_output=True, text=True)
        if res.returncode != 0 or not post.exists():
            raise PackError(f"gltfpack failed on {src}:\n{res.stdout}{res.stderr}")
        out_doc, out_bin = read_glb(post)
    images = [im for im in out_doc.get("images", []) if im.get("mimeType") == "image/ktx2"]
    if len(images) != 1:
        raise PackError(f"{src}: gltfpack did not make a KTX2 image")
    view = out_doc["bufferViews"][images[0]["bufferView"]]
    start = view.get("byteOffset", 0)
    dst.write_bytes(out_bin[start : start + view["byteLength"]])


def sky_images(manifest: dict) -> list[tuple[list, object]]:
    """(container, key) of every local PNG or JPEG sky image in the skybox, so
    the packer can rewrite it in place."""
    box = manifest.get("environment", {}).get("skybox")
    if not isinstance(box, dict):
        return []
    found = []
    if isinstance(box.get("image"), str):
        found.append((box, "image"))
    faces = box.get("cubemap")
    if isinstance(faces, list):
        found += [(faces, i) for i, f in enumerate(faces) if isinstance(f, str)]
    return [(c, k) for c, k in found
            if "://" not in c[k] and c[k].split("?", 1)[0].lower().endswith(IMAGE_SUFFIXES)]


def manifest_glbs(manifest: dict) -> list[dict]:
    """The asset entries ({url, sha256, bytes}) that point at local .glb files."""
    entries = []
    for key in ("scene", "scene_desktop"):
        if isinstance(manifest.get(key), dict):
            entries.append(manifest[key])
    entries += [c for c in manifest.get("chunks", []) if isinstance(c, dict)]
    return [e for e in entries if isinstance(e.get("url"), str) and e["url"].lower().endswith(".glb")
            and "://" not in e["url"]]


def pack_space(space: Path, out: Path, gltfpack: str, texture_quality: int = 8) -> list[tuple[str, int, int]]:
    """Packs space/ into out/; returns (url, bytes before, bytes after)."""
    manifest_path = space / "space.json"
    if not manifest_path.is_file():
        raise PackError(f"{space}: no space.json")
    if out.resolve() == space.resolve():
        raise PackError("output folder must differ from the space folder")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))

    if out.exists():
        shutil.rmtree(out)
    shutil.copytree(space, out, ignore=lambda _d, names: [n for n in names if n in SKIP or n.endswith(SKIP_SUFFIXES)])

    report = []
    for entry in manifest_glbs(manifest):
        rel = entry["url"].split("?", 1)[0].split("#", 1)[0]
        src, dst = space / rel, out / rel
        if not src.is_file():
            raise PackError(f"{space}: manifest names {rel}, which is missing")
        pack_glb(src, dst, gltfpack, texture_quality)
        data = dst.read_bytes()
        entry["sha256"] = hashlib.sha256(data).hexdigest()
        entry["bytes"] = len(data)
        report.append((rel, src.stat().st_size, len(data)))

    keep = {manifest.get("environment", {}).get("sky")}  # v0.1 apps still read it
    packed: dict[str, str] = {}
    for container, key in sky_images(manifest):
        rel = container[key].split("?", 1)[0].split("#", 1)[0]
        if rel not in packed:
            src = space / rel
            if not src.is_file():
                raise PackError(f"{space}: manifest names {rel}, which is missing")
            packed[rel] = str(PurePosixPath(rel).with_suffix(".ktx2"))
            pack_image(src, out / packed[rel], gltfpack)
            report.append((packed[rel], src.stat().st_size, (out / packed[rel]).stat().st_size))
        container[key] = packed[rel]
    for rel in packed:
        if rel not in keep:
            (out / rel).unlink(missing_ok=True)

    (out / "space.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return report


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("space", type=Path)
    ap.add_argument("out", type=Path)
    ap.add_argument("--gltfpack", default="gltfpack")
    ap.add_argument("--texture-quality", type=int, default=8, choices=range(1, 11), metavar="1-10")
    args = ap.parse_args()
    try:
        for url, before, after in pack_space(args.space, args.out, args.gltfpack, args.texture_quality):
            print(f"{args.out / url}: {before} -> {after} bytes ({after * 100 // max(before, 1)}%)")
    except PackError as e:
        print(f"pack: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
