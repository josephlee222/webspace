#!/usr/bin/env bash
# Runs all GUT tests headless. Exits non-zero if any test fails.
# Usage: tools/run-gut.sh [extra gut args]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
"$root/tools/setup-gut.sh"
# Sample spaces and avatars are generated, not committed.
"$root/tools/gen-assets.sh" >/dev/null
godot --headless --path "$root/client" --import >/dev/null 2>&1 || true
godot --headless --path "$root/client" -s res://addons/gut/gut_cmdln.gd \
  -gdir=res://tests -ginclude_subdirs -gexit "$@"
