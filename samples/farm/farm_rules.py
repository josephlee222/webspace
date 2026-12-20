"""The farm's rules and panes (v0.3 M18.10, M18.11), made from its data.

logic/crops.json (each crop's name, seed price, growing time in seconds,
harvest and sale price) and logic/farm.json (plot prices, daily bonus) are
the numbers; the rules read them at run time as `data.crops` and
`data.farm`, so tuning a price needs no code. This module writes
everything that depends on which crops there are: the rules for each, the
pane rows, the set's models.

The field is FIELDS small fields of PER plots (plot i is field i // PER,
place i % PER). A farmer claims a free field by its sign while they are in
the farm; their crops are saved with them, not with a field, so they come
back on whichever field they claim, grown for the time they were away. A
field empties again when its farmer has been gone for
farm.keep_field_seconds (v0.3.1: a dropped connection or a quick trip to
the plaza keeps it).

State (all checks run in the room, never in the app):

    claim, claim_names  field number -> farmer's player.id (-1 while they are
                        away) / name (this room)
    away                player.key -> the field they left (timer `release`;
                        timer `held_tick` relabels its sign every 10 s:
                        "Held for Ada, free in 2 min 40 s")
    held_key            field number -> the away farmer's player.key
    crop, ready         plot number -> crop id / unix time it is ripe, for
                        claimed fields (copied from the farmer when painted)
    coins, in_basket    the HUD chips (player variables everyone sees)
    earned              coins earned from sales, ever: the Top farmers board
    owned               how many plots the farmer has bought (0 to PER)
    my_crop, my_ready   place in a field -> crop id / unix time it is ripe
    basket, seeds       crop id -> how many (private player variables)
    field, at_field     the field the farmer holds (-1: none), the one they
                        last looked at; waiting: told every field is in use
    plots, fields       the prop sets: each plot's and each sign's model

Plots are `fallow` (an unclaimed field), `locked` (not bought yet: the
next one wears its price), `soil`, or `<crop>_sprout`, `<crop>_growing`,
`<crop>_ripe`. Painting a farmer's plot (`emit paint`) works out its stage
from `my_ready` and starts the keyed timer `grow`, which moves it from
sprout to growing at half time and to ripe at `ready`. Saved: each
farmer's coins, basket, seeds, plots and crops; fields and timers belong
to the room, so a restart starts every field free.
"""

from __future__ import annotations

import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
CROPS = json.loads((HERE / "logic" / "crops.json").read_text(encoding="utf-8"))
FARM = json.loads((HERE / "logic" / "farm.json").read_text(encoding="utf-8"))
STAGES = ("sprout", "growing", "ripe")
START_COINS = 50
HENS = ("hen_1", "hen_2", "hen_3", "hen_4")
# How often the room looks for a new day (the bonus for farmers who stay).
DAY_CHECK_SECONDS = 60
FIELDS = 6
PER = len(FARM["plot_prices"])  # plots in a field = the most one farmer can buy

# Expressions used by several rules. The plot a visitor last pressed is
# player.at_plot; map keys are numbers as text.
K = "text(player.at_plot)"
SLOT = f"player.at_plot % {PER}"
FIELD_OF = f"floor(player.at_plot / {PER})"
MODEL = "set_model('plots', player.at_plot)"
PRICES = "data.farm.plot_prices"
PRICE = f"get({PRICES}, player.owned, 0)"
MINE_PLOT = f"get(claim, text({FIELD_OF}), -1) == player.id"
F = "text(player.at_field)"


def models() -> list[str]:
    return ["fallow", "locked", "soil"] + [f"{c}_{s}" for c in CROPS for s in STAGES]


def prompts() -> dict[str, str]:
    out = {"fallow": "Look", "locked": "Buy plot", "soil": "Plant"}
    for c, crop in CROPS.items():
        out[f"{c}_sprout"] = out[f"{c}_growing"] = "Look"
        out[f"{c}_ripe"] = "Harvest"
    return out


def sign_prompts() -> dict[str, str]:
    return {"free": "Claim", "taken": "Look", "held": "Look"}


# How often a held field's sign and open sheets count down.
HELD_TICK_SECONDS = 10


# --- fields -----------------------------------------------------------------

def show_field() -> dict:
    """Shows (or refreshes) the field pane of the visitor who pressed."""
    return {"call": "show_field"}


def _held_left(fi: str) -> str:
    """Seconds until held field `fi` is free."""
    return f"timer.left('release', get(held_key, text({fi}), '-'))"


def _held_label(fi: str) -> str:
    return (f"Held for {{{{get(claim_names, text({fi}), '')}}}}, free in "
            f"{{{{time_text({_held_left(fi)})}}}}")


