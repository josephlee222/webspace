# Space logic

Space logic makes a space react: a button that switches the fountain, a door that opens when someone steps on a pad, a quiz with a shared scoreboard. Logic is **rules written as data** ("when this happens, if this holds, do these actions"). The room runs them on the server; visitors' apps never run author code. They send what the visitor did and draw the state the room sends back.

**For:** space makers adding buttons, doors, scores or games, and contributors to the engine.

## Two files

A space's logic is split by who may see it:

| File | Who sees it | Holds |
| --- | --- | --- |
| `logic.json`, named by `space.json` `"logic"` | Everyone: apps download it | The parts logic changes and apps draw or send input for: things, lights, zones, interactables, panes, sounds, portals, NPCs, prop sets, HUD stats |
| `logic/rules.json`, plus data files in `logic/` | The server only | Variables, timers, state machines, rules, and read-only data such as quiz questions |

**wsd never serves anything under `logic/`**, however the address is spelled (`Logic/`, `logic./`, `logic%20/`), so rules, private variables and answers cannot be downloaded. Keep secrets there and nowhere else.

```json
{ "format": "webspace/1", "title": "Plaza", "scene": { "url": "scene.glb" }, "logic": "logic.json" }
```

JSON Schema files for both formats are in [schemas/](schemas/): point your editor at `logic.schema.json` and `rules.schema.json` for completion and checks. `wsd validate` checks both files more strictly than the schemas can (names that must exist, expressions, limits).

Every name (variables, things, timers, states, ...) is letters, digits and `_`, starting with a letter or `_`, at most 32 long, so it can appear in expressions unchanged.

## logic.json

```json
{
  "format": "webspace-logic/1",
  "things": { "water": { "nodes": ["Fountain_Water"] }, "gate": { "nodes": ["Gate"], "visible": false } },
  "lights": { "lamps": { "nodes": ["Lamp_1", "Lamp_2"], "on": false } },
  "zones": { "pad": { "box": [[-1, 0, -1], [1, 2, 1]] } },
  "interactables": { "button": { "at": [3, 1, 0], "range": 2, "prompt": "Press", "nodes": ["Button"] } },
  "panes": { "board": { "document": "panes/board.json", "focus": 3, "visible": true } },
  "sounds": { "click": { "file": "sounds/click.ogg", "volume": 0.8 } },
  "npcs": { "greeter": { "name": "Pip", "avatar": "builtin:bo", "at": [2, 0, 12], "prompt": "Talk", "notice": 4 } },
  "nav": "logic/nav.json",
  "sets": {
    "plots": {
      "grid": { "at": [-6, 0, 4], "columns": 6, "rows": 4, "step": [2, 2] },
      "models": { "sign": "sets/plots/sign.glb", "soil": "sets/plots/soil.glb" },
      "initial": "sign", "prompts": { "sign": "Buy", "soil": "Plant" }, "range": 1.5
    }
  },
  "palettes": { "brick": ["#c83c28", "#f0c850", "#3a6ea5"] },
  "canvases": {
    "bench1": { "at": [4, 0, -2], "size": [16, 16, 16], "voxel": 0.125, "palette": "brick", "prompt": "Build" }
  },
  "hud": [{ "icon": "coins", "label": "coins", "value": "me.coins" }],
  "min_app": "0.3.0"
}
```

