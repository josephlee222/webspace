"""Light sources for spaces (v0.2 M8.10): authored lights and lights made
from glowing voxels, written as glTF KHR_lights_punctual.

A light is a dict:

    {"name": "lamp_1", "type": "point" | "spot", "position": [x, y, z],
     "color": "#ffd9a0", "energy": 1.0, "range": 6.0,
     "flicker": 0.0, "pulse": 0.0, "night_only": False, "shadow": False,
     # spot only: where it points and how wide
     "yaw": 0.0, "pitch": -45.0, "angle": 30.0}

`energy` is Godot's light energy (1 = a bright lamp), `range` metres.
`flicker` (0 to 1) wobbles the light like a flame, `pulse` (seconds, 0 =
none) breathes it, `night_only` lights it only after dusk (the sky clock),
and `shadow` asks for shadows (spots only; at most 2 a space, High tier
only). The app animates them all in one SpaceLights node.

The Mobile renderer lights each mesh with at most 8 point and 8 spot
lights, so check_lights() refuses more than MAX_PER_CHUNK of either kind
reaching one mesh (a voxel chunk), as write_space refuses an over-budget
chunk.
"""

from __future__ import annotations

import math

from gltfgen import r

TYPES = ("point", "spot")
MAX_PER_CHUNK = 8
MAX_SHADOWED = 2
# glTF wants point and spot intensity in candela. Godot's importer copies
# the number into light energy unchanged (checked on 4.8), so the app's
# SpaceLights divides by this: energy 1 is written as 4 pi candela.
CANDELA_PER_ENERGY = 4 * math.pi
# Glow cubes within this distance share one light.
MERGE_M = 2.0
DEFAULTS = {"color": "#fff0c8", "energy": 1.0, "range": 6.0, "flicker": 0.0, "pulse": 0.0,
            "night_only": False, "shadow": False, "yaw": 0.0, "pitch": -90.0, "angle": 35.0}


class LightError(ValueError):
    pass


def check(light: dict, where: str) -> dict:
    """A light with every field set; raises LightError naming the field."""
    out = {**DEFAULTS, **light}
    if not isinstance(out.get("name"), str) or not out["name"]:
        raise LightError(f"{where}.name is required")
    if out.get("type", "point") not in TYPES:
        raise LightError(f"{where}.type must be \"point\" or \"spot\"")
    out["type"] = out.get("type", "point")
    p = out.get("position")
    if not isinstance(p, (list, tuple)) or len(p) != 3 or not all(isinstance(v, (int, float)) for v in p):
        raise LightError(f"{where}.position must be [x, y, z] in metres")
    for key, lo, hi in (("energy", 0.0, 16.0), ("range", 0.1, 64.0), ("flicker", 0.0, 1.0), ("pulse", 0.0, 60.0),
                        ("yaw", -360.0, 360.0), ("pitch", -90.0, 90.0), ("angle", 1.0, 89.0)):
        v = out[key]
        if isinstance(v, bool) or not isinstance(v, (int, float)) or not lo <= v <= hi:
            raise LightError(f"{where}.{key} must be a number from {lo:g} to {hi:g}")
    c = out["color"]
    if not isinstance(c, str) or len(c) != 7 or c[0] != "#" or any(ch not in "0123456789abcdefABCDEF" for ch in c[1:]):
        raise LightError(f"{where}.color must be a colour like #ffd9a0")
    for key in ("night_only", "shadow"):
        if not isinstance(out[key], bool):
            raise LightError(f"{where}.{key} must be true or false")
    if out["shadow"] and out["type"] != "spot":
        raise LightError(f"{where}.shadow: only spot lights cast shadows")
    return out


def glow_lights(grid, layer: str) -> list[dict]:
    """One point light per cluster of glow cubes whose colour gives light
    (Palette.light), merged within MERGE_M: lamp heads, windows, torches.
    Each light sits at its cluster's centre with the colour's settings."""
    import numpy as np

    lights: list[dict] = []
    for index, spec in sorted(grid.palette.light.items()):
        cells = np.argwhere(grid.v == index)
        if not len(cells):
            continue
        centres = np.asarray(grid.lo, float) + (cells + 0.5) * grid.voxel
        clusters = _clusters(centres)
        name = grid.palette.hex[index].lstrip("#")
        for i, (total, n) in enumerate(clusters):
            pos = total / n
            light = {"name": f"{layer}_glow_{name}_{i}", "type": "point",
                     "position": [r(float(v)) for v in pos], "color": grid.palette.hex[index]}
            light.update({k: v for k, v in spec.items() if k in DEFAULTS and k not in ("yaw", "pitch", "angle")})
            lights.append(check(light, f"{layer} glow light"))
    return lights


