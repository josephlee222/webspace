"""Neon City's creature NPCs (0.4.0 M24-E): street cats and the patrol
robot, voxel creatures with `idle` and `walk` clips (docs/npcs.md), made
like the farm's hens on tools/gltfgen/voxchar.py.

    cat     a 45 cm street cat in 2 cm cubes (three coats): idle flicks the
            tail and turns the head, walk swings the legs
    robot   a 1.4 m hover robot in 4 cm cubes: a rounded body over a glowing
            thruster ring, a head with a cyan visor and an antenna light;
            idle scans left and right, walk leans forward and bobs

generate.py writes npcs/cat_<coat>.glb and npcs/robot.glb.

    python samples/city/creatures.py OUTDIR
"""

from __future__ import annotations

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from voxchar import Sculpt, write_creature  # noqa: E402
from voxel import Palette  # noqa: E402

# --- cats --------------------------------------------------------------------

CAT_VS = 0.02
CAT_LO = (-0.1, 0.0, -0.3)
CAT_HI = (0.1, 0.34, 0.36)
# Coat colours: (fur, dark stripes or patches, light belly).
COATS = {
    "ginger": ("#c9772f", "#8f4d1c", "#e8b77e"),
    "black": ("#24232b", "#17161c", "#3a3946"),
    "grey": ("#7d7f8c", "#5a5c68", "#b9bac4"),
}
CAT_PARTS = ["body", "head", "tail", "leg_fl", "leg_fr", "leg_bl", "leg_br"]
CAT_PIVOTS = {"body": (0.0, 0.15, 0.03), "head": (0.0, 0.2, -0.15), "tail": (0.0, 0.18, 0.2),
              "leg_fl": (-0.045, 0.12, -0.09), "leg_fr": (0.045, 0.12, -0.09),
              "leg_bl": (-0.045, 0.12, 0.14), "leg_br": (0.045, 0.12, 0.14)}
CAT_PARENTS = {"body": None, "head": "body", "tail": "body", "leg_fl": None, "leg_fr": None, "leg_bl": None,
               "leg_br": None}


def _swing(a: float, period: float) -> list:
    h = period / 2
    return [(0.0, "rot", ("x", a)), (h, "rot", ("x", -a)), (period, "rot", ("x", a))]


CAT_CLIPS = {
    "idle": {
        "tail": [(0.0, "rot", ("y", 0)), (0.6, "rot", ("y", 25)), (1.2, "rot", ("y", -20)), (1.8, "rot", ("y", 15)),
                 (2.4, "rot", ("y", 0)), (3.6, "rot", ("y", 0))],
        "head": [(0.0, "rot", ("y", 0)), (1.0, "rot", ("y", 0)), (1.4, "rot", ("y", 35)), (2.4, "rot", ("y", 35)),
                 (2.8, "rot", ("y", 0)), (3.6, "rot", ("y", 0))],
    },
    "walk": {
        "leg_fl": _swing(25, 0.5), "leg_br": _swing(25, 0.5),
        "leg_fr": _swing(-25, 0.5), "leg_bl": _swing(-25, 0.5),
        "tail": [(0.0, "rot", ("x", 20)), (0.25, "rot", ("x", 28)), (0.5, "rot", ("x", 20))],
        "body": [(0.0, "move", (0, 0.0, 0)), (0.125, "move", (0, 0.008, 0)), (0.25, "move", (0, 0.0, 0)),
                 (0.375, "move", (0, 0.008, 0)), (0.5, "move", (0, 0.0, 0))],
    },
}


def cat_sculpt(coat: str) -> Sculpt:
    fur, dark, light = COATS[coat]
    pal = Palette()
    for name, hexc in (("fur", fur), ("dark", dark), ("light", light), ("eye", "#c8f060"), ("nose", "#d98a8a"),
                       ("pupil", "#101014")):
        pal.add(name, hexc)
    s = Sculpt(CAT_LO, CAT_HI, CAT_VS, pal, CAT_PARTS)
    X, Y, Z = s.X, s.Y, s.Z
    # Stripes across the back (a tabby), patches on the others.
    stripes = (np.floor((Z + 1.0) / 0.04).astype(int) % 2 == 0) if coat == "ginger" else s.hash(3) > 0.82
    coat_tone = np.where(stripes, pal["dark"], pal["fur"]).astype(np.uint8)
    body = s.ellipsoid((0, 0.17, 0.03), (0.07, 0.065, 0.17), 2.4)
    s.put(body, coat_tone, "body")
    s.put(body & (Y < 0.13), "light", None, mode="replace")
    head = s.ellipsoid((0, 0.23, -0.17), (0.065, 0.06, 0.06), 2.2)
    s.put(head, "fur", "head")
    s.put(s.ellipsoid((0, 0.2, -0.225), (0.035, 0.025, 0.02)), "light", "head")  # muzzle
    for k in (-1, 1):  # ears: small triangles
        ear = s.box((k * 0.045 - 0.02, 0.27, -0.19), (k * 0.045 + 0.02, 0.32, -0.15)) & (
            np.abs(X - k * 0.045) < (0.32 - Y) * 0.45 + 0.005)
        s.put(ear, "dark", "head", mode="empty")
        s.put(s.box((k * 0.028 - 0.01, 0.23, -0.235), (k * 0.028 + 0.01, 0.25, -0.215)), "eye", "head",
              mode="replace")
    s.put(s.box((-0.01, 0.205, -0.25), (0.01, 0.22, -0.23)), "nose", "head")
    tail = s.capsule((0, 0.18, 0.18), (0, 0.3, 0.33), 0.018)
    s.put(tail, "dark" if coat != "black" else "fur", "tail", mode="empty")
    for part, (px, _py, pz) in ((p, CAT_PIVOTS[p]) for p in ("leg_fl", "leg_fr", "leg_bl", "leg_br")):
        s.put(s.box((px - 0.018, 0.0, pz - 0.018), (px + 0.018, 0.13, pz + 0.018)), "fur", part, mode="empty")
        s.put(s.box((px - 0.02, 0.0, pz - 0.03), (px + 0.02, 0.02, pz + 0.02)), "light", part, mode="replace")
    return s


