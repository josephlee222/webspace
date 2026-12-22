# Pinned versions

Every toolchain and dependency version used by the project. Upgrade only in a dedicated PR that changes this file and the matching build file in the same commit; `python tools/build.py docs` fails when the two disagree. Dependabot opens those PRs weekly for GitHub Actions, Go modules, npm and pip.

| Area | Tool / library | Pinned version | Where it is set |
| --- | --- | --- | --- |
| Engine | Godot | 4.8-stable | `client/project.godot` (`config/features`), CI `GODOT_VERSION` |
| Native bindings | godot-cpp | 10.0.1-stable, `GODOTCPP_API_VERSION=4.8` | `client/native/CMakeLists.txt` |
| Native build | CMake | 3.28 minimum | `client/native/CMakeLists.txt` |
| Native build | Ninja | any 1.11+ | CI |
| C++ standard | C++20 | n/a | `client/native/CMakeLists.txt` |
| Native tests | Catch2 | v3.16.1 | `client/native/CMakeLists.txt` |
| GDScript tests | GUT | v9.7.1 | `client/addons/gut` (installed by `tools/build.py test gut`) |
| Android | NDK | 29.0.14206865 (r29, matches Godot 4.8) | CI `ANDROID_NDK_VERSION` |
| Android | JDK, build-tools | 17, 36.1.0 | CI |
| Android | min SDK / target SDK | 24 / 36 (Godot 4.8 template defaults; raising min SDK needs a Gradle build) | Godot export template |
| Web | Emscripten (the version of Godot 4.8's web templates; sha256-pinned) | 6.0.12 | `tools/buildkit/emscripten.py` |
| iOS | min version | 16.0 | `client/export_presets.cfg`, CMake preset |
| Samples and tools | Python | 3.10+ (CI 3.13; Docker images `python:3.15-slim`) | `samples/*/generate.py`, `.github/workflows/`, `deploy/Dockerfile` |
| Voxel kit | numpy | 2.5.5 (sample bytes depend on it) | `tools/gltfgen/requirements.txt` |
| GDScript lint | gdtoolkit (gdlint) | 4.8.0 | `tools/requirements.txt` |
| Admin page and web app tests | playwright (Python; drives the runner's Chrome) | 1.63.0 | `tools/requirements-admin.txt` |
| Web app tests | PyNaCl (Python; the app's side of a browser's code) | 1.6.2 | `tools/requirements-admin.txt` |
| Web app packing | brotli (Python) | 1.2.1 | `tools/requirements-web.txt` |
| Samples | Khronos glTF validator (`gltf-validator`) | 2.0.0-dev.3.10 | `tools/gltf-validate/package.json` |
| Server | Go | 1.27, toolchain go1.27.5 (raise the patch when `build.py vulncheck` finds a standard-library advisory) | `toolchain` in `server/go.mod`; `golang:1.27.5` in `deploy/Dockerfile`, `server/Dockerfile`; CI reads `server/go.mod` |
| Server checks | govulncheck | v1.11.0 | `tools/buildkit/server.py` (`GOVULNCHECK_VERSION`) |
| Protocol | FlatBuffers (`flatc` + runtime libs) | v26.12.11 | `tools/buildkit/proto.py`, `server/go.mod`, CMake |
| Mesh decode | meshoptimizer (decoder sources only) | v1.3 (commit 9e1f07b) | `client/native/core/CMakeLists.txt` |
| Space packing | gltfpack (release binaries, sha256-pinned; built from `deploy/Dockerfile`'s commits on hosts with none, e.g. Linux arm64) | 1.3 | `tools/buildkit/spaces.py`, `deploy/Dockerfile` |
| Hosting images | gltfpack built from source: meshoptimizer 9e1f07b + zeux/basis_universal 88e813c | 1.3 | `deploy/Dockerfile` |
| UI font | Varela Round (SIL OFL 1.1), from google/fonts `ofl/varelaround`, sha256 e1e47eb6… | 2023 release | `client/ui/fonts/` |
| UI symbols | DejaVu Sans, cut down to 100 arrows, shapes and marks with fonttools `pyftsubset` | 2.37 | `client/ui/fonts/Symbols.ttf` |
| UI icons | Lucide (ISC), copied from `lucide-static` | 1.94.0 | `client/ui/icons/`, `client/ui/icons.gd` (icons added before v0.3 came from 1.93.0) |
| Server HTTPS | golang.org/x/crypto (acme/autocert) | v0.62.0 | `server/go.mod` |
| ACME test CA | Pebble, built with `go install` | v2.8.0 | `tools/buildkit/server.py` (`PEBBLE_VERSION`) |
| Crypto | Monocypher | 4.0.2 | `client/native/core/CMakeLists.txt` |
| Client QR codes (a browser's code for the app) | qrcodegen (nayuki QR Code generator, C version) | 1.8.0 (commit 720f62b) | `client/native/core/CMakeLists.txt` |
| Native JSON | yyjson | 0.13.0 (commit 138b4a7) | `client/native/core/CMakeLists.txt` |
| Server WebSocket | github.com/coder/websocket | v1.8.16 | `server/go.mod` |
| Server config | github.com/BurntSushi/toml | v1.6.0 | `server/go.mod` |
| Server saved data | go.etcd.io/bbolt, golang.org/x/sys (indirect) | v1.5.1, v0.51.0 | `server/go.mod` |
| Server Brotli (the web app for clients that ask for it unpacked) | github.com/andybalholm/brotli | v1.3.0 | `server/go.mod` |
| Server QR codes (admin invite links) | rsc.io/qr | v0.2.0 | `server/go.mod` |
| Server HTTP | golang.org/x/net, golang.org/x/text (indirect) | v0.65.0, v0.45.0 | `server/go.mod` |
| CI runners | GitHub Actions | `ubuntu-24.04`, `ubuntu-24.04-arm`, `windows-2025`, `macos-15` | `.github/workflows/` |
| Self-hosted CI runner | myoung34/github-runner (Ubuntu 24.04) | 2.339.1-ubuntu-noble | `tools/ci-runner/Dockerfile` |
| CI lint | actionlint | v1.7.12 | `.github/workflows/ci.yml` (`ACTIONLINT_VERSION`) |
| CI compiler cache | sccache | 0.21.0 | `.github/actions/setup-sccache/action.yml` (`VERSION`) |
| Compatibility run | the last release, built from its tag | 0.3.1 | `tools/buildkit/compat.py` (`COMPAT_OLD`) |
