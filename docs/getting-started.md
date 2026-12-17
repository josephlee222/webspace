# Host your first space

This takes about 10 minutes: install the server, publish a space, and open it from a phone. You need a computer or small server that stays on, and for phones outside your network, a domain name.

## 1. Install wsd

wsd is one file with no dependencies. Pick one way:

- **Download**: from the [latest release](https://github.com/josephlee222/webspace/releases/latest), take `wsd-<version>-<os>-<arch>` (`linux-amd64`, `linux-arm64`, `darwin-arm64`, `windows-amd64`, ...). Check it against `SHA256SUMS`, unpack it, and put `wsd` (or `wsd.exe`) somewhere on your PATH.
- **Docker**: `docker pull ghcr.io/josephlee222/wsd:latest` (amd64 and arm64). The image already holds the sample spaces.
- **From source**: with Go 1.27, `python tools/build.py server` builds `build/wsd/wsd`.

Check it runs: `wsd version`.

## 2. Make a folder of spaces

Each sub-folder with a `space.json` is one space, served at `/<folder>`:

```
spaces/
  lobby/
    space.json
    scene.glb
```

The smallest `space.json`:

```json
{
  "format": "webspace/1",
  "title": "Lobby",
  "scene": { "url": "scene.glb" }
}
```

wsd fills in the file hashes and sizes when it serves the manifest, so you never write them by hand.

The quickest way to a scene is a voxel space: `python tools/build.py new-space spaces/lobby --title Lobby` writes a starter space (lawn, path, lamp, pond, tree) with its `scene.glb` and `space.json`, which you then edit in a voxel editor ([voxel-spaces.md](voxel-spaces.md)). Other styles are a manual setup: export a scene from Blender and write `space.json` yourself ([authoring.md](authoring.md)).

Check the folder: `wsd validate spaces/lobby`. It lists every problem (missing files, glTF extensions the app can't read, more triangles, draw calls or texture memory than a 2020 phone handles) and exits non-zero when there is one.

## 3. Serve it

```
wsd serve --dir spaces --listen :8080
```

Or with Docker, replacing the samples with your folder:

```
docker run -p 8080:8080 -v "$PWD/spaces:/spaces" ghcr.io/josephlee222/wsd:latest
```

Open `http://localhost:8080/lobby` in a web browser: wsd answers with a small page that names the space. Add, change or remove space folders while it runs; it picks changes up within 2 seconds.

For more than a quick test, copy `server/wsd.example.toml` to `wsd.toml` next to the binary. It sets the listen address, per-space passwords or allow-lists, player limits, redirects to other servers, the admin page and crash reports.

## 4. Put it on the internet

Phones open public spaces only over `https://`. Two ways:

- **wsd does HTTPS itself**: point a domain's DNS at the machine, open ports 80 and 443, and add to `wsd.toml`:

  ```toml
  [tls]
  acme = true
  domains = ["spaces.example.com"]
  ```

  wsd gets and renews a Let's Encrypt certificate on its own.
- **Behind a reverse proxy** (Caddy, nginx, Traefik, Coolify): the proxy terminates HTTPS and forwards to wsd on `:8080`. Set `[realtime] trust_proxy = true` so limits apply per visitor, not per proxy. The proxy must pass WebSocket upgrades on `/rt`.

Details for both, and the admin page: [hosting.md](hosting.md).

Addresses on your own network (`192.168.x.x`, `10.x.x.x`, `localhost`) also work over plain `http://`, which is handy for testing from a phone on the same Wi-Fi.

## 5. Open it from a phone

Install the app (Android: the APK from the release; Windows: the zip; iOS: built from the Xcode project for now), type `spaces.example.com/lobby` in the address field, and walk in. Share `webspace://spaces.example.com/lobby` as a link: tapping it opens the app at that space.

A second person who opens the same address joins the same room; you see each other and can chat. Rooms are open by default; `auth = "password"` or `auth = "allowlist"` on a `[[space]]` entry closes one.

## Where to go next

| Doc | For |
| --- | --- |
| [voxel-spaces.md](voxel-spaces.md) | Making voxel spaces (the default): the starter template, editing in a voxel editor, the source format |
| [authoring.md](authoring.md) | Other styles, set up by hand in Blender: scale, colliders, spawn points, portals, packing |
| [hosting.md](hosting.md) | HTTPS, proxies, the admin page |
| [protocol.md](protocol.md) | What clients and servers exchange (for writing another client or server) |
| [packing.md](packing.md) | Smaller downloads with meshopt and KTX2 |
