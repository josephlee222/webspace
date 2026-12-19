"""The farm's rules and panes (v0.3 M18.10, M18.11), made from its data.

logic/crops.json (each crop's name, seed price, growing time in seconds,
harvest and sale price) and logic/farm.json (plot prices, daily bonus,
days before an absent farmer's plot returns) are the numbers; the rules
read them at run time as `data.crops` and `data.farm`, so tuning a price
needs no code. This module writes everything that depends on which crops
there are: the rules for each, the pane rows, the set's models.

State (all checks run in the room, never in the app):

    owner, names     plot number -> owner's player.key / name
    crop, ready      plot number -> crop id / unix time it is ripe
    seen             owner's key -> the day (today()) they were last here
    coins, in_basket the HUD chips (player variables everyone sees)
    basket, seeds    crop id -> how many (private player variables)
    last_bonus_day   the day the daily bonus was last paid
    plots            the prop set: each plot's model and label

Each plot is `sign` (for sale), `soil`, or `<crop>_sprout`,
`<crop>_growing`, `<crop>_ripe`. The keyed timer `grow` moves a plot from
sprout to growing at half time and to ripe at `ready`; the keyed timer
`lease` looks at each owned plot once a day and puts it back on sale
when its owner has been away `return_days`. Both are saved, so crops keep
growing while the server is off.
"""

from __future__ import annotations

import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
CROPS = json.loads((HERE / "logic" / "crops.json").read_text(encoding="utf-8"))
FARM = json.loads((HERE / "logic" / "farm.json").read_text(encoding="utf-8"))
STAGES = ("sprout", "growing", "ripe")
DAY = 86400
START_COINS = 50
HENS = ("hen_1", "hen_2", "hen_3", "hen_4")

# Expressions used by several rules. The plot a visitor last pressed is
# player.at_plot; plot keys in maps are its number as text.
K = "text(player.at_plot)"
MODEL = "set_model('plots', player.at_plot)"
OWNED = "count(owner, player.key)"
PRICES = "data.farm.plot_prices"
PRICE = f"get({PRICES}, {OWNED}, 0)"
MINE = f"get(owner, {K}, '') == player.key"


def models() -> list[str]:
    return ["sign", "soil"] + [f"{c}_{s}" for c in CROPS for s in STAGES]


def prompts() -> dict[str, str]:
    out = {"sign": "Buy plot", "soil": "Plant"}
    for c, crop in CROPS.items():
        out[f"{c}_sprout"] = out[f"{c}_growing"] = "Look"
        out[f"{c}_ripe"] = "Harvest"
    return out


# --- plots ------------------------------------------------------------------

def show_plot() -> dict:
    """Shows (or refreshes) the plot pane of the visitor who pressed."""
    return {"show_pane": "plot", "to": "player.id", "data": _plot_data()}


def show_shop() -> dict:
    """Shows (or refreshes) Mabel's dialogue for the visitor talking to her."""
    return {"show_pane": "mabel_chat", "to": "player.id", "data": _shop_data()}


