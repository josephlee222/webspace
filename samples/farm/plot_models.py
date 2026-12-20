"""The farm plot's looks (v0.3 M18.8): the prop set `plots` shows one of
these small voxel models on each plot, and the set `fields` one of the
two signs at each field's gate.

    fallow               untilled grass (a field nobody has claimed)
    locked               the grass with a "for sale" sign (a gold coin):
                         a plot of the field's farmer they haven't bought
    soil                 a tilled bed: three ridges of dark earth
    <crop>_sprout        the bed with seedlings
    <crop>_growing       half grown
    <crop>_ripe          ready to harvest

Each model is a 1.625 m bed in 12.5 cm cubes whose point (0, 0, 0) is the
plot's centre on the ground, at most 1 500 triangles (it is drawn once per
plot). Crops: carrot (nine feathery tufts, orange shoulders when ripe),
tomato (four staked vines with red fruit), pumpkin (one big pumpkin on a
spreading vine) and sunflower (four tall stalks with yellow heads facing
south, the way visitors arrive).
"""

from __future__ import annotations

from voxel import Palette, VoxelGrid, hash3

V = 0.125
HALF = 0.8125  # 13 cubes: the middle cube is centred on the plot point
BED = 0.25  # bed height (ridges); furrows are one cube lower

COLOURS = {
    "earth": "#7a5236", "earth_d": "#634229", "earth_l": "#8e6142", "grass": "#93c46f", "grass_d": "#7fb35f",
    "post": "#8b6343", "sign_face": "#e9d6a6", "coin": "#f2c14e", "coin_d": "#d9a23a",
    "leaf": "#6fb35a", "leaf_d": "#4f9444", "leaf_l": "#8fcd6c", "stem": "#5d8f3c",
    "carrot": "#f08a2e", "tomato": "#e2463a", "tomato_g": "#a8cf5a", "stake": "#b48a5e",
    "pumpkin": "#f0902c", "pumpkin_d": "#d4741f", "pumpkin_g": "#9ccf5f", "petal": "#f8cf3a", "seeds": "#6b4423",
}

# Where plants stand: on the three ridges (x = -0.5, 0, 0.5).
NINE = [(x, z) for z in (-0.5, 0.0, 0.5) for x in (-0.5, 0.0, 0.5)]
FOUR = [(x, z) for z in (-0.375, 0.375) for x in (-0.5, 0.5)]


def add_palette(p: Palette) -> None:
    """Adds these colours to a palette (the farm's own, shared with the
    scene). A name the scene already uses must mean the same colour, or a
    model would quietly take the scene's."""
    for name, hexc in COLOURS.items():
        if name not in p.names:
            p.add(name, hexc)
        elif p.hex[p.names[name]] != hexc.lower():
            raise ValueError(f"colour {name!r} is {p.hex[p.names[name]]} in the scene, {hexc} here: rename one")


def _grid(pal: Palette, height: float) -> VoxelGrid:
    return VoxelGrid((-HALF, 0.0, -HALF), (HALF, height, HALF), V, pal)


def _bed(g: VoxelGrid) -> None:
    """Tilled soil: ridges along z at x = -0.5, 0, 0.5, furrows between."""
    g.box((-HALF, 0, -HALF), (HALF, BED - V, HALF), "earth_d")
    for x in (-0.5, 0.0, 0.5):
        g.box((x - 0.1875, BED - V, -HALF + V), (x + 0.1875, BED, HALF - V), "earth")
    g.region((-HALF, BED - V, -HALF), (HALF, BED, HALF),
             lambda u, v, w: hash3(u, v, w, 3) % 7 == 0, "earth_l", mode="replace")


def _tuft(g: VoxelGrid, x: float, z: float, h: float, colour: str = "leaf") -> None:
    g.box((x - V / 2, BED, z - V / 2), (x + V / 2, BED + h, z + V / 2), colour)
    if h > 2 * V:
        g.box((x - 1.5 * V, BED + h - V, z - V / 2), (x + 1.5 * V, BED + h, z + V / 2), colour)
        g.box((x - V / 2, BED + h - V, z - 1.5 * V), (x + V / 2, BED + h, z + 1.5 * V), colour)


