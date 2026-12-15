# tools

| Tool | Job |
| --- | --- |
| `gen-proto.sh` | Regenerate Go and C++ code from `proto/webspace.fbs` (`--check` in CI) |
| `setup-gut.sh`, `run-gut.sh` | Install and run the GUT test runner for the Godot client |
| `gltf-validate/` | Khronos glTF validator wrapper: `cd tools/gltf-validate && npm ci && node validate.mjs FILE.glb` |
