"""The debug space's rules and pane documents (docs/logic.md, docs/panes.md).

generate.py places everything in the world; this module writes what the
room runs (logic/rules.json) and what the panes show (panes/*.json). Each
station has its own section, so a new test is a new section here plus its
stand in generate.py:

    toasts: four buttons, a pad (zone) and the Toast lab board: toasts to
            one visitor or everyone, a long one, one with a sound, a burst
            of up to 8 (to watch the rate limits drop the extras), a toast
            for everyone after a 3 s countdown, a chat line, a portal card
    panes:  five wall panes, one per kind of block (text and layout, live
            values, choices, lists, pictures), a walk-up pane (focus) and a
            personal pane opened from a stand
    npcs:   Ada (dialogue: wave, cheer, follow, lead, stop), Dee (a puppet:
            gestures, lines, looks, jump, vanish), Bo (wanders), Cy
            (patrols a loop) and a hen (a creature model, wanders)
    hub:    the welcome board's buttons teleport to each station
"""

from __future__ import annotations

# Where things stand (metres); generate.py builds the world around them.
ADA_HOME = [15.0, 0.0, 6.0]
ADA_YAW = 90.0  # faces west, towards the hub
DEE_HOME = [15.0, 0.0, 2.0]
DEE_AWAY = [11.0, 0.0, 5.5]
DEE_YAW = 90.0
BO_HOME = [11.5, 0.0, -1.5]
CY_LOOP = [[7.0, 0.0, -9.0], [16.5, 0.0, -9.0], [16.5, 0.0, -5.0], [7.0, 0.0, -5.0]]
HEN_HOME = [15.5, 0.0, 10.0]
PANES_SPOT = [0.0, 0.0, -13.0]  # where Ada leads a visitor
LOOKS = ["builtin:dee", "builtin:ada", "builtin:bo", "builtin:cy"]
BURST_MAX = 4  # the server's burst for one visitor: none dropped, the app's queue does the rest
LOG_KEEP = 5
LONG_TOAST = ("This is a long toast, to check how the notice wraps and how long it stays: it runs on for a "
              "while so you can see two or three lines on a narrow phone held upright.")

PANE = "webspace-pane/1"


def _toast_me(text: str) -> dict:
    return {"toast": text, "to": "player.id"}


def _sent(what: str) -> dict:
    """Counts a press (room toasts and the player's presses) and logs it."""
    return {"call": "sent", "args": {"what": f"'{what}'"}}


# ---------------------------------------------------------------- toasts ---
TOAST_ME = [_toast_me("Hi {{player.name}}, this toast is only for you"), _sent("toasted themselves")]
TOAST_ALL = [{"toast": "{{player.name}} says hello to everyone"}, _sent("toasted everyone")]
TOAST_LONG = [_toast_me(LONG_TOAST), _sent("sent a long toast")]
TOAST_SOUND = [{"sound": "ding", "to": "player.id"}, _toast_me("Ding! A toast with a sound"),
               _sent("sent a toast with a sound")]
# A burst: one toast per step up to the stepper's number, all in one tick.
# Each visitor gets 2 toasts a second in bursts of 4 (docs/logic.md#limits),
# so up to 4 all reach the app, which queues at most two snackbars a space:
# this is how to watch that queue.
TOAST_BURST = [{"set_player": "burst", "to": f"min(max(number(event.value, 1), 1), {BURST_MAX})"}] + [
    {"if": f"player.burst >= {k}", "then": [_toast_me(f"Toast {k} of {{{{player.burst}}}}")]}
    for k in range(1, BURST_MAX + 1)
] + [_sent("sent a burst of toasts")]

