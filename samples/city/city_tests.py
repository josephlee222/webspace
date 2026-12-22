"""Neon City's logic tests (0.4.0 M24-E): `wsd logic test` scripts that
play every part of the city's rules with fake visitors, written by
generate.py to logic/tests/*.json from layout.py's numbers (so a moved
shard or station keeps its test). `python tools/build.py test logic --city`
runs them (the city CI job does, after generating the city).

    train     the loop's phases, a lap's length, platform toasts, metro rides
    blackout  the surge, the flicker, the held train, the switch, the
              power coming back by itself, the lift closed meanwhile
    shards    all 24 found once each (the bonus), a taken shard gone for
              30 s, everything still there after a restart
    courier   noodles bought with the stepper, a run made in time (the best
              saved and on the board), one too slow, the warning
    zones     every district's toast and first-visit credits, the club's
              music, the Sky Deck's counter
    npcs      Vex leads to the lift and walks home, Mei greets, the robot
              patrols, Jin takes a tip, a cat, the vending machine, the City
              Pass kiosk, the news ticker
"""

from __future__ import annotations

import json

import city_rules as cr
import layout as L

START = cr.START_CREDITS
TOAST_GAP = 1.1


def _move(who: str, p) -> dict:
    return {"move": who, "to": [round(float(v), 2) for v in p]}


def _go(who: str, p) -> list:
    """A move, then time for its toasts (each visitor gets 2 a second)."""
    return [_move(who, p), {"wait": TOAST_GAP}]


def _exp(who: str | None, values: dict) -> dict:
    step = {"expect": values}
    if who:
        step["who"] = who
    return step


def _note(text: str) -> dict:
    return {"note": text}


def train() -> list:
    phases = cr.train_phases()
    to_stacks = sum(s for _a, s in phases[:3])
    lap = sum(s for _a, s in phases)
    stacks = L.station("stacks")
    return [
        _note("The train dwells at Market, runs to the north-west corner, turns and stops at Stacks"),
        {"join": "ada"},
        _exp(None, {"train_step": 0, "train_at": "market", "train_note": "At Market, next stop Stacks"}),
        _move("ada", stacks["spawn"]),
        _exp("ada", {"player.platform": "stacks"}),
        {"wait": L.DWELL + 0.05},
        _exp(None, {"train_step": 1, "train_at": ""}),
        {"wait": round(to_stacks - L.DWELL, 3)},
        _exp(None, {"train_step": 3, "train_at": "stacks"}),
        _note(f"A lap is {lap:g} s: the train is back at Stacks"),
        {"wait": round(lap, 3)},
        _exp(None, {"train_step": 3, "train_at": "stacks"}),
        _note("The metro pane rides to another station"),
        {"press": "metro", "button": "ride", "value": "canal", "who": "ada"},
        {"press": "metro", "button": "pass", "who": "ada"},
        _move("ada", (0, 0.25, 22)),
        _exp("ada", {"player.platform": ""}),
    ]


def blackout() -> list:
    sx, sy, sz = L.SWITCH_AT
    at_switch = (sx, sy, sz - 1.0)
    return [
        _note("Every 15 minutes a surge cuts the plaza's power until someone throws the switch"),
        {"join": "ada"},
        _move("ada", at_switch),
        {"interact": "power_switch", "who": "ada"},
        _exp(None, {"blackout": False}),
        _exp("ada", {"player.credits": START + cr.VISIT_CREDITS}),
        {"wait": L.SURGE_SECONDS + 0.05},
        _exp(None, {"blackout": True, "timer.running('restore')": True}),
        {"wait": cr.FLICKS * cr.FLICK_SECONDS + 0.5},
        _exp(None, {"flick": cr.FLICKS, "timer.running('flicker')": False}),
        _note("The train holds at its next stop while the power is out"),
        {"wait": 30},
        _exp(None, {"train_held": True, "train_note": "Stopped: the power is out", "timer.running('train')": False}),
        {"press": "metro", "button": "ride", "value": "market", "who": "ada"},
        {"interact": "power_switch", "who": "ada"},
        _exp(None, {"blackout": False, "train_held": False, "timer.running('train')": True,
                    "timer.running('surge')": True}),
        _exp("ada", {"player.credits": START + cr.VISIT_CREDITS + cr.SWITCH_CREDITS}),
        {"wait": 2},
        _exp(None, {"timer.running('train')": True}),
        _note("With nobody at the switch the power comes back by itself"),
        _move("ada", (L.LIFT_CALL[0], 0.25, L.LIFT_CALL[2] + 1.0)),
        {"wait": L.SURGE_SECONDS + 0.05},
        _exp(None, {"blackout": True}),
        {"interact": "lift_call", "who": "ada"},
        {"wait": L.BLACKOUT_SECONDS},
        _exp(None, {"blackout": False}),
        {"interact": "lift_call", "who": "ada"},
    ]


