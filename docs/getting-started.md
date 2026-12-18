# Host your first space

Host your first space in about 10 minutes: install the server, publish a space, and open it from a phone.

**For:** anyone hosting a space for the first time; no programming needed.

You need a computer or small server that stays on, and for phones outside your network, a domain name.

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

For more than a quick test, copy `server/wsd.example.toml` to `wsd.toml` next to the binary. It sets the listen address, the home space the bare address opens (`home = "/lobby"`), per-space passwords or allow-lists, player limits, redirects to other servers, the admin page and crash reports.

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

## 6. Bring it to life

From version 0.2 a space can do more than stand there. Each of these is optional, and an app or server that doesn't know about it just leaves it out ([compatibility.md](compatibility.md)):

- **Sky.** Add `"skybox": {"preset": "sunset", "horizon": "hills"}` to `environment` in `space.json`. With `"time": {"hour": 10, "cycle_minutes": 30}` inside it, everyone in the room sees the same day pass ([sky.md](sky.md)).
- **Water and lamps.** In a voxel space, paint with the water and glow colours and add `lights` to `voxspace.json`. Water moves and slows people who wade in it; lamps light up the cubes, at night only if you like ([voxel-spaces.md](voxel-spaces.md)).
- **Things to press.** Put a `logic.json` next to `space.json` and the rules in `logic/rules.json`. wsd runs them for the whole room: a button that switches a fountain, a door that opens, a score. Try them without the app first with `wsd logic test` ([logic.md](logic.md)). The `logic/` folder is never served, so answers and secrets stay on the server.
- **Screens and notice boards.** A pane is a flat surface in the space that shows text, pictures, lists, tables and buttons from a small JSON document, and can show the room's live values ([panes.md](panes.md)).
- **People's own avatars.** Visitors can import a VRM or glTF avatar in Settings > You. To let others in your rooms see it, turn on `[avatars]` in `wsd.toml` ([hosting.md](hosting.md#shared-avatars)); without it, everyone sees the built-in avatars.

The sample quiz room (`samples/quiz`, linked from the gallery's west wall) puts logic, panes, spot lights and sounds together: everyone in the room answers eight questions on a big screen by walking to a coloured column or tapping their phone. Read its `generate.py` and `logic/rules.json` for a full example.

## See also

| Doc | For |
| --- | --- |
| [voxel-spaces.md](voxel-spaces.md) | Making voxel spaces (the default): the starter template, editing in a voxel editor, the source format |
| [authoring.md](authoring.md) | Other styles, set up by hand in Blender: scale, colliders, spawn points, portals, packing |
| [hosting.md](hosting.md) | HTTPS, proxies, the admin page |
| [protocol.md](protocol.md) | What clients and servers exchange (for writing another client or server) |
| [packing.md](packing.md) | Smaller downloads with meshopt and KTX2 |
| [sky.md](sky.md), [logic.md](logic.md), [panes.md](panes.md), [avatars.md](avatars.md) | Skies, rules and games, 2D panes, imported avatars |
| [compatibility.md](compatibility.md) | What works when apps and servers are on different versions |