def _field_data() -> dict:
    free = f"not has(claim, {F})"
    mine = f"get(claim, {F}, -1) == player.id"
    data = {
        "title": "'Field ' + text(player.at_field + 1)",
        "can_claim": f"{free} and player.field < 0",
        "elsewhere": f"player.field >= 0 and not ({mine})",
        "my_n": "player.field + 1",
        "mine": mine,
        "look": f"not ({free} and player.field < 0) and not ({mine})",
        "owner": f"get(claim_names, {F}, '')",
        "held": f"get(claim, {F}, 0) == -1",
        "free_in": f"time_text({_held_left('player.at_field')})",
        "waiting": "player.waiting",
        "other_now": f"has(claim, {F}) and get(claim, {F}, 0) != -1 and not ({mine}) and player.field >= 0",
        "notify": f"has(claim, {F}) and player.field < 0 and len(keys(claim)) >= {FIELDS} and not player.waiting",
        "all_taken": f"has(claim, {F}) and player.field < 0 and len(keys(claim)) >= {FIELDS}",
        "taken_free": f"has(claim, {F}) and player.field < 0 and len(keys(claim)) < {FIELDS}",
        "crops": "len(keys(player.my_crop)) > 0",
        "no_crops": "len(keys(player.my_crop)) == 0",
    }
    for s in range(PER):
        r = f"get(player.my_ready, '{s}', 0)"
        data[f"p{s}_has"] = f"has(player.my_crop, '{s}')"
        data[f"p{s}_name"] = f"data.crops[get(player.my_crop, '{s}', '{next(iter(CROPS))}')].name"
        data[f"p{s}_ripe"] = f"{r} <= now()"
        data[f"p{s}_left"] = f"time_text(max(0, {r} - now()))"
    return data


def _paint(index: str) -> dict:
    return {"emit": "paint", "value": index}


def _release() -> list:
    """Empties field arg.field (its farmer left and did not come back): the
    proc release_field."""
    fi = "arg.field"
    actions = [{"remove": "claim", "key": f"text({fi})"},
               {"remove": "claim_names", "key": f"text({fi})"},
               {"remove": "held_key", "key": f"text({fi})"},
               {"set_item": "fields", "index": fi, "model": "'free'", "label": "Free field"}]
    for s in range(PER):
        i = f"{fi} * {PER} + {s}"
        actions += [{"set_item": "plots", "index": i, "model": "'fallow'", "label": ""},
                    {"stop_timer": "grow", "key": f"text({i})"},
                    {"remove": "crop", "key": f"text({i})"},
                    {"remove": "ready", "key": f"text({i})"}]
    actions += [
        {"set": "freed", "to": f"{fi} + 1"},
        {"each_player": [{"toast": "Field {{freed}} is free: press its sign to claim it", "to": "player.id"},
                         {"set_player": "waiting", "to": "false"}],
         "if": "player.waiting and player.field < 0"},
    ]
    return actions


def procs() -> dict:
    """Steps several rules share (0.4.0 R.11)."""
    return {
        "show_field": {"player": True, "do": [{"show_pane": "field", "to": "player.id", "data": _field_data()}]},
        "release_field": {"args": ["field"], "do": _release()},
        "paint_field": {"args": ["field"], "do": [_paint(f"arg.field * {PER} + {s}") for s in range(PER)]},
        # A held field's sign, and the sheets open on it, count down.
        "show_held": {"args": ["field"], "do": [
            {"set_item": "fields", "index": "arg.field", "model": "'held'", "label": _held_label("arg.field")},
            {"each_player": [{"call": "show_field"}], "if": "player.at_field == arg.field and player.field != arg.field"},
        ]},
    }


def _leave() -> list:
    """The farmer leaves: their field waits keep_field_seconds for them
    (at once without a key, which nobody could come back with)."""
    return [{"if": "player.key != ''",
             "then": [{"put": "away", "key": "player.key", "value": "player.field"},
                      {"put": "claim", "key": "text(player.field)", "value": -1},
                      {"put": "held_key", "key": "text(player.field)", "value": "player.key"},
                      {"start_timer": "release", "key": "player.key", "seconds": "data.farm.keep_field_seconds"},
                      {"start_timer": "held_tick", "key": "player.key", "seconds": HELD_TICK_SECONDS},
                      {"call": "show_held", "args": {"field": "player.field"}}],
             "else": [{"call": "release_field", "args": {"field": "player.field"}}]},
            {"set_player": "field", "to": -1}]


def _come_back() -> list:
    """A farmer back within keep_field_seconds takes their field again."""
    fi = "get(away, player.key, -1)"
    return [{"if": "player.key != '' and has(away, player.key)", "then": [
        {"stop_timer": "release", "key": "player.key"},
        {"stop_timer": "held_tick", "key": "player.key"},
        {"remove": "held_key", "key": f"text({fi})"},
        {"set_player": "field", "to": fi},
        {"put": "claim", "key": f"text({fi})", "value": "player.id"},
        {"put": "claim_names", "key": f"text({fi})", "value": "player.name"},
        {"set_item": "fields", "index": fi, "model": "'taken'", "label": "{{player.name}}'s field"},
        {"toast": "Welcome back! Field {{player.field + 1}} is still yours", "to": "player.id"},
        {"remove": "away", "key": "player.key"}]}]


