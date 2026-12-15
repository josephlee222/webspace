# avatar

| File | Job |
| --- | --- |
| `avatar_controller.gd` | `AvatarController` (CharacterBody3D): 0.35 x 1.75 m capsule; walk 1.6 m/s, run 4.5 m/s, jump 1 m, step-up 0.35 m, slopes up to 45 degrees; publishes `state` (idle, walk, run, jump, fall, land) |
| `respawner.gd` | `Respawner`: returns the avatar to its spawn when it falls 50 m below the lowest collider |
| `camera_rig.gd` | `CameraRig`: third-person spring-arm camera, 3.5 m default, zoom 1 to 8 m, pitch -80 to 60 degrees, ignores the avatar's own body |

`AvatarController.new()` works on its own: it creates its collision capsule, a placeholder mesh (replaced by the real avatars in M1.6), a `MoveInput` and a `CameraRig` when they are missing.

Stairs: `CharacterBody3D` has no step-up, so the controller probes "up, forward, down" when blocked and keeps the move only if it lands on walkable ground. The small pop is smoothed on the visual node.
