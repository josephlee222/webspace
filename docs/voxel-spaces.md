# Making a voxel space

Voxel spaces are the default way to make a space: everything is built from small cubes on a grid, with one colour per cube. They look consistent, stay within the phone budget without hand optimising, and need no 3D modelling skills. The samples (plaza, gallery, starter) are voxel spaces.

Other styles (any glTF scene, for example from Blender) still work but are a manual setup: see [authoring.md](authoring.md).

## Start one

```
python tools/build.py new-space spaces/garden --title "Garden"
```

This writes a **voxel space source** and builds it:

```
spaces/garden/
  voxspace.json      what the space holds (layers, spawns, portals, cameras, manifest)
  voxels/world.vox   the cubes of each layer, in MagicaVoxel format
  voxels/foliage.vox
  scene.glb          built: what wsd serves (not committed, .gitignore)
  space.json         built: the manifest wsd serves
  thumbnail.png      optional: the space's picture (build.py shots --thumbnails
                     saves the first camera's view); space.json lists it
```

The starter is a 32 m lawn inside a low wall, with a path, a paved square with a lamp and benches, a pond, a tree and a stage with two steps (`--size 16..128` changes the lawn, `--voxel` the cube size). Look at it with `python tools/build.py shots spaces/garden`, serve it with `cd server && go run ./cmd/wsd serve --dir ../spaces`, and open `localhost:8080/garden` in the app.

## Edit it

Two ways, which mix freely:

