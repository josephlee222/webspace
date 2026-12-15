#!/usr/bin/env bash
# Installs the pinned GUT version into client/addons/gut (git-ignored).
# Usage: tools/setup-gut.sh
set -euo pipefail
GUT_VERSION="v9.7.1"   # keep in sync with VERSIONS.md
root="$(cd "$(dirname "$0")/.." && pwd)"
dest="$root/client/addons/gut"
if [ -f "$dest/.version" ] && [ "$(cat "$dest/.version")" = "$GUT_VERSION" ]; then
  echo "GUT $GUT_VERSION already installed"; exit 0
fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git clone -q --depth 1 --branch "$GUT_VERSION" https://github.com/bitwes/Gut.git "$tmp/Gut-src"
rm -rf "$dest"
mkdir -p "$(dirname "$dest")"
mv "$tmp"/Gut-*/addons/gut "$dest"
echo "$GUT_VERSION" > "$dest/.version"
echo "Installed GUT $GUT_VERSION to $dest"
