# server

`wsd`, the 3D Webspace server: one Go binary, no runtime dependencies.

```
cd server
go run ./cmd/wsd serve --dir ../samples --listen :8080   # or: serve --config wsd.toml
go run ./cmd/wsd validate ../samples/plaza
go test ./...
```

Configuration: see [`wsd.example.toml`](wsd.example.toml). Without a config file, every sub-folder of `--dir` that holds a `space.json` is served at `/<folder>`. wsd polls the config and the data folder every 2 s and picks up added, removed and re-pointed spaces without a restart; edits inside a space (a new scene, a changed manifest) show on the next request.

What a space at `/plaza` answers:

| Request | Response |
| --- | --- |
| `GET /plaza` with `Accept: application/webspace+json` | the manifest, with `sha256` and `bytes` filled in for every local scene and chunk |
| `GET /plaza` from a browser | an HTML page with `<link rel="webspace" href="/plaza/space.json">` and a `webspace://` link |
| `GET /plaza/space.json` | the filled manifest |
| `GET /plaza/<file>` | static files from the space folder |
| `GET /.well-known/webspace` | index of every space: path, manifest URL, title |
| `POST /api/session`, `POST /api/session/verify` | identity challenge and session token (see [docs/realtime.md](../docs/realtime.md)) |
| `GET /rt?token=…` | the realtime WebSocket: rooms, presence, chat |
| `GET /admin` | the admin page: rooms, users, kick, ban, reload (this machine or `[admin] token`; see [docs/hosting.md](../docs/hosting.md#admin-page)) |
| `GET /gallery/...` with a `[[redirect]]` for `/gallery` | 307 to the same path under the redirect's `to` (a space that lives on another server) |

Every served manifest gets `"realtime": {"session": "/api/session"}`, so the client knows the space has a room. An optional `"bounds": [[minX,minY,minZ],[maxX,maxY,maxZ]]` in `space.json` sets the room box that positions are quantised in (default 512 × 256 × 512 m).

Manifests are sent with a strong ETag (`If-None-Match` gives 304) and gzip when the client accepts it. The filled manifest is cached until `space.json` or a file it names changes, so a scene is hashed once per change, not per request.

| Package | Job |
| --- | --- |
| `cmd/wsd` | Command line: `serve`, `validate`, `version` |
| `internal/config` | `wsd.toml` loading and checks, data-folder scan |
| `internal/site` | Routing, content negotiation, `/.well-known/webspace`, hot reload |
| `internal/manifest` | Filled manifests (hashes and sizes), cached per file change; `Accept` parsing |
| `internal/space` | `wsd validate`: required fields, 256 KB manifest cap, paths stay inside the folder, GLB header, size and sha256, tiered scenes and chunks, supported glTF extensions, content budgets per tier |
| `internal/gltfstat` | Measures a GLB without loading geometry: triangles and draw calls per mesh instance, texture memory from PNG/JPEG/KTX2 headers, required extensions |
| `internal/auth` | Ed25519 challenge (single-use nonces bound to host, space and key), access modes open / password / allowlist, HS256 session tokens (1 h) |
| `internal/room` | One goroutine per room instance: join/leave, 20 Hz delta snapshots with interest management (nearest 32 at 20 Hz, others 5 Hz, dead reckoning), movement checks, per-message rate limits, kick and ban, instances above `max_users`, close 60 s after empty |
| `internal/rt` | `/rt` WebSocket: token check, connections per address, frame rate, Hello, frame pump between socket and room |
| `internal/admin` | `/admin` page and JSON API (embedded HTML/JS), loopback-or-token access, CSRF header on changes |
| `internal/certs` | HTTPS: ACME (autocert, TLS-ALPN-01 and HTTP-01), certificate files with live reload, HTTP-to-HTTPS redirect |
| `internal/static` | Static file serving: no listings, no dotfiles, no escape from the root (`os.Root`), asset content types, ETag and range requests |

`wsd validate` prints one budget line per scene or chunk (used / budget for download, triangles, draw calls and texture memory). A single scene must fit the mobile budget; a space with `"scene": {"mobile": …, "desktop": …}` is checked per tier. Triangles are counted for the whole file, an upper bound for "in view".

## Release builds

`python tools/build.py server --all` cross-compiles static binaries (no cgo) for linux, windows and darwin on amd64 and arm64 into `build/wsd/`. `docker build -f server/Dockerfile -t webspace/wsd .` (from the repo root) builds a distroless, non-root image that serves `/spaces` on port 8080:

```
docker run -p 8080:8080 -v ./spaces:/spaces webspace/wsd
```

Load test: `python tools/build.py load` ([cmd/loadbot](cmd/loadbot/README.md), [docs/realtime.md](../docs/realtime.md#load-test)). HTTPS without a proxy (built-in Let's Encrypt or certificate files): [docs/hosting.md](../docs/hosting.md).

## Hosting (Coolify, Docker)

`deploy/Dockerfile` builds wsd with the sample spaces baked in. Build it from
the repository root (`docker build -f deploy/Dockerfile .`), or in Coolify
create an application from this repository with build pack **Dockerfile**,
Dockerfile location `/deploy/Dockerfile`, port `8080`, and a domain with
HTTPS. Clients reach it as `https://<domain>/plaza`. The build argument
`SAMPLES` names the samples to bake in (`city`, or `"quiz farm"`); without it
the image has all of them but Neon City, which is big enough for a server of
its own.

To give one deploy its own `wsd.toml` (for example a `[[redirect]]` to a
space hosted by another deploy), mount the file into the container and set
`WSD_CONFIG` to its path; it takes precedence over the image's `--dir`. Use
`data_dir = "/spaces"` in that file.
