#!/usr/bin/env bash
# Generates every build-time asset that is not committed (binary glTF):
# sample spaces and the built-in avatars. Fast and idempotent; run it after
# cloning and before opening the Godot project, running tests or exporting.
# Each generator is plain Python 3.10+ (standard library only), so on Windows
# without bash run the same python commands directly.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
py="$(command -v python3 || command -v python)"
for gen in "$root"/samples/*/generate.py; do "$py" "$gen"; done
# Bundle plaza with the app (res://spaces/plaza) so exported builds can open
# it offline; scene.glb.import keeps it as a raw file for SpaceLoader.
mkdir -p "$root/client/spaces/plaza"
cp "$root/samples/plaza/scene.glb" "$root/samples/plaza/space.json" "$root/client/spaces/plaza/"
"$py" "$root/client/avatar/models/generate.py"
