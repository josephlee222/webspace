# Making a space in Blender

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

Portals face the object's local -Y in Blender: people coming back through appear 1 m in front of it. A portal without a mesh is drawn as a soft pane.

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
  "environment": { "gravity": -9.81, "accent": "#ff8a3d" }
}
```

| Field | Required | Meaning |
| --- | --- | --- |
| `format` | yes | `webspace/1` |
| `title` | yes | Shown in the address bar, history and bookmarks |
| `description` | | One line for the start page and the portal card |
| `scene` | yes | `{ "url": ... }` for one scene, or `{ "mobile": {...}, "desktop": {...} }` for a lighter phone scene and a richer desktop one |
| `chunks` | | Large spaces: `[{ "id", "url", "bounds": [[minX,minY,minZ],[maxX,maxY,maxZ]] }]`, loaded as people walk near them ([performance.md](performance.md)) |
| `spawn` | | Default spawn name |
| `thumbnail` | | Image for cards, about 640 x 360 |
| `environment.gravity` | | m/s², default -9.81 |
| `environment.sky` | | Equirectangular sky image |
| `environment.accent` | | `#rrggbb`: buttons and links take this colour while people are in the space (skipped if hard to read; people can turn space colours off) |
| `minClient` | | Oldest app version that can open the space, e.g. `"0.2.0"` |
| `assetOrigins` | | Other `https://` origins files may come from (a CDN); by default every file is on the same server |

URLs are relative to `space.json`. You don't write `sha256` or `bytes`: wsd adds them when it serves the manifest.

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
