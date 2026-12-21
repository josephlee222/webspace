"""Neon City's life in the base scene (0.4.0 M24-E): the parts space logic
moves, shows and listens to, placed from layout.py's numbers. The rules
are city_rules.py's.

    the maglev's two pods (things), the Sky Deck round the Spire at 180 m
    with its express lift (same-space portals), the plaza's holo fountains
    (a thing the blackout hides), the City Pass kiosk, the lift's call
    button, the substation switch and its lever (a thing), the courier's
    drop point, the 24 data shards (a prop set), the panes, zones,
    interactables, NPCs, the nav graph, spawns, sounds and the HUD

Everything here is in the base scene, so it works whichever districts have
streamed in; what it stands on (a district's street) is checked by the
kit tests (test_citykit.CityLifeTest).
"""

from __future__ import annotations

import json
import random

import numpy as np

import city_rules as cr
import city_sounds
import city_tests
import citykit as ck
import creatures
import layout as L
from spacegen import SpaceScene
from voxel import AIR, VoxelGrid

GENERATOR = "webspace samples/city/generate.py"


class Canvas(ck.Block):
    """Lets citykit recipes draw into one plain VoxelGrid (the plaza, the
    maglev, props): every recipe's colliders and lights are kept, names
    starting with `prefix`, for add_colliders."""

    def __init__(self, g: VoxelGrid, prefix: str) -> None:  # noqa: D107 (no Block grids)
        self.street = self.towers = g
        self.palette = g.palette
        self.colliders, self.hulls, self.lights = [], [], []
        self.rng = random.Random(0)
        self.seed = 0
        self.lit_scale = 1.0
        self.prefix = prefix
        self._names = {}

    @property
    def grids(self) -> list[VoxelGrid]:
        return [self.street]

    def name(self, kind: str) -> str:
        return f"{self.prefix}_{super().name(kind)}"

    def add_colliders(self, scene: SpaceScene) -> None:
        for name, c, size in self.colliders:
            scene.col_box(name, c, size)
        for name, c, pts in self.hulls:
            scene.col_hull(name, c, pts)


def add_life(scene: SpaceScene) -> None:
    pal = scene.pal
    scene.logic.setdefault("things", {})
    _train(scene, pal)
    _sky_deck(scene, pal)
    _plaza(scene, pal)
    _switch(scene, pal)
    _courier(scene, pal)
    _shards(scene, pal)
    _news_gantry(scene)
    _stations(scene)
    _npcs(scene)
    _zones(scene)
    _logic(scene)


# -- the maglev's pods ------------------------------------------------------------

def train_grid(pal, axis: str) -> VoxelGrid:
    """A two-car pod TRAIN_LEN long running along `axis`, its floor at the
    grid's y 0 (the track's top): white shell, a lit window band broken by
    pillars, cyan underglow, headlights at both ends."""
    h = L.TRAIN_LEN / 2
    lo, hi = (-h, 0.0, -1.25), (h, 3.5, 1.25)
    if axis == "z":
        lo, hi = (lo[2], lo[1], lo[0]), (hi[2], hi[1], hi[0])
    g = VoxelGrid(lo, hi, 0.25, pal)

    def box(a, b, fill):  # (along, y, across) to the grid's axes
        if axis == "x":
            g.box(a, b, fill)
        else:
            g.box((a[2], a[1], a[0]), (b[2], b[1], b[0]), fill)

    box((-h + 0.5, 0.5, -1.25), (h - 0.5, 3.0, 1.25), "white")
    for e in (-h, h - 0.5):  # the noses
        box((e, 0.75, -1.0), (e + 0.5, 2.75, 1.0), "white")
        box((e, 2.0, -0.75), (e + 0.5, 2.75, 0.75), "glass")
        for k in (-0.75, 0.25):
            box((e, 1.0, k), (e + 0.5, 1.5, k + 0.5), "head")
    box((-h + 0.5, 3.0, -1.0), (h - 0.5, 3.25, 1.0), "metal")
    box((-h + 0.75, 1.5, -1.25), (h - 0.75, 2.5, 1.25), "win_white")
    box((-h + 0.75, 1.5, -1.0), (h - 0.75, 2.5, 1.0), "white")  # the band only on the sides
    for t in np.arange(-h + 2.0, h - 1.0, 2.0):  # window pillars
        box((float(t), 1.5, -1.25), (float(t) + 0.25, 2.5, 1.25), "white")
    box((-0.25, 0.5, -1.25), (0.25, 3.25, 1.25), "metal_d")  # between the cars
    box((-h + 1.0, 0.25, -1.0), (h - 1.0, 0.5, 1.0), ck.neon("cyan", "flat"))
    box((-h + 0.5, 0.75, -1.25), (h - 0.5, 1.0, 1.25), ck.neon("pink", "flat"))
    box((-h + 0.5, 0.75, -1.0), (h - 0.5, 1.0, 1.0), "white")
    return g


