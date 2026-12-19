"""Mabel, the farm's shopkeeper (v0.3 M18.9): a voxel VRM 1.0 avatar.

A cheerful older farmer in a wide straw hat with a red ribbon, grey hair in
a bun, a cream blouse with rolled sleeves, a red neckerchief, a green
skirt under a white apron with a pocket, and brown boots. 2.5 cm cubes;
generate.py writes it to npcs/mabel.vrm.

    python samples/farm/mabel.py out.vrm     # just the avatar, for a look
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
HI = (0.40, 1.80, 0.36)

COLOURS = {
    "skin": "#e8b48f", "skin_d": "#d79a76", "blush": "#ee9a8a", "lip": "#b8545a", "nose": "#dda07c",
    "eye": "#3b2a22", "eye_w": "#fbf7f0", "brow": "#a9a29b",
    "hair": "#d9d4cc", "hair_d": "#bdb6ad",
    "straw": "#e9c779", "straw_d": "#d4ad5e", "straw_l": "#f3d996", "ribbon": "#c8423c",
    "blouse": "#f4ead8", "blouse_d": "#e3d5bd", "kerchief": "#d2493f", "dot": "#f6e6d0",
    "skirt": "#5f8f5a", "skirt_d": "#4c7848", "skirt_l": "#76a46c",
    "apron": "#fbf8f2", "apron_d": "#e9e2d6", "stitch": "#c9bfae",
    "sock": "#7d6a5a", "boot": "#7a4e33", "boot_d": "#5e3a25", "sole": "#3e2a1e",
}

BONES = [
    ("hips", None, (0.0, 0.90, 0.0)),
    ("spine", "hips", (0.0, 1.00, 0.0)),
    ("chest", "spine", (0.0, 1.16, 0.0)),
    ("neck", "chest", (0.0, 1.37, 0.0)),
    ("head", "neck", (0.0, 1.44, 0.0)),
    ("leftUpperArm", "chest", (-0.20, 1.32, 0.0)),
    ("leftLowerArm", "leftUpperArm", (-0.235, 1.07, 0.0)),
    ("leftHand", "leftLowerArm", (-0.255, 0.85, 0.0)),
    ("rightUpperArm", "chest", (0.20, 1.32, 0.0)),
    ("rightLowerArm", "rightUpperArm", (0.235, 1.07, 0.0)),
    ("rightHand", "rightLowerArm", (0.255, 0.85, 0.0)),
    ("leftUpperLeg", "hips", (-0.09, 0.86, 0.0)),
    ("leftLowerLeg", "leftUpperLeg", (-0.095, 0.47, 0.0)),
    ("leftFoot", "leftLowerLeg", (-0.10, 0.08, 0.0)),
    ("rightUpperLeg", "hips", (0.09, 0.86, 0.0)),
    ("rightLowerLeg", "rightUpperLeg", (0.095, 0.47, 0.0)),
    ("rightFoot", "rightLowerLeg", (0.10, 0.08, 0.0)),
]
BP = {b: np.array(p) for b, _, p in BONES}
SIDES = ((-1, "left"), (1, "right"))


def sculpt() -> Sculpt:
    pal = Palette()
    for name, hexc in COLOURS.items():
        pal.add(name, hexc)
    s = Sculpt(LO, HI, VS, pal, [b for b, _, _ in BONES])
    X, Y, Z = s.X, s.Y, s.Z

    # boots and stockings ------------------------------------------------------
    for k, side in SIDES:
        fx = k * 0.10
        foot = s.box((fx - 0.055, 0.0, -0.14), (fx + 0.055, 0.10, 0.07))
        foot &= ((Z + 0.0) ** 2 / 0.15 ** 2 + Y ** 2 / 0.13 ** 2 <= 1.0) | (Z > -0.03)
        s.put(foot, np.where(Y < 0.025, s.pal["sole"], s.pal["boot"]).astype(np.uint8), f"{side}Foot")
        shaft = ((X - fx) ** 2 + Z ** 2 <= 0.062 ** 2) & (Y >= 0.08) & (Y < 0.30)
        s.put(shaft, np.where(Y >= 0.275, s.pal["boot_d"], s.pal["boot"]).astype(np.uint8), f"{side}LowerLeg")
        shin = s.capsule((fx, 0.30, 0.0), (k * 0.093, 0.50, 0.0), 0.052, 0.058)
        s.put(shin, "sock", f"{side}LowerLeg", mode="empty")
        thigh = s.capsule((k * 0.093, 0.48, 0.0), (k * 0.09, 0.86, 0.0), 0.06, 0.075)
        s.put(thigh, "sock", f"{side}UpperLeg", mode="empty")

    # skirt and apron (on the hips: it sways with them) ------------------------
    rad = np.interp(Y, [0.48, 0.70, 0.98], [0.245, 0.21, 0.165])
    depth = np.interp(Y, [0.48, 0.70, 0.98], [0.20, 0.17, 0.12])
    skirt = ((X / rad) ** 2 + (Z / depth) ** 2 <= 1.0) & (Y >= 0.48) & (Y < 0.98)
    plaid = ((np.floor((X + 1) / 0.075).astype(int) % 3 == 0) | (np.floor((Y + 1) / 0.075).astype(int) % 3 == 0))
    s.put(skirt, np.where(Y < 0.505, s.pal["skirt_d"],
                          np.where(plaid, s.pal["skirt_l"], s.pal["skirt"])).astype(np.uint8), "hips")
    apron = s.front(skirt & (np.abs(X) < 0.14) & (Y >= 0.56) & (Y < 0.98))
    s.put(apron, np.where(Y < 0.585, s.pal["apron_d"], s.pal["apron"]).astype(np.uint8), None, mode="replace")
    pocket = s.front(skirt & (np.abs(X) < 0.075) & (Y >= 0.72) & (Y < 0.80))
    s.put(pocket, np.where(Y >= 0.775, s.pal["stitch"], s.pal["apron_d"]).astype(np.uint8), None, mode="replace")

    # blouse, apron bib and kerchief ------------------------------------------
    w = np.interp(Y, [0.96, 1.05, 1.18, 1.28, 1.36, 1.40], [0.150, 0.140, 0.155, 0.17, 0.165, 0.11])
    d = np.interp(Y, [0.96, 1.10, 1.22, 1.32, 1.40], [0.105, 0.10, 0.115, 0.11, 0.07])
    body = (np.abs(X / w) ** 2.4 + np.abs(Z / d) ** 2.4 <= 1.0) & (Y >= 0.96) & (Y < 1.40)
    fold = np.floor((Y + 1) / 0.05).astype(int) % 2
    s.put(body & (Y >= 1.16), s.tone(["blouse", "blouse_d"], fold * (s.hash(3) > 0.6)), "chest")
    s.put(body & (Y < 1.16), s.tone(["blouse", "blouse_d"], fold * (s.hash(4) > 0.6)), "spine")
    waistband = (np.abs(X / (w + 0.012)) ** 2.4 + np.abs(Z / (d + 0.012)) ** 2.4 <= 1.0) & (Y >= 0.95) & (Y < 0.99)
    s.put(waistband, "apron_d", "hips")
    bib = s.front(body & (np.abs(X) < 0.095) & (Y >= 0.99) & (Y < 1.24))
    s.put(bib, "apron", None, mode="replace")
    for k, _ in SIDES:  # straps over the shoulders
        strap = body & (np.abs(X - k * 0.085) < 0.02) & (Y >= 1.22) & (np.abs(Z) > 0.06)
        s.put(strap, "apron_d", None, mode="replace")
    kerchief = ((X ** 2 + Z ** 2) <= 0.085 ** 2) & (Y >= 1.34) & (Y < 1.41)
    kerchief |= s.front(body & (np.abs(X) < 0.06 - (1.36 - Y).clip(0) * 0.6) & (Y >= 1.27) & (Y < 1.40), 2)
    dots = (s.hash(9) > 0.82)
    s.put(kerchief, np.where(dots, s.pal["dot"], s.pal["kerchief"]).astype(np.uint8), "chest")

    # arms: puffed sleeves rolled to the elbow, bare forearms, mitten hands -----
    for k, side in SIDES:
        sh, el, wr = BP[f"{side}UpperArm"], BP[f"{side}LowerArm"], BP[f"{side}Hand"]
        sleeve = s.capsule(sh + (k * 0.01, 0.0, 0.0), el + (0, 0.03, 0), 0.07, 0.062) & ~body
        s.put(sleeve, s.tone(["blouse", "blouse_d"], (np.abs(Y - el[1] - 0.04) < 0.013).astype(int)),
              f"{side}UpperArm")
        s.put(s.capsule(el, wr + (0, 0.03, 0), 0.047, 0.04), "skin", f"{side}LowerArm", mode="empty")
        hx = wr[0] + k * 0.01
        hand = s.ellipsoid((hx, wr[1] - 0.06, 0.0), (0.035, 0.075, 0.05))
        s.put(hand, "skin", f"{side}Hand")
        thumb = s.capsule((hx, wr[1] - 0.03, -0.04), (hx, wr[1] - 0.08, -0.06), 0.017)
        s.put(thumb, "skin_d", f"{side}Hand", mode="empty")

    # neck and head ------------------------------------------------------------
    s.put(s.capsule((0, 1.36, 0.0), (0, 1.47, 0.0), 0.05), "skin", "neck", mode="empty")
    hc = np.array((0.0, 1.565, -0.005))
    head = s.ellipsoid(hc, (0.12, 0.135, 0.125), 2.6) | s.ellipsoid(hc + (0, -0.05, -0.012), (0.105, 0.095, 0.11), 2.2)
    s.put(head, "skin", "head")
    for k, _ in SIDES:  # ears
        s.put(s.ellipsoid(hc + (k * 0.125, -0.01, 0.01), (0.02, 0.035, 0.025)), "skin_d", "head", mode="empty")
    face = (np.abs(X) < 0.115) & (Y > 1.45) & (Y < 1.66) & (Z < -0.04)
    for k, _ in SIDES:
        x0, x1 = sorted((k * 0.025, k * 0.075))
        eye = face & s.box((x0, 1.565, -1), (x1, 1.615, 0))
        s.put(s.front(eye), "eye", None, mode="replace")
        s.put(s.front(eye & (np.abs(X) >= 0.05) & (Y >= 1.59)), "eye_w", None, mode="replace")
        brow = face & s.box((x0 - 0.005, 1.64, -1), (x1 + 0.005, 1.66, 0))
        s.put(s.front(brow), "brow", None, mode="replace")
        c0, c1 = sorted((k * 0.06, k * 0.11))
        cheek = face & s.box((c0, 1.50, -1), (c1, 1.545, 0))
        s.put(s.front(cheek), "blush", None, mode="replace")
    # nose: one cube out from the face
    nose = s.front(face & s.box((-0.0125, 1.53, -1), (0.0125, 1.575, 0)))
    xi, yi, zi = np.nonzero(nose)
    s.col[xi, yi, np.maximum(zi - 1, 0)] = s.pal["nose"]
    s.part[xi, yi, np.maximum(zi - 1, 0)] = s.parts.index("head")
    smile = face & (((np.abs(X) < 0.05) & (Y >= 1.48) & (Y < 1.505)) | ((np.abs(X) >= 0.05) & (np.abs(X) < 0.075)
                                                                     & (Y >= 1.495) & (Y < 1.52)))
    s.put(s.front(smile), "lip", None, mode="replace")

    # hair: grey, swept back into a bun -----------------------------------------
    cap = s.ellipsoid(hc + (0, 0.03, 0.012), (0.135, 0.145, 0.14), 2.4) & ~head
    cap &= (Y > hc[1] + 0.03) | (Z > hc[2] + 0.03)
    cap &= ~((Z < -0.06) & (Y < hc[1] + 0.08))
    s.put(cap, s.tone(["hair", "hair_d"], (s.hash(5) > 0.7).astype(int)), "head", mode="empty")
    bun = s.ellipsoid(hc + (0, 0.02, 0.15), (0.07, 0.065, 0.055))
    s.put(bun, s.tone(["hair", "hair_d"], (s.hash(6) > 0.6).astype(int)), "head", mode="empty")

    # straw hat with a red ribbon ------------------------------------------------
    brim_y = hc[1] + 0.085
    rr = X ** 2 + (Z - 0.005) ** 2
    brim = (rr <= 0.27 ** 2) & (Y >= brim_y) & (Y < brim_y + 0.025)
    weave = (np.floor(np.sqrt(rr) / 0.05).astype(int) + np.floor((np.arctan2(Z, X) + 4) / 0.3).astype(int)) % 2
    s.put(brim, s.tone(["straw", "straw_d"], weave), "head")
    s.put(brim & (rr > 0.25 ** 2), "straw_l", "head")
    crown = (rr <= 0.14 ** 2) & (Y >= brim_y + 0.025) & (Y < brim_y + 0.13)
    crown &= ~((rr > 0.11 ** 2) & (Y >= brim_y + 0.115))
    s.put(crown, s.tone(["straw", "straw_l"], (s.hash(7) > 0.65).astype(int)), "head")
    band = crown & (Y < brim_y + 0.06) & (rr > 0.115 ** 2)
    s.put(band, "ribbon", "head")
    tail = s.box((0.08, brim_y - 0.06, 0.10), (0.11, brim_y + 0.05, 0.14))
    s.put(tail, "ribbon", "head", mode="empty")
    return s


def make(generator: str) -> tuple[bytes, int]:
    """npcs/mabel.vrm: bytes and triangles."""
    return write_vrm(sculpt(), BONES, "Mabel", generator)


if __name__ == "__main__":
    data, tris = make("webspace samples/farm/mabel.py")
    Path(sys.argv[1] if len(sys.argv) > 1 else "mabel.vrm").write_bytes(data)
    print(f"mabel: {len(data) // 1024} KB, {tris} triangles")
