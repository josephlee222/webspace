# Working on 3D Webspace

Follow the build plan (linked in README.md). Milestones run strictly in order: M0 to M6 (v0.1), then M7 to M11 (v0.2, its own build plan). The CI part of a gate blocks the next milestone; the device parts of Gates M1 to M3 run together in one session after M3.

Build, test and export through `python tools/build.py` (see `tools/README.md`); CI runs the same commands, so add new build steps there (a module in `tools/buildkit`) rather than in workflow YAML.

Rules for every task:

1. One bundle, one branch, one pull request, using the bundles in the plan's "Bundled schedule" (from M2). PR title format: `M2-A Url, Manifest, Downloader, AssetCache (M2.1–M2.4)`.
2. Tests in the same PR: Go `testing` for `server/`, Catch2 for `client/native/core`, GUT for GDScript. A test file is named after the feature it covers (`test_kit_sheets.gd`), and comments say what and why without the plan's task numbers (`build.py docs` checks).
3. `client/native/core` never includes Godot headers; Godot bindings live in `client/native/bindings`.
4. Client main thread does only scene-tree updates; parsing, decoding and networking run on worker threads.
5. Any change to `proto/webspace.fbs` bumps the protocol version and regenerates Go and C++ code in the same PR. A limit, word list or text pattern that two parts of the project know goes in `proto/contract.json` (`python tools/build.py proto` writes it for every language), never typed twice.
6. Cross-platform only: OS-specific code goes behind an interface in `client/platform/` or a build-tagged Go file in `server/`.
7. Priorities: optimised, works on Windows/Android/iOS (server: Windows/Linux/macOS), modular and easy to extend.
8. Performance claims are measured on 2020 mid-range devices: Pixel 4a 5G, iPhone SE 2nd gen, a 2020 laptop with Intel Iris Xe.
9. New UI follows `docs/ui.md` ("The recipe"): a view over a model, opened by the Router or its owner, built with `B` and the kit, sizes from named constants, text a translator can reach (`tr()` templates, `B.data()` for data), spacing by step (`B.vbox(&"md")`, never pixels) and colour by tone (`Text.make(t, role, &"warn")`, never a raw colour). A new kit control gets an example in the kit gallery (`test_kit_gallery.gd` checks). `python tools/build.py lint` must stay at 0 problems with `ArchLint.ALLOWED` and `UiLint.ALLOWED` empty; fix the code, never add an allow-list entry.
10. New spaces are voxel spaces (`docs/voxel-spaces.md`): a source folder (`voxspace.json` + `.vox` layers, started with `python tools/build.py new-space`) or a generator on the voxel kit in `tools/gltfgen`. Keep the source format editor-friendly: every feature a voxel space can have must be expressible in `voxspace.json` or the `.vox` files (so `generate.py --export-voxspace` loses nothing), and a format change bumps `version` and keeps a reader for the old one. wsd (`server/internal/voxbuild`, `server/internal/pieces`) is the only builder: the kit writes sources and hands them to `wsd build`, so a new voxel feature is built in Go only, and its expected files are rewritten with `go test ./internal/voxbuild ./internal/pieces -update` and reviewed in the PR. It builds the same bytes on every OS and processor (`python tools/build.py rounding`). Other styles are a manual setup (`docs/authoring.md`).
