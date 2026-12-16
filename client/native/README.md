# client/native

C++20 GDExtension for 3D Webspace.

| Folder | Rule |
| --- | --- |
| `core/` | Plain C++20. Never includes Godot headers, so it can be unit-tested and reused. |
| `core/tests/` | Catch2 tests for `core/`. |
| `core/fuzz/` | libFuzzer targets for parsers of untrusted input (`-DWEBSPACE_FUZZ=ON`, clang). |
| `bindings/` | Thin Godot-facing classes that wrap `core/`. Built against godot-cpp. |

Core modules: `url` (address bar and URL rules), `sha256`, `manifest` (space.json v1, yyjson),
`cache` (content-addressed AssetCache), `download` (Downloader over the `HttpTransport` interface in
`http.hpp`; the bindings implement it with Godot's HTTPClient). GDScript sees them as `WebspaceUrl`,
`WebspaceManifest` and `AssetDownloader`.

Build output goes to `client/bin/`, where `webspace.gdextension` expects it.

## Build and test (desktop)

```
cmake -S client/native -B build/native -G Ninja -DCMAKE_BUILD_TYPE=Debug
cmake --build build/native
ctest --test-dir build/native --output-on-failure
```

Core-only (fast, no godot-cpp download): add `-DWEBSPACE_BUILD_BINDINGS=OFF`.

Fuzzing (Linux, needs `libclang-rt-18-dev`):

```
CC=clang CXX=clang++ cmake -S client/native -B build/fuzz -G Ninja -DWEBSPACE_FUZZ=ON \
  -DWEBSPACE_BUILD_BINDINGS=OFF -DWEBSPACE_BUILD_TESTS=OFF
cmake --build build/fuzz
build/fuzz/core/fuzz/fuzz_manifest -max_total_time=60 client/native/core/fuzz/corpus/manifest
```

Note: running libFuzzer on the corpus folder adds new inputs to it; copy it first, as CI does.

## Presets

`CMakePresets.json` has a debug and a release preset for each target. Build output lands in `client/bin/` with the names `webspace.gdextension` expects.

| Preset | Host | Output |
| --- | --- | --- |
| `windows-x64-*` | Windows (run from a VS x64 developer prompt) | `libwebspace.windows.<target>.x86_64.dll` |
| `android-arm64-*` | any; needs `ANDROID_NDK_HOME` (NDK 29.0.14206865) | `libwebspace.android.<target>.arm64.so` |
| `ios-arm64-*` | macOS with Xcode | `libwebspace.ios.<target>.arm64.a` (static) |
| `macos-*` | macOS (dev only) | `libwebspace.macos.<target>.universal.dylib` |
| `linux-x64-*` | Linux (dev only) | `libwebspace.linux.<target>.x86_64.so` |

```
cd client/native
cmake --preset android-arm64-release
cmake --build --preset android-arm64-release
```
