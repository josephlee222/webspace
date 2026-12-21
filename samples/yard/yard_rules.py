"""The Build Yard's rules and panes (0.4.0 M21.9), written as files.

logic/yard.json holds the numbers (how long a bench waits for its builder,
the build-off's times), logic/blueprints.json the blueprints (blueprints.py
writes it) and logic/themes.json the build-off themes; the rules read them
at run time as `data.yard`, `data.bp` and `data.themes`.

Workbenches (canvases bench1..bench6, set `signs`): a visitor claims a free
bench at its sign and builds a blueprint or their free build there. A bench
is theirs while they are in the yard and keep_bench_seconds after they
leave (a dropped phone keeps it). The free build is saved with them (slot
'free:' + key), not with the bench: it comes back on any bench.

Blueprints: the bench shows the blueprint as an outline (canvas_ghost); a
HUD chip shows the match. 100 % finishes at once; Done finishes from 90 %.
Stars: 1 for Done at 90 % or more, 2 for 100 %, 3 for 100 % within par.
The best stars and time per blueprint are saved; tiers open at 6 and 12
stars.

Build-off (machine `off`: idle, lobby, building, voting, results; canvases
ring1..ring8): builders join on the board; with two a lobby countdown
starts; each builder gets a bench, the theme and build_seconds; then every
build is shown in turn (its glow plate lights) and everyone in the arena
rates it 1 to 5 stars, not their own. Ratings, the vote order's builders
and their names stay on the server until the results; the winner's build
goes to the Hall (hall1 is the newest).

Theme of the day (0.4.0 M25-A; canvases contest1..contest8, set
contest_signs, board `today`): each day (rules' time_zone) has a theme
from themes.json. A visitor enters their saved free build: a copy goes to
slot 'entry:' + key and the plinths show the newest entries. Anyone rates
an entry 1 to 5 stars at its plinth's sign, once per entry (not their
own). At midnight (checked every minute, and when a room opens) the entry
with the best average of at least day_min_ratings ratings goes to the
Hall, and the day starts afresh. Entering again replaces an entry; Take my
entry back removes it.

State (all checks run in the room, never in the app):

    claim, claim_names  bench (text) -> builder's player.id (-1 while held)
                        / name
    away, held_key      player.key -> the bench they left (timer `release`)
                        / bench -> the away builder's key
    entrants            player.id (text) -> name: the build-off's joiners
                        (public: the board lists them)
    builder_ids, builder_keys, builder_names
                        ring bench (text) -> its builder, this round
    vote_order, vote_at the ring benches in voting order, and where it is
    vote_sum, vote_n    ring bench -> sum and count of its ratings
    voted               'bench:key' -> that voter's stars
    avg, places         ring bench -> average stars (-1: none), place
    results             the standings, public once the results show
    hall_labels         the Hall's labels, newest first (saved)
    day, day_theme, day_date
                        the contest's day number, theme and date (saved)
    entries             entrants' keys, newest first (saved)
    entry_names, entry_sum, entry_n, entry_ver
                        key -> name, sum and count of ratings, and how many
                        times they entered today (a new entry is rated
                        afresh) (saved)
    rated               key + ':' + version + ':' + voter key -> stars (saved)

Players: stars, wins, match, on_bp (HUD); bench (held, -1 none), at_bench
(last pressed), mode ('', 'blueprint', 'free'), bp, started (when the
blueprint began), match_n (was_n before the last edit), my_stars and best (blueprint -> stars and
seconds, saved), played, saved_at (last free build save), my_ring (their
ring bench, -1), in_arena, vote_mine (their stars for the build shown).
"""

from __future__ import annotations

import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
YARD = json.loads((HERE / "logic" / "yard.json").read_text(encoding="utf-8"))
THEMES = json.loads((HERE / "logic" / "themes.json").read_text(encoding="utf-8"))["themes"]
BENCHES = 6
RING = 8
HALL = 8
CONTEST = 8  # contest plinths: the newest entries of the theme of the day
DAY_ENTRIES = YARD["day_entries"]
# The Hall opens with three of Rivet's own builds (blueprint ids), newest first,
# so a new yard has something on its plinths; build-off winners push them out.
HALL_SEED = ("castle", "lighthouse", "robot")


def _bp_name(bid: str) -> str:
    import blueprints
    return next(name for b, name, _, _ in blueprints.CATALOGUE if b == bid)
STARS = ("☆☆☆", "★☆☆", "★★☆", "★★★")
BOARD_SECONDS = 5  # the Top builders board refreshes at most this often
SAVE_EVERY = 20  # seconds between saves of a free build while it changes
RIVET_HOME = [0.0, 0.0, -10.5]

# Expressions several rules share. map keys are numbers as text.
AT = "text(player.at_bench)"
MINE = "get(claim, text(player.at_bench), -2) == player.id"
AT_CANVAS = "bench{{player.at_bench + 1}}"
MY_CANVAS = "bench{{player.bench + 1}}"
BP = "data.bp.by_id[player.bp]"
FREE_SLOT = "'free:' + player.key"


def toast(text: str) -> dict:
    return {"toast": text, "to": "player.id"}


# --- workbench signs ------------------------------------------------------------

def sign_models(pal, c: dict) -> dict:
    """The models of the bench signs' set: a board on a post, cream with a
    gold rim when free, timber when taken, timber with a gold rim while
    held for a builder who stepped away."""
    from voxel import VoxelGrid
    v = 0.125
    out = {}
    for name, (face, rim) in {"free": (c["sign"], c["gold"]), "taken": (c["timber"][0], c["timber_d"]),
                              "held": (c["timber"][0], c["gold"])}.items():
        g = VoxelGrid((-0.5, 0.0, -0.125), (0.5, 1.5, 0.125), v, pal)
        g.box((-v / 2, 0, -v / 2), (v / 2, 1.5, v / 2), c["post"])
        g.box((-0.5, 0.875, -v), (0.5, 1.5, v), rim)
        g.box((-0.375, 1.0, -v), (0.375, 1.375, v), face)
        # a little hammer on free signs, so a free bench reads from afar
        if name == "free":
            g.box((-0.125, 1.125, -v - 0.0), (0.125, 1.25, v), c["post"])
        out[name] = g
    return out


def sign_prompts() -> dict[str, str]:
    return {"free": "Claim", "taken": "Bench", "held": "Bench"}


# --- theme of the day: the contest plinths' signs ---------------------------------------

def contest_sign_models(pal, c: dict) -> dict:
    """A small easel by each contest plinth: blank cream with a timber rim
    when the plinth is empty, gold-rimmed with a star when it shows an
    entry to rate."""
    from voxel import VoxelGrid
    v = 0.125
    out = {}
    for name, rim in {"empty": c["timber_d"], "entry": c["gold"]}.items():
        g = VoxelGrid((-0.375, 0.0, -0.125), (0.375, 1.25, 0.125), v, pal)
        for x in (-0.25, 0.25 - v):
            g.box((x, 0, -v / 2), (x + v, 1.0, v / 2), c["post"])
        g.box((-0.375, 0.625, -v), (0.375, 1.25, v), rim)
        g.box((-0.25, 0.75, -v), (0.25, 1.125, v), c["sign"])
        if name == "entry":  # a little star
            g.box((-0.125, 0.875, -v), (0.125, 1.0, v), c["gold"])
            g.box((-v / 2, 0.75, -v), (v / 2, 1.125, v), c["gold"])
        out[name] = g
    return out


def contest_sign_prompts() -> dict[str, str]:
    return {"entry": "Rate"}  # an empty plinth's sign has nothing to press


# --- benches ----------------------------------------------------------------------

def _bench_data() -> dict:
    free = f"not has(claim, {AT})"
    return {
        "title": "'Bench ' + text(player.at_bench + 1)",
        "can_claim": f"{free} and player.bench < 0",
        "elsewhere": f"{free} and player.bench >= 0",
        "my_n": "player.bench + 1",
        "mine": MINE,
        "other": f"has(claim, {AT}) and get(claim, {AT}, 0) != -1 and not ({MINE})",
        "held": f"get(claim, {AT}, 0) == -1",
        "owner": f"get(claim_names, {AT}, '')",
        "on_bp": f"{MINE} and player.mode == 'blueprint'",
        "menu": f"{MINE} and player.mode != 'blueprint'",
        "on_free": f"{MINE} and player.mode == 'free'",
        "idle": f"{MINE} and player.mode == ''",
        "bp_name": "get(data.bp.by_id, player.bp, data.bp.by_id.crate).name",
        "match": "player.match",
        "match_n": "player.match_n / 100",
        "can_done": f"player.mode == 'blueprint' and player.match_n >= {YARD['done_percent']}",
        "elapsed": "time_text(max(0, now() - player.started))",
        "par": "time_text(get(data.bp.by_id, player.bp, data.bp.by_id.crate).par)",
        "has_free": f"canvas_slot({FREE_SLOT}) != null",
        "moderate": f"player.role != 'none' and has(claim, {AT}) and not ({MINE})",
    }


