# avatar

| File | Job |
| --- | --- |
| `avatar_controller.gd` | `AvatarController` (CharacterBody3D): 0.35 x 1.75 m capsule; walk 1.6 m/s, run 4.5 m/s, jump 1 m, step-up 0.35 m, slopes up to 45 degrees; publishes `state` (idle, walk, run, jump, fall, land) |
| `respawner.gd` | `Respawner`: returns the avatar to its spawn when it falls 50 m below the lowest collider |
| `avatar_animator.gd` | `AvatarAnimator` (AnimationTree built in code): locomotion blend space on speed (idle 0, walk 1.6, run 4.5 m/s) plus jump, fall, land, sit, wave; follows the controller's `state`; gestures hold until the avatar moves |
| `avatar_catalog.gd` | The four built-in avatars (`ada`, `bo`, `cy`, `dee`) |
| `models/generate.py`, `models/looks.json` | Generates the avatar `.glb` files (v0.3.1): voxel people of 2.5 cm cubes built by the voxel character kit (`tools/gltfgen/voxchar.py` `person()`) from each look in `looks.json` (styles and colours), about 6.5k triangles with vertex colours and no texture, a hidden 5 cm `<id>_far` copy (under 2k triangles) on the same skin, the 17-bone rig and the 10 shared clips. It also writes each `.glb.import` with automatic LODs off. Output is not committed; run `python tools/build.py assets`. `RemoteAvatar` shows the far copy from 30 m; how they're made: [docs/avatars.md](../../docs/avatars.md#the-built-in-avatars) |
| `camera_rig.gd` | `CameraRig`: third-person spring-arm camera, 3.5 m default, zoom 1 to 8 m, pitch -80 to 60 degrees, ignores the avatar's own body |

`AvatarController.new()` works on its own: it creates its collision capsule, a placeholder mesh (`set_model(AvatarCatalog.scene(name))` swaps in a real avatar), a `MoveInput` and a `CameraRig` when they are missing.

Stairs: `CharacterBody3D` has no step-up, so the controller probes "up, forward, down" when blocked and keeps the move only if it lands on walkable ground. The small pop is smoothed on the visual node.