def _train(scene: SpaceScene, pal) -> None:
    for pod, axis in (("train_x", "x"), ("train_z", "z")):
        scene.add_prop(pod, train_grid(pal, axis), L.TRAIN_AT[pod])
    scene.logic["things"]["train_x"] = {"nodes": ["train_x"], "visible": False}
    scene.logic["things"]["train_z"] = {"nodes": ["train_z"]}


# -- the Sky Deck and its lift --------------------------------------------------------

def deck_grid(pal) -> tuple[VoxelGrid, Canvas]:
    """A ring of floor round the Spire's core at SKY_DECK with an open
    balustrade capped in cyan, a halo of neon under its edge, benches and
    the SKY DECK sign over the lift."""
    y, o, c = L.SKY_DECK, L.DECK_OUT, L.DECK_CORE
    g = VoxelGrid((-o, y - 0.5, -o), (o, y + 6.0, o), 0.25, pal)
    blk = Canvas(g, "deck")
    g.box((-o, y - 0.5, -o), (o, y, o), "tile")
    g.box((-c, y - 0.5, -c), (c, y + 6.0, c), AIR)  # the core (the Spire's own grid)
    g.box((-o, y - 0.5, -o), (o, y - 0.25, o), "metal_d")
    # The edge: a halo under it and an open balustrade on it (posts and a
    # rail, no glass: the city is seen down through it; the deck's
    # colliders keep people in).
    for k in (-o, o - 0.25):
        for lo, hi in (((-o, k), (o, k + 0.25)), ((k, -o), (k + 0.25, o))):
            g.box((lo[0], y - 0.5, lo[1]), (hi[0], y - 0.25, hi[1]), ck.neon("cyan", "flat"))
            g.box((lo[0], y + 1.0, lo[1]), (hi[0], y + 1.25, hi[1]), ck.neon("cyan", "flat"))
        for t in range(int(-o), int(o) + 1, 2):
            t = min(max(float(t), -o), o - 0.25)
            for x, z in ((t, k), (k, t)):
                g.box((x, y, z), (x + 0.25, y + 1.0, z + 0.25), "metal_d")
    for sx in (-1, 1):  # benches looking out east and west
        x = sx * (o - 1.5)
        g.box((x - 0.25, y + 0.25, -1.5), (x + 0.25, y + 0.5, 1.5), "wood")
        for t in (-1.25, 1.0):
            g.box((x - 0.25, y, t), (x + 0.25, y + 0.25, t + 0.25), "metal_d")
        blk.collide("bench", (x - 0.25, y, -1.5), (x + 0.25, y + 0.5, 1.5))
    ck.board_sign(blk, "SKY DECK", ck.neon("pink"), 0.0, c, y + 4.0, "s")
    return g, blk


