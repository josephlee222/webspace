# Realtime: sessions and rooms

How a client joins the room of a space on `wsd` (milestone M4). The wire
format is `proto/webspace.fbs`; Go helpers live in `proto/go`, C++ in the
generated header plus `webspace/proto/quant.hpp`.

## 1. Find the session API

A manifest served by `wsd` carries

```json
"realtime": { "session": "/api/session" }
```

No `realtime` key (for example a space on a plain static host) means the
space has no room: the client stays single-player.

## 2. Prove the identity key

The client keeps one Ed25519 key per origin (M4.2). Keys travel as base64url
without padding (43 characters).

```
POST /api/session         {"space": "/plaza", "key": "<pubkey>"}
200                       {"nonce": "<base64url>", "expires_in": 60}

POST /api/session/verify  {"nonce": "…", "signature": "<base64url>", "password": "…"}
200                       {"token": "<JWT>", "expires_in": 3600, "room": "wss://host/rt"}
```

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
| 503 | `busy` | too many pending challenges; retry after `Retry-After` |

A password is asked once per key; `wsd` then remembers the key until it
restarts. Tokens are signed with a per-process secret, so after a server
restart the client simply runs the challenge again.

## 3. Open the socket

`GET <room>?token=<JWT>` upgrades to a WebSocket. Every frame is one binary
`Envelope` (file identifier `WSP1`, `version` = `Current`, at most 4 KB from
the client).

1. Client sends `Hello{name, avatar_url, client_version}` within 10 s.
   Names are cut to 32 printable characters. `avatar_url` is
   `builtin:<name>` (one of the app's avatars) or, where the server shares
   avatars, `sha256:<hex>` (a file at `/api/avatars/<hex>`,
   [avatars.md](avatars.md#sharing-v02-m9-b)); anything else means the
   default avatar.
2. Server answers `Welcome{your_id, tick_rate, bounds, server_time_us,
   instance, max_speed, users, snapshot}`. `users` includes the client
   itself; `snapshot` holds everyone else's current state.
3. Client sends `Input{seq, ack_tick, state}` at the tick rate and `Ping` at
   1 Hz. The server answers each `Ping` with a `Pong`. 30 s without any frame
   closes the socket.
4. Server sends `Snapshot` every tick (20 Hz) and `last_input_seq`, the last
   `Input.seq` it took from this client (see "Snapshots" below). `Join`,
   `Leave`, `Chat` (echoed to the sender too), `Emote`, `Kick` and `Error`
   arrive as they happen.

A second connection with the same key replaces the first (`Kick{Replaced}`).
An envelope from another protocol version gets `Kick{ProtocolMismatch}`.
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
| Sockets per client address | `max_conns_per_ip` (8) | HTTP 429 |
| Frames per socket | 60/s, burst 60 | `Kick{RateLimited}` |
| Ping | 4/s | ignored |
| Input | 30/s, burst 15 | dropped |
| Chat, Emote | 2/s, burst 3 | `Error{RateLimited}` |

Every refused Input, Chat or Emote is a strike; strikes drain at 1/s and the
21st within that window is `Kick{RateLimited}`.

Bans: keys in `[realtime] banned` in `wsd.toml` (reloaded live) are refused at
`/api/session/verify` (`banned`) and at the socket. The room manager also
bans and kicks at runtime (`Manager.Ban`, `Manager.Kick`), from the admin
page ([hosting.md](hosting.md#admin-page)). Behind a reverse proxy, set `trust_proxy = true` so the per-address
limit uses `X-Forwarded-For` instead of the proxy's address.

## Load test

`tools/loadbot` joins a room with many headless bots that walk random paths
and reports downstream KB/s and snapshot rate per bot (and the server's CPU
with `-pid` on Linux). CI runs 100 bots for 60 s against a `wsd` held to two
cores and fails over 25 KB/s per bot, under 19 snapshots/s, or over one core
of CPU. Locally:

```
go run ./tools/loadbot -url http://127.0.0.1:8080/plaza -n 100 -d 30s
```

(run it from `tools/loadbot`; the server needs `max_conns_per_ip` of at least
the bot count).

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
| `IdentityStore` | `client/platform/identity_store.gd` | One random 32-byte Ed25519 seed per origin in `user://identity/seeds.cfg`. Storage sits behind `_read`/`_write` so an OS keystore can replace the file. |
| `RoomClient` | `client/native/core` | Session request, WebSocket, Hello/Welcome, delta snapshots and acks, reconnect with backoff (1 s doubling to 30 s), password prompts. Single-threaded, driven by `step()`; tested with fakes in Catch2. |
| `PresenceBuffer` | `client/native/core` | Plays remote avatars 100 ms behind the server clock, interpolating between snapshots and extrapolating at most 250 ms. The clock glides (at most 3 %) instead of jumping, so jitter does not show. |
| `RoomConnection` | `client/native/bindings` | Runs `RoomClient` on its own thread (Godot `HTTPClient` + `WebSocketPeer`). The main thread calls `set_local_pose()`, `poll()` (events) and `sample()` (interpolated poses). |
| `PresenceSync` | `client/runtime/presence_sync.gd` | Joins on `SpaceRuntime.loaded`, leaves on the next navigation, sends the local pose each physics frame, flags teleports, applies corrections, and keeps one `RemoteAvatar` (model, name tag, 6 s chat bubble) per person. |
| `ChatPanel` | `client/hud/chat/chat_panel.gd` | Message log, input (Enter), people list with mute (by public key, so it sticks across reconnects), over a `ChatModel`. The room password prompt is `RoomNotice` (`client/hud/`). |

`AvatarState.anim` carries `AvatarController.State` (0 idle … 5 land), then 6 sit and 7 wave. Flags: bit 0 on floor, bit 1 teleported.

`RoomConnection.get_stats()` gives bytes in and out, frames, snapshots, late snapshots (a gap over two ticks), the tick rate and the protocol version, for the debug menu's Network tab. `set_simulated_latency_ms()` (0 to 2000) holds incoming snapshots back on the main thread to try a space on a slow link.

Start-up options: `-- --name=Ada --avatar=bo` sets the display name and built-in avatar.

`client/tests/test_presence.gd` runs two clients against a real wsd when `WSD_BIN` points at a wsd binary (CI builds one).
