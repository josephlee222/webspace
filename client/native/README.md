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

## Build and test

```
python tools/build.py native [-t TARGET] [--release]   # library into client/bin
python tools/build.py test core                        # Catch2: core + protocol round-trips
python tools/build.py fuzz --seconds 60                # libFuzzer (clang)
```

Core-only by hand (fast, no godot-cpp download): `cmake -S client/native -B build/core -G Ninja -DWEBSPACE_BUILD_BINDINGS=OFF`.

## Presets

`CMakePresets.json` has one configure preset per target (debug); `build.py native --release` reuses it with release settings in `build/TARGET-release`. Build output lands in `client/bin/` with the names `webspace.gdextension` expects.

| Preset | Host | Output |
| --- | --- | --- |
| `windows-x64` | Windows (run from a VS x64 developer prompt) | `libwebspace.windows.<target>.x86_64.dll` |
| `android-arm64` | any; needs `ANDROID_NDK_HOME` (NDK 29.0.14206865) | `libwebspace.android.<target>.arm64.so` |
| `ios-arm64` | macOS with Xcode | `libwebspace.ios.<target>.arm64.a` (static) |
| `macos` | macOS (dev only) | `libwebspace.macos.<target>.universal.dylib` |
| `linux-x64` | Linux (dev only) | `libwebspace.linux.<target>.x86_64.so` |

```
python tools/build.py native -t android-arm64 --release
```