def shards() -> list:
    steps = [_note("Ada finds all 24 shards; each counts once, and the bonus comes with the last"),
             {"join": "ada"}]
    for i, (p, _label) in enumerate(L.SHARDS):
        steps += [*_go("ada", p), {"interact": "shards", "index": i, "who": "ada"}, {"wait": TOAST_GAP}]
    credits = START + len(L.SHARDS) * cr.SHARD_CREDITS + cr.ALL_SHARDS_CREDITS + len(L.DISTRICTS) * cr.VISIT_CREDITS \
        + cr.DECK_CREDITS
    steps += [
        _exp("ada", {"player.shards_found": len(L.SHARDS), "len(keys(player.found))": len(L.SHARDS),
                     "player.credits": credits, "len(keys(player.visited))": len(L.DISTRICTS)}),
        _move("ada", L.SHARDS[0][0]),
        {"wait": L.SHARD_BACK_SECONDS + 0.1},
        {"interact": "shards", "index": 0, "who": "ada"},
        _exp("ada", {"player.shards_found": len(L.SHARDS), "player.credits": credits}),
        _note("A taken shard is gone for everyone for 30 s"),
        {"join": "bo"},
        {"join": "cy"},
        _move("bo", L.SHARDS[1][0]),
        _move("cy", L.SHARDS[1][0]),
        {"interact": "shards", "index": 1, "who": "bo"},
        {"interact": "shards", "index": 1, "who": "cy"},
        _exp("bo", {"player.shards_found": 1, "player.found": {"1": L.SHARDS[1][1]}}),
        _exp("cy", {"player.shards_found": 0}),
        {"wait": L.SHARD_BACK_SECONDS + 0.1},
        {"interact": "shards", "index": 1, "who": "cy"},
        _exp("cy", {"player.shards_found": 1}),
        _note("Shards, credits and districts are saved"),
        {"restart": True},
        {"join": "ada"},
        _exp("ada", {"player.shards_found": len(L.SHARDS), "player.credits": credits,
                     "len(keys(player.visited))": len(L.DISTRICTS)}),
    ]
    return steps


def courier() -> list:
    near_chef = (L.CHEF_HOME[0] - 1.0, L.CHEF_HOME[1], L.CHEF_HOME[2] - 1.0)
    credits = START + cr.VISIT_CREDITS - 2 * cr.NOODLE_PRICE
    spare = int(L.COURIER_SECONDS - 30.5)
    after = credits + cr.VISIT_CREDITS + cr.DELIVERY_CREDITS + spare // 10
    return [
        _note("Mei sells noodles with a stepper and sends Ada on a run to the Stacks drop"),
        {"join": "ada"},
        *_go("ada", near_chef),
        _exp("ada", {"player.chef_greeted": True}),
        {"interact": "chef", "who": "ada"},
        {"press": "chef_chat", "button": "buy", "value": "2", "who": "ada"},
        _exp("ada", {"player.credits": credits, "player.noodles": 2}),
        {"wait": TOAST_GAP},
        {"press": "chef_chat", "button": "buy", "value": str(cr.NOODLES_MAX), "who": "ada"},
        _exp("ada", {"player.credits": credits, "player.noodles": 2}),
        {"press": "chef_chat", "button": "deliver", "who": "ada"},
        _exp("ada", {"player.courier": True, "player.courier_to": "Stacks drop",
                     "timer.running('courier', player.key)": True}),
        {"wait": 30.5},
        _move("ada", L.COURIER_DROP),
        _exp("ada", {"player.courier": False, "player.courier_best": spare, "player.credits": after,
                     "timer.running('courier', player.key)": False}),
        _exp(None, {"deliveries": 1}),
        _note("A second run, slower: the best stays"),
        *_go("ada", near_chef),
        {"interact": "chef", "who": "ada"},
        {"press": "chef_chat", "button": "deliver", "who": "ada"},
        {"wait": 50.5},
        _move("ada", L.COURIER_DROP),
        _exp("ada", {"player.courier_best": spare}),
        _note("Bo takes too long: warned at 30 s, then the noodles go cold"),
        {"join": "bo"},
        *_go("bo", near_chef),
        {"interact": "chef", "who": "bo"},
        {"press": "chef_chat", "button": "deliver", "who": "bo"},
        {"wait": L.COURIER_SECONDS - cr.COURIER_WARN + 0.1},
        _exp("bo", {"player.courier": True}),
        {"wait": cr.COURIER_WARN},
        _exp("bo", {"player.courier": False, "player.courier_to": "", "player.courier_best": 0}),
        *_go("bo", (L.ARCADE_AT[0], 0.25, L.ARCADE_AT[2] + 1.0)),
        {"interact": "arcade", "who": "bo"},
        _exp("bo", {"len(saved_ranking('courier_best', 5))": 1}),
        {"restart": True},
        {"join": "ada"},
        _exp("ada", {"player.courier_best": spare, "player.noodles": 2, "player.courier": False}),
    ]


