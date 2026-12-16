# Runtime performance (M5.4–M5.7, M5.9)

What the client does to stay at 60 fps on 2020 mid-range phones. Device numbers come from Gate M5 (Pixel 4a 5G, iPhone SE 2, Iris Xe laptop); the figures below come from the GUT tests on a desktop.

## Chunk streaming (`client/runtime/chunk_streamer.gd`)

A manifest can list `chunks`: extra `.glb` files, each with a bounding box in space coordinates. The base `scene` loads first; then `SpaceRuntime.chunks` streams around the camera:

| Rule | Value |
| --- | --- |
| Load when the camera is within | 60 m of the chunk's box |
| Free when the camera is beyond | 90 m (the gap stops edge flicker) |
| Loads at once (download + parse) | 2 |
| Order | Nearest first; a chunk straight ahead counts as half as far away |
| Plan rate | 4 Hz |

Downloads go through the asset cache with a pin, which is released when the chunk is freed. Parsing runs on the SpaceLoader worker; only `add_child` runs on the main thread. A failed chunk is retried only after the camera has left and come back. Portals inside chunks work like portals in the base scene. Test: a fly-through of 12 chunks at 30 m/s has a worst frame of about 12 ms on desktop (limit 33 ms).

## Quality manager (`client/runtime/quality_manager.gd`)

| Tier | Who | Render-scale floor | Mesh LOD threshold | Shadow distance |
| --- | --- | --- | --- | --- |
| LOW | Phones under 4 GB RAM | 0.6 | 4 px | 40 m |
| MID | Other phones | 0.7 | 2 px | 80 m |
| HIGH | Desktop | 0.8 | 1 px | 150 m |

Every 30 frames, the average frame time is compared with the target: the fps cap, or the display's refresh rate (at most 120 Hz) when uncapped. If it is 10% over, the 3D render scale drops by 0.1. If it is on target, the scale rises by 0.05 every 4 s of fast frames, or after 12 s following a drop. Frames over 250 ms (loads, hitches) are skipped. The window starts over on every runtime state change, and nothing is learned on the start page or while a space loads (`active`). The 2D UI is never scaled. MSAA is off on phones.

**Frame-rate cap:** `QualityManager` is the only code that sets `Engine.max_fps`. The cap is the lowest of these:

| Reason | Cap |
| --- | --- |
| Settings > Display > Frame rate | Auto (60 on phones, none on desktop), 30, 60 or Max |
| Hot (SERIOUS or worse) | 30 |
| OS battery saver (Android `PowerManager.isPowerSaveMode`) | 30 |
| 30 s in a space with no input and nobody in view moving | 30 |

Without the phone default, a 90 or 120 Hz phone would aim at its refresh rate, judge a steady 80 fps as slow and sink to the render-scale floor. Godot's Android frame pacing (Swappy, `display/window/frame_pacing/android/enable_frame_pacing`) is on by default and stays on.

**Physics interpolation** is on (`physics/common/physics_interpolation`). The avatar moves at 60 physics ticks, and the camera rig follows its interpolated transform every rendered frame, so motion is smooth at 90/120 Hz and at 30 fps when hot. Teleports and respawns call `reset_physics_interpolation()`. Remote avatars turn interpolation off, because their samples are already interpolated by the PresenceBuffer every frame.

**Heat:** every 5 s it reads `Thermal.state()` (`client/platform/thermal.gd`) and the battery saver. On SERIOUS or CRITICAL it caps at 30 fps until the device is back to FAIR or NOMINAL. iOS reads `NSProcessInfo.thermalState` through the extension (`DeviceThermal`). Android 10+ reads `PowerManager.getCurrentThermalStatus()` through Godot's AndroidRuntime plugin. Desktop reports nothing.

The debug menu (`-- --debug-overlay`, F3 or a three-finger tap; see docs/ui.md) shows the render scale, the tier, the cap and the chunk counts on its Performance and Space tabs.

## Remote avatar LOD (`client/runtime/remote_avatar.gd`)

| Distance from camera | Model | Animation | Shadows | Name tag |
| --- | --- | --- | --- | --- |
| Under 30 m | Full | Every frame | Yes | Yes |
| 30 to 80 m | Full (Godot's mesh LOD applies) | 10 Hz | No | Yes |
| Beyond 80 m | Coloured capsule | Off | No | No |

Each change needs 2 m past the edge, so an avatar on the line does not flicker.

## Shaders and textures

- **Shader baker:** on for the Windows and Android presets, so first frames don't stall on shader compilation. Headless Godot cannot bake, so `build.py export` runs the editor with Vulkan on a virtual display (`xvfb-run` and `mesa-vulkan-drivers` on Linux; CI installs both) and fails if baking did not run. iOS needs Metal shaders, which only a macOS host can bake, so its preset has the baker off. Set `WEBSPACE_NO_BAKE=1` to export without baking.
- **Texture streaming** (Godot 4.8, experimental): off by default, with a budget of 256 MB on phones and 512 MB on desktop. Turn it on with `-- --texture-streaming=on` (saved in `user://settings.cfg`, used from the next start; `UserSettings` in `client/shell/user_settings.gd`).
