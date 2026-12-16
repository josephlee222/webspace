# plaza

The first sample space: a 64 x 64 m paved square inside a grass border.

`generate.py` is the source of truth. It is plain Python (standard library only, 3.10+) and writes `scene.glb` and `space.json`. The `.glb` is not committed: run the generator after cloning.

```
python3 samples/plaza/generate.py            # write scene.glb + space.json
python3 samples/plaza/generate.py --check    # CI: fail if space.json is stale
cd server && go run ./cmd/wsd validate ../samples/plaza
```

The output is byte-identical on every OS, because all floats are rounded before they are written. That is why the committed `space.json` can carry the scene's sha256. CI regenerates the scene on Linux and Windows and compares.

## What is in it

| Feature | Where | Used by |
| --- | --- | --- |
| Spawn `lobby` (default), spawn `fountain` | south edge; in front of the fountain | M1.2, M3 `#fragment` spawns |
| Fountain with a 0.7 m rim | centre | collision, camera |
| Stairs: 10 steps of 0.3 m up to a 3 m terrace | east | M1.5 step height (0.35 m) |
| 30 degree ramp, 50 degree ramp | west | M1.5 slope limit (45 degrees) |
| Crate tagged `extras: {"ws:collide": true}` with no OMI collider | south-east of the lobby | M1.3 fallback trimesh collider |
| Colonnade, pavilion, benches, lamps, trees, perimeter wall | around | triangle and draw-call load |

Collision uses `OMI_physics_body` (one static body) and `OMI_physics_shape` (boxes, cylinders and convex hulls for the ramps). Godot 4.8's runtime `GLTFDocument` turns them into a `StaticBody3D` with 143 `CollisionShape3D` children. Spawn points use `OMI_spawn_point`.

Visual geometry has one mesh per material (9 materials), so the scene draws in about 10 calls. Textures are 256 px PNGs embedded in the GLB. `python tools/build.py pack` writes a packed copy to `build/packed/plaza/` (meshopt geometry and KTX2 textures, about 360 KB instead of 1.6 MB); the client loads both.
