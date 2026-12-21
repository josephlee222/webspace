# samples

Sample spaces used by tests, demos and the milestone gates. Each space is a folder with a `space.json` manifest and its scene.

| Space | What it is for |
| --- | --- |
| [`plaza/`](plaza/) | The first space, in voxels: walking, collision, stairs, ramps, spawn points, about 146k triangles. Its north gate is a portal to the gallery, its south arch one to the farm, its west arch one to the Build Yard, its ring one to Neon City and a garden door one to Picnic Park |
| [`gallery/`](gallery/) | The second space, in voxels: an art gallery with a portal back to the plaza, a door to the quiz and a same-space link to its mezzanine, about 60k triangles |
| [`quiz/`](quiz/) | A quiz hall off the gallery where everyone in the room plays together, run by space logic (rules, a state machine, server-only questions) with panes for the screen, the scoreboards and each player's answer sheet; about 48k triangles |
| [`farm/`](farm/) | A farm game off the plaza: buy plots, grow crops, sell them to Mabel (an NPC) and top the farmers' board; prop sets, saved data, NPCs and HUD stats (the v0.3 game kit), about 47k triangles |
| [`yard/`](yard/) | The Build Yard off the plaza: claim a workbench and copy Rivet's blueprints for stars, keep a free build, or build live against others in a build-off everyone votes on; build canvases, blueprints and moderation (the 0.4.0 building kit), about 39k triangles |
| [`city/`](city/) | Neon City off the plaza ring: a voxel night megacity of 36 districts streamed in covering rings (near, mid, far), with a maglev, canals, a sky deck, a blackout switch, couriers and shops run by space logic; about 91k triangles in the base scene. Heavy: `build.py assets` and `shots` skip it unless named, and it needs a 0.4.0 app |
| [`picnic/`](picnic/) | Picnic Park off the plaza: a small park made only from the creator's pieces (all 19 kinds: portal, lemonade bell and pantry door, acorn hunt, race loop, quiz board, veg plots, a sandbox bench, a stage pad, seats at the tables), saved in the editor's own format so the in-app editor opens it as is; about 42k triangles |
| [`debug/`](debug/) | A test lab for space logic: buttons and a board that trigger toasts, a pane of every kind (text, live values, choices, lists, pictures, walk-up and personal panes) and sample NPCs (a dialogue host, a puppet, a wanderer, a patrol and a hen); about 13k triangles |
| [`starter/`](starter/) | The new-space template (`python tools/build.py new-space samples/starter --title Starter`), built from its voxel source (`voxspace.json` + `voxels/*.vox`) with colliders made from the cubes; about 16k triangles |
| [`gate/`](gate/) | Two wsd configs that serve plaza and gallery from different servers (a portal from one server to another, below) |

Serve them all locally with `cd server && go run ./cmd/wsd serve --dir ../samples`. Generators share `tools/gltfgen/spacegen.py` (`SpaceScene`: meshes per material, OMI colliders, spawn points, OMI_link portals) and `python tools/build.py assets` runs every `samples/*/generate.py` and builds every voxel source (`samples/*/voxspace.json`).

New spaces are voxel spaces ([docs/voxel-spaces.md](../docs/voxel-spaces.md)): a source folder that a voxel editor can open, or a generator on the kit below. `generate.py --export-voxspace DIR` saves a generated sample as an editable source. Other styles are set up by hand ([docs/authoring.md](../docs/authoring.md)).

## Voxel spaces

The voxel kit in `tools/gltfgen` builds spaces out of cubes:

- `voxel.py`: a `Palette` of named sRGB colours (material `voxel`, `water` or `glow`) and a `VoxelGrid` filled with brushes (`box`, `cylinder`, `ring`, `ellipsoid` with leafy `holes`, `cone`, `slope`, `extrude` for pictures drawn with characters) and patterns (`bricks`, `planks`, `slabs`, `stripes`, `noise`, `checker`). Integer maths only, so the bytes match on every OS. `downsampled()` makes a coarser copy for far away. `region(p0, p1, mask)` fills any shape you can write as a numpy mask over world positions (`units()` turns metres into the doubled cube units it uses).
- `voxspace.py`: voxel space sources: `voxspace.json` plus one MagicaVoxel `.vox` per layer, built with `build.py space`; `new_space()` is the starter template, `auto_boxes()` makes colliders from cubes.
- `voxfont.py`: a 3 x 5 block font (`text_rows`, `text_width`) for signs, used by the plaza's WELCOME, the gallery's PLAZA and QUIZ and the quiz's GALLERY.
- `voxmesh.py`: merges same-coloured faces into large quads, bakes corner shading into the vertex colours and cuts the mesh into 16 m chunks.
- `vox_import.py`: reads MagicaVoxel / Goxel `.vox` files and `stamp()`s a model into a grid, turned in quarter turns.
- `SpaceScene.add_voxels(name, grid, visible_from=, visible_until=)` puts a grid in the scene (with the `ws:visible_*` level-of-detail extras), and `run()` refuses a chunk over 40k triangles.

`SpaceScene.view(name, eye, target)` adds a camera for `python tools/build.py shots`, which renders each sample from its cameras with the app's own loader and lighting into `build/shots/`, with the triangles and draw calls of each view (CI attaches them to pull requests that change a sample or the kit). `python tools/build.py test py` runs the kit's tests.

## A portal from one server to another

```
cd server
go run ./cmd/wsd serve --config ../samples/gate/server-a.toml   # plaza on :8080
go run ./cmd/wsd serve --config ../samples/gate/server-b.toml   # gallery on :8081
```

Open `<server-a>:8080/plaza`, walk through the north gate: the card says "Another server: …:8081" and you arrive at the gallery's `entrance` spawn. Back returns you in front of the gate. Each server sends the other's path on with a `[[redirect]]` (307), so the plaza's `../gallery` link reaches server B. On a LAN, replace `127.0.0.1` in both files with the machines' addresses.