TOAST_RULES = [
    {"when": "interact", "target": "toast_me", "do": TOAST_ME},
    {"when": "interact", "target": "toast_all", "do": TOAST_ALL},
    {"when": "interact", "target": "toast_long", "do": TOAST_LONG},
    {"when": "interact", "target": "toast_sound", "do": TOAST_SOUND},
    {"when": "zone.enter", "zone": "pad", "do": [_toast_me("You stepped on the pad (zone.enter)")]},
    {"when": "zone.exit", "zone": "pad", "do": [_toast_me("You left the pad (zone.exit)")]},
    {"when": "pane.button", "pane": "toasts", "button": "me", "do": TOAST_ME},
    {"when": "pane.button", "pane": "toasts", "button": "all", "do": TOAST_ALL},
    {"when": "pane.button", "pane": "toasts", "button": "burst", "do": TOAST_BURST},
    {"when": "pane.button", "pane": "toasts", "button": "chat", "do": [
        {"chat": "{{player.name}} pressed the chat button"}, {"call": "log", "args": {"line": "player.name + ' sent a chat line'"}}]},
    {"when": "pane.button", "pane": "toasts", "button": "portal", "do": [
        {"portal": "../plaza#lobby", "title": "Back to the plaza", "who": "player.id"}]},
    {"when": "pane.button", "pane": "toasts", "button": "later", "if": "not timer.running('later')", "do": [
        {"set": "later_by", "to": "player.name"},
        {"start_timer": "later", "seconds": 3},
        _toast_me("Everyone gets a toast in 3 seconds")]},
    {"when": "timer.done", "timer": "later", "do": [
        {"toast": "{{later_by}}'s toast for everyone, 3 seconds later"},
        {"add": "toasts"},
        {"call": "log", "args": {"line": "later_by + ' sent a delayed toast'"}}]},
]

TOASTS_PANE = {
    "format": PANE,
    "size": [3.2, 2.0],
    "title": "Toast lab",
    "gap": "md",
    "blocks": [
        {"row": [{"icon": "party-popper", "size": 32}, {"heading": "Toast lab"}], "valign": "center", "gap": "sm"},
        {"text": "The room sends each visitor 2 toasts a second (bursts of 4) and everyone 4 a second "
                 "(bursts of 8), and drops the rest. The app shows two at a time."},
        {"row": [
            {"button": "Toast me", "name": "me"},
            {"button": "Toast everyone", "name": "all", "style": "plain"},
            {"button": "Chat line", "name": "chat", "style": "plain"},
            {"button": "Portal card", "name": "portal", "style": "plain"},
        ], "gap": "sm"},
        {"row": [
            {"text": "**Burst**"},
            {"stepper": "count", "min": 1, "max": BURST_MAX, "default": 3},
            {"button": "Send {{input.count}}", "name": "burst", "value": "{{input.count}}"},
        ], "valign": "center", "gap": "sm"},
        {"row": [
            {"button": "Toast everyone in 3 s", "name": "later", "style": "plain"},
            {"countdown": "later", "seconds": 3},
            {"badge": "{{vars.toasts}} sent", "style": "plain"},
        ], "valign": "center", "gap": "sm"},
    ],
}

# ----------------------------------------------------------------- panes ---
LAYOUT_PANE = {
    "format": PANE,
    "size": [3.2, 2.4],
    "title": "Text and layout",
    "gap": "md",
    "blocks": [
        {"row": [{"icon": "layout-grid", "size": 32}, {"heading": "Text and layout"}], "valign": "center", "gap": "sm"},
        {"text": "**Bold**, *italic* and `code`.\n- a list item\n- another one"},
        {"divider": "Badges"},
        {"row": [
            {"badge": "plain", "style": "plain"}, {"badge": "accent"}, {"badge": "warning", "style": "warning"},
            {"spacer": 8},
            {"icon": "star"}, {"icon": "trophy"}, {"icon": "timer"}, {"icon": "sprout"}, {"icon": "users"},
            {"icon": "sparkles"},
        ], "valign": "center", "gap": "sm"},
        {"divider": "Surfaces"},
        {"row": [
            {"text": "card", "style": "card", "pad": "md"},
            {"text": "accent", "style": "accent", "pad": "md"},
            {"text": "warning", "style": "warning", "pad": "md"},
        ], "gap": "sm"},
    ],
}