- **In a voxel editor.** Open `voxels/*.vox` in any editor that reads MagicaVoxel files: [Goxel](https://goxel.xyz) (open source), MagicaVoxel or Avoyd. Add, remove and recolour cubes, save, then `python tools/build.py space spaces/garden`. Keep models unrotated (the build refuses rotated or mirrored models) and keep the cubes inside the layer's `bounds`, or widen them.
- **In code.** Write a `generate.py` with the voxel kit (below), like `samples/plaza` and `samples/gallery`. A generator can save its result as a source with `--export-voxspace DIR`, which an editor can then open.

`voxspace.json` holds everything that is not cubes; edit it by hand (it is short) or with a future editor.

## Rules of thumb

- **Cube size**: 0.25 m outdoors, 0.125 m indoors and for small props, 0.5 m for foliage. People are about 1.7 m tall and step up 0.35 m, so a 0.25 m ledge is a step and 0.5 m is a wall to climb.
- **Ground**: give the ground at least one layer of cubes under y = 0; people stand on y = 0.
- **Layers**: one layer per cube size, and separate layers for things people walk through (leaves). Each layer is meshed into 16 m chunks with baked corner shading; the build refuses a chunk over 40 000 triangles.
- **Colours**: a layer's palette has up to 255 colours. Colour numbers listed under `materials` glow (`glow`, lamps and windows) or are see-through water (`water`, people wade through it).
- **Budget**: `budget.triangles` (default 160 000) is checked on every build; `wsd validate` checks the phone limits too ([authoring.md](authoring.md#1-build-the-scene)).

## voxspace.json (format version 1)

```json
{
  "format": "webspace-voxspace",
  "version": 1,
  "manifest": { "title": "Garden", "spawn": "start", "environment": { "sun": { "yaw": 35, "elevation": 55 } } },
  "budget": { "triangles": 60000 },
  "layers": [
    {
      "name": "world",
      "file": "voxels/world.vox",
      "voxel": 0.25,
      "bounds": { "lo": [-17.0, -0.5, -17.0], "hi": [17.0, 6.0, 17.0] },
      "materials": { "glow": [15], "water": [14] },
      "collide": "auto"
    }
  ],
  "colliders": [ { "name": "rail", "box": { "center": [0, 0.5, 4], "size": [6, 1, 0.2] }, "yaw": 0 } ],
  "spawns": [ { "name": "start", "title": "Start", "position": [0.0, 0.0, 14.0], "yaw": 0 } ],
  "portals": [ { "name": "to_plaza", "uri": "../plaza#lobby", "title": "Plaza", "position": [0, 0, -15], "yaw": 0 } ],
  "views": [ { "name": "start", "eye": [0.0, 1.7, 14.0], "target": [0.0, 1.2, 0.0], "fov": 60.0 } ]
}
```

Positions are metres: +Y up, -Z forward (north). Yaw is degrees; 0 faces -Z.

| Field | Meaning |
| --- | --- |
| `format`, `version` | Always `"webspace-voxspace"` and `1`. A reader refuses versions it does not know |
| `manifest` | Copied into `space.json` (everything but `format` and `scene`): `title`, `description`, `spawn`, `environment` (sky colours, sun, ambient, fog, edges, and the drawn sky `skybox`, see [sky.md](sky.md); new spaces start with the `pastel` preset and `hills`), `realtime` |
| `budget.triangles` | Most triangles the built scene may have (default 160 000) |
| `materials` | Optional: the look of the material kinds (`voxel`, `water`, `glow`), as in `voxmesh.DEFAULT_MATERIALS` |
| `layers[]` | Cube layers, drawn in order |
| `layers[].name` | Node name in the scene: letters, digits, `_ . + -` |
| `layers[].file` | The `.vox` file, a path inside the folder |
| `layers[].voxel` | Cube size in metres |
| `layers[].bounds` | `lo` and `hi` corners in metres: the build area. The bottom faces of the lowest row are never drawn (ground) |
| `layers[].origin` | Optional, default `[0, 0, 0]`: where the file's world point (0, 0, 0) lies in the space |
| `layers[].materials` | `glow` and `water` colour numbers (1 to 255); every other colour is a solid cube |
| `layers[].collide` | `"auto"`: box colliders made from the layer's solid cubes (water excluded), at most 2 000 boxes; `"none"`: walk-through, or colliders listed by hand |
| `layers[].visible_from`, `visible_until` | Optional distances in metres: show the layer only that far (pair a detailed layer with a coarse copy for far away) |
| `layers[].chunk` | Optional mesh chunk size in metres (default 16) |
| `colliders[]` | Hand-made colliders: one of `box` (`center`, `size`, plus `yaw`), `cylinder` (`base`, `radius`, `height`), `sphere` (`center`, `radius`), `hull` (`center`, 6 `points` of a wedge, plus `yaw`) |
| `spawns[]` | Spawn points: `name`, `title`, `position`, `yaw`. The first is the default unless `manifest.spawn` names another |
| `portals[]` | Links ([portals.md](portals.md)): `name`, `uri`, `position`, `yaw` (the front faces +Z after yaw), `title`, `size` |
| `views[]` | Cameras for `build.py shots`: `name`, `eye`, `target`, `fov` |

### How cubes map to the space

A layer file is a MagicaVoxel `.vox` (version 150 or 200). Models are placed by the scene graph's translations (each model by its centre, `size // 2`); a file without a scene graph may hold one model at the origin. Files the kit writes split big layers into models of at most 256 cubes a side.

File cube (X, Y, Z) is the space cube whose low corner is `origin + voxel * (X, Z, -Y - 1)`: the editor's Z is up, and its Y points away from the viewer, which is north (-Z) in the space. So the editor's front view looks north, as a person who just arrived does.

The build is deterministic: the same source gives the same `scene.glb` on every OS, so `space.json` can carry its hash, and `python tools/build.py space DIR --check` fails when the committed `space.json` is stale. Loading and saving `voxspace.json` (`voxspace.load` / `voxspace.save`) rewrites it byte for byte, so an editor can round-trip it.

## The voxel kit (generators)

`tools/gltfgen` holds the kit the build and the sample generators share (numpy is its one dependency; `build.py` installs it):

- `voxel.py`: `Palette` and `VoxelGrid` with brushes (`box`, `cylinder`, `ring`, `ellipsoid`, `cone`, `slope`, `region` for any numpy mask, `extrude` for character pictures) and patterns (`bricks`, `planks`, `slabs`, `stripes`, `noise`, `checker`), integer maths only.
- `voxfont.py`: a 3 x 5 block font for signs.
- `vox_import.py`: stamp a `.vox` prop into a grid, turned in quarter turns.
- `voxmesh.py`: the greedy mesher (corner shading, chunks, materials).
- `spacegen.py`: `SpaceScene` (layers, colliders, spawns, portals, cameras) and `write_space()`.
- `voxspace.py`: sources: `load`, `save`, `build`, `export_scene`, `new_space`, `.vox` world files, `auto_boxes`.

See `samples/README.md` and the generators' docstrings for examples.
