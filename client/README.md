# client

Godot 4.8 project for the 3D Webspace browser.

| Folder | Contents |
| --- | --- |
| `app/` | Composition root (`App`), Router, models' bases, services, settings, app data (places, tabs, commands) |
| `screens/` | Screens the Router opens: start, address, history, settings, menu, download, error, debug (view + model each) |
| `hud/` | In-space views: browser bar, chat, portal card, room notices, HUD layout |
| `creator/` | The in-app space editor: local projects, sources, bundled start templates (`docs/creating.md`) |
| `ui/` | Theme, UI kit and layout helpers; knows nothing of the app (see `docs/ui-kit.md`) |
| `runtime/` | Loads a space, owns avatars, portals and sync |
| `avatar/` | Local controller, remote avatars, camera |
| `input/` | Action map, touch sticks, gamepad |
| `platform/` | Per-OS glue behind interfaces |
| `native/` | C++ GDExtension |
| `i18n/` | Translation template `messages.pot` (`python tools/build.py strings --update`; docs/ui.md, Text and translation) |
| `tests/` | GUT tests |

Renderer setup: Forward+ on desktop, Mobile renderer on Android and iOS. Vulkan on Windows (D3D12 fallback), Android and Linux; Metal on iOS and macOS. Jolt physics.

Check the project opens headless (`assets` also copies the files the app gets from elsewhere in the repository, such as the bundled space and the creator's pieces, so run it once before opening a fresh clone in the editor):

```
python tools/build.py assets
godot --headless --path client --quit
```

## Exports

`export_presets.cfg` has three presets. CI builds the GDExtension for each target, then exports a debug build of each on Linux and uploads it as an artifact.

| Preset | Output | Notes |
| --- | --- | --- |
| Windows Desktop | `export/windows/Webspace.exe` + `.pck` | x86_64, D3D12 fallback bundled |
| Android | `export/android/Webspace.apk` | arm64-v8a, min SDK 29 (Android 10, as the native library), target SDK 36; CI signs with a throwaway debug keystore |
| iOS | `export/ios/Webspace.xcodeproj` | Xcode project only (`export_project_only`), iOS 16+; sign and build in Xcode. Set the `IOS_TEAM_ID` repository secret to fill the team ID |

Locally (builds the library first):

```
python tools/build.py export windows      # or android, ios; add --release
```