def field_rules() -> list:
    claim = [
        {"put": "claim", "key": F, "value": "player.id"},
        {"put": "claim_names", "key": F, "value": "player.name"},
        {"set_player": "field", "to": "player.at_field"},
        {"set_player": "waiting", "to": "false"},
        {"set_item": "fields", "index": "player.at_field", "model": "'taken'", "label": "{{player.name}}'s field"},
        {"call": "paint_field", "args": {"field": "player.at_field"}},
        {"sound": "pop", "to": "player.id"},
        {"hide_pane": "field", "to": "player.id"},
        {"if": "len(keys(player.my_crop)) > 0",
         "then": [{"toast": "Welcome back! Your crops are on field {{player.at_field + 1}}", "to": "player.id"}],
         "else": [{"if": "player.owned > 0",
                   "then": [{"toast": "Field {{player.at_field + 1}} is yours: press a plot to plant",
                             "to": "player.id"}],
                   "else": [{"toast": "Field {{player.at_field + 1}} is yours while you're here: buy a plot in it",
                             "to": "player.id"}]}]},
    ]
    return [
        {"when": "interact", "target": "fields", "do": [
            {"set_player": "at_field", "to": "event.index"},
            show_field()]},
        # All fields in use: the visitor asks to hear when one is free.
        {"when": "pane.button", "pane": "field", "button": "notify", "do": [
            {"set_player": "waiting", "to": "true"},
            {"toast": "You'll get a notice when a field is free", "to": "player.id"},
            {"hide_pane": "field", "to": "player.id"},
            {"set_player": "at_field", "to": -1}]},
        {"when": "pane.button", "pane": "field", "button": "claim", "do": [
            {"if": f"not has(claim, {F}) and player.field < 0",
             "then": claim,
             "else": [{"if": "player.field >= 0",
                       "then": [{"toast": "You already farm field {{player.field + 1}}", "to": "player.id"}],
                       "else": [{"toast": "Someone just claimed this field", "to": "player.id"}, show_field()]}]}]},
        {"when": "pane.button", "pane": "field", "button": "close", "do": [
            {"hide_pane": "field", "to": "player.id"},
            {"set_player": "at_field", "to": -1}]},  # no more refreshes for a closed sheet
        {"when": "player.leave", "if": "player.field >= 0", "do": _leave()},
        {"when": "timer.done", "timer": "release", "do": [
            {"set": "releasing", "to": "get(away, event.key, -1)"},
            {"remove": "away", "key": "event.key"},
            {"stop_timer": "held_tick", "key": "event.key"},
            {"if": "releasing >= 0", "then": [{"call": "release_field", "args": {"field": "releasing"}}]}]},
        {"when": "timer.done", "timer": "held_tick", "do": [
            {"set": "releasing", "to": "get(away, event.key, -1)"},
            {"if": "releasing >= 0", "then": [
                {"call": "show_held", "args": {"field": "releasing"}},
                {"start_timer": "held_tick", "key": "event.key", "seconds": HELD_TICK_SECONDS}]}]},
    ]


# --- plots ------------------------------------------------------------------

def show_plot() -> dict:
    """Shows (or refreshes) the plot pane of the visitor who pressed."""
    return {"show_pane": "plot", "to": "player.id", "data": _plot_data()}


def show_shop() -> dict:
    """Shows (or refreshes) Mabel's dialogue for the visitor talking to her."""
    return {"show_pane": "mabel_chat", "to": "player.id", "data": _shop_data()}


def _plot_data() -> dict:
    """The plot pane's data (the visitor's own field): what they may do
    with the plot they pressed, worked out in the room."""
    ripe = f"contains({MODEL}, '_ripe')"
    data = {
        "title": f"'Plot ' + text({SLOT} + 1) + ' · field ' + text({FIELD_OF} + 1)",
        "more_empty": "player.owned - len(keys(player.my_crop)) - 1 > 0",
        "next": f"{SLOT} == player.owned",
        "later": f"{SLOT} > player.owned",
        "next_n": "player.owned + 1",
        "price": PRICE,
        "can_buy": f"{SLOT} == player.owned and player.coins >= {PRICE}",
        "poor": f"{SLOT} == player.owned and player.coins < {PRICE}",
        "plant": f"{SLOT} < player.owned and not has(crop, {K})",
        "growing": f"has(crop, {K}) and not {ripe}",
        "ripe": ripe,
        "crop": f"data.crops[get(crop, {K}, '{next(iter(CROPS))}')].name",
        "left": f"time_text(max(0, get(ready, {K}, 0) - now()))",
        "no_seeds": "sum(player.seeds) == 0",
    }
    for c in CROPS:
        data[f"{c}_held"] = f"player.seeds.{c}"
        data[f"{c}_has"] = f"player.seeds.{c} > 0"
    return data


def _harvest() -> list:
    k = "text(event.index)"
    s = f"text(event.index % {PER})"
    crop = f"get(crop, {k})"
    n = f"data.crops[{crop}].yield"
    return [
        {"toast": f"Harvested {{{{{n}}}}} × {{{{data.crops[{crop}].name}}}}: sell them to Mabel",
         "to": "player.id"},
        {"add_player": "basket", "key": crop, "by": n},
        {"add_player": "in_basket", "by": n},
        {"remove": "crop", "key": k},
        {"remove": "ready", "key": k},
        {"remove_player": "my_crop", "key": s},
        {"remove_player": "my_ready", "key": s},
        {"set_item": "plots", "index": "event.index", "model": "'soil'"},
        {"sound": "pop", "to": "player.id"},
    ]


