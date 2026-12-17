class_name AvatarRetarget
extends RefCounted
## Bakes the built-in clips onto an imported skeleton (v0.2 M9.4).
##
## Instead of retargeting every frame (RetargetModifier3D from a hidden copy
## of the built-in rig), the clips are converted once, at load, into plain
## Animations for the imported skeleton. AvatarAnimator then drives an
## imported avatar exactly like a built-in one, and a crowd of imported
## avatars costs no more per frame than built-in ones.
##
## Per humanoid bone b, with its rest rotation R (model space) and the
## built-in clip's rotation from rest D(t) (AvatarMotion):
##   A = shortest arc from b's rest direction (towards its humanoid child)
##       to the same bone's rest direction on the built-in rig, so a T-pose
##       or A-pose avatar first lines up with the built-in rig's pose;
##   global(t) = D(t) * A * R, made local through the animated parent.
## Hands, feet and the head have no child to aim at and take their parent's
## A. Bones the built-in rig lacks (shoulders, upper chest, toes, hair,
## fingers) keep their rest pose and follow their parents. The hips' offset
## is scaled by the ratio of hip heights, so short and tall avatars step
## the same way.

## Humanoid chains, parent first: a bone aims at the next bone of its chain
## that both rigs have.
const CHAINS: Array = [
	[&"hips", &"spine", &"chest", &"neck", &"head"],
	[&"leftUpperArm", &"leftLowerArm", &"leftHand"],
	[&"rightUpperArm", &"rightLowerArm", &"rightHand"],
	[&"leftUpperLeg", &"leftLowerLeg", &"leftFoot"],
	[&"rightUpperLeg", &"rightLowerLeg", &"rightFoot"],
]


## Product of the transforms from `root` (included) down to `node`
## (included). Works on nodes outside the scene tree.
static func relative_transform(root: Node, node: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n := node
	while n:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		if n == root:
			break
		n = n.get_parent()
	return xf


## Bone indices with every parent before its children.
static func parent_first(skel: Skeleton3D) -> PackedInt32Array:
	var out := PackedInt32Array()
	var stack: Array[int] = []
	for i in skel.get_bone_count():
		if skel.get_bone_parent(i) < 0:
			stack.append(i)
	while not stack.is_empty():
		var b: int = stack.pop_back()
		out.append(b)
		for c in skel.get_bone_children(b):
			stack.append(c)
	return out


## Bone index -> rest transform in skeleton space.
static func global_rests(skel: Skeleton3D, order: PackedInt32Array) -> Dictionary:
	var out := {}
	for i in order:
		var p := skel.get_bone_parent(i)
		out[i] = (out[p] as Transform3D) * skel.get_bone_rest(i) if p >= 0 else skel.get_bone_rest(i)
	return out


## An AnimationLibrary with the built-in clips for `skel`. `map` is
## humanoid -> bone index; `to_model` takes skeleton space to model space
## (facing -Z, metres); `track_path` is the skeleton's path as tracks name
## it (relative to the AnimationPlayer's root node).
static func bake(skel: Skeleton3D, map: Dictionary, to_model: Transform3D, motion: AvatarMotion,
		track_path: NodePath) -> AnimationLibrary:
	var order := parent_first(skel)
	var rest := global_rests(skel, order)
	var q_model := to_model.basis.get_rotation_quaternion()
	var align := _alignments(map, rest, to_model, motion)
	# Bones whose pose must be computed: animated ones and their ancestors.
	var needed := {}
	for h: StringName in align:
		var b: int = map[h]
		while b >= 0 and not needed.has(b):
			needed[b] = true
			b = skel.get_bone_parent(b)
	var animated := {}  # bone -> humanoid
	var rest_q := {}  # bone -> rest rotation in model space
	for h: StringName in align:
		animated[map[h]] = h
		rest_q[map[h]] = q_model * (rest[map[h]] as Transform3D).basis.get_rotation_quaternion()
	var hips: int = map[&"hips"]
	var hips_rest: Vector3 = to_model * (rest[hips] as Transform3D).origin
	var src_hips_y: float = motion.rest_pos[&"hips"].y
	var ratio := hips_rest.y / src_hips_y if src_hips_y > 0.01 and hips_rest.y > 0.01 else 1.0
	var hips_parent := skel.get_bone_parent(hips)
	var hips_space := to_model * (rest[hips_parent] as Transform3D) if hips_parent >= 0 else to_model
	var hips_space_inv := hips_space.affine_inverse()

	var lib := AnimationLibrary.new()
	for clip: StringName in motion.clips:
		var c: Dictionary = motion.clips[clip]
		var anim := Animation.new()
		anim.length = c.length
		anim.loop_mode = Animation.LOOP_LINEAR if c.loop else Animation.LOOP_NONE
		var tracks := {}
		for b: int in animated:
			var t := anim.add_track(Animation.TYPE_ROTATION_3D)
			anim.track_set_path(t, NodePath("%s:%s" % [track_path, skel.get_bone_name(b)]))
			tracks[b] = t
		var pos_track := anim.add_track(Animation.TYPE_POSITION_3D)
		anim.track_set_path(pos_track, NodePath("%s:%s" % [track_path, skel.get_bone_name(hips)]))
		var global := {}
		for f in int(c.frames) + 1:
			var time: float = c.length * f / c.frames
			for b in order:
				if not needed.has(b):
					continue
				var p := skel.get_bone_parent(b)
				var parent_q: Quaternion = global[p] if p >= 0 else q_model
				if animated.has(b):
					var h: StringName = animated[b]
					var want: Quaternion = (c.delta[h][f] as Quaternion) * (align[h] as Quaternion) * (rest_q[b] as Quaternion)
					anim.rotation_track_insert_key(tracks[b], time, (parent_q.inverse() * want).normalized())
					global[b] = want
				else:
					global[b] = parent_q * skel.get_bone_rest(b).basis.get_rotation_quaternion()
			var pos: Vector3 = hips_rest + ratio * (c.hips[f] as Vector3)
			anim.position_track_insert_key(pos_track, time, hips_space_inv * pos)
		lib.add_animation(clip, anim)
	return lib


## humanoid -> rotation that turns the imported bone's rest direction onto
## the built-in rig's, for the humanoid bones both rigs have.
static func _alignments(map: Dictionary, rest: Dictionary, to_model: Transform3D,
		motion: AvatarMotion) -> Dictionary:
	var out := {}
	for chain: Array in CHAINS:
		var shared: Array[StringName] = []
		for h: StringName in chain:
			if map.has(h) and motion.rest_pos.has(h):
				shared.append(h)
		var last := Quaternion.IDENTITY
		for k in shared.size():
			var h := shared[k]
			if k + 1 < shared.size():
				var c := shared[k + 1]
				var mine := to_model * (rest[map[c]] as Transform3D).origin - to_model * (rest[map[h]] as Transform3D).origin
				var theirs: Vector3 = motion.rest_pos[c] - motion.rest_pos[h]
				if mine.length() > 1e-5 and theirs.length() > 1e-5:
					last = _arc(mine.normalized(), theirs.normalized())
			out[h] = last
	return out


static func _arc(from: Vector3, to: Vector3) -> Quaternion:
	if from.dot(to) < -0.9999:  # opposite: any perpendicular axis will do
		var axis := from.cross(Vector3.RIGHT if absf(from.x) < 0.9 else Vector3.FORWARD).normalized()
		return Quaternion(axis, PI)
	return Quaternion(from, to)
