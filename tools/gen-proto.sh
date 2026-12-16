#!/usr/bin/env bash
# Regenerates Go and C++ code from proto/webspace.fbs with the pinned flatc.
#   tools/gen-proto.sh           regenerate in place
#   tools/gen-proto.sh --check   fail if generated code is out of date (CI)
# Set FLATC=/path/to/flatc to use your own binary (must be the pinned version).
set -euo pipefail

FLATC_VERSION="26.12.11"   # keep in sync with VERSIONS.md
root="$(cd "$(dirname "$0")/.." && pwd)"
schema="$root/proto/webspace.fbs"

find_flatc() {
  if [ -n "${FLATC:-}" ]; then echo "$FLATC"; return; fi
  local cache="${XDG_CACHE_HOME:-$HOME/.cache}/webspace/flatc-$FLATC_VERSION"
  local exe="$cache/flatc"
  case "$(uname -s)" in
    Linux*)  asset="Linux.flatc.binary.g++-13.zip" ;;
    Darwin*) asset="Mac.flatc.binary.zip" ;;
    MINGW*|MSYS*|CYGWIN*) asset="Windows.flatc.binary.zip"; exe="$cache/flatc.exe" ;;
    *) echo "unsupported OS: $(uname -s)" >&2; exit 1 ;;
  esac
  if [ ! -x "$exe" ]; then
    mkdir -p "$cache"
    curl -sSLf -o "$cache/flatc.zip" \
      "https://github.com/google/flatbuffers/releases/download/v$FLATC_VERSION/$asset"
    (cd "$cache" && unzip -q -o flatc.zip && chmod +x flatc* && rm flatc.zip)
  fi
  echo "$exe"
}

flatc="$(find_flatc)"
have="$("$flatc" --version | awk '{print $3}')"
if [ "$have" != "$FLATC_VERSION" ]; then
  echo "flatc $have found, need $FLATC_VERSION" >&2; exit 1
fi

generate() {  # $1 = output root
  "$flatc" --go --go-namespace wsproto -o "$1/proto/go" "$schema"
  gofmt -w "$1/proto/go/wsproto"   # keep generated Go gofmt-clean for CI
  "$flatc" --cpp --scoped-enums --cpp-std c++17 \
    -o "$1/proto/cpp/include/webspace/proto" "$schema"
}

if [ "${1:-}" = "--check" ]; then
  tmp="$(mktemp -d)"; trap 'rm -r "$tmp"' EXIT
  generate "$tmp"
  diff -r "$tmp/proto/go/wsproto" "$root/proto/go/wsproto"
  # Only the generated header: hand-written headers (quant.hpp) live beside it.
  diff "$tmp/proto/cpp/include/webspace/proto/webspace_generated.h" \
    "$root/proto/cpp/include/webspace/proto/webspace_generated.h"
  echo "generated protocol code is up to date"
else
  generate "$root"
  echo "regenerated proto/go/wsproto and proto/cpp/include/webspace/proto"
fi
