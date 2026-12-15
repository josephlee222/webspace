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

## Exports

`export_presets.cfg` has three presets. CI builds the GDExtension for each target, then exports a debug build of each on Linux and uploads it as an artifact.

| Preset | Output | Notes |
| --- | --- | --- |
| Windows Desktop | `export/windows/Webspace.exe` + `.pck` | x86_64, D3D12 fallback bundled |
| Android | `export/android/Webspace.apk` | arm64-v8a, min SDK 24, target SDK 36 (template defaults); CI signs with a throwaway debug keystore |
| iOS | `export/ios/Webspace.xcodeproj` | Xcode project only (`export_project_only`), iOS 16+; sign and build in Xcode. Set the `IOS_TEAM_ID` repository secret to fill the team ID |

Locally: build the GDExtension preset for the target first (see `native/README.md`), then

```
godot --headless --path client --export-debug "Windows Desktop" ../export/windows/Webspace.exe
```
