# plaza

The first sample space: a voxel town square, 64 x 64 m of paving inside a grass border and a low wall.

`generate.py` is the source of truth. It fills voxel grids with the kit in `tools/gltfgen` (`voxel.py`, `voxmesh.py`; needs numpy, which `python tools/build.py assets` installs) and writes `scene.glb` and `space.json`. The `.glb` is not committed: run the generator after cloning.

```
python3 samples/plaza/generate.py            # write scene.glb + space.json
python3 samples/plaza/generate.py --check    # CI: fail if space.json is stale
python3 tools/build.py shots plaza           # pictures from the generator's cameras
cd server && go run ./cmd/wsd validate ../samples/plaza
```

The output is byte-identical on every OS: the brushes use integer maths only and numpy is pinned. That is why the committed `space.json` can carry the scene's sha256. CI regenerates the scene on Linux and Windows and compares.

## What is in it

| Feature | Where | Used by |
| --- | --- | --- |
| Spawns `lobby` (default), `fountain`, `gallery_door` | south edge; in front of the fountain; by the north gate | `#fragment` spawns |
| Tiered fountain with a 1 m rim, on a compass rose | centre | collision, camera |
| Stairs: 12 steps of 0.25 m (0.5 m deep) up to a 3 m terrace with railings | east | step height (0.35 m) |
| 30 degree ramp, 50 degree ramp (0.125 m cubes over smooth hull colliders) | west | slope limit (45 degrees) |
| Crate tagged `extras: {"ws:collide": true}` with no OMI collider | south-east of the lobby | fallback trimesh collider |
| Gate with an `OMI_link` portal to `../gallery#entrance` | north | portals |
| Fountain switch: a red button on a pedestal; pressing it stops or starts the water for everyone, with a click and a chat line (`logic.json`, `logic/rules.json`, `sounds/click.wav`, all generated) | south-east of the fountain | space logic; `logic/tests/fountain.json` runs in CI (`build.py test logic`) |
| Pip the greeter (an NPC): waves at newcomers and, when you talk to it, offers in a dialogue pane to walk you to the gallery gate, then walks back (`logic/nav.json`, `panes/greeter.json`, generated) | beside the lobby spawn | NPCs ([docs/npcs.md](../../docs/npcs.md)); `logic/tests/greeter.json` |
| Colonnade under a ring architrave with a WELCOME sign, pavilion, benches, planters, flowerbeds, market stalls, lamps, notice board, three kinds of trees, a wall with four arched gates | around | look, triangle and draw-call load |

The generator's docstring lists the layout contracts the tests rely on.

Voxel sizes: 0.25 m for the ground and buildings, 0.125 m for the ramps, 0.5 m for leaves. Leaves have a second, 1 m copy that takes over beyond 50 m (`ws:visible_from` / `ws:visible_until`). About 146k triangles in the file in 16 m chunks; the whole plaza uses the voxel material (colours per vertex, a 16 px grain texture) plus water and glow, so a chunk is at most 3 draw calls.

Collision uses `OMI_physics_body` (one static body) and `OMI_physics_shape` (boxes and cylinders per feature, convex hulls for the ramps), never one shape per cube. Spawn points use `OMI_spawn_point`. `space.json` sets the look: sky colours, sun, ambient light and crisp edges.

`python tools/build.py pack` writes a packed copy to `build/packed/plaza/` (meshopt geometry, KTX2 grain: about 1.8 MB instead of 11 MB). wsd serves the packed copy and app exports bundle it; the editor and tests use the plain one. The client loads both.