LIVE_PANE = {
    "format": PANE,
    "size": [3.2, 2.4],
    "title": "Live values",
    "gap": "md",
    "blocks": [
        {"row": [{"icon": "timer", "size": 32}, {"heading": "Live values"}], "valign": "center", "gap": "sm"},
        {"row": [
            {"text": "Progress **{{vars.progress}}** of {{vars.goal}}"},
            {"badge": "Empty", "style": "warning", "if": "!vars.progress"},
            {"badge": "Full", "if": "!vars.can_add"},
        ], "valign": "center"},
        {"progress": "vars.progress", "of": "vars.goal"},
        {"row": [
            {"button": "- 10", "name": "minus", "style": "plain", "enabled": "vars.progress"},
            {"button": "+ 10", "name": "plus", "enabled": "vars.can_add"},
            {"button": "Reset", "name": "reset", "style": "plain"},
        ], "gap": "sm"},
        {"row": [
            {"button": "Start a 10 s timer", "name": "timer", "style": "plain"},
            {"countdown": "count", "seconds": 10},
            {"text": "Not running", "if": "!vars.counting"},
        ], "valign": "center", "gap": "sm"},
    ],
}

CHOICES_PANE = {
    "format": PANE,
    "size": [3.2, 2.4],
    "title": "Pick a colour",
    "gap": "md",
    "blocks": [
        {"row": [{"icon": "circle-check", "size": 32}, {"heading": "Pick a colour"}], "valign": "center", "gap": "sm"},
        {"choices": "vars.options", "name": "pick", "columns": 2, "selected": "me.answer", "correct": "vars.correct"},
        {"row": [
            {"button": "Reveal", "name": "reveal", "enabled": "vars.picks"},
            {"button": "Reset", "name": "reset", "style": "plain"},
            {"badge": "{{vars.picks}} picked", "style": "plain", "align": "end"},
        ], "valign": "center", "gap": "sm"},
    ],
}

LISTS_PANE = {
    "format": PANE,
    "size": [3.2, 2.4],
    "title": "Lists",
    "gap": "sm",
    "blocks": [
        {"row": [{"icon": "trophy", "size": 32}, {"heading": "Lists"}], "valign": "center", "gap": "sm"},
        {"divider": "Most presses (table)"},
        {"table": "vars.top", "columns": ["place", "name", "value"], "titles": ["#", "Name", "Presses"]},
        {"text": "Nobody has pressed anything yet", "if": "!vars.top"},
        {"divider": "Latest (each)"},
        {"each": "vars.log", "as": "line", "blocks": [{"text": "{{line}}"}]},
        {"text": "Nothing yet", "if": "!vars.log"},
    ],
}

SLIDES = ["panes/images/slide1.png", "panes/images/slide2.png", "panes/images/slide3.png"]
MEDIA_PANE = {
    "format": PANE,
    "size": [3.2, 2.4],
    "title": "Pictures",
    "gap": "md",
    "blocks": [
        {"row": [{"icon": "image", "size": 32}, {"heading": "Pictures"}], "valign": "center", "gap": "sm"},
        {"row": [
            {"column": [{"text": "**image**"}, {"image": "panes/images/test_card.png"}], "gap": "sm"},
            {"column": [{"text": "**slides**, every 3 s"}, {"slides": SLIDES, "seconds": 3}], "gap": "sm"},
        ], "gap": "lg"},
    ],
}

FOCUS_PANE = {
    "format": PANE,
    "size": [1.2, 0.675],
    "title": "Walk-up pane",
    "gap": "sm",
    "blocks": [
        {"heading": "Walk-up pane"},
        {"text": "Opens by itself within 2.5 m (`focus`)."},
        {"button": "Toast me", "name": "toast"},
    ],
}

# A personal pane: no node, only the visitor who opened it sees it.
MINE_PANE = {
    "format": PANE,
    "title": "Your own pane",
    "blocks": [
        {"text": "Only you see this sheet. Its data went to you alone."},
        {"row": [
            {"badge": "Opened {{data.opened}} times", "style": "plain"},
            {"badge": "{{me.presses}} presses"},
        ], "gap": "sm"},
        {"button": "Toast me", "name": "toast"},
        {"row": [{"button": "Done", "name": "done", "style": "plain"}], "pin": "bottom"},
    ],
}

