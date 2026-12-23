# 3D Webspace

A browser for self-hosted 3D spaces. Type a URL, the client downloads a space from a self-hosted server, and your avatar explores it with other visitors.

- **Client:** Godot 4.8 (Vulkan on Windows and Android, Metal on iOS) with a C++20 GDExtension core.
- **Server:** `wsd`, a single Go binary that serves spaces over HTTPS and live presence over WebSocket.
- **Spaces:** a `space.json` manifest plus glTF 2.0 scenes with OMI extensions, made as voxel spaces by default. Deep links use `webspace://`.

What a space can have: a sky with presets, horizons and a shared day cycle; moving water and lamps; rules the server runs for the whole room (buttons, doors, scores, games); flat panes that show live text, pictures and buttons; and visitors in avatars they imported themselves. The sample quiz room, off the gallery, uses most of it. Start with [docs/getting-started.md](docs/getting-started.md).

## Layout

| Folder | Contents |
| --- | --- |
| `client/` | Godot project, GDExtension (`native/core`, `native/bindings`), platform glue |
| `server/` | Go module for `wsd` |
| `proto/` | `webspace.fbs` FlatBuffers schema shared by client and server |
| `tools/` | `build.py` and what it runs (`buildkit/`), the voxel kit, packer, glTF validator |
| `samples/` | Sample spaces (plaza, gallery, quiz, farm, Build Yard, Neon City, Picnic Park, starter template) |
| `docs/` | Author, hosting and protocol docs ([index](docs/README.md)) |

## Design docs

- [Initial backend and client spec](https://claude.ai/artifact/9Qdsu9GqcEvxBHnnHD1yfQ)
- [Build plan](https://claude.ai/artifact/YRBisFWSAbAzbUVZQ6n5VE)
- [v0.2 build plan](https://claude.ai/artifact/X7AWvq17KxZdZwRPufkCvT)

## Build

One command for everything, on Windows, macOS and Linux (Python 3.10+, no bash or make needed): `python tools/build.py <command>`. For example `python tools/build.py test` runs the Go, Catch2 and GUT tests, and `python tools/build.py export android` builds and exports the app. Every command, what it needs on PATH and what it writes: [tools/README.md](tools/README.md). Pinned versions: [VERSIONS.md](VERSIONS.md).

## CI

CI runs the same `tools/build.py` commands.

| Workflow | Runs when | What it checks |
| --- | --- | --- |
| `ci` | every PR and push to `main` | actionlint, shellcheck, clang-format, docs (`build.py docs`), `build.py` compiles, no large files outside Git LFS |
| `alerts` | a run of `ci`, `client` or `server` on `main` finishes | opens an issue for a red workflow on `main`, closes it when green again |
| `client` | client, protocol, sample or server changes | Godot project opens headless; Catch2 (core + protocol), fuzz and GUT (with a real wsd) on Linux; GDExtension for Windows, Android, iOS, macOS; debug exports for Windows, Android, iOS (artifacts); screen pictures; the last release (0.3.1) against the new server and spaces and the reverse ([compatibility](docs/compatibility.md)). Pull requests build debug libraries only; `main` adds release |
| `server` | Go, protocol or sample changes | gofmt, vet, `go test -race` for server, protocol and load bot on Linux and Windows (macOS on `main` and nightly); generated protocol code up to date; known vulnerabilities in the wsd and load bot binaries (govulncheck, also nightly); sample spaces byte-identical on Linux and Windows and valid glTF; space logic scripts; load tests (100 bots with shared avatars, 100 bots in a logic room, 16 bots playing the quiz); 6 cross-compiled binaries; Docker image build |

## Status

The app's version is in [VERSION](VERSION); every release has notes in [docs/releases/](docs/releases/), and [docs/releasing.md](docs/releasing.md) says how one is made. v0.1, v0.2 (UI pass, sky, water and lights, imported avatars, space logic, panes and the quiz room) and v0.3 (faster CI, motion and UI fixes, saved data, a root identity with a recovery phrase, roles and reports, portal styles and sounds, NPCs, the game kit and the farm) follow the design docs above; 0.3.1 fixes what the 0.3.0 review and playtest found and gives the built-in avatars a voxel look. 0.4.0 (review fixes, neon, the Build Yard, the space creator with pieces and publishing from the app, Neon City streamed in rings, seats, Picnic Park and a tidier UI kit) came next. 0.4.1 is the current release: it consolidates the code ([plan](https://claude.ai/artifact/KzxGexMijdh29od5Aw6vGG)): one builder (wsd) for every voxel space, one file for limits two parts share (`proto/contract.json`), one Go module, one hosting image, and `build.py` split into parts. It also lets creators delete a published space from the app. 0.5.0 is in progress: the app in a browser ([docs/web.md](docs/web.md)), games with teams and rounds that creators make without code ([docs/game-rules.md](docs/game-rules.md)), templates and remixing, and a bigger Neon City.
