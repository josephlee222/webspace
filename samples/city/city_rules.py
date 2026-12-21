"""Neon City's rules and panes (0.4.0 M24-E, docs/logic.md, docs/panes.md),
made from layout.py's numbers. generate.py places the world; this module
writes what the room runs (logic/rules.json, logic/news.json), what the
panes show (panes/*.json) and the HUD.

    train     one maglev runs the loop: a timer steps it through twelve
              phases (dwell at a station, run to a corner, turn and run to
              the next station); two pods, one along X and one along Z,
              swap at the corners; a chime and a toast for the people on
              the platform; it holds at the next stop during a blackout
    metro     a map pane on every platform: where the train is, buttons
              that ride to another station (closed while the power is out)
    lift      the express lift to the Sky Deck is a same-space portal; a
              blackout closes it (the way down stays open); a call button
    blackout  every 15 minutes a surge cuts the plaza's power: its lamps
              flicker out, the holo fountains and the Spire's ring go dark,
              the lift closes, the trains stop, until someone throws the
              switch at the Docks substation (or 3 minutes pass)
    zones     a toast on entering each district (credits the first time),
              club music on the canal club's floor, the Sky Deck's counter
    shards    24 data shards (a prop set): each found once per visitor for
              credits, gone for 30 s once taken, a bonus for all 24
    courier   Mei the noodle chef sends a visitor to the Stacks drop point
              with 90 s on a keyed timer; seconds to spare rank the arcade's
              board (saved)
    NPCs      Vex the guide leads people to four places; Mei; a patrol robot
              round the plaza's ring; Jin the street musician; three cats;
              six people out walking
    panes     metro, chef (a dialogue with a stepper), arcade board, news
              ticker, City Pass (personal: credits, shards found, districts)

Saved per visitor: credits, shards found, districts visited, best
delivery, bowls of noodles. The HUD shows credits and shards, and where
to deliver during a run.
"""

from __future__ import annotations

import layout as L

PANE = "webspace-pane/1"
SHARDS = len(L.SHARDS)
START_CREDITS = 10
NOODLE_PRICE = 3
NOODLES_MAX = 5
VEND_PRICE = 1
SHARD_CREDITS = 5
ALL_SHARDS_CREDITS = 50
VISIT_CREDITS = 2
DECK_CREDITS = 3
SWITCH_CREDITS = 10
DELIVERY_CREDITS = 10
FLICKS = 6  # the plaza's lamps flicker this many times as the power goes
FLICK_SECONDS = 0.35
NEWS_SECONDS = 20
MUSIC_SECONDS = 9
CLUB_BEAT = 4.0  # city_sounds.BEAT_SECONDS: the loop is played again this often
COURIER_WARN = 30  # seconds left when the runner is warned
GUIDE_SPEED = 4.0

NEWS = [
    "Maglev ridership hits a record: four stations, one loop, no waiting",
    "Arcology Stacks rooftop gardens bloom under new grow-lights",
    "Noodle chef Mei: \"Cold noodles are a crime\"",
    "Data shards spotted across the city: collectors race to find all 24",
    "Power grid engineers ask citizens to know where the Docks substation is",
    f"Sky Deck opens late tonight: the view from {L.SKY_DECK:.0f} m is clear",
    "Canal club books a new act: bring your best moves",
    "Corporate Row towers dim their windows for the night shift",
]
DRINKS = ["Neon Fizz", "Cyber Cola", "Glow Tea", "Midnight Melon", "Volt Water"]
ROBOT_LINES = ["Citizen, please keep the streets clean.", "Patrol in progress. Have a pleasant night.",
               "Scanning... all clear.", "Remember: the maglev is the fastest way round the Spire."]
MUSIC_LINES = ["Do you like this one? I wrote it on the night train.", "A tune for the rain!",
               "Clap along if you know it!"]


def _me(text: str) -> dict:
    return {"toast": text, "to": "player.id"}


# --- the maglev -----------------------------------------------------------------

def _wp(i: int) -> tuple[str, tuple[float, float]]:
    return L.WAYPOINTS[i % len(L.WAYPOINTS)]


def _title(key: str) -> str:
    return L.station(key)["title"]


def _leg_seconds(a: int, b: int) -> float:
    (_ka, pa), (_kb, pb) = _wp(a), _wp(b)
    return round(abs(pa[0] - pb[0]) / L.TRAIN_SPEED + abs(pa[1] - pb[1]) / L.TRAIN_SPEED, 3)