def _grass(g: VoxelGrid) -> None:
    g.box((-HALF, 0, -HALF), (HALF, V, HALF), "grass")
    g.region((-HALF, 0, -HALF), (HALF, V, HALF), lambda u, v, w: hash3(u, 0, w, 5) % 4 == 0, "grass_d",
             mode="replace")


def fallow(pal: Palette) -> VoxelGrid:
    g = _grid(pal, 2 * V)
    _grass(g)
    # a few tufts, so an unclaimed field reads as resting ground
    for x, z in ((-0.5, -0.375), (0.375, 0.25), (-0.125, 0.5)):
        g.box((x, V, z), (x + V, 2 * V, z + V), "grass_d")
    return g


def locked(pal: Palette) -> VoxelGrid:
    g = _grid(pal, 1.25)
    _grass(g)
    # a post with a board facing south (+Z), a gold coin painted on it
    g.box((0.375, V, 0.5), (0.5, 1.0, 0.625), "post")
    g.box((0.0, 0.625, 0.625), (0.875, 1.125, 0.75), "sign_face")
    g.extrude([".##.", "#..#", "#..#", ".##."], {"#": "coin_d"}, at=(0.1875, 0.625, 0.75), plane="xy")
    g.extrude(["##", "##"], {"#": "coin"}, at=(0.3125, 0.75, 0.75), plane="xy")
    return g


def soil(pal: Palette) -> VoxelGrid:
    g = _grid(pal, BED)
    _bed(g)
    return g


def _carrot(g: VoxelGrid, stage: int) -> None:
    for i, (x, z) in enumerate(NINE):
        if stage == 0:
            _tuft(g, x, z, V)
        else:
            _tuft(g, x, z, (2 if stage == 1 else 3) * V, ("leaf", "leaf_l")[i % 2])
            if stage == 2:
                g.box((x - V, BED - V, z - V), (x + V, BED, z + V), "carrot")


def _tomato(g: VoxelGrid, stage: int) -> None:
    for i, (x, z) in enumerate(FOUR):
        if stage == 0:
            _tuft(g, x, z, 2 * V)
            continue
        top = 0.625 if stage == 1 else 1.0
        g.box((x - V / 2, BED, z + 1.5 * V), (x + V / 2, BED + top + V, z + 2.5 * V), "stake")
        g.ellipsoid((x, BED + top / 2, z), (0.25, top / 2, 0.22), "leaf_d", holes=0.25, seed=i)
        g.ellipsoid((x, BED + top / 2, z), (0.25, top / 2, 0.22), "leaf", mode="replace")
        if stage == 2:
            for j, (dx, dy, dz) in enumerate(((-0.125, 0.25, -0.125), (0.125, 0.5, -0.125), (0.0, 0.75, 0.0),
                                              (-0.125, 0.625, 0.125))):
                if dy < top:
                    g.box((x + dx - V / 2, BED + dy, z + dz - 0.25), (x + dx + V / 2, BED + dy + V, z + dz - 0.125),
                          "tomato")
        else:
            g.box((x - V / 2, BED + 0.375, z - 0.25), (x + V / 2, BED + 0.5, z - 0.125), "tomato_g")


