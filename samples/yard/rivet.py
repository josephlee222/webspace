"""Rivet, the Build Yard's foreman (0.4.0 M21.8): a voxel VRM 1.0 avatar.

A broad, friendly builder in a yellow hard hat, a short ginger beard, a
blue work shirt with rolled sleeves under an orange safety vest with
silver stripes, a tool belt, sturdy grey trousers and brown work boots.
2.5 cm cubes on the voxel character kit; generate.py writes it to
npcs/rivet.vrm.

    python samples/yard/rivet.py out.vrm     # just the avatar, for a look
"""

from __future__ import annotations

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gltfgen"))
from voxchar import Sculpt, write_vrm  # noqa: E402
from voxel import Palette  # noqa: E402

VS = 0.025
LO = (-0.40, 0.0, -0.36)
HI = (0.40, 1.86, 0.36)

COLOURS = {
    "skin": "#e2a57f", "skin_d": "#cf8d68", "lip": "#a9524f", "eye": "#2f2520", "eye_w": "#fbf7f0",
    "beard": "#b8612f", "beard_d": "#9c4f25", "brow": "#a4562a",
    "hat": "#f2c14e", "hat_d": "#dba935", "hat_l": "#f8d675",
    "shirt": "#3d6fd9", "shirt_d": "#3360c2", "vest": "#f08a2e", "vest_d": "#d9761f", "stripe": "#d9dde3",
    "belt": "#6b4423", "buckle": "#c9b27f", "tool": "#8e98a6",
    "trousers": "#6b7280", "trousers_d": "#5b616e", "boot": "#7a4e33", "boot_d": "#5e3a25", "sole": "#3e2a1e",
}

BONES = [
    ("hips", None, (0.0, 0.92, 0.0)),
    ("spine", "hips", (0.0, 1.02, 0.0)),
    ("chest", "spine", (0.0, 1.18, 0.0)),
    ("neck", "chest", (0.0, 1.40, 0.0)),
    ("head", "neck", (0.0, 1.47, 0.0)),
    ("leftUpperArm", "chest", (-0.22, 1.35, 0.0)),
    ("leftLowerArm", "leftUpperArm", (-0.255, 1.09, 0.0)),
    ("leftHand", "leftLowerArm", (-0.275, 0.86, 0.0)),
    ("rightUpperArm", "chest", (0.22, 1.35, 0.0)),
    ("rightLowerArm", "rightUpperArm", (0.255, 1.09, 0.0)),
    ("rightHand", "rightLowerArm", (0.275, 0.86, 0.0)),
    ("leftUpperLeg", "hips", (-0.10, 0.88, 0.0)),
    ("leftLowerLeg", "leftUpperLeg", (-0.105, 0.48, 0.0)),
    ("leftFoot", "leftLowerLeg", (-0.11, 0.08, 0.0)),
    ("rightUpperLeg", "hips", (0.10, 0.88, 0.0)),
    ("rightLowerLeg", "rightUpperLeg", (0.105, 0.48, 0.0)),
    ("rightFoot", "rightLowerLeg", (0.11, 0.08, 0.0)),
]
BP = {b: np.array(p) for b, _, p in BONES}
SIDES = ((-1, "left"), (1, "right"))