def show_bench() -> dict:
    return {"call": "show_bench"}


def _claim() -> list:
    """The current player takes bench player.at_bench."""
    return [
        {"put": "claim", "key": AT, "value": "player.id"},
        {"put": "claim_names", "key": AT, "value": "player.name"},
        {"set_player": "bench", "to": "player.at_bench"},
        {"set_item": "signs", "index": "player.at_bench", "model": "'taken'", "label": "{{player.name}}'s bench"},
        {"canvas_allow": AT_CANVAS, "who": "[player.id]"},
        {"canvas_owner": AT_CANVAS, "who": "player.id"},
        {"canvas_label": AT_CANVAS, "text": "{{player.name}}'s bench"},
        {"canvas_clear": AT_CANVAS},
        {"set_player": "mode", "to": "''"},
    ]


def _store_free() -> dict:
    """Keeps the current player's free build (their bench, in free mode)."""
    return {"if": "player.mode == 'free' and player.bench >= 0", "then": [
        {"canvas_store": MY_CANVAS, "slot": FREE_SLOT, "player": True},
        {"set_player": "saved_at", "to": "now()"}]}


def _stop_blueprint() -> list:
    return [{"set_player": "on_bp", "to": False}, {"set_player": "match", "to": "''"},
            {"set_player": "match_n", "to": 0}, {"canvas_ghost": MY_CANVAS, "blueprint": "''"}]


def _start_free() -> list:
    return [_store_free(), *_stop_blueprint(),
            {"canvas_clear": MY_CANVAS},
            {"canvas_load": MY_CANVAS, "slot": FREE_SLOT},
            {"set_player": "mode", "to": "'free'"},
            {"set_player": "saved_at", "to": "now()"},
            {"hide_pane": "bench", "to": "player.id"},
            {"if": f"canvas_slot({FREE_SLOT}) != null",
             "then": [toast("Your free build is back on bench {{player.bench + 1}}")],
             "else": [toast("Bench {{player.bench + 1}} is yours: build anything, it's saved with you")]}]


def _start_blueprint(bid: str) -> list:
    """Starts blueprint `bid` (an expression) on the player's bench."""
    return [_store_free(),
            {"set_player": "bp", "to": bid},
            {"set_player": "mode", "to": "'blueprint'"},
            {"set_player": "started", "to": "now()"},
            {"set_player": "on_bp", "to": True},
            {"set_player": "match", "to": "'0%'"},
            {"set_player": "match_n", "to": 0},
            {"canvas_clear": MY_CANVAS},
            {"canvas_ghost": MY_CANVAS, "blueprint": f"{BP}.file"},
            {"hide_pane": "blueprints", "to": "player.id"},
            {"hide_pane": "bench", "to": "player.id"},
            {"hide_pane": "finished", "to": "player.id"},
            toast(f"Copy the {{{{{BP}.name}}}}: fill the blue outline. Par {{{{time_text({BP}.par)}}}}")]


def _open(tier: str) -> str:
    return f"player.stars >= data.bp.tiers[{tier}].stars"


def _finish() -> list:
    """Scores the current blueprint (proc finish, player)."""
    took = "now() - player.started"
    best = f"get(player.best, player.bp, 0)"
    return [
        {"set_player": "got", "to": 1},
        {"if": "player.match_n >= 100", "then": [{"set_player": "got", "to": 2},
                                                 {"if": f"{took} <= {BP}.par", "then": [{"set_player": "got", "to": 3}]}]},
        {"set_player": "new_best", "to": f"player.match_n >= 100 and ({best} == 0 or {took} < {best})"},
        {"if": "player.new_best", "then": [{"put_player": "best", "key": "player.bp", "value": f"round({took})"}]},
        {"if": "player.got > get(player.my_stars, player.bp, 0)", "then": [
            {"add_player": "stars", "by": "player.got - get(player.my_stars, player.bp, 0)"},
            {"put_player": "my_stars", "key": "player.bp", "value": "player.got"}]},
        {"set_player": "last_time", "to": f"round({took})"},
        *_stop_blueprint(),
        {"set_player": "mode", "to": "''"},
        {"sound": "done", "to": "player.id"},
        {"hide_pane": "bench", "to": "player.id"},
        {"show_pane": "finished", "to": "player.id", "data": {
            "title": f"{BP}.name",
            "stars": f"{list(STARS)}[player.got]",
            "time": "time_text(player.last_time)",
            "par": f"time_text({BP}.par)",
            "best": f"time_text({best})",
            "has_best": f"{best} > 0",
            "new_best": "player.new_best",
            "perfect": "player.got == 3",
            "full": "player.got == 2",
            "close": "player.got == 1",
            "next": f"data.bp.by_id[{BP}.next].name",
            "next_open": f"{_open(f'data.bp.by_id[{BP}.next].tier')}",
            "total": "player.stars",
        }},
        {"if": "player.got == 3",
         "then": [toast(f"★★★ {{{{{BP}.name}}}} in {{{{time_text(player.last_time)}}}}, within par!")],
         "else": [toast(f"{{{{{STARS_EXPR}}}}} {{{{{BP}.name}}}} done in {{{{time_text(player.last_time)}}}}")]},
    ]


STARS_EXPR = f"{list(STARS)}[player.got]"


def _release() -> list:
    """Frees bench arg.bench (its builder left and did not come back)."""
    b, canvas = "text(arg.bench)", "bench{{arg.bench + 1}}"
    return [{"remove": "claim", "key": b}, {"remove": "claim_names", "key": b}, {"remove": "held_key", "key": b},
            {"set_item": "signs", "index": "arg.bench", "model": "'free'", "label": "Free bench"},
            {"canvas_allow": canvas, "who": "'nobody'"}, {"canvas_owner": canvas},
            {"canvas_label": canvas, "text": ""}, {"canvas_ghost": canvas, "blueprint": "''"},
            {"canvas_clear": canvas}]


def _leave_bench() -> list:
    """The builder leaves their bench on purpose (current player)."""
    return [_store_free(), *_stop_blueprint(),
            {"set": "releasing", "to": "player.bench"},
            {"set_player": "bench", "to": -1},
            {"set_player": "mode", "to": "''"},
            {"call": "release_bench", "args": {"bench": "releasing"}}]


def _away() -> list:
    """The builder leaves the yard: their bench waits keep_bench_seconds for
    them (at once without a key, which nobody could come back with)."""
    return [_store_free(),
            {"if": "player.key != ''",
             "then": [{"put": "away", "key": "player.key", "value": "player.bench"},
                      {"put": "claim", "key": "text(player.bench)", "value": -1},
                      {"put": "held_key", "key": "text(player.bench)", "value": "player.key"},
                      {"start_timer": "release", "key": "player.key", "seconds": "data.yard.keep_bench_seconds"},
                      {"set_item": "signs", "index": "player.bench", "model": "'held'",
                       "label": "Held for {{player.name}}"},
                      {"canvas_allow": MY_CANVAS, "who": "'nobody'"}],
             "else": [{"set": "releasing", "to": "player.bench"},
                      {"call": "release_bench", "args": {"bench": "releasing"}}]},
            {"set_player": "bench", "to": -1}]


def _come_back() -> list:
    b = "get(away, player.key, -1)"
    return [{"if": "player.key != '' and has(away, player.key)", "then": [
        {"stop_timer": "release", "key": "player.key"},
        {"remove": "held_key", "key": f"text({b})"},
        {"set_player": "bench", "to": b},
        {"set_player": "at_bench", "to": b},
        {"remove": "away", "key": "player.key"},
        {"put": "claim", "key": AT, "value": "player.id"},
        {"put": "claim_names", "key": AT, "value": "player.name"},
        {"set_item": "signs", "index": "player.bench", "model": "'taken'", "label": "{{player.name}}'s bench"},
        {"canvas_allow": MY_CANVAS, "who": "[player.id]"},
        {"canvas_owner": MY_CANVAS, "who": "player.id"},
        toast("Welcome back! Bench {{player.bench + 1}} is still yours")]}]


