# Avatars

How people wear their own avatar: which files the app imports, the budget that keeps phones fast, and how a room shares avatars.

**For:** anyone importing an avatar, hosts who turn on shared avatars, and contributors.

Everyone starts with one of four built-in avatars (Ada, Bo, Cy, Dee:
`client/avatar/models/generate.py`). You can also wear your own:
**Settings > You > Avatar > Import**.

## The built-in avatars

The four built-ins are voxel people of 2.5 cm cubes (v0.3.1), made by the
voxel character kit, `tools/gltfgen/voxchar.py`, which also makes the
farm's Mabel and hen:

- **Looks**: `client/avatar/models/looks.json` gives each one a hair style
  (ponytail, cap, short, bun), a top (tee, hoodie, jacket, vest), legs
  (trousers, jeans, cargo), shoes (sneaker, boot) and the colours of each
  part. `person()` builds the body in stages (shoes, legs, top, arms, head,
  face, hair), each stage filling only voxels that belong to its bones, so
  a new style is one function in the kit and one name in a look.
- **One mesh, no texture**: the cubes' faces are merged per colour and
  carry vertex colours, about 6.5k triangles (budget 15k), skinned to the
  shared 17-bone rig with the 10 shared clips, so imported avatars and
  NPCs animate the same way.
- **A far copy**: `<id>_far` is the same body at 5 cm cubes (under 2k
  triangles), on the same skin and hidden in the file
  (`KHR_node_visibility`). `RemoteAvatar` shows it instead of the full mesh
  from 30 m (Lod.MID), so a crowd costs what 0.3.0's smooth avatars did.
  Godot's automatic mesh LODs are off for these files (their `.glb.import`),
  since they would melt the cubes.

`python tools/build.py assets` writes the `.glb` files (not committed;
`tools/gltfgen/tests/test_voxchar.py` pins Ada's bytes), `build.py
portraits` their pictures for Settings > You, and `build.py shots
--people plaza:lobby` a picture of all four in the plaza, near and far.
Their ids (`ada`, `bo`, `cy`, `dee`) are unchanged, so apps of any version
show each other the same person.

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

## Choices made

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
  in a room. Baking once at load (about 400 frames of 10 clips) gives plain
  animations; a room full of imported avatars costs what built-in ones do.

## Sharing

There is no central avatar service: each space's own server (wsd) keeps
the avatars of the people who visit it, when its `wsd.toml` has
`[avatars] enabled = true` (see [hosting](hosting.md#shared-avatars)).

1. **Join.** The session answer names the server's avatar endpoint
   (`"avatars": "/api/avatars/"`) when it shares avatars. The app only
   uses an endpoint on the session's own origin, so the room token never
   goes anywhere else.
2. **Upload** (`RoomClient::share_avatar`, core, on the room thread before
   the socket opens): `HEAD /api/avatars/<sha256>`; only a 404 sends the
   file, `PUT` with `Authorization: Bearer <room session token>`. A server
   gets each file once, however many people wear it.
3. **Hello.** The app says `avatar_url = "sha256:<hex>"`; the protocol
   schema is unchanged. When the server doesn't share avatars, or refused
   the file, the Hello says `builtin:ada` and the join goes on.
   `PresenceSync.avatar_share()` says which (`shared`, `unsupported`,
   `refused` with the server's reason, `failed`).
4. **Fetch** (`SharedAvatars`): others fetch `/api/avatars/<hex>` through
   the asset cache, which checks the bytes against the hash (a server can't
   swap the file) and keeps it for next time, at most 8 MB. The file gets
   the same budget check and build as an import, on a worker thread.
   Anything that fails leaves the built-in stand-in on for the session.

The server checks every upload too (`server/internal/avatars`): the token,
the hash, the same budget (`gltfstat.ReadAvatar`, which reads only the
JSON and image headers), a disk quota with least-recently-used eviction,
and a rate limit per person and per address.

### Who wears what

Someone who shares an avatar wears a **built-in stand-in** (picked from
their key, so the same person always gets the same one) until theirs is
built, and whenever it shouldn't show:

- **Settings > You > Show custom avatars**: Everyone (default), People who
  chatted (whose messages you saw in a room this session), No one.
  Muted people always wear their stand-in.
- Only the **12 nearest** people **within 25 m** wear their own
  (`PresenceSync.MAX_CUSTOM`, `CUSTOM_RANGE_M`, with 2 m of hysteresis).
  Built avatars of people further than 40 m are let go; the cache brings
  them back.

A change of avatar while in a room joins the room again, since the room
learns avatars at join. Built-in picks now reach others too: wsd used to
drop every `avatar_url` that was not an http(s) URL, so everyone saw Ada.

## Tests

`tools/gltfgen/avatar_fixtures.py` writes test avatars (VRM 1.0 in a
T-pose facing +Z, VRM 0.x in an A-pose, a Mixamo-style rig with rotated
joints in centimetres, one over every budget, one with no skeleton) into
`client/tests/fixtures/avatars` (`python tools/build.py assets`). No
third-party model files are committed. `test_avatar_retarget.gd` checks
every limb of each test avatar points within 3° of the built-in rig's
through walk, wave and sit. `test_shared_avatars.gd` runs two people in a
room on a real wsd with `[avatars]` on; `server/internal/avatars` and
`cmd/wsd/avatars_test.go` test the server side, and the CI load test runs
100 bots sharing 10 avatars (`loadbot -avatars 10`).

## See also

- [hosting.md](hosting.md#shared-avatars): turning on `[avatars]` in wsd.toml
- [protocol.md](protocol.md#shared-avatars): the avatar API for other clients and servers
- [compatibility.md](compatibility.md): what older apps and servers do with imported avatars
