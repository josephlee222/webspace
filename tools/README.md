# tools

| Tool | Job |
| --- | --- |
| `gen-proto.sh` | Regenerate Go and C++ code from `proto/webspace.fbs` (`--check` in CI) |
| `setup-gut.sh`, `run-gut.sh` | Install and run the GUT test runner for the Godot client |
| `gen-assets.sh` | Generates every asset that is not committed (sample spaces, avatars). Run after cloning |
| `gltfgen/gltfgen.py` | Shared helpers for the Python glTF generators: meshes, primitives, PNG, GLB writer. Standard library only, byte-identical output on every OS |
| `gltf-validate/` | Khronos glTF validator wrapper: `cd tools/gltf-validate && npm ci && node validate.mjs FILE.glb` |