def _paint_rule() -> dict:
    """Draws one plot of the current player's field from their saved crops
    (event.value is the plot number)."""
    i, k = "event.value", "text(event.value)"
    s = f"event.value % {PER}"
    sk = f"text({s})"
    left = f"get(player.my_ready, {sk}, 0) - now()"
    crop = f"get(player.my_crop, {sk}, '')"
    half = f"data.crops[{crop}].grow / 2"
    clear = [{"remove": "crop", "key": k}, {"remove": "ready", "key": k}, {"stop_timer": "grow", "key": k}]
    # An emit has no current player of its own: the farmer is event.who.
    return {"when": "emit", "name": "paint", "do": [{"if": "player.id == event.who", "each_player": [
        {"if": f"{s} >= player.owned",
         "then": [{"if": f"{s} == player.owned",
                   "then": [{"set_item": "plots", "index": i, "model": "'locked'",
                             "label": f"{{{{{PRICE}}}}} coins"}],
                   "else": [{"set_item": "plots", "index": i, "model": "'locked'", "label": ""}]},
                  *clear],
         "else": [{"if": f"not has(player.my_crop, {sk})",
                   "then": [{"set_item": "plots", "index": i, "model": "'soil'", "label": ""}, *clear],
                   "else": [
                       {"put": "crop", "key": k, "value": crop},
                       {"put": "ready", "key": k, "value": f"get(player.my_ready, {sk}, 0)"},
                       {"if": f"{left} <= 0",
                        "then": [{"set_item": "plots", "index": i, "model": f"{crop} + '_ripe'", "label": ""},
                                 {"stop_timer": "grow", "key": k}],
                        "else": [{"if": f"{left} <= {half}",
                                  "then": [{"set_item": "plots", "index": i, "model": f"{crop} + '_growing'",
                                            "label": ""},
                                           {"start_timer": "grow", "key": k, "seconds": f"max(0.1, {left})"}],
                                  "else": [{"set_item": "plots", "index": i, "model": f"{crop} + '_sprout'",
                                            "label": ""},
                                           {"start_timer": "grow", "key": k,
                                            "seconds": f"max(0.1, {left} - {half})"}]}]}]}]}]}]}


def _plant_at(slot: int, crop: str) -> dict:
    """Plants `crop` on place `slot` of the farmer's field when it is
    bought, empty, and a seed is left (plant-all)."""
    grow = f"data.crops[{crop}].grow"
    return {"if": f"{slot} < player.owned and not has(player.my_crop, '{slot}') and get(player.seeds, {crop}, 0) > 0",
            "then": [{"add_player": "seeds", "key": crop, "by": -1},
                     {"put_player": "my_crop", "key": f"'{slot}'", "value": crop},
                     {"put_player": "my_ready", "key": f"'{slot}'", "value": f"now() + {grow}"},
                     _paint(f"player.field * {PER} + {slot}"),
                     {"add": "planted", "by": 1}]}


def plot_rules() -> list:
    buy = [
        {"add_player": "coins", "by": f"0 - {PRICE}"},
        {"add_player": "owned", "by": 1},
        _paint("player.at_plot"),
        {"if": f"{SLOT} + 1 < {PER}", "then": [_paint("player.at_plot + 1")]},
        {"sound": "coin", "to": "player.id"},
        show_plot(),
    ]
    refuse_buy = [{"if": f"{SLOT} > player.owned",
                   "then": [{"toast": "Buy plot {{player.owned + 1}} of this field first", "to": "player.id"}],
                   "else": [{"toast": f"This plot costs {{{{{PRICE}}}}} coins", "to": "player.id"}]}]
    plant = [
        {"add_player": "seeds", "key": "event.value", "by": -1},
        {"put_player": "my_crop", "key": f"text({SLOT})", "value": "event.value"},
        {"put_player": "my_ready", "key": f"text({SLOT})", "value": "now() + data.crops[event.value].grow"},
        {"put": "crop", "key": K, "value": "event.value"},
        {"put": "ready", "key": K, "value": "now() + data.crops[event.value].grow"},
        {"set_item": "plots", "index": "player.at_plot", "model": "event.value + '_sprout'"},
        {"start_timer": "grow", "key": K, "seconds": "data.crops[event.value].grow / 2"},
        {"sound": "pop", "to": "player.id"},
        {"hide_pane": "plot", "to": "player.id"},
        {"toast": "{{data.crops[event.value].name}} planted: ripe in {{time_text(data.crops[event.value].grow)}}",
         "to": "player.id"},
    ]
    gk, gm = "event.key", "set_model('plots', number(event.key))"
    gc = "get(crop, event.key, '')"
    return [
        # Pressing a plot: on your own field, harvest a ripe crop at once,
        # else look at it; on a free field, its sheet (claim it); on someone
        # else's, a notice saying whose it is (0.4.0 R.12).
        {"when": "interact", "target": "plots", "do": [
            {"set_player": "at_plot", "to": "event.index"},
            {"set": "releasing", "to": f"floor(event.index / {PER})"},
            {"if": "get(claim, text(releasing), -2) == -1",
             "then": [{"toast": _held_label("releasing"), "to": "player.id"}],
             "else": [{"if": "has(claim, text(releasing)) and get(claim, text(releasing), -1) != player.id",
                       "then": [{"toast": "This is {{get(claim_names, text(releasing), '')}}'s field", "to": "player.id"}],
                       "else": [{"if": "get(claim, text(releasing), -1) != player.id",
                                 "then": [{"set_player": "at_field", "to": "releasing"}, show_field()],
                                 "else": [{"if": "contains(set_model('plots', event.index), '_ripe')",
                                           "then": _harvest(),
                                           "else": [show_plot()]}]}]}]}]},
        {"when": "pane.button", "pane": "plot", "button": "buy", "do": [
            {"if": f"{MINE_PLOT} and {SLOT} == player.owned and player.owned < {PER} "
                   f"and player.coins >= {PRICE}",
             "then": buy, "else": refuse_buy}]},
        {"when": "pane.button", "pane": "plot", "button": "plant", "do": [
            {"if": f"{MINE_PLOT} and {SLOT} < player.owned and not has(crop, {K}) "
                   "and has(data.crops, event.value) and get(player.seeds, event.value, 0) > 0",
             "then": plant,
             "else": [{"toast": "Plant on an empty plot of your field, with a seed from Mabel", "to": "player.id"}]}]},
        {"when": "pane.button", "pane": "plot", "button": "plant_all", "do": [
            {"if": f"{MINE_PLOT} and has(data.crops, event.value) and get(player.seeds, event.value, 0) > 0",
             "then": [{"set": "planted", "to": 0},
                      *[_plant_at(s, "event.value") for s in range(PER)],
                      {"sound": "pop", "to": "player.id"},
                      {"hide_pane": "plot", "to": "player.id"},
                      {"toast": "Planted {{planted}} × {{data.crops[event.value].name}}: ripe in "
                                "{{time_text(data.crops[event.value].grow)}}", "to": "player.id"}],
             "else": [{"toast": "Plant on an empty plot of your field, with a seed from Mabel", "to": "player.id"}]}]},
        {"when": "pane.button", "pane": "plot", "button": "close", "do": [{"hide_pane": "plot", "to": "player.id"}]},
        _paint_rule(),
        # Growing: sprout -> growing at half time -> ripe at `ready`.
        {"when": "timer.done", "timer": "grow", "do": [
            {"if": f"{gc} != '' and contains({gm}, '_sprout')",
             "then": [{"set_item": "plots", "index": f"number({gk})", "model": f"{gc} + '_growing'"},
                      {"start_timer": "grow", "key": gk, "seconds": "max(0.1, get(ready, event.key, 0) - now())"}],
             "else": [{"if": f"{gc} != '' and contains({gm}, '_growing')",
                       "then": [{"set_item": "plots", "index": f"number({gk})", "model": f"{gc} + '_ripe'"}]}]}]},
    ]