def sculpt() -> Sculpt:
    pal = Palette()
    for name, hexc in COLOURS.items():
        pal.add(name, hexc)
    s = Sculpt(LO, HI, VS, pal, [b for b, _, _ in BONES])
    X, Y, Z = s.X, s.Y, s.Z

    # boots and trousers ----------------------------------------------------------
    for k, side in SIDES:
        fx = k * 0.11
        foot = s.box((fx - 0.065, 0.0, -0.15), (fx + 0.065, 0.11, 0.08))
        foot &= ((Z + 0.0) ** 2 / 0.16 ** 2 + Y ** 2 / 0.14 ** 2 <= 1.0) | (Z > -0.03)
        s.put(foot, np.where(Y < 0.025, s.pal["sole"], s.pal["boot"]).astype(np.uint8), f"{side}Foot")
        shaft = ((X - fx) ** 2 + Z ** 2 <= 0.07 ** 2) & (Y >= 0.09) & (Y < 0.24)
        s.put(shaft, np.where(Y >= 0.215, s.pal["boot_d"], s.pal["boot"]).astype(np.uint8), f"{side}LowerLeg")
        shin = s.capsule((fx, 0.22, 0.0), (k * 0.105, 0.50, 0.0), 0.068, 0.072)
        s.put(shin, s.tone(["trousers", "trousers_d"], (s.hash(1) > 0.75).astype(int)), f"{side}LowerLeg",
              mode="empty")
        thigh = s.capsule((k * 0.105, 0.48, 0.0), (k * 0.10, 0.90, 0.0), 0.075, 0.09)
        s.put(thigh, s.tone(["trousers", "trousers_d"], (s.hash(2) > 0.75).astype(int)), f"{side}UpperLeg",
              mode="empty")

    # hips, belt and tools ----------------------------------------------------------
    hips = (np.abs(X / 0.20) ** 2.4 + np.abs(Z / 0.13) ** 2.4 <= 1.0) & (Y >= 0.84) & (Y < 1.0)
    s.put(hips, "trousers", "hips")
    belt = (np.abs(X / 0.215) ** 2.4 + np.abs(Z / 0.145) ** 2.4 <= 1.0) & (Y >= 0.95) & (Y < 1.01)
    s.put(belt, "belt", "hips")
    s.put(s.front(belt & (np.abs(X) < 0.03)), "buckle", None, mode="replace")
    for k, _ in SIDES:  # a pouch and a hammer handle on the belt
        pouch = s.box((k * 0.17 - 0.04, 0.86, -0.05), (k * 0.17 + 0.04, 0.98, 0.07))
        s.put(pouch, "belt", "hips", mode="empty")
    hammer = s.box((0.205, 0.78, 0.0), (0.23, 0.97, 0.03))
    s.put(hammer, "tool", "hips", mode="empty")

    # shirt and safety vest --------------------------------------------------------
    w = np.interp(Y, [1.0, 1.08, 1.22, 1.32, 1.39, 1.43], [0.185, 0.18, 0.19, 0.20, 0.19, 0.12])
    d = np.interp(Y, [1.0, 1.12, 1.25, 1.35, 1.43], [0.125, 0.125, 0.135, 0.125, 0.08])
    body = (np.abs(X / w) ** 2.4 + np.abs(Z / d) ** 2.4 <= 1.0) & (Y >= 1.0) & (Y < 1.43)
    s.put(body & (Y >= 1.18), s.tone(["shirt", "shirt_d"], (s.hash(3) > 0.7).astype(int)), "chest")
    s.put(body & (Y < 1.18), s.tone(["shirt", "shirt_d"], (s.hash(4) > 0.7).astype(int)), "spine")
    vest = body & ~((np.abs(X) < 0.035) & (Z < 0)) & (Y < 1.38)
    vest &= ~((np.abs(X) > w - 0.04) & (Y > 1.30))  # armholes
    stripe = (np.abs(Y - 1.12) < 0.018) | (np.abs(Y - 1.24) < 0.018)
    colour = np.where(stripe, s.pal["stripe"], np.where(s.hash(5) > 0.8, s.pal["vest_d"], s.pal["vest"]))
    s.put(vest, colour.astype(np.uint8), None, mode="replace")
    collar = body & (Y >= 1.38) & (np.abs(X) < 0.09)
    s.put(collar, "shirt_d", None, mode="replace")

    # arms: short sleeves, bare forearms, big hands ----------------------------------
    for k, side in SIDES:
        sh, el, wr = BP[f"{side}UpperArm"], BP[f"{side}LowerArm"], BP[f"{side}Hand"]
        sleeve = s.capsule(sh + (k * 0.01, 0.0, 0.0), el + (0, 0.06, 0), 0.075, 0.068) & ~body
        s.put(sleeve, s.tone(["shirt", "shirt_d"], (np.abs(Y - el[1] - 0.07) < 0.013).astype(int)),
              f"{side}UpperArm")
        s.put(s.capsule(el + (0, 0.06, 0), wr + (0, 0.03, 0), 0.055, 0.047), "skin", f"{side}LowerArm",
              mode="empty")
        hx = wr[0] + k * 0.01
        s.put(s.ellipsoid((hx, wr[1] - 0.06, 0.0), (0.04, 0.08, 0.055)), "skin", f"{side}Hand")
        thumb = s.capsule((hx, wr[1] - 0.03, -0.045), (hx, wr[1] - 0.08, -0.065), 0.019)
        s.put(thumb, "skin_d", f"{side}Hand", mode="empty")

    # neck, head, beard ---------------------------------------------------------------
    s.put(s.capsule((0, 1.39, 0.0), (0, 1.50, 0.0), 0.06), "skin", "neck", mode="empty")
    hc = np.array((0.0, 1.595, -0.005))
    head = s.ellipsoid(hc, (0.125, 0.135, 0.13), 2.6) | s.ellipsoid(hc + (0, -0.05, -0.012), (0.115, 0.1, 0.115), 2.2)
    s.put(head, "skin", "head")
    for k, _ in SIDES:  # ears
        s.put(s.ellipsoid(hc + (k * 0.13, -0.01, 0.01), (0.02, 0.035, 0.025)), "skin_d", "head", mode="empty")
    face = (np.abs(X) < 0.12) & (Y > 1.47) & (Y < 1.70) & (Z < -0.04)
    for k, _ in SIDES:
        x0, x1 = sorted((k * 0.025, k * 0.075))
        eye = face & s.box((x0, 1.595, -1), (x1, 1.64, 0))
        s.put(s.front(eye), "eye", None, mode="replace")
        s.put(s.front(eye & (np.abs(X) >= 0.05) & (Y >= 1.62)), "eye_w", None, mode="replace")
        brow = face & s.box((x0 - 0.01, 1.665, -1), (x1 + 0.005, 1.69, 0))
        s.put(s.front(brow), "brow", None, mode="replace")
    nose = s.front(face & s.box((-0.015, 1.555, -1), (0.015, 1.60, 0)))
    xi, yi, zi = np.nonzero(nose)
    s.col[xi, yi, np.maximum(zi - 1, 0)] = s.pal["skin_d"]
    s.part[xi, yi, np.maximum(zi - 1, 0)] = s.parts.index("head")
    # a short beard round the jaw, a moustache, the smile showing through
    beard = s.ellipsoid(hc + (0, -0.07, -0.01), (0.13, 0.095, 0.13), 2.4) & ~head & (Y < hc[1] - 0.02)
    beard |= s.front(face & (Y < 1.56) & (Y >= 1.47), 1)
    beard |= s.front(face & (np.abs(X) < 0.07) & (Y >= 1.535) & (Y < 1.56), 1)
    s.put(beard, s.tone(["beard", "beard_d"], (s.hash(6) > 0.65).astype(int)), "head", mode="replace")
    smile = face & (np.abs(X) < 0.04) & (Y >= 1.505) & (Y < 1.525)
    s.put(s.front(smile), "lip", None, mode="replace")

    # the hard hat: a dome with a ridge and a short brim ---------------------------------
    rr = X ** 2 + (Z - 0.005) ** 2
    dome = s.ellipsoid(hc + (0, 0.065, 0.0), (0.145, 0.12, 0.15), 2.2) & (Y >= hc[1] + 0.04) & ~head
    s.put(dome, s.tone(["hat", "hat_l"], (s.hash(7) > 0.8).astype(int)), "head", mode="empty")
    ridge = dome & (np.abs(X) < 0.02)
    s.put(ridge, "hat_d", None, mode="replace")
    brim_y = hc[1] + 0.04
    brim = (rr <= 0.165 ** 2) & (Y >= brim_y) & (Y < brim_y + 0.025)
    brim |= ((X ** 2 / 0.14 ** 2 + (Z + 0.12) ** 2 / 0.09 ** 2) <= 1.0) & (Z < 0) & (Y >= brim_y) & (Y < brim_y + 0.025)
    s.put(brim, "hat_d", "head")
    return s


def make(generator: str) -> tuple[bytes, int]:
    """npcs/rivet.vrm: bytes and triangles."""
    return write_vrm(sculpt(), BONES, "Rivet", generator)


if __name__ == "__main__":
    data, tris = make("webspace samples/yard/rivet.py")
    Path(sys.argv[1] if len(sys.argv) > 1 else "rivet.vrm").write_bytes(data)
    print(f"rivet: {len(data) // 1024} KB, {tris} triangles")