def bench_rules() -> list:
    claim_then = lambda then: [  # noqa: E731
        {"if": f"not has(claim, {AT}) and player.bench < 0", "then": [{"call": "claim"}, *then],
         "else": [{"if": f"{MINE}", "then": then,
                   "else": [{"if": "player.bench >= 0",
                             "then": [toast("You already have bench {{player.bench + 1}}")],
                             "else": [toast("Someone just took this bench"), show_bench()]}]}]}]
    return [
        {"when": "interact", "target": "signs", "do": [
            {"set_player": "at_bench", "to": "event.index"}, show_bench()]},
        {"when": "pane.button", "pane": "bench", "button": "free", "do": claim_then([{"call": "start_free"}])},
        {"when": "pane.button", "pane": "bench", "button": "blueprint", "do": claim_then([
            {"hide_pane": "bench", "to": "player.id"}, {"call": "show_picker"}])},
        {"when": "pane.button", "pane": "bench", "button": "done",
         "if": f"{MINE} and player.mode == 'blueprint' and player.match_n >= {YARD['done_percent']}",
         "do": [{"call": "finish"}]},
        {"when": "pane.button", "pane": "bench", "button": "save", "if": f"{MINE}", "do": [
            _store_free(), toast("Saved: your free build comes back on any bench"), show_bench()]},
        {"when": "pane.button", "pane": "bench", "button": "restart", "if": f"{MINE} and player.mode == 'blueprint'",
         "do": [{"call": "start_blueprint", "args": {"id": "player.bp"}}]},
        {"when": "pane.button", "pane": "bench", "button": "leave", "if": f"{MINE}", "do": [
            *_leave_bench(), {"hide_pane": "bench", "to": "player.id"},
            toast("Bench {{player.at_bench + 1}} is free again")]},
        {"when": "pane.button", "pane": "bench", "button": "moderate",
         "if": f"player.role != 'none' and has(claim, {AT})", "do": [
             {"canvas_clear": AT_CANVAS}, toast("Bench {{player.at_bench + 1}} cleared"),
             {"set": "releasing", "to": "player.at_bench"},
             {"each_player": [toast("A moderator cleared your bench")], "if": "player.bench == releasing"},
             {"set_player": "match", "to": "'0%'", "who": f"get(claim, {AT}, -1)"},
             {"set_player": "match_n", "to": 0, "who": f"get(claim, {AT}, -1)"}]},
        {"when": "pane.button", "pane": "bench", "button": "close", "do": [{"hide_pane": "bench", "to": "player.id"}]},
        {"when": "player.leave", "if": "player.bench >= 0", "do": _away()},
        {"when": "timer.done", "timer": "release", "do": [
            {"set": "releasing", "to": "get(away, event.key, -1)"},
            {"remove": "away", "key": "event.key"},
            {"if": "releasing >= 0", "then": [{"call": "release_bench", "args": {"bench": "releasing"}}]}]},
    ]


# --- blueprints ----------------------------------------------------------------------

def _picker_data(order: list[str]) -> dict:
    data = {"stars": "player.stars", "has_bench": "player.bench >= 0", "no_bench": "player.bench < 0",
            "open1": _open(1), "open2": _open(2), "need1": "data.bp.tiers[1].stars",
            "need2": "data.bp.tiers[2].stars"}
    for i, bid in enumerate(order):
        data[f"s{i}"] = f"{list(STARS)}[get(player.my_stars, '{bid}', 0)]"
    return data


def blueprint_rules(order: list[str]) -> list:
    return [
        {"when": "pane.button", "pane": "blueprints", "button": "pick", "do": [
            {"if": "player.bench < 0",
             "then": [toast("Claim a free bench first: press a sign by the benches")],
             "else": [{"if": f"has(data.bp.by_id, event.value) and {_open('data.bp.by_id[event.value].tier')}",
                       "then": [{"call": "start_blueprint", "args": {"id": "event.value"}}],
                       "else": [toast("Earn more stars to open that one")]}]}]},
        {"when": "pane.button", "pane": "blueprints", "button": "close",
         "do": [{"hide_pane": "blueprints", "to": "player.id"}]},
        {"when": "pane.button", "pane": "finished", "button": "again", "if": "player.bench >= 0",
         "do": [{"call": "start_blueprint", "args": {"id": "player.bp"}}]},
        {"when": "pane.button", "pane": "finished", "button": "next",
         "if": f"player.bench >= 0 and {_open(f'data.bp.by_id[{BP}.next].tier')}",
         "do": [{"call": "start_blueprint", "args": {"id": f"{BP}.next"}}]},
        {"when": "pane.button", "pane": "finished", "button": "pick",
         "do": [{"hide_pane": "finished", "to": "player.id"}, {"call": "show_picker"}]},
        {"when": "pane.button", "pane": "finished", "button": "close",
         "do": [{"hide_pane": "finished", "to": "player.id"}]},
        # Building on the own bench: the match for a blueprint (100 % ends
        # it), a save now and then for a free build.
        {"when": "canvas.changed", "if": "event.canvas == 'bench' + text(player.bench + 1)", "do": [
            {"if": "player.mode == 'blueprint'", "then": [
                {"set_player": "was_n", "to": "player.match_n"},
                {"set_player": "match_n", "to": f"canvas_match(event.canvas, {BP}.file).percent"},
                # crossing Done's line: say how to finish (the bench pane is shut while building)
                {"if": f"player.was_n < {YARD['done_percent']} and player.match_n >= {YARD['done_percent']} "
                       "and player.match_n < 100",
                 "then": [toast("{{floor(player.match_n)}}%: press your bench's sign and Done to finish, "
                                "or fill it all for more stars")]},
                {"set_player": "match", "to": "text(floor(player.match_n)) + '%'"},
                {"if": "player.match_n >= 100", "then": [{"call": "finish"}]}]},
            {"if": f"player.mode == 'free' and now() - player.saved_at >= {SAVE_EVERY}", "then": [_store_free()]}]},
    ]


# --- the build-off ---------------------------------------------------------------------

PHASES = ("idle", "lobby", "building", "voting", "results")


def _ring_reset(i: int) -> list:
    c = f"ring{i + 1}"
    return [{"canvas_allow": c, "who": "'nobody'"}, {"canvas_owner": c}, {"canvas_label": c, "text": ""}]


def _assign() -> list:
    """Run for each entrant (each_player): a ring bench, the theme, go."""
    n = "text(assign_n)"
    canvas = "ring{{assign_n + 1}}"
    teleports = [{"if": f"assign_n == {i}", "then": [{"teleport": f"ring{i + 1}", "who": "player.id"}]}
                 for i in range(RING)]
    return [
        {"put": "builder_ids", "key": n, "value": "player.id"},
        {"put": "builder_keys", "key": n, "value": "player.key"},
        {"put": "builder_names", "key": n, "value": "player.name"},
        {"set_player": "my_ring", "to": "assign_n"},
        {"set_player": "in_round", "to": True},
        {"canvas_clear": canvas},
        {"canvas_allow": canvas, "who": "[player.id]"},
        {"canvas_owner": canvas, "who": "player.id"},
        {"canvas_label": canvas, "text": "Build {{assign_n + 1}}"},
        {"call": "teleport_ring"},
        {"add": "assign_n"},
    ], teleports


def _glow(show: str) -> list:
    """Lights the glow plate of ring bench `show` (an expression; -1: none)."""
    out = []
    for i in range(RING):
        out.append({"if": f"{show} == {i}", "then": [{"show": f"glow{i + 1}"}], "else": [{"hide": f"glow{i + 1}"}]})
    return out


def _vote_data() -> dict:
    return {"title": "'Build ' + text(vote_at + 1) + ' of ' + text(round_n)",
            "own": "player.my_ring == voting_build", "rate": "player.my_ring != voting_build",
            "mine": "player.vote_mine", "theme": "theme"}


def _show_vote() -> dict:
    """The rating sheet for the build shown now (current player)."""
    return {"show_pane": "vote", "to": "player.id", "data": _vote_data()}


def _place_expr(i: int) -> str:
    me = f"get(avg, '{i}', -2)"
    others = ", ".join(f"get(avg, '{j}', -2) > {me}" for j in range(RING) if j != i)
    return f"1 + count([{others}], true)"