# --- Mabel ------------------------------------------------------------------

def _shop_data() -> dict:
    total = " + ".join(f"player.basket.{c} * data.crops.{c}.price" for c in CROPS)
    data = {
        "menu": "player.mabel_view == 'menu'",
        "seeds": "player.mabel_view == 'seeds'",
        "sell": "player.mabel_view == 'sell'",
        "sell_list": "player.mabel_view == 'sell' and player.in_basket > 0",
        "sell_empty": "player.mabel_view == 'sell' and player.in_basket == 0",
        "total": total,
        "sold": "player.last_sale",
    }
    for c in CROPS:
        data.update({
            f"{c}_seed": f"data.crops.{c}.seed",
            f"{c}_need": f"max(0, data.crops.{c}.seed - player.coins)",
            f"{c}_held": f"player.seeds.{c}",
            f"{c}_basket": f"player.basket.{c}",
            f"{c}_value": f"player.basket.{c} * data.crops.{c}.price",
        })
    return data


def mabel_rules() -> list:
    v = "event.value"
    total = " + ".join(f"player.basket.{c} * data.crops.{c}.price" for c in CROPS)
    return [
        {"when": "npc.near", "npc": "mabel", "if": "not player.met_mabel", "do": [
            {"set_player": "met_mabel", "to": "true"},
            {"npc_face": "mabel", "who": "event.who"},
            {"npc_gesture": "mabel", "name": "wave"},
            {"npc_say": "mabel", "text": "Hello {{player.name}}! Come to me for seeds, and bring me your harvest."}]},
        {"when": "interact", "target": "mabel", "do": [
            {"npc_face": "mabel", "who": "event.who"},
            {"set_player": "mabel_view", "to": "'menu'"},
            show_shop()]},
        {"when": "pane.button", "pane": "mabel_chat", "button": "go",
         "if": f"contains(['menu', 'seeds', 'sell'], {v})",
         "do": [{"set_player": "mabel_view", "to": v}, {"set_player": "last_sale", "to": 0}, show_shop()]},
        *[_buy_rule(c) for c in CROPS],
        {"when": "pane.button", "pane": "mabel_chat", "button": "sell",
         "if": f"has(data.crops, {v}) and get(player.basket, {v}, 0) > 0", "do": [
             {"toast": f"Sold {{{{get(player.basket, {v})}}}} × {{{{data.crops[{v}].name}}}} for "
                       f"{{{{get(player.basket, {v}) * data.crops[{v}].price}}}} coins", "to": "player.id"},
             {"add_player": "coins", "by": f"get(player.basket, {v}) * data.crops[{v}].price"},
             {"add_player": "earned", "by": f"get(player.basket, {v}) * data.crops[{v}].price"},
             {"set_player": "last_sale", "to": f"get(player.basket, {v}) * data.crops[{v}].price"},
             {"add_player": "in_basket", "by": f"0 - get(player.basket, {v})"},
             {"put_player": "basket", "key": v, "value": 0},
             {"sound": "coin", "to": "player.id"},
             show_shop()]},
        {"when": "pane.button", "pane": "mabel_chat", "button": "sell_all", "if": "player.in_basket > 0", "do": [
            {"toast": f"Sold your basket for {{{{{total}}}}} coins", "to": "player.id"},
            {"add_player": "coins", "by": total},
            {"add_player": "earned", "by": total},
            {"set_player": "last_sale", "to": total},
            *[{"put_player": "basket", "key": f"'{c}'", "value": 0} for c in CROPS],
            {"set_player": "in_basket", "to": 0},
            {"sound": "coin", "to": "player.id"},
            {"npc_gesture": "mabel", "name": "clap"},
            show_shop()]},
        # Bye, or the visitor closing the conversation (the app sends close).
        *[{"when": "pane.button", "pane": "mabel_chat", "button": b, "do": [
            {"hide_pane": "mabel_chat", "to": "player.id"},
            {"npc_gesture": "mabel", "name": "wave"},
            {"npc_say": "mabel", "text": "Happy farming, {{player.name}}!"}]} for b in ("bye", "close")],
    ]


