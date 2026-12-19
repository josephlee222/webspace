# loadbot

Headless load-test clients for a `wsd` room. Each bot runs the real
join flow, walks random paths at walking or running speed (standing still
part of the time), acks snapshots and pings once a second.

```
go run . -url http://127.0.0.1:8080/plaza -n 100 -d 60s
go run . -url ... -n 100 -d 60s -max-kbps 25 -min-hz 19 -pid <wsd pid> -max-cores 1
```

| Flag | Meaning |
| --- | --- |
| `-n`, `-d`, `-ramp` | bots, measured time, time over which they join |
| `-area`, `-idle` | half-width of the walking square (m), share of time standing |
| `-max-kbps`, `-min-hz` | fail when a bot receives more / gets fewer snapshots per second |
| `-pid`, `-max-cores` | measure the server's CPU (Linux) and fail above this many cores |
| `-press`, `-press-hz` | space logic: each bot presses `interact:TARGET` or `pane_button:PANE:BUTTON[:V1\|V2]` (a value at random), this often per second on average |
| `-max-logic-kbps` | fail when a bot receives more logic traffic (LogicState, LogicEffect) or none at all |
| `-json` | machine-readable report |

Bots speak protocol 4. `testdata/logicroom` is the logic room CI uses, and
`testdata/npcroom` its NPC room (16 NPCs wandering, walking and greeting, no
presses needed). Their scene is an empty glTF that `testdata/make_scene.py`
writes (`.glb` files are Git LFS, so it is not committed):

```
python3 testdata/make_scene.py testdata/logicroom/scene.glb
go run . -url http://127.0.0.1:8080/logicroom -n 100 -d 30s -press 'pane_button:vote:choice:a|b|c' -max-logic-kbps 2
```

The server must allow the bots' connections: `[realtime] max_conns_per_ip`
at least `-n`, and `max_users` at least `-n` to keep them in one room.