| Section | Fields | Notes |
| --- | --- | --- |
| `things` | `nodes` (scene node names), `visible` (default true) | Shown, hidden, moved and animated together |
| `lights` | `nodes` (scene lights), `on` (default true), `color` `#rrggbb`, `energy` 0 to 100 | Switched together |
| `zones` | `box` `[[min], [max]]` in metres, `round` (0.5.0) | The room notices avatars entering and leaving; apps never report zones, so a modified app cannot fake one. A `round` zone is the upright cylinder that fills its box |
| `interactables` | `at` `[x, y, z]`, `range` (default 2.5, at most 10), `prompt` (up to 40 characters), `nodes` (what can be tapped) | The room refuses a press from anyone farther than `range` from `at` (plus 0.75 m for network delay) |
| `panes` | `document` (a `webspace-pane/1` file of the space), `focus` (metres, 0 to 10; 0 = open only on a tap), `visible` (default false), `style` (`"dialogue"`) and `npc` (the NPC who speaks) | 2D surfaces showing a document filled in with logic values ([panes.md](panes.md); dialogues: [npcs.md](npcs.md#dialogue-panes)) |
| `sounds` | `file` (a file of the space, not in `logic/`), `volume` 0 to 1, `confetti` (0.4.0) | A `confetti` sound also bursts voxel confetti for whoever hears it (over the canvas they build on, else in front of them): play it for a finished build. Older apps play only the sound |
| `portals` | `node` (the portal's OMI_link or `ws:link` node; default: the name), `active` (default true) | Rules close and open them with `portal_state`; `wsd validate` checks the node is a portal of the scene. Apps from v0.3 dim a closed portal and stop it taking anyone through; older apps keep it open |
| `npcs` | `name`, `avatar` or `model`, `at`, `yaw`, `speed`, `visible`, `prompt`, `range`, `notice`, `look_at_players` | Characters rules walk and voice ([npcs.md](npcs.md)); at most 32 |
| `nav` | A graph `{points, links}`, or a file in `logic/` with one | Where NPCs walk ([npcs.md](npcs.md#nav)); at most 1,024 points |
| `sets` | `positions` (a list of `[x, y, z]`) or `grid` (`at`, `columns` along +X, `rows` along +Z, `step` `[x, z]` metres), `yaw`, `models` (name: a `.glb` of the space), `initial` (the model every item starts with), `labels` (by index, up to 40 characters), `prompts` (model name: prompt), `range`, `touch` (0.5.0; metres, at most 4) | Many copies of a few small models, such as a field of plots ([Prop sets](#prop-sets)); at most 16 sets, 256 items each, 1,024 in all |
| `canvases` | `at` (the low corner), `size` `[x, y, z]` cells (1 to 32 each), `voxel` (a cell's side, 0.0625 to 1 m), `yaw` (0, 90, 180 or 270), `palette` (up to 63 colours, or a `palettes` name), `initial` (a `.vox` of the space), `builders` (`"nobody"` or `"everyone"`), `prompt`, `range` (default 4) | Boxes of small blocks that visitors build in ([Canvases](#canvases)); at most 32, 131 072 cells in all |
| `palettes` | A name: a list of `#rrggbb` colours (up to 63) | Colours canvases share; at most 16 |
| `hud` | `icon` (an icon name), `label` (up to 24 characters), `value` (`me.x`, `vars.x` or `state.x`) or `timer` (a timer's name), `if` (a binding, or `!` and one) | Up to 6 stat chips under the app's top bar, such as coins, of which the first 3 whose `if` holds show ([HUD stats](#hud-stats)) |
| `game` | `title`, `team` (the player variable that holds a player's team, from 1), `teams` (2 to 4, each `name` and `color`), `round` (`win`, `target`, `lives`, `seconds`, `players`) | What apps show of a game with teams or rounds (0.5.0). [Game rules](game-rules.md) write it and the variables it needs; `teams` alone also works with rules of your own |
| `min_app` | A version such as `"0.3.0"` | Older apps are turned away with a message to update ([Oldest app](#oldest-app)) |

At most 64 of each kind, and 32 nodes per thing or light.

### Prop sets

A set draws one of its models at each of its points, so a farm's 24 plots or a shop's shelf of items are one entry rather than 24 things. Apps draw each model once for all its items, so a set of 256 costs a few draw calls.

- Items are numbered from 0 in the order of `positions`, or row by row on a `grid` (item `i` is in row `i / columns`).
- An item shows one of the set's models, or none (`""`), and may carry a floating label; apps show the labels of the 16 items nearest the camera.
- `set_item` changes an item; `set_model('plots', i)` reads which model it shows. Name the set in `saved` to keep its items across restarts ([Saved data](#saved-data)).
- An item can be pressed when its model has a prompt: `interact` fires with `event.target` the set's name and `event.index` the item. The room refuses a press from farther than `range` (default 2.5) from the item.
- With `touch`, an item is something to walk into: `touch` fires with `event.target` and `event.index` when someone comes that close to an item that shows a model, and again only once they have stepped away or the item has changed. A rule that takes a coin sets its model to `''`. With `spin`, its items turn and bob so they read as things to pick up, grow in when they come back and shrink away when they are taken; only how apps draw them (0.5.0).
- Each model is a `.glb` of at most 1 MB and 1,500 triangles (it is drawn once per item). Voxel sources make them from `.vox` files ([voxel-spaces.md](voxel-spaces.md)).

Names are shared with interactables and NPCs: a set can't have the name of either.

### Canvases

A canvas is a box of small blocks in the space that visitors build in: the build yard's benches, a shared mural, a sandbox. The room holds every cell, checks each edit and sends the edits to everyone, so a build looks the same on every phone.

- Cells are numbered `x + size_x * (z + size_z * y)` from the low corner, `y` up. Each holds 0 (empty) or a colour of the canvas's palette, from 1.
- Who may build: `builders` sets it at first; `canvas_allow` changes it to `"everyone"`, `"nobody"` or a list of players (`[player.id]`, or keys from `player.key`). The room refuses edits from anyone else, or from farther than `range` metres from the canvas's box (plus 0.75 m for network delay).
- **Blueprints** are `.vox` files in the space's `blueprints/` folder (served, so apps can show them): `canvas_ghost` shows one as an outline for builders, `canvas_match` scores a build against one. A blueprint's colour `i` is palette colour `i`; MagicaVoxel's `z` is the canvas's `y` (up).
- `initial` fills the canvas at the start from a `.vox` of the space the same way.
- `canvas.changed` fires once a tick for each canvas and builder with `event.placed`, `event.erased` and `event.count` (blocks on the canvas now), so a rule can check the build without running for every block.
- A canvas has at most 6 000 visible block faces, so any build draws quickly on a phone; past that the room refuses the edits that would add faces and tells the builder the build is as detailed as it can be.
- **Slots** keep copies of builds by a text key: `canvas_store` copies a canvas into one, `canvas_load` puts one back (into any canvas; what does not fit is left out), `canvas_drop` forgets it. A slot stored with `"player": true` belongs to that player and goes when the store forgets them; a player may keep 16. Slots last as long as the room without saved data, and in the store with it.
- Name a canvas in `saved` to keep its blocks across restarts and share them between the space's rooms; slots are saved whenever the space saves anything.
- `wsd validate` lists each canvas (size, cells, who builds, saved or not) and says when canvases overlap (a problem: two boxes would hold the same blocks), when nobody may build on a canvas and no rule changes that, and when a blueprint fits no canvas. A `canvas_ghost` with a fixed blueprint name must name a file of `blueprints/` that fits the canvas.
- Building a space, or `wsd picture DIR` alone, draws every blueprint as a small picture, `blueprints/thumbs/<name>.png` (an isometric view in the file's own colours, so keep its palette in step with the canvas's), for a pane to show beside the canvas: `{"image": "blueprints/thumbs/hut.png"}`. The admin page draws builds the same way ([hosting.md](hosting.md#admin-page)).

Apps from 0.4.0 draw canvases and build on them; older apps see the space without them. How the app draws them:

- A canvas at rest is one mesh (one draw call). While someone builds on it, it splits into 8×8×8 regions so each edit re-meshes only the regions it touches, and it joins back into one mesh a few seconds after the last edit. Meshing runs on worker threads, with the same mesher as the voxel kit, so a canvas looks like the scene's voxels (same material, ambient occlusion and grain).
- Canvases near the visitor draw in full, farther ones as a half-resolution copy, and the farthest not at all; the full ones stay under a triangle budget (120 000), nearest first. A yard of 30 benches costs about 1 ms of main-thread time a frame.
- The builder's own edits show at once and roll back if the room refuses them. A batch from the room replaces what the app guessed, by revision, so every app ends on the room's cells.
- A build by a player the visitor has blocked shows as a grey box labelled "Hidden build".
- Before the room answers, or with logic off, a canvas shows its `initial` blocks.

To try many canvases at once, `python tools/build.py assets` builds a test yard of 30 benches in `client/tests/fixtures/canvas/yard` (`wsd serve --dir client/tests/fixtures/canvas`, or `python tools/build.py shots client/tests/fixtures/canvas/yard` for pictures). `wsd data canvas` lists, exports (as `.vox`) and clears saved builds ([hosting.md](hosting.md#looking-after-saved-data)).

### HUD stats

`hud` lists up to six chips for under the app's top bar, each an icon, a label and a binding: `me.coins` (the visitor's own player variable), `vars.day` (a room variable) or `state.season` (a state machine). A number that changes counts to its new value; on phones a chip shows only its icon and number. Icons are the names apps bundle for panes ([panes.md](panes.md#layout)); an unknown one shows no icon.

From 0.4.0 a chip can also have:

- `if`: a binding (`me.building`, `vars.voting`, `state.round`), or `!` and one; the chip shows only while it holds (any value but nothing, `false`, `0` and `""`). At most three chips show at once: the first three in the list whose `if` holds. So a game lists its walking chips and its building chips together and lets `if` pick.
- `timer` instead of `value`: the name of a timer in `rules.json`; the chip shows the time left ("3:12 left", on phones "3:12") on the room's clock and hides while the timer is not running.

```json
"hud": [
  { "icon": "star", "label": "stars", "value": "me.stars" },
  { "icon": "circle-check", "label": "match", "value": "me.match", "if": "me.building" },
  { "icon": "timer", "label": "left", "timer": "round", "if": "me.building" }
]
```

`wsd validate` refuses a chip with both or neither of `value` and `timer`, a timer the rules don't have, and an `if` that is not a binding. Apps before 0.4.0 show the first three chips, ignore `if`, and skip timer chips, so put the chips every app should see first.

### Oldest app

`min_app` names the oldest app a space works in, for spaces that need newer parts (a farm needs prop sets). wsd turns older apps away when they join, with a message naming both versions and asking the visitor to update; apps that don't say their version (tools, bots) are let in.

## logic/rules.json

```json
{
  "format": "webspace-rules/1",
  "vars": { "presses": 0, "flow": true },
  "player_vars": { "score": 0 },
  "private": { "secret": "b" },
  "private_player_vars": { "answer": "" },
  "data": { "questions": "questions.json" },
  "timers": ["round"],
  "keep_players_seconds": 60,
  "machines": { "game": { "initial": "idle", "states": { "idle": {}, "asking": { "on_enter": [] } } } },
  "rules": [
    { "when": "interact", "target": "button",
      "do": [ { "add": "presses" }, { "set": "flow", "to": "not flow" }, { "light": "lamps", "on": "not flow" } ] }
  ]
}
```

| Section | What it is |
| --- | --- |
| `vars` | Room variables, sent to everyone's app |
| `player_vars` | Each player's variables (scores), sent to everyone's app |
| `private` | Room variables that never leave the server |
| `private_player_vars` | Player variables that never leave the server |
| `data` | Read-only JSON files in `logic/`, read as `data.<name>` |
| `timers` | Timer names (declared so typos show) |
| `saved` | Variables and player variables kept between visits and server restarts ([Saved data](#saved-data)) |
| `saved_keep_days` | Players who stay away this long lose their saved data (default 180, at most 3650) |
| `saved_renames` | Old name to new name: saved data under the old name moves to the new one |
| `time_zone` | Where `today()` starts a new day, like `"Asia/Singapore"` (default UTC) |
| `keep_players_seconds` | How long a player's variables wait for them to rejoin (default 60, at most 600). Players are recognised by their key, so a dropped phone keeps its score |
| `machines` | State machines: `initial` and `states`, each with `on_enter` and `on_exit` actions |
| `rules` | The rules, run in file order |
| `include` | Other rules files in `logic/` merged into this one (below) |

A variable's starting value sets its kind: a number, `true`/`false`, text, a list or a map (`{}`). A variable keeps that kind; setting a number variable to text is an error. Lists and maps nest up to 4 levels and hold up to 256 items each.

### Including other files

`"include": ["pieces.json"]` merges other rules files of `logic/` into this one, so generated rules (the [pieces](pieces.md) write `logic/pieces.json`) live apart from yours. An included file is a `webspace-rules/1` file with any of the sections above except `include` (one level only), at most 8 of them, named by their file name. Included files' rules run first, then this file's, each in file order. A variable, timer, proc, machine or setting may be declared by only one file: a second one is an error naming both files.

### Rules

```json
{ "when": "pane.button", "pane": "answers", "button": "choice",
  "if": "state.quiz == 'asking' and player.answer == ''",
  "do": [ { "set_player": "answer", "to": "event.value" } ] }
```

`when` names the event, the filter fields narrow it, `if` is an optional condition, and `do` lists the actions (at most 32, counting actions inside `each_player` and `if`).

### Events

| `when` | Filters | Fields (`event.*`) | Has a player |
| --- | --- | --- | --- |
| `room.start` | | | |
| `player.join` | | `who`, `first` (never here before), `away` (seconds since their last visit; 0 the first time) | yes |
| `player.leave` | | `who` (variables still readable) | yes |
| `zone.enter`, `zone.exit` | `zone` | `who`, `zone` | yes |
| `interact` | `target` | `who`, `target`, `index` (a set item's, else `null`) | yes |
| `touch` | `target` | `who`, `target`, `index` ([prop sets](#prop-sets) with `touch`; 0.5.0) | yes |
| `pane.button` | `pane`, `button` | `who`, `pane`, `button`, `value` | yes |
| `timer.done` | `timer` | `timer`, `key` (a keyed timer's key) | |
| `state.enter`, `state.exit` | `machine`, `state` | `machine`, `state`, `from` (enter) | |
| `var.changed` | `var` | `var`, `value`, `old`, `who` for player variables | for player variables |
| `emit` | `name` (required) | `name`, `value`, `who` when emitted with a player | |
| `npc.arrived` | `npc` | `npc`, `who` after `npc_lead` | after `npc_lead` |
| `npc.near`, `npc.far` | `npc` | `npc`, `who` | yes |
| `canvas.changed` | `canvas` | `canvas`, `who`, `placed`, `erased`, `count` | yes |

`interact` also fires for an NPC with a `prompt` (`target` is its key; the range counts from where it stands now), and for a [prop set](#prop-sets) item whose model has a prompt (`target` is the set's name, `event.index` the item).

When a player leaves, their zone exits run first, then `player.leave`.

`event.first` and `event.away` know players from their last visit when the space saves anything ([Saved data](#saved-data)); otherwise only a rejoin within `keep_players_seconds` counts as a return.

### Expressions

Conditions (`if`) and values (`to`, `by`, `seconds`, ...) are expressions. In an action, a JSON string is an expression and any other JSON value is used as it is: `"to": 0` and `"to": "0"` are the same, and text needs quotes inside the string: `"to": "'lobby'"`.

| Part | Examples |
| --- | --- |
| Values | `12`, `2.5`, `'text'` or `"text"`, `true`, `false`, `null`, `[1, 2, 3]`; maps come from variables and data files (`plots.a3.crop`, `plots['a3']`) |
| Arithmetic | `+ - * / %`; `+` also joins text (`'Q' + round`) and lists |
| Comparison | `== != < <= > >=` (not chained: write `a < b and b < c`) |
| Logic | `and`, `or`, `not` (they need true or false, and stop early) |
| Indexing | `picked[0]`, `data.questions[n].text`, `row['name']` |
| Room variables | `presses`, `secret` |
| The player | `player.id`, `player.name`, `player.key` (12 characters, the same on every visit to this server), `player.score`, `player.role` (`'owner'`, `'moderator'` or `'none'`: roles from `wsd.toml` and roles granted in the app, read when the rule runs, so a moderator-only button needs no list of keys) |
| The event | `event.who`, `event.value`, ... (see the table; absent fields are `null`) |
| Machines | `state.game` is the state's name |
| The room | `room.players` (how many), `room.time` (seconds since the room opened) |
| Data files | `data.questions` |

Functions:

| Function | Gives |
| --- | --- |
| `len(x)` | Characters of text, items of a list |
| `min(a, b, ...)`, `max(...)` | Smallest or largest number (also of one list) |
| `contains(list, x)`, `contains(text, part)` | true or false |
| `abs`, `floor`, `ceil`, `round` | Numbers |
| `text(x)`, `number(text)`, `number(text, fallback)` | Conversions; with a fallback, text that is not a number gives the fallback instead of an error (v0.3.1) |
| `random(n)`, `random(a, b)` | A whole number from 0 to n-1, or a to b |
| `pick(list, n)`, `shuffle(list)` | n different items in random order; the whole list shuffled |
| `timer.left('round')`, `timer.running('round')` | Seconds left (0 when stopped); true or false |
| `timer.left('grow', key)`, `timer.running('grow', key)` | The same for one key of a keyed timer |
| `now()` | Seconds since 1970 on the server's clock (store it to compare later) |
| `today()` | The day number in the rules' `time_zone` (default UTC): it goes up by one at midnight there |
| `time_text(seconds)` | A short duration: `45 s`, `3 min 20 s`, `2 h 5 min`, `1 d 4 h` |
| `date_text(seconds)` | The calendar day of a `now()` value in the rules' `time_zone`, such as `21 Dec` (0.4.0) |
| `keys(map)`, `values(map)` | A map's keys, or its values, in key order |
| `has(map, key)`, `has(list, i)` | true or false |
| `get(map, key, default)`, `get(list, i, default)` | The item, or the default (`null` without one) |
| `sum(x)`, `count(x)`, `count(x, value)` | Over a list's items or a map's values |
| `saved_ranking('coins', 10)` | The space's top players by a saved player variable, here or not: `{key, name, value, place}` |
| `players_with('answer', '')` | How many players have that value |
| `ranking('score', 5)` | The top 5 players: a list of `{id, name, value, place}` (ties share a place) |
| `player_values('team')`, `player_values('team', 'ring')` | The different values players have, here or in a zone, leaving out `0`, `''` and `false`: `len(player_values('team', 'ring')) == 1` when one team holds the ring (0.5.0) |
| `player_name(id)` | A player's name, or `''` once they left |
| `npc_at('greeter')` | Where an NPC is now, `[x, y, z]` |
| `set_model('plots', i)` | The model a set item shows now (`''` for none) |
| `canvas_count('bench1')` | Blocks on a canvas now |
| `canvas_match('bench1', 'blueprints/hut.vox')` | `{percent, correct, missing, extra}`: blocks in the blueprint's place and colour, blueprint blocks not built, blocks where it has none; `percent` is `correct / (blueprint blocks + extra)`, rounded down to 0.1 |
| `canvas_slot('hut:' + player.key)` | A slot's `{count, saved_at}`, or `null` when nothing is stored there |
| `blueprint_size('blueprints/hut.vox')` | `{x, y, z, count}` |

An expression has at most 256 parts and no loops or functions of its own, so every expression is quick. Names are checked when the file loads: a typo such as `player.scroe` is a `wsd validate` problem, not a surprise in a room.

Text fields of actions (`toast`, `chat`, a portal's `title`) are **templates**: plain text with `{{expression}}` parts, such as `"Question {{round}} of 8"`.

### Actions

Each action is one object whose first key is the verb.

| Action | Example | Does |
| --- | --- | --- |
| `set` | `{"set": "round", "to": "round + 1"}` | Sets a room variable |
| `add` | `{"add": "presses", "by": 1}`, `{"add": "sold", "key": "'carrot'"}` | Adds to a number (`by` defaults to 1); with `key`, to that key of a map (a missing key counts as 0) |
| `push` | `{"push": "visitors", "value": "player.name"}` | Appends to a list |
| `put` | `{"put": "plots", "key": "player.key", "value": {"crop": "carrot"}}` | Sets one key of a map |
| `remove` | `{"remove": "plots", "key": "event.value"}` | Removes a map's key (a missing one is fine), or a list's item by index from 0 |
| `set_at` | `{"set_at": "plots", "at": ["event.key", "'crop'"], "to": "'ready'"}` | Sets an item inside maps and lists (up to 4 levels); only the last key may be new |
| `set_player` | `{"set_player": "answer", "to": "event.value", "who": "event.who"}` | Sets a player variable; `who` defaults to the current player |
| `add_player`, `push_player`, `put_player`, `remove_player`, `set_at_player` | `{"add_player": "score", "by": 500}` | The same for a player's variables; each takes `who` |
| `reset` | `{"reset": ["round", "score", "coins"]}` | Puts variables, everyone's player variables and prop sets back to how they start; with `who`, only that player's variables (0.5.0) |
| `split_players` | `{"split_players": "team", "into": 2}` | Gives everyone a number from 1 to `into`, as even as it goes, and lets as many people as possible keep theirs; with `who`, only that player, into the smallest group (0.5.0) |
| `goto` | `{"goto": "asking", "machine": "quiz"}` | Runs the old state's `on_exit`, then the new state's `on_enter`, then `state.exit` and `state.enter` rules; `machine` may be left out when there is one |
| `start_timer` | `{"start_timer": "round", "seconds": 20}`, `{"start_timer": "grow", "key": "player.key", "seconds": 180}` | Starts or restarts a timer (0.1 s to 24 h); `timer.done` fires when it ends. With `key`, one timer runs per key (up to 1 024 in a room) and `timer.done` carries `event.key` |
| `stop_timer` | `{"stop_timer": "round"}` | Stops it (or one `key` of it) without `timer.done` |
| `show`, `hide` | `{"hide": "gate"}` | Shows or hides a thing |
| `move` | `{"move": "gate", "to": [0, 3, 0], "seconds": 1}` | Moves a thing (relative to where the scene puts it), tweened |
| `animate` | `{"animate": "gate", "name": "Open", "loop": false}` | Plays one of the scene's animations on a thing |
| `light` | `{"light": "lamps", "on": "not flow", "color": "#ffd9a0", "energy": 2}` | Switches a light group; each part is optional |
| `sound` | `{"sound": "click", "to": "event.who"}` | Plays a sound for everyone, or one player |
| `portal_state` | `{"portal_state": "farm_gate", "active": "farm_open"}` | Opens or closes a portal of `logic.json` portals for everyone |
| `set_item` | `{"set_item": "plots", "index": "event.index", "model": "'soil'", "label": "{{player.name}}'s plot"}` | Changes a set item for everyone: `model` (a model of the set, or `''` for none) and `label` (a template, cut to 40 characters) are each optional |
| `show_pane`, `hide_pane`, `set_pane` | `{"show_pane": "answers", "to": "player.id", "data": {"q": "question"}}` | Shows, hides or fills a pane; with `to` it is that player's personal pane |
| `toast` | `{"toast": "You placed {{place}}", "to": "player.id"}` | A short notice for everyone or one player |
| `chat` | `{"chat": "Round {{round}} starts"}` | A chat line marked as coming from the space |
| `teleport` | `{"teleport": "stage", "who": "event.who"}`, `{"teleport": "{{spots[round]}}"}` | Moves a player to a spawn point of the scene; the name is a template (0.5.0) |
| `portal` | `{"portal": "../gallery#quiz_door", "title": "Back to the gallery"}` | Offers a portal on the player's portal card; they still tap to go |
| `emit` | `{"emit": "round_over", "value": "round"}` | Fires a custom event that `"when": "emit"` rules with that `name` hear |
| `call` | `{"call": "pay", "args": {"amount": 5, "why": "'eggs'"}}` | Runs a proc with `arg.amount` and `arg.why` set ([Procs](#procs)) |
| `each_player` | `{"each_player": [{"add_player": "score", "by": 100}], "if": "player.answer == secret"}` | Runs actions once per player (in join order) for whom `if` holds |
| `if` | `{"if": "flow", "then": [{"show": "water"}], "else": [{"hide": "water"}]}` | Runs `then` or `else` |
| `canvas_allow` | `{"canvas_allow": "bench1", "who": "[player.id]"}` | Who may build: `"everyone"`, `"nobody"` or a list of players |
| `canvas_ghost`, `canvas_label`, `canvas_owner` | `{"canvas_label": "bench1", "text": "{{player.name}}'s bench"}` | A blueprint outline (`''` hides it), a short label (40 characters), the player it belongs to (apps mark it as yours) |
| `canvas_clear`, `canvas_copy` | `{"canvas_copy": "bench1", "from": "bench2"}` | Empties a canvas, or copies another's blocks into it |
| `canvas_store`, `canvas_load`, `canvas_drop` | `{"canvas_store": "bench1", "slot": "'free:' + player.key", "player": true}` | Keeps a copy of a build in a slot, puts one back, forgets one ([Canvases](#canvases)) |
| `npc_go`, `npc_lead`, `npc_follow`, `npc_wander`, `npc_stop`, `npc_face`, `npc_gesture`, `npc_say`, `npc_show`, `npc_hide`, `npc_teleport`, `npc_avatar` | `{"npc_lead": "greeter", "to": [0, 0, -14], "who": "event.who"}` | Walk, turn, wave and voice an NPC ([npcs.md](npcs.md#rules)) |

Targets that name a player (`who`, `to`) take a player id, usually `event.who` or `player.id`; a player who has left is skipped quietly.

If an action fails (a kind mismatch, an index outside a list), the rest of that rule is skipped, the error is logged, and the room carries on.

## Saved data

Variables named in `saved` outlive the room: a room variable keeps its value when the room closes and when the server restarts, and a player variable comes back each time that player joins the space again, on any day.

```json
{
  "format": "webspace-rules/1",
  "vars": { "harvests": 0 },
  "player_vars": { "coins": 50 },
  "saved": ["harvests", "coins"],
  "saved_keep_days": 30
}
```

- **Players** are recognised by their key, the identity their app keeps, so the same phone always gets its coins back. Saved player variables load before `player.join` runs; a new player starts with the starting values.
- **Every instance shares saved room variables.** When a busy space opens a second room, a change in one reaches the others within a tick and fires `var.changed` there too, as if it happened there.
- **Kinds stay fixed.** If you change a saved variable's starting value to another kind (a number becomes text), the stored value resets to the new starting value and the server logs it. To rename a saved variable, add `"saved_renames": { "old_name": "new_name" }` and keep it until every player has been back.
- **Limits**: 8 KB of saved player variables per player, 256 KB of saved room variables per space, and the server's `max_mb` per space ([hosting.md](hosting.md#saved-data)). A change that would go past one fails like any action error, and the old value stays.
- Players who stay away for `saved_keep_days` (default 180) are forgotten.

Saved values are written every 2 seconds and when a player leaves, so a server crash loses at most the last 2 seconds. Private variables can be saved too; saving never sends them to apps.

While you build, the app's debug menu (Logic tab, server view) marks saved values as `saved var`, `saved player …` and `saved timer`; `wsd logic test` scripts can `restart` the room and expect `saved.<name>` ([Testing rules](#testing-rules-wsd-logic-test)). Whoever runs the server can look at, edit, export and reset saved data on the admin page or with `wsd data` ([hosting.md](hosting.md#looking-after-saved-data)).

**Canvases** named in `saved` keep their blocks the same way ([Canvases](#canvases)), and a space with canvases and rules keeps their slots in the store. **Prop sets** named in `saved` keep their items (each item's model and label) across restarts, and rooms of the space share them like saved room variables; a set can't share its name with a variable or timer then. **Timers** named in `saved` survive restarts too: they keep running on the wall clock, and one that ran out while the server was off fires as soon as the space opens a room. With several rooms of the space open, a saved timer fires in one of them only (the one open longest), so `timer.done` runs once.

A small farm, saved:

```json
{
  "format": "webspace-rules/1",
  "time_zone": "Asia/Singapore",
  "player_vars": { "coins": 50, "plots": {}, "last_day": -1 },
  "timers": ["grow"],
  "saved": ["coins", "plots", "last_day", "grow"],
  "rules": [
    { "when": "player.join", "if": "player.last_day != today()",
      "do": [ { "add_player": "coins", "by": 10 }, { "set_player": "last_day", "to": "today()" } ] },
    { "when": "pane.button", "pane": "plots", "button": "plant", "if": "not has(player.plots, event.value)",
      "do": [ { "put_player": "plots", "key": "event.value", "value": { "crop": "carrot", "ready": false } },
              { "start_timer": "grow", "key": "player.key + ':' + event.value", "seconds": 180 } ] }
  ]
}
```

## Procs

A proc is a named list of actions that rules (and other procs) run with `call`, so a step that several rules share is written once. Each proc lists its `args`; inside it, `arg.<name>` reads them (an argument left out of a call is `null`).

```json
"procs": {
  "pay": {"args": ["amount", "why"], "player": true, "do": [
    {"add_player": "coins", "by": "arg.amount"},
    {"toast": "+{{arg.amount}} coins for {{arg.why}}", "to": "player.id"}
  ]}
},
"rules": [
  {"when": "interact", "target": "egg_basket", "do": [{"call": "pay", "args": {"amount": 2, "why": "'eggs'"}}]}
]
```

A call runs the proc's actions right away, with the caller's event and current player. A proc that uses the current player (`player.*`, a player variable without `"who"`) says `"player": true`, and can then only be called where there is one: a player event or `each_player`. Procs may call procs, but not themselves (directly or round a loop), and at most 4 deep; the checks run when the file loads. A proc's actions count towards the actions a tick may run, and each proc may hold 32 actions like a rule.

## State machines

A machine is always in one of its states. `goto` runs the old state's `on_exit` actions, switches, runs the new state's `on_enter` actions, and then fires `state.exit` and `state.enter` for rules. When the room opens, each machine's initial `on_enter` actions run, then `room.start`. `on_enter` and `on_exit` have no current player; use `each_player` there.

## Limits

Logic is bounded so a mistake (or a hostile space) cannot slow the server.

| Limit | Value | Going over |
| --- | --- | --- |
| File size (logic.json, rules.json, each data file) | 256 KB | The file is refused |
| Rules | 500 | Refused |
| Actions in a rule | 32 (nested ones count) | Refused |
| Expression parts | 256 | Refused |
| Timers, machines, states per machine | 64, 16, 32 | Refused |
| Procs, arguments of a proc, calls deep | 64, 8, 4 | Refused |
| Data files | 8 (lists up to 4 096 items) | Refused |
| Actions per room per tick (50 ms) | 1 000, plus 100 for each person in the room | That room's logic pauses |
| Events caused by events (emit, var.changed, state changes) | 8 deep | That room's logic pauses |
| All variables of a room, player variables included | 64 KB | That room's logic pauses |
| Saved player variables of one player, saved room variables of a space | 8 KB, 256 KB | The action fails |
| Text | 1 KB | The action fails |
| List items | 256 | The action fails |
| Pane data | 32 keys, 8 KB | The action fails |
| Toasts and chat lines to everyone | 4 a second, bursts of 8 | Extra ones are dropped |
| Toasts to one player (`"to"`) | 2 a second, bursts of 4, for each player | Extra ones are dropped |
| NPCs, nav points, nav links | 32, 1 024, 8 192 | Refused |
| Prop sets, items of a set, items in all, models of a set | 16, 256, 1 024, 16 | Refused |
| A set model | 1 MB, 1 500 triangles | Refused by `wsd validate` |
| HUD stats | 6 listed, 3 shown at a time | Refused |
| `npc_say` text | 160 characters | The action fails |
| Canvases, cells of one, cells in all, palettes, colours of a palette | 32, 32 768, 131 072, 16, 63 | Refused |
| Blueprints, size of one | 64, 256 KB | Refused |
| Visible faces of a canvas | 6 000 | The edits that add faces are refused |
| Edits in a message, edit messages a second | 64, 30 (bursts of 120) for each player | Extra ones are refused and rolled back |
| Slots of a space, of a player, size of one | 4 096, 16, 8 KB | The action fails |

A paused room keeps its state and ignores input; other rooms and the server carry on. A bad `rules.json` turns logic off for that space (and `wsd validate` names every problem); the space itself still loads.

## In the app

The app downloads `logic.json` with the space (from the same origin as `space.json`, at most 256 KB) and draws the room's state:

- **Things** show, hide, move (eased over the move's time; an app that joins late lands where the move is now) and play the scene's animations, seeked to the room's clock.
- **Lights** switch, change colour and energy. A lamp that is on follows the scene (a `night_only` lamp still waits for dusk); off is dark.
- **Sounds** load in the background (at most 2 MB each, `.ogg`, `.wav` or `.mp3`) and play on four voices.
- **Toasts** show as a notice under the top bar with the space's name above them (the same words again count up on one card); **chat** lines appear in the chat marked with the space's name and a sparkle, so no person can pass for the space. At most three notices show at once; a new one sends the oldest away.
- **Portals** offered by rules show the portal card with "From <space>" and a Go button; the offer goes away by itself after 20 seconds.
- **Teleports** move the visitor to a spawn point.
- **Closed portals** dim their frame, hide their surface and particles, and say "This way is closed for now" instead of taking the visitor through.
- **Panes** show their documents filled in with the room's values; a tap opens one in a sheet where its buttons work, and a personal pane opens by itself ([panes.md](panes.md#in-the-app)).
- **Prop sets** load each model once through the asset cache and draw it once for all its items (a MultiMesh); an item the room changes swaps its model at once, and the 16 labelled items nearest the camera show their labels. Items whose model has a prompt are pressed like interactables: the prompt, the Interact key and button, or a tap on the item.
- **HUD stats** show as chips under the top bar; a number counts to its new value, and on phones a chip shows only its icon and number. Timer chips tick once a second, only while one shows.
- **Building** (0.4.0): a canvas the visitor may build on offers "Build" as its prompt; pressing opens the build view, where the camera turns round the canvas and the walking controls step aside ([building.md](building.md)).

**Interacting**: when an interactable is in `range`, its `prompt` shows near the bottom with the Interact key (E, or X on a gamepad; Settings > Controls can change it). With the mouse captured, a centre dot appears and the interactable nearest the middle of the view is the one pressed; a click presses it. On touch screens an Interact button with the prompt sits above Jump, and tapping the thing itself (its `nodes`) works too. The pressed thing dips at once; what happens next is the room's answer. If the room finds the visitor too far away (it checks with its own copy of their position), the app says "Move closer". Without a room the prompt says "Interactive parts need a connection" (or that logic is off on that server, or paused), and things stay as `logic.json` starts them.

**Debugging**: the debug menu's Logic page lists variables, player variables, machine states, timers and the last 50 events. On a wsd running on the same computer it shows the room's own view, private variables included (through `/admin/api/logic`, see [hosting.md](hosting.md#admin-page)); elsewhere paste the admin token, or it shows what the app was sent.

## Testing rules: `wsd logic test`

`wsd logic test DIR SCRIPT.json` plays a script against the space's rules with fake players and prints what changed after each step, private variables included. It exits with 1 when an expectation fails or a rule reports an error, so CI can run it.

```json
{
  "seed": 1,
  "steps": [
    { "join": "alice" },
    { "move": "alice", "to": [3, 1, 1] },
    { "interact": "button", "who": "alice" },
    { "press": "answers", "button": "choice", "value": "b", "who": "alice" },
    { "wait": 5.2 },
    { "expect": { "presses": 1, "state.game": "idle" } },
    { "expect": { "player.score": 100 }, "who": "alice" },
    { "leave": "alice" }
  ]
}
```

| Step | Does |
| --- | --- |
| `join`, `leave` | A fake player arrives or leaves (key `key-<name>`, so a rejoin keeps their variables) |
| `role` (+ `who`) | `{"join": "ada", "role": "owner"}` joins with a role; `{"role": "moderator", "who": "ada"}` grants one mid-visit (`"none"` takes it away), as `wsd.toml` or the app would |
| `move` + `to` | Moves a player (zones update) |
| `interact` + `who` (+ `index`) | Presses an interactable, an NPC, or item `index` of a prop set (refusals print, such as "too far away") |
| `press` + `button` (+ `value`) + `who` | Presses a pane button |
| `build` + `place` + `who` | `{"build": "bench1", "place": [[0, 0, 0, 1], [1, 0, 0, 2]], "who": "alice"}`: places `[x, y, z, colour]` cells (colour 0 erases) as the app would, then one tick so `canvas.changed` runs |
| `wait` | Advances the room clock in 50 ms ticks, firing timers (the wall clock moves with it) |
| `clock` | Moves only the wall clock (`now()`, `today()`, saved timers) by that many seconds: `{"clock": 86400}` is the next day. Before a `restart` it is time the server was off |
| `restart` | `{"restart": true}`: the server stops (everyone leaves, saved data is written) and starts again; players `join` again |
| `instance` | `{"instance": 2}`: later joins go to room instance 2 (opened when new); instances share saved room variables |
| `wait_arrive` (+ `max`) | `{"wait_arrive": "greeter"}`: advances the clock until that NPC's walk ends (fails after `max` seconds, default 60) |
| `expect` (+ `who`) | Each key is an expression, each value the JSON it must equal; `saved.coins` and `saved.alice.coins` read what the store holds (after writing) |
| `note` | Prints a line |

`seed` fixes `random`, `pick` and `shuffle`; `start` sets the wall clock (default `2026-01-01T09:00:00Z`); `tick_ms` changes the tick; `allow_errors` keeps rule errors from failing the run. `server/internal/logic/testdata/demo` is a complete example with its expected output.

Keep a space's scripts in `logic/tests/` (never served, like the rest of `logic/`): `python tools/build.py test logic` runs every `samples/*/logic/tests/*.json`, and CI runs them in the samples workflow (`build.py test samples`). The plaza's fountain button (`samples/plaza/logic/tests/fountain.json`) is a small example; the quiz's `samples/quiz/logic/tests/full_game.json` plays a whole game with three players, a dropped phone and a leaver.

## Keeping secrets until the right moment

A game that must not give its answers away (a quiz, a hidden object) keeps them where apps never see them, and the quiz sample shows how:

- Answers and anything worked out from them are `private` or `private_player_vars`: the right answer, each player's pick, the points it earns.
- Public variables change only when the secret is out: the quiz adds the points to the public `score` at the reveal.
- What one player may see goes to their **personal** pane, never to a public pane or variable: their own pick.
- A pane's `correct` stays `''` until the reveal; the rules then set it.

`server/internal/logic/quiz_test.go` checks this the way to copy for your own game: it plays every round and searches each message an app would get (split as the room splits them, and the whole state a joining app gets) for the answer, others' picks and private variable names.

## See also

- [panes.md](panes.md): 2D panes that show logic's values and send its button presses
- [npcs.md](npcs.md): characters that rules walk and voice
- [games.md](games.md): making a game space with prop sets, saved data, HUD stats and list panes
- [realtime.md](realtime.md#space-logic-protocol-v3): how a room sends logic's state to apps
- [compatibility.md](compatibility.md#logic-needs-a-matching-wsd): which wsd a space's logic needs
- [samples/quiz](../samples/quiz/README.md): a whole game written this way
- [schemas/](schemas/): JSON schemas for editor checking