def _pumpkin(g: VoxelGrid, stage: int) -> None:
    if stage == 0:
        _tuft(g, 0.0, 0.0, 2 * V)
        _tuft(g, 0.5, 0.25, V)
        return
    # vines along the ridges with broad leaves
    for x in (-0.5, 0.5):
        g.box((x - V / 2, BED, -0.625), (x + V / 2, BED + V, 0.625), "stem")
    for x, z in ((-0.5, -0.5), (0.5, 0.25), (-0.5, 0.5), (0.5, -0.5)):
        g.box((x - 0.1875, BED + V, z - 0.1875), (x + 0.1875, BED + 2 * V, z + 0.1875), "leaf")
    r = 0.25 if stage == 1 else 0.4375
    colour = "pumpkin_g" if stage == 1 else "pumpkin"
    g.ellipsoid((0.0, BED + r * 0.8, 0.0), (r, r * 0.8, r), colour)
    if stage == 2:
        g.region((-r, BED, -r), (r, BED + 2 * r, r),
                 lambda u, v, w: (u % 3 == 0) | (w % 3 == 0), "pumpkin_d", mode="replace")
        g.box((-V / 2, BED + 1.6 * r, -V / 2), (V / 2, BED + 1.6 * r + 2 * V, V / 2), "stem")


def _sunflower(g: VoxelGrid, stage: int) -> None:
    for i, (x, z) in enumerate(FOUR):
        if stage == 0:
            _tuft(g, x, z, 2 * V)
            continue
        h = 0.75 if stage == 1 else 1.5
        g.box((x - V / 2, BED, z - V / 2), (x + V / 2, BED + h, z + V / 2), "stem")
        g.box((x - 0.1875, BED + h * 0.45, z - V / 2), (x + 0.1875, BED + h * 0.45 + V, z + V / 2), "leaf")
        if stage == 1:
            g.box((x - V, BED + h, z - V), (x + V, BED + h + 2 * V, z + V), "leaf_l")
        else:
            # a head facing south: petals around a brown middle
            g.box((x - 0.25, BED + h - 0.125, z + V / 2), (x + 0.25, BED + h + 0.375, z + 1.5 * V), "petal")
            g.box((x - V, BED + h, z + 1.5 * V), (x + V, BED + h + 0.25, z + 2.5 * V), "seeds")


CROP_DRAW = {"carrot": _carrot, "tomato": _tomato, "pumpkin": _pumpkin, "sunflower": _sunflower}
HEIGHT = {"carrot": 0.75, "tomato": 1.5, "pumpkin": 1.25, "sunflower": 2.0}


def crop(pal: Palette, kind: str, stage: int) -> VoxelGrid:
    g = _grid(pal, HEIGHT.get(kind, 2.0))
    _bed(g)
    CROP_DRAW[kind](g, stage)
    return g


def field_sign(pal: Palette, taken: bool, held: bool = False) -> VoxelGrid:
    """A field's sign by its gate: a board on two posts, the same from both
    sides (its label says whose field it is). Free fields wear a cream board
    with a gold rim, claimed ones a dark wooden board, and ones held for a
    farmer who stepped away the dark board with the gold rim (0.4.0 R.12)."""
    add_palette(pal)
    g = VoxelGrid((-0.75, 0.0, -0.125), (0.75, 1.5, 0.125), V, pal)
    for x in (-0.625, 0.5):
        g.box((x, 0, -V / 2), (x + V, 1.5, V / 2), "post")
    face, rim = ("earth_l", "earth_d") if taken else ("sign_face", "coin")
    if held:
        face, rim = "earth_l", "coin"
    g.box((-0.75, 0.75, -V), (0.75, 1.375, V), rim)
    g.box((-0.625, 0.875, -V), (0.625, 1.25, V), face)
    return g


def signs(pal: Palette) -> dict[str, VoxelGrid]:
    """The models of the field signs' set."""
    return {"free": field_sign(pal, False), "taken": field_sign(pal, True),
            "held": field_sign(pal, True, held=True)}


def models(pal: Palette, crops, stages) -> dict[str, VoxelGrid]:
    """Every model of the plots' set: fallow, locked, soil, then each
    crop's stages."""
    add_palette(pal)
    out = {"fallow": fallow(pal), "locked": locked(pal), "soil": soil(pal)}
    for c in crops:
        if c not in CROP_DRAW:
            raise ValueError(f"crop {c!r} has no look: add a drawing to plot_models.CROP_DRAW")
        for i, s in enumerate(stages):
            out[f"{c}_{s}"] = crop(pal, c, i)
    return out
