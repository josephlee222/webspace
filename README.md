# 3D Webspace

A browser for self-hosted 3D spaces. Type a URL, the client downloads a space from a self-hosted server, and your avatar explores it with other visitors.

- **Client:** Godot 4.8 (Vulkan on Windows and Android, Metal on iOS) with a C++20 GDExtension core.
- **Server:** `wsd`, a single Go binary that serves spaces over HTTPS and live presence over WebSocket.
- **Spaces:** a `space.json` manifest plus glTF 2.0 scenes with OMI extensions. Deep links use `webspace://`.

## Layout

| Folder | Contents |
| --- | --- |
| `client/` | Godot project, GDExtension (`native/core`, `native/bindings`), platform glue |
| `server/` | Go module for `wsd` |
| `proto/` | `webspace.fbs` FlatBuffers schema shared by client and server |
| `tools/` | Validator, packer, load-test bot, code generators |
| `samples/` | Sample spaces (plaza, gallery, city) |
| `docs/` | Author, hosting and protocol docs |

## Design docs

- [Initial backend and client spec](https://claude.ai/artifact/9Qdsu9GqcEvxBHnnHD1yfQ)
- [Build plan (milestones M0 to M6)](https://claude.ai/artifact/YRBisFWSAbAzbUVZQ6n5VE)
- [v0.2 build plan (milestones M7 to M11)](https://claude.ai/artifact/X7AWvq17KxZdZwRPufkCvT)

## Build

One command for everything, on Windows, macOS and Linux (Python 3.10+, no bash or make needed):

```
python tools/build.py test                 # Go, Catch2 (core + protocol) and GUT tests
python tools/build.py native --release     # GDExtension for this machine into client/bin
python tools/build.py export android       # build + export the app to export/android/
python tools/build.py server --all         # wsd for 6 OS/arch targets into build/wsd/
```

`python tools/build.py --help` lists every command (`assets`, `native`, `test`, `fuzz`, `export`, `server`, `proto`). It needs cmake, ninja, go and godot on PATH; see [tools/README.md](tools/README.md).

## CI

CI runs the same `tools/build.py` commands.

| Workflow | Runs when | What it checks |
| --- | --- | --- |
| `ci` | every PR and push to `main` | actionlint, shellcheck, clang-format, `build.py` compiles, no large files outside Git LFS |
| `client` | client, protocol, sample or server changes | Godot project opens headless; Catch2 (core + protocol), fuzz and GUT (with a real wsd) on Linux; GDExtension for Windows, Android, iOS, macOS; debug exports for Windows, Android, iOS (artifacts). Pull requests build debug libraries only; `main` adds release |
| `server` | Go, protocol or sample changes | gofmt, vet, `go test -race` for server, protocol and load bot on Linux, Windows, macOS; generated protocol code up to date; sample spaces byte-identical on Linux and Windows and valid glTF; 100-bot load test; 6 cross-compiled binaries; Docker image build |

## Status

Pre-M0: repository scaffold only.