def buildoff_procs() -> dict:
    assign, teleports = _assign()
    return {
        "teleport_ring": {"player": True, "do": teleports},
        "assign": {"player": True, "do": assign},
        "phase_flags": {"args": ["name"], "do": [{"set": f"p_{p}", "to": f"arg.name == '{p}'"} for p in PHASES]},
        "glow": {"args": ["at"], "do": _glow("arg.at")},
        "ring_reset": {"do": [a for i in range(RING) for a in _ring_reset(i)]},
        "start_vote": {"do": [
            {"set": "voting_build", "to": "get(vote_order, vote_at, 0)"},
            {"set": "vote_now", "to": "vote_at + 1"},
            {"call": "glow", "args": {"at": "voting_build"}},
            {"start_timer": "vote", "seconds": "data.yard.vote_seconds"},
            {"each_player": [{"set_player": "vote_mine", "to": "0"}, _show_vote()],
             "if": "player.in_arena or player.my_ring >= 0"}]},
        "averages": {"do": [
            {"if": f"{i} < round_n", "then": [
                {"if": f"get(vote_n, '{i}', 0) > 0",
                 "then": [{"put": "avg", "key": f"'{i}'", "value": f"get(vote_sum, '{i}', 0) / get(vote_n, '{i}', 1)"}],
                 "else": [{"put": "avg", "key": f"'{i}'", "value": -1}]}]} for i in range(RING)]},
        "places": {"do": [{"if": f"{i} < round_n", "then": [{"put": "places", "key": f"'{i}'", "value": _place_expr(i)}]}
                          for i in range(RING)]},
        # The standing of ring bench arg.i if it came arg.place.
        "standing": {"args": ["i", "place"], "do": [
            {"if": "arg.i < round_n and get(places, text(arg.i), 0) == arg.place", "then": [
                {"push": "results", "value": {"place": 0, "name": "", "stars": ""}},
                {"set_at": "results", "at": ["len(results) - 1", "'place'"], "to": "arg.place"},
                {"set_at": "results", "at": ["len(results) - 1", "'name'"],
                 "to": "get(builder_names, text(arg.i), '?')"},
                {"if": "get(avg, text(arg.i), -1) >= 0",
                 "then": [{"set_at": "results", "at": ["len(results) - 1", "'stars'"],
                           "to": "text(round(get(avg, text(arg.i), 0) * 10) / 10) + ' ★'"}],
                 "else": [{"set_at": "results", "at": ["len(results) - 1", "'stars'"], "to": "'no votes'"}]},
                {"if": "winner < 0 and arg.place == 1", "then": [{"set": "winner", "to": "arg.i"}]}]}]},
        "place_row": {"args": ["place"], "do": [{"call": "standing", "args": {"i": i, "place": "arg.place"}}
                                                for i in range(RING)]},
        "hall": {"do": [
            *[{"canvas_copy": f"hall{i + 1}", "from": f"hall{i}"} for i in range(HALL - 1, 0, -1)],
            {"canvas_copy": "hall1", "from": "ring{{winner + 1}}"},
            {"call": "hall_add", "args": {
                "text": "theme + ', by ' + get(builder_names, text(winner), '?') + ', ' + date_text(now())"}}]},
        "hall_labels": {"do": [{"canvas_label": f"hall{i + 1}", "text": f"{{{{get(hall_labels, {i}, '')}}}}"}
                               for i in range(HALL)]},
    }


def machine() -> dict:
    return {"initial": "idle", "states": {
        "idle": {"on_enter": [
            {"call": "phase_flags", "args": {"name": "'idle'"}},
            {"each_player": [{"set_player": "my_ring", "to": -1}, {"set_player": "in_round", "to": False},
                             {"set_player": "can_keep", "to": False}]},
            {"call": "glow", "args": {"at": -1}},
            {"call": "ring_reset"}]},
        "lobby": {"on_enter": [
            {"call": "phase_flags", "args": {"name": "'lobby'"}},
            {"start_timer": "lobby", "seconds": "data.yard.lobby_seconds"},
            {"toast": "A build-off starts in {{data.yard.lobby_seconds}} s: join on the board in the arena"}]},
        "building": {"on_enter": [
            {"call": "phase_flags", "args": {"name": "'building'"}},
            {"if": "len(theme_deck) == 0", "then": [{"set": "theme_deck", "to": f"shuffle({list(range(len(THEMES)))})"}]},
            {"set": "theme", "to": "data.themes.themes[theme_deck[0]]"},
            {"remove": "theme_deck", "key": 0},
            {"set": "builder_ids", "to": {}}, {"set": "builder_keys", "to": {}}, {"set": "builder_names", "to": {}},
            {"set": "vote_sum", "to": {}}, {"set": "vote_n", "to": {}}, {"set": "voted", "to": {}},
            {"set": "avg", "to": {}}, {"set": "places", "to": {}}, {"set": "results", "to": []},
            {"set": "assign_n", "to": 0},
            {"each_player": [{"call": "assign"}], "if": "has(entrants, text(player.id))"},
            {"set": "round_n", "to": "assign_n"},
            {"start_timer": "building", "seconds": "data.yard.build_seconds"},
            {"sound": "horn"},
            {"toast": "Build-off! The theme is **{{theme}}**: {{time_text(data.yard.build_seconds)}} to build"}]},
        "voting": {"on_enter": [
            {"call": "phase_flags", "args": {"name": "'voting'"}},
            *[{"canvas_allow": f"ring{i + 1}", "who": "'nobody'"} for i in range(RING)],
            {"each_player": [{"set_player": "in_round", "to": False}, {"teleport": "arena", "who": "player.id"}],
             "if": "player.my_ring >= 0"},
            {"set": "vote_order", "to": "shuffle(data.yard.orders[round_n])"},
            {"set": "vote_at", "to": 0},
            {"sound": "horn"},
            {"toast": "Time's up! Rate each build from 1 to 5 stars as it lights up"},
            {"call": "start_vote"}]},
        "results": {"on_enter": [
            {"call": "phase_flags", "args": {"name": "'results'"}},
            {"call": "glow", "args": {"at": -1}},
            {"each_player": [{"hide_pane": "vote", "to": "player.id"}]},
            {"call": "averages"}, {"call": "places"},
            {"set": "winner", "to": -1},
            *[{"call": "place_row", "args": {"place": p}} for p in range(1, RING + 1)],
            {"if": "winner >= 0 and get(vote_n, text(winner), 0) > 0", "then": [
                {"add_player": "wins", "by": 1, "who": "get(builder_ids, text(winner), -1)"},
                {"sound": "done", "to": "get(builder_ids, text(winner), -1)"},
                {"call": "hall"},
                {"toast": "Build-off over! {{get(builder_names, text(winner), '?')}} wins with "
                          "{{round(get(avg, text(winner), 0) * 10) / 10}} stars"}],
             "else": [{"toast": "Build-off over! No votes this time, so no winner"}]},
            {"each_player": [{"add_player": "played", "by": 1}, {"set_player": "can_keep", "to": True}],
             "if": "player.my_ring >= 0"},
            {"add": "rounds"},
            {"start_timer": "results", "seconds": "data.yard.results_seconds"}]},
    }}


