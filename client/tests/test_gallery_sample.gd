extends GutTest
## VX-4: the voxel gallery keeps the contracts other spaces and tests rely on
## (samples/gallery/generate.py docstring): spawns, the portals, a walkable
## stair up to the 2.5 m mezzanine, and solid floors under the voxels.

var _space: Node3D
var _info: SpaceInfo
var _avatar: AvatarController


func before_all() -> void:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.gallery_glb())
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
	var from := Vector3(x, 4.5, z)  # under the roof, which has no collider
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 10)
	return _space.get_world_3d().direct_space_state.intersect_ray(q)


func test_spawns_and_portals() -> void:
	assert_eq(_info.spawn_points.keys(), ["entrance", "mezzanine", "quiz_door"])
	assert_almost_eq(_info.pick_spawn("entrance").origin, Vector3(0, 0, 4), Vector3.ONE * 0.01)
	assert_almost_eq(_info.pick_spawn("mezzanine").origin, Vector3(0, 2.5, -17.5), Vector3.ONE * 0.01)
	var links := {}
	for p in _space.find_children("*", "Node3D", true, false):
		if p.has_meta(OmiLinkExtension.META):
			links[String(p.name)] = p.get_meta(OmiLinkExtension.META)
	assert_eq(links.get("plaza_gate"), "../plaza#gallery_door", "the way back to the plaza")
	assert_eq(links.get("mezzanine_pad"), "#mezzanine", "the same-space pad")
	assert_eq(links.get("quiz_gate"), "../quiz#entrance", "the door to the quiz (v0.2 M11.9)")
	var back := _info.pick_spawn("quiz_door")
	assert_almost_eq(back.origin, Vector3(-6, 0, 2.5), Vector3.ONE * 0.01, "back from the quiz: in front of its door")
	assert_almost_eq(-back.basis.z, Vector3.RIGHT, Vector3.ONE * 0.01, "looking into the hall")


func test_floor_and_deck_heights() -> void:
	for spot in [Vector2(0, 4), Vector2(-6, -8), Vector2(2, 8)]:
		var hit := _ray_down(spot.x, spot.y)
		assert_false(hit.is_empty(), "floor at %s" % spot)
		if not hit.is_empty():
			assert_almost_eq(hit.position.y, 0.0, 0.01)
	var deck := _ray_down(0, -17.5)
	assert_false(deck.is_empty(), "the mezzanine deck")
	if not deck.is_empty():
		assert_almost_eq(deck.position.y, 2.5, 0.01)


func test_climbs_the_stairs_to_the_mezzanine() -> void:
	_avatar = AvatarController.new()
	add_child_autofree(_avatar)
	_avatar.global_position = Vector3(6.0, 0.05, -10.25)
	_avatar.camera_rig.yaw = 0.0  # forward is -Z, up the stairs
	_avatar.velocity = Vector3.ZERO
	for i in 30:
		await get_tree().physics_frame
	Input.action_press(InputActions.MOVE_FORWARD)
	for i in int(4.0 * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
	Input.action_release(InputActions.MOVE_FORWARD)
	assert_gt(_avatar.global_position.y, 2.4, "should reach the 2.5 m deck")
