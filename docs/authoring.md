# Making a space in Blender (other styles)

How to make a space in any style other than voxels, by hand: a glTF scene (here from Blender) plus the `space.json` that names it.

**For:** space makers who model in Blender or another glTF tool.

**Voxel spaces are the default** way to make a space: `python tools/build.py new-space DIR` starts one, and a voxel editor or the voxel kit edits it ([voxel-spaces.md](voxel-spaces.md)). This guide is the manual setup for any other style.

A space is a glTF scene (`.glb`) plus a `space.json` that names it. Anything that exports glTF works; this guide uses Blender 4.x, whose built-in glTF exporter needs no add-ons for anything below.

## 1. Build the scene

- **Scale**: 1 Blender unit = 1 metre. People are about 1.7 m tall and the camera follows at head height, so doors need about 2.2 m and stairs steps of 15 to 20 cm.
- **Up**: model with Z up as usual; the exporter turns it into glTF's Y up (keep **+Y Up** ticked).
- **Materials**: Principled BSDF with image textures (base colour, normal, metallic/roughness, emission). Bake procedural node trees to images; the exporter drops them.
- **Lights**: point, spot and sun lights export (`KHR_lights_punctual`). Prefer baked lighting in textures plus one sun: phones pay for every real-time light.

Keep within the phone budget, which `wsd validate` checks:

| | Phones (default) | Desktop scene |
| --- | --- | --- |
| Download | 50 MB | 250 MB |
| Triangles | 300 000 | 2 000 000 |
| Draw calls (mesh x material) | 200 | 1 000 |
| Texture memory | 256 MB | 1 GB |

Join meshes that share a material to save draw calls, and use 2048 px textures at most on phones.

## 2. Mark what the app needs

Add these as **custom properties on the object** (Object Properties > Custom Properties, not on the mesh data). The exporter writes them as glTF `extras`, which the app reads.