def zones() -> list:
    steps = [_note("Each district says hello, with credits the first time"), {"join": "ada"}]
    credits = START
    for key, _title, boxes in L.DISTRICTS:
        (x0, z0), (x1, z1) = boxes[0]
        steps += [*_go("ada", ((x0 + x1) / 2, 0.0, (z0 + z1) / 2 + 3.0)), _exp("ada", {"player.district": key})]
        credits += cr.VISIT_CREDITS
    steps += [
        _exp("ada", {"player.credits": credits, "len(keys(player.visited))": len(L.DISTRICTS)}),
        _move("ada", (0, 0.25, 22)),
        _exp("ada", {"player.credits": credits, "player.district": "spire"}),
        _note("The club plays its beat while you are on its floor"),
        *_go("ada", (-25.0, 0.25, 266.0)),
        _exp("ada", {"player.in_club": True, "timer.running('club_beat', player.key)": True}),
        {"wait": cr.CLUB_BEAT * 2 + 0.1},
        _exp("ada", {"timer.running('club_beat', player.key)": True}),
        _move("ada", (-25.0, 0.25, 250.0)),
        _exp("ada", {"player.in_club": False, "timer.running('club_beat', player.key)": False}),
        _note("The Sky Deck counts who is up there"),
        *_go("ada", L.SPAWN_DECK),
        _exp(None, {"on_deck": 1, "deck_record": 1}),
        _exp("ada", {"player.credits": credits + cr.DECK_CREDITS}),
        {"join": "bo"},
        _move("bo", L.SPAWN_DECK),
        _exp(None, {"on_deck": 2, "deck_record": 2}),
        {"leave": "bo"},
        _exp(None, {"on_deck": 1}),
        {"press": "deck", "button": "down", "who": "ada"},
        _move("ada", L.SPAWN_LOBBY),
        _exp(None, {"on_deck": 0, "deck_record": 2}),
    ]
    return steps


def npcs() -> list:
    guide = L.GUIDE_HOME
    lift = next(at for key, _t, at in L.GUIDE_TRIPS if key == "lift")
    mx, my, mz = L.MUSICIAN_HOME
    return [
        _note("Vex greets newcomers and walks them to the lift"),
        {"join": "ada"},
        *_go("ada", (guide[0], guide[1], guide[2] + 2.0)),
        _exp("ada", {"player.greeted": True}),
        {"interact": "guide", "who": "ada"},
        {"press": "guide_chat", "button": "lead", "value": "lift", "who": "ada"},
        _exp(None, {"guide_mode": "lead"}),
        _move("ada", (lift[0], lift[1], lift[2] + 1.5)),
        {"wait_arrive": "guide"},
        _exp(None, {"guide_mode": "waiting"}),
        {"wait": 5.1},
        _exp(None, {"guide_mode": "back"}),
        {"wait_arrive": "guide"},
        _exp(None, {"guide_mode": "home"}),
        _note("The robot patrols the ring avenue"),
        {"wait": 50},
        _exp(None, {"robot_corner >= 2": True}),
        _note("Jin plays and takes a tip; a cat; a drink; the City Pass; the news"),
        *_go("ada", (mx, my, mz + 1.5)),
        _exp("ada", {"player.credits": START + 2 * cr.VISIT_CREDITS}),
        {"interact": "musician", "who": "ada"},
        _exp("ada", {"player.credits": START + 2 * cr.VISIT_CREDITS - 1}),
        {"wait": cr.MUSIC_SECONDS + 0.1},
        *_go("ada", (L.VENDING_AT[0] + 1.0, 0.0, L.VENDING_AT[2])),
        {"interact": "vending", "who": "ada"},
        _exp("ada", {"player.credits": START + 3 * cr.VISIT_CREDITS - 1 - cr.VEND_PRICE}),
        *_go("ada", L.CATS[0][2]),
        {"interact": "cat_ginger", "who": "ada"},
        *_go("ada", (L.KIOSK[0], L.KIOSK[1], L.KIOSK[2] + 1.5)),
        {"interact": "pass_kiosk", "who": "ada"},
        _exp("ada", {"player.credits": START + 3 * cr.VISIT_CREDITS - 1 - cr.VEND_PRICE}),
        {"press": "pass", "button": "close", "who": "ada"},
        {"interact": "pass_kiosk", "who": "ada"},
        {"press": "pass", "button": "home", "who": "ada"},
        *_go("ada", (L.LIFT_CALL[0], 0.25, L.LIFT_CALL[2] + 1.0)),
        {"interact": "lift_call", "who": "ada"},
        {"wait": cr.NEWS_SECONDS},
        _exp(None, {"news_i >= 1": True}),
    ]


