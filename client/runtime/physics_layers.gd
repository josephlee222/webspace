class_name PhysicsLayers
extends RefCounted
## The app's collision layers (v0.3.1). Space colliders and avatars use
## WORLD, as every glTF import does by default. Two thin layers keep the
## camera and the avatar apart where they need different walls:
##
## - CAMERA_BLOCK: only the camera's spring arm hits it. Portals put a thin
##   slab on their plane, so the camera never ends up inside a portal's
##   swirl (arriving 2.5 m in front of one, with a 3.5 m arm).
## - AVATAR_BLOCK: only avatars hit it. The invisible walls round a voxel
##   space's edge (extras {"ws:blocks": "avatars"}) stop people walking off
##   the world without pulling the camera in near the edge.
##
## Names are in project.godot (layer_names/3d_physics) for the editor.

const WORLD := 1
const CAMERA_BLOCK := 1 << 1
const AVATAR_BLOCK := 1 << 2

## What the local avatar collides with.
const AVATAR_MASK := WORLD | AVATAR_BLOCK
## What the camera's spring arm stops at.
const CAMERA_MASK := WORLD | CAMERA_BLOCK