def _sky_deck(scene: SpaceScene, pal) -> None:
    g, blk = deck_grid(pal)
    y, o, c = L.SKY_DECK, L.DECK_OUT, L.DECK_CORE
    for name, (x0, z0, x1, z1) in (("n", (-o, -o, o, -c)), ("s", (-o, c, o, o)), ("w", (-o, -c, -c, c)),
                                   ("e", (c, -c, o, c))):
        scene.col_box(f"deck_floor_{name}", ((x0 + x1) / 2, y - 0.25, (z0 + z1) / 2), (x1 - x0, 0.5, z1 - z0))
    for name, (x0, z0, x1, z1) in (("n", (-o, -o, o, -o + 0.25)), ("s", (-o, o - 0.25, o, o)),
                                   ("w", (-o, -o, -o + 0.25, o)), ("e", (o - 0.25, -o, o, o))):
        scene.col_box(f"deck_rail_{name}", ((x0 + x1) / 2, y + 1.25, (z0 + z1) / 2), (x1 - x0, 2.5, z1 - z0))
    blk.add_colliders(scene)
    scene.add_voxels("sky_deck_floor", g)
    door = {"frame": "door", "surface": "shimmer", "color": "#19f0ff", "transition": "iris", "enter_sound": "bell",
            "sound": "hum"}
    scene.link("sky_lift", "#sky_deck", L.LIFT_DOOR, yaw=0.0, title="Sky Deck", size=(2.4, 3.2, 0.4),
               style={**door, "label": "Sky Deck express"})
    scene.link("deck_lift", "#spire_lobby", L.DECK_DOOR, yaw=0.0, title="Spire lobby", size=(2.4, 3.2, 0.4),
               style={**door, "label": "Down to the plaza"})
    scene.logic.setdefault("portals", {})["sky_lift"] = {}
    panel = VoxelGrid((-0.25, -0.375, -0.125), (0.25, 0.375, 0.0), 0.125, pal)
    panel.box((-0.25, -0.375, -0.125), (0.25, 0.375, 0.0), "metal_d")
    panel.box((-0.125, -0.125, -0.125), (0.125, 0.125, -0.0), ck.neon("cyan", "pulse"))
    scene.add_prop("lift_panel", panel, L.LIFT_CALL)


# -- the plaza: holo fountains, the City Pass kiosk -------------------------------------

def _plaza(scene: SpaceScene, pal) -> None:
    holos = []
    for i, (cx, cz) in enumerate(L.FOUNTAINS):
        g = VoxelGrid((-0.5, 0.0, -0.5), (0.5, 6.0, 0.5), 0.25, pal)
        g.cylinder((0, 0, 0), 0.5, 6.0, "holo_cyan" if (cx > 0) == (cz > 0) else "holo_pink")
        scene.add_prop(f"holo_{i}", g, (cx, 1.25, cz))
        holos.append(f"holo_{i}")
    scene.logic["things"]["plaza_glow"] = {"nodes": holos}
    k = VoxelGrid((-0.5, 0.0, -0.375), (0.5, 2.25, 0.375), 0.125, pal)
    k.box((-0.25, 0.0, -0.25), (0.25, 1.0, 0.25), "metal_d")
    k.box((-0.5, 1.0, -0.125), (0.5, 2.0, 0.125), "metal_d")
    k.box((-0.375, 1.125, 0.125), (0.375, 1.875, 0.25), "holo_cyan")  # the screen, facing the arrivals (+Z)
    k.box((-0.5, 2.0, -0.125), (0.5, 2.125, 0.125), ck.neon("pink", "flat"))
    scene.add_prop("pass_kiosk", k, L.KIOSK)


# -- the substation switch (F6) ------------------------------------------------------------

def _switch(scene: SpaceScene, pal) -> None:
    g = VoxelGrid((-0.5, 0.0, -0.375), (0.5, 2.375, 0.375), 0.125, pal)
    g.box((-0.125, 0.0, -0.125), (0.125, 1.0, 0.125), "metal")
    g.box((-0.375, 1.0, -0.25), (0.375, 2.0, 0.25), "metal_d")
    g.box((-0.375, 1.75, -0.25), (0.375, 1.875, -0.125), ck.neon("amber", "flat"))
    g.box((-0.125, 2.0, -0.125), (0.125, 2.25, 0.125), ck.neon("green", "pulse"))
    scene.add_prop("power_switch", g, L.SWITCH_AT)
    lever = VoxelGrid((-0.0625, 0.0, -0.5), (0.0625, 0.25, 0.0), 0.0625, pal)
    lever.box((-0.0625, 0.0625, -0.375), (0.0625, 0.1875, 0.0), "rail")
    lever.box((-0.0625, 0.0, -0.5), (0.0625, 0.25, -0.375), ck.neon("red", "flat"))
    sx, sy, sz = L.SWITCH_AT
    scene.add_prop("switch_lever", lever, (sx, sy + 1.5, sz - 0.25))
    scene.logic["things"]["switch_lever"] = {"nodes": ["switch_lever"]}


