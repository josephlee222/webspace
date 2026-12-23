# Pieces

A piece is something you place in a voxel space that is not plain cubes: a spawn point, a portal, a sign, a lamp, a door with a button, an NPC, or a whole little game such as a coin hunt. You give it a place and a few settings, and the build turns it into everything it needs: models, zones, panes, logic and rules. The source keeps only the piece and its settings, so you can move it or change a setting later and build again.

**For:** space makers writing sources by hand, and contributors adding pieces to the library or the editor.

Pieces are what the app's space editor places (0.4.0). You can also write them by hand in `voxspace.json`. Pieces need `voxspace.json` version 9.

```json
"pieces": [
  { "kind": "spawn", "name": "gate", "position": [0, 0, 12], "yaw": 180, "settings": { "title": "Front gate" } },
  { "kind": "door", "name": "shed", "position": [8, 0, -2], "yaw": 270, "settings": { "open_for": 10 } },
  { "kind": "button", "name": "bell", "position": [4, 0, -2],
    "settings": { "prompt": "Ring", "press": [
      { "do": "sound", "sound": "chime" },
      { "do": "open_door", "door": "shed" } ] } },
  { "kind": "coin_hunt", "name": "hunt", "position": [14, 0, 0], "yaw": 270,
    "settings": { "coins": [[12, 0, 4], [12.5, 1.25, -4], [16, 0, 8]] } }
]
```

| Field | Meaning |
| --- | --- |
| `kind` | A piece from the library (below) |
| `name` | Letters, digits and `_`, starting with a letter, at most 16 long, different for every piece. Everything the piece makes starts with it (`hunt_score`, `shed_col`), so two coin hunts never get in each other's way |
| `position` | Where the piece stands, in metres |
| `yaw` | Degrees, -360 to 360 (default 0). Doors, signs, boards and pads face +Z after the turn, like portals. A build bench turns only in quarter turns |
| `settings` | The piece's settings; any you leave out take their defaults. A setting the piece does not have is refused |