TESTS = {"train": train, "blackout": blackout, "shards": shards, "courier": courier, "zones": zones, "npcs": npcs}


def files() -> dict[str, bytes]:
    """logic/tests/<name>.json for every test, and logic/bots.json."""
    out = {f"logic/tests/{name}.json": (json.dumps({"seed": 1, "steps": make()}, indent=1) + "\n").encode()
           for name, make in TESTS.items()}
    out["logic/bots.json"] = (json.dumps(bots(), indent=2) + "\n").encode()
    return out


def bots() -> dict:
    """logic/bots.json: what each of the load test's bots does, over and
    over (server/cmd/loadbot -play): the City Pass, the lift's button, the
    arcade, noodles and a delivery, a metro ride from the platform next to
    the drop, a shard somewhere in the city (in the order that keeps a
    round short). Places are
    layout.py's points (the shards' in set order, so `index` presses the
    one walked to)."""
    near = (L.CHEF_HOME[0] - 1.0, L.CHEF_HOME[1], L.CHEF_HOME[2] - 1.0)
    pts = {
        "kiosk": [(L.KIOSK[0], L.KIOSK[1], L.KIOSK[2] + 1.2)],
        "lift": [(L.LIFT_CALL[0], 0.25, L.LIFT_CALL[2] + 1.0)],
        "shards": [p for p, _label in L.SHARDS],
        "chef": [near],
        "drop": [L.COURIER_DROP],
        "arcade": [(L.ARCADE_AT[0], 0.25, L.ARCADE_AT[2] + 1.0)],
        "platform": [L.station("stacks")["spawn"]],
    }
    return {
        "format": "webspace-bots/1",
        "note": "loadbot -play (written by generate.py from layout.py): each bot opens its City Pass at the plaza "
                "kiosk, calls the lift, looks at the arcade board, buys noodles from Mei and runs a delivery to "
                "the Stacks drop, rides the metro from the Stacks platform, runs to a data shard and takes it, "
                "again and again (a round is 0.4-1 km, at most about 4 minutes). "
                "Bots walk in straight lines through the city's buildings: the room checks reach, not walls.",
        "start": [0.0, 0.25, 23.0],
        "places": {k: [[round(float(v), 2) for v in p] for p in ps] for k, ps in pts.items()},
        "steps": [
            {"go": "kiosk"}, {"interact": "pass_kiosk"}, {"wait": [1, 2]}, {"press": "pass", "button": "close"},
            {"go": "lift"}, {"interact": "lift_call"},
            {"go": "arcade", "run": True}, {"interact": "arcade"}, {"wait": [1, 2]},
            {"go": "chef", "run": True}, {"interact": "chef"}, {"wait": [0.5, 1.5]},
            {"press": "chef_chat", "button": "buy", "values": ["1", "2"]},
            {"press": "chef_chat", "button": "deliver"},
            {"go": "drop", "run": True}, {"wait": [1, 2]},
            {"go": "platform", "run": True},
            {"press": "metro", "button": "ride", "values": [k[0] for k in L.STATIONS]}, {"wait": [1, 3]},
            {"go": "shards", "run": True}, {"interact": "shards", "index": True}, {"wait": [0.5, 1.5]},
        ],
    }
