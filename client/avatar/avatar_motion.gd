class_name AvatarMotion
extends RefCounted
## The built-in clips (idle, walk, run, jump, fall, land, sit, wave, clap, cheer) as
## humanoid motion that any skeleton can take on (v0.2 M9.4).
##
## Sampled once from the built-in rig at FPS: for every humanoid bone and
## frame, the rotation that takes the bone from its rest pose to its pose in
## model space (character facing -Z), and the hips' offset from rest.
## AvatarRetarget turns that into clips for an imported skeleton.
##
## shared() builds it on the main thread the first time; after that it is
## read-only, so workers may read it.

const FPS := 30.0

## clip -> {length: float, loop: bool, frames: int,
##          delta: {humanoid: Array[Quaternion]} (frames + 1 each),
##          hips: PackedVector3Array (offset from rest, model space)}
var clips := {}
## humanoid -> rest position in model space (metres, feet at y = 0).
var rest_pos := {}

static var _shared: AvatarMotion


## The motion of the default built-in avatar. Main thread (loads a scene).
static func shared() -> AvatarMotion:
	if _shared == null:
		var scene := AvatarCatalog.scene(AvatarCatalog.DEFAULT)
		if scene == null:
			return null
		var model := scene.instantiate()
		_shared = from_model(model)
		model.free()
	return _shared


## Samples `model` (an instance of a built-in avatar scene).
static func from_model(model: Node) -> AvatarMotion:
	var ap := model.find_children("*", "AnimationPlayer", true, false)
	var sk := model.find_children("*", "Skeleton3D", true, false)
	if ap.is_empty() or sk.is_empty():
		return null
	var player: AnimationPlayer = ap[0]
	var skel: Skeleton3D = sk[0]
	var to_model := AvatarRetarget.relative_transform(model, skel)
	var bones := {}  # bone index -> humanoid
	for h: StringName in AvatarBones.BUILTIN:
		var i := skel.find_bone(AvatarBones.BUILTIN[h])
		if i >= 0:
			bones[i] = h
	var order := AvatarRetarget.parent_first(skel)
	var rest_global := AvatarRetarget.global_rests(skel, order)
	var m := AvatarMotion.new()
	var q_model := to_model.basis.get_rotation_quaternion()
	var rest_q := {}
	for i: int in bones:
		m.rest_pos[bones[i]] = to_model * rest_global[i].origin
		rest_q[i] = q_model * rest_global[i].basis.get_rotation_quaternion()
	var hips := skel.find_bone(AvatarBones.BUILTIN[&"hips"])
	for clip: String in AvatarAnimator.CLIPS + AvatarAnimator.OPTIONAL:
		if player.has_animation(clip):
			m.clips[StringName(clip)] = _sample(player.get_animation(clip), skel, order, bones, rest_q,
				to_model, hips, clip in AvatarAnimator.LOOPING)
	return m


static func _sample(anim: Animation, skel: Skeleton3D, order: PackedInt32Array, bones: Dictionary,
		rest_q: Dictionary, to_model: Transform3D, hips: int, loop: bool) -> Dictionary:
	var rot_track := {}
	var pos_track := {}
	for t in anim.get_track_count():
		var bone := skel.find_bone(String(anim.track_get_path(t).get_concatenated_subnames()))
		if bone < 0:
			continue
		match anim.track_get_type(t):
			Animation.TYPE_ROTATION_3D:
				rot_track[bone] = t
			Animation.TYPE_POSITION_3D:
				pos_track[bone] = t
	var frames := maxi(1, roundi(anim.length * FPS))
	var delta := {}
	for i: int in bones:
		delta[bones[i]] = []
	var hips_off := PackedVector3Array()
	var q_model := to_model.basis.get_rotation_quaternion()
	var hips_rest := skel.get_bone_rest(hips).origin
	var global := {}
	for f in frames + 1:
		var time := anim.length * f / frames
		for i in order:
			var local := skel.get_bone_rest(i).basis.get_rotation_quaternion()
			if rot_track.has(i):
				local = anim.rotation_track_interpolate(rot_track[i], time)
			var p := skel.get_bone_parent(i)
			global[i] = (global[p] as Quaternion) * local if p >= 0 else local
			if bones.has(i):
				delta[bones[i]].append((q_model * global[i] * (rest_q[i] as Quaternion).inverse()).normalized())
		var pos := hips_rest
		if pos_track.has(hips):
			pos = anim.position_track_interpolate(pos_track[hips], time)
		hips_off.append(to_model.basis * (pos - hips_rest))
	return {length = anim.length, loop = loop, frames = frames, delta = delta, hips = hips_off}
