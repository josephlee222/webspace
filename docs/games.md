# Making a game space

A game space is a space whose [logic](logic.md) keeps score over days: plots to buy, crops that grow while you are away, coins that are still there tomorrow. This page puts the v0.3 game kit together (prop sets, saved data, HUD stats, list panes, the oldest app a space needs) into one small working game you can grow into your own.

**For:** space makers building a game that visitors come back to.

## The parts of a game

| What a visitor sees | What makes it | Where |
| --- | --- | --- |
| A field of plots, each with a sign, soil or a crop | A prop set: a few small models, many copies, each item showing one model or none | [logic.md](logic.md#prop-sets) |
| "Buy (20 coins)" when they walk up to a plot | The set's `prompts`: an item whose model has a prompt can be pressed | [logic.md](logic.md#prop-sets) |
| Their coins under the top bar, counting up after a sale | `hud` in logic.json | [logic.md](logic.md#hud-stats) |
| Their own list of plots, with a Harvest button on the ripe ones | A pane with `each`, `if` and `enabled` | [panes.md](panes.md#lists-and-conditions) |
| Coins, plots and crops still there tomorrow | `saved` in rules.json, timers and sets included | [logic.md](logic.md#saved-data) |
| A daily bonus | `today()` and a saved player variable | [logic.md](logic.md#expressions) |
| A shopkeeper to talk to | An NPC with a dialogue pane | [npcs.md](npcs.md) |
| "Update the app" instead of a broken game in an old app | `min_app` | [logic.md](logic.md#oldest-app) |

The rules run on the server; the app only draws what the room says and sends what the visitor pressed, so nobody can give themselves coins.

## A field of plots, step by step

This is a complete game: four plots for sale at 20 coins, planting, a crop that grows in a minute, harvesting for 5 coins, and 10 coins a day for coming back. `server/internal/logic/testdata/plots` holds these files, and `go test` plays them on every change, so they stay correct.

### 1. The plots (logic.json)

```json
{
  "format": "webspace-logic/1",
  "sets": {
    "plots": {
      "grid": { "at": [-3, 0, -6], "columns": 4, "rows": 1, "step": [2, 2] },
      "models": { "sign": "sets/plots/sign.glb", "soil": "sets/plots/soil.glb",
                  "sprout": "sets/plots/sprout.glb", "ripe": "sets/plots/ripe.glb" },
      "initial": "sign",
      "prompts": { "sign": "Buy (20 coins)", "soil": "Plant", "ripe": "Harvest" },
      "range": 1.5
    }
  },
  "panes": { "mine": { "document": "panes/mine.json" } },
  "hud": [{ "icon": "coins", "label": "coins", "value": "me.coins" }],
  "min_app": "0.3.0"
}
```

Every plot starts as a "For sale" sign. A sprout has no prompt, so a growing plot can't be pressed. In a voxel space the models are `.vox` files under `sets/plots/` and the build packs them ([voxel-spaces.md](voxel-spaces.md)); keep each under 1,500 triangles, as it is drawn once per plot.

### 2. Money and saving (rules.json)

```json
"vars": { "owner": {} },
"player_vars": { "coins": 50, "my_plots": [], "bonus_day": 0 },
"saved": ["owner", "coins", "my_plots", "bonus_day", "grow", "plots"],
"timers": ["grow"]
```

`owner` maps a plot's number to its owner's `player.key` (the same on every visit). Naming `plots` (the set) and `grow` (the timer) in `saved` keeps the field as it is and crops growing while the server restarts; without it every plot would go back to "For sale".

### 3. The rules

```json
{ "when": "player.join", "if": "player.bonus_day != today()",
  "do": [{ "add_player": "coins", "by": 10 }, { "set_player": "bonus_day", "to": "today()" },
         { "toast": "Daily bonus: 10 coins", "to": "player.id" }] },

{ "when": "interact", "target": "plots",
  "if": "set_model('plots', event.index) == 'soil' and get(owner, text(event.index)) == player.key",
  "do": [{ "set_item": "plots", "index": "event.index", "model": "'sprout'" },
         { "start_timer": "grow", "key": "text(event.index)", "seconds": 60 }] },

{ "when": "interact", "target": "plots",
  "if": "set_model('plots', event.index) == 'ripe' and get(owner, text(event.index)) == player.key",
  "do": [{ "add_player": "coins", "by": 5 }, { "set_item": "plots", "index": "event.index", "model": "'soil'" }] },

{ "when": "interact", "target": "plots", "if": "set_model('plots', event.index) == 'sign'",
  "do": [{ "if": "player.coins >= 20",
           "then": [{ "add_player": "coins", "by": -20 }, { "push_player": "my_plots", "value": "event.index" },
                    { "put": "owner", "key": "text(event.index)", "value": "player.key" },
                    { "set_item": "plots", "index": "event.index", "model": "'soil'", "label": "{{player.name}}'s plot" },
                    { "show_pane": "mine", "to": "player.id" }],
           "else": [{ "toast": "You need 20 coins", "to": "player.id" }] }] },

{ "when": "timer.done", "timer": "grow",
  "do": [{ "set_item": "plots", "index": "number(event.key)", "model": "'ripe'" }] }
```

- **One timer, many crops.** `grow` is keyed by the plot's number, so every plot grows on its own clock and `timer.done` says which (`event.key`).
- **Order matters.** All the rules for one event run in order, and each sees what the ones before it changed. Buying turns a sign into soil, so the planting rule comes *before* the buying rule; the other way round, one press would buy and plant at once. When rules could chain like this, order them so none sets up the next, or use one rule with `if` / `else` inside.
- **Check ownership in the rule.** Anyone in range can press any plot; the `owner` check is what makes a plot yours.

### 4. The visitor's own list (a personal pane)

```json
{
  "format": "webspace-pane/1",
  "title": "Your plots",
  "blocks": [
    { "text": "No plots yet: press a For sale sign", "if": "!me.my_plots" },
    { "each": "me.my_plots", "as": "plot", "blocks": [{ "badge": "Plot {{plot}}" }] }
  ]
}
```

Buying shows it to the buyer alone (`"to": "player.id"`). For a richer list, have the rules keep a list of objects (`{"index": 3, "crop": "carrot", "ready": true}`) and bind `{{plot.crop}}`, with `"enabled": "plot.ready"` on a Harvest button.

### 5. Test it

`wsd logic test` plays a script against the rules: players join, walk up, press plots by index, wait for crops, and the server restarts.

```json
{ "steps": [
  { "join": "ada" },
  { "move": "ada", "to": [-1, 0, -6] },
  { "interact": "plots", "index": 1, "who": "ada" },
  { "expect": { "player.coins": 40, "set_model('plots', 1)": "soil" }, "who": "ada" },
  { "interact": "plots", "index": 1, "who": "ada" },
  { "wait": 60.1 },
  { "expect": { "set_model('plots', 1)": "ripe" } },
  { "restart": true },
  { "join": "ada" },
  { "expect": { "set_model('plots', 1)": "ripe", "player.coins": 40 }, "who": "ada" }
] }
```

Keep scripts in the space's `logic/tests/`; `python tools/build.py test logic` runs them all ([logic.md](logic.md#testing-rules-wsd-logic-test)).

## A building game

Canvases ([logic.md](logic.md#canvases)) are boxes of small blocks visitors build in; with rules round them they make a building game: copy a model against the clock, build freely and keep it, or vote on the best build.

1. **The canvas.** In a voxel space, list it under `canvases` in `voxspace.json` (or `self.canvas(...)` in a generator): where it stands, its size in cells, the cell size and its colours. Start with `"builders": "nobody"` when rules decide who builds, and keep canvases apart (`wsd validate` refuses boxes that overlap).
2. **The model to copy.** Draw it in MagicaVoxel with the canvas's colours and save it as `blueprints/hut.vox`. The build draws `blueprints/thumbs/hut.png`, so a pane can show the picture beside the bench (`{"image": "blueprints/thumbs/hut.png"}`), and `{"canvas_ghost": "bench", "blueprint": "'blueprints/hut.vox'"}` shows it as an outline to build into.
3. **A round.** On a pane button: `canvas_clear`, `canvas_allow` to `[player.id]`, `canvas_owner`, `canvas_ghost`, and `start_timer`. On `timer.done`: `canvas_allow` back to `"nobody"`, then score with `canvas_match('bench', 'blueprints/hut.vox')` (`percent`, `correct`, `missing`, `extra`) and keep the best score in a saved variable.
4. **Keeping builds.** `{"canvas_store": "bench", "slot": "'free:' + player.key", "player": true}` keeps a visitor's build (up to 16 each, forgotten with the player), and `canvas_load` brings it back on their next visit.
5. **Looking after it.** Visitors build what they like, so give moderators a way to clear one: a pane button whose rule checks `player.role != 'none'`, plus the admin page's **Builds** tab, which draws every live canvas and saved build and clears or deletes them ([hosting.md](hosting.md#admin-page)).
6. **Test it.** A `wsd logic test` script places blocks with the `build` step and checks the score with `expect`; the `role` step tries the moderator button. Then play it with bots: a bots script's `build` step builds on the canvases, and `loadbot -play` reports the traffic ([server/cmd/loadbot/README.md](../server/cmd/loadbot/README.md#bots-scripts)).

The debug space's build station (`samples/debug`, `logic/tests/build.json`) has every piece on one bench; the Build Yard below is a whole game.

## Making it feel good

- **Answer every press.** A sale should change something the visitor sees at once: the plot's model, its label, the coin chip counting down. A refusal gets a toast that says what to do ("You need 20 coins"), not silence.
- **Keep numbers few.** Three HUD chips show at a time (a space may list six, each with an `if`, so a chip like "93% match" shows only while it matters), and on phones they show only an icon and a number: pick the ones a visitor checks every minute (coins, what they carry), and put the rest in a pane.
- **Let time work while they are away.** Saved timers keep running on the wall clock; a crop planted before bed is ripe in the morning. `player.join`'s `event.away` says how long they were gone.
- **Make the first minute easy.** A starting gift (`"coins": 50`), one cheap thing to buy, and an NPC who says where to go.
- **Plan for crowds.** A set item changes for everyone, so a busy field of 24 plots is 24 small updates, not 24 things; keep timers keyed rather than one per player variable. Send feedback as toasts `"to": "player.id"`: each player has their own budget for those (2 a second), while toasts and chat lines to everyone share the room's 4 a second ([logic.md](logic.md#limits)).
- **Play it with bots.** A bots script (`logic/bots.json`, `webspace-bots/1`) walks bots to places, presses plots and pane buttons and waits; `loadbot -play` runs it with as many bots as you like and reports the traffic and server load ([server/cmd/loadbot/README.md](../server/cmd/loadbot/README.md#bots-scripts)).

## The farm sample

[`samples/farm`](../samples/farm/README.md) is the whole game this page sketches, ready to copy: six fields of four plots that farmers claim while they visit (their crops come back on whichever field they claim), four crops at three stages, Mabel the shopkeeper NPC, a daily bonus, a Top farmers board and two HUD chips. Its rules are written by a short Python file from two data files (`logic/crops.json`, `logic/farm.json`), so changing a price or adding a crop needs no rule editing. Since 0.3.1 a field waits three minutes for a farmer who left (`keep_field_seconds`), Mabel sells seeds by the handful with a pane stepper, a plot sheet can plant every empty plot at once, the board ranks coins earned from sales, and farmers who stay past midnight get the next day's bonus there and then. Since 0.4.0 a held field shows it on its sign, and the rules use procs (`call`) for the field logic. It comes with eleven `wsd logic test` scripts (crops coming back after a restart, all fields taken, a field kept while away, the shop) and the bots script CI plays with 50 bots for five minutes.

## The Build Yard sample

[`samples/yard`](../samples/yard/README.md), through the plaza's west arch, is the building game this page sketches, whole: six workbenches that visitors claim at their signs (held three minutes for a builder who drops out), twelve of Rivet's blueprints in three tiers that open with stars (one for **Done** at 90 %, two for 100 %, three within par), a free build saved with each builder that comes back on any bench, and a build-off: up to eight builders get a theme and six minutes on the arena's benches, then everyone in the arena rates each build in turn, and the winner's build goes into the Hall of eight plinths. Votes and who built what stay on the server until the results (a Go test checks every message). Rivet the foreman greets newcomers and walks them to a free bench. The numbers live in `logic/yard.json`, the blueprints in `blueprints.py` and the themes in `logic/themes.json`; it comes with seven `wsd logic test` scripts and a bots script CI plays with 50 bots.

## Older apps

Apps before v0.3 don't draw prop sets, HUD stats, NPCs or `each` blocks. With `"min_app": "0.3.0"` wsd turns them away at the door with "this space needs app 0.3.0 or newer: please update the app", instead of letting them into a field they can't see. The space still opens for them to look around. A 0.2 app doesn't know this reason, so it shows its "You were removed" card with that message under Details; 0.3 apps show an "Update to join" card. Leave `min_app` out for a space that still works without the new parts ([compatibility.md](compatibility.md)).

## Games with rounds

A quick game with teams, a clock and a winner needs none of this by hand: give the space a `game` and a few pieces ([game-rules.md](game-rules.md)). It mixes with everything on this page.

## See also

- [game-rules.md](game-rules.md): rounds, teams, points and lives without writing rules
- [logic.md](logic.md): every event, expression, action and limit
- [panes.md](panes.md): documents, bindings, lists and conditions
- [npcs.md](npcs.md): shopkeepers, guides and animals
- [samples/farm/README.md](../samples/farm/README.md): the farm game, file by file
- [samples/yard/README.md](../samples/yard/README.md): the Build Yard, file by file
- [voxel-spaces.md](voxel-spaces.md): making the models of a prop set from `.vox` files
