extends GutTest
## v0.2 M9.4: imported avatars take on the built-in clips (AvatarBuilder,
## AvatarRetarget, AvatarBones) and spring chains. Uses the generated test
## avatars (tools/gltfgen/avatar_fixtures.py, run by build.py assets).

const FIXTURES := "res://tests/fixtures/avatars/"
const MAX_DEGREES := 3.0


func _parse(file: String) -> Array:
	var bytes := FileAccess.get_file_as_bytes(FIXTURES + file)
	assert_gt(bytes.size(), 0, "%s generated (python tools/build.py assets)" % file)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	assert_eq(doc.append_from_buffer(bytes, "", state), OK, file)
	return [doc.generate_scene(state), state, WebspaceAvatar.inspect(bytes)]


func _build(file: String) -> Dictionary:
	var p := _parse(file)
	var out := AvatarBuilder.build(p[0], p[1], p[2], AvatarMotion.shared())
	if not out.ok:
		p[0].free()
	return out


## Poses the skeleton as `clip` at frame `f` and returns the avatar.
func _pose(avatar: Node3D, clip: StringName, f: int) -> Skeleton3D:
	var anim := (avatar.get_node("AnimationPlayer") as AnimationPlayer).get_animation(clip)
	var skel: Skeleton3D = avatar.find_children("*", "Skeleton3D", true, false)[0]
	var c: Dictionary = AvatarMotion.shared().clips[clip]
	var time: float = c.length * f / c.frames
	for t in anim.get_track_count():
		var bone := skel.find_bone(String(anim.track_get_path(t).get_concatenated_subnames()))
		if anim.track_get_type(t) == Animation.TYPE_ROTATION_3D:
			skel.set_bone_pose_rotation(bone, anim.rotation_track_interpolate(t, time))
		else:
			skel.set_bone_pose_position(bone, anim.position_track_interpolate(t, time))
	return skel


func _model_pos(avatar: Node3D, skel: Skeleton3D, bone_name: String) -> Vector3:
	return AvatarRetarget.relative_transform(avatar, skel) * skel.get_bone_global_pose(skel.find_bone(bone_name)).origin


## Every limb points the same way as on the built-in rig, frame by frame.
func _assert_follows(file: String) -> void:
	var out := _build(file)
	assert_true(out.ok, "%s builds (%s %s)" % [file, out.error, out.missing])
	if not out.ok:
		return
	var avatar: Node3D = out.root
	add_child_autofree(avatar)
	var motion := AvatarMotion.shared()
	var pairs := [[&"leftUpperArm", &"leftLowerArm"], [&"rightLowerArm", &"rightHand"],
		[&"leftUpperLeg", &"leftLowerLeg"], [&"rightLowerLeg", &"rightFoot"], [&"spine", &"chest"]]
	for clip: StringName in [&"walk", &"wave", &"sit"]:
		var c: Dictionary = motion.clips[clip]
		for f in [0, c.frames / 3, c.frames / 2]:
			var skel := _pose(avatar, clip, f)
			for pair: Array in pairs:
				var mine := _model_pos(avatar, skel, AvatarBones.profile_name(pair[1])) \
					- _model_pos(avatar, skel, AvatarBones.profile_name(pair[0]))
				var rest_dir: Vector3 = motion.rest_pos[pair[1]] - motion.rest_pos[pair[0]]
				var theirs: Vector3 = (c.delta[pair[0]][f] as Quaternion) * rest_dir
				var deg := rad_to_deg(mine.angle_to(theirs))
				assert_lt(deg, MAX_DEGREES, "%s %s frame %d %s" % [file, clip, f, pair])


func test_vrm1_t_pose_facing_plus_z_follows_the_clips() -> void:
	_assert_follows("vrm1.vrm")


func test_vrm0_a_pose_follows_the_clips() -> void:
	_assert_follows("vrm0.vrm")


func test_mixamo_rotated_joints_in_centimetres_follow_the_clips() -> void:
	_assert_follows("mixamo.glb")