def train_phases() -> list[tuple[list, float]]:
    """The loop's phases in order: (actions, seconds until the next)."""
    out = []
    for s in range(4):
        si, ci, ni = 2 * s, 2 * s + 1, 2 * s + 2
        here, nxt = _wp(si)[0], _wp(ni)[0]
        pod, other = ("train_z", "train_x") if s % 2 == 0 else ("train_x", "train_z")
        corner = _wp(ci)[1]
        out.append(([
            {"set": "train_at", "to": f"'{here}'"},
            {"set": "train_note", "to": f"'At {_title(here)}, next stop {_title(nxt)}'"},
            {"each_player": [{"sound": "chime", "to": "player.id"},
                             _me(f"Maglev to {_title(nxt)}: doors open")], "if": f"player.platform == '{here}'"},
        ], L.DWELL))
        d1 = _leg_seconds(si, ci)
        out.append(([
            {"set": "train_at", "to": "''"},
            {"set": "train_note", "to": f"'On its way to {_title(nxt)}'"},
            {"move": pod, "to": L.train_offset(pod, corner), "seconds": d1},
            {"move": other, "to": L.train_offset(other, corner), "seconds": 0},  # hidden: waits at the corner
        ], d1))
        d2 = _leg_seconds(ci, ni)
        out.append(([
            {"hide": pod}, {"show": other},
            {"move": other, "to": L.train_offset(other, _wp(ni)[1]), "seconds": d2},
        ], d2))
    return out


def _train_rules() -> list:
    phases = train_phases()
    rules = [
        {"when": "timer.done", "timer": "train", "if": "blackout", "do": [
            {"set": "train_held", "to": True}, {"set": "train_note", "to": "'Stopped: the power is out'"}]},
        {"when": "timer.done", "timer": "train", "if": "not blackout", "do": [
            {"set": "train_step", "to": f"(train_step + 1) % {len(phases)}"}, {"emit": "train_phase"}]},
    ]
    for k, (actions, seconds) in enumerate(phases):
        rules.append({"when": "emit", "name": "train_phase", "if": f"train_step == {k}",
                      "do": actions + [{"start_timer": "train", "seconds": seconds}]})
    for st in L.STATIONS:
        key = st[0]
        rules += [{"when": "zone.enter", "zone": f"platform_{key}", "do": [{"set_player": "platform", "to": f"'{key}'"}]},
                  {"when": "zone.exit", "zone": f"platform_{key}", "if": f"player.platform == '{key}'",
                   "do": [{"set_player": "platform", "to": "''"}]}]
        rules.append({"when": "pane.button", "pane": "metro", "button": "ride", "if": f"event.value == '{key}'", "do": [
            {"if": "blackout", "then": [_me("The trains are stopped: the power is out. Throw the switch at the Docks "
                                            "substation")],
             "else": [{"teleport": f"station_{key}", "who": "event.who"}, {"sound": "chime", "to": "event.who"},
                      _me(f"Maglev: welcome to {_title(key)}")]}]})
    rules.append({"when": "pane.button", "pane": "metro", "button": "pass", "do": [{"call": "show_pass"}]})
    return rules


METRO_PANE = {
    "format": PANE,
    "size": [1.6, 1.1],
    "title": "Metro",
    "gap": "sm",
    "blocks": [
        {"row": [{"icon": "train-front", "size": 24}, {"heading": "Metro"},
                 {"countdown": "train", "seconds": L.DWELL}], "valign": "center", "gap": "sm"},
        {"text": "{{vars.train_note}}"},
        {"row": [{"button": _title(k), "name": "ride", "value": k, "style": "plain"}
                 for k in ("market", "stacks")], "gap": "sm"},
        {"row": [{"button": _title(k), "name": "ride", "value": k, "style": "plain"}
                 for k in ("corporate", "canal")], "gap": "sm"},
        {"button": "My City Pass", "name": "pass", "style": "plain"},
    ],
}

# --- the lift and the Sky Deck --------------------------------------------------------

