extends GutTest
## M1.6: the four built-in avatars and their animation state machine.

const CLIPS := ["idle", "walk", "run", "jump", "fall", "land", "sit", "wave", "clap", "cheer"]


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
		var near := model.find_child("%s_mesh" % n) as MeshInstance3D
		assert_not_null(near, "%s full mesh" % n)
		if near:
			assert_true(near.visible)
			assert_lt(_triangles(near.mesh), 15000, "%s triangle budget" % n)
			_check_voxel_mesh(near.mesh, n)
		model.free()


## v0.3.1 AV.5: voxel built-ins carry a hidden 5 cm far copy on the same
## skin, colours in COLOR_0 with no texture, and no automatic LODs (the
## .import file generate.py writes turns them off).
func test_voxel_models_have_a_hidden_far_copy() -> void:
	for n in AvatarCatalog.names():
		var scene := AvatarCatalog.scene(n)
		if scene == null:
			continue
		var model := scene.instantiate()
		var near := model.find_child("%s_mesh" % n) as MeshInstance3D
		var far := model.find_child("%s_far" % n) as MeshInstance3D
		assert_not_null(far, "%s_far present" % n)
		if far and near:
			assert_false(far.visible, "%s_far hidden until the far LOD shows it" % n)
			assert_eq(far.skeleton, near.skeleton, "the far copy rides the same skeleton")
			assert_lt(_triangles(far.mesh), 2000, "%s far budget" % n)
			assert_lt(_triangles(far.mesh) * 3, _triangles(near.mesh), "%s far copy is much lighter" % n)
			_check_voxel_mesh(far.mesh, n + "_far")
		model.free()


func _triangles(mesh: Mesh) -> int:
	var tris := 0
	for s in mesh.get_surface_count():
		tris += mesh.surface_get_array_index_len(s) / 3
	return tris


func _check_voxel_mesh(mesh: Mesh, what: String) -> void:
	for s in mesh.get_surface_count():
		assert_ne(mesh.surface_get_format(s) & Mesh.ARRAY_FORMAT_COLOR, 0, "%s has vertex colours" % what)
		var mat := mesh.surface_get_material(s) as BaseMaterial3D
		if mat:
			assert_null(mat.albedo_texture, "%s has no texture" % what)
			assert_true(mat.vertex_color_use_as_albedo, "%s colours from its vertices" % what)
		var surface: Dictionary = RenderingServer.mesh_get_surface(mesh.get_rid(), s)
		assert_eq((surface.get("lods", []) as Array).size(), 0, "%s has no automatic LODs" % what)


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