def buildoff_rules() -> list:
    joined = "has(entrants, text(player.id))"
    return [
        {"when": "pane.button", "pane": "buildoff", "button": "join", "do": [
            {"if": "not (p_idle or p_lobby)",
             "then": [toast("A build-off is on: join the next one")],
             "else": [{"if": joined,
                       "then": [toast("You're in! It starts when the countdown ends")],
                       "else": [{"if": "len(keys(entrants)) >= data.yard.max_builders",
                                 "then": [toast("The build-off is full")],
                                 "else": [{"put": "entrants", "key": "text(player.id)", "value": "player.name"},
                                          toast("You're in the build-off!"),
                                          {"if": "p_idle and len(keys(entrants)) >= data.yard.min_builders",
                                           "then": [{"goto": "lobby", "machine": "off"}]},
                                          {"if": "p_lobby and len(keys(entrants)) >= data.yard.max_builders",
                                           "then": [{"start_timer": "lobby", "seconds": 5}]}]}]}]}]},
        {"when": "pane.button", "pane": "buildoff", "button": "leave", "if": f"{joined} and (p_idle or p_lobby)",
         "do": [{"remove": "entrants", "key": "text(player.id)"}, toast("You left the build-off"),
                {"call": "lobby_check"}]},
        {"when": "player.leave", "if": f"{joined} and (p_idle or p_lobby)",
         "do": [{"remove": "entrants", "key": "text(player.id)"}, {"call": "lobby_check"}]},
        {"when": "timer.done", "timer": "lobby", "if": "p_lobby", "do": [{"goto": "building", "machine": "off"}]},
        {"when": "timer.done", "timer": "building", "if": "p_building", "do": [{"goto": "voting", "machine": "off"}]},
        # A builder who leaves keeps their build in the vote; with one left
        # the round is off.
        {"when": "player.leave", "if": "p_building and player.in_round", "do": [
            {"set_player": "in_round", "to": False},
            {"if": "players_with('in_round', true) < data.yard.min_builders", "then": [
                {"toast": "Not enough builders left: this build-off is off"},
                {"stop_timer": "building"},
                {"set": "entrants", "to": {}},
                {"goto": "idle", "machine": "off"}]}]},
        {"when": "timer.done", "timer": "vote", "if": "p_voting", "do": [
            {"add": "vote_at"},
            {"if": "vote_at < round_n", "then": [{"call": "start_vote"}],
             "else": [{"goto": "results", "machine": "off"}]}]},
        {"when": "pane.button", "pane": "vote", "button": "stars",
         "if": "p_voting and player.my_ring != voting_build and number(event.value, 0) >= 1 "
               "and number(event.value, 0) <= 5",
         "do": [
             {"set": "vote_key", "to": "text(voting_build) + ':' + player.key"},
             {"if": "not has(voted, vote_key)", "then": [{"add": "vote_n", "key": "text(voting_build)"}]},
             {"add": "vote_sum", "key": "text(voting_build)",
              "by": "number(event.value, 0) - get(voted, vote_key, 0)"},
             {"put": "voted", "key": "vote_key", "value": "number(event.value, 0)"},
             {"set_player": "vote_mine", "to": "number(event.value, 0)"},
             _show_vote()]},
        {"when": "pane.button", "pane": "vote", "button": "close", "do": [{"hide_pane": "vote", "to": "player.id"}]},
        # After the results, a builder can keep their round's build as their
        # free build (it replaces the one they had).
        {"when": "pane.button", "pane": "buildoff", "button": "keep", "if": "player.can_keep and player.my_ring >= 0",
         "do": [{"canvas_store": "ring{{player.my_ring + 1}}", "slot": FREE_SLOT, "player": True},
                {"set_player": "can_keep", "to": False},
                toast("Kept! It's your free build now: open it on any bench")]},
        {"when": "timer.done", "timer": "results", "if": "p_results",
         "do": [{"set": "entrants", "to": {}}, {"goto": "idle", "machine": "off"}]},
        {"when": "zone.enter", "zone": "arena", "do": [
            {"set_player": "in_arena", "to": True},
            {"if": "p_voting", "then": [{"set_player": "vote_mine",
                                        "to": "get(voted, text(voting_build) + ':' + player.key, 0)"},
                                       _show_vote()]}]},
        {"when": "zone.exit", "zone": "arena", "do": [{"set_player": "in_arena", "to": False}]},
    ]


# --- theme of the day -------------------------------------------------------------------

ENTRY_SLOT = "'entry:' + player.key"
DAY_THEME = "data.themes.themes[today() % len(data.themes.themes)]"
RATE_KEY = "player.rate_key + ':' + text(get(entry_ver, player.rate_key, 0)) + ':' + player.key"
ENTERED = "has(entry_names, player.key)"


def _without(key: str) -> list:
    """Takes `key` (an expression) out of `entries` (procs have no loops:
    one call per place)."""
    return [{"set": "day_key", "to": key}, {"set": "day_keep", "to": []},
            *[{"call": "keep_if", "args": {"i": i}} for i in range(DAY_ENTRIES)],
            {"set": "entries", "to": "day_keep"}]


def day_procs() -> dict:
    """Procs hold at most 32 actions, so the per-place steps are small procs
    called once per place (arg.i)."""
    k = "get(entries, arg.i, '')"
    n = f"get(entry_n, {k}, 0)"
    avg = f"get(entry_sum, {k}, 0) / max(1, {n})"
    c = "contest{{arg.i + 1}}"
    name = "{{get(entry_names, entries[arg.i], '?')}}"
    return {
        "keep_if": {"args": ["i"], "do": [{"if": "get(entries, arg.i, day_key) != day_key", "then": [
            {"push": "day_keep", "value": "entries[arg.i]"}]}]},
        "best_if": {"args": ["i"], "do": [
            {"if": f"{k} != '' and {n} >= data.yard.day_min_ratings and {avg} > day_best", "then": [
                {"set": "day_best", "to": avg}, {"set": "day_winner", "to": k}]}]},
        "drop_if": {"args": ["i"], "do": [
            {"if": "arg.i < len(entries)", "then": [{"canvas_drop": "'entry:' + entries[arg.i]"}]}]},
        "contest_put": {"args": ["i"], "do": [
            {"canvas_clear": c},
            {"if": "arg.i < len(entries)", "then": [{"canvas_load": c, "slot": "'entry:' + entries[arg.i]"}]}]},
        "contest_label": {"args": ["i"], "do": [{"if": "arg.i < len(entries)", "then": [
            {"canvas_label": c, "text": f"{name}'s entry"},
            {"set_item": "contest_signs", "index": "arg.i", "model": "'entry'",
             "label": f"{name} · {{{{get(entry_n, entries[arg.i], 0)}}}} rated"}],
            "else": [{"canvas_label": c, "text": ""},
                     {"set_item": "contest_signs", "index": "arg.i", "model": "'empty'", "label": "Free plinth"}]}]},
        # Puts the newest entries on the plinths (only when the list
        # changes: a load sends the whole build to everyone).
        "contest_show": {"do": [*[{"call": "contest_put", "args": {"i": i}} for i in range(CONTEST)],
                                {"call": "contest_labels"}]},
        # The plinths' labels and the board's count (after a rating too).
        "contest_labels": {"do": [*[{"call": "contest_label", "args": {"i": i}} for i in range(CONTEST)],
                                  {"set": "day_count", "to": "len(entries)"}]},
        "day_pick": {"do": [{"set": "day_best", "to": 0}, {"set": "day_winner", "to": "''"},
                            *[{"call": "best_if", "args": {"i": i}} for i in range(DAY_ENTRIES)]]},
        "day_hall": {"do": [{"if": "day_winner != ''", "then": [
            *[{"canvas_copy": f"hall{i + 1}", "from": f"hall{i}"} for i in range(HALL - 1, 0, -1)],
            {"canvas_clear": "hall1"},
            {"canvas_load": "hall1", "slot": "'entry:' + day_winner"},
            {"call": "hall_add", "args": {
                "text": "day_theme + ', by ' + get(entry_names, day_winner, '?') + ', ' + day_date"}},
            {"set": "day_last", "to": "get(entry_names, day_winner, '?') + ' won ' + day_theme"},
            {"chat": "{{day_last}} yesterday: their build is in the Hall of builds"}],
            "else": [{"set": "day_last", "to": "''"}]}]},
        "day_reset": {"do": [
            *[{"call": "drop_if", "args": {"i": i}} for i in range(DAY_ENTRIES)],
            {"set": "entries", "to": []}, {"set": "entry_names", "to": {}}, {"set": "entry_sum", "to": {}},
            {"set": "entry_n", "to": {}}, {"set": "entry_ver", "to": {}}, {"set": "rated", "to": {}},
            {"set": "day", "to": "today()"},
            {"set": "day_theme", "to": DAY_THEME},
            {"set": "day_date", "to": "date_text(now())"},
            {"each_player": [{"set_player": "entered", "to": False}]}]},
        # A new day: yesterday's best entry to the Hall, then a fresh start.
        "day_check": {"do": [
            {"if": "day != today()", "then": [{"call": "day_pick"}, {"call": "day_hall"}, {"call": "day_reset"},
                                              {"call": "contest_show"}]},
            {"start_timer": "day", "seconds": "data.yard.day_check_seconds"}]},
        "show_rate": {"player": True, "do": [{"show_pane": "rate", "to": "player.id", "data": {
            "name": "get(entry_names, player.rate_key, '?')", "theme": "day_theme",
            "own": "player.rate_key == player.key", "rate": "player.rate_key != player.key",
            "mine": f"get(rated, {RATE_KEY}, 0)"}}]},
        "take_back": {"player": True, "do": [
            *_without("player.key"),
            {"canvas_drop": ENTRY_SLOT},
            {"remove": "entry_names", "key": "player.key"}, {"remove": "entry_sum", "key": "player.key"},
            {"remove": "entry_n", "key": "player.key"},
            {"set_player": "entered", "to": False}]},
        # Adds a label to the Hall's (newest first), as the copy to hall1 did.
        "hall_add": {"args": ["text"], "do": [
            {"set": "hall_labels", "to": "[arg.text] + hall_labels"},
            {"if": f"len(hall_labels) > {HALL}", "then": [{"remove": "hall_labels", "key": HALL}]},
            {"call": "hall_labels"}]},
    }