PROGRESS_STEP = 10
PANE_RULES = [
    {"when": "pane.button", "pane": "live", "button": "plus", "if": "progress < goal", "do": [
        {"set": "progress", "to": f"min(progress + {PROGRESS_STEP}, goal)"}, {"call": "progress_moved"}]},
    {"when": "pane.button", "pane": "live", "button": "minus", "if": "progress > 0", "do": [
        {"set": "progress", "to": f"max(progress - {PROGRESS_STEP}, 0)"}, {"call": "progress_moved"}]},
    {"when": "pane.button", "pane": "live", "button": "reset", "do": [
        {"set": "progress", "to": 0}, {"call": "progress_moved"}]},
    {"when": "pane.button", "pane": "live", "button": "timer", "do": [
        {"start_timer": "count", "seconds": 10}, {"set": "counting", "to": True}]},
    {"when": "timer.done", "timer": "count", "do": [
        {"set": "counting", "to": False}, {"toast": "The 10 second timer ran out"}]},
    {"when": "pane.button", "pane": "choices", "button": "pick", "if": "correct == '' and contains(options, event.value)",
     "do": [
         {"if": "player.answer == ''", "then": [{"add": "picks"}]},
         {"set_player": "answer", "to": "event.value"}]},
    {"when": "pane.button", "pane": "choices", "button": "reveal", "if": "correct == '' and picks > 0", "do": [
        {"set": "correct", "to": "pick(options, 1)[0]"},
        {"toast": "The colour was {{correct}}"},
        {"each_player": [_toast_me("You got it!")], "if": "player.answer == correct"}]},
    {"when": "pane.button", "pane": "choices", "button": "reset", "do": [
        {"set": "correct", "to": "''"}, {"set": "picks", "to": 0},
        {"each_player": [{"set_player": "answer", "to": "''"}]}]},
    {"when": "pane.button", "pane": "focus", "button": "toast", "do": [
        _toast_me("Toast from the walk-up pane"), _sent("pressed the walk-up pane")]},
    {"when": "interact", "target": "mine_stand", "do": [
        {"add_player": "opened"},
        {"show_pane": "mine", "to": "player.id", "data": {"opened": "player.opened"}}]},
    {"when": "pane.button", "pane": "mine", "button": "toast", "do": [
        _toast_me("Toast from your own pane"), _sent("pressed their own pane")]},
    # No Close button needed: closing the sheet sends `close`.
    {"when": "pane.button", "pane": "mine", "button": "done", "do": [{"hide_pane": "mine", "to": "player.id"}]},
    {"when": "pane.button", "pane": "mine", "button": "close", "do": [{"hide_pane": "mine", "to": "player.id"}]},
]

# ------------------------------------------------------------------ npcs ---
ADA_CHAT = {
    "format": PANE,
    "blocks": [
        {"text": "I'm Ada, the host here. Pick something for me to do."},
        {"row": [{"button": "Wave", "name": "wave", "style": "plain"}, {"button": "Cheer", "name": "cheer", "style": "plain"}],
         "gap": "sm"},
        {"row": [{"button": "Follow me", "name": "follow"}, {"button": "Stop following", "name": "stop", "style": "plain"}],
         "gap": "sm"},
        {"button": "Walk me to the panes", "name": "lead", "style": "plain"},
        {"row": [{"button": "Bye", "name": "bye", "style": "plain"}], "pin": "bottom"},
    ],
}

DEE_CHAT = {
    "format": PANE,
    "blocks": [
        {"text": "I'm Dee, a puppet. Press a button and I'll do it."},
        {"row": [
            {"button": "Wave", "name": "wave", "style": "plain"}, {"button": "Sit", "name": "sit", "style": "plain"},
            {"button": "Clap", "name": "clap", "style": "plain"}, {"button": "Cheer", "name": "cheer", "style": "plain"},
        ], "gap": "sm"},
        {"row": [
            {"button": "Say something", "name": "say", "style": "plain"},
            {"button": "New look", "name": "look", "style": "plain"},
        ], "gap": "sm"},
        {"row": [
            {"button": "Jump over there", "name": "jump", "style": "plain"},
            {"button": "Vanish for 3 s", "name": "vanish", "style": "plain"},
        ], "gap": "sm"},
        {"row": [{"button": "Bye", "name": "bye", "style": "plain"}], "pin": "bottom"},
    ],
}

DEE_LINES = ["I'm only a puppet, but a happy one.", "Testing, testing, one two three.",
             "Speech bubbles fade past 20 metres.", "This line also shows in the chat."]


def _ada_go_home() -> list:
    return [{"set": "ada_mode", "to": "'back'"}, {"set": "ada_with", "to": -1},
            {"npc_go": "ada", "to": ADA_HOME}]


