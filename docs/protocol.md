# Protocol reference

What a client and a server exchange, for anyone writing another client, another server, or a static host for spaces. Everything is plain HTTPS plus one WebSocket; there is no central service.

**For:** anyone writing another client, another server, or a static host for spaces.

| Part | Transport | Reference |
| --- | --- | --- |
| Finding a space and its files | HTTPS GET | this page |
| Joining the room, presence, chat, space logic | HTTPS POST + WebSocket (FlatBuffers) | [realtime.md](realtime.md), `proto/webspace.fbs` |
| Crash reports (opt-in) | HTTPS POST | this page |
| Links into the app | `webspace://` URLs | this page, [portals.md](portals.md) |

## Addresses

Users type `host/path`, `https://host/path` or `webspace://host/path`. The app uses `https://` for every public host; plain `http://` is accepted only for `localhost`, `.local` names and private (LAN) addresses. A `#name` suffix picks a spawn point.

`webspace://host/path#name` is the same address as `https://host/path#name`. Sharing that link opens the app (Windows registers the scheme per user, Android has an intent filter, iOS a URL type).

## Finding the manifest

For the address `https://host/plaza` the client sends:

```
GET /plaza
Accept: application/webspace+json
```

1. A server that knows the space (wsd) answers with the manifest (`Content-Type: application/webspace+json`) and `Content-Location: /plaza/space.json`. Relative URLs in the manifest resolve against that location. Any 200 answer that is a JSON manifest works the same way.
2. An HTML page may point at the manifest with `<link rel="webspace" href="space.json">`; the client follows it. This is how a space hangs off an ordinary website.
3. Otherwise (404, or HTML without the link) the client reads `GET /.well-known/webspace` once: `{"format": "webspace-index/1", "spaces": [{"path": "/plaza", "manifest": "/plaza/space.json"}]}`. wsd serves this index for every space; directories and crawlers can use it too.

Manifests and index entries must stay on the address's origin. HTTP redirects (3xx) are followed too, 5 hops at most in all; the address bar shows where the client landed. wsd uses this for a server's home space: with `home = "/plaza"`, the bare address `https://host/` answers 307 to `/plaza`.

## The manifest (space.json)

JSON, at most 256 KB, `"format": "webspace/1"`. The fields are in [authoring.md](authoring.md#4-write-spacejson). Rules for clients:

- Every file (`scene`, `chunks[].url`, `thumbnail`, `environment.sky`) resolves against the manifest URL and must be on the manifest's origin or one listed in `assetOrigins`.
- A file entry may carry `sha256` (hex) and `bytes`. wsd always adds them. The client verifies both after download and caches by hash, so an unchanged file is never fetched twice.
- `realtime.session`, when present, names the session API ([realtime.md](realtime.md)); it must be on the manifest's origin. No `realtime` means a single-player space.
- An unknown `format` major version or a `minClient` above the app's version means "needs a newer app", not an error.
- `auth.mode` (`open`, `password`, `allowlist`) tells the client what joining the room will ask for.

## Scenes

glTF 2.0 binary (`.glb`), at most 500 MB and 100 000 nodes. Extensions the client reads:

| Extension | Use |
| --- | --- |
| `OMI_physics_body`, `OMI_physics_shape` | Colliders |
| `OMI_spawn_point` | Spawn points (the node name is the spawn name) |
| `OMI_link` | Portals |
| `OMI_seat` | Seats (0.4.0): the app offers Sit and poses the avatar from the seat's `back` and `knee` points ([voxel-spaces.md](voxel-spaces.md#seats)) |
| `KHR_audio_emitter` | Accepted (not acted on yet) |
| `EXT_meshopt_compression`, `KHR_mesh_quantization`, `KHR_texture_basisu` | Packed files ([packing.md](packing.md)) |
| `KHR_lights_punctual`, `KHR_texture_transform`, `KHR_materials_unlit`, `KHR_materials_emissive_strength` | Rendering |

Node `extras` the client reads: `ws:collide`, `ws:spawn`, `ws:link`, `ws:title`, `ws:portal_size` ([authoring.md](authoring.md#2-mark-what-the-app-needs)). A scene that requires any other extension is refused with a clear message.

## Crash reports

When a user turns on Settings > About > Send crash reports and names a server, the app sends each saved report once:

```
POST /api/crash
Content-Type: application/json

{"id": "...", "time": "2026-12-17T09:30:00Z", "reason": "unclean_exit", "crashed": true,
 "app_version": "0.1.0", "godot": "4.8-stable (official)", "os": "Android", "os_version": "14",
 "model": "Pixel 4a (5G)", "processor": "...", "renderer": "mobile", "log": "<last 64 KB of the log>"}
```

wsd accepts it only with `[crash] enabled = true` (`201 {"id": ...}`; one JSON file per report in `dir`). Limits: 256 KB per report, read within 10 s, `per_hour` reports per client address (`429` past it), the oldest files deleted past `max_reports`. Any other answer keeps the report on the device for the next start.

## Shared avatars

With `[avatars] enabled = true`, the session verify answer adds `"avatars": "/api/avatars/"` (resolved against the session URL; apps use it only on the same origin) and wsd serves:

```
HEAD /api/avatars/<sha256>     200 when stored, 404 when not
GET  /api/avatars/<sha256>     the file: model/gltf-binary, Cache-Control: public, max-age=31536000, immutable
PUT  /api/avatars/<sha256>     Authorization: Bearer <room session token>; body: the .glb / .vrm file
```

`<sha256>` is the lowercase hex SHA-256 of the file. `PUT` answers `201 {"id"}` (stored), `200 {"id"}` (already there), or `{"error", "message"}` with `401 unauthorized`, `400 hash_mismatch`, `413 too_large` (over 8 MB), `400 bad_request` (upload interrupted, or slower than 2 minutes), `422 not_avatar` / `over_budget` (the message names the measure, e.g. `triangles is 40000, limit 32000`) or `429 rate_limited`. The app then says `avatar_url = "sha256:<hex>"` in its Hello; wsd passes such refs on only when it shares avatars.

## Saving spaces

When a space's rules save anything ([logic.md](logic.md)), the session verify answer adds `"saves": true`. The app then suggests, once per device, that the person back up their identity ([identity.md](identity.md#in-the-app)): what a space saved belongs to that key.

## Versioning

- Manifest: `format` major version; a server may add fields, and clients ignore fields they don't know.
- Realtime: every envelope carries the protocol version. The Hello says the client's version in `Hello.protocol` inside an envelope marked 2, and the Welcome answers the version the room speaks (`Welcome.protocol`): v0.2 apps and servers (protocol 3) work with v0.1 ones (2), without space logic; v0.3 (protocol 4) adds closed portals (`LogicState.portals`) and NPCs (`LogicState.npcs`), and defines prop sets and `LogicInput.index` for later, and a v0.3 server sends version 3 apps the same logic without them; 0.4.0 (protocol 5) adds build canvases and `Kick{SpaceUpdated}` (a new build of the space was published; older apps get `RoomClosed`), left out for older apps. A Hello the server cannot read closes the socket with `Kick{ProtocolMismatch}` and the app asks to be updated. Messages and fields are only ever appended.
- App: `VERSION` in the repository; release tags are `v<version>`.

## See also

- [realtime.md](realtime.md): sessions, rooms and the WebSocket protocol in full
- [compatibility.md](compatibility.md): what happens when versions differ
- [hosting.md](hosting.md): how wsd implements this
