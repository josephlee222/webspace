# loadbot

Headless load-test clients for a `wsd` room (Gate M4). Each bot runs the real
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
| `-json` | machine-readable report |

The server must allow the bots' connections: `[realtime] max_conns_per_ip`
at least `-n`, and `max_users` at least `-n` to keep them in one room.