def _buy_rule(c: str) -> dict:
    """Buying seeds of crop `c`: as many as the stepper says (1 when an
    app without steppers sends none), or as many as the coins cover."""
    seed = f"data.crops.{c}.seed"
    want = "min(9, max(1, floor(number(event.value, 1))))"
    n = f"min({want}, floor(player.coins / {seed}))"
    return {"when": "pane.button", "pane": "mabel_chat", "button": f"buy_{c}", "do": [
        {"if": f"{n} >= 1",
         "then": [{"if": f"{n} < {want}",
                   "then": [{"toast": f"Your coins cover {{{{{n}}}}} × {CROPS[c]['name']}", "to": "player.id"}]},
                  {"add_player": "seeds", "key": f"'{c}'", "by": n},
                  {"add_player": "coins", "by": f"0 - {n} * {seed}"},
                  {"sound": "coin", "to": "player.id"},
                  show_shop()],
         "else": [{"toast": f"You need {{{{{seed}}}}} coins for a {CROPS[c]['name'].lower()} seed",
                   "to": "player.id"}]}]}


# --- arriving, boards, hens -----------------------------------------------------

def visit_rules() -> list:
    prices = " + ', ' + ".join(f"text({PRICES}[{i}])" for i in range(len(FARM["plot_prices"])))
    board = {"plot_prices": prices}
    for c in CROPS:
        board.update({f"{c}_seed": f"data.crops.{c}.seed", f"{c}_time": f"time_text(data.crops.{c}.grow)",
                      f"{c}_yield": f"data.crops.{c}.yield", f"{c}_price": f"data.crops.{c}.price"})
    return [
        {"when": "room.start", "do": [
            {"set_pane": "prices", "data": board},
            {"set_pane": "top", "data": {"top": "saved_ranking('earned', 10)"}},
            {"start_timer": "day", "seconds": DAY_CHECK_SECONDS},
            *[{"npc_wander": h, "radius": 3.5} for h in HENS]]},
        {"when": "player.join", "do": [
            {"set_player": "field", "to": -1},
            # Coins earned (v0.3.1): farmers from before it start at their coins.
            {"if": "player.earned < 0", "then": [
                {"if": "event.first", "then": [{"set_player": "earned", "to": 0}],
                 "else": [{"set_player": "earned", "to": "player.coins"}]}]},
            *_come_back(),
            {"if": "event.first",
             "then": [{"set_player": "last_bonus_day", "to": "today()"},
                      {"toast": "Welcome to the farm! Here are {{player.coins}} coins: claim a free field by its "
                                "sign, then get seeds from Mabel", "to": "player.id"}],
             "else": [{"if": "player.last_bonus_day != today()",
                       "then": [{"add_player": "coins", "by": "data.farm.daily_bonus"},
                                {"set_player": "last_bonus_day", "to": "today()"},
                                {"toast": "Welcome back! Daily bonus: {{data.farm.daily_bonus}} coins",
                                 "to": "player.id"}]},
                      {"if": "len(keys(player.my_crop)) > 0 and player.field < 0",
                       "then": [{"toast": "Claim a free field by its sign and your crops come back",
                                 "to": "player.id"}]}]}]},
        # The daily bonus for farmers who are here when the day turns.
        {"when": "timer.done", "timer": "day", "do": [
            {"each_player": [
                {"add_player": "coins", "by": "data.farm.daily_bonus"},
                {"set_player": "last_bonus_day", "to": "today()"},
                {"toast": "A new day on the farm! Daily bonus: {{data.farm.daily_bonus}} coins", "to": "player.id"}],
             "if": "player.last_bonus_day != today()"},
            {"start_timer": "day", "seconds": DAY_CHECK_SECONDS}]},
        # The Top farmers board (coins earned), at most every 5 seconds.
        {"when": "var.changed", "var": "earned", "if": "not timer.running('board')",
         "do": [{"start_timer": "board", "seconds": 5}]},
        {"when": "timer.done", "timer": "board",
         "do": [{"set_pane": "top", "data": {"top": "saved_ranking('earned', 10)"}}]},
    ]


