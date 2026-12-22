# Runtime performance

What the app does to stay at 60 fps on 2020 mid-range phones, and what each part costs.

**For:** contributors changing the runtime, and space makers checking a space against the phone budget.

Device numbers come from the reference devices (Pixel 4a 5G, iPhone SE 2, Iris Xe laptop); the figures below come from the GUT tests on a desktop.

## Chunk streaming (`client/runtime/chunk_streamer.gd`)

A manifest can list `chunks`: extra `.glb` files, each with a bounding box in space coordinates. The base `scene` loads first; then `SpaceRuntime.chunks` streams around the camera:

| Rule | Value |
| --- | --- |
| Load when the camera is within | the chunk's `load` radius of its box (default 60 m) |
| Free when the camera is beyond | its `free` radius (default 1.5 x load, 90 m; the gap stops edge flicker) |
| Loads at once (download + parse) | 2 |
| Order | Nearest first; a chunk straight ahead counts as half as far away; a chunk whose coverers are all wanted waits for them |
| Plan rate | 4 Hz |

**Rings** (0.4.0): a big space streams districts in rings ([voxel-spaces.md](voxel-spaces.md#districts)), such as Neon City's near districts at 40/60 m, 1 m mid tiles at 250/300 m and 4 m far blocks always. A chunk's `covers` lists the chunks it stands in for. A covered chunk is hidden, with its colliders and portals switched off, only while every chunk covering it draws its place: it is in the scene, or is itself covered that way (rings nest, so a far block hides under a district even when the mid tile between them was never fetched). That happens in the same frame the last one arrives. A covering chunk is not freed while a chunk it covers is wanted but not in yet, and that chunk is fetched ahead of the rest, so the big one goes soon; a covered chunk is not fetched at all while its coverers are in and inside their load radius. So there is never a hole and never two drawn. The app and wsd refuse covers that name no chunk, the chunk itself, or loop back. Weaker tiers shorten every ring (QualityManager `rings`: 0.7 on Low, 0.85 on Medium, all of it on High), and a memory warning halves them for a minute.

Downloads go through the asset cache with a pin, which is released when the chunk is freed. Parsing runs on the SpaceLoader worker; only `add_child` runs on the main thread. A failed chunk is retried only after the camera has left and come back. Portals inside chunks work like portals in the base scene. Tests: a fly-through of 12 chunks at 30 m/s has a worst frame of about 12 ms on desktop (limit 33 ms); the 3 x 3 test city (`tools/gltfgen/district_fixtures.py`, nine 64 m districts over nine mid tiles) flown through at 30 m/s draws every tile exactly once in every frame, with a worst frame of about 9 ms. The packed Neon City (`test_city.gd`: 36 districts, 36 mid tiles, 36 far blocks) walked 1.8 km at 30 m/s past every district draws every 96 m cell exactly once in every frame, with a worst frame of about 17 ms and 200 MB of memory.

**Neon City per view** (`tools/shots` at full range, which streams districts as the app does; the Medium budget is 350k triangles and 350 draw calls a view, Low 220k, High 700k):

| View | Triangles | Draw calls |
| --- | --- | --- |
| arrival (Spire Plaza) | 207k | 97 |
| spire_up | 118k | 79 |
| ring_avenue | 274k | 128 |
| market_alley | 132k | 55 |
| market_avenue | 105k | 36 |
| stacks_street | 158k | 54 |
| stacks_walkway | 190k | 79 |
| gardens_roof | 282k | 164 |
| corporate_avenue | 161k | 63 |
| canal_bridge | 62k | 35 |
| club | 37k | 12 |
| docks_cranes | 49k | 40 |
| maglev (Market station) | 224k | 105 |
| skyline | 214k | 143 |
| aerial | 134k | 115 |

The busiest views (looking across the middle of the city at full range) stay within the Medium budget with a fifth of it to spare. Medium draws its rings to 85% of these radii and Low to 70%. What keeps a district cheap: the greedy mesher merges faces of one colour whose corner shading is even, or even along the way it merges (the strip along a kerb or a wall's foot is one long face), so parts stand flush in a wall or a cube clear of it (a small box against a wall shades, and splits, the wall all round it); near districts are meshed in 32 m chunks (against 16 m: a third fewer draw calls, 4% more triangles in view), patterns use coarse cells, footprints are whole metres (so the 1 m copy has no notches), and edges and crowns use flat neon (no spill, so no 1 m light lattice). A near district is 15k (the Docks) to 89k triangles, a mid tile 2k to 15k, a far block about 1k at most. The base scene (ground, plaza, Spire, maglev, skyline, the trains, the Sky Deck, the props and 13 NPCs' paths) is 79k triangles and 110 draw calls.

## Quality manager (`client/runtime/quality_manager.gd`)

| Tier | Who | Render-scale floor | Mesh LOD threshold | Shadow distance | District rings |
| --- | --- | --- | --- | --- | --- |
| LOW | Phones under 4 GB RAM, or with a weak GPU | 0.6 | 4 px | 40 m | 0.7 |
| MID | Other phones | 0.7 | 2 px | 80 m | 0.85 |
| HIGH | Desktop | 0.8 | 1 px | 150 m | 1.0 |

In a browser, phones start at LOW and computers at MID: every draw call goes through the browser's checks, and a browser doesn't say which GPU or how much memory the device has. Settings > Graphics quality changes it, as everywhere.

Weak GPUs are matched by name (`RenderingServer.get_video_adapter_name()`) against `QualityManager.WEAK_GPUS`: Mali-T, Mali-G31/G51/G52/G71/G72/G57 MC1, PowerVR, Adreno 3xx to 5xx and Adreno 610/612/613. An entry ending in `*` is a family; others don't run on into another digit, so Mali-G710 is not Mali-G71. Add a GPU there when a device report shows it struggling.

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

**Thermal headroom (Android 11+):** each poll also reads `PowerManager.getThermalHeadroom(10)`, the forecast for the next 10 s (1.0 means severe throttling). At 0.85 or more the render scale drops to 0.8 at once (never under the tier or user floor) and stays capped there until the headroom falls below 0.7. Throttling is then usually avoided rather than reacted to.

**Memory pressure:** `MemoryWatch` (`client/platform/memory_watch.gd`) raises `low_memory` on the engine's OS memory warning (iOS), and on phones when `OS.get_memory_info()` shows under 300 MB or under 10% available (polled every 10 s, at most one warning per 30 s). The chunk streamer then halves every chunk's load and free radii (30 m and 45 m by default, 175 m and 210 m for a 350/420 m mid ring), freeing far chunks at once, and returns to normal after a minute without warnings.

**Touch hit test:** a finger-down checks whether a button is under it before the stick takes it. The walk skips hidden subtrees (closed settings, sheets) and clipped containers the finger is outside of, so it looks at a handful of controls in a space instead of every control in the HUD.

The debug menu (`-- --debug-overlay`, F3 or a three-finger tap; see [ui-screens.md](ui-screens.md#debug-menu)) shows the render scale, the tier, the cap and the chunk counts on its Performance and Space tabs.

## Remote avatar LOD (`client/runtime/remote_avatar.gd`)

| Distance from camera | Model | Animation | Shadows | Name tag |
| --- | --- | --- | --- | --- |
| Under 30 m | Full | Every frame | Yes | Yes |
| 30 to 80 m | A built-in's far copy (5 cm cubes, under 2k triangles); an imported avatar's own mesh with Godot's mesh LOD | 10 Hz | No | Yes |
| Beyond 80 m | Coloured capsule | Off | No | No |

Each change needs 2 m past the edge, so an avatar on the line does not flicker.

## Sky (`client/runtime/sky/`)

The drawn sky's cost per quality tier (cloud pass resolution, sky lighting cubemap, how often a timed sky moves) is in [sky.md](sky.md#cost-on-phones). Budget: under 0.5 ms for the sky on a Pixel 4a 5G at Medium. Clouds drift through a global shader uniform, so they never re-render the lighting cubemap.

## Shaders and textures

- **Shader baker:** on for the Windows and Android presets, so first frames don't stall on shader compilation. Headless Godot cannot bake, so `build.py export` runs the editor with Vulkan on a virtual display (`xvfb-run` and `mesa-vulkan-drivers` on Linux; CI installs both) and fails if baking did not run. iOS needs Metal shaders, which only a macOS host can bake, so its preset has the baker off. Set `WEBSPACE_NO_BAKE=1` to export without baking.
- **Texture streaming** (Godot 4.8, experimental): off by default, with a budget of 256 MB on phones and 512 MB on desktop. Turn it on with `-- --texture-streaming=on` (saved in `user://settings.cfg`, used from the next start; `UserSettings` in `client/app/user_settings.gd`).

## Water and lights (`client/runtime/water/`, `client/runtime/lights/`)

Water is one shader for every renderer: two 64 px normal maps, no screen or depth texture (shore foam comes from the mesh), and a global uniform for the sky shine, which is off on Low. `SpaceWater` checks the avatar against a 4 m grid of water rectangles once per physics frame, and only while the space has water; ripple rings are a pool of 6.

`SpaceLights` animates every lamp in one `_process` call and re-picks the lit ones 4 times a second: the 8 nearest on Low, 16 on Medium, all on High, each faded out by Godot's distance fade (18, 30 and 50 m). Bloom (Environment glow) is on from Medium in spaces with lights, and shadows only on High, for the 2 nearest spots that ask. The Mobile and Compatibility renderers light a mesh with at most 8 point and 8 spot lights, so the voxel kit and `wsd validate` refuse a mesh more lights reach.

## Neon (`client/runtime/neon/`)

Neon signs cost no lights: their spill onto nearby cubes is baked into the mesh at build time (one 6-bit RGB value per 1 m lattice point in `TEXCOORD_1`, interpolated across each face), and a sign's animation is a few instructions in its shader, read from a 16-row table per material and the global `ws_motion` (0 holds signs steady). Lit faces merge only within one 1 m light cell, so spill adds triangles where it falls: about a third more on the 0.4.0 prototype night crossing (259k with neon against 196k plain). Holograms are unshaded and additive, so they never need sorting against each other.

## Traffic and weather (`client/runtime/traffic/`, `client/runtime/weather/`)

Traffic lanes ([voxel-spaces.md](voxel-spaces.md#traffic)) are one MultiMesh per lane model; `traffic.gdshader` places every car from the lane's path (a uniform array) and one `phase` uniform, which `TrafficLane` works out once a frame from the room's clock in double precision. The gate (`tests/test_traffic.gd`) holds 400 cars on 12 lanes under 0.3 ms of a desktop frame; it measures about 0.01 ms. Each lane's box (grown by the car's size) is its culling box, and QualityManager draws lanes up to 150 m on Low, 300 m on Medium and all on High (`traffic_m`). Car models are at most 800 triangles.

Rain (`SpaceWeather`) is GPU particles in a 36 x 22 x 36 m box that moves with the camera: none on Low, 2 000 on Medium and 6 000 on High at full rain. Wet ground costs nothing at run time: plain materials get a lower roughness once per loaded scene or chunk, and voxels lit by neon read the `ws_wet` global. Water's rain rings read `ws_rain`. The rain loop is made once, on a worker thread. The megacity skyline is drawn in the sky shader (no triangles); its windows are left out of the radiance pass and twinkle on a global stepped twice a second, above Low only.

## Panes (`client/runtime/panes/`)

A pane on the wall is a quad textured by a `SubViewport` holding its kit view (at most 1024 px a side, 160 dp a metre). The viewport renders only after a change (`UPDATE_ONCE`, twice so wrapped text settles); otherwise it costs nothing per frame.

- **Update cost**: filling a quiz document (heading, Markdown, countdown, four answers, a row with a button and a bar, a table, two pictures) and updating its controls takes about 0.1 ms median, 0.2 ms worst, on the CI runner and the cloud sandbox (`test_panes.gd`, `test_pane_update_is_cheap`; budget 4 ms on the main thread). Controls are built once per document; a refresh changes text and values only, and rebuilds answers or rows only when their count changes. Table rows are drawn by `DataTable`, not one node per cell.
- **Live panes**: four times a second the panes on screen within 30 m are ranked by distance; the 4 nearest are live (render changes, tick countdowns and slides at 4 Hz), the rest keep their last picture and catch up when they are live again.
- **Memory**: a 4 x 2.25 m pane at the default 256 px a metre is 1024 x 576 (2.3 MB); a space has at most 32 panes, drawing to at most 8 M pixels together (32 MB; `wsd validate` adds them up), because a frozen pane keeps its last picture. Pictures are decoded on a worker thread and shrunk to at most 1024 px a side (4 MB), at most 16 kept. Godot's viewport textures have no mipmaps, so far panes shimmer a little; they are frozen beyond 30 m anyway.
- **Work off the main thread**: documents (64 KB at most) are parsed by the core (`core/pane.cpp`) and pictures decoded on worker threads.

## The quiz room (`samples/quiz`)

A whole quiz game played by 16 load bots (CI step "Play a quiz game with 16 bots": bot 0 starts it, each bot answers every question once, 1 to 6 s in): 8 questions in about 85 s, 128 answers, the room using 0.04 cores of wsd held to 2 cores, 1.0 KB/s of logic state a bot (budget 2), every bot still at 20 snapshots a second (measured in the cloud sandbox, 2026-12-18). The hall is about 48k triangles in four 16 m chunks with 6 spot lights; its three screen documents share one 7.2 m pane node and only the one showing renders.

## Neon City's life (`samples/city`)

30 load bots play the city for 5 minutes (CI step "City logic and 30 bots" in the client workflow, script `samples/city/logic/bots.json`): City Pass, lift, arcade, noodles and a courier run to the Stacks drop, a metro ride, a data shard anywhere in the city, while the maglev loops, 13 NPCs walk the 840-point nav graph and the blackout and news timers run. Every bot finished at least one round (31 rounds, 0.4 to 1 km each), the room used 0.06 cores of wsd held to 2 cores, 0.54 KB/s of logic state a bot (budget 4) and 3.5 KB/s in all, every bot at 20 snapshots a second (measured in the cloud sandbox, 2026-12-21). The few refusals are bots reaching a shard another bot has just taken.

## See also

- [packing.md](packing.md): smaller files and textures
- [android-testing.md](android-testing.md): measuring on real phones
- [sky.md](sky.md), [panes.md](panes.md), [avatars.md](avatars.md): the features measured here