def make_cat(coat: str, generator: str) -> tuple[bytes, int]:
    """npcs/cat_<coat>.glb: bytes and triangles."""
    return write_creature(cat_sculpt(coat), CAT_PIVOTS, CAT_PARENTS, CAT_CLIPS, f"Cat ({coat})", generator)


# --- the patrol robot ----------------------------------------------------------

BOT_VS = 0.04
BOT_LO = (-0.4, 0.0, -0.4)
BOT_HI = (0.4, 1.48, 0.4)
BOT_PARTS = ["body", "head", "ring"]
BOT_PIVOTS = {"body": (0.0, 0.5, 0.0), "head": (0.0, 1.0, 0.0), "ring": (0.0, 0.3, 0.0)}
BOT_PARENTS = {"body": None, "head": "body", "ring": None}
BOT_CLIPS = {
    "idle": {
        "head": [(0.0, "rot", ("y", 0)), (1.0, "rot", ("y", 40)), (2.0, "rot", ("y", 40)), (3.0, "rot", ("y", -40)),
                 (4.0, "rot", ("y", -40)), (5.0, "rot", ("y", 0))],
        "body": [(0.0, "move", (0, 0.0, 0)), (1.25, "move", (0, 0.03, 0)), (2.5, "move", (0, 0.0, 0)),
                 (3.75, "move", (0, 0.03, 0)), (5.0, "move", (0, 0.0, 0))],
    },
    "walk": {
        "body": [(0.0, "rot", ("x", -8)), (0.4, "rot", ("x", -6)), (0.8, "rot", ("x", -8))],
        "ring": [(0.0, "move", (0, 0.0, 0)), (0.4, "move", (0, 0.02, 0)), (0.8, "move", (0, 0.0, 0))],
    },
}


def robot_sculpt() -> Sculpt:
    pal = Palette()
    for name, hexc in (("shell", "#c9ccd8"), ("shell_d", "#6c7186"), ("dark", "#22252f"), ("stripe", "#ffb020")):
        pal.add(name, hexc)
    for name, hexc in (("visor", "#19f0ff"), ("thrust", "#3a7bff"), ("beacon", "#ff3048")):
        pal.add(name, hexc, material="glow")
    s = Sculpt(BOT_LO, BOT_HI, BOT_VS, pal, BOT_PARTS)
    X, Y, Z = s.X, s.Y, s.Z
    body = s.ellipsoid((0, 0.66, 0), (0.26, 0.3, 0.24), 2.6)
    s.put(body, "shell", "body")
    s.put(body & (np.abs(Y - 0.6) < 0.04), "stripe", None, mode="replace")  # a hazard band
    s.put(body & (Y < 0.44), "shell_d", None, mode="replace")
    s.put(s.box((-0.12, 0.52, -0.26), (0.12, 0.72, -0.2)) & body, "dark", None, mode="replace")  # chest panel
    s.put(s.capsule((0, 0.9, 0), (0, 0.98, 0), 0.08), "shell_d", "body", mode="empty")  # neck
    head = s.ellipsoid((0, 1.12, 0), (0.2, 0.16, 0.19), 2.4)
    s.put(head, "shell", "head")
    visor = head & (Z < -0.08) & (np.abs(Y - 1.13) < 0.05) & (np.abs(X) < 0.16)
    s.put(visor, "visor", None, mode="replace")
    s.put(s.box((-0.02, 1.26, -0.02), (0.02, 1.4, 0.02)), "dark", "head", mode="empty")  # antenna
    s.put(s.box((-0.04, 1.4, -0.04), (0.04, 1.48, 0.04)), "beacon", "head", mode="empty")
    ring = s.ellipsoid((0, 0.3, 0), (0.22, 0.05, 0.22), 2.0) & ~s.ellipsoid((0, 0.3, 0), (0.12, 0.1, 0.12), 2.0)
    s.put(ring, "dark", "ring")
    s.put(ring & (Y < 0.29), "thrust", None, mode="replace")
    return s


def make_robot(generator: str) -> tuple[bytes, int]:
    """npcs/robot.glb: bytes and triangles."""
    return write_creature(robot_sculpt(), BOT_PIVOTS, BOT_PARENTS, BOT_CLIPS, "Patrol robot", generator)


def files(generator: str) -> dict[str, bytes]:
    """Every creature model by its path in the space folder."""
    out = {f"npcs/cat_{coat}.glb": make_cat(coat, generator)[0] for coat in COATS}
    out["npcs/robot.glb"] = make_robot(generator)[0]
    return out


if __name__ == "__main__":
    out = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    out.mkdir(parents=True, exist_ok=True)
    for coat in COATS:
        data, tris = make_cat(coat, "webspace samples/city/creatures.py")
        (out / f"cat_{coat}.glb").write_bytes(data)
        print(f"cat_{coat}: {len(data) // 1024} KB, {tris} triangles")
    data, tris = make_robot("webspace samples/city/creatures.py")
    (out / "robot.glb").write_bytes(data)
    print(f"robot: {len(data) // 1024} KB, {tris} triangles")
