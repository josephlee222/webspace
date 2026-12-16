# tools

| Tool | Job |
| --- | --- |
| `build.py` | The one build entry point (below) |
| `gltfgen/gltfgen.py` | Shared helpers for the Python glTF generators: meshes, primitives, PNG, GLB writer. Standard library only, byte-identical output on every OS |
| `gltf-validate/` | Khronos glTF validator wrapper: `cd tools/gltf-validate && npm ci && node validate.mjs FILE.glb` |

## build.py

Plain Python 3.10+ (standard library only). Needs on PATH: `cmake` 3.28+, `ninja`, `go`, `godot` (or set `GODOT`), and `git` for the first GUT install. Windows native builds run from a Visual Studio x64 developer prompt; Android needs `ANDROID_NDK_HOME`; iOS builds on macOS.

| Command | Does |
| --- | --- |
| `assets [--check]` | Generates the sample spaces and avatars (not committed) and copies plaza into `client/spaces/`. `--check` fails if a committed `space.json` is stale |
| `native [-t TARGET] [--release]` | Builds the GDExtension into `client/bin/`. Targets: `linux-x64`, `windows-x64`, `macos`, `android-arm64`, `ios-arm64` (default: this machine). Debug in `build/TARGET`, release in `build/TARGET-release` |
| `test [core\|gut\|go\|all] [--race]` | Catch2 (core + protocol round-trips), GUT (installs the pinned GUT, generates assets, builds wsd for the room tests), Go (gofmt, vet, tests for server, proto/go, tools/loadbot). Extra GUT args after `--`, e.g. `test gut -- -gselect=test_portals` |
| `fuzz [--seconds N]` | libFuzzer run of each parser (clang; Linux needs `libclang-rt-18-dev`) |
| `export windows\|android\|ios [--release] [--skip-native]` | Builds the library, then exports the app to `export/` |
| `server [--all]` | Builds wsd into `build/wsd/` (`--all`: linux, windows, darwin on amd64 and arm64) |
| `proto [--check]` | Regenerates Go and C++ code from `proto/webspace.fbs` with the pinned flatc (downloaded on first use) |

Go code is one workspace (`go.work` at the root), so `go test ./server/... ./proto/go/... ./tools/loadbot/...` also works from the root.

