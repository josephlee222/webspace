# NPCs

NPCs are characters that a space's rules walk around, turn, wave and voice (v0.3). They are part of [space logic](logic.md): `logic.json` places them, rules in `logic/rules.json` tell them what to do, and the room works out where they go. Apps play what the room decided, so every visitor sees the same NPC in the same place.

**For:** space makers adding characters (a greeter, a shopkeeper, animals), and contributors to the NPC engine.

```json
{
  "format": "webspace-logic/1",
  "npcs": {
    "greeter": { "name": "Pip", "avatar": "builtin:bo", "at": [2, 0, 12], "yaw": 180,
                 "prompt": "Talk", "notice": 4, "look_at_players": true },
    "hen": { "model": "models/hen.glb", "at": [6, 0, 6], "speed": 1 }
  },
  "nav": "logic/nav.json"
}
```

| Field | Meaning |
| --- | --- |
| key | The NPC's logic name: rules, `target` and `npc_at()` use it. It may not also be an interactable's name |
| `name` | Shown over its head (up to 32 characters); default: the key for a person, nothing for a creature (a `model` without a `name` has no name tag) |
| `avatar` | A person: `builtin:<id>` (an avatar the app ships), or a `.vrm` or `.glb` file of the space. `wsd validate` checks a file against the shared-avatar budget |
| `model` | A creature instead: a `.glb` of the space with `idle` and `walk` animations |
| `at`, `yaw` | Where it starts, in metres, and which way it faces (degrees; 0 looks towards -Z) |
| `speed` | Walking speed, metres a second (default 1.4, at most 6) |
| `visible` | Default true; rules show and hide it |
| `prompt`, `range` | Makes it something to talk to: the prompt shows within `range` (default 2.5 m) of where the NPC stands now, and a press fires `interact` with `target` set to its key |
| `notice` | Fires `npc.near` when a visitor comes this close (metres, at most 20) and `npc.far` once they are 1 m farther away; 0 or left out means never |
| `look_at_players` | The app turns its head to the nearest visitor within 4 m |

At most 32 NPCs a space.

## Rules

