# debug

A test lab for space logic: one small room with a station for each thing a space can do, so a change to the app or the server can be tried by walking up to it. Toasts to the west, panes to the north, NPCs to the east; the welcome board at the start teleports to each station, and the portal on the south wall goes back to the plaza.

`generate.py` builds the room with the voxel kit in `tools/gltfgen` (0.25 m cubes on a 1 m checker floor, about 13k triangles); `debug_rules.py` writes the rules and the pane documents, one section per station. Like the farm, the rules, panes and `logic.json` are committed so they can be read as an example (`--check` fails when they differ from what the script writes); the scene, the sound, the pane pictures, the hen and the nav graph are not.

```
python3 samples/debug/generate.py            # write the space and its files
python3 samples/debug/generate.py --check    # CI: fail if a committed file is stale
python3 tools/build.py test logic            # every space's logic scripts, these 3 among them
python3 tools/build.py shots debug           # pictures of each station
cd server && go run ./cmd/wsd validate ../samples/debug
```

## Stations

| Station | What to try | What it shows |
| --- | --- | --- |
| Toasts (west, orange floor) | Four buttons: **Toast just me**, **Toast everyone**, **Long toast**, **Toast with a sound**; the yellow **pad** south of the board; the **Toast lab** board | Toasts to one visitor and to everyone, wrapping, sounds, zone enter and exit. The board sends a toast to you or everyone, a **burst** of 1 to 4 at once (the app shows two at a time), a toast for everyone after a 3 s countdown, a chat line from the space and a portal card |
| Panes (north, blue floor) | Five wall panes, the lectern and the violet stand | **Text and layout** (Markdown, badges, icons, surfaces), **Live values** (a progress bar with buttons that grey out, a 10 s countdown, conditions), **Pick a colour** (choices, reveal and reset), **Lists** (a table of the most presses, an `each` of the latest events), **Pictures** (an image and slides). The lectern's pane opens by itself within 2.5 m (`focus`); the stand opens a personal pane only you see |
| NPCs (east, green floor) | Talk to **Ada** and **Dee**; watch **Bo**, **Cy** and the **hen** | Ada greets you once, then a dialogue: wave, cheer, follow you, stop, walk you to the panes. Dee is a puppet: four gestures, a random line, a new look (`npc_avatar`), a jump (`npc_teleport`), vanishing for 3 s. Bo wanders, Cy walks a loop round the yard, the hen (the farm's creature model) wanders round its pen |

The HUD shows two chips: toasts sent in the room and your own presses.

## Files

| File | What |
| --- | --- |
| `generate.py` | The room: checker floor, the three station walls with their names in block letters, boards, pedestals, lectern, hen pen, spawns `start`, `toasts`, `panes`, `npcs`, the portal back to the plaza, the cameras for `build.py shots` |
| `debug_rules.py` | The rules and every pane document, by station; positions the rules use (NPC homes, Cy's loop) |
| `logic.json` | Public: 5 interactables, the pad zone, 11 panes (8 in the world, 3 sheets), the sound, 5 NPCs (nav `auto`), the HUD chips, `min_app` 0.3.0 |
| `logic/rules.json` | Public variables for the panes (`toasts`, `log`, `top`, `progress`, `options`, `correct`, ...), private ones for the NPCs (`ada_mode`, `corner`, `look`, ...); procs `sent` (counts and logs a press), `log` (keeps the last 5) and `progress_moved` |
| `logic/tests/*.json` | Toasts (reach, the pad, burst clamping, the delayed toast), panes (live values, choices, the personal pane, the table) and NPCs (Cy's loop, Ada's lead and follow, Dee's actions) |

Nothing here is saved: a server restart starts the room over.

## Adding a test

1. In `debug_rules.py`, add the rules (and a pane document in `PANES`, if it has one) in its station's section, or a new section.
2. In `generate.py`, place what visitors press: `_pedestal(name, x, z, colour, prompt)` for a button, `self.pane(...)` plus a `self.logic["panes"]` entry for a pane.
3. Run `python3 samples/debug/generate.py`, add a step to a script in `logic/tests/` and run `python3 tools/build.py test logic`.

## Hosting

The main Docker image (`deploy/Dockerfile`) builds and serves it at `/debug`, next to the other samples. To keep it off the front page and the space lists, give it a `[[space]]` entry with `hidden = true` in that server's `wsd.toml` ([docs/hosting.md](../../docs/hosting.md)).
