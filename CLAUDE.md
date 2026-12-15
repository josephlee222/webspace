# Working on 3D Webspace

Follow the build plan (linked in README.md). Milestones run strictly in order, M0 to M6; a milestone is done only when its gate test passes.

Rules for every task:

1. One task, one branch, one pull request. PR title format: `M2.3 AssetCache`.
2. Tests in the same PR: Go `testing` for `server/`, Catch2 for `client/native/core`, GUT for GDScript.
3. `client/native/core` never includes Godot headers; Godot bindings live in `client/native/bindings`.
4. Client main thread does only scene-tree updates; parsing, decoding and networking run on worker threads.
5. Any change to `proto/webspace.fbs` bumps the protocol version and regenerates Go and C++ code in the same PR.
6. Cross-platform only: OS-specific code goes behind an interface in `client/platform/` or a build-tagged Go file in `server/`.
7. Priorities: optimised, works on Windows/Android/iOS (server: Windows/Linux/macOS), modular and easy to extend.
8. Performance claims are measured on 2020 mid-range devices: Pixel 4a 5G, iPhone SE 2nd gen, a 2020 laptop with Intel Iris Xe.
