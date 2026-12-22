#!/usr/bin/env python3
"""One entry point for building and testing 3D Webspace.

Plain Python 3.10+ (standard library only), so it runs the same on Windows,
macOS and Linux without bash or make.

    python tools/build.py assets [--check] [--city]
                                                  generate sample spaces + avatars
    python tools/build.py native [-t TARGET] [--release]
                                                  build the GDExtension into client/bin
    python tools/build.py test [core|gut|go|all] [--race] [--shards N]
                                                  run tests (default: all); --shards N
                                                  runs GUT in N parallel processes
    python tools/build.py fuzz [--seconds 60]     libFuzzer run of the parsers (clang)
    python tools/build.py export TARGET [--release] [--skip-native]
                                                  export the app to export/TARGET/
    python tools/build.py server [--all]          build wsd into build/wsd/
    python tools/build.py proto [--check]         regenerate protocol code
    python tools/build.py pack [SPACE...] [-o OUT]
                                                  pack spaces (meshopt + KTX2) into build/packed/
    python tools/build.py web [--release]         build the app for browsers; the next wsd
                                                  build carries it
    python tools/build.py looks [SPACE...]        compare how spaces look in a browser with the app
    python tools/build.py web-test                play the plaza from a link in Chromium
    python tools/build.py smoke [--apk APK]       run an Android APK on a connected emulator
                                                  (export android-emulator first)
    python tools/build.py theme                   regenerate client/ui/theme.tres from the
                                                  design tokens (UiTokens, ThemeBuilder)
    python tools/build.py package WHAT...         release files into dist/ (windows, android,
                                                  ios, server) plus dist/SHA256SUMS
    python tools/build.py crash-test              force a crash and check the next start
                                                  writes a crash report
    python tools/build.py admin-test [--out DIR]  Chromium smoke test of the wsd admin page,
                                                  empty and busy, desktop and phone widths
    python tools/build.py compat [--old X.Y.Z] [--only old-app|old-server]
                                                  the last v0.1 app against the new wsd and
                                                  spaces, and the new app against the old wsd
    python tools/build.py docs                    check the docs (links, index, page template,
                                                  commands named, VERSIONS.md)
    python tools/build.py load [NAME...] [--seconds N]
                                                  load tests: bots against a local wsd, with
                                                  limits; no name lists them
    python tools/build.py vulncheck               known vulnerabilities in the wsd and loadbot builds
    python tools/build.py ci-times [--runs N]     median wall time of each CI workflow's recent runs
    python tools/build.py version [--check]       print the app version (VERSION or the tag)

Targets: linux-x64, windows-x64, macos, android-arm64, android-x86_64
(emulator debug builds), ios-arm64, web (the CMake
configure presets in client/native/CMakePresets.json). The default is this
machine. Debug builds go to build/<target>, release builds to
build/<target>-release.

Tools it expects on PATH: cmake (3.28+), ninja, go, and godot (or set GODOT
to the editor binary). Windows native builds need an MSVC developer prompt;
Android needs ANDROID_NDK_HOME.
"""

from buildkit.cli import main

if __name__ == "__main__":
    main(__doc__)