def _plot_data() -> dict:
    """The plot pane's data: what the visitor may do with the plot they
    pressed, worked out in the room."""
    ripe = f"contains({MODEL}, '_ripe')"
    growing = f"has(crop, {K}) and not {ripe}"
    data = {
        "title": f"'Plot ' + text(player.at_plot + 1)",
        "owner": f"get(names, {K}, '')",
        "sale": f"{MODEL} == 'sign'",
        "price": PRICE,
        "can_buy": f"{MODEL} == 'sign' and {OWNED} < len({PRICES}) and player.coins >= {PRICE}",
        "full": f"{OWNED} >= len({PRICES})",
        "most": f"len({PRICES})",
        "plant": f"{MINE} and {MODEL} == 'soil'",
        "other": f"{MODEL} != 'sign' and not ({MINE})",
        "growing": growing,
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
    crop = f"get(crop, {k})"
    n = f"data.crops[{crop}].yield"
    return [
        {"toast": f"Harvested {{{{{n}}}}} × {{{{data.crops[{crop}].name}}}}: sell them to Mabel",
         "to": "player.id"},
        {"add_player": "basket", "key": crop, "by": n},
        {"add_player": "in_basket", "by": n},
        {"remove": "crop", "key": k},
        {"remove": "ready", "key": k},
        {"set_item": "plots", "index": "event.index", "model": "'soil'"},
        {"sound": "pop", "to": "player.id"},
    ]


def plot_rules() -> list:
    buy = [
        {"add_player": "coins", "by": f"0 - {PRICE}"},
        {"put": "owner", "key": K, "value": "player.key"},
        {"put": "names", "key": K, "value": "player.name"},
        {"put": "seen", "key": "player.key", "value": "today()"},
        {"set_item": "plots", "index": "player.at_plot", "model": "'soil'", "label": "{{player.name}}'s plot"},
        {"start_timer": "lease", "key": K, "seconds": DAY},
        {"sound": "coin", "to": "player.id"},
        show_plot(),
    ]
    refuse_buy = [{"if": f"{MODEL} != 'sign'",
                   "then": [{"toast": "Someone else just bought this plot", "to": "player.id"}],
                   "else": [{"if": f"{OWNED} >= len({PRICES})",
                             "then": [{"toast": f"You have {{{{len({PRICES})}}}} plots, the most one farmer can hold",
                                       "to": "player.id"}],
                             "else": [{"toast": f"This plot costs {{{{{PRICE}}}}} coins", "to": "player.id"}]}]}]
    plant = [
        {"add_player": "seeds", "key": "event.value", "by": -1},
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
    owner = "get(owner, event.key, '')"
    give_back = [
        {"if": f"count(owner, {owner}) <= 1", "then": [{"remove": "seen", "key": owner}]},
        {"remove": "owner", "key": gk},
        {"remove": "names", "key": gk},
        {"remove": "crop", "key": gk},
        {"remove": "ready", "key": gk},
        {"stop_timer": "grow", "key": gk},
        {"set_item": "plots", "index": f"number({gk})", "model": "'sign'", "label": "For sale"},
    ]
    return [
        # Pressing a plot: harvest your own ripe crop at once, else look at it.
        {"when": "interact", "target": "plots", "do": [
            {"set_player": "at_plot", "to": "event.index"},
            {"if": "contains(set_model('plots', event.index), '_ripe') "
                   "and get(owner, text(event.index), '') == player.key",
             "then": _harvest(),
             "else": [show_plot()]}]},
        {"when": "pane.button", "pane": "plot", "button": "buy", "do": [
            {"if": f"{MODEL} == 'sign' and {OWNED} < len({PRICES}) and player.coins >= {PRICE}",
             "then": buy, "else": refuse_buy}]},
        {"when": "pane.button", "pane": "plot", "button": "plant", "do": [
            {"if": f"{MINE} and {MODEL} == 'soil' and has(data.crops, event.value) "
                   "and get(player.seeds, event.value, 0) > 0",
             "then": plant,
             "else": [{"toast": "Plant on your own empty plot, with a seed from Mabel", "to": "player.id"}]}]},
        {"when": "pane.button", "pane": "plot", "button": "close", "do": [{"hide_pane": "plot", "to": "player.id"}]},
        # Growing: sprout -> growing at half time -> ripe at `ready`.
        {"when": "timer.done", "timer": "grow", "do": [
            {"if": f"{gc} != '' and contains({gm}, '_sprout')",
             "then": [{"set_item": "plots", "index": f"number({gk})", "model": f"{gc} + '_growing'"},
                      {"start_timer": "grow", "key": gk, "seconds": "max(0.1, get(ready, event.key, 0) - now())"}],
             "else": [{"if": f"{gc} != '' and contains({gm}, '_growing')",
                       "then": [{"set_item": "plots", "index": f"number({gk})", "model": f"{gc} + '_ripe'"}]}]}]},
        # Once a day per owned plot: back on sale after `return_days` away.
        {"when": "timer.done", "timer": "lease", "do": [
            {"if": f"{owner} != '' and today() - get(seen, {owner}, today()) >= data.farm.return_days",
             "then": give_back,
             "else": [{"if": f"{owner} != ''", "then": [{"start_timer": "lease", "key": gk, "seconds": DAY}]}]}]},
    ]


# --- Mabel ------------------------------------------------------------------

def _shop_data() -> dict:
    total = " + ".join(f"player.basket.{c} * data.crops.{c}.price" for c in CROPS)
    data = {
        "menu": "player.mabel_view == 'menu'",
        "seeds": "player.mabel_view == 'seeds'",
        "sell": "player.mabel_view == 'sell'",
        "any_sell": "player.in_basket > 0",
        "total": total,
    }
    for c in CROPS:
        data.update({
            f"{c}_seed": f"data.crops.{c}.seed",
            f"{c}_can": f"player.coins >= data.crops.{c}.seed",
            f"{c}_held": f"player.seeds.{c}",
            f"{c}_basket": f"player.basket.{c}",
            f"{c}_value": f"player.basket.{c} * data.crops.{c}.price",
            f"{c}_sell": f"player.basket.{c} > 0",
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
         "do": [{"set_player": "mabel_view", "to": v}, show_shop()]},
        {"when": "pane.button", "pane": "mabel_chat", "button": "buy", "do": [
            {"if": f"has(data.crops, {v}) and player.coins >= data.crops[{v}].seed",
             "then": [{"add_player": "coins", "by": f"0 - data.crops[{v}].seed"},
                      {"add_player": "seeds", "key": v, "by": 1},
                      {"sound": "coin", "to": "player.id"},
                      show_shop()],
             "else": [{"toast": "You need {{data.crops[event.value].seed}} coins for that seed", "to": "player.id"}]}]},
        {"when": "pane.button", "pane": "mabel_chat", "button": "sell",
         "if": f"has(data.crops, {v}) and get(player.basket, {v}, 0) > 0", "do": [
             {"toast": f"Sold {{{{get(player.basket, {v})}}}} × {{{{data.crops[{v}].name}}}} for "
                       f"{{{{get(player.basket, {v}) * data.crops[{v}].price}}}} coins", "to": "player.id"},
             {"add_player": "coins", "by": f"get(player.basket, {v}) * data.crops[{v}].price"},
             {"add_player": "in_basket", "by": f"0 - get(player.basket, {v})"},
             {"put_player": "basket", "key": v, "value": 0},
             {"sound": "coin", "to": "player.id"},
             show_shop()]},
        {"when": "pane.button", "pane": "mabel_chat", "button": "sell_all", "if": "player.in_basket > 0", "do": [
            {"toast": f"Sold your basket for {{{{{total}}}}} coins", "to": "player.id"},
            {"add_player": "coins", "by": total},
            *[{"put_player": "basket", "key": f"'{c}'", "value": 0} for c in CROPS],
            {"set_player": "in_basket", "to": 0},
            {"sound": "coin", "to": "player.id"},
            {"npc_gesture": "mabel", "name": "clap"},
            show_shop()]},
        {"when": "pane.button", "pane": "mabel_chat", "button": "bye", "do": [
            {"hide_pane": "mabel_chat", "to": "player.id"},
            {"npc_gesture": "mabel", "name": "wave"},
            {"npc_say": "mabel", "text": "Happy farming, {{player.name}}!"}]},
    ]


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
            {"set_pane": "top", "data": {"top": "saved_ranking('coins', 10)"}},
            *[{"npc_wander": h, "radius": 3.5} for h in HENS]]},
        {"when": "player.join", "do": [
            {"if": "event.first",
             "then": [{"set_player": "last_bonus_day", "to": "today()"},
                      {"toast": "Welcome to the farm! Here are {{player.coins}} coins: buy a plot, "
                                "then get seeds from Mabel", "to": "player.id"}],
             "else": [{"if": "player.last_bonus_day != today()",
                       "then": [{"add_player": "coins", "by": "data.farm.daily_bonus"},
                                {"set_player": "last_bonus_day", "to": "today()"},
                                {"toast": "Welcome back! Daily bonus: {{data.farm.daily_bonus}} coins",
                                 "to": "player.id"}]}]},
            {"if": f"{OWNED} > 0", "then": [{"put": "seen", "key": "player.key", "value": "today()"}]}]},
        {"when": "player.leave", "if": f"{OWNED} > 0",
         "do": [{"put": "seen", "key": "player.key", "value": "today()"}]},
        # The Top farmers board, at most every 5 seconds.
        {"when": "var.changed", "var": "coins", "if": "not timer.running('board')",
         "do": [{"start_timer": "board", "seconds": 5}]},
        {"when": "timer.done", "timer": "board",
         "do": [{"set_pane": "top", "data": {"top": "saved_ranking('coins', 10)"}}]},
    ]


