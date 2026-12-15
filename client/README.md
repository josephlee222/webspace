# client

Godot 4.8 project for the 3D Webspace browser.

| Folder | Contents |
| --- | --- |
| `shell/` | Browser UI: address bar, history, settings, loading screen |
| `runtime/` | Loads a space, owns avatars, portals and sync |
| `avatar/` | Local controller, remote avatars, camera |
| `input/` | Action map, touch sticks, gamepad |
| `platform/` | Per-OS glue behind interfaces |
| `native/` | C++ GDExtension (added in M0.3) |
| `tests/` | GUT tests |

Renderer setup: Forward+ on desktop, Mobile renderer on Android and iOS. Vulkan on Windows (D3D12 fallback), Android and Linux; Metal on iOS and macOS. Jolt physics.

Check the project opens headless:

```
godot --headless --path client --quit
```