def _clusters(centres) -> list[list]:
    """Glow cubes merged into clusters: each cube joins the first cluster
    (in the order they were made) whose centre is within MERGE_M, else
    starts one; [sum xyz, count] each. Cluster centres sit in a grid of
    MERGE_M cells, so a cube only looks at the clusters in the 27 cells
    round it: thousands of lamp and window cubes stay fast (0.4.0 M20-A),
    with the same clusters as checking every one."""
    import numpy as np

    clusters: list[list] = []
    cells: dict[tuple[int, int, int], set[int]] = {}

    def cell_of(p) -> tuple[int, int, int]:
        return int(math.floor(p[0] / MERGE_M)), int(math.floor(p[1] / MERGE_M)), int(math.floor(p[2] / MERGE_M))

    for c in centres:  # argwhere order is deterministic
        cx, cy, cz = cell_of(c)
        near = sorted(i for dx in (-1, 0, 1) for dy in (-1, 0, 1) for dz in (-1, 0, 1)
                      for i in cells.get((cx + dx, cy + dy, cz + dz), ()))
        for i in near:
            cl = clusters[i]
            if np.linalg.norm(cl[0] / cl[1] - c) <= MERGE_M:
                old = cell_of(cl[0] / cl[1])
                cl[0] = cl[0] + c
                cl[1] += 1
                new = cell_of(cl[0] / cl[1])
                if new != old:
                    cells[old].discard(i)
                    cells.setdefault(new, set()).add(i)
                break
        else:
            clusters.append([c.copy(), 1])
            cells.setdefault((cx, cy, cz), set()).add(len(clusters) - 1)
    return clusters


def reaches(light: dict, lo, hi) -> bool:
    """True when the light's range touches the box (lo, hi: x, y, z)."""
    d2 = 0.0
    for k in range(3):
        v = max(lo[k] - light["position"][k], 0.0, light["position"][k] - hi[k])
        d2 += v * v
    return d2 < light["range"] ** 2


def check_lights(lights: list[dict], boxes: list[tuple[str, tuple, tuple]]) -> list[str]:
    """Problems: meshes (name, lo, hi boxes, as SpaceScene.mesh_boxes gives
    them) reached by more than MAX_PER_CHUNK point (or spot) lights, and
    more than MAX_SHADOWED shadowed lights in the space. wsd validate makes
    the same check on any glTF (server/internal/gltfstat/lights.go)."""
    problems = []
    shadowed = [lt["name"] for lt in lights if lt["shadow"]]
    if len(shadowed) > MAX_SHADOWED:
        problems.append(f"{len(shadowed)} lights cast shadows ({', '.join(shadowed)}); at most {MAX_SHADOWED}")
    for name, lo, hi in boxes:
        for kind in TYPES:
            near = [lt["name"] for lt in lights if lt["type"] == kind and reaches(lt, lo, hi)]
            if len(near) > MAX_PER_CHUNK:
                problems.append(f"mesh {name} is reached by {len(near)} {kind} lights (at most {MAX_PER_CHUNK}: "
                                f"phones light a mesh with 8): shorten ranges or use fewer lights")
    return problems


def yaw_pitch_quat(yaw: float, pitch: float) -> list[float]:
    """Rotation (x, y, z, w) that turns -Z (where a glTF spot points) by
    pitch about X, then yaw about Y, in degrees."""
    hy, hp = math.radians(yaw) / 2, math.radians(pitch) / 2
    qy = (0.0, math.sin(hy), 0.0, math.cos(hy))
    qp = (math.sin(hp), 0.0, 0.0, math.cos(hp))
    x1, y1, z1, w1 = qy
    x2, y2, z2, w2 = qp
    q = (w1 * x2 + x1 * w2 + y1 * z2 - z1 * y2, w1 * y2 - x1 * z2 + y1 * w2 + z1 * x2,
         w1 * z2 + x1 * y2 - y1 * x2 + z1 * w2, w1 * w2 - x1 * x2 - y1 * y2 - z1 * z2)
    return [r(v) for v in q]


def to_gltf(lights: list[dict]) -> tuple[list[dict], list[dict]]:
    """(KHR_lights_punctual "lights" entries, nodes) for the lights."""
    defs, nodes = [], []
    for lt in lights:
        hexc = lt["color"].lstrip("#")
        rgb = [r(int(hexc[i:i + 2], 16) / 255) for i in (0, 2, 4)]
        d = {"name": lt["name"], "type": lt["type"], "color": rgb,
             "intensity": r(lt["energy"] * CANDELA_PER_ENERGY), "range": r(lt["range"])}
        node = {"name": lt["name"], "translation": [r(v) for v in lt["position"]],
                "extensions": {"KHR_lights_punctual": {"light": len(defs)}}}
        if lt["type"] == "spot":
            outer = math.radians(lt["angle"])
            d["spot"] = {"innerConeAngle": r(outer * 0.7), "outerConeAngle": r(outer)}
            node["rotation"] = yaw_pitch_quat(lt["yaw"], lt["pitch"])
        extras = {}
        for key in ("flicker", "pulse"):
            if lt[key]:
                extras[f"ws:{key}"] = r(lt[key])
        for key in ("night_only", "shadow"):
            if lt[key]:
                extras[f"ws:{key}"] = True
        if extras:
            node["extras"] = extras
        defs.append(d)
        nodes.append(node)
    return defs, nodes
