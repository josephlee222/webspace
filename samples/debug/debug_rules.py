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
    build:  a canvas with a blueprint, the Build lab board (blueprint,
            score, a 60 s round, lock, clear, keep a copy) and a vote with
            stars; HUD chips that change while you stand there (0.4.0)
    neon:   a dark wall of neon in every animation, a hologram and a plain
            lamp to compare, explained on a small pane (0.4.0)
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

# The build station's canvas (generate.py places it).
BENCH = "bench"
BENCH_AT = [-13.5, 0.0, 15.5]
BENCH_SIZE = [12, 10, 12]
BENCH_VOXEL = 0.125
BLUEPRINT = "blueprints/hut.vox"
BLUEPRINT_PICTURE = "blueprints/thumbs/hut.png"  # voxiso.py draws it on every build
BENCH_INITIAL = "canvases/bench.vox"  # the hut's floor
BUILD_COLOURS = ["#ece6d6", "#d9443a", "#3b3f4a", "#f6cf4a", "#9096a0", "#7a5234", "#4caa4a", "#2f6e36",
                 "#5a9be0", "#f0913a", "#a77ee0", "#f28bb8", "#1f2330", "#ffffff"]
ROUND_S = 60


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
                 "(bursts of 8), and drops the rest. The app shows the newest with up to two waiting behind it."},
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

# ----------------------------------------------------------------- build ---
# 0.4.0: a canvas anyone may build on, a blueprint to copy, a score, a
# timed round that locks the bench at the end (the build view closes), a
# copy kept per visitor, and a vote with stars. Standing in the build area
# swaps the HUD chips (`if`), and the round shows as a timer chip.
_BP = f"'{BLUEPRINT}'"
_SCORE = {"set_player": "match", "to": f"text(canvas_match('{BENCH}', {_BP}).percent) + '%'"}
_VOTE = "number(event.value, 0)"


def _lab(button: str, do: list, cond: str = "") -> dict:
    rule = {"when": "pane.button", "pane": "build", "button": button, "do": do}
    if cond:
        rule["if"] = cond
    return rule


BUILD_RULES = [
    {"when": "zone.enter", "zone": "build_area", "do": [{"set_player": "at_build", "to": True}]},
    {"when": "zone.exit", "zone": "build_area", "do": [{"set_player": "at_build", "to": False}]},
    {"when": "canvas.changed", "canvas": BENCH, "do": [{"set": "blocks", "to": "event.count"}, _SCORE]},
    _lab("ghost", [{"set": "ghost_on", "to": "not ghost_on"},
                   {"if": "ghost_on", "then": [{"canvas_ghost": BENCH, "blueprint": _BP}],
                    "else": [{"canvas_ghost": BENCH, "blueprint": "''"}]}]),
    _lab("score", [_SCORE, _toast_me("Your bench matches the hut {{player.match}}")]),
    _lab("round", [{"start_timer": "round", "seconds": ROUND_S}, {"set": "locked", "to": False},
                   {"canvas_allow": BENCH, "who": "'everyone'"},
                   {"canvas_label": BENCH, "text": "{{player.name}}'s round"},
                   {"toast": f"{{{{player.name}}}} started a {ROUND_S} s build round"}],
         "not timer.running('round')"),
    {"when": "timer.done", "timer": "round", "do": [
        {"set": "locked", "to": True}, {"canvas_allow": BENCH, "who": "'nobody'"},
        {"canvas_label": BENCH, "text": "Time's up: vote on the board"},
        {"toast": "Time's up! The bench is locked: vote with the stars, or open it again"}]},
    _lab("lock", [{"set": "locked", "to": "not locked"},
                  {"if": "locked", "then": [{"canvas_allow": BENCH, "who": "'nobody'"}],
                   "else": [{"canvas_allow": BENCH, "who": "'everyone'"}, {"canvas_label": BENCH, "text": "''"}]}]),
    _lab("clear", [{"canvas_clear": BENCH}, {"set": "blocks", "to": 0}]),  # back to empty, not the floor
    _lab("keep", [{"canvas_store": BENCH, "slot": "'debug:' + player.key", "player": True},
                  _toast_me("Kept a copy of the bench for you")]),
    _lab("load", [{"canvas_load": BENCH, "slot": "'debug:' + player.key"}, _toast_me("Your copy is back")],
         "canvas_slot('debug:' + player.key) != null"),
    {"when": "pane.button", "pane": "vote", "button": "stars", "if": f"{_VOTE} >= 1 and {_VOTE} <= 5", "do": [
        {"if": "player.my_vote == 0", "then": [{"add": "votes"}]},
        {"set": "vote_total", "to": f"vote_total - player.my_vote + {_VOTE}"},
        {"set_player": "my_vote", "to": _VOTE},
        {"set": "vote_avg", "to": "round(vote_total * 10 / votes) / 10"}]},
]

