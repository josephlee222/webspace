# loadbot

Headless load-test clients for a `wsd` room. Each bot runs the real
join flow, walks random paths at walking or running speed (standing still
part of the time), acks snapshots and pings once a second.

The load tests are the files in `scenarios/`, one each. This runs them
against a `wsd` of its own (`python tools/build.py load` lists them):

```
python tools/build.py load people logic npcs build
python tools/build.py load farm --seconds 60
```

| In a scenario | Meaning |
| --- | --- |
| `space` | The space's folder: a room in `testdata/`, or a generated sample |
| `server` | `max_users`; `store` for saved data and `avatars` for shared avatars |
| `bots`, `limits` | The bot's flags below, without the dash |

A test also fails when the server logs a warning. The report, the server's
log and its `wsd.toml` stay in `build/load/NAME/`.

To join a running server instead (from `server/`):

```
go run ./cmd/loadbot -url http://127.0.0.1:8080/plaza -n 100 -d 60s
```

| Flag | Meaning |
| --- | --- |
| `-n`, `-d`, `-ramp` | bots, measured time, time over which they join |
| `-area`, `-idle` | half-width of the walking square (m), share of time standing |
| `-max-kbps`, `-min-hz` | fail when a bot receives more / gets fewer snapshots per second |
| `-pid`, `-max-cores` | measure the server's CPU (Linux) and fail above this many cores |
| `-press`, `-press-hz` | space logic: each bot presses `interact:TARGET` or `pane_button:PANE:BUTTON[:V1\|V2]` (a value at random), this often per second on average |
| `-play FILE` | follow a bots script instead of walking at random (below); fail unless every bot finishes it at least once |
| `-max-logic-kbps` | fail when a bot receives more logic traffic (LogicState, LogicEffect) or none at all |
| `-json` | machine-readable report |

Bots speak the current protocol. The rooms in `testdata/` have no scene file,
as bots never download it: `logicroom` has a zone and a vote pane, `npcroom`
16 NPCs wandering, walking and greeting, and `buildroom` two 16³ canvases
anyone may build on, one of them saved, plus rules that store, copy and clear
builds as they fill.

## Bots scripts

`-play FILE` reads a script (`"format": "webspace-bots/1"`) that each bot runs over and over. It names places (lists of points) and steps, each one of:

| Step | What the bot does |
| --- | --- |
| `{"go": "plots", "run": true}` | walks (1.6 m/s) or runs (4.5 m/s) to a random point of the place |
| `{"interact": "plots", "index": true}` | presses an interactable, NPC or prop set; `index` sends the index of the point the last `go` picked, so place points can line up with a set's items |
| `{"press": "plot", "button": "plant", "values": ["carrot", "tomato"]}` | presses a pane button with a value at random, only if the room shows that pane to the bot (otherwise the press counts as skipped) |
| `{"build": "bench", "blocks": 40, "per_second": 8, "colours": [1, 2], "erase": 0.2}` | builds on a canvas (0.4.0): `blocks` edits in random cells, `per_second` of them a second (sent in messages of up to 64, as the app does), colours at random from `colours` (default 1), and that share of them erasing instead. `"*"` picks a canvas the bot may build on, its own first. The bot reads the space's `logic.json` to know where each canvas stands and builds only within its reach (the room refuses a build from further, and refusals count towards a kick), so `go` there first; a canvas it may not build on, or out of reach, counts as skipped |
| `{"wait": [0.5, 1.5]}` | stands still for seconds, a fixed time or a random one between the two |

`"start": [x, y, z]` puts the bots there at first (next to the space's spawn). Unknown keys are refused, so a misspelt step fails at once. Scripts know nothing about any game: `samples/farm/logic/bots.json` plays the farm (`python tools/build.py load farm`).

With build steps the report adds a `build:` line: blocks sent, messages
that changed nothing (refused, or the cells already held those colours) and
edit batches received. The admin smoke test (`python tools/build.py
admin-test`) plays `testdata/buildroom/bots.json` with three bots, so the
Builds tab has live canvases to draw.

A running server must allow the bots' connections: `[realtime]
max_conns_per_ip` at least `-n`, and `max_users` at least `-n` to keep them in
one room.
