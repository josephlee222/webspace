# 3D Webspace

A browser for self-hosted 3D spaces. Type a URL, the client downloads a space from a self-hosted server, and your avatar explores it with other visitors.

- **Client:** Godot 4.8 (Vulkan on Windows and Android, Metal on iOS) with a C++20 GDExtension core.
- **Server:** `wsd`, a single Go binary that serves spaces over HTTPS and live presence over WebSocket.
- **Spaces:** a `space.json` manifest plus glTF 2.0 scenes with OMI extensions. Deep links use `webspace://`.

## Layout

| Folder | Contents |
| --- | --- |
| `client/` | Godot project, GDExtension (`native/core`, `native/bindings`), platform glue |
| `server/` | Go module for `wsd` |
| `proto/` | `webspace.fbs` FlatBuffers schema shared by client and server |
| `tools/` | Validator, packer, load-test bot, code generators |
| `samples/` | Sample spaces (plaza, gallery, city) |
| `docs/` | Author, hosting and protocol docs |

## Design docs

- [Initial backend and client spec](https://claude.ai/artifact/9Qdsu9GqcEvxBHnnHD1yfQ)
- [Build plan (milestones M0 to M6)](https://claude.ai/artifact/YRBisFWSAbAzbUVZQ6n5VE)

## Status

Pre-M0: repository scaffold only.