def _ada(button: str, do: list) -> dict:
    return {"when": "pane.button", "pane": "ada_chat", "button": button, "do": do}


def _dee(button: str, do: list) -> dict:
    return {"when": "pane.button", "pane": "dee_chat", "button": button, "do": do}


HIDE_ADA = {"hide_pane": "ada_chat", "to": "event.who"}
HIDE_DEE = {"hide_pane": "dee_chat", "to": "event.who"}

NPC_RULES = [
    # Bo wanders and Cy walks a loop for as long as the room is open; the
    # hen wanders round its pen.
    {"when": "room.start", "do": [
        {"npc_wander": "bo", "radius": 2},
        {"npc_wander": "hen", "radius": 1.2},
        {"set": "corner", "to": 1},
        {"npc_go": "cy", "to": CY_LOOP[1]}]},
    {"when": "npc.arrived", "npc": "cy", "do": [
        {"set": "corner", "to": f"(corner + 1) % {len(CY_LOOP)}"},
        {"npc_go": "cy", "to": ["corners[corner][0]", "corners[corner][1]", "corners[corner][2]"]}]},
    # Ada greets each visitor once, talks in a dialogue pane, follows, leads.
    {"when": "npc.near", "npc": "ada", "if": "not player.greeted and ada_mode == 'home'", "do": [
        {"set_player": "greeted", "to": True},
        {"npc_face": "ada", "who": "event.who"},
        {"npc_gesture": "ada", "name": "wave"},
        {"npc_say": "ada", "text": "Hi {{player.name}}! Talk to me to see what NPCs can do."}]},
    {"when": "interact", "target": "ada", "do": [
        {"if": "ada_mode == 'home'", "then": [{"npc_face": "ada", "who": "event.who"}]},
        {"show_pane": "ada_chat", "to": "event.who"}]},
    _ada("wave", [{"npc_gesture": "ada", "name": "wave"}, {"npc_say": "ada", "text": "Hello again, {{player.name}}!"}]),
    _ada("cheer", [{"npc_gesture": "ada", "name": "cheer"}, {"npc_say": "ada", "text": "Hooray!"}]),
    _ada("follow", [HIDE_ADA, {"set": "ada_mode", "to": "'follow'"}, {"set": "ada_with", "to": "event.who"},
                    {"npc_follow": "ada", "who": "event.who", "gap": 1.5},
                    {"npc_say": "ada", "text": "Lead the way, {{player.name}}. Talk to me to stop."}]),
    _ada("stop", [HIDE_ADA, {"npc_stop": "ada"}, {"npc_say": "ada", "text": "I'll head back to my spot."},
                  *_ada_go_home()]),
    _ada("lead", [HIDE_ADA, {"set": "ada_mode", "to": "'lead'"}, {"set": "ada_with", "to": "event.who"},
                  {"npc_say": "ada", "text": "Follow me, {{player.name}}!"},
                  {"npc_lead": "ada", "to": PANES_SPOT, "who": "event.who"}]),
    _ada("bye", [HIDE_ADA, {"npc_gesture": "ada", "name": "wave"}]),
    _ada("close", [HIDE_ADA]),
    {"when": "npc.arrived", "npc": "ada", "do": [
        {"if": "ada_mode == 'lead'",
         "then": [{"npc_face": "ada", "who": "event.who"},
                  {"npc_say": "ada", "text": "Here are the panes. Walk up to one, or tap it to read it."},
                  {"set": "ada_mode", "to": "'waiting'"}, {"start_timer": "ada_back", "seconds": 4}],
         "else": [{"set": "ada_mode", "to": "'home'"}, {"npc_face": "ada", "yaw": ADA_YAW}]}]},
    {"when": "timer.done", "timer": "ada_back", "do": _ada_go_home()},
    {"when": "player.leave", "if": "ada_with == event.who and ada_mode != 'back'", "do": _ada_go_home()},
    # Dee does what the buttons say.
    {"when": "interact", "target": "dee", "do": [
        {"npc_face": "dee", "who": "event.who"}, {"show_pane": "dee_chat", "to": "event.who"}]},
    *[_dee(g, [{"npc_gesture": "dee", "name": g}]) for g in ("wave", "sit", "clap", "cheer")],
    _dee("say", [{"npc_say": "dee", "text": "{{pick(lines, 1)[0]}}"}]),
    _dee("look", [{"set": "look", "to": f"(look + 1) % {len(LOOKS)}"}] + [
        {"if": f"look == {i}", "then": [{"npc_avatar": "dee", "avatar": a}]} for i, a in enumerate(LOOKS)]),
    _dee("jump", [{"set": "dee_away", "to": "not dee_away"},
                  {"if": "dee_away", "then": [{"npc_teleport": "dee", "to": DEE_AWAY, "yaw": DEE_YAW}],
                   "else": [{"npc_teleport": "dee", "to": DEE_HOME, "yaw": DEE_YAW}]}]),
    _dee("vanish", [HIDE_DEE, {"npc_hide": "dee"}, {"start_timer": "dee_back", "seconds": 3}]),
    _dee("bye", [HIDE_DEE, {"npc_gesture": "dee", "name": "wave"}]),
    _dee("close", [HIDE_DEE]),
    {"when": "timer.done", "timer": "dee_back", "do": [
        {"npc_show": "dee"}, {"npc_say": "dee", "text": "Ta-da!"}]},
]