func test_built_avatar_faces_minus_z_at_a_persons_size() -> void:
	for file in ["vrm1.vrm", "vrm0.vrm", "mixamo.glb"]:
		var out := _build(file)
		var avatar: Node3D = out.root
		var skel: Skeleton3D = avatar.find_children("*", "Skeleton3D", true, false)[0]
		var left := _model_pos(avatar, skel, "LeftHand")
		var head := _model_pos(avatar, skel, "Head")
		assert_lt(left.x, 0.0, "%s: its left is -X (faces -Z)" % file)
		assert_almost_eq(head.y, 1.52, 0.05, "%s head height in metres" % file)
		avatar.free()


func test_bones_get_profile_names_and_extras_are_listed() -> void:
	var out := _build("vrm1.vrm")
	var skel: Skeleton3D = out.root.find_children("*", "Skeleton3D", true, false)[0]
	for h in AvatarBones.ALL:
		assert_true(skel.find_bone(AvatarBones.profile_name(h)) >= 0, "%s renamed" % h)
	assert_false("J_Sec_Hair1" in out.unplaced, "spring bones are placed")
	assert_eq(out.unplaced.size(), 0)
	out.root.free()


func test_spring_chains_become_simulator_settings() -> void:
	for file in ["vrm1.vrm", "vrm0.vrm"]:
		var out := _build(file)
		var sims: Array = out.root.find_children("*", "SpringBoneSimulator3D", true, false)
		assert_eq(sims.size(), 1, file)
		var sim: SpringBoneSimulator3D = sims[0]
		var skel: Skeleton3D = sim.get_parent()
		assert_eq(sim.setting_count, 1, file)
		assert_eq(skel.get_bone_name(sim.get_root_bone(0)), "J_Sec_Hair1", file)
		assert_eq(skel.get_bone_name(sim.get_end_bone(0)), "J_Sec_Hair3", file)
		assert_not_null(out.root.get_node_or_null("SpringRange"), file)
		out.root.free()


func test_springs_rest_beyond_range_and_on_low_quality() -> void:
	var out := _build("vrm1.vrm")
	var avatar: Node3D = out.root
	add_child_autofree(avatar)
	var cam := Camera3D.new()
	add_child_autofree(cam)
	cam.current = true
	var springs: AvatarSprings = avatar.get_node("SpringRange")
	springs._update()
	assert_true(springs.is_active(), "near the camera")
	avatar.position = Vector3(0, 0, AvatarSprings.RANGE_M + 5.0)
	springs._update()
	assert_false(springs.is_active(), "far away")
	avatar.position = Vector3.ZERO
	AvatarSprings.allowed = false
	springs._update()
	assert_false(springs.is_active(), "low quality")
	AvatarSprings.allowed = true


func test_unrigged_and_unknown_rigs_are_refused() -> void:
	var out := _build("unrigged.glb")
	assert_false(out.ok)
	assert_eq(out.error, "no_rig")
	var p := _parse("vrm1.vrm")
	var skel: Skeleton3D = (p[0] as Node).find_children("*", "Skeleton3D", true, false)[0]
	skel.set_bone_name(skel.find_bone("J_Bip_L_Hand"), "Bone.023")
	var info: Dictionary = p[2]
	info.humanoid = {}
	out = AvatarBuilder.build(p[0], p[1], info, AvatarMotion.shared())
	assert_false(out.ok)
	assert_eq(out.error, "bones")
	assert_eq(out.missing, [&"leftHand"])
	p[0].free()


func test_bone_names_from_common_rigs() -> void:
	var cases := {
		"mixamorig:LeftForeArm": &"leftLowerArm", "mixamorig1_Spine1": &"chest", "J_Bip_R_UpperLeg": &"rightUpperLeg",
		"DEF-thigh.L": &"leftUpperLeg", "DEF-spine": &"hips", "upperarm_r": &"rightUpperArm", "calf_l": &"leftLowerLeg",
		"LeftUpperArm": &"leftUpperArm", "upper_arm.R": &"rightUpperArm", "Armature|Hips": &"hips",
		"pelvis": &"hips", "Bone.001": &"",
	}
	for n: String in cases:
		assert_eq(AvatarBones.guess_name(n), cases[n], n)