LIFT_RULES = [
    {"when": "interact", "target": "lift_call", "do": [
        {"if": "blackout", "then": [_me("No power: the lift is stopped. Throw the switch at the Docks substation")],
         "else": [{"sound": "bell", "to": "player.id"}, _me("The lift is here: step through the doors")]}]},
    {"when": "zone.enter", "zone": "sky_deck", "do": [
        {"add": "on_deck"}, {"set_player": "up_top", "to": True},
        {"set": "deck_record", "to": "max(deck_record, on_deck)"},
        {"if": "not has(player.seen, 'sky_deck')", "then": [
            {"put_player": "seen", "key": "'sky_deck'", "value": True},
            {"add_player": "credits", "by": DECK_CREDITS},
            _me(f"Sky Deck, {L.SKY_DECK:.0f} m up: +{DECK_CREDITS} credits for the view")]}]},
    {"when": "zone.exit", "zone": "sky_deck", "if": "player.up_top", "do": [
        {"add": "on_deck", "by": -1}, {"set_player": "up_top", "to": False}]},
    {"when": "pane.button", "pane": "deck", "button": "down", "do": [{"teleport": "spire_lobby", "who": "event.who"}]},
]

DECK_PANE = {
    "format": PANE,
    "size": [1.6, 1.0],
    "title": "Sky Deck",
    "gap": "sm",
    "blocks": [
        {"row": [{"icon": "users", "size": 24}, {"heading": "Sky Deck"}], "valign": "center", "gap": "sm"},
        {"text": f"{L.SKY_DECK:.0f} m over Neon City. " + "**{{vars.on_deck}}** up here now, {{vars.deck_record}} "
                  "at the busiest."},
        {"button": "Take the lift down", "name": "down", "style": "plain"},
    ],
}

# --- the blackout -------------------------------------------------------------------

POWER_OFF = [
    {"set": "blackout", "to": True}, {"set": "flick", "to": 0},
    {"start_timer": "flicker", "seconds": FLICK_SECONDS},
    {"hide": "plaza_glow"},
    {"portal_state": "sky_lift", "active": False},
    {"sound": "zap"},
    {"toast": "Power surge! The Spire Plaza is dark and the lift and trains have stopped"},
    {"chat": "Power cut at Spire Plaza. Throw the switch at the Docks substation (F6) to bring it back"},
    {"set": "news", "to": "'BREAKING: power cut at Spire Plaza, engineers sent to the Docks'"},
    {"start_timer": "restore", "seconds": L.BLACKOUT_SECONDS},
]


def _power_back(by: str) -> list:
    return [
        {"set": "blackout", "to": False}, {"stop_timer": "flicker"}, {"stop_timer": "restore"},
        {"light": "plaza_lamps", "on": True},
        {"show": "plaza_glow"},
        {"portal_state": "sky_lift", "active": True},
        {"sound": "power"},
        {"toast": f"The power is back, thanks to {by}"},
        {"start_timer": "surge", "seconds": L.SURGE_SECONDS},
        {"if": "train_held", "then": [{"set": "train_held", "to": False}, {"start_timer": "train", "seconds": 1}]},
    ]


BLACKOUT_RULES = [
    {"when": "timer.done", "timer": "surge", "do": POWER_OFF},
    {"when": "timer.done", "timer": "flicker", "do": [
        {"add": "flick"},
        {"light": "plaza_lamps", "on": f"flick % 2 == 1 and flick < {FLICKS}"},
        {"if": f"flick < {FLICKS}", "then": [{"start_timer": "flicker", "seconds": FLICK_SECONDS}]}]},
    {"when": "timer.done", "timer": "restore", "do": _power_back("the city's engineers")},
    {"when": "interact", "target": "power_switch", "do": [
        {"move": "switch_lever", "to": [0, -0.3, 0], "seconds": 0.2},
        {"start_timer": "lever_back", "seconds": 1.5},
        {"if": "blackout",
         "then": _power_back("{{player.name}}") + [
             {"add_player": "credits", "by": SWITCH_CREDITS},
             {"chat": "{{player.name}} threw the substation switch: the plaza has power again"},
             _me(f"You saved the night: +{SWITCH_CREDITS} credits")],
         "else": [_me("The power is on. This switch is for emergencies")]}]},
    {"when": "timer.done", "timer": "lever_back", "do": [{"move": "switch_lever", "to": [0, 0, 0], "seconds": 0.4}]},
]

# --- districts, the club ----------------------------------------------------------------


def zone_names() -> list[tuple[str, str, str, tuple, tuple]]:
    """(zone name, district key, title, lo, hi) for every district zone."""
    out = []
    for key, title, boxes in L.DISTRICTS:
        for i, ((x0, z0), (x1, z1)) in enumerate(boxes):
            name = f"district_{key}" + (f"_{i + 1}" if len(boxes) > 1 else "")
            out.append((name, key, title, (x0, -5.0, z0), (x1, 250.0, z1)))
    return out