def rules() -> dict:
    zero = {c: 0 for c in CROPS}
    return {
        "format": "webspace-rules/1",
        "time_zone": "Asia/Singapore",
        "data": {"crops": "crops.json", "farm": "farm.json"},
        "private": {"owner": {}, "names": {}, "crop": {}, "ready": {}, "seen": {}},
        "player_vars": {"coins": START_COINS, "in_basket": 0},
        "private_player_vars": {"basket": dict(zero), "seeds": dict(zero), "last_bonus_day": -1,
                                "at_plot": 0, "mabel_view": "menu", "met_mabel": False},
        "timers": ["grow", "lease", "board"],
        "saved": ["owner", "names", "crop", "ready", "seen", "coins", "in_basket", "basket", "seeds",
                  "last_bonus_day", "plots", "grow", "lease"],
        "rules": visit_rules() + plot_rules() + mabel_rules(),
    }


# --- panes ------------------------------------------------------------------

ICONS = {"carrot": "sprout", "tomato": "leaf", "pumpkin": "leaf", "sunflower": "sprout"}


def plot_pane() -> dict:
    """The visitor's own sheet for the plot they pressed."""
    plant_rows = [{"row": [
        {"text": f"**{crop['name']}** (you have {{{{data.{c}_held}}}})"},
        {"button": "Plant", "name": "plant", "value": c, "enabled": f"data.{c}_has", "align": "end"}],
        "valign": "center", "if": f"data.{c}_has"} for c, crop in CROPS.items()]
    return {
        "format": "webspace-pane/1",
        "title": "{{data.title}}",
        "gap": "md",
        "blocks": [
            {"column": [
                {"heading": "For sale"},
                {"text": "Grow crops here and sell them to Mabel. Each plot you own costs more than the last."},
                {"row": [{"icon": "coins", "size": 24}, {"badge": "{{data.price}} coins", "style": "plain"},
                         {"button": "Buy plot", "name": "buy", "enabled": "data.can_buy", "align": "end"}],
                 "valign": "center"},
                {"text": "You have {{me.coins}} coins.", "if": "!data.can_buy"},
                {"text": "You own {{data.most}} plots already, the most one farmer can hold.", "if": "data.full"},
            ], "if": "data.sale"},
            {"column": [
                {"heading": "Your plot"},
                {"text": "Pick a seed to plant:", "if": "!data.no_seeds"},
                *plant_rows,
                {"text": "You have no seeds yet: Mabel at the stall sells them.", "if": "data.no_seeds"},
            ], "if": "data.plant"},
            {"column": [
                {"row": [{"icon": "timer", "size": 24}, {"heading": "{{data.crop}}: ripe in {{data.left}}"}],
                 "valign": "center"},
                {"text": "Crops grow while you are away, too."},
            ], "if": "data.growing"},
            {"text": "{{data.crop}} is ripe and waiting for its farmer.", "if": "data.ripe"},
            {"text": "This is {{data.owner}}'s plot.", "if": "data.other"},
            {"row": [{"button": "Close", "name": "close", "align": "end"}]},
        ],
    }