# -- the courier's drop point (D2) -------------------------------------------------------

def _courier(scene: SpaceScene, pal) -> None:
    p = L.COURIER_PAD
    g = VoxelGrid((-p, 0.0, -p), (p, 32.0, p), 0.125, pal)
    blk = Canvas(g, "courier")
    g.box((-p, 0.0, -p), (p, 0.125, p), "metal_d")
    g.box((-p + 0.25, 0.0, -p + 0.25), (p - 0.25, 0.125, p - 0.25), AIR)
    g.box((-p + 0.25, 0.0, -p + 0.25), (p - 0.25, 0.125, p - 0.25), ck.neon("amber", "pulse"))
    g.box((-p + 0.5, 0.0, -p + 0.5), (p - 0.5, 0.125, p - 0.5), "metal_d")
    g.box((-0.25, 0.125, -0.25), (0.25, 32.0, 0.25), "holo_cyan")  # a beam to find it by
    g.box((p - 0.25, 0.0, p - 0.25), (p, 2.5, p), "metal")
    for facing in ("n", "s"):  # one board, read from both sides
        ck.board_sign(blk, "DROP", ck.neon("amber"), 0.0, p - 0.25, 2.0, facing, scale=0.125)
    scene.add_prop("courier_pad", g, L.COURIER_DROP)


# -- the data shards ------------------------------------------------------------------------

def shard_models(pal) -> dict[str, VoxelGrid]:
    """`shard`: a cyan crystal floating over a small base; `spent`: the base."""
    out = {}
    for name in ("shard", "spent"):
        g = VoxelGrid((-0.375, 0.0, -0.375), (0.375, 1.5, 0.375), 0.125, pal)
        g.cylinder((0, 0, 0), 0.3, 0.125, "metal_d")
        g.cylinder((0, 0, 0), 0.125, 0.125, ck.neon("cyan", "flat") if name == "shard" else "metal")
        if name == "shard":
            c = (np.arange(g.shape[0]) + 0.5) * g.voxel + g.lo[0]
            y = (np.arange(g.shape[1]) + 0.5) * g.voxel + g.lo[1]
            X, Y, Z = np.meshgrid(c, y, c, indexing="ij")
            crystal = np.abs(X) + np.abs(Z) + np.abs(Y - 0.95) * 0.55 <= 0.3
            g.v[crystal] = pal[ck.neon("cyan")]
        out[name] = g
    return out


def _shards(scene: SpaceScene, pal) -> None:
    scene.prop_set("shards", shard_models(pal), positions=[p for p, _label in L.SHARDS], initial="shard",
                   labels=[label for _p, label in L.SHARDS], prompts={"shard": "Take"}, range=2.5)


# -- Corporate Row's news gantry (E3) ---------------------------------------------------------

def _news_gantry(scene: SpaceScene) -> None:
    w, h = L.NEWS_SIZE
    x, y, z = L.NEWS_AT
    scene.pane("news", (x, y, z + 0.3), (w, h))


# -- stations, panes on them ----------------------------------------------------------------

def _stations(scene: SpaceScene) -> None:
    for st in L.STATIONS:
        s = L.station(st[0])
        scene.pane("metro", s["pane"], (1.6, 1.1), yaw=s["pane_yaw"])
        scene.spawn(f"station_{st[0]}", f"{s['title']} station", s["spawn"], s["look"])
        lo, hi = s["zone"]
        scene.zone(f"platform_{st[0]}", lo, hi)
    scene.spawn("spire_lobby", "Spire lobby", L.SPAWN_LOBBY, 180.0)
    scene.spawn("sky_deck", "Sky Deck", L.SPAWN_DECK, 180.0)
    scene.pane("deck", L.DECK_PANE, (1.6, 1.0))
    scene.pane("arcade", L.ARCADE_BOARD, (2.4, 1.8), yaw=90.0)


