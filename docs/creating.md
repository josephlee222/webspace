# Making spaces in the app

The app has its own voxel editor (0.4.0): a creator starts a space from a template, builds it with block tools, places pieces, tests it on a server and publishes it. The screens arrive in M23-B to M23-D; this page grows with them. Hosts turn creators on in [hosting.md](hosting.md).

**For:** creators using the app's editor, and contributors working on it.

## What the app keeps

Each space a creator makes is a folder in the app's own storage:

```
user://creator/<id>/
  project.json      title, template, when it was made and last saved
  source/           a voxel space source (voxel-spaces.md)
    voxspace.json
    voxels/*.vox
```

The source is the same format a person edits by hand or a generator writes ([voxel-spaces.md](voxel-spaces.md)), so wsd builds it like any other and nothing is lost going between the app, Goxel or MagicaVoxel and `build.py`. The app saves every 10 seconds after a change and on leaving the editor; each file is written whole (a `.part` file renamed over the old one).

A source the kit wrote and the app saves again without changes stays byte for byte: the app keeps `voxspace.json`'s key order and its whole numbers apart from its decimals, writes numbers as Python does, and writes each layer's `.vox` exactly as the kit's `grid_to_vox` would. New cubes past a layer's `bounds` widen them on save. A layer with no cubes is kept out of `layers` (an empty `.vox` is not a valid layer) and parked under `editor.empty_layers` until it has cubes again.

## Start templates

New space starts from one of four sources made by `python3 tools/gltfgen/templates.py` and bundled with the app (`client/creator/templates/`):

| Template | What it is | Layers |
| --- | --- | --- |
| Empty lawn | Grass in a low hedge, with a path in | ground 0.25 m, details 0.125 m |
| Garden | The `new-space` starter: pond, stage, benches, a tree | world 0.25 m, foliage 0.5 m |
| Island | A sandy island with palms in a shallow sea | ground 0.25 m, foliage 0.5 m |
| Indoor room | Plank floor, walls with windows and a door, lamps | ground 0.25 m, details 0.125 m |

Layers follow the editor's defaults: ground (0.25 m cubes, people collide), details (0.125 m, collide) and foliage (0.5 m, walk-through).

## Editor core

`client/native/core/voxedit.hpp` holds the open space: each layer's cubes in 16-cube bricks that exist only where there are cubes, so a 128 m space stays a few megabytes. Edits (place, box, line, ball or dome, flood fill a flat area, replace a colour, extrude a face, copy, turn, paste and move a selection, with an optional mirror) are one undo step each, or one per drag; undo keeps 200 steps or 64 MB of brick diffs. An edit remeshes only the bricks it touched, on worker threads, with the same greedy mesher and corner shading as the built scene; bricks far from the camera draw from a 2x coarse copy. Walk here gets its colliders from the kit's own box merging (`auto_boxes`). GDScript reaches it through `WebspaceVoxelWorld`; `CreatorProjects` and `CreatorSource` (`client/creator/`) keep the folders.

Tests: the Catch2 round trips load `samples/starter`, the templates and a source whose layers cross the `.vox` 256-cube model limit (`python3 tools/gltfgen/voxedit_fixtures.py` writes it), save them and compare every byte.

## See also

- [voxel-spaces.md](voxel-spaces.md): the source format the editor saves
- [pieces.md](pieces.md): signs, doors, NPCs and games the editor places
- [hosting.md](hosting.md): letting people make spaces on your server
