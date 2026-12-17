extends GutTest
## The starter template (samples/starter, `build.py new-space`): a voxel
## space built from voxspace.json + .vox layers, whose colliders are made
## from the voxels themselves ("collide": "auto").

var _space: Node3D
var _info: SpaceInfo


func before_all() -> void:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.starter_glb())
	assert_true(r.ok(), r.message)
	_space = r.root
	add_child(_space)
	_info = SpaceInfo.from_scene(_space)
	await get_tree().physics_frame
	await get_tree().physics_frame


func after_all() -> void:
	if _space:
		_space.free()


func _ray_down(x: float, z: float) -> Dictionary:
	var from := Vector3(x, 5.0, z)
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 10)
	return _space.get_world_3d().direct_space_state.intersect_ray(q)


func test_spawn() -> void:
	assert_eq(_info.spawn_points.keys(), ["start"])
	assert_almost_eq(_info.pick_spawn().origin, Vector3(0, 0, 14), Vector3.ONE * 0.01)


func test_voxel_colliders() -> void:
	for spot in [Vector2(0, 14), Vector2(-10, 10), Vector2(10, 0)]:
		var hit := _ray_down(spot.x, spot.y)
		assert_false(hit.is_empty(), "ground at %s" % spot)
		if not hit.is_empty():
			assert_almost_eq(hit.position.y, 0.0, 0.01)
	var stage := _ray_down(-8, 7)
	assert_false(stage.is_empty(), "the stage")
	if not stage.is_empty():
		assert_almost_eq(stage.position.y, 0.5, 0.01)
	var pond := _ray_down(-8, -8)
	assert_false(pond.is_empty(), "the pond bed under the water")
	if not pond.is_empty():
		assert_almost_eq(pond.position.y, -0.25, 0.01, "water lets people wade")


func test_walks_up_the_stage_steps() -> void:
	var avatar := AvatarController.new()
	add_child_autofree(avatar)
	avatar.global_position = Vector3(-8, 0.05, 11)
	avatar.camera_rig.yaw = 0.0  # forward is -Z, towards the steps
	avatar.velocity = Vector3.ZERO
	for i in 30:
		await get_tree().physics_frame
	Input.action_press(InputActions.MOVE_FORWARD)
	for i in int(2.0 * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
	Input.action_release(InputActions.MOVE_FORWARD)
	assert_almost_eq(avatar.global_position.y, 0.5, 0.06, "on top of the stage")
