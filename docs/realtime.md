# Realtime: sessions and rooms

How an app joins the room of a space on wsd: the session API, the WebSocket, presence, chat and space logic on the wire.

**For:** contributors working on rooms, and anyone writing another client or server.

The wire
format is `proto/webspace.fbs`; Go helpers live in `server/proto`, C++ in the
generated header plus `webspace/proto/quant.hpp`.

## 1. Find the session API

A manifest served by `wsd` carries

```json
"realtime": { "session": "/api/session" }
```

No `realtime` key (for example a space on a plain static host) means the
space has no room: the client stays single-player.

## 2. Prove the identity key

The client keeps one Ed25519 key per origin. Keys travel as base64url
without padding (43 characters).

```
POST /api/session         {"space": "/plaza", "key": "<pubkey>"}
200                       {"nonce": "<base64url>", "expires_in": 60}

POST /api/session/verify  {"nonce": "…", "signature": "<base64url>", "password": "…"}
200                       {"token": "<JWT>", "expires_in": 3600, "room": "wss://host/rt",
                           "room_auth": "subprotocol"}
```

`room_auth` (wsd 0.2 and later) says the socket takes the token in its
`Sec-WebSocket-Protocol` header (step 3). `avatars` is added where the server
shares avatars ([avatars.md](avatars.md#sharing)).

The signature is Ed25519 over the UTF-8 bytes of

```
webspace-session-v1\n<host>\n<space path>\n<nonce>
```

where `<host>` is the Host header the client sends (with the port, if any).
A nonce works once, for 60 s, only for the key and space it was issued to.

Errors come as `{"error": code, "message": text}`:

| HTTP | `error` | Meaning |
| --- | --- | --- |
| 400 | `bad_request` | malformed body, key or space path |
| 404 | `no_space` | nothing served at that path |
| 401 | `bad_signature` | unknown, used or expired nonce, or wrong signature |
| 401 | `password_required` | password space, key not yet known: ask the user, verify again with `password` |
| 401 | `wrong_password` | |
| 403 | `not_allowed` | allowlist space, key not listed |
| 403 | `banned` | the key, or (from the admin page) the client's address, is banned |
| 429 | `busy` | this address asked for too many sessions; retry after `Retry-After` |
| 429 | `too_many_tries` | too many wrong passwords from this key or address; the message says how long to wait (also in `Retry-After`) |
| 503 | `busy` | too many pending challenges on the whole server; retry after `Retry-After` |

A password is asked once per key; `wsd` then remembers the key until it
restarts. Tokens are signed with a per-process secret, so after a server
restart the client simply runs the challenge again.

## 3. Open the socket

`GET <room>` with `Sec-WebSocket-Protocol: webspace, webspace.token.<JWT>`
upgrades to a WebSocket; the server picks `webspace`. A token in the header
stays out of proxy and access logs, which record addresses. `wsd` also takes
`GET <room>?token=<JWT>`, which is what servers without `room_auth` (v0.1)
need and v0.1 apps send. Every frame is one binary
`Envelope` (file identifier `WSP1`, at most 4 KB from the client).

1. Client sends `Hello{name, avatar_url, client_version, protocol}` within
   10 s, in an envelope marked `V2` (which every server since v0.1 takes);
   `protocol` is the version the client speaks (3 since v0.2). The room
   speaks the lower of the two.
   Names are cut to 32 printable characters, without direction overrides
   and with at most 3 combining marks per letter (chat text is cleaned the
   same way, see "Rate limits and moderation"). `avatar_url` is
   `builtin:<name>` (one of the app's avatars) or, where the server shares
   avatars, `sha256:<hex>` (a file at `/api/avatars/<hex>`,
   [avatars.md](avatars.md#sharing)); anything else means the
   default avatar.
2. Server answers `Welcome{your_id, tick_rate, bounds, server_time_us,
   instance, max_speed, users, snapshot, protocol}`. `users` includes the
   client itself; `snapshot` holds everyone else's current state; `protocol`
   is the version this room speaks with the client (absent, so 0, from v0.1
   servers: read it as 2). With 3 and a space that has logic, a full
   `LogicState` follows at once (see "Space logic" below).
3. Client sends `Input{seq, ack_tick, state}` at the tick rate and `Ping` at
   1 Hz. The server answers each `Ping` with a `Pong`. 30 s without any frame
   closes the socket.
4. Server sends `Snapshot` every tick (20 Hz) and `last_input_seq`, the last
   `Input.seq` it took from this client (see "Snapshots" below). `Join`,
   `Leave`, `Chat` (echoed to the sender too), `Emote`, `Kick` and `Error`
   arrive as they happen.

A second connection with the same key replaces the first (`Kick{Replaced}`).
After any `Kick` the server waits up to two seconds (`rt.KickGrace`) for the
client to close the socket, then closes it: a client closes as soon as it
reads a Kick. Closing at once could lose the Kick in Godot's WebSocketPeer,
which drops unread frames when the close handshake ends in the same poll.
A Hello in an envelope of an unknown version (not 2 or 3) gets
`Kick{ProtocolMismatch}`. Frames after the Hello carry the sender's version;
receivers do not check it, since union members are only ever appended.
A client that cannot keep up with reliable frames (Join, Leave, Chat) is
dropped; snapshots are skipped instead, since the next one is complete.

## Snapshots: interest and deltas

Each client gets the 32 avatars nearest to it every tick and everyone else
every 4th tick (5 Hz). A snapshot is a delta:

- `baseline` is the tick it builds on: the newest `Input.ack_tick` the
  server has seen, or 0 for a full snapshot (no ack yet, or the ack is more
  than 32 ticks old). The client keeps its applied state for the last 32
  ticks it received.
- Applying: start from the state at `baseline` (empty when 0), drop the ids
  in `removed`, then set every avatar in `avatars`, remembering the tick each
  one arrived in.
- An avatar the snapshot leaves out still moves: the client dead-reckons it
  from its last state, `pos + vel * (tick - arrival tick) / tick_rate`. The
  server sends an avatar again as soon as that guess is off by more than
  5 cm, or its rotation, animation, flags or velocity change.
- So clients should ack every snapshot (`Input.ack_tick` = newest tick
  received). A client that never acks gets full snapshots.

A snapshot that holds the client's own id is a correction: the server
refused a move (an `Error{InvalidMove}` comes with it, at most once a
second) and this is where the server still has the avatar. The client snaps
there.

## Movement checks

Movement is client-authoritative; the server refuses only what no honest
client sends:

| Check | Limit |
| --- | --- |
| Walking, climbing, jumping | `max_speed` (Welcome, 10 m/s) + 25 %, with up to 2 s of unused movement banked |
| Falling | 60 m/s, same banking |
| Teleports | `AvatarState.flags` bit 1 (value 2) marks an intended jump (portal, respawn); at most one per 3 s. Others never see the bit. |

Positions cannot leave the room box: quantisation clamps them.

## Rate limits and moderation

| What | Limit | Over the limit |
| --- | --- | --- |
| Sockets per client address | `max_conns_per_ip` (32) | HTTP 429 |
| Session challenges per address | 2 × `max_conns_per_ip` (at least 16) per minute, and as many unanswered at once | HTTP 429 `busy` |
| Wrong passwords per key and per address | 5, then a lock-out of 1 min that doubles up to 1 h (a right password clears it) | HTTP 429 `too_many_tries` |
| Frames per socket | 60/s, burst 300 | `Kick{RateLimited}` |
| Ping | 4/s | ignored |
| Input | 30/s, burst 15 | dropped (no strike: a stalled network delivers its poses at once) |
| Chat, Emote | 2/s, burst 3 | `Error{RateLimited}` |
| LogicInput | 10/s, burst 10 | ignored (a strike) |
| LogicInput `Build` (protocol 5) | 30/s, burst 120, up to 64 edits each | refused and rolled back (no strike) |

Chat text loses control and direction-override characters and keeps at most
3 combining marks per letter (enough for Vietnamese, Thai or Devanagari,
not for "Zalgo" text that covers the lines around it); a line with nothing
left is refused like an empty one (`Error{TooLong}`).

Every refused Chat, Emote or LogicInput is a strike (a press out of
range or at a made-up target too, answered with `Error{NotAllowed}` at most
once a second); strikes drain at 1/s and the
21st within that window is `Kick{RateLimited}`.

Bans: keys in `[realtime] banned` in `wsd.toml` (reloaded live) are refused at
`/api/session/verify` (`banned`) and at the socket. The room manager also
bans and kicks at runtime (`Manager.Ban`, `Manager.Kick`), from the admin
page ([hosting.md](hosting.md#admin-page)). An admin-page ban can also
block the address the key last joined from, for as long, so new keys made
on the same connection are refused at `/api/session` and at the socket. Behind a reverse proxy, set `trust_proxy = true` so the per-address
limit uses `X-Forwarded-For` instead of the proxy's address.

Roles (`[roles]` in `wsd.toml`, v0.3): a moderator can kick a visitor
(`Kick{Kicked}`, "removed by a moderator") or mute them in the room; a muted
person's Chat is answered `Error{NotAllowed}` with the message "a moderator
muted you in this room" (the app shows it as a note) and goes to nobody.
Owners can do both to moderators. Rooms keep their last 20 chat lines for
reports. These go over HTTP with the room token, not the socket
([hosting.md](hosting.md#roles-and-reports)).

A `Chat` from id 0 comes from the server itself (the admin page's
**Message everyone**, and the "Restarting, back in a moment" notice when wsd
stops). Id 0 is never a player; apps from 0.4.0 show these lines as
**Server**, older apps as `#0`.

## Load test

`python tools/build.py load NAME...` fills a room with headless bots and
fails when it costs too much; without a name it lists the tests. Each is a
file in `server/cmd/loadbot/scenarios`: the space, the server's settings, what
the bots do and the limits. The server is a `wsd` held to two cores, and CI
runs every test. `--seconds 15` gives a quick look while working on something.

| Test | Bots | Limits per bot | Server | Measured |
| --- | --- | --- | --- | --- |
| `people` | 100 walking, sharing 10 avatars | 25 KB/s, 19 snapshots/s | 1 core | 1.8 KB/s, 0.14 cores |
| `logic` | 100 in a room with a people counter zone and a vote pane, a press every 2 s | and 2 KB/s of logic | 1 core | 1.4 KB/s of logic, 0.15 cores |
| `npcs` | 100 among 16 NPCs: 8 wandering, 4 walking across, 4 greeting everyone near | and 2 KB/s of logic | 1 core | 1.2 KB/s of logic (a walk goes out once, as a route), 0.15 cores |
| `build` | 30 building on two canvases, 10 blocks a second each | and 12 KB/s of logic | 1 core | 8.5 KB/s of logic, 0.12 cores |
| `quiz`, `farm`, `yard`, `city` | 16 to 50 playing the sample's own game | and 2 to 4 KB/s of logic | 0.5 cores | |

The bot (`server/cmd/loadbot`) also joins any running server:

```
cd server && go run ./cmd/loadbot -url http://127.0.0.1:8080/plaza -n 100 -d 30s
```

That server needs `max_conns_per_ip` of at least the bot count. The bot's
flags and scripts: [its README](../server/cmd/loadbot/README.md).

## Space logic (protocol v3)

Rooms of a space with logic ([logic.md](logic.md)) run its rules in the room
goroutine, one engine per room instance, ticking with the room (also while it
is empty, so a game can time out to its lobby). Only clients that speak
protocol 3 take part; older apps see the space as it starts. Protocol 4 (v0.3)
adds `LogicState.portals` (rules closing portals) and `LogicState.npcs`
([npcs.md](npcs.md)); the room leaves both out for protocol 3 clients and
sends them nothing when only those changed. Protocol 5 (0.4.0) adds build
canvases ([logic.md](logic.md#canvases)): `LogicState.canvases`,
`LogicInput{kind: Build}` and `LogicCanvasEdits`, left out for older apps.

| Message | Direction | When |
| --- | --- | --- |
| `LogicInput{kind, target, button, value}` | client to server | The visitor pressed an interactable (`Interact`, `target`) or a pane button (`PaneButton`, `target` = pane, `button`, `value` up to 64 bytes) |
| `LogicState{full, vars, players, gone, machines, timers, things, lights, panes, paused}` | server to client | `full` right after the Welcome (everything; replaces what the app knew); then what changed, after every second snapshot (10 Hz), so presses in between share a frame |
| `LogicEffect{kind, text, name, url}` | server to client | A toast, chat line, sound, teleport or portal offer, for everyone or one player |
| `LogicInput{kind: Build, target, edits, seq}` | client to server | Protocol 5: block edits to a canvas, up to 64 of 3 bytes (cell index, uint16 little-endian, then a colour; 0 erases), with the app's sequence number |
| `LogicCanvasEdits{batches}` | server to client | Protocol 5: every tick (20 Hz) while anyone builds, each `LogicCanvasBatch{canvas, rev, by, seq, edits}` one player's applied edits to one canvas |

- Values (`vars`, player `vars`, pane `data`) are JSON text by name. Lists in
  a state are sorted by name (players by id); a list left out did not change.
- Private variables (`private`, `private_player_vars`) and `logic/` data never
  appear in any message. Personal panes go only to their player.
- Zones come from the positions the room already accepts (after the
  movement checks); there is no message to claim one.
- Times (`end_us`, `move_start_us`, `anim_start_us`) are on the server clock
  of `Welcome.server_time_us` and `Pong`, so every app shows the same moment.
- `LogicNpc{name, visible, avatar, pos, yaw, route, route_start_us, speed,
  gesture, gesture_start_us, say, say_start_us}` goes out when an NPC starts
  a walk, stops, turns, gestures or speaks, never per tick: `route` is the
  whole way (at most 64 points from `pos`) and apps play it at `speed` from
  `route_start_us`. The room checks routes 10 times a second for visitors in
  the way and sends a new state only when it stops or walks on.
- `paused` says the room's logic stopped at a limit; the state stays as it is.
- `LogicCanvas{name, rev, size_x, size_y, size_z, has_cells, cells, can_build,
  mine, ghost, label, owner}` (`owner` is the owner's key id, so an app can
  hide the builds of people its visitor blocked): `cells` (run-length pairs of run length - 1 and
  colour) come whole on joining and when rules replace them (clear, copy,
  load); `can_build` and `mine` are worked out for each app, so the room
  sends one frame per combination (usually one or two).
- Canvas revisions: each batch carries the canvas's `rev` after it. An app
  applies a batch only when its `rev` is newer than its own, and takes whole
  cells when their `rev` is at least its own, so the two kinds of message
  can arrive in either order. A builder's app shows its edits at once
  (predicted), then on its own batch drops the predictions up to `seq` and
  keeps newer ones; predicted edits missing from the batch were refused
  (out of range, not allowed, over the budget or the 6 000-face limit) and
  roll back. Every Build gets an answer, empty when nothing applied.
- A rejoin gets a new full state; a player's variables wait for their key for
  `keep_players_seconds`.

The admin page shows each room's logic: on, off (with the first problem of
its files) or paused (with the reason).

## Quantisation

`AvatarState` is 22 bytes (24 in a vector):

| Field | Encoding |
| --- | --- |
| `pos` | 3 × uint16 across `Welcome.bounds` (0 = min, 65535 = max) |
| `vel` | 3 × int16, cm/s, clamped |
| `rot` | smallest-three quaternion in 32 bits: top 2 bits = index of the dropped largest component, then 3 × 10 bits for the others in [-1/√2, 1/√2] (0..1022, 511 = 0) |

`proto/testdata/quant_vectors.json` holds reference cases; the Go and C++
tests both check them, so the two sides cannot drift apart. Default room box
is 512 × 256 × 512 m (7.8 mm steps); a space sets its own with `"bounds"` in
`space.json` (at most 4096 m per axis).

## Rooms

A room opens with the first user and closes 60 s after the last one leaves.
When a room has `max_users` people, the next one gets a new instance of the
same space (`Welcome.instance`); freed seats in older instances fill first.

## Client side

The Godot client joins a room whenever the open space's manifest has `realtime.session` (it must be on the manifest's own origin).

| Piece | Where | Job |
|---|---|---|
| `IdentityStore` | `client/platform/identity_store.gd` | One 32-byte root key; each origin's Ed25519 seed is derived from it (HKDF-SHA512), so one recovery phrase or backup file restores every server. Seeds from before v0.3 stay pinned. See [identity.md](identity.md). |
| `RoomClient` | `client/native/core` | Session request, WebSocket, Hello/Welcome, delta snapshots and acks, reconnect with backoff (1 s doubling to 30 s), password prompts. Single-threaded, driven by `step()`; tested with fakes in Catch2. |
| `PresenceBuffer` | `client/native/core` | Plays remote avatars 100 ms behind the server clock, interpolating between snapshots and extrapolating at most 250 ms. The clock glides (at most 3 %) instead of jumping, so jitter does not show. |
| `RoomConnection` | `client/native/bindings` | Runs `RoomClient` on its own thread (Godot `HTTPClient` + `WebSocketPeer`). The main thread calls `set_local_pose()`, `poll()` (events) and `sample()` (interpolated poses). Logic: `poll()` gives `logic` and `logic_effect` events (JSON already parsed on the room thread, times in server milliseconds), `send_logic_input(kind, target, button, value)` presses, `has_logic()`. |
| `PresenceSync` | `client/runtime/presence_sync.gd` | Joins on `SpaceRuntime.loaded`, leaves on the next navigation, sends the local pose each physics frame, flags teleports, and applies corrections. Passes logic events on (`logic_received`) and keeps `room_protocol`. |
| `RoomPeople` | `client/runtime/room_people.gd` | Who is in the room (`PresenceSync.people`): names (`PersonNames` tags two who share one), roles, mutes and blocks, one `RemoteAvatar` (model, name tag, 6 s chat bubble) per person and the shared avatars they wear |
| `ChatPanel` | `client/hud/chat/chat_panel.gd` | Message log, input (Enter), people list with mute (by public key, so it sticks across reconnects), over a `ChatModel`. The room password prompt is `RoomNotice` (`client/hud/`). |

`AvatarState.anim` carries `AvatarController.State` (0 idle … 5 land), then the held gestures 6 sit, 7 wave, 8 clap and 9 cheer (clap and cheer since v0.3; older apps show an unknown code as a landing). `Emote` ids: 1 wave, 2 sit, 3 clap, 4 cheer (v0.2 apps play any id but 1 as sit). The v0.3 app sends gestures as anim codes only. Flags: bit 0 on floor, bit 1 teleported. A teleport's flag always rides on the Input that carries the new position (`RoomClient::teleport_to`), so the room never sees the jump without it and snaps the avatar back (fixed in 0.3.1).

`RoomConnection.get_stats()` gives bytes in and out, frames, snapshots, late snapshots (a gap over two ticks), the tick rate and the protocol version, for the debug menu's Network tab. `set_simulated_latency_ms()` (0 to 2000) holds incoming snapshots back on the main thread to try a space on a slow link.

Start-up options: `-- --name=Ada --avatar=bo` sets the display name and built-in avatar.

`client/tests/test_presence.gd` runs two clients against a real wsd when `WSD_BIN` points at a wsd binary (CI builds one); `test_room_logic.gd` does the same for logic (`tests/helpers/wsd_process.gd` starts the server).

## See also

- [protocol.md](protocol.md): everything else a client fetches over HTTPS
- [hosting.md](hosting.md): the limits and bans a host configures
- [logic.md](logic.md): what the room's logic engine runs
