#!/bin/sh
# For the Docker images: puts the browser app into this folder's app/ unless
# the build context brought it (a release's does). Building it takes a compiler
# and Godot, so an image built straight from the repository, as Coolify does,
# gets the newest one main's checks built and tried. Without a network the
# image is built all the same, with a wsd that offers only the installed app.
set -eu
cd "$(dirname "$0")/app"
if [ -f pack.json ]; then
    echo "browser app: from the build context"
    exit 0
fi
part="$(mktemp)"
if curl -fsSL --retry 3 --retry-delay 2 -o "$part" "$WEB_APP" && tar -xf "$part"; then
    echo "browser app: from $WEB_APP"
else
    find . -type f ! -name .gitignore -delete
    echo "note: no browser app at $WEB_APP, building wsd without it"
fi
rm -f "$part"
