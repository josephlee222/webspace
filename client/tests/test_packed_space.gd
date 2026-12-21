extends GutTest
## M5.1-M5.3: a space packed by tools/pack (meshopt geometry, KTX2 textures,
## OMI extensions restored) loads through SpaceLoader and matches the
## unpacked original: same nodes, transforms, colliders, portals and bounds.

var _plain: Node3D
var _packed: Node3D


func before_all() -> void:
	var path := TestSamples.packed_glb("plaza")
	assert_true(FileAccess.file_exists(path), "packed plaza missing: run python tools/build.py pack")
	var a: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.plaza_glb())
	var b: SpaceLoader.Result = await SpaceLoader.new().load_glb(path)
	assert_true(a.ok(), a.message)
	assert_true(b.ok(), b.message)
	if not (a.ok() and b.ok()):
		return
	gut.p("packed plaza: %d nodes in %.0f ms (plain %.0f ms)" % [b.node_count, b.elapsed_ms, a.elapsed_ms])
	_plain = a.root
	_packed = b.root
	add_child(_plain)
	add_child(_packed)
	_packed.position = Vector3(0, 0, 500)  # out of the plain copy's way for ray casts
	await get_tree().physics_frame
	await get_tree().physics_frame


func after_all() -> void:
	for n in [_plain, _packed]:
		if n:
			n.free()


func test_file_really_is_packed() -> void:
	var bytes := FileAccess.get_file_as_bytes(TestSamples.packed_glb("plaza"))
	assert_true(WebspaceGlb.uses_meshopt(bytes))
	assert_lt(bytes.size(), FileAccess.get_file_as_bytes(TestSamples.plaza_glb()).size() / 2, "at least 2x smaller")


func test_same_nodes_and_transforms() -> void:
	if _packed == null:
		return
	var a := _index(_plain)
	var b := _index(_packed)
	assert_eq(b.size(), a.size(), "node count")
	var missing := 0
	var moved := 0
	for path in a:
		if not b.has(path):
			missing += 1
			continue
		if a[path].class != b[path].class:
			fail_test("%s is a %s, was %s" % [path, b[path].class, a[path].class])
		if not a[path].xf.is_equal_approx(b[path].xf):
			var d: Transform3D = a[path].xf
			var e: Transform3D = b[path].xf
			if d.origin.distance_to(e.origin) > 0.001 or not d.basis.is_equal_approx(e.basis):
				moved += 1
	assert_eq(missing, 0, "every node of the plain plaza is in the packed one")
	assert_eq(moved, 0, "no node moved")


func test_mesh_bounds_match() -> void:
	if _packed == null:
		return
	var checked := 0
	for mi: MeshInstance3D in _plain.find_children("*", "MeshInstance3D", true, false):
		var other := _packed.get_node_or_null(_plain.get_path_to(mi)) as MeshInstance3D
		if other == null:
			fail_test("no packed mesh at %s" % _plain.get_path_to(mi))
			continue
		var a := mi.get_aabb()
		var b := other.get_aabb()
		assert_true(
			a.position.distance_to(b.position) < 0.01 and a.size.distance_to(b.size) < 0.01,
			"%s bounds %s vs %s" % [mi.name, a, b]
		)
		assert_eq(other.mesh.get_surface_count(), mi.mesh.get_surface_count())
		checked += 1
	assert_gt(checked, 5)


func test_colliders_and_portal_survive_packing() -> void:
	if _packed == null:
		return
	for cls in ["StaticBody3D", "CollisionShape3D", "Area3D"]:
		assert_eq(
			_packed.find_children("*", cls, true, false).size(), _plain.find_children("*", cls, true, false).size(), cls
		)
	assert_eq(
		_packed.find_children("Portal", "Area3D", true, false).size(), 5,
		"the gallery gate, farm arch, yard arch, city ring and picnic door"
	)
	# Convex ramp (its hull mesh had to survive gltfpack) and the ws:collide crate.
	assert_almost_eq(_ray_down(-24, 4).get("position", Vector3.INF).y, 1.0, 0.05, "ramp")
	assert_almost_eq(_ray_down(5, 18).get("position", Vector3.INF).y, 1.0, 0.01, "crate")


func test_ktx2_textures_load() -> void:
	if _packed == null:
		return
	var plain := _textures(_plain)
	var packed := _textures(_packed)
	assert_gt(packed.size(), 0, "plaza has textured materials")
	assert_eq(packed.size(), plain.size())
	for key in packed:
		var img: Image = packed[key].get_image()
		assert_not_null(img, "%s decoded" % key)
		if img == null:
			continue
		var orig: Image = plain[key].get_image()
		assert_eq(img.get_size(), orig.get_size(), "%s keeps its size" % key)
		assert_true(img.has_mipmaps(), "%s has mipmaps" % key)
		# On a GPU the BasisU data is transcoded to a compressed format (BCn,
		# ETC2 or ASTC); the headless test renderer may get RGBA instead.
		gut.p("%s: %s, compressed=%s" % [key, img.get_format(), img.is_compressed()])


func _ray_down(x: float, z: float) -> Dictionary:
	var from := _packed.to_global(Vector3(x, 20, z))
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 60)
	var hit := _packed.get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		hit.position = _packed.to_local(hit.position)
	return hit


## Node path -> { class, xf (relative to the root) } for every node. Godot's
## generated names (@CollisionShape3D@7) carry a global counter, so the
## number is dropped.
static func _index(root: Node3D) -> Dictionary:
	var out := {}
	var auto := RegEx.create_from_string("(@[A-Za-z0-9_]+)@\\d+")
	for n in root.find_children("*", "", true, false):
		var xf := Transform3D.IDENTITY
		if n is Node3D:
			xf = root.global_transform.affine_inverse() * (n as Node3D).global_transform
		out[auto.sub(str(root.get_path_to(n)), "$1", true)] = {"class": n.get_class(), "xf": xf}
	return out


## "mesh path/surface/slot" -> Texture2D for albedo and normal textures.
static func _textures(root: Node3D) -> Dictionary:
	var out := {}
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if mat == null:
				continue
			for slot in [BaseMaterial3D.TEXTURE_ALBEDO, BaseMaterial3D.TEXTURE_NORMAL]:
				var tex := mat.get_texture(slot)
				if tex:
					out["%s/%d/%d" % [root.get_path_to(mi), s, slot]] = tex
	return out