Places that pieces ask for (coins, checkpoints, a race's finish, where an NPC walks visitors) are positions in the space, not offsets from the piece.

## The library

| Kind | Category | What it becomes | Settings |
| --- | --- | --- | --- |
| `spawn` | Arrive and leave | A spawn point; the first in the file is where everyone starts unless `manifest.spawn` names another | `title` |
| `portal` | Arrive and leave | A portal with a style ([portals.md](portals.md)) | `address` (`../gallery`, `#stage` or a full address), `title`, `frame`, `surface`, `colour` |
| `sign_board` | Signs | A board with up to 3 short lines, on posts or a wall | `text`, `colour`, `size` (small, medium, large), `mount` (post, wall) |
| `block_letters` | Signs | Words of cubes, 5 cubes high, standing or lying flat | `text` (A to Z, 0 to 9, spaces), `colour`, `size` (cubes of 0.125, 0.25 or 0.5 m), `style` |
| `notice_board` | Signs | A board with a title and paragraphs that opens as visitors walk up | `title`, `text`, `focus` (metres; 0 opens it only on a tap) |
| `picture` | Signs | A photo or drawing in a frame, hung on a wall ([voxel-spaces.md](voxel-spaces.md), `pictures[]`); stand it at the wall's foot, facing the room | `image` (`pictures/<name>.jpg` or `.png` in the space's folder, or a built-in one such as `builtin:hills`), `caption`, `size` (metres of its longer side), `height` (metres from the floor to its bottom edge), `frame` (wood, black, white, gold, none), `lit` |
| `lamp` | Light and sound | A lamp post with a real light | `colour`, `brightness`, `range`, `night_only`, `flicker`, `on` |
| `neon_sign` | Light and sound | Glowing block letters that light the wall behind them | `text`, `colour`, `anim` (still, pulse, blink, flicker, scroll), `on` |
| `sound_spot` | Light and sound | A zone that plays a sound to each visitor who walks in | `sound`, `volume`, `radius` |
| `npc` | People | A character who says their lines, greets newcomers, wanders and can walk visitors somewhere ([npcs.md](npcs.md)) | `title`, `look` (`builtin:<id>`), `lines`, `order` (in order, random), `greets`, `wander` (metres; 0 stands still), `lead_to` (a place, or none) |
| `button` | Interactive | Something to press, with When/Then lines | `prompt`, `colour`, `press`, `timer_ends` |
| `door` | Interactive | A door with its own collider that buttons and pads open and close | `colour`, `starts` (closed, open), `open_for` (seconds; 0 stays open), `style` (slide, vanish) |
| `pad` | Interactive | A plate on the floor, with When/Then lines | `colour`, `step_on`, `step_off`, `timer_ends` |
| `teleport_pad` | Interactive | A plate that takes visitors to a spawn point | `to`, `colour` |
| `coin_hunt` | Games | Coins to find (a prop set), a saved coin count with a HUD chip, a board of the best finders | `coins` (places), `respawn` (seconds; 0 never), `colour`, `board` |
| `race` | Games | A start, checkpoints in order, a finish, the best time and your best on a board | `checkpoints` (places), `finish` (a place), `board` |
| `field_of_plots` | Games | Plots to plant, grow and harvest for coins | `rows`, `columns`, `crop` (carrot, wheat, pumpkin, berry), `start_coins` |
| `quiz_board` | Games | A board that asks everyone near it your questions, with points for right answers | `title`, `questions` (`{"q", "answers", "correct"}`, 2 to 4 answers, `correct` counts from 0), `seconds`, `size` |
| `scoreboard` | Games | A board of the best players of a game piece | `game` (a coin hunt, race, field or quiz), `rows`, `title` |
| `team_start` | Games | A pad in a team's colour where its players start | `team` (any, team1 to team4) |
| `zone` | Games | An area on the ground that knows who is inside, for a game's rules | `shape` (ring, box), `width`, `depth`, `height`, `colour`, `shown` |
| `pickup` | Games | Things to run into (a prop set) that give points, a life or a counter; needs a game | `gives`, `amount`, `counter`, `respawn` (seconds; 0 next round), `look` (coin, heart, star, gem, key), `colour`, `more` (places) |
| `hazard` | Games | Lava, spikes, water or a hidden area that sends people back or takes a life | `look`, `width` and `depth` (up to 40 m; the big ones are made of bigger cubes), `height`, `does` (send back, take a life, nothing) |
| `checkpoint` | Games | A flag; hazards send people back to the last one they reached | `colour` |
| `round_board` | Games | The clock, the scores and the last winners; needs a game | `rows`, `size` |
| `build_bench` | Games | A canvas visitors build on together ([logic.md](logic.md#canvases)) | `size` (blocks a side), `cube` (tiny, small, medium), `builders` (everyone, nobody), `keep` |

Game pieces keep each player's score in a saved player variable named `<piece>_score`, which a scoreboard ranks and a When/Then line can add to. Games with teams, rounds and winners are in [game-rules.md](game-rules.md).

## When / Then

Buttons and pads take short lists instead of rules: when something happens (pressed, stepped on, stepped off, the piece's timer ends), up to 6 lines run in order.

```json
"press": [
  { "do": "sound", "sound": "chime" },
  { "do": "toast", "text": "Ding, {{player.name}}!" },
  { "do": "open_door", "door": "shed" },
  { "do": "start_timer", "seconds": 4 }
],
"timer_ends": [ { "do": "close_door", "door": "shed" } ]
```

| `do` | Fields | Does |
| --- | --- | --- |
| `open_door`, `close_door` | `door` | Opens or closes a door piece |
| `show`, `hide` | `piece` | Shows or hides a sign, a picture, block letters, a notice board or a lamp |
| `light_on`, `light_off` | `piece` | Switches a lamp or a neon sign |
| `sound` | `sound` | Plays a built-in sound to the visitor (or everyone, when the timer ends) |
| `toast` | `text` (a template, up to 80 characters) | A short notice |
| `teleport` | `spawn` | Takes the visitor to a spawn point (not when the timer ends: nobody is there) |
| `start_timer`, `stop_timer` | `seconds` | The piece's own timer; `timer_ends` runs when it ends |
| `add_score` | `game`, `by` | Adds points to the visitor's score in a game piece |
| `emit` | `event` | Fires an `emit` event your own rules can answer |

Lines may have conditions (0.5.0): `"press": {"if": [{"is": "door_open", "door": "shed", "not": true}], "then": [...]}` runs the lines only when every one of up to 3 If lines holds. The If lines, and more Then lines for points, lives and rounds, are in [game-rules.md](game-rules.md#rules).

The built-in sounds are `chime`, `click`, `coin`, `door`, `fanfare`, `tune` and `whoosh` (made by `tools/gltfgen/piece_sounds.py`).

The built-in pictures are `aurora`, `balloons`, `blocks`, `city`, `flower`, `hills`, `sunset` and `waves` (drawn by `tools/gltfgen/pictures.py`).

## Your own rules beside the pieces

The build writes the pieces' rules to `logic/pieces.json`. When the space has no `logic/rules.json`, the build writes one that includes them:

```json
{ "format": "webspace-rules/1", "include": ["pieces.json"] }
```

To add rules of your own, keep that `include` in your `logic/rules.json` and write your rules after it. The included rules run first, so yours can answer the pieces' events: an `emit` line, or `zone.enter` on a pad's zone. A space whose `rules.json` leaves out `"pieces.json"` does not build, because its pieces would never work ([logic.md](logic.md#logicrulesjson)).

## What the build writes

| File | From |
| --- | --- |
| `scene.glb` | Generated models, colliders, lights, spawn points and portals, with the rest of the space |
| `logic.json` | The pieces' zones, interactables, NPCs, sets, canvases, panes, sounds, HUD stats and `min_app` |
| `logic/pieces.json` | The pieces' rules (and `logic/rules.json` when there is none) |
| `logic/<piece>_questions.json` | A quiz's questions, which wsd never serves |
| `panes/pieces/<piece>.json` | Boards' pane documents |
| `sounds/pieces/<sound>.wav` | The built-in sounds the space uses |

Generated models are never written to the folder: the build makes them every time.

**Oldest app.** A space's `min_app` becomes the newest one its pieces need, so older apps are turned away only when a piece truly needs a newer app: a build bench or a neon sign needs 0.4.0, a coin hunt, race, field or quiz 0.3.0, a game or one of its pieces 0.5.0, and the rest open in any app. A `logic.min_app` you set yourself is never lowered.

## Writing a new piece

A piece is a `webspace-piece/1` file in `server/internal/pieces/library/<kind>.json` ([schemas/piece.schema.json](schemas/piece.schema.json)). The library is part of wsd, and `build.py` copies it into the app when it imports or exports it, so a new piece that uses only the parameter types and operators below needs no new code.

```json
{
  "format": "webspace-piece/1",
  "kind": "lantern",
  "title": "Lantern",
  "category": "light_sound",
  "summary": "A hanging lantern",
  "answers": ["on", "off"],
  "params": [ { "name": "colour", "type": "colour", "title": "Colour", "default": "#ffb050" } ],
  "example": { "name": "lantern1", "position": [2, 0, 2] },
  "build": {
    "props": [ { "name": "${name}", "$model": { "voxel": 0.125, "colours": ["${colour}"], "materials": { "glow": [1] },
                 "boxes": [[[-1, 14, -1], [1, 17, 1], 1]] }, "position": { "$at": [0, 0, 0] }, "yaw": { "$yaw": 0 } } ],
    "logic": { "things": { "${name}": { "nodes": ["${name}"] } } },
    "rules": { "rules": [ { "when": "emit", "name": "${name}_off", "do": [ { "hide": "${name}" } ] },
                          { "when": "emit", "name": "${name}_on", "do": [ { "show": "${name}" } ] } ] }
  }
}
```

| Field | Meaning |
| --- | --- |
| `kind`, `title`, `category`, `summary` | The file's name; how the editor's library lists it (`arrive`, `signs`, `light_sound`, `people`, `interactive`, `games`) |
| `icon` | Its icon in the editor, from `client/ui/icons`; the category's without one |
| `min_app` | The oldest app the piece works in |
| `yaw_step` | `90`: the piece turns only in quarter turns |
| `hangs` | It hangs on walls: the editor puts it flat against the wall that was tapped or dragged over. Names the number setting that says how high it hangs, or `""` when the piece itself is up there |
| `answers` | The events other pieces' When/Then lines may send it: a `show` line sends `<name>_show`, so a piece that answers `show` has a rule `{"when": "emit", "name": "${name}_show", ...}` |
| `events` | What can happen at it, for a game's When lines: `{"enter": {"when": "zone.enter", "zone": "${name}"}}` |
| `uses` | Shared parts it needs once however many pieces ask (`library/shared/<name>.json`): `back`, the way back to a start or a checkpoint |
| `game` | `true`: only for a space with a `game` |
| `params` | What the inspector shows: `name`, `type`, `title`, `default`, `help`, and per type `min`, `max`, `max_length`, `choices`, `kinds`, `answers` or `event` (which pieces a `piece` may name), `min_items`, `max_items`, `player` (steps: there is a visitor), `charset` (`font`: block letters), `optional` (may be left empty) and `none` (what the editor calls that) |
| `values` | Values worked out from the settings, such as a crop's price: `{"price": {"$lookup": "crop", "in": {"carrot": 5, "wheat": 3}}}` |
| `example` | A position, yaw, settings and `with` (other pieces it needs): its expected expansion and the piece's logic test build it |
| `build` | What the piece becomes: the source lists (`spawns`, `portals`, `lights`, `colliders`, `props`, `pictures`, `zones`, `interactables`, `panes`, `npcs`, `sets`, `canvases`), `logic` (`things`, `lights`, `panes`, `sounds`, `portals`, `palettes`, `hud`), `nav`, `rules` (the sections of a rules file) and `files` (path: JSON, or `{"$library": "sounds/x.wav"}`) |

Parameter types: `text`, `name`, `address`, `number`, `int`, `bool`, `colour`, `choice`, `point` (a place, or `null` for none when the default is `null`), `points`, `spawn`, `piece`, `avatar`, `sound`, `steps`, `lines`, `questions`, `who`, `team`, `counter` (for a game), `picture` (a built-in picture or a file of the space).

**Substitution.** A string that is exactly `${setting}` becomes the setting's value (a number stays a number, a list a list); inside longer text it is written as text (`"${name}_door"`). The piece's `name`, `kind`, `x`, `y`, `z`, `yaw` and `position` are always there, and so are `in_game`, `teams` (names), `team_colours` (four colours, the defaults without teams) and `home` (the spawn point everyone starts at); `${coins.count}` is a list's length and `${cp.0}` an item. Keys are substituted too.

| Operator | Gives |
| --- | --- |
| `{"$at": [dx, dy, dz]}` | A position: the offset turned by the piece's yaw, from its position; with `"from": "${place}"`, from that place, unturned |
| `{"$dir": [dx, dy, dz]}` | The offset turned by the piece's yaw (a `move` target) |
| `{"$box": [[lo], [hi]]}` | A zone box (`lo`, `hi`) round the piece, turned; or round `"from"` |
| `{"$yaw": d}` | The piece's yaw plus `d`, from 0 to 360 |
| `{"$sum": [a, b]}`, `{"$mul": [a, b]}` | Arithmetic on numbers and settings |
| `{"$max": [a, b]}` | The largest of them |
| `{"$round": x}` | The nearest whole number, for sizes in cubes |
| `{"$if": "setting", "then": x, "else": y}` | `x` when the setting is set (true, not 0, not empty), else `y`; `"is"` or `"not"` compare it with a value. Without `else` the item or key is left out |
| `{"$lookup": "setting", "in": {...}}` | The table's entry for the setting's value |
| `{"$each": "list", "as": "cp", "do": x}` | In a list: `x` once per item, with `${cp}`, `${i}` (from 0) and `${n}` (from 1) |
| `{"$steps": "press"}` | In a list of actions: the When/Then lines of a `steps` setting, each from the library's `steps.json` |
| `"$model": {...}` | In an object (a prop or a set model): a generated model, `voxel` (0.0625 to 1 m), `colours`, `materials`, `boxes` (`[[x, y, z], [x, y, z], colour]` in cubes, the high corner left out), `tiles` (`lo`, `hi`, `every` `[x, z]` and `boxes`: as many whole tiles as fit, or with `clip` cut off at the edge), `rings` (`at`, `outer`, `inner`, `height`, `colour`) and `letters` (`text`, `colour`, `at`, `depth`, `plane`: `up` or `flat`); it adds `file`, `voxel` and `bounds` |

Prefix every name the piece makes with `${name}`, keep sounds under `sounds/pieces/`, pane documents under `panes/pieces/`, and data files as `logic/${name}_<what>.json`.

**Checking a new piece.** Add a `wsd logic test` script as `server/internal/pieces/testdata/logic/<kind>.json`, played against the example ([logic.md](logic.md#testing-rules-wsd-logic-test)), then run:

```sh
cd server
go test ./internal/pieces -update   # writes what the example expands to: testdata/expected/<kind>.json, for review
go test ./internal/pieces ./internal/voxbuild   # the template matches its schema, the example builds, the logic tests pass
```

Only wsd expands pieces (`server/internal/pieces`). The app's editor draws its own previews from the same templates (`client/creator/creator_piece_build.gd`).

## See also

- [voxel-spaces.md](voxel-spaces.md): the rest of `voxspace.json`
- [logic.md](logic.md): what the pieces' rules can do, and `include`
- [game-rules.md](game-rules.md): rounds, teams and When / If / Then rules
- [games.md](games.md): game spaces by hand