| Property | Value | On | Effect |
| --- | --- | --- | --- |
| `ws:collide` | `true` (or 1) | a mesh | People walk on it and bump into it (a triangle-mesh collider). Put it on floors, walls and stairs, or on simple hidden stand-in meshes to keep physics cheap |
| `ws:spawn` | `true`, or a title | an Empty | A place people arrive. The object's name is the spawn name (`#Balcony` in an address). With several, `space.json`'s `spawn` picks the default |
| `ws:link` | an address | an Empty or a mesh | A walk-through portal. `../gallery` is a space next to this one on the same server; `https://other.example/hall` or `webspace://...` go further; `#Balcony` moves within this space |
| `ws:title` | text | a portal | Shown on the portal card until the target answers |
| `ws:portal_size` | 3 floats, metres | a portal | The trigger box (default 1.6 x 2.4 x 0.6), bottom on the object's origin |
| `ws:portal_style` | JSON text, e.g. `{"frame": "arch", "surface": "swirl", "color": "#b48cff"}` | a portal | Frame, surface, particles, label and arrive effect ([portals.md](portals.md#styles)) |
| `ws:pane` | a pane name | an Empty | A 2D pane ([panes.md](panes.md)) centred on the Empty, facing its -Y (glTF +Z); the name is a pane in `logic.json` |
| `ws:pane_size` | 2 floats, metres | a pane | Width and height (default 2 x 1.125) |
| `ws:visible_from` | metres | a mesh or an Empty | Drawn only when the camera is at least this far away (the far half of a level-of-detail pair). On an Empty it applies to every mesh under it |
| `ws:visible_until` | metres | a mesh or an Empty | Drawn only when the camera is closer than this. Phones shorten both distances a little |

Portals face the object's local -Y in Blender: people coming back through appear 1 m in front of it. A portal without a mesh is drawn as a soft pane.

For a cheap level of detail, keep a detailed object with `ws:visible_until` 60 and a coarse copy with `ws:visible_from` 60 in the same place: the app swaps them at 60 m, with a small margin so they don't flicker. Large props that are only scenery far away can simply stop at `ws:visible_until`.

### Water and lights

Water is a **material** custom property (Material Properties > Custom Properties): `ws:kind` = `water` gives the material the app's animated water (ripples, sky shine, falling water on steep faces), keeping its base colour and alpha; `ws:flow` (2 floats, metres a second along x and z) makes it flow. Water deeper than 0.4 m slows people down.

Point and spot lights export as glTF lights (turn on Punctual Lights in the exporter's Include panel). Phones light each mesh with at most 8 point and 8 spot lights, and `wsd validate` refuses a mesh more lights reach, so keep each light's custom range (Object Data > Light > Custom Distance) short or split big meshes. Custom properties on the light object tune it:

| Property | Value | Effect |
| --- | --- | --- |
| `ws:flicker` | 0 to 1 | Wobbles like a flame |
| `ws:pulse` | seconds | Breathes, one breath this long |
| `ws:night_only` | `true` | On only after dusk, with a timed sky ([sky.md](sky.md)) |
| `ws:shadow` | `true` | A spot that casts shadows (High quality only, the 2 nearest) |

On Low quality only the 8 nearest lights are on (16 on Medium); every light fades out with distance.

The OMI glTF extensions (`OMI_physics_body`/`OMI_physics_shape`, `OMI_spawn_point`, `OMI_link`) do the same and win when both are present, for tools that write them ([portals.md](portals.md)).

## 3. Export

File > Export > glTF 2.0, then:

- Format: **glTF Binary (.glb)**
- Include: **Custom Properties** (needed for the table above); Limit to **Visible Objects** if you hide helpers
- Transform: **+Y Up**
- Mesh: **Apply Modifiers**
- Animation: off unless the scene uses it
- Compression: leave Draco **off** (the app reads meshopt instead; see step 5)

Save it as `scene.glb` in a folder named after the space, for example `spaces/lobby/`.

## 4. Write space.json

```json
{
  "format": "webspace/1",
  "title": "Lobby",
  "description": "Where everyone meets",
  "scene": { "url": "scene.glb" },
  "spawn": "Entrance",
  "thumbnail": "thumb.jpg",
  "environment": {
    "gravity": -9.81,
    "accent": "#ff8a3d",
    "sky_colors": { "top": "#7ab8ff", "horizon": "#ffe6c7", "ground": "#6a8f5a" },
    "sun": { "yaw": -30, "elevation": 55, "color": "#fff1d6", "energy": 1.2 },
    "ambient": { "color": "#c9d8ff", "energy": 0.6 },
    "edges": "crisp"
  }
}
```

| Field | Required | Meaning |
| --- | --- | --- |
| `format` | yes | `webspace/1` |
| `title` | yes | Shown in the address bar, history and bookmarks |
| `description` | | One line for the start page and the portal card |
| `credits` | | The spaces this one was remixed from, the newest first: `[{ "title", "by"?, "address" }]`, at most 16, `address` without a scheme (`make.example.org/garden`). The space info sheet shows them. Older apps ignore it |
| `scene` | yes | `{ "url": ... }` for one scene, or `{ "mobile": {...}, "desktop": {...} }` for a lighter phone scene and a richer desktop one |
| `chunks` | | Large spaces: `[{ "id", "url", "bounds": [[minX,minY,minZ],[maxX,maxY,maxZ]], "load"?, "free"?, "covers"? }]`, loaded as people walk near them: within `load` metres of the box (default 60), freed past `free` (default 1.5 x load); `covers` lists the coarser chunks one stands in for, hidden while every chunk covering them is in ([performance.md](performance.md)). Voxel spaces make them from `districts` ([voxel-spaces.md](voxel-spaces.md#districts)) |
| `spawn` | | Default spawn name |
| `thumbnail` | | Image for cards, about 640 x 360 (the app keeps it at 320 x 180). Without one, the app keeps a picture of the view when someone leaves. Generated samples: `python tools/build.py shots --thumbnails` saves `thumbnail.png` and lists it |
| `environment.gravity` | | m/s², default -9.81 |
| `environment.sky` | | Equirectangular sky image (PNG, JPEG, WebP or KTX2, up to 8192 px). The sky colours show until it arrives |
| `environment.sky_colors` | | `{ "top", "horizon", "ground" }`, each `#rrggbb`: a gradient sky, no download needed |
| `environment.sun` | | `{ "yaw", "elevation", "color", "energy", "shadows" }`: the sun's direction in degrees (yaw -360 to 360 turns it around the up axis, 0 shines towards -Z; elevation 0 to 90 above the horizon), its colour, brightness (0 to 16, default 1) and whether it casts shadows |
| `environment.ambient` | | `{ "color", "energy" }`: light that fills the shadows (energy 0 to 16) |
| `environment.fog` | | `{ "color", "density" }`: distance fog; density 0 to 1, around 0.002 to 0.01 for haze |
| `environment.skybox` | | The app's drawn sky (v0.2): a preset, clouds, a horizon silhouette and the time of day, or your own panorama or cubemap. See [sky.md](sky.md) |
| `environment.weather` | | Weather (0.4.0): `{ "rain", "wet", "wind", "wind_yaw" }`. `rain` 0 to 1 (drops falling round each visitor, rings on water and a rain loop), `wet` 0 to 1 (shiny ground; default the rain), `wind` 0 to 30 m/s slanting the rain towards `wind_yaw` degrees. Low quality shows wet ground and no drops; Reduce motion stops the drops and rings. Older apps ignore it |
| `environment.edges` | | `"crisp"` for blocky or voxel art: phones that can afford it smooth the hard edges (MSAA); `"smooth"` (default) leaves it to the device |
| `environment.accent` | | `#rrggbb`: buttons and links take this colour while people are in the space (skipped if hard to read; people can turn space colours off) |
| `minClient` | | Oldest app version that can open the space, e.g. `"0.3.0"`. Apps before 0.3.0 all report 0.1.0, so any value above that turns every one of them away ([compatibility.md](compatibility.md#how-the-versions-meet)) |
| `assetOrigins` | | Other `https://` origins files may come from (a CDN); by default every file is on the same server |

Any part of the look you leave out keeps the app's own (a light blue sky and a high sun), and leaving the space puts it all back. URLs are relative to `space.json`. You don't write `sha256` or `bytes`: wsd adds them when it serves the manifest.

## 5. Check, pack and publish

```
wsd validate spaces/lobby                       # budgets, files, extensions
python tools/build.py pack spaces/lobby -o build/packed
wsd validate build/packed/lobby
```

Packing ([packing.md](packing.md)) compresses meshes (meshopt) and textures (KTX2), usually to a quarter of the size, and keeps names, extras and colliders. Serve the packed folder.

Try it before publishing: `wsd serve --dir spaces` on your computer, then type `<your computer's LAN address>:8080/lobby` in the app on a phone on the same Wi-Fi. Edits to the folder show up the next time you open the space.

To publish, copy the folder into the data folder of your public wsd ([getting-started.md](getting-started.md)); it is live within 2 seconds.

## Troubleshooting

| What you see | Likely cause |
| --- | --- |
| You fall through the floor | The floor has no `ws:collide` (or OMI collider); custom properties were not exported, or were set on the mesh data instead of the object |
| You start at the world origin | No spawn point: add an Empty with `ws:spawn` |
| A portal does nothing | `ws:link` is not a valid address, or it points to the space you are in without `#name` |
| "Needs a newer app" | `minClient` is above the app version, or the scene needs an extension the app lacks (`wsd validate` names it) |
| Slow on phones | Over budget: check `wsd validate`, join meshes, shrink textures, pack |

## See also

- [voxel-spaces.md](voxel-spaces.md): the default way to make a space
- [packing.md](packing.md): smaller downloads once the space works
- [portals.md](portals.md): links between spaces in detail
- [sky.md](sky.md), [logic.md](logic.md), [panes.md](panes.md): skies, rules and 2D panes for any space
- [protocol.md](protocol.md): every `space.json` field a client reads
