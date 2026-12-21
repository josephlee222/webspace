extends GutTest
## M1.3: collision comes from OMI_physics_body/shape, plus the ws:collide
## trimesh fallback.

const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")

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


func test_ray_cast_hits_the_crate_prop() -> void:
	var hit := _ray_down(5, 18)
	assert_almost_eq(hit.get("position", Vector3.INF).y, 1.0, 0.01, "the crate by the lobby is 1 m tall")


## Three triangles lying on the ground: one tagged ws:collide, one without
## the tag, one tagged that has its own OMI collider.
func test_ws_collide_fallback() -> void:
	var flat := [-sqrt(0.5), 0.0, 0.0, sqrt(0.5)]
	var glb := GlbBuilder.with_triangle([
		{"name": "Tagged", "mesh": 0, "translation": [100, 2, 0], "rotation": flat, "extras": {"ws:collide": true}},
		{"name": "Plain", "mesh": 0, "translation": [110, 2, 0], "rotation": flat},
		{"name": "Own", "mesh": 0, "translation": [120, 2, 0], "rotation": flat, "extras": {"ws:collide": true},
			"children": [3]},
		{"name": "OwnBody", "extensions": {"OMI_physics_body": {
			"motion": {"type": "static"}, "collider": {"shape": 0}}}},
	], PackedByteArray(), {"OMI_physics_shape": {"shapes": [{"type": "sphere", "sphere": {"radius": 0.5}}]}})
	var path := "user://ws_collide_test.glb"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(glb)
	f.close()
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(path)
	DirAccess.remove_absolute(path)
	assert_true(r.ok(), r.message)
	if not r.ok():
		return
	add_child_autofree(r.root)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var fallback := r.root.find_children("ws_collide", "StaticBody3D", true, false)
	assert_eq(fallback.size(), 1, "only the tagged mesh without its own body gets a fallback body")
	var hit := _ray_down(100.25, -0.25)
	assert_almost_eq(hit.get("position", Vector3.INF).y, 2.0, 0.01, "the ray lands on the tagged mesh")
	if not hit.is_empty() and fallback.size() == 1:
		assert_eq(hit.collider, fallback[0])
	assert_true(_ray_down(110.25, -0.25).is_empty(), "the plain mesh has no collider")
