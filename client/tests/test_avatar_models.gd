extends GutTest
## M1.6: the four built-in avatars and their animation state machine.

const CLIPS := ["idle", "walk", "run", "jump", "fall", "land", "sit", "wave"]


func test_all_four_models_load_with_the_shared_clips() -> void:
	assert_eq(AvatarCatalog.names().size(), 4)
	for n in AvatarCatalog.names():
		var scene := AvatarCatalog.scene(n)
		assert_not_null(scene, "%s not generated/imported: run client/avatar/models/generate.py" % n)
		if scene == null:
			continue
		var model := scene.instantiate()
		var ap: AnimationPlayer = model.find_children("*", "AnimationPlayer", true, false)[0]
		for clip in CLIPS:
			assert_true(ap.has_animation(clip), "%s has %s" % [n, clip])
		var skel: Skeleton3D = model.find_children("*", "Skeleton3D", true, false)[0]
		assert_eq(skel.get_bone_count(), 17, "%s skeleton" % n)
		var mesh: MeshInstance3D = model.find_children("*", "MeshInstance3D", true, false)[0]
		var tris := 0
		for s in mesh.mesh.get_surface_count():
			tris += mesh.mesh.surface_get_array_index_len(s) / 3
		assert_lt(tris, 15000, "%s triangle budget" % n)
		model.free()


func _avatar_with_model() -> AvatarController:
	var avatar := AvatarController.new()
	add_child_autofree(avatar)
	# Drive the animator directly: no floor here, so the body would only fall.
	avatar.set_physics_process(false)
	assert_eq(avatar.set_model(AvatarCatalog.scene(AvatarCatalog.DEFAULT)), OK)
	return avatar


func test_set_model_replaces_the_placeholder() -> void:
	var avatar := _avatar_with_model()
	await wait_process_frames(1)
	assert_null(avatar.visual.get_node_or_null("Placeholder"), "placeholder removed")
	assert_not_null(avatar.visual.get_node_or_null("Model"))
	assert_not_null(avatar.animator)
	assert_true(avatar.animator.active)


func test_state_machine_follows_controller_state() -> void:
	var avatar := _avatar_with_model()
	var anim := avatar.animator
	await wait_process_frames(2)
	assert_eq(anim.current_node(), &"locomotion", "starts in locomotion")
	for pair in [
		[AvatarController.State.JUMP, &"jump"],
		[AvatarController.State.FALL, &"fall"],
		[AvatarController.State.LAND, &"land"],
		[AvatarController.State.WALK, &"locomotion"],
	]:
		anim.apply_state(pair[0], 1.6)
		# land plays to its end (0.25 s) before locomotion takes over
		await wait_seconds(0.4 if pair[1] == &"locomotion" else 0.1)
		assert_eq(anim.current_node(), pair[1], "state %s" % pair[0])


func test_land_returns_to_locomotion_by_itself() -> void:
	var anim := _avatar_with_model().animator
	await wait_process_frames(2)
	anim.apply_state(AvatarController.State.LAND, 0.0)
	await wait_seconds(0.6)  # land is 0.25 s plus the cross-fade
	assert_eq(anim.current_node(), &"locomotion")


func test_locomotion_blend_follows_speed() -> void:
	var anim := _avatar_with_model().animator
	anim.apply_state(AvatarController.State.RUN, 4.5)
	assert_almost_eq(float(anim.get("parameters/locomotion/blend_position")), 4.5, 0.001)


func test_gestures() -> void:
	var anim := _avatar_with_model().animator
	await wait_process_frames(2)
	anim.play_gesture(&"wave")
	await wait_seconds(0.1)
	assert_eq(anim.current_node(), &"wave")
	anim.apply_state(AvatarController.State.IDLE, 0.0)
	await wait_seconds(0.1)
	assert_eq(anim.current_node(), &"wave", "standing still keeps the gesture")
	anim.apply_state(AvatarController.State.WALK, 1.6)
	await wait_seconds(0.1)
	assert_eq(anim.current_node(), &"locomotion", "moving ends the gesture")


func test_animations_loop_and_reset_exists() -> void:
	var avatar := _avatar_with_model()
	var ap: AnimationPlayer = avatar.visual.find_children("*", "AnimationPlayer", true, false)[0]
	assert_eq(ap.get_animation(&"walk").loop_mode, Animation.LOOP_LINEAR)
	assert_eq(ap.get_animation(&"jump").loop_mode, Animation.LOOP_NONE)
	assert_true(ap.has_animation(&"RESET"), "RESET keeps untracked bones at rest")