# -- NPCs -----------------------------------------------------------------------------------

def _npcs(scene: SpaceScene) -> None:
    scene.npc("guide", L.GUIDE_HOME, yaw=L.GUIDE_YAW, title="Vex", avatar="builtin:cy", prompt="Talk", range=3,
              notice=5, look_at_players=True, speed=cr.GUIDE_SPEED)
    scene.npc("chef", L.CHEF_HOME, yaw=L.CHEF_YAW, title="Mei", avatar="builtin:dee", prompt="Noodles", range=3,
              notice=4, look_at_players=True)
    scene.npc("robot", L.ROBOT_LOOP[0], yaw=0.0, title="Patrol bot", model="npcs/robot.glb", speed=1.6, notice=3)
    scene.npc("musician", L.MUSICIAN_HOME, yaw=0.0, title="Jin", avatar="builtin:bo", prompt="Tip 1 credit",
              range=3, look_at_players=True)
    for name, coat, at in L.CATS:
        scene.npc(name, at, model=f"npcs/cat_{coat}.glb", prompt="Pet", range=1.8, speed=0.8)
    for name, title, avatar, at in L.WANDERERS:
        scene.npc(name, at, title=title, avatar=avatar, speed=1.2)
    scene.nav = L.nav_graph()


# -- zones and interactables ------------------------------------------------------------------

def _zones(scene: SpaceScene) -> None:
    for name, _key, _title, lo, hi in cr.zone_names():
        scene.zone(name, lo, hi)
    scene.zone("club", *L.CLUB)
    scene.zone("sky_deck", *L.DECK_ZONE)
    x, y, z = L.COURIER_DROP
    p = L.COURIER_PAD
    scene.zone("courier_drop", (x - p, y - 1.0, z - p), (x + p, y + 3.0, z + p))
    scene.interactable("pass_kiosk", (L.KIOSK[0], 1.2, L.KIOSK[2]), 2.5, "City Pass", ["pass_kiosk"])
    scene.interactable("lift_call", L.LIFT_CALL, 2.0, "Call the lift", ["lift_panel"])
    sx, _sy, sz = L.SWITCH_AT
    scene.interactable("power_switch", (sx, 1.5, sz - 0.3), 2.5, "Throw the switch", ["power_switch", "switch_lever"])
    scene.interactable("vending", L.VENDING_AT, 2.0, "Buy a drink")
    scene.interactable("arcade", L.ARCADE_AT, 2.5, "High scores")


def _logic(scene: SpaceScene) -> None:
    lamps = [lt["name"] for lt in scene.lights if lt["name"].startswith("plaza_lamp_")]
    scene.logic["lights"] = {"plaza_lamps": {"nodes": lamps}}
    scene.logic["sounds"] = city_sounds.logic_sounds()
    scene.logic["hud"] = cr.HUD
    scene.logic["min_app"] = "0.3.0"  # prop sets and NPCs
    panes = scene.logic.setdefault("panes", {})
    for name in ("metro", "deck", "arcade", "news"):
        panes[name] = {"document": f"panes/{name}.json", "visible": True}
    panes["chef_chat"] = {"document": "panes/chef_chat.json", "style": "dialogue", "npc": "chef"}
    panes["guide_chat"] = {"document": "panes/guide_chat.json", "style": "dialogue", "npc": "guide"}
    panes["pass"] = {"document": "panes/pass.json"}
    for name, doc in cr.PANES.items():
        scene.logic_files[f"panes/{name}.json"] = _json(doc)
    scene.logic_files["logic/rules.json"] = _json(cr.RULES)
    scene.logic_files.update(cr.files())
    scene.logic_files.update(city_tests.files())
    scene.logic_files.update(city_sounds.files())
    scene.logic_files.update(creatures.files(GENERATOR))


def _json(doc) -> bytes:
    return (json.dumps(doc, indent=2) + "\n").encode()