def day_rules() -> list:
    return [
        {"when": "timer.done", "timer": "day", "do": [{"call": "day_check"}]},
        {"when": "player.join", "do": [{"set_player": "entered", "to": ENTERED}]},
        {"when": "pane.button", "pane": "today", "button": "enter", "do": [
            {"call": "day_check"},
            _store_free(),  # the latest of a free build still on the bench
            {"if": f"canvas_slot({FREE_SLOT}) == null",
             "then": [toast("Make a free build on a bench first: it's what you enter")],
             "else": [{"if": f"not ({ENTERED}) and len(entries) >= {DAY_ENTRIES}",
                       "then": [toast("Today's contest is full: try again tomorrow")],
                       "else": [
                           {"if": ENTERED, "then": [{"call": "take_back"}]},
                           {"canvas_clear": "contest1"},
                           {"canvas_load": "contest1", "slot": FREE_SLOT},
                           {"canvas_store": "contest1", "slot": ENTRY_SLOT, "player": True},
                           {"set": "entries", "to": "[player.key] + entries"},
                           {"put": "entry_names", "key": "player.key", "value": "player.name"},
                           {"add": "entry_ver", "key": "player.key"},
                           {"set_player": "entered", "to": True},
                           {"call": "contest_show"},
                           {"sound": "chime", "to": "player.id"},
                           toast("Your free build is on the first contest plinth. Ratings are open until "
                                 "midnight!")]}]}]},
        {"when": "pane.button", "pane": "today", "button": "back", "if": ENTERED, "do": [
            {"call": "take_back"}, {"call": "contest_show"},
            toast("Your entry is back with you: enter again any time today")]},
        {"when": "interact", "target": "contest_signs", "if": "event.index < len(entries)", "do": [
            {"set_player": "rate_key", "to": "entries[event.index]"}, {"call": "show_rate"}]},
        {"when": "pane.button", "pane": "rate", "button": "stars",
         "if": "has(entry_names, player.rate_key) and player.rate_key != player.key "
               "and number(event.value, 0) >= 1 and number(event.value, 0) <= 5",
         "do": [
             {"set": "day_key", "to": RATE_KEY},
             {"if": "not has(rated, day_key)", "then": [{"add": "entry_n", "key": "player.rate_key"}]},
             {"add": "entry_sum", "key": "player.rate_key", "by": "number(event.value, 0) - get(rated, day_key, 0)"},
             {"put": "rated", "key": "day_key", "value": "number(event.value, 0)"},
             {"call": "contest_labels"},
             {"call": "show_rate"}]},
        {"when": "pane.button", "pane": "rate", "button": "close", "do": [{"hide_pane": "rate", "to": "player.id"}]},
    ]


# --- Rivet ---------------------------------------------------------------------------

def rivet_procs(signs: list[list[float]]) -> dict:
    lead = [{"set": "led", "to": False}]
    for i, (x, y, z) in enumerate(signs):
        lead.append({"if": f"not led and not has(claim, '{i}')", "then": [
            {"npc_lead": "rivet", "to": [x - 1.0, 0.0, z + 0.75], "who": "player.id"},
            {"set": "led", "to": True}, {"set": "lead_bench", "to": i}]})
    lead.append({"if": "not led", "then": [{"npc_say": "rivet", "text": "Every bench is busy! Try a build-off, "
                                                                     "or wait a minute."}]})
    return {"lead_to_bench": {"player": True, "do": lead},
            "rivet": {"args": ["view"], "player": True, "do": [
                {"set_player": "rivet_view", "to": "arg.view"},
                {"show_pane": "rivet_chat", "to": "player.id", "data": {
                    "menu": "player.rivet_view == 'menu'", "help": "player.rivet_view == 'help'",
                    "need": "player.rivet_view == 'need'", "name": "player.name",
                    "first": "not player.met_rivet"}}]}}


def rivet_rules() -> list:
    return [
        {"when": "player.join", "if": "event.first", "do": [
            {"npc_face": "rivet", "who": "player.id"},
            {"npc_say": "rivet", "text": "Welcome to the Build Yard, {{player.name}}! Come and talk to me."}]},
        {"when": "player.join", "do": _come_back()},
        {"when": "interact", "target": "rivet", "do": [{"call": "rivet", "args": {"view": "'menu'"}},
                                                       {"set_player": "met_rivet", "to": True}]},
        {"when": "pane.button", "pane": "rivet_chat", "button": "go", "do": [
            {"call": "rivet", "args": {"view": "event.value"}}]},
        {"when": "pane.button", "pane": "rivet_chat", "button": "plans", "do": [
            {"if": "player.bench >= 0",
             "then": [{"hide_pane": "rivet_chat", "to": "player.id"}, {"call": "show_picker"}],
             "else": [{"call": "rivet", "args": {"view": "'need'"}}]}]},
        {"when": "pane.button", "pane": "rivet_chat", "button": "lead", "do": [
            {"hide_pane": "rivet_chat", "to": "player.id"}, {"call": "lead_to_bench"}]},
        {"when": "pane.button", "pane": "rivet_chat", "button": "bye", "do": [
            {"hide_pane": "rivet_chat", "to": "player.id"},
            {"npc_say": "rivet", "text": "Happy building!"}]},
        {"when": "npc.arrived", "npc": "rivet", "if": "event.who != null and led", "do": [
            {"set": "led", "to": False},
            {"npc_say": "rivet", "text": "Here's bench {{lead_bench + 1}}! Press its sign to claim it."},
            {"start_timer": "rivet_home", "seconds": 5}]},
        {"when": "timer.done", "timer": "rivet_home", "do": [{"npc_go": "rivet", "to": RIVET_HOME}]},
        {"when": "npc.arrived", "npc": "rivet", "if": "event.who == null",
         "do": [{"npc_face": "rivet", "yaw": 180}]},
    ]


# --- boards and the room --------------------------------------------------------------

def room_rules() -> list:
    return [
        {"when": "room.start", "do": [
            {"call": "hall_labels"},
            {"call": "day_check"},
            {"call": "contest_show"},
            {"set_pane": "top", "data": _top_data()}]},
        {"when": "var.changed", "var": "wins", "if": "not timer.running('board')",
         "do": [{"start_timer": "board", "seconds": BOARD_SECONDS}]},
        {"when": "var.changed", "var": "stars", "if": "not timer.running('board')",
         "do": [{"start_timer": "board", "seconds": BOARD_SECONDS}]},
        {"when": "timer.done", "timer": "board", "do": [{"set_pane": "top", "data": _top_data()}]},
    ]


def _top_data() -> dict:
    return {"wins": "saved_ranking('wins', 5)", "stars": "saved_ranking('stars', 5)"}


def procs(signs: list[list[float]], order: list[str]) -> dict:
    return {
        "show_bench": {"player": True, "do": [{"show_pane": "bench", "to": "player.id", "data": _bench_data()}]},
        "show_picker": {"player": True, "do": [{"show_pane": "blueprints", "to": "player.id",
                                                 "data": _picker_data(order)}]},
        "finish": {"player": True, "do": _finish()},
        "claim": {"player": True, "do": _claim()},
        "start_free": {"player": True, "do": _start_free()},
        "start_blueprint": {"args": ["id"], "player": True, "do": _start_blueprint("arg.id")},
        "release_bench": {"args": ["bench"], "do": _release()},
        "lobby_check": {"do": [{"if": "p_lobby and len(keys(entrants)) < data.yard.min_builders", "then": [
            {"stop_timer": "lobby"}, {"toast": "The build-off needs another builder: it waits on the board"},
            {"goto": "idle", "machine": "off"}]}]},
        **buildoff_procs(),
        **day_procs(),
        **rivet_procs(signs),
    }