BUILD_PANE = {
    "format": PANE,
    "size": [2.8, 2.3],
    "title": "Build lab",
    "gap": "md",
    "blocks": [
        {"row": [{"icon": "hammer", "size": 28}, {"heading": "Build lab"}, {"badge": "{{vars.blocks}} blocks",
                                                                          "style": "plain", "align": "end"}],
         "valign": "center", "gap": "sm"},
        {"row": [{"image": BLUEPRINT_PICTURE, "width": 0.35},
                 {"text": "Walk up to the bench and press **Build**. Copy the hut in the picture: show its "
                          "blueprint, then score it.", "width": 0.65}],
         "valign": "center", "gap": "md"},
        {"row": [{"button": "Blueprint", "name": "ghost"}, {"button": "Score it", "name": "score", "style": "plain"},
                 {"button": "Clear", "name": "clear", "style": "warning"}], "gap": "sm"},
        {"row": [{"button": "Start a %d s round" % ROUND_S, "name": "round", "style": "plain"},
                 {"countdown": "round", "seconds": ROUND_S},
                 {"button": "Open the bench", "name": "lock", "style": "plain", "if": "vars.locked"},
                 {"button": "Lock the bench", "name": "lock", "style": "plain", "if": "!vars.locked"}],
         "valign": "center", "gap": "sm"},
        {"row": [{"button": "Keep a copy", "name": "keep", "style": "plain"},
                 {"button": "Put my copy back", "name": "load", "style": "plain"}], "gap": "sm"},
    ],
}

VOTE_PANE = {
    "format": PANE,
    "size": [2.0, 1.25],
    "title": "Rate the bench",
    "gap": "md",
    "blocks": [
        {"row": [{"icon": "star", "size": 28}, {"heading": "Rate the bench"}], "valign": "center", "gap": "sm"},
        {"rating": "stars", "of": 5, "selected": "me.my_vote", "align": "center"},
        {"text": "Average **{{vars.vote_avg}}** from {{vars.votes}} votes. Tap again to change yours.",
         "align": "center"},
    ],
}

# ------------------------------------------------------------------ neon ---
NEON_PANE = {
    "format": PANE,
    "size": [1.6, 1.2],
    "title": "Neon",
    "gap": "sm",
    "blocks": [
        {"heading": "Neon"},
        {"text": "Top to bottom: **pink** pulses, **cyan** blinks, **purple** scrolls, **amber** flickers, "
                 "the **blue** panel is a hologram and the warm strip is a plain lamp. Their light spills onto "
                 "the floor and walls; it shows best at night."},
    ],
}

# ------------------------------------------------------------------- hub ---
WELCOME_PANE = {
    "format": PANE,
    "size": [2.4, 1.35],
    "title": "Debug space",
    "gap": "md",
    "blocks": [
        {"row": [{"icon": "settings", "size": 28}, {"heading": "Debug space"}], "valign": "center", "gap": "sm"},
        {"text": "Toasts west, panes north, NPCs east; building and neon south."},
        {"row": [
            {"button": "Toasts", "name": "go", "value": "toasts", "style": "plain"},
            {"button": "Panes", "name": "go", "value": "panes", "style": "plain"},
            {"button": "NPCs", "name": "go", "value": "npcs", "style": "plain"},
        ], "gap": "sm"},
        {"row": [
            {"button": "Build", "name": "go", "value": "build", "style": "plain"},
            {"button": "Neon", "name": "go", "value": "neon", "style": "plain"},
        ], "gap": "sm"},
    ],
}
STATIONS = ("toasts", "panes", "npcs", "build", "neon")  # spawn names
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
        "blocks": 0, "ghost_on": False, "locked": False, "votes": 0, "vote_total": 0, "vote_avg": 0,
    },
    "player_vars": {"presses": 0, "answer": "", "at_build": False, "match": "", "my_vote": 0},
    "private": {
        "ada_mode": "home", "ada_with": -1, "corner": 0, "corners": CY_LOOP, "look": 0, "dee_away": False,
        "lines": DEE_LINES,
    },
    "private_player_vars": {"greeted": False, "burst": 0, "opened": 0},
    "timers": ["later", "count", "ada_back", "dee_back", "round"],
    "procs": PROCS,
    "rules": [
        # The Lists pane's table follows everyone's presses.
        {"when": "var.changed", "var": "presses", "do": [{"set": "top", "to": "ranking('presses', 5)"}]},
        *TOAST_RULES, *PANE_RULES, *NPC_RULES, *BUILD_RULES, *HUB_RULES,
    ],
}

PANES = {
    "toasts": TOASTS_PANE, "layout": LAYOUT_PANE, "live": LIVE_PANE, "choices": CHOICES_PANE,
    "lists": LISTS_PANE, "media": MEDIA_PANE, "focus": FOCUS_PANE, "mine": MINE_PANE,
    "ada_chat": ADA_CHAT, "dee_chat": DEE_CHAT, "welcome": WELCOME_PANE,
    "build": BUILD_PANE, "vote": VOTE_PANE, "neon": NEON_PANE,
}

# The HUD (0.4.0): the first three chips whose `if` holds show, so the
# walking chips give way to the build chips in the build area. Apps before
# 0.4.0 show the first three and skip the timer.
HUD = [
    {"icon": "party-popper", "label": "toasts", "value": "vars.toasts", "if": "!me.at_build"},
    {"icon": "hand", "label": "my presses", "value": "me.presses", "if": "!me.at_build"},
    {"icon": "circle-check", "label": "match", "value": "me.match", "if": "me.at_build"},
    {"icon": "timer", "label": "left", "timer": "round", "if": "me.at_build"},
    {"icon": "star", "label": "my vote", "value": "me.my_vote", "if": "me.at_build"},
]
