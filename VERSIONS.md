# Pinned versions

Every toolchain and dependency version used by the project. Upgrade only in a dedicated PR that changes this file and the matching build file in the same commit.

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
| iOS | min version | 16.0 | `client/export_presets.cfg`, CMake preset |
| Samples | Python (generators, stdlib only) | 3.10+ (CI 3.13) | `samples/*/generate.py`, `.github/workflows/server.yml` |
| Samples | Khronos glTF validator | 2.0.0-dev.3.10 | `tools/gltf-validate/package.json` |
| Server | Go | 1.27, toolchain go1.27.5 (raise the patch when `build.py vulncheck` finds a standard-library advisory) | `toolchain` in `server/go.mod`, `proto/go/go.mod`, `tools/loadbot/go.mod`, `go.work`; `golang:1.27.5` in `deploy/*Dockerfile`, `server/Dockerfile`; CI reads `server/go.mod` |
| Server checks | govulncheck | v1.11.0 | `tools/build.py` (`GOVULNCHECK_VERSION`) |
| Protocol | FlatBuffers (`flatc` + runtime libs) | v26.12.11 | `tools/build.py`, `proto/go.mod`, CMake |
| Mesh decode (M5) | meshoptimizer (decoder sources only) | v1.3 (commit 9e1f07b) | `client/native/core/CMakeLists.txt` |
| Space packing (M5) | gltfpack (release binaries, sha256-pinned) | 1.3 | `tools/build.py` |
| City image (M5) | gltfpack built from source: meshoptimizer 9e1f07b + zeux/basis_universal 88e813c | 1.3 | `deploy/city.Dockerfile` |
| UI font (M6) | Varela Round (SIL OFL 1.1), from google/fonts `ofl/varelaround`, sha256 e1e47eb6… | 2023 release | `client/ui/fonts/` |
| UI icons (M6) | Lucide (ISC), copied from `lucide-static` | 1.93.0 | `client/ui/icons/`, `client/ui/icons.gd` |
| Server HTTPS (M6) | golang.org/x/crypto (acme/autocert) | v0.62.0 | `server/go.mod` |
| ACME test CA (M6) | Pebble, built with `go install` | v2.8.0 | `tools/build.py` (`PEBBLE_VERSION`) |
| Crypto | Monocypher | 4.0.2 | `client/native/core/CMakeLists.txt` |
| CI runners | GitHub Actions | `ubuntu-24.04`, `windows-2025`, `macos-15` | `.github/workflows/` |
| CI lint | actionlint | v1.7.12 | `.github/workflows/ci.yml` (`ACTIONLINT_VERSION`) |