| Action | Example | Does |
| --- | --- | --- |
| `npc_go` | `{"npc_go": "greeter", "to": [0, 0, -14], "speed": 2}` | Walks there along the nav graph; `npc.arrived` fires at the end |
| `npc_lead` | `{"npc_lead": "greeter", "to": [0, 0, -14], "who": "event.who"}` | Walks there with a visitor: it waits when they fall more than 6 m behind (and are no nearer the end), and walks on once they are within 3 m. `npc.arrived` carries `event.who` |
| `npc_follow` | `{"npc_follow": "hen", "who": "event.who", "gap": 2}` | Follows a visitor, stopping `gap` metres short (default 1.5), until `npc_stop` or they leave |
| `npc_wander` | `{"npc_wander": "hen", "radius": 5}` | Strolls around where it is now (radius default 4 m, at most 30), resting 2 to 6 s between walks |
| `npc_stop` | `{"npc_stop": "hen"}` | Stops where it is (no `npc.arrived`) |
| `npc_face` | `{"npc_face": "greeter", "who": "event.who"}` | Turns to a visitor, a point (`to`) or a heading (`yaw`): give one of them |
| `npc_gesture` | `{"npc_gesture": "greeter", "name": "wave"}` | Plays `wave`, `sit`, `clap` or `cheer` (the visitors' own emotes) |
| `npc_say` | `{"npc_say": "greeter", "text": "Hello, {{player.name}}!"}` | A speech bubble and a chat line (a template, up to 160 characters) |
| `npc_show`, `npc_hide` | `{"npc_hide": "hen"}` | Shows or hides it; a hidden NPC stops and cannot be talked to |
| `npc_teleport` | `{"npc_teleport": "hen", "to": [6, 0, 6], "yaw": 90}` | Puts it somewhere at once |
| `npc_avatar` | `{"npc_avatar": "greeter", "avatar": "builtin:cy"}` | Changes a person NPC's avatar |

| Event | Filters | Fields |
| --- | --- | --- |
| `npc.arrived` | `npc` | `npc`, and `who` after `npc_lead` |
| `npc.near`, `npc.far` | `npc` | `npc`, `who` |
| `interact` | `target` (the NPC's key) | `who`, `target` |

`npc_at('greeter')` is where an NPC is now, `[x, y, z]` to the centimetre, so a rule can check it: `"if": "npc_at('hen')[2] > 10"`.

A plaza greeter:

```json
{ "when": "npc.near", "npc": "greeter", "do": [
    { "npc_face": "greeter", "who": "event.who" },
    { "npc_gesture": "greeter", "name": "wave" },
    { "npc_say": "greeter", "text": "Hi {{player.name}}! Want me to show you the gallery?" } ] },
{ "when": "interact", "target": "greeter", "do": [
    { "npc_lead": "greeter", "to": [0, 0, -14], "who": "event.who" } ] },
{ "when": "npc.arrived", "npc": "greeter", "do": [
    { "npc_say": "greeter", "text": "Here it is. Enjoy!" },
    { "npc_go": "greeter", "to": [2, 0, 12] } ] }
```

## Walking

- **Routes**: the room finds the way over the nav graph (A*, pulled tight where two points link directly) and sends it once as a route: its points, the room time it started and the speed. Apps play it on the room clock, so an NPC costs nothing per tick on the network. A way longer than 64 points is walked in parts.
- **Polite stop**: the room checks every NPC 10 times a second. When a visitor stands within 0.6 m ahead on its route (at about the same height), it stops and waits, and walks on once they step aside. The visitor it leads never counts.
- **Without a graph** an NPC walks in straight lines, which suits an open field.
- **Turning**: apps ease each turn and match the feet to the speed.

## Nav

`nav` in `logic.json` is the graph NPCs walk on: points in metres and the links between them (each walkable both ways in a straight line).

```json
{ "points": [[0, 0, 0], [0, 0, 8], [8, 0, 8]], "links": [[0, 1], [1, 2]] }
```

Give it inline, or (better) as a file in `logic/`, such as `"nav": "logic/nav.json"`: wsd keeps `logic/` to itself, so apps never download it. At most 1,024 points and 8,192 links. Positions off the graph start and end at the nearest point (height counts double, so the floor you stand on wins over the one above).

Voxel spaces and generators make it for you: `"nav": "auto"` in `voxspace.json` (or `scene.nav = "auto"` in a generator) writes `logic/nav.json` on every build from the scene's colliders (`server/internal/voxbuild/nav.go`):

- Floors are the tops of colliders with 1.8 m of room above them, at least 0.3 m from a wall. Floors join where the step between them is at most 0.35 m, like an avatar's, so stairs work and benches do not.
- Only floors that a spawn point or an NPC stands on (or can walk to) get points: no roofs, wall tops or tables.
- The points are the corners that ways bend round, plus a 4 m lattice (wider on big spaces) to start and end from. Points link where the straight line between them is walkable.

Check what it made with `wsd validate` (it says how many points) or by reading `logic/nav.json`. Give a graph by hand where the automatic one is wrong, such as a bridge with no colliders under its rails.

## In the app

- **Avatars**: a person NPC wears its `avatar` like a visitor (the same models, animations and level of detail); a creature plays its model's `idle` and `walk` clips (names are matched without case), faster or slower with its speed. Models of the space come through the asset cache once per file, however many NPCs wear one. NPCs farther than 40 m away are not drawn; a built-in avatar shows its far copy from 30 m, as on visitors ([avatars.md](avatars.md#the-built-in-avatars)).
- **Making a model**: the voxel character kit (`tools/gltfgen/voxchar.py`) builds people from a look (`person()`, written with `write_vrm`) and creatures from your own `Sculpt` with node clips (`write_creature`); `samples/farm/mabel.py` and `samples/farm/hen.py` are examples.
- **Walking**: each frame the app works out where the NPC is on its route from the room clock (`NpcRoute`, the same sums as the room's), eases its turns and blends its feet from idle to walk and run with the speed. A jump of more than 3 m (`npc_teleport`) snaps there.
- **Name tag**: one card with the NPC's `name` and under it a robot mark with "NPC · " and its `prompt` (what pressing does), so no visitor can pass for one.
- **Looking**: with `look_at_players`, its head turns (at most 60 degrees) to the nearest visitor within 4 m. Only the app does this; nothing goes over the network.
- **Speech**: `npc_say` shows in a bubble over its head for 4 seconds (3 lines at most; longer text is cut with "…"; it stays readable near and far and fades past 20 m) and as a chat line with the robot mark. Settings > Display > Chat > "NPC lines in chat" turns the chat lines off; the bubbles stay. Lines said before you arrived are not shown.
- **Talking**: an NPC with a `prompt` is one more thing for the Interact button and taps: the prompt shows within its `range` of where it stands now.

### Dialogue panes

A pane with `"style": "dialogue"` and `"npc"` in `logic.json` is a conversation: its sheet opens with the NPC's portrait, name and NPC chip, the document's text is what it says and its buttons are your replies. Show it as a personal pane when a visitor talks to the NPC, and hide it once they answer:

```json
"panes": { "greeter_chat": { "document": "panes/greeter.json", "style": "dialogue", "npc": "greeter" } }
```

```json
{ "when": "interact", "target": "greeter", "do": [ { "show_pane": "greeter_chat", "to": "event.who" } ] },
{ "when": "pane.button", "pane": "greeter_chat", "button": "lead", "do": [
    { "hide_pane": "greeter_chat", "to": "event.who" },
    { "npc_lead": "greeter", "to": [0, 0, -22.5], "who": "event.who" } ] }
```

A built-in avatar's portrait is the one the avatar picker shows; a model of the space is pictured once, the first time its dialogue opens. An untitled dialogue takes the NPC's name as its title.

The plaza's greeter, Pip, is a complete example: `samples/plaza/generate.py` writes its rules, its dialogue and `logic/tests/greeter.json`.

## Testing

`wsd logic test` scripts ([logic.md](logic.md#testing-rules-wsd-logic-test)) see NPCs in their output (`npc.greeter = shown at [2, 0, 12] (lead, walking)`), can `expect` on `npc_at('greeter')`, and wait for walks to end:

```json
{ "wait_arrive": "greeter", "max": 30 }
```

`wait_arrive` advances the room clock until the NPC is no longer walking or waiting on its way, and fails after `max` seconds (default 60). `server/internal/logic/testdata/npcs` is a complete example.

## Older apps

NPCs need protocol 4 (v0.3 apps). A v0.2 app in the same room sees the space without them.

## See also

- [logic.md](logic.md): everything else rules can do
- [voxel-spaces.md](voxel-spaces.md): `npcs[]` and `nav` in `voxspace.json`
- [realtime.md](realtime.md#space-logic-protocol-v3): `LogicNpc` on the wire
