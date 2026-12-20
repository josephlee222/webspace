# Making spaces in the app

The app has its own voxel editor (0.4.0): a creator starts a space from a template, builds it with block tools, places pieces, tests it on a server and publishes it. The start page's Create section and the editor screen came in M23-B; pieces and publishing follow in M23-C and M23-D, and this page grows with them. Hosts turn creators on in [hosting.md](hosting.md).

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

## The editor screen

The start page has a **Places | Create** switch under the address. Create lists My spaces (last edited first; each row's menu opens, renames or deletes) and **New space**, a sheet with the four templates and a title. Creating opens the editor straight away.

The editor (`client/screens/creator/`, drawn over `CreatorStage` in `client/creator/`):

- **Top bar:** back to the start page (it saves first), the title (tap to rename), whether it is saved, Undo and Redo, the triangle budget (green, amber near 90 %, red past it or with a problem; tap for the Checks sheet with a **Show me** for each problem that has a place) and **Walk here**, which drops your avatar where the camera looks, with the space's colliders, until **Back to the editor**.
- **Rail:** Blocks, Paint and Layers. Layers shows or hides the inspector: docked on the right on a desktop, a sheet on a phone.
- **Tool bar:** for Blocks the shapes Place, Box, Line, Sphere, Fill and Extrude (one Shape button with a menu on a phone), the eraser, mirror (off, across X, across Z, through the point the camera turns around) and the pipette; for Paint a brush or replace a colour everywhere in the layer.
- **Grid height** on the right: the plane new cubes sit on when nothing is under the pointer.
- **Colours** along the bottom: as many as fit, the rest behind More; numbered 1 to 0 on a desktop.
- **Inspector:** the layer (cube size, Solid, Visible, Locked), the colour (hex, how many cubes use it, Solid, Glow or Water, and hue, saturation and brightness) and the list of layers with Add and Delete. Add asks for a name and a cube size (0.125, 0.25, 0.5 or 1 m).

Box draws corner to corner, then waits with round handles (drag a corner across, the top one up) until **Place**; Line and Sphere apply when the drag ends. Erasing, painting, Fill and Extrude only touch the selected layer; placing lands against any visible layer's cubes.

| | Touch | Mouse and keys | Gamepad |
| --- | --- | --- | --- |
| Place / use the tool | tap | click | A |
| Paint or draw a shape | hold, then drag | drag | |
| Remove | eraser, then tap | right-click | B |
| Turn the camera | drag | right-drag, Shift+middle-drag | right stick |
| Pan | two fingers | middle-drag | |
| Zoom | pinch | wheel (towards the pointer) | |
| Fly | | W A S D, E up, Q down | left stick, RB up, LB down |
| Take a colour | pipette, then tap | Alt+click or I | X |
| Eraser, mirror | buttons | X, M | Y (mirror) |
| Undo, redo | top bar | Ctrl+Z, Ctrl+Y | D-pad down, up |
| Grid height | the arrows | Page Up, Page Down | RT, LT |
| Next, previous colour | the colours | ], [ or 1 to 0 | D-pad right, left |
| Frame the space | | F | |

Every key and button is in Settings > Controls under Creating. The checks run on the open space twice a second at most: no cubes, over or near the triangle budget (160k unless `budget.triangles` in voxspace.json says otherwise), wider than 128 m, and a spawn point missing, inside cubes or floating.

## Editor core

`client/native/core/voxedit.hpp` holds the open space: each layer's cubes in 16-cube bricks that exist only where there are cubes, so a 128 m space stays a few megabytes. Edits (place, box, line, ball or dome, flood fill a flat area, replace a colour, extrude a face, copy, turn, paste and move a selection, with an optional mirror) are one undo step each, or one per drag; undo keeps 200 steps or 64 MB of brick diffs. An edit remeshes only the bricks it touched, on worker threads, with the same greedy mesher and corner shading as the built scene; bricks far from the camera draw from a 2x coarse copy. Walk here gets its colliders from the kit's own box merging (`auto_boxes`). GDScript reaches it through `WebspaceVoxelWorld`; `CreatorProjects` and `CreatorSource` (`client/creator/`) keep the folders.

Tests: the Catch2 round trips load `samples/starter`, the templates and a source whose layers cross the `.vox` 256-cube model limit (`python3 tools/gltfgen/voxedit_fixtures.py` writes it), save them and compare every byte.

## See also

- [voxel-spaces.md](voxel-spaces.md): the source format the editor saves
- [pieces.md](pieces.md): signs, doors, NPCs and games the editor places
- [hosting.md](hosting.md): letting people make spaces on your server
