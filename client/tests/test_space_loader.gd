extends GutTest
## M1.2: SpaceLoader loads plaza off the main thread.

var _loader: SpaceLoader


func before_each() -> void:
	_loader = SpaceLoader.new()


func test_loads_plaza_quickly_with_matching_node_count() -> void:
	var path := TestSamples.plaza_glb()
	assert_true(FileAccess.file_exists(path), "plaza not generated: run python3 samples/plaza/generate.py")
	var r: SpaceLoader.Result = await _loader.load_glb(path)
	assert_true(r.ok(), r.message)
	if not r.ok():
		return
	assert_lt(r.elapsed_ms, 2000.0, "plaza should load in under 2 s on desktop")
	# One Godot node per glTF node plus the root, plus a body and a shape for
	# each ws:collide fallback collider (M1.3), plus a trigger and its shape
	# for each OMI_link portal (M3.3) and its camera slab, a body and a shape
	# (v0.3.1).
	var fallback := r.root.find_children("ws_collide", "StaticBody3D", true, false).size()
	var portals := r.root.find_children("Portal", "Area3D", true, false).size()
	assert_eq(portals, 5, "the plaza's gallery gate, farm arch, yard arch, city ring and picnic door")
	assert_eq(
		r.node_count, TestSamples.gltf_node_count(path) + 2 * fallback + 4 * portals, "node count matches the glTF"
	)
	assert_eq(String(r.root.name), "scene")
	assert_not_null(r.root.find_child("Colliders", false, false), "colliders imported")
	gut.p("plaza: %d nodes in %.0f ms" % [r.node_count, r.elapsed_ms])
	add_child_autofree(r.root)
	assert_true(r.root.is_inside_tree())


func test_parse_runs_off_the_main_thread() -> void:
	# Results come back deferred: load_glb() must not finish within the call.
	var got := [false]
	_loader.finished.connect(func(_r): got[0] = true, CONNECT_ONE_SHOT)
	_loader.load_glb(TestSamples.plaza_glb())
	assert_false(got[0], "result must arrive later, on the main thread")
	assert_true(_loader.is_busy())
	var r: SpaceLoader.Result = await _loader.finished
	assert_true(got[0])
	if r.root:
		r.root.free()


func test_second_load_while_busy_is_refused() -> void:
	_loader.load_glb(TestSamples.plaza_glb())  # not awaited: still running
	var r: SpaceLoader.Result = await _loader.load_glb(TestSamples.plaza_glb())
	assert_eq(r.error, ERR_BUSY)
	var first: SpaceLoader.Result = await _loader.finished
	assert_true(first.ok(), first.message)
	if first.root:
		first.root.free()


func test_missing_file() -> void:
	var r: SpaceLoader.Result = await _loader.load_glb(TestSamples.repo_root().path_join("nope.glb"))
	assert_eq(r.error, ERR_FILE_NOT_FOUND)
	assert_null(r.root)


func test_not_a_gltf() -> void:
	var path := "user://not_a_scene.glb"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("this is not glTF")
	f.close()
	var r: SpaceLoader.Result = await _loader.load_glb(path)
	assert_false(r.ok())
	assert_null(r.root)
	# Godot's glTF parser logs the bad file as engine errors; that is expected.
	var errs := get_errors()
	assert_gt(errs.size(), 0, "the parser should report the bad file")
	for e in errs:
		e.handled = true
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


# Quitting mid-load: the exit hook must finish the worker without deadlocking
# and drop the result, so the engine can shut down (the CI run used to hang).
func test_drain_on_exit_finishes_the_worker_and_drops_the_result() -> void:
	_loader.load_glb(TestSamples.plaza_glb())  # not awaited: still running
	assert_true(get_tree().root.tree_exiting.is_connected(_loader._drain), "exit hook connected")
	_loader._drain()
	assert_false(_loader.is_busy(), "not busy after drain")
	assert_null(_loader._pending, "result dropped")
	await wait_seconds(0.1)  # the deferred delivery must be a no-op now
	assert_false(_loader.is_busy())
	var r: SpaceLoader.Result = await _loader.load_glb(TestSamples.plaza_glb())
	assert_true(r.ok(), "loader is usable again")
	assert_false(get_tree().root.tree_exiting.is_connected(_loader._drain), "exit hook removed after delivery")
	r.root.free()
