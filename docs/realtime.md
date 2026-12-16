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
   Names are cut to 32 printable characters; avatar URLs must be absolute
   http(s) and at most 512 bytes, else the default avatar is used.
2. Server answers `Welcome{your_id, tick_rate, bounds, server_time_us,
   instance, max_speed, users, snapshot}`. `users` includes the client
   itself; `snapshot` holds everyone else's current state.
3. Client sends `Input{seq, ack_tick, state}` at the tick rate and `Ping` at
   1 Hz. The server answers each `Ping` with a `Pong`. 30 s without any frame
   closes the socket.
4. Server sends `Snapshot` every tick (20 Hz) with the state of everyone else
   and `last_input_seq`, the last `Input.seq` it applied from this client.
   `Join`, `Leave`, `Chat` (echoed to the sender too), `Emote`, `Kick` and
   `Error` arrive as they happen.

A second connection with the same key replaces the first (`Kick{Replaced}`).
An envelope from another protocol version gets `Kick{ProtocolMismatch}`.
A client that cannot keep up with reliable frames (Join, Leave, Chat) is
dropped; snapshots are skipped instead, since the next one is complete.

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
