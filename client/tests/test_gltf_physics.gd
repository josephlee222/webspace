extends GutTest
## M1.3: collision comes from OMI_physics_body/shape, plus the ws:collide
## trimesh fallback.

var _root: Node3D


func before_all() -> void:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.plaza_glb())
	assert_true(r.ok(), r.message)
	_root = r.root
	add_child(_root)
	# Let the physics server pick up the new bodies.
	await get_tree().physics_frame
	await get_tree().physics_frame


func after_all() -> void:
	if _root:
		_root.free()


func _ray_down(x: float, z: float) -> Dictionary:
	var from := Vector3(x, 20, z)
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 60)
	return _root.get_world_3d().direct_space_state.intersect_ray(q)


func test_omi_static_body_imported() -> void:
	var bodies := _root.find_children("*", "StaticBody3D", true, false)
	var shapes := _root.find_children("*", "CollisionShape3D", true, false)
	assert_gt(bodies.size(), 0, "OMI_physics_body motion=static becomes a StaticBody3D")
	assert_gt(shapes.size(), 100, "plaza has well over 100 OMI shapes")


func test_ray_cast_hits_the_floor() -> void:
	var hit := _ray_down(0, 24)  # lobby spawn
	assert_false(hit.is_empty(), "nothing under the lobby")
	if not hit.is_empty():
		assert_almost_eq(hit.position.y, 0.0, 0.01)


func test_convex_ramp_and_terrace() -> void:
	var ramp := _ray_down(-24, 4)  # middle of the 30 degree ramp, 2 m high
	assert_almost_eq(ramp.get("position", Vector3.INF).y, 1.0, 0.05)
	var terrace := _ray_down(30, 0)
	assert_almost_eq(terrace.get("position", Vector3.INF).y, 3.0, 0.01)


func test_ws_collide_fallback_on_crate() -> void:
	var crate := _root.find_child("crate_ws_collide", true, false)
	assert_not_null(crate)
	var hit := _ray_down(5, 18)  # crate is 1 m tall at (5, 0.5, 18)
	assert_almost_eq(hit.get("position", Vector3.INF).y, 1.0, 0.01, "ray should land on top of the crate")
	if not hit.is_empty():
		assert_true(crate.is_ancestor_of(hit.collider), "hit the crate's fallback body")


func test_fallback_skips_nodes_without_the_tag() -> void:
	var fallback := _root.find_children("ws_collide", "StaticBody3D", true, false)
	assert_eq(fallback.size(), 1, "only the tagged crate gets a fallback body")