ZONE_RULES = [
    {"when": "zone.enter", "zone": name, "do": [{"call": "enter_district", "args": {"key": f"'{key}'",
                                                                                   "title": f"'{title}'"}}]}
    for name, key, title, _lo, _hi in zone_names()
] + [
    {"when": "zone.enter", "zone": "club", "do": [
        {"set_player": "in_club", "to": True},
        {"sound": "beat", "to": "player.id"},
        {"start_timer": "club_beat", "key": "player.key", "seconds": CLUB_BEAT},
        {"if": "not has(player.seen, 'club')", "then": [
            {"put_player": "seen", "key": "'club'", "value": True},
            _me("The canal club: dance with Cheer and Clap on the floor")]}]},
    {"when": "zone.exit", "zone": "club", "do": [
        {"set_player": "in_club", "to": False}, {"stop_timer": "club_beat", "key": "player.key"}]},
    {"when": "timer.done", "timer": "club_beat", "do": [
        {"each_player": [{"sound": "beat", "to": "player.id"},
                         {"start_timer": "club_beat", "key": "player.key", "seconds": CLUB_BEAT}],
         "if": "player.key == event.key and player.in_club"}]},
]

# --- data shards ------------------------------------------------------------------------

SHARD_RULES = [
    {"when": "interact", "target": "shards", "do": [
        {"if": "has(player.found, text(event.index))",
         "then": [_me("You already have this shard: {{player.shards_found}} of %d found" % SHARDS)],
         "else": [{"call": "take_shard"}]}]},
    {"when": "timer.done", "timer": "shard_back", "do": [
        {"set_item": "shards", "index": "number(event.key)", "model": "'shard'"}]},
]

# --- the courier run ------------------------------------------------------------------


def _courier_end(for_who: str) -> list:
    return [{"set_player": "courier", "to": False, "who": for_who}, {"set_player": "courier_to", "to": "''", "who": for_who}]


COURIER_RULES = [
    {"when": "pane.button", "pane": "chef_chat", "button": "deliver", "if": "not player.courier", "do": [
        {"hide_pane": "chef_chat", "to": "event.who"},
        {"set_player": "courier", "to": True}, {"set_player": "courier_to", "to": "'Stacks drop'"},
        {"start_timer": "courier", "key": "player.key", "seconds": L.COURIER_SECONDS},
        {"start_timer": "courier_warn", "key": "player.key", "seconds": L.COURIER_SECONDS - COURIER_WARN},
        {"npc_say": "chef", "text": "Hot noodles for the Stacks drop point, {{player.name}}! You have 90 seconds"},
        _me("Take the noodles to the Stacks drop point (the glowing pad by the Stacks station) in 90 s. "
            "The maglev is quickest")]},
    {"when": "timer.done", "timer": "courier_warn", "do": [
        {"each_player": [_me(f"{COURIER_WARN} seconds left to the Stacks drop!")],
         "if": "player.key == event.key and player.courier"}]},
    {"when": "timer.done", "timer": "courier", "do": [
        {"each_player": _courier_end("player.id") + [_me("Too slow: the noodles went cold. Ask Mei for another run")],
         "if": "player.key == event.key and player.courier"}]},
    {"when": "zone.enter", "zone": "courier_drop", "if": "player.courier", "do": [
        {"set_player": "last_spare", "to": "floor(timer.left('courier', player.key))"},
        {"stop_timer": "courier", "key": "player.key"}, {"stop_timer": "courier_warn", "key": "player.key"},
        *_courier_end("player.id"),
        {"add_player": "credits", "by": f"{DELIVERY_CREDITS} + floor(player.last_spare / 10)"},
        {"add": "deliveries"},
        {"sound": "fanfare", "to": "player.id"},
        {"if": "player.last_spare > player.courier_best",
         "then": [{"set_player": "courier_best", "to": "player.last_spare"},
                  _me("Delivered with {{player.last_spare}} s to spare: a new best! On the arcade board now")],
         "else": [_me("Delivered with {{player.last_spare}} s to spare. Your best is {{player.courier_best}} s")]}]},
    {"when": "var.changed", "var": "courier_best", "do": [{"call": "arcade_board"}]},
    {"when": "interact", "target": "arcade", "do": [
        {"show_pane": "arcade", "to": "player.id", "data": {"top": "saved_ranking('courier_best', 5)"}}]},
]