# ------------------------------------------------------------------- hub ---
WELCOME_PANE = {
    "format": PANE,
    "size": [2.4, 1.35],
    "title": "Debug space",
    "gap": "md",
    "blocks": [
        {"row": [{"icon": "settings", "size": 28}, {"heading": "Debug space"}], "valign": "center", "gap": "sm"},
        {"text": "Toasts to the west, panes to the north, NPCs to the east."},
        {"row": [
            {"button": "Toasts", "name": "go", "value": "toasts", "style": "plain"},
            {"button": "Panes", "name": "go", "value": "panes", "style": "plain"},
            {"button": "NPCs", "name": "go", "value": "npcs", "style": "plain"},
        ], "gap": "sm"},
    ],
}
STATIONS = ("toasts", "panes", "npcs")  # spawn names
HUB_RULES = [
    {"when": "pane.button", "pane": "welcome", "button": "go", "if": f"event.value == '{s}'",
     "do": [{"teleport": s, "who": "event.who"}]}
    for s in STATIONS
]

# Shared steps.
PROCS = {
    "log": {"args": ["line"], "do": [
        {"push": "log", "value": "arg.line"},
        {"if": f"len(log) > {LOG_KEEP}", "then": [{"remove": "log", "key": 0}]}]},
    "sent": {"args": ["what"], "player": True, "do": [
        {"add": "toasts"},
        {"add_player": "presses"},
        {"call": "log", "args": {"line": "player.name + ' ' + arg.what"}}]},
    "progress_moved": {"args": [], "do": [{"set": "can_add", "to": "progress < goal"}]},
}

RULES = {
    "format": "webspace-rules/1",
    "vars": {
        "toasts": 0, "later_by": "", "log": [], "top": [],
        "progress": 40, "goal": 100, "can_add": True, "counting": False,
        "options": ["Red", "Green", "Blue", "Yellow"], "correct": "", "picks": 0,
    },
    "player_vars": {"presses": 0, "answer": ""},
    "private": {
        "ada_mode": "home", "ada_with": -1, "corner": 0, "corners": CY_LOOP, "look": 0, "dee_away": False,
        "lines": DEE_LINES,
    },
    "private_player_vars": {"greeted": False, "burst": 0, "opened": 0},
    "timers": ["later", "count", "ada_back", "dee_back"],
    "procs": PROCS,
    "rules": [
        # The Lists pane's table follows everyone's presses.
        {"when": "var.changed", "var": "presses", "do": [{"set": "top", "to": "ranking('presses', 5)"}]},
        *TOAST_RULES, *PANE_RULES, *NPC_RULES, *HUB_RULES,
    ],
}

PANES = {
    "toasts": TOASTS_PANE, "layout": LAYOUT_PANE, "live": LIVE_PANE, "choices": CHOICES_PANE,
    "lists": LISTS_PANE, "media": MEDIA_PANE, "focus": FOCUS_PANE, "mine": MINE_PANE,
    "ada_chat": ADA_CHAT, "dee_chat": DEE_CHAT, "welcome": WELCOME_PANE,
}
