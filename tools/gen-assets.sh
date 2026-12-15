#!/usr/bin/env bash
# Generates every build-time asset that is not committed (binary glTF):
# sample spaces and the built-in avatars. Fast and idempotent; run it after
# cloning and before opening the Godot project, running tests or exporting.
# Each generator is plain Python 3.10+ (standard library only), so on Windows
# without bash run the same python commands directly.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
py="$(command -v python3 || command -v python)"
"$py" "$root/samples/plaza/generate.py"
"$py" "$root/client/avatar/models/generate.py"
