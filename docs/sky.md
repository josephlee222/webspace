# Skies

A space chooses its sky in `space.json` under `environment.skybox`. The app draws it with its own sky shader (`client/runtime/sky/`), so a space downloads nothing for it. A space can also show its own pictures: one panorama, or six cubemap faces.

**For:** space makers choosing a sky, and contributors to the sky shader.

```json
"environment": {
  "sky_colors": { "top": "#86b6ec", "horizon": "#fbe4d6", "ground": "#a3b393" },
  "skybox": {
    "preset": "pastel",
    "horizon": "hills",
    "clouds": { "cover": 0.4, "speed": 1.0, "color": "#ffffff" },
    "time": { "hour": 17.5, "cycle_minutes": 0 }
  }
}
```

| Field | Meaning |
|---|---|
| `preset` | `day` (default), `pastel` (the voxel default), `sunset`, `night` or `overcast`. A preset sets the sky colours, sun, ambient light, fog, clouds, stars and moon together |
| `horizon` | A far silhouette drawn in the sky: `hills`, `city`, `trees` or `none` (default). It hides the empty edge past a space's walls without adding a triangle |
| `skyline` | (0.4.0) `megacity`: a dense night skyline over a `city` horizon, with tall towers, a spire, the city's glow on the haze and windows that light up as night falls (twinkling above Low quality). Write it with `"horizon": "city"`, which apps before 0.4.0 draw instead |
| `clouds.cover` | 0 (clear) to 1 (overcast) |
| `clouds.speed` | 0 (still) to 10; 1 is a gentle breeze |
| `clouds.color` | `#rrggbb` |
| `time.hour` | 0 to 24: where the sun and moon stand. With an hour, the sky runs from the preset's daytime look through sunset into night, and the moon lights the space at night |
| `time.cycle_minutes` | 0 to 1440. Above 0, a whole day lasts this long. Apps in a room read the room server's clock, so everyone sees the same hour; offline, the device clock drives it. `time.hour` is the hour at Unix time 0 |
| `image` | A panorama (PNG, JPEG, WebP or KTX2, up to 8192 px and 32 MB) drawn instead of the shader's sky. The preset still lights the space |
| `cubemap` | Six faces, `+X -X +Y -Y +Z -Z`, all square and the same size. They win over `image` |

Every other field of the look still applies, on top of the preset: `sky_colors`, `sun` (with a timed sky, its `elevation` is the noon height and `yaw` the noon direction; the sun turns 15 degrees an hour), `ambient` and `fog`.

## Nights on phones

The same night reads much darker on the Mobile renderer (Android, iPhone) and
the Compatibility renderer than on desktop Forward+. The app keeps a floor
there (0.4.0, `NightFloor`): a drawn sky's ambient light never drops below a
set level and the exposure rises a little as night falls, so lamps, signs and
paths still read. Desktop and every daytime look are drawn as made.

## Older apps

v0.1 apps refuse a whole manifest whose `environment.sky` is not a string, which is why the new settings sit in their own `skybox` object: a v0.1 app skips it and draws its gradient from `sky_colors`, and lights the space from `sun` and `ambient`. Keep those fields (the samples do) so a space looks right in both. `environment.sky` stays the v0.1 panorama; `skybox.image` overrides it in v0.2 apps.

A `preset`, `horizon` or `skyline` an app doesn't know (from a newer format) falls back to the default; `wsd validate` lists it as a note. A field of the wrong type or out of range is a problem: apps refuse the space.

## Pictures

`python tools/build.py pack` turns PNG and JPEG skybox pictures (`image` and the six `cubemap` faces) into KTX2 (UASTC, with mipmaps) through the pinned gltfpack, and points `space.json` at them. `environment.sky` is left alone, so v0.1 apps keep their picture. A single-file KTX2 cubemap isn't supported: give six faces.

## Cost on phones

Godot re-renders the sky's lighting cubemap whenever a sky uniform changes, so the shader keeps that pass cheap: the cubemap pass sees only the gradient, glow and silhouette, never clouds, stars or discs. Clouds drift through the global shader uniform `ws_cloud_offset` (declared in `project.godot`), which does not touch the material, so drifting clouds never re-light the space.

| Tier | Clouds | Sky lighting | A timed sky moves |
|---|---|---|---|
| Low | Quarter resolution, still | Off: ambient colour from the preset, no sky reflections (32 px cubemap) | every 5 s |
| Medium | Quarter resolution, drift twice a second | Incremental, 64 px | every 1 s |
| High | Half resolution, drift every frame | Incremental, 128 px | every 0.25 s |

Real-time sky lighting (Sky.PROCESS_MODE_REALTIME) is not used: it needs a 256 px cubemap. The Compatibility renderer has no low-resolution sky passes, so there the clouds are drawn inline (`webspace_sky_inline.gdshader`). Settings > Display > Animated sky turns the drift off.

The target is under 0.5 ms for the sky on a Pixel 4a 5G at Medium, read from the debug overlay in device session 1.

## Pictures for a pull request

```
python tools/build.py shots plaza --hours 13,17.6,21
```

renders a skybox space at those hours as a timed sky shows them (`plaza-lobby-h17_6.png` and so on).

## Code

- `client/runtime/sky/webspace_sky.gdshaderinc`: the shader; `webspace_sky.gdshader` (half resolution), `_quarter` and `_inline` are its variants.
- `SkyPresets`: the presets, the space's fields on top (`with_space`), the day-and-night blend (`at_hour`) and the shared clock (`hour_at`).
- `SpaceSky`: one space's sky, its tier settings, and how a look is applied to the shader, the Environment and the sun.
- `SpaceEnvironment`: builds the SpaceSky from the manifest, ticks it, shows image and cubemap skies, and emits `darkness_changed`: `SpaceLights` turns `night_only` lamps on after dusk.
- Core `Manifest` parses `environment.skybox`; `wsd validate` checks it (`server/internal/space/environment.go`).

## See also

- [authoring.md](authoring.md): the rest of `space.json`
- [performance.md](performance.md#sky-clientruntimesky): what a sky costs
- [voxel-spaces.md](voxel-spaces.md): skies in voxel spaces