ARCADE_PANE = {
    "format": PANE,
    "size": [2.4, 1.8],
    "title": "Courier board",
    "gap": "sm",
    "blocks": [
        {"row": [{"icon": "trophy", "size": 28}, {"heading": "Courier board"}], "valign": "center", "gap": "sm"},
        {"text": "Fastest noodle runs to the Stacks drop: seconds to spare. Ask Mei at the cart for a run."},
        {"table": "data.top", "columns": ["place", "name", "value"], "titles": ["#", "Courier", "Seconds to spare"]},
        {"text": "Your best: **{{me.courier_best}}** s to spare"},
    ],
}

# --- the noodle bar and the vending machine ------------------------------------------------

CHEF_PANE = {
    "format": PANE,
    "blocks": [
        {"text": "Noodles! Fresh and hot. A bowl is %d credits, you have **{{me.credits}}**." % NOODLE_PRICE},
        {"row": [{"icon": "soup", "size": 24}, {"stepper": "bowls", "min": 1, "max": NOODLES_MAX, "default": 1},
                 {"button": "Buy {{input.bowls}}", "name": "buy", "value": "{{input.bowls}}"}],
         "valign": "center", "gap": "sm"},
        {"text": "Or run a delivery for me: the Stacks drop point in 90 seconds. Fast runners make the arcade "
                 "board.", "if": "!me.courier"},
        {"button": "Take a delivery", "name": "deliver", "if": "!me.courier"},
        {"text": "Your noodles are waiting: run to the **Stacks drop**!", "if": "me.courier"},
        {"row": [{"button": "Bye", "name": "bye", "style": "plain"}], "pin": "bottom"},
    ],
}

_BOWLS = f"min(max(number(event.value, 1), 1), {NOODLES_MAX})"
SHOP_RULES = [
    {"when": "pane.button", "pane": "chef_chat", "button": "buy", "do": [
        {"set_player": "bowls", "to": _BOWLS},
        {"if": f"player.credits >= player.bowls * {NOODLE_PRICE}",
         "then": [{"add_player": "credits", "by": f"-player.bowls * {NOODLE_PRICE}"},
                  {"add_player": "noodles", "by": "player.bowls"},
                  {"npc_gesture": "chef", "name": "cheer"},
                  _me("Slurp! {{player.bowls}} bowl(s) of noodles: {{player.noodles}} eaten so far")],
         "else": [_me("Not enough credits: find data shards or run a delivery")]}]},
    {"when": "pane.button", "pane": "chef_chat", "button": "bye", "do": [
        {"hide_pane": "chef_chat", "to": "event.who"}, {"npc_gesture": "chef", "name": "wave"}]},
    {"when": "pane.button", "pane": "chef_chat", "button": "close", "do": [{"hide_pane": "chef_chat", "to": "event.who"}]},
    {"when": "interact", "target": "chef", "do": [{"npc_face": "chef", "who": "event.who"},
                                                  {"show_pane": "chef_chat", "to": "event.who"}]},
    {"when": "npc.near", "npc": "chef", "if": "not player.chef_greeted", "do": [
        {"set_player": "chef_greeted", "to": True}, {"npc_face": "chef", "who": "event.who"},
        {"npc_say": "chef", "text": "Noodles! Hot noodles, {{player.name}}!"}]},
    {"when": "interact", "target": "vending", "do": [
        {"if": f"player.credits >= {VEND_PRICE}",
         "then": [{"add_player": "credits", "by": -VEND_PRICE}, {"sound": "clunk", "to": "player.id"},
                  _me("Clunk! A can of {{pick(drinks, 1)[0]}}")],
         "else": [_me("The machine wants %d credit" % VEND_PRICE)]}]},
]

# --- the City Pass ------------------------------------------------------------------------

