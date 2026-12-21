# tools

| Tool | Job |
| --- | --- |
| `build.py` | The one build entry point (below) |
| `gltfgen/gltfgen.py` | Shared helpers for the Python glTF generators: meshes, primitives, PNG, GLB writer. Standard library only, byte-identical output on every OS |
| `gltfgen/` voxel kit | Grids, brushes and patterns, sources for `wsd build`, `.vox` import, voxel characters (people from parts for the built-in avatars, Mabel, the hen) ([docs/voxel-spaces.md](../docs/voxel-spaces.md#the-voxel-kit-generators)). Needs the pinned numpy in `gltfgen/requirements.txt`, which `build.py` installs when it is missing |
| `shots/` | Godot script behind `build.py shots` |
| `gltf-validate/` | Khronos glTF validator wrapper: `cd tools/gltf-validate && npm ci && node validate.mjs FILE.glb`. KTX2 images (which the validator cannot read) are checked for a KTX2 header instead |
| `icon/make_icons.py` | Draws the Android adaptive and themed launcher icon layers into `client/icon/` (needs Pillow). The PNGs are committed; rerun after changing the drawing |
| `ci-runner/` | Self-hosted GitHub Actions runner image and compose file for the Linux arm64 checks ([ci-runner/README.md](ci-runner/README.md)) |
| `pack/pack.py` | Packs a space folder for delivery: gltfpack (meshopt geometry, KTX2/BasisU textures) on every `.glb` the manifest names, OMI extensions put back, `space.json` hashes updated. Run it through `build.py pack` |

## build.py

Plain Python 3.10+ (standard library only; `lint` also needs gdtoolkit from `requirements.txt`). Needs on PATH: `cmake` 3.28+, `ninja`, `go`, `godot` (or set `GODOT`), and `git` for the first GUT install. Windows native builds run from a Visual Studio x64 developer prompt; Android needs `ANDROID_NDK_HOME`; iOS builds on macOS.

| Command | Does |
| --- | --- |
| `assets [--check] [--city]` | Generates the sample spaces and avatars (not committed) and copies the bundled sample (`webspace/bundled_sample` in `client/project.godot`, the plaza by default) into `client/spaces/sample/` (`export` puts its packed copy there instead). `--check` fails if a committed `space.json` is stale. `--city` adds the heavy city sample (340 MB). Installs numpy for the voxel kit first when it is missing |
| `native [-t TARGET] [--release]` | Builds the GDExtension into `client/bin/`. Targets: `linux-x64`, `windows-x64`, `macos`, `android-arm64`, `android-x86_64` (emulator debug), `ios-arm64` (default: this machine). Debug in `build/TARGET`, release in `build/TARGET-release`. Android libraries are checked for 16 KB page alignment (Google Play) with the NDK's `llvm-readelf` |
| `test [core\|gut\|go\|py\|logic\|samples\|all] [--race] [--shards N] [--shard K/N] [--record-durations] [--city]` | unittest for the generator kit (`tools/gltfgen/tests`) and the docs check (`tools/tests`), Catch2 (core + protocol round-trips), GUT (installs the pinned GUT, generates and packs assets, builds wsd for the room tests), Go (gofmt, vet, tests for server, proto/go, tools/loadbot), logic (generates the samples, then runs every `samples/*/logic/tests/*.json` with `wsd logic test`; Neon City's only with `--city`, alone, after `python3 samples/city/generate.py`), samples (generates the samples, runs `wsd validate` on each one and each packed copy in `build/packed`, the Go tests with the `samples` build tag, and the logic scripts; `go` never reads `samples/`; `all` runs it instead of `logic`). Extra GUT args after `--`, e.g. `test gut -- -gselect=test_portals`. `--shards N` runs GUT in N processes at once (scripts split by the times in `client/tests/durations.json`, longest first; each process has its own `user://` folder and port range); `--shard K/N` runs one of them; `--record-durations` rewrites `durations.json` from the run. The merged JUnit report is `build/gut/junit.xml` |
| `fuzz [--seconds N]` | libFuzzer run of each parser (clang; Linux needs `libclang-rt-18-dev`). Every target runs; inputs that crash one are kept in `build/fuzz/crashes/<target>/` (CI uploads them as `fuzz-crashes`). Add one to `client/native/core/fuzz/corpus/<name>/` with the fix, so it stays a regression test |
| `export windows\|android\|android-emulator\|ios [--release] [--skip-native]` | Builds the library, then exports the app to `export/`. Windows and Android bake shaders, which needs Vulkan on a display (Linux: `xvfb-run` + `mesa-vulkan-drivers`); `WEBSPACE_NO_BAKE=1` skips that. Android first compiles the app's Java helpers (`client/platform/android`) with `javac` (JDK 17+) against the newest `android.jar` in `ANDROID_HOME` (or `WEBSPACE_ANDROID_JAR`) |
| `smoke [--apk APK] [--timeout S]` | Installs an APK (default: the `android-emulator` export) on the connected emulator or phone with `adb`, opens the bundled plaza, waits for `webspace: space ready` in logcat, saves a screenshot to `export/smoke/`, and fails on GDExtension or script errors |
| `server [--all]` | Builds wsd into `build/wsd/` (`--all`: linux, windows, darwin on amd64 and arm64) |
| `pack [SPACE...] [-o OUT]` | Packs space folders (default: `samples/*`) into `build/packed/NAME/` with the pinned gltfpack (downloaded on first use; built from the pinned sources with git and CMake where there is no release binary, e.g. Linux arm64; set `GLTFPACK` for another binary) |
| `package windows\|android\|ios\|server` | Release files into `dist/`, named with the version: the Windows zip, Android APK and App Bundle, iOS Xcode project zip (run `export TARGET --release` first; `export android-aab` makes the bundle), and wsd archives for 6 OS/arch pairs; then `dist/SHA256SUMS` |
| `checksums [FOLDER]` | Writes `SHA256SUMS` for a folder of release files |
| `version [--check \| --set X.Y.Z \| --bump patch\|minor\|major]` | Prints the app version: `WEBSPACE_VERSION` (a `v0.1.0` tag) or `VERSION`. `--check` fails when they differ. `--set`/`--bump` write a new version to `VERSION`, `project.godot` and the preset version names (a release bump). Exports stamp the version into every preset and `project.godot` |
| `release-gate [--wait MIN]`, `release-libs` | Release workflow only (GitHub API through `gh`): refuse while main's latest checks are red (waiting for running ones), and find release libraries main's checks built from the same sources so the release can skip building them |
| `ci-times [--runs N] [--alert]` | Median and slowest wall time (first job start to last job end) of each workflow's last N green pull request and main runs, from the GitHub API through `gh`. `--alert` (the weekly `alerts.yml` run) opens an issue labelled `ci-slow` when client pull requests take over 5 minutes, and closes it when they are back under |
| `vulncheck` | Builds wsd and the load bot and scans the binaries with the pinned govulncheck for known vulnerabilities in the Go standard library and modules (vuln.go.dev). A finding in the standard library means: raise the `toolchain` line in the go.mod files and `go.work` (and VERSIONS.md) |
| `main-alert --run-id ID [--dry-run]` | CI only (`alerts.yml`): after a run on main, opens one issue per red workflow (label `main-red`), comments on it while it stays red, and closes it when the workflow is green again |
| `admin-test [--out DIR]` | Opens the wsd admin page in Chromium (`tools/admin_smoke.py`, Playwright from `tools/requirements-admin.txt`; `WEBSPACE_CHROME` picks a Chrome or Chromium binary, otherwise Playwright's own) on an empty and then a busy server (load bots in the plaza and farm, one report), at desktop and phone widths: signs in, visits every tab, opens a room, a person and the ban sheet, sends a message to everyone, logs out. Fails on a console error, an uncaught exception, a failed request or sideways scrolling; screenshots go to `build/admin-test/` (CI uploads them as `admin-screens`) |
| `crash-test` | Starts the client with `--crash-test` (a real crash), starts it again, and fails unless a crash report was written |
| `compat [--old X.Y.Z] [--only old-app\|old-server]` | Builds the last release (default 0.2.1) from its tag in `build/compat/` and checks both directions against the packed current samples: that app (running `tools/compat/test_compat_old_app.gd`) against the new wsd with new load bots in the plaza, and this app (`client/tests/test_compat_old_server.gd`) against that release's wsd ([docs/compatibility.md](../docs/compatibility.md)) |
| `gallery [-o OUT]` | Renders the UI kit gallery at phone and desktop sizes, UI size 0.8 and 1.5, in every scheme (default `build/gallery/`), and fails on touch-size, clipped-text, accessible-name or focus problems. Needs a display; on Linux without one it uses `xvfb-run` |
| `portraits [--size PX]` | Renders the built-in avatars' portraits (head and shoulders) into `client/avatar/portraits/<name>.png` for Settings > You. Plain git; run again when an avatar changes. Vulkan, like `shots` |
| `shots [SPACE...] [-o OUT] [--size WxH] [--thumbnails] [--hours H,H] [--people SPACE:VIEW]` | Renders sample spaces (names under `samples/`, or folders with `generate.py` or `voxspace.json`) from their cameras (`SpaceScene.view`, `views` in voxspace.json) with the app's loader and lighting, Mobile renderer on Vulkan, into `build/shots/`, with triangles and draw calls per view (shadow passes included). `--thumbnails` also saves each space's first view as `<space>/thumbnail.png` (320 x 180, plain git) and rebuilds its `space.json`, which then lists it. `--hours 13,17.6,21` renders spaces with a skybox at those hours too (`<view>-h17_6.png`; [docs/sky.md](../docs/sky.md)). `--people plaza:lobby` (repeatable) renders that view again with the four built-in avatars standing in front of the camera, near (`<view>-people.png`) and 14 m away with their far copies (`<view>-people-far.png`); CI's pictures include the plaza's. Needs the host library (`native`); Linux without a display uses `xvfb-run` and a Vulkan driver (`mesa-vulkan-drivers`) |
| `screens [--update] [--only TEXT] [--shards N] [-o OUT]` | Renders every screen fixture state (`client/tests/screens/screen_fixtures.gd`) at phone and desktop sizes and compares each picture with its baseline in `client/tests/screens/baseline/`. Fails on any change and writes `build/screens/report.html` (baseline, new picture, changed pixels). `--update` writes the new pictures as baselines instead; commit them with the change. `--shards N` renders in N processes at once (each its own `xvfb-run` display and `user://` folder). Needs a display (`xvfb-run` on Linux) and the Linux library |
| `new-space DIR [--title T] [--size M] [--voxel V] [--force]` | Starts a voxel space (docs/voxel-spaces.md): writes the starter source (`voxspace.json`, `voxels/*.vox`, README, .gitignore) into DIR and builds it |
| `space DIR... [--check]` | Builds voxel space sources into `scene.glb` + `space.json` and logic files with `wsd build`; `--check` fails if a committed `space.json` is stale. wsd is built here (needs Go) unless `WSD_BIN` names a binary. `assets` and `shots` build every sample the same way |
| `rounding` | Compiles wsd's voxel builder for arm64, ppc64le, s390x and riscv64 and fails on fused multiply-adds, which would make those build other bytes than x64 ([docs/voxel-spaces.md](../docs/voxel-spaces.md#building-with-wsd)) |
| `new-screen NAME [--layer L]` | Scaffolds a screen (docs/ui.md, Adding a screen): `client/screens/NAME/` with its view (`Screen`) and model (`ScreenModel`), a route in `client/app/routes.gd` and a GUT test |
| `lint` | `gdlint` with `client/gdlintrc` (install the pinned gdtoolkit: `pip install -r tools/requirements.txt`), then the UI structure rules `UiLint`, `ArchLint` and `StringLint` (built sentences translate their template), and fails while the translation template is stale |
| `strings [--update]` | Checks the translation template `client/i18n/messages.pot` against the UI scripts; `--update` rewrites it (commit it with the change). docs/ui.md, Text and translation |
| `theme` | Regenerates `client/ui/theme.tres` from `client/ui/tokens.gd` with `ThemeBuilder` (dark scheme). Run it after changing tokens or the builder; a GUT test fails if the file is stale |
| `docs` | Checks the docs (`tools/docs_check.py`): relative links and `#anchors` resolve in every Markdown file, every page in `docs/` is on its index and follows the page template ([docs/README.md](../docs/README.md#writing-a-page)), every `build.py` command a doc names exists, and [VERSIONS.md](../VERSIONS.md) names every version the build files pin. CI runs it in the `ci` workflow |
| `proto [--check]` | Regenerates Go and C++ code from `proto/webspace.fbs` with the pinned flatc (downloaded on first use) |

C++ builds (`native`, `test core`, `fuzz`, `export`) go through a compiler cache when one is on PATH: `sccache` first, then `ccache`, so a rebuild only compiles what changed. `WEBSPACE_CCACHE=sccache|ccache|none` picks one or turns it off. CI installs a pinned sccache and keeps its cache between runs (`.github/actions/setup-sccache`); pull requests read the cache that main writes. Each target and build type has its own cache (`sccache-<target>[-release]-at-<commit>`), and every job's summary shows its hit count.

## CI

`client.yml` runs these jobs side by side; "Client checks passed" is the one to wait for (`server.yml` has "Server checks passed", `samples.yml` "Sample checks passed"). The Catch2 job also builds the Linux library and wsd once and shares them (artifact `linux-x64-test`) with the GUT, screens, pictures, city and compatibility jobs, which then run side by side; GUT and the screens each use 3 processes on the runner's 4 cores. A red run on main or a nightly run opens an issue (`alerts.yml`).

| Job | Runs |
| --- | --- |
| Catch2, GUT (with the crash test), lint and project import | Every client change |
| Screens match their baselines | Anything a screen can show: client code but GUT scripts and helpers, protocol, the plaza, quiz and gallery samples, the generator kit; every main push |
| Sample pictures and kit gallery | Gallery: as the screens. Sample pictures: samples, generator kit, shots script, runtime, native, avatars, project settings; every main push |
| Platform libraries and exports (Windows, Android) | Pull requests that touch native code, presets or bundled assets; every main push |
| Fuzz | Native core or protocol changes |
| City walk-through | City sample, streaming or packing changes |
| Android emulator | Native, platform, input, preset or project changes |
| Compatibility with the last release (`compat`) | Protocol, server, native, runtime, avatar, sample, packer, load bot or `tools/compat` changes |
| macOS and iOS | Main pushes that touch native code; never on pull requests |
| Everything | Nightly at 03:00 Singapore time (19:00 UTC) and manual runs |

Changes to `tools/build.py`, `.github/actions/` or `client.yml` run every job.

`server.yml` runs Go tests on Linux (x64 and arm64) and Windows for pull requests and adds macOS on main and in its nightly run (19:30 UTC), along with `vulncheck`, so a new advisory shows up within a day. Its load tests and the cross-compile build their own wsd and run beside the Go tests; pull requests build the Docker image only when the Dockerfile, Go modules or the workflow change. Its load tests use bare rooms in `tools/loadbot/testdata`, and nothing in it reads `samples/`.

`samples.yml` checks the sample spaces on their own: Python tool tests, generate (`assets --check`, Linux x64 and arm64, Windows), `pack`, `test samples` (`wsd validate` on every sample and packed copy, the Go tests tagged `samples`, every logic script), the Khronos validator, 16 bots playing the quiz and the hosting images (`deploy/`) serving them. It runs for changes to the samples, the generator, packer and validator tools, the load bot, `deploy/`, and the server parts that read or build a space (`cmd/wsd`, `internal/space`, `internal/gltfstat`, `internal/logic`, `internal/voxbuild`, `internal/pyjson`, `internal/voxfile`). A Go test that reads `samples/` takes the `samples` build tag and a `TestSample` name, so only this workflow runs it.

The Linux arm64 jobs of `server.yml` and `samples.yml` run on GitHub's `ubuntu-24.04-arm`, or on the self-hosted runner in [ci-runner/](ci-runner/README.md) while the repository variable `COOLIFY_RUNNER` names its label (never for pull requests from forks).

Dependabot (`.github/dependabot.yml`) opens weekly grouped update PRs for actions, Go modules, npm, pip and Docker base images.

Artifacts: diagnostics (screens, gallery, shots, logs) are kept 14 days, debug exports 30, debug libraries 14 and release libraries 90 (a release reuses them).

Go code is one workspace (`go.work` at the root), so `go test ./server/... ./proto/go/... ./tools/loadbot/...` also works from the root.

