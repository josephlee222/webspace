#!/usr/bin/env bash
# Runs all GUT tests headless. Exits non-zero if any test fails.
# Usage: tools/run-gut.sh [extra gut args]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
"$root/tools/setup-gut.sh"
# Sample spaces are generated, not committed; tests load them from samples/.
python3 "$root/samples/plaza/generate.py" >/dev/null
godot --headless --path "$root/client" --import >/dev/null 2>&1 || true
godot --headless --path "$root/client" -s res://addons/gut/gut_cmdln.gd \
  -gdir=res://tests -ginclude_subdirs -gexit "$@"