PASS_PANE = {
    "format": PANE,
    "size": [2.0, 2.0],
    "title": "City Pass",
    "gap": "sm",
    "blocks": [
        {"row": [{"icon": "ticket", "size": 28}, {"heading": "City Pass"}], "valign": "center", "gap": "sm"},
        {"row": [{"badge": "{{me.credits}} credits"}, {"badge": "{{me.shards_found}} of %d shards" % SHARDS, "style": "plain"},
                 {"badge": "{{data.districts}} of %d districts" % len(L.DISTRICTS), "style": "plain"}], "gap": "sm"},
        {"text": "Best delivery: **{{me.courier_best}}** s to spare. Bowls of noodles: {{data.noodles}}."},
        {"divider": "Shards found"},
        {"text": "None yet: they glow cyan all over the city. Press one to take it.", "if": "!data.found"},
        {"each": "data.found", "blocks": [{"text": "{{item}}"}]},
        {"row": [{"button": "Back to the plaza", "name": "home", "style": "plain"},
                 {"button": "Close", "name": "close", "style": "plain"}], "gap": "sm", "pin": "bottom"},
    ],
}

PASS_RULES = [
    {"when": "interact", "target": "pass_kiosk", "do": [{"call": "show_pass"}]},
    {"when": "pane.button", "pane": "pass", "button": "home", "do": [
        {"hide_pane": "pass", "to": "event.who"},
        {"portal": "../plaza#city_ring", "title": "Back to the plaza", "who": "event.who"}]},
    {"when": "pane.button", "pane": "pass", "button": "close", "do": [{"hide_pane": "pass", "to": "event.who"}]},
]

# --- NPCs ------------------------------------------------------------------------------------

GUIDE_PANE = {
    "format": PANE,
    "blocks": [
        {"text": "I'm Vex. New in the city? I can walk you somewhere, or ride the maglev from any station."},
        *[{"button": f"Show me {title}", "name": "lead", "value": key, "style": "plain"}
          for key, title, _at in L.GUIDE_TRIPS],
        {"row": [{"button": "Bye", "name": "bye", "style": "plain"}], "pin": "bottom"},
    ],
}


def _guide_home() -> list:
    return [{"set": "guide_mode", "to": "'back'"}, {"set": "guide_with", "to": -1},
            {"npc_go": "guide", "to": list(L.GUIDE_HOME), "speed": GUIDE_SPEED}]


HIDE_GUIDE = {"hide_pane": "guide_chat", "to": "event.who"}

NPC_RULES = [
    # Vex greets each visitor once and walks them to places.
    {"when": "npc.near", "npc": "guide", "if": "not player.greeted and guide_mode == 'home'", "do": [
        {"set_player": "greeted", "to": True}, {"npc_face": "guide", "who": "event.who"},
        {"npc_gesture": "guide", "name": "wave"},
        {"npc_say": "guide", "text": "Welcome to Neon City, {{player.name}}! Talk to me if you want a guide"}]},
    {"when": "interact", "target": "guide", "do": [
        {"if": "guide_mode == 'home'", "then": [{"npc_face": "guide", "who": "event.who"},
                                                {"show_pane": "guide_chat", "to": "event.who"}],
         "else": [_me("Vex is showing someone round: back soon")]}]},
    *[{"when": "pane.button", "pane": "guide_chat", "button": "lead", "if": f"event.value == '{key}' and guide_mode == 'home'",
       "do": [HIDE_GUIDE, {"set": "guide_mode", "to": "'lead'"}, {"set": "guide_with", "to": "event.who"},
              {"set": "guide_to", "to": f"'{title}'"},
              {"npc_say": "guide", "text": f"Follow me to {title}, {{{{player.name}}}}!"},
              {"npc_lead": "guide", "to": list(at), "who": "event.who", "speed": GUIDE_SPEED}]}
      for key, title, at in L.GUIDE_TRIPS],
    {"when": "pane.button", "pane": "guide_chat", "button": "bye", "do": [HIDE_GUIDE,
                                                                       {"npc_gesture": "guide", "name": "wave"}]},
    {"when": "pane.button", "pane": "guide_chat", "button": "close", "do": [HIDE_GUIDE]},
    {"when": "npc.arrived", "npc": "guide", "do": [
        {"if": "guide_mode == 'lead'",
         "then": [{"npc_face": "guide", "who": "event.who"},
                  {"npc_say": "guide", "text": "Here is {{guide_to}}. Enjoy the city!"},
                  {"set": "guide_mode", "to": "'waiting'"}, {"start_timer": "guide_back", "seconds": 5}],
         "else": [{"set": "guide_mode", "to": "'home'"}, {"npc_face": "guide", "yaw": L.GUIDE_YAW}]}]},
    {"when": "timer.done", "timer": "guide_back", "do": _guide_home()},
    {"when": "player.leave", "if": "guide_with == event.who and guide_mode != 'back'", "do": _guide_home()},
    # The patrol robot circles the plaza's ring avenue and greets people now and then.
    {"when": "npc.arrived", "npc": "robot", "do": [
        {"set": "robot_corner", "to": f"(robot_corner + 1) % {len(L.ROBOT_LOOP)}"},
        {"npc_go": "robot", "to": ["robot_loop[robot_corner][0]", "robot_loop[robot_corner][1]",
                                   "robot_loop[robot_corner][2]"]}]},
    {"when": "npc.near", "npc": "robot", "if": "not timer.running('robot_chat')", "do": [
        {"start_timer": "robot_chat", "seconds": 20},
        {"npc_say": "robot", "text": "{{pick(robot_lines, 1)[0]}}"}]},
    # Jin plays on the canal promenade: claps along, says a line now and then.
    {"when": "timer.done", "timer": "music", "do": [
        {"add": "music_i"},
        {"npc_gesture": "musician", "name": "clap"},
        {"if": "music_i % 4 == 0", "then": [{"npc_say": "musician", "text": "{{pick(music_lines, 1)[0]}}"}]},
        {"start_timer": "music", "seconds": MUSIC_SECONDS}]},
    {"when": "interact", "target": "musician", "do": [
        {"npc_face": "musician", "who": "event.who"},
        {"if": "player.credits >= 1",
         "then": [{"add_player": "credits", "by": -1}, {"npc_gesture": "musician", "name": "cheer"},
                  {"npc_say": "musician", "text": "Thank you, {{player.name}}! This next one is for you"}],
         "else": [{"npc_say": "musician", "text": "Enjoy the music, {{player.name}}!"}]}]},
    *[{"when": "interact", "target": name, "do": [{"npc_face": name, "who": "event.who"},
                                                  _me("Purr... the cat leans into your hand")]}
      for name, _coat, _at in L.CATS],
]