def rules() -> dict:
    zero = {c: 0 for c in CROPS}
    return {
        "format": "webspace-rules/1",
        "time_zone": "Asia/Singapore",
        "data": {"crops": "crops.json", "farm": "farm.json"},
        "private": {"claim": {}, "claim_names": {}, "crop": {}, "ready": {}, "freed": 0, "away": {}, "held_key": {},
                    "releasing": -1, "planted": 0},
        "player_vars": {"coins": START_COINS, "in_basket": 0},
        "private_player_vars": {"basket": dict(zero), "seeds": dict(zero), "last_bonus_day": -1, "owned": 0,
                                "my_crop": {}, "my_ready": {}, "field": -1, "at_field": 0, "waiting": False,
                                "at_plot": 0, "mabel_view": "menu", "met_mabel": False, "earned": -1,
                                "last_sale": 0},
        "keep_players_seconds": FARM["keep_field_seconds"],
        "timers": ["grow", "board", "release", "day", "held_tick"],
        "saved": ["coins", "in_basket", "basket", "seeds", "last_bonus_day", "owned", "my_crop", "my_ready",
                  "earned"],
        "procs": procs(),
        "rules": visit_rules() + field_rules() + plot_rules() + mabel_rules(),
    }


# --- panes ------------------------------------------------------------------

ICONS = {"carrot": "sprout", "tomato": "leaf", "pumpkin": "leaf", "sunflower": "sprout"}


def plot_pane() -> dict:
    """The farmer's own sheet for a plot of their field."""
    plant_rows = [{"row": [
        {"text": f"**{crop['name']}**  \nseeds: {{{{data.{c}_held}}}}", "width": 0.4},
        {"button": "Plant all", "name": "plant_all", "value": c, "style": "plain", "if": "data.more_empty"},
        {"button": "Plant", "name": "plant", "value": c, "style": "accent", "enabled": f"data.{c}_has"}],
        "valign": "center", "if": f"data.{c}_has"} for c, crop in CROPS.items()]
    return {
        "format": "webspace-pane/1",
        "title": "{{data.title}}",
        "gap": "md",
        "blocks": [
            {"column": [
                {"heading": "Buy this plot for {{data.price}} coins"},
                {"text": "Each plot costs more than the last, and your plots come with you to any field you "
                         "claim."},
                {"row": [{"icon": "coins", "size": 24}, {"badge": "{{data.price}} coins", "style": "plain"},
                         {"button": "Buy plot", "name": "buy", "enabled": "data.can_buy", "align": "end"}],
                 "valign": "center"},
                {"text": "You have {{me.coins}} coins.", "if": "data.poor"},
            ], "if": "data.next"},
            {"text": "Buy plot {{data.next_n}} of this field first.", "if": "data.later"},
            {"column": [
                {"heading": "Empty and yours"},
                {"text": "Pick a seed to plant. **Plant all** fills every empty plot of yours here.",
                 "if": "data.more_empty"},
                {"text": "Pick a seed to plant:", "if": "!data.more_empty"},
                *plant_rows,
                {"text": "You have no seeds: Mabel at the stall sells them.", "if": "data.no_seeds"},
            ], "if": "data.plant"},
            {"column": [
                {"row": [{"icon": "timer", "size": 24}, {"heading": "{{data.crop}}: ripe in {{data.left}}"}],
                 "valign": "center"},
                {"text": "Crops keep growing while you are away, and come back with you."},
            ], "if": "data.growing"},
        ],
    }


def field_pane() -> dict:
    """A field's sheet: claim it, see whose it is, or hear that all are in use."""
    rows = []
    for s in range(PER):
        rows.append({"row": [
            {"text": f"{{{{data.p{s}_name}}}}"},
            {"badge": "Ripe", "style": "accent", "align": "end", "if": f"data.p{s}_ripe"},
            {"text": f"Ripe in {{{{data.p{s}_left}}}}", "align": "end", "if": f"!data.p{s}_ripe"}],
            "valign": "center", "if": f"data.p{s}_has"})
    return {
        "format": "webspace-pane/1",
        "title": "{{data.title}}",
        "gap": "md",
        "blocks": [
            {"column": [
                {"text": "This field is free. Claim it and your crops come back here, grown for the time you "
                         "were away.", "if": "data.crops"},
                {"text": "This field is free. Claim it to farm here while you visit.", "if": "data.no_crops"},
                {"column": rows, "style": "card", "gap": "sm", "if": "data.crops"},
                {"text": "It stays yours while you farm here, and for a few minutes after you leave."},
            ], "if": "data.can_claim"},
            {"button": "Claim this field", "name": "claim", "align": "fill", "pin": "bottom", "if": "data.can_claim"},
            {"text": "This is your field. It stays yours while you farm here, and for a few minutes after you "
                     "leave.", "if": "data.mine"},
            {"column": [
                {"text": "This is {{data.owner}}'s field.", "if": "data.other_now"},
                {"row": [{"icon": "timer", "size": 20},
                         {"text": "Held for {{data.owner}}, who stepped away. Free in {{data.free_in}} unless they "
                                  "come back."}], "valign": "center", "gap": "sm", "if": "data.held"},
                {"text": "You farm field {{data.my_n}}. Fields belong to one farmer at a time.",
                 "if": "data.elsewhere"},
                {"text": "This is {{data.owner}}'s field. Another field is still free.", "if": "data.taken_free"},
                {"column": [
                    {"text": f"All {FIELDS} fields are in use right now. Your crops are safe and keep "
                             "growing while you wait."},
                    {"row": [{"icon": "timer", "size": 20},
                             {"text": "You'll get a notice when a field is free."}], "valign": "center", "gap": "sm",
                     "if": "data.waiting"},
                ], "if": "data.all_taken"},
            ], "if": "data.look"},
            {"button": "Tell me when one is free", "name": "notify", "align": "fill", "pin": "bottom",
             "if": "data.notify"},
        ],
    }


