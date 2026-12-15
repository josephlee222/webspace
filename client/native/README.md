# client/native

C++20 GDExtension for 3D Webspace.

| Folder | Rule |
| --- | --- |
| `core/` | Plain C++20. Never includes Godot headers, so it can be unit-tested and reused. |
| `core/tests/` | Catch2 tests for `core/`. |
| `bindings/` | Thin Godot-facing classes that wrap `core/`. Built against godot-cpp. |

Build output goes to `client/bin/`, where `webspace.gdextension` expects it.

## Build and test (desktop)

```
cmake -S client/native -B build/native -G Ninja -DCMAKE_BUILD_TYPE=Debug
cmake --build build/native
ctest --test-dir build/native --output-on-failure
```

Core-only (fast, no godot-cpp download): add `-DWEBSPACE_BUILD_BINDINGS=OFF`.