# --- news ---------------------------------------------------------------------------------

NEWS_PANE = {
    "format": PANE,
    # Laid out at a 2.5th of the gantry's size, so it shows 2.5 times as big
    # (docs/panes.md: a document is scaled to its node's width).
    "size": [L.NEWS_SIZE[0] / 2.5, L.NEWS_SIZE[1] / 2.5],
    "pixels_per_metre": 320,
    "title": "City news",
    "gap": "sm",
    "blocks": [
        {"row": [{"icon": "newspaper", "size": 32}, {"badge": "NEWS"}, {"heading": "{{vars.news}}"}],
         "valign": "center", "gap": "md"},
    ],
}

NEWS_RULES = [
    {"when": "timer.done", "timer": "news", "do": [
        {"set": "news_i", "to": "(news_i + 1) % len(data.news)"},
        {"if": "not blackout", "then": [{"set": "news", "to": "data.news[news_i]"}]},
        {"if": f"news_i == 0 and deliveries > 0",
         "then": [{"set": "news", "to": "'Noodle couriers have made ' + text(deliveries) + ' deliveries tonight'"}]},
        {"start_timer": "news", "seconds": NEWS_SECONDS}]},
]

# --- people coming and going ---------------------------------------------------------------

START_RULES = [
    {"when": "room.start", "do": [
        {"set": "train_step", "to": 0}, {"emit": "train_phase"},
        {"start_timer": "surge", "seconds": L.SURGE_SECONDS},
        {"set": "news", "to": "data.news[0]"}, {"start_timer": "news", "seconds": NEWS_SECONDS},
        {"start_timer": "music", "seconds": MUSIC_SECONDS},
        {"call": "arcade_board"},
        {"set": "robot_corner", "to": 0}, {"npc_go": "robot", "to": L.ROBOT_LOOP[0]},
        *[{"npc_wander": name, "radius": 6} for name, _coat, _at in L.CATS],
        *[{"npc_wander": name, "radius": 24} for name, _t, _a, _at in L.WANDERERS]]},
    {"when": "player.join", "if": "event.first", "do": [
        _me("Welcome to Neon City! Find %d data shards, ride the maglev and run noodles for Mei. Your City Pass "
            "is at the kiosk by the guide" % SHARDS)]},
    {"when": "player.leave", "if": "player.up_top", "do": [{"add": "on_deck", "by": -1}]},
]