def mabel_pane() -> dict:
    """Mabel's stall (a dialogue): seeds by the handful, crops to sell. The
    view's buttons are pinned under the list, so they never scroll away."""
    seed_rows = [{"row": [
        {"text": f"**{crop['name']}**  \n{{{{data.{c}_seed}}}} coins · you have {{{{data.{c}_held}}}}",
         "width": 0.6},
        {"stepper": c, "min": 1, "max": 9, "if": f"!data.{c}_need"},
        {"button": "Buy", "name": f"buy_{c}", "value": f"{{{{input.{c}}}}}", "if": f"!data.{c}_need"},
        {"text": f"Need {{{{data.{c}_need}}}} more", "align": "end", "width": 0.4, "if": f"data.{c}_need"}],
        "valign": "center"} for c, crop in CROPS.items()]
    sell_rows = [{"row": [
        {"text": f"**{crop['name']}** × {{{{data.{c}_basket}}}} · {{{{data.{c}_value}}}} coins"},
        {"button": "Sell", "name": "sell", "value": c, "align": "end"}],
        "valign": "center", "if": f"data.{c}_basket"} for c, crop in CROPS.items()]

    def plain(label: str, name: str, value: str = "") -> dict:
        b = {"button": label, "name": name, "style": "plain"}
        return {**b, "value": value} if value else b

    return {
        "format": "webspace-pane/1",
        "gap": "md",
        "blocks": [
            {"column": [
                {"text": "Hello, dear! Fresh seeds today, and I'll buy whatever you grow. What can I do for you?"},
                {"row": [{"button": "Buy seeds", "name": "go", "value": "seeds"},
                         plain("Sell crops", "go", "sell"), plain("Bye", "bye")], "gap": "sm"},
            ], "if": "data.menu"},
            {"column": [
                {"text": "Plant them on your own plot. You have {{me.coins}} coins."},
                *seed_rows,
            ], "if": "data.seeds"},
            {"row": [plain("Back", "go", "menu"), plain("Sell crops", "go", "sell"), plain("Bye", "bye")],
             "gap": "sm", "pin": "bottom", "if": "data.seeds"},
            {"column": [
                {"text": "Let's see that basket!"},
                *sell_rows,
                {"button": "Sell all for {{data.total}} coins", "name": "sell_all", "align": "fill"},
            ], "if": "data.sell_list"},
            {"column": [
                {"heading": "Sold! +{{data.sold}} coins", "align": "center", "if": "data.sold"},
                {"text": "Nothing left to sell. Harvest a ripe plot, then come back.", "align": "center"},
                {"button": "Buy seeds", "name": "go", "value": "seeds", "align": "center"},
            ], "if": "data.sell_empty"},
            {"row": [plain("Back", "go", "menu"), plain("Bye", "bye")], "gap": "sm", "pin": "bottom",
             "if": "data.sell"},
        ],
    }


def prices_pane() -> dict:
    rows = [{"row": [
        {"icon": ICONS.get(c, "leaf"), "size": 20},
        {"text": f"**{crop['name']}**: seed {{{{data.{c}_seed}}}}, ripe in {{{{data.{c}_time}}}}, "
                 f"{{{{data.{c}_yield}}}} × {{{{data.{c}_price}}}} coins"}], "valign": "center", "gap": "sm"}
        for c, crop in CROPS.items()]
    return {
        "format": "webspace-pane/1",
        "size": [2.4, 1.5],
        "title": "Prices",
        "gap": "sm",
        "blocks": [
            *rows,
            {"divider": ""},
            {"text": "Plots: {{data.plot_prices}} coins (up to 4), in any free field you claim. "
                     "Come back daily for a bonus!"},
        ],
    }


def top_pane() -> dict:
    return {
        "format": "webspace-pane/1",
        "size": [2.4, 1.5],
        "title": "Top farmers",
        "gap": "sm",
        "blocks": [
            {"text": "Coins earned from sales.", "if": "data.top"},
            {"text": "No farmers yet. Be the first!", "if": "!data.top"},
            {"each": "data.top", "as": "f", "blocks": [
                {"row": [{"text": "{{f.place}}. {{f.name}}", "width": 0.7},
                         {"badge": "{{f.value}} coins", "style": "plain", "align": "end"}], "valign": "center"}]},
        ],
    }


def files() -> dict[str, bytes]:
    """The rules and panes as files of the space."""
    def js(doc):
        return (json.dumps(doc, indent=2, ensure_ascii=False) + "\n").encode()
    return {"logic/rules.json": js(rules()), "panes/plot.json": js(plot_pane()), "panes/field.json": js(field_pane()),
            "panes/mabel.json": js(mabel_pane()),
            "panes/prices.json": js(prices_pane()), "panes/top.json": js(top_pane())}