def mabel_pane() -> dict:
    seed_rows = [{"row": [
        {"column": [{"text": f"**{crop['name']}** · {{{{data.{c}_seed}}}} coins"},
                    {"text": f"You have {{{{data.{c}_held}}}}"}], "gap": "none"},
        {"button": "Buy", "name": "buy", "value": c, "enabled": f"data.{c}_can", "align": "end"}],
        "valign": "center"} for c, crop in CROPS.items()]
    sell_rows = [{"row": [
        {"text": f"**{crop['name']}** × {{{{data.{c}_basket}}}} · {{{{data.{c}_value}}}} coins"},
        {"button": "Sell", "name": "sell", "value": c, "enabled": f"data.{c}_sell", "align": "end"}],
        "valign": "center", "if": f"data.{c}_sell"} for c, crop in CROPS.items()]
    return {
        "format": "webspace-pane/1",
        "gap": "md",
        "blocks": [
            {"column": [
                {"text": "Hello, dear! Fresh seeds today, and I'll buy whatever you grow. What can I do for you?"},
                {"row": [{"button": "Buy seeds", "name": "go", "value": "seeds"},
                         {"button": "Sell crops", "name": "go", "value": "sell"},
                         {"button": "Bye", "name": "bye"}], "gap": "sm"},
            ], "if": "data.menu"},
            {"column": [
                {"text": "Plant them on your own plot. You have {{me.coins}} coins."},
                *seed_rows,
                {"row": [{"button": "Back", "name": "go", "value": "menu"}, {"button": "Bye", "name": "bye"}],
                 "gap": "sm"},
            ], "if": "data.seeds"},
            {"column": [
                {"text": "Let's see that basket!", "if": "data.any_sell"},
                {"text": "Your basket is empty. Harvest a ripe plot, then come back.", "if": "!data.any_sell"},
                *sell_rows,
                {"row": [{"button": "Sell all for {{data.total}} coins", "name": "sell_all",
                          "enabled": "data.any_sell"},
                         {"button": "Back", "name": "go", "value": "menu"}], "gap": "sm"},
            ], "if": "data.sell"},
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
            {"text": "Plots: {{data.plot_prices}} coins (up to 4). Come back daily for a bonus!"},
        ],
    }


def top_pane() -> dict:
    return {
        "format": "webspace-pane/1",
        "size": [2.4, 1.5],
        "title": "Top farmers",
        "gap": "sm",
        "blocks": [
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
    return {"logic/rules.json": js(rules()), "panes/plot.json": js(plot_pane()), "panes/mabel.json": js(mabel_pane()),
            "panes/prices.json": js(prices_pane()), "panes/top.json": js(top_pane())}