PROCS = {
    "enter_district": {"args": ["key", "title"], "player": True, "do": [
        {"if": "player.district != arg.key", "then": [
            {"set_player": "district", "to": "arg.key"},
            {"if": "has(player.visited, arg.key)", "then": [_me("{{arg.title}}")],
             "else": [{"put_player": "visited", "key": "arg.key", "value": True},
                      {"add_player": "credits", "by": VISIT_CREDITS},
                      _me(f"{{{{arg.title}}}}: first visit, +{VISIT_CREDITS} credits")]}]}]},
    "take_shard": {"player": True, "do": [
        {"put_player": "found", "key": "text(event.index)", "value": "get(shard_labels, event.index, '')"},
        {"add_player": "shards_found"},
        {"add_player": "credits", "by": SHARD_CREDITS},
        {"set_item": "shards", "index": "event.index", "model": "'spent'"},
        {"start_timer": "shard_back", "key": "text(event.index)", "seconds": L.SHARD_BACK_SECONDS},
        {"sound": "sparkle", "to": "player.id"},
        {"if": f"player.shards_found >= {SHARDS}",
         "then": [{"add_player": "credits", "by": ALL_SHARDS_CREDITS}, {"sound": "fanfare", "to": "player.id"},
                  {"chat": "{{player.name}} found all %d data shards!" % SHARDS},
                  _me(f"All {SHARDS} shards! +{ALL_SHARDS_CREDITS} credits")],
         "else": [_me("Data shard {{player.shards_found}} of %d: +%d credits" % (SHARDS, SHARD_CREDITS))]}]},
    "show_pass": {"player": True, "do": [{"show_pane": "pass", "to": "player.id", "data": {
        "found": "values(player.found)", "districts": "len(keys(player.visited))",
        "noodles": "player.noodles"}}]},
    "arcade_board": {"do": [{"set_pane": "arcade", "data": {"top": "saved_ranking('courier_best', 5)"}}]},
}

RULES = {
    "format": "webspace-rules/1",
    "vars": {"train_note": "", "train_at": "", "blackout": False, "news": NEWS[0], "on_deck": 0, "deck_record": 0,
             "deliveries": 0},
    "player_vars": {"credits": START_CREDITS, "shards_found": 0, "courier": False, "courier_to": "", "courier_best": 0},
    "private": {
        "train_step": 0, "train_held": False, "flick": 0, "news_i": 0, "music_i": 0,
        "guide_mode": "home", "guide_with": -1, "guide_to": "", "robot_corner": 0, "robot_loop": L.ROBOT_LOOP,
        "shard_labels": [label for _p, label in L.SHARDS], "drinks": DRINKS, "robot_lines": ROBOT_LINES,
        "music_lines": MUSIC_LINES,
    },
    "private_player_vars": {"found": {}, "visited": {}, "seen": {}, "district": "", "platform": "", "in_club": False,
                            "up_top": False, "greeted": False, "chef_greeted": False, "noodles": 0, "bowls": 0,
                            "last_spare": 0},
    "data": {"news": "news.json"},
    "timers": ["train", "surge", "flicker", "restore", "lever_back", "shard_back", "courier", "courier_warn",
               "club_beat", "guide_back", "robot_chat", "music", "news"],
    "saved": ["credits", "shards_found", "found", "visited", "seen", "courier_best", "noodles"],
    "procs": PROCS,
    "rules": [*START_RULES, *_train_rules(), *LIFT_RULES, *BLACKOUT_RULES, *ZONE_RULES, *SHARD_RULES,
              *COURIER_RULES, *SHOP_RULES, *PASS_RULES, *NPC_RULES, *NEWS_RULES],
}

PANES = {"metro": METRO_PANE, "deck": DECK_PANE, "arcade": ARCADE_PANE, "chef_chat": CHEF_PANE, "pass": PASS_PANE,
         "guide_chat": GUIDE_PANE, "news": NEWS_PANE}

# The HUD: credits and shards always; where to deliver during a run.
HUD = [
    {"icon": "coins", "label": "credits", "value": "me.credits"},
    {"icon": "gem", "label": "of %d shards" % SHARDS, "value": "me.shards_found"},
    {"icon": "route", "label": "deliver to", "value": "me.courier_to", "if": "me.courier"},
]


def files() -> dict[str, bytes]:
    """logic/news.json (the ticker's lines)."""
    import json
    return {"logic/news.json": (json.dumps(NEWS, indent=2) + "\n").encode()}
