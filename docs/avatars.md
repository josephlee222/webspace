# Avatars

Everyone starts with one of four built-in avatars (Ada, Bo, Cy, Dee:
`client/avatar/models/generate.py`). Since v0.2 you can also wear your own:
**Settings > You > Avatar > Import**.

## What you can import

| File | Notes |
| --- | --- |
| VRM 1.0 (`.vrm`) | The humanoid bone map and spring bones (`VRMC_vrm`, `VRMC_springBone`) are used |
| VRM 0.x (`.vrm`) | Bones are mapped to their 1.0 names; spring bone groups (`secondaryAnimation`) are used |
| glTF binary (`.glb`) with a skeleton | Bones are found by name: Mixamo (`mixamorig:…`), Rigify export (`DEF-…`), VRoid (`J_Bip_…`), Unreal (`pelvis`, `upperarm_l`…), Godot's `SkeletonProfileHumanoid` names and our own rig |

A model needs these humanoid bones: hips, spine, head, both upper arms,
lower arms, hands, upper legs, lower legs and feet. Chest, upper chest,
neck, shoulders and toes are used when present. Everything else (hair
without springs, fingers, accessories) follows its parent bone.

The file must fit the phone budget, checked before anything else is done
with it (core's `inspect_avatar`, `client/native/core/src/avatar.cpp`):

| | Limit |
| --- | --- |
| File size | 8 MB |
| Triangles | 32 000 |
| Textures | 4, up to 2048 px a side |
| Materials | 8 |
| Bones | 128 |
| Spring chains | 32 |

The import page shows each line ("23 400 of 32 000") so a file that is over
says what to lower. Files packed with `tools/pack` (meshopt, KTX2) work too.

## How it works

1. **Pick** (`client/platform/file_picker.gd`): the OS's own picker where
   Godot has one, Godot's file dialog elsewhere. The file is read on a
   worker thread after a size check.
2. **Check** (`AvatarImporter`, worker thread): SHA-256 of the bytes and
   `WebspaceAvatar.inspect()`: format, title, author, the VRM humanoid map,
   spring chains and the budget.
3. **Store** (`AvatarLibrary`): `user://avatars/<sha256>.glb`, the file as
   picked, with `<sha256>.json` (what the check found) and `<sha256>.png`
   (its portrait for the avatar grid, taken once by the import page's
   ModelPreview). The same file is stored once.
4. **Build** (`AvatarBuilder`, worker thread through `SpaceLoader.process`):
   - the humanoid bones are found (VRM map, else by name: `AvatarBones`)
     and renamed to `SkeletonProfileHumanoid` names, skins following;
   - the model is turned to face -Z (VRM 1.0 and most glTF exports face +Z)
     and scaled to a person's size when its units are off (centimetres);
   - the built-in clips are **baked** for its skeleton (`AvatarRetarget`):
     each limb points the way the built-in rig's limb points, frame by
     frame, after first lining up the avatar's rest pose (T-pose, A-pose)
     with the built-in rig's. The hips' movement is scaled by hip height;
   - spring chains become one `SpringBoneSimulator3D` (`AvatarSprings`
     turns it on only on Medium and High quality, within 15 m of the camera);
   - physics bodies, lights, cameras, sounds and the file's own animations
     are removed.

   The result is a PackedScene that `AvatarController.set_model()` and
   `AvatarAnimator` use exactly like a built-in avatar, so an imported avatar
   costs nothing extra per frame.

Settings > Avatar stores `custom:<sha256>` for an imported avatar.

## Choices made (v0.2 M9.1)

- **Our own reader instead of godot-vrm.** The plan's spike was to try
  [godot-vrm](https://github.com/V-Sekai/godot-vrm) at runtime. We read the
  few parts we need ourselves (the humanoid map and spring settings, in
  core C++ next to the budget reader, so it is fuzzed and tested with the
  rest of core), and Godot imports the glTF itself. That keeps a large
  editor-oriented add-on out of the app. The cost: VRM's MToon look is
  drawn with Godot's standard material (base colour, alpha, textures), and
  VRM expressions, look-at and spring colliders are not used yet.
- **Baking instead of `RetargetModifier3D`.** Retargeting every frame from
  a hidden copy of the built-in rig would cost a second skeleton per avatar
  in a room. Baking once at load (about 330 frames of 8 clips) gives plain
  animations; a room full of imported avatars costs what built-in ones do.

## Sharing

Others in a room still see you as a built-in avatar. Sharing your imported
avatar through each space's own server is v0.2 M9-B.

## Tests

`tools/gltfgen/avatar_fixtures.py` writes test avatars (VRM 1.0 in a
T-pose facing +Z, VRM 0.x in an A-pose, a Mixamo-style rig with rotated
joints in centimetres, one over every budget, one with no skeleton) into
`client/tests/fixtures/avatars` (`python tools/build.py assets`). No
third-party model files are committed. `test_avatar_retarget.gd` checks
every limb of each test avatar points within 3° of the built-in rig's
through walk, wave and sit.
