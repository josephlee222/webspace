# debug

A test lab for space logic: one small room with a station for each thing a space can do, so a change to the app or the server can be tried by walking up to it. Toasts to the west, panes to the north, NPCs to the east, building (south-west) and neon (south-east) to the south; the welcome board at the start teleports to each station, and the portal on the south wall goes back to the plaza.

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
| Toasts (west, orange floor) | Four buttons: **Toast just me**, **Toast everyone**, **Long toast**, **Toast with a sound**; the yellow **pad** south of the board; the **Toast lab** board | Toasts to one visitor and to everyone, wrapping, sounds, zone enter and exit. The board sends a toast to you or everyone, a **burst** of 1 to 4 at once (the app shows the newest, with up to two waiting behind it, and counts repeats), a toast for everyone after a 3 s countdown, a chat line from the space and a portal card |
| Panes (north, blue floor) | Five wall panes, the lectern and the violet stand | **Text and layout** (Markdown, badges, icons, surfaces), **Live values** (a progress bar with buttons that grey out, a 10 s countdown, conditions), **Pick a colour** (choices, reveal and reset), **Lists** (a table of the most presses, an `each` of the latest events), **Pictures** (an image and slides). The lectern's pane opens by itself within 2.5 m (`focus`); the stand opens a personal pane only you see |
| NPCs (east, green floor) | Talk to **Ada** and **Dee**; watch **Bo**, **Cy** and the **hen** | Ada greets you once, then a dialogue: wave, cheer, follow you, stop, walk you to the panes. Dee is a puppet: four gestures, a random line, a new look (`npc_avatar`), a jump (`npc_teleport`), vanishing for 3 s. Bo wanders, Cy walks a loop round the yard, the hen (the farm's creature model) wanders round its pen |
| Build (south-west, violet floor; 0.4.0) | Walk up to the **bench** and press **Build**; the **Build lab** board; the **Rate the bench** board | The build view on a 12×10×12 canvas that starts with a hut's floor. The board shows the hut's blueprint as a ghost, scores your bench against it, starts a 60 s round that locks the bench at the end (the build view closes), locks and opens it, clears it, and keeps a copy for you to put back. The vote board has a star rating with the room's average. Standing in the build area swaps the HUD chips |
| Neon (south-east, dark corner; 0.4.0) | Look at the dark wall | NEON in pulsing pink, then strips that blink (cyan), scroll (purple) and flicker (amber), a blue hologram, and a plain warm lamp to compare; their light is baked into the floor and walls (it shows best at night: the neon test corner, `client/tests/fixtures/neon`, is a night street). The pane on the side wall says which is which |

The HUD lists five chips (0.4.0 `if` and `timer`): toasts sent in the room and your own presses while walking; your bench's match, the round's time left and your vote while you stand in the build area (only three show at once). Apps before 0.4.0 show the first three.

## Files

| File | What |
| --- | --- |
| `generate.py` | The room: checker floor, the three station walls with their names in block letters, boards, pedestals, lectern, hen pen, the bench and the neon corner, spawns `start`, `toasts`, `panes`, `npcs`, `build`, `neon`, the portal back to the plaza, the cameras for `build.py shots`; also the hut blueprint (`blueprints/hut.vox`) and the bench's start (`canvases/bench.vox`), not committed |
| `debug_rules.py` | The rules and every pane document, by station; positions the rules use (NPC homes, Cy's loop) |
| `logic.json` | Public: 5 interactables, the pad and build area zones, 14 panes (11 in the world, 3 sheets), the sound, 5 NPCs (nav `auto`), the bench canvas and its palette, the HUD chips, `min_app` 0.3.0 (older apps see everything but the bench) |
| `logic/rules.json` | Public variables for the panes (`toasts`, `log`, `top`, `progress`, `options`, `correct`, ...), private ones for the NPCs (`ada_mode`, `corner`, `look`, ...); procs `sent` (counts and logs a press), `log` (keeps the last 5) and `progress_moved` |
| `logic/tests/*.json` | Toasts (reach, the pad, burst clamping, the delayed toast), panes (live values, choices, the personal pane, the table), NPCs (Cy's loop, Ada's lead and follow, Dee's actions) and build (the area's chips, scoring, the round locking the bench, copies, votes) |

Nothing here is saved: a server restart starts the room over.

## Adding a test

1. In `debug_rules.py`, add the rules (and a pane document in `PANES`, if it has one) in its station's section, or a new section.
2. In `generate.py`, place what visitors press: `_pedestal(name, x, z, colour, prompt)` for a button, `self.pane(...)` plus a `self.logic["panes"]` entry for a pane.
3. Run `python3 samples/debug/generate.py`, add a step to a script in `logic/tests/` and run `python3 tools/build.py test logic`.

## Hosting

The main Docker image (`deploy/Dockerfile`) builds and serves it at `/debug`, next to the other samples. To keep it off the front page and the space lists, give it a `[[space]]` entry with `hidden = true` in that server's `wsd.toml` ([docs/hosting.md](../../docs/hosting.md)).