def rules(signs: list[list[float]], order: list[str]) -> dict:
    return {
        "format": "webspace-rules/1",
        "time_zone": "Asia/Singapore",
        "data": {"yard": "yard.json", "bp": "blueprints.json", "themes": "themes.json"},
        "vars": {"entrants": {}, "theme": "", "round_n": 0, "vote_now": 0, "results": [], "rounds": 0,
                 "day_theme": "", "day_count": 0, "day_last": "",
                 **{f"p_{p}": p == "idle" for p in PHASES}},
        "private": {"claim": {}, "claim_names": {}, "away": {}, "held_key": {}, "releasing": -1,
                    "builder_ids": {}, "builder_keys": {}, "builder_names": {}, "assign_n": 0,
                    "vote_order": [], "vote_at": 0, "voting_build": -1, "vote_sum": {}, "vote_n": {}, "voted": {},
                    "vote_key": "", "avg": {}, "places": {}, "winner": -1, "theme_deck": [],
                    "hall_labels": [f"{_bp_name(b)}, by Rivet" for b in HALL_SEED],
                    "led": False, "lead_bench": 0,
                    "day": 0, "day_date": "", "entries": [], "entry_names": {}, "entry_sum": {}, "entry_n": {},
                    "entry_ver": {}, "rated": {}, "day_key": "", "day_keep": [], "day_best": 0,
                    "day_winner": ""},
        "player_vars": {"stars": 0, "wins": 0, "match": "", "on_bp": False, "entered": False, "can_keep": False},
        "private_player_vars": {"bench": -1, "at_bench": -1, "mode": "", "bp": "", "started": 0, "match_n": 0,
                                "was_n": 0,
                                "my_stars": {}, "best": {}, "played": 0, "saved_at": 0, "got": 0,
                                "new_best": False, "last_time": 0, "my_ring": -1, "in_round": False,
                                "in_arena": False, "vote_mine": 0, "rivet_view": "menu", "met_rivet": False,
                                "rate_key": ""},
        "keep_players_seconds": YARD["keep_bench_seconds"],
        "timers": ["release", "lobby", "building", "vote", "results", "board", "rivet_home", "day"],
        "saved": ["stars", "wins", "played", "my_stars", "best", "met_rivet", "theme_deck", "hall_labels",
                  "rounds", *[f"hall{i + 1}" for i in range(HALL)],
                  "day", "day_theme", "day_date", "day_last", "entries", "entry_names", "entry_sum", "entry_n",
                  "entry_ver", "rated"],
        "procs": procs(signs, order),
        "machines": {"off": machine()},
        "rules": (bench_rules() + blueprint_rules(order) + buildoff_rules() + day_rules() + rivet_rules()
                  + room_rules()),
    }


# --- panes ------------------------------------------------------------------------------

def bench_pane() -> dict:
    return {
        "format": "webspace-pane/1",
        "title": "{{data.title}}",
        "gap": "md",
        "blocks": [
            {"column": [
                {"text": "This bench is free. Build one of Rivet's blueprints for stars, or your own free build, "
                         "which is saved with you."},
                {"text": "It stays yours while you're in the yard, and for a few minutes after you leave."},
            ], "if": "data.can_claim"},
            {"row": [{"button": "A blueprint", "name": "blueprint", "style": "accent"},
                     {"button": "My free build", "name": "free", "style": "plain"}],
             "pin": "bottom", "if": "data.can_claim"},
            {"text": "You have bench {{data.my_n}}. Leave it first to take this one.", "if": "data.elsewhere"},
            {"text": "This is {{data.owner}}'s bench.", "if": "data.other"},
            {"row": [{"icon": "timer", "size": 20},
                     {"text": "Held for {{data.owner}}, who stepped away. It frees up in a few minutes unless they "
                              "come back."}], "valign": "center", "gap": "sm", "if": "data.held"},
            {"button": "Clear this build", "name": "moderate", "style": "warning", "if": "data.moderate"},
            # your own bench
            {"column": [
                {"row": [{"heading": "{{data.bp_name}}"}, {"badge": "{{data.match}}", "align": "end"}],
                 "valign": "center"},
                {"progress": "data.match_n"},
                {"text": "Time {{data.elapsed}} · par {{data.par}}. 100 % finishes it; **Done** counts from 90 %."},
                {"row": [{"button": "Blueprints", "name": "blueprint", "style": "plain"},
                         {"button": "Free build", "name": "free", "style": "plain"},
                         {"button": "Leave bench", "name": "leave", "style": "warning"}], "gap": "sm"},
            ], "if": "data.on_bp"},
            # while copying, finishing is what the sheet is for: pinned
            {"row": [{"button": "Done", "name": "done", "style": "accent", "enabled": "data.can_done"},
                     {"button": "Start again", "name": "restart", "style": "plain"}],
             "gap": "sm", "pin": "bottom", "if": "data.on_bp"},
            {"column": [
                {"heading": "Your free build"},
                {"text": "Build anything you like. It's saved with you every little while and when you leave, "
                         "and comes back on any bench."},
                {"button": "Save now", "name": "save", "style": "plain"},
            ], "if": "data.on_free"},
            {"text": "Your bench. Pick what to build next.", "if": "data.idle"},
            {"row": [{"button": "Blueprints", "name": "blueprint", "style": "plain"},
                     {"button": "Free build", "name": "free", "style": "plain"},
                     {"button": "Leave bench", "name": "leave", "style": "warning"}],
             "gap": "sm", "pin": "bottom", "if": "data.menu"},
        ],
    }


def picker_pane(entries: list[dict]) -> dict:
    tiers = []
    for t, (name, stars) in enumerate([("Starter", 0), ("Builder", 6), ("Master", 12)]):
        rows = []
        for i, e in enumerate(entries):
            if e["tier"] != t:
                continue
            button = {"button": "Build", "name": "pick", "value": e["id"], "align": "end"}
            if t:
                button["enabled"] = f"data.open{t}"
            rows.append({"row": [
                {"image": f"blueprints/thumbs/{e['id']}.png", "width": 0.22},
                {"text": f"**{e['name']}**  \n{e['blocks']} blocks · {{{{data.s{i}}}}}", "width": 0.4},
                button], "valign": "center", "gap": "sm"})
        head = {"row": [{"heading": name}] + ([{"badge": f"{{{{data.need{t}}}}} stars to open", "style": "plain",
                                                "align": "end", "if": f"!data.open{t}"}] if t else []),
                "valign": "center"}
        tiers.append({"column": [head, *rows], "gap": "sm"})
    return {
        "format": "webspace-pane/1",
        "title": "Blueprints",
        "gap": "md",
        "blocks": [
            {"row": [{"icon": "star", "size": 20}, {"text": "You have **{{data.stars}}** stars. Copy a blueprint: "
                                                            "100 % for two stars, within par for three."}],
             "valign": "center", "gap": "sm"},
            {"text": "Claim a free bench first: press a sign by the benches.", "style": "warning",
             "if": "data.no_bench"},
            *tiers,
            {"button": "Close", "name": "close", "style": "plain", "align": "fill", "pin": "bottom"},
        ],
    }


def finished_pane() -> dict:
    return {
        "format": "webspace-pane/1",
        "title": "{{data.title}}",
        "gap": "md",
        "blocks": [
            {"heading": "{{data.stars}}", "align": "center"},
            {"text": "Perfect, and within par!", "align": "center", "if": "data.perfect"},
            {"text": "Every block right. Beat the par time for the third star.", "align": "center",
             "if": "data.full"},
            {"text": "Nearly there: every block right gets you two stars.", "align": "center", "if": "data.close"},
            {"row": [{"badge": "Time {{data.time}}", "style": "plain"}, {"badge": "Par {{data.par}}", "style": "plain"},
                     {"badge": "Best {{data.best}}", "style": "plain", "if": "data.has_best"},
                     {"badge": "New best!", "if": "data.new_best"}], "gap": "sm"},
            {"text": "You have {{data.total}} stars.", "align": "center"},
            {"row": [{"button": "Next: {{data.next}}", "name": "next", "enabled": "data.next_open"},
                     {"button": "Try again", "name": "again", "style": "plain"},
                     {"button": "All blueprints", "name": "pick", "style": "plain"}], "gap": "sm", "pin": "bottom"},
        ],
    }


def vote_pane() -> dict:
    return {
        "format": "webspace-pane/1",
        "title": "{{data.title}}",
        "gap": "md",
        "blocks": [
            {"text": "The theme was **{{data.theme}}**. How well does the build that's lit up fit it?"},
            {"rating": "stars", "of": 5, "selected": "data.mine", "align": "center", "if": "data.rate"},
            {"text": "This one is yours: everyone else is rating it now.", "align": "center", "if": "data.own"},
            {"text": "Votes stay secret until the results."},
            {"button": "Hide", "name": "close", "style": "plain", "align": "fill", "pin": "bottom"},
        ],
    }


def buildoff_pane() -> dict:
    names = {"each": "vars.entrants", "as": "who", "blocks": [{"text": "· {{who}}"}]}
    return {
        "format": "webspace-pane/1",
        "size": [2.4, 1.5],
        "title": "Build-off",
        "gap": "sm",
        "blocks": [
            {"row": [{"icon": "hammer", "size": 28}, {"heading": "Build-off"}], "valign": "center", "gap": "sm"},
            {"column": [
                {"text": f"2 to 8 builders get the same theme and {YARD['build_seconds'] // 60} minutes. Then everyone "
                         "votes with stars."},
                names,
            ], "gap": "sm", "if": "vars.p_idle"},
            {"column": [
                {"row": [{"text": "Starting soon. Join now!"}, {"countdown": "lobby", "seconds": YARD["lobby_seconds"]}],
                 "valign": "center"},
                names,
            ], "gap": "sm", "if": "vars.p_lobby"},
            {"row": [{"button": "Join", "name": "join"}, {"button": "Leave", "name": "leave", "style": "plain"}],
             "gap": "sm", "if": "vars.p_idle"},
            {"row": [{"button": "Join", "name": "join"}, {"button": "Leave", "name": "leave", "style": "plain"}],
             "gap": "sm", "if": "vars.p_lobby"},
            {"row": [{"text": "Theme: **{{vars.theme}}**. Watch from the arena!"},
                     {"countdown": "building", "seconds": YARD["build_seconds"]}],
             "valign": "center", "if": "vars.p_building"},
            {"row": [{"text": "Voting: build {{vars.vote_now}} of {{vars.round_n}}. Stand in the arena to rate it."},
                     {"countdown": "vote", "seconds": YARD["vote_seconds"]}],
             "valign": "center", "if": "vars.p_voting"},
            {"column": [
                {"text": "Theme: **{{vars.theme}}**"},
                {"each": "vars.results", "as": "r", "blocks": [
                    {"row": [{"text": "{{r.place}}. {{r.name}}", "width": 0.7},
                             {"badge": "{{r.stars}}", "style": "plain", "align": "end"}], "valign": "center"}]},
                {"button": "Keep my build", "name": "keep", "style": "plain", "if": "me.can_keep"},
            ], "gap": "sm", "if": "vars.p_results"},
        ],
    }


def today_pane() -> dict:
    return {
        "format": "webspace-pane/1",
        "size": [2.4, 1.5],
        "title": "Theme of the day",
        "gap": "sm",
        "blocks": [
            {"row": [{"icon": "calendar", "size": 28}, {"heading": "Theme of the day"}], "valign": "center",
             "gap": "sm"},
            {"text": "Today: **{{vars.day_theme}}**. Enter your free build, then rate the others at their "
                     "plinths. The best by midnight goes to the Hall."},
            {"row": [{"badge": "{{vars.day_count}} entered", "style": "plain"},
                     {"badge": "Yesterday: {{vars.day_last}}", "style": "plain", "if": "vars.day_last"}], "gap": "sm"},
            {"row": [{"button": "Enter my free build", "name": "enter", "if": "!me.entered"},
                     {"button": "Enter it again", "name": "enter", "style": "plain", "if": "me.entered"},
                     {"button": "Take my entry back", "name": "back", "style": "plain", "if": "me.entered"}],
             "gap": "sm"},
        ],
    }


def rate_pane() -> dict:
    return {
        "format": "webspace-pane/1",
        "title": "{{data.name}}'s entry",
        "gap": "md",
        "blocks": [
            {"text": "Today's theme is **{{data.theme}}**. How well does this build fit it?"},
            {"rating": "stars", "of": 5, "selected": "data.mine", "align": "center", "if": "data.rate"},
            {"text": "This one is yours: everyone else can rate it until midnight.", "align": "center",
             "if": "data.own"},
            {"text": "You can change your stars until midnight. They stay secret."},
            {"button": "Close", "name": "close", "style": "plain", "align": "fill", "pin": "bottom"},
        ],
    }


def top_pane() -> dict:
    def col(title: str, key: str, unit: str, icon: str) -> dict:
        return {"column": [
            {"row": [{"icon": icon, "size": 20}, {"text": f"**{title}**"}], "valign": "center", "gap": "sm"},
            {"each": f"data.{key}", "as": "p", "blocks": [
                {"text": f"{{{{p.place}}}}. {{{{p.name}}}} · **{{{{p.value}}}}{unit}**"}]},
            {"text": "Nobody yet!", "if": f"!data.{key}"},
        ], "gap": "sm", "width": 0.5}
    return {
        "format": "webspace-pane/1",
        "size": [2.4, 1.5],
        "title": "Top builders",
        "gap": "sm",
        "blocks": [
            {"row": [{"icon": "trophy", "size": 28}, {"heading": "Top builders"}], "valign": "center", "gap": "sm"},
            {"row": [col("Build-off wins", "wins", "", "trophy"), col("Blueprint stars", "stars", " ★", "star")],
             "gap": "md"},
        ],
    }


def rivet_pane() -> dict:
    def plain(label: str, name: str, value: str = "") -> dict:
        b = {"button": label, "name": name, "style": "plain"}
        return {**b, "value": value} if value else b
    return {
        "format": "webspace-pane/1",
        "gap": "md",
        "blocks": [
            {"column": [
                {"text": "Rivet's the name, building's the game! Grab a bench and copy one of my blueprints, "
                         "or build whatever you like.", "if": "data.first"},
                {"text": "Back for more, {{data.name}}? What'll it be?", "if": "!data.first"},
                {"row": [{"button": "Blueprints", "name": "plans"}, plain("Find me a bench", "lead"),
                         plain("How does it work?", "go", "help"), plain("Bye", "bye")], "gap": "sm"},
            ], "if": "data.menu"},
            {"column": [
                {"text": "Press a sign by the benches to claim one. Pick a blueprint and fill the blue outline "
                         "block by block: every block right is two stars, and beating the par time is three. "
                         "Stars open bigger blueprints."},
                {"text": "In the arena, up to eight builders get the same theme for a build-off. Then everyone "
                         "votes, and the winner's build goes to the Hall of builds."},
            ], "if": "data.help"},
            {"column": [
                {"text": "You need a bench first! Press a free sign up north, or I'll walk you to one."},
                {"row": [{"button": "Show me", "name": "lead"}, plain("Back", "go", "menu")], "gap": "sm"},
            ], "if": "data.need"},
            {"row": [plain("Back", "go", "menu"), plain("Bye", "bye")], "gap": "sm", "pin": "bottom",
             "if": "data.help"},
        ],
    }


def pane_entries() -> dict:
    return {
        "top": {"document": "panes/top.json", "visible": True},
        "buildoff": {"document": "panes/buildoff.json", "visible": True},
        "bench": {"document": "panes/bench.json"},
        "blueprints": {"document": "panes/blueprints.json"},
        "finished": {"document": "panes/finished.json"},
        "vote": {"document": "panes/vote.json"},
        "rivet_chat": {"document": "panes/rivet.json", "style": "dialogue", "npc": "rivet"},
        "today": {"document": "panes/today.json", "visible": True},
        "rate": {"document": "panes/rate.json"},
    }


def hud() -> list:
    return [{"icon": "star", "label": "stars", "value": "me.stars"},
            {"icon": "trophy", "label": "wins", "value": "me.wins"},
            {"icon": "circle-check", "label": "match", "value": "me.match", "if": "me.on_bp"},
            {"icon": "timer", "label": "build-off", "timer": "building"}]


def files(signs: list[list[float]]) -> dict[str, bytes]:
    """The rules and panes as files of the space."""
    import blueprints
    entries = blueprints.catalogue()
    order = [e["id"] for e in entries]

    def js(doc):
        return (json.dumps(doc, indent=2, ensure_ascii=False) + "\n").encode()
    return {"logic/rules.json": js(rules(signs, order)), "panes/bench.json": js(bench_pane()),
            "panes/blueprints.json": js(picker_pane(entries)), "panes/finished.json": js(finished_pane()),
            "panes/vote.json": js(vote_pane()), "panes/buildoff.json": js(buildoff_pane()),
            "panes/top.json": js(top_pane()), "panes/rivet.json": js(rivet_pane()),
            "panes/today.json": js(today_pane()), "panes/rate.json": js(rate_pane())}
