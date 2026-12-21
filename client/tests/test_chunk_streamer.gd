extends GutTest
## M5.4: ChunkStreamer plans by distance and view direction, keeps at most
## two loads in flight, frees chunks behind the viewer, and a fly-through
## over 12 chunks never stalls a frame.

const DIR := "user://test_chunks"
const COUNT := 12
const SPACING := 50.0
const HALF := 20.0

var _chunks: Array[Dictionary] = []


func before_all() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	for i in COUNT:
		var path := DIR.path_join("c%02d.glb" % i)
		_chunks.append({
			"id": "c%02d" % i,
			"url": path,
			"min": Vector3(i * SPACING - HALF, 0, -HALF),
			"max": Vector3(i * SPACING + HALF, 10, HALF),
		})
		if not FileAccess.file_exists(path):
			_write_chunk(i, path)


## A chunk with some weight: a dense sphere (about 8k triangles) and a floor.
static func _write_chunk(i: int, path: String) -> void:
	var root := Node3D.new()
	var floor_mesh := MeshInstance3D.new()
	floor_mesh.name = "Floor"
	var plane := PlaneMesh.new()
	plane.size = Vector2(HALF * 2, HALF * 2)
	floor_mesh.mesh = plane
	floor_mesh.position = Vector3(i * SPACING, 0, 0)
	root.add_child(floor_mesh)
	floor_mesh.owner = root
	var ball := MeshInstance3D.new()
	ball.name = "Ball"
	var sphere := SphereMesh.new()
	sphere.radial_segments = 128
	sphere.rings = 32
	ball.mesh = sphere
	ball.position = Vector3(i * SPACING, 2, 0)
	root.add_child(ball)
	ball.owner = root
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_scene(root, state)
	doc.write_to_filesystem(state, ProjectSettings.globalize_path(path))
	root.free()


func _streamer(viewer: Node3D, released: Array) -> ChunkStreamer:
	var s := ChunkStreamer.new()
	var parent := Node3D.new()
	add_child_autofree(parent)
	s.parent = parent
	s.viewer = viewer
	s.fetch = func(c: Dictionary) -> Dictionary:
		return {"ok": true, "path": ProjectSettings.globalize_path(c.url), "pin": c.id}
	s.release = func(pin: String) -> void: released.append(pin)
	add_child_autofree(s)
	s.setup(_chunks)
	return s


func test_distance_to_box() -> void:
	var box := AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	assert_eq(ChunkStreamer.distance_to_box(box, Vector3.ZERO), 0.0, "inside")
	assert_almost_eq(ChunkStreamer.distance_to_box(box, Vector3(4, 0, 0)), 3.0, 0.0001)
	assert_almost_eq(ChunkStreamer.distance_to_box(box, Vector3(4, 5, 1)), 5.0, 0.0001)


func test_plan_nearest_first_and_two_at_a_time() -> void:
	var p := ChunkStreamer.plan(_chunks, Vector3(100, 2, 0), Vector3.RIGHT, {}, 0)
	assert_eq(p.load.size(), ChunkStreamer.MAX_IN_FLIGHT)
	assert_eq(p.load[0].id, "c02", "the chunk you stand in comes first")
	assert_eq(p.load[1].id, "c03", "then the one ahead")
	assert_eq(ChunkStreamer.plan(_chunks, Vector3(100, 2, 0), Vector3.RIGHT, {}, 1).load.size(), 1)
	assert_eq(ChunkStreamer.plan(_chunks, Vector3(100, 2, 0), Vector3.RIGHT, {}, 2).load.size(), 0)


func test_plan_prefers_what_you_look_at() -> void:
	# c01 and c03 are the same distance from x=100; looking left picks c01.
	var left := ChunkStreamer.plan(_chunks, Vector3(100, 2, 0), Vector3.LEFT, {"c02": {"status": 2}}, 1)
	assert_eq(left.load[0].id, "c01")
	var right := ChunkStreamer.plan(_chunks, Vector3(100, 2, 0), Vector3.RIGHT, {"c02": {"status": 2}}, 1)
	assert_eq(right.load[0].id, "c03")


func test_plan_radii() -> void:
	var loaded := {}
	for c in _chunks:
		loaded[c.id] = {"status": ChunkStreamer.Status.LOADED}
	var p := ChunkStreamer.plan(_chunks, Vector3(0, 2, 0), Vector3.RIGHT, loaded, 0)
	# c02 starts 80 m away: between the radii, so it stays. c03 (130 m) goes.
	assert_false("c02" in p.unload)
	assert_true("c03" in p.unload)
	assert_eq(p.unload.size(), COUNT - 3)
	var fresh := ChunkStreamer.plan(_chunks, Vector3(0, 2, 0), Vector3.RIGHT, {}, -10)
	var ids: Array = fresh.load.map(func(c: Dictionary) -> String: return c.id)
	assert_eq(ids, ["c00", "c01"], "only chunks within 60 m load (c02 is 80 m away)")


## A mid-ring tile and the near district that stands in for it, 64 m square.
func _rings() -> Array:
	var box_min := Vector3(0, 0, 0)
	var box_max := Vector3(64, 20, 64)
	return [
		{"id": "mid", "min": box_min, "max": box_max, "load": 350.0, "free": 420.0},
		{"id": "near", "min": box_min, "max": box_max, "load": 60.0, "free": 90.0, "covers": ["mid"]},
	]


func _ids(p: Dictionary) -> Array:
	return p.load.map(func(c: Dictionary) -> String: return c.id)


func test_plan_rings_use_each_chunks_radii() -> void:
	var rings := _rings()
	var far := ChunkStreamer.plan(rings, Vector3(-200, 2, 32), Vector3.RIGHT, {}, 0)
	assert_eq(_ids(far), ["mid"], "200 m out only the mid ring loads")
	var half := ChunkStreamer.plan(rings, Vector3(-200, 2, 32), Vector3.RIGHT, {}, 0, 0.5)
	assert_eq(_ids(half), [], "after a memory warning the mid ring reaches 175 m")
	var loaded := {"mid": {"status": ChunkStreamer.Status.LOADED, "root": true}}
	var away := ChunkStreamer.plan(rings, Vector3(-430, 2, 32), Vector3.RIGHT, loaded, 0)
	assert_eq(away.unload, PackedStringArray(["mid"]), "freed past its own free radius")
	assert_eq(ChunkStreamer.free_radius({"load": 100.0}), 150.0, "free defaults to 1.5 x load")
	assert_eq(ChunkStreamer.load_radius({}), ChunkStreamer.LOAD_RADIUS)


func test_plan_fetches_coverers_first_and_skips_what_they_hide() -> void:
	var rings := _rings()
	var inside := Vector3(32, 2, 32)
	assert_eq(_ids(ChunkStreamer.plan(rings, inside, Vector3.RIGHT, {}, 0)), ["near", "mid"],
		"standing in it: the district first, its stand-in after")
	var near_in := {"near": {"status": ChunkStreamer.Status.LOADED, "root": true}}
	assert_eq(_ids(ChunkStreamer.plan(rings, inside, Vector3.RIGHT, near_in, 0)), [],
		"the district is in and staying: its stand-in would never be seen")
	assert_eq(_ids(ChunkStreamer.plan(rings, Vector3(-75, 2, 32), Vector3.RIGHT, near_in, 0)), ["mid"],
		"leaving the district: fetch the stand-in before it goes")
	var failed := {"near": {"status": ChunkStreamer.Status.LOADED, "root": null}}
	assert_eq(_ids(ChunkStreamer.plan(rings, inside, Vector3.RIGHT, failed, 0)), ["mid"],
		"a district that failed covers nothing")


func test_plan_keeps_a_district_until_its_stand_in_is_in() -> void:
	var rings := _rings()
	var out := Vector3(-100, 2, 32)  # past the district's 90 m, well inside the tile's 350 m
	var only_near := {"near": {"status": ChunkStreamer.Status.LOADED, "root": true}}
	assert_eq(ChunkStreamer.plan(rings, out, Vector3.RIGHT, only_near, 0).unload.size(), 0,
		"freeing it now would leave a hole")
	var fetching := only_near.duplicate()
	fetching["mid"] = {"status": ChunkStreamer.Status.FETCHING}
	assert_eq(ChunkStreamer.plan(rings, out, Vector3.RIGHT, fetching, 1).unload.size(), 0, "still on its way")
	var both := only_near.duplicate()
	both["mid"] = {"status": ChunkStreamer.Status.LOADED, "root": true}
	assert_eq(ChunkStreamer.plan(rings, out, Vector3.RIGHT, both, 0).unload, PackedStringArray(["near"]))
	var mid_failed := only_near.duplicate()
	mid_failed["mid"] = {"status": ChunkStreamer.Status.LOADED, "root": null}
	assert_eq(ChunkStreamer.plan(rings, out, Vector3.RIGHT, mid_failed, 0).unload, PackedStringArray(["near"]),
		"a stand-in that failed is not waited for")


func test_links_of() -> void:
	var l := ChunkStreamer.links_of(_rings())
	assert_eq(l.covered_by.get("mid"), PackedStringArray(["near"]))
	assert_false(l.covered_by.has("near"))
	assert_eq(l.by_id.size(), 2)


func test_fly_through_without_hitches() -> void:
	var viewer := Node3D.new()
	add_child_autofree(viewer)
	viewer.look_at_from_position(Vector3(-10, 2, 0), Vector3(100, 2, 0))
	var released: Array = []
	var s := _streamer(viewer, released)
	var worst_ms := 0.0
	var max_loaded := 0
	var last := Time.get_ticks_usec()
	# 30 m/s along the row, about 25 s of flight at 60 fps.
	while viewer.position.x < COUNT * SPACING:
		viewer.position.x += 0.5
		s.update_now()
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst_ms = maxf(worst_ms, (now - last) / 1000.0)
		last = now
		assert_true(s.in_flight() <= ChunkStreamer.MAX_IN_FLIGHT)
		max_loaded = maxi(max_loaded, s.loaded_ids().size())
	# Let the last loads land.
	for i in 120:
		s.update_now()
		await get_tree().process_frame
		if s.in_flight() == 0:
			break
	gut.p("fly-through: worst frame %.1f ms, at most %d chunks loaded" % [worst_ms, max_loaded])
	assert_lt(worst_ms, 33.0, "no frame over 33 ms")
	assert_lte(max_loaded, 5, "only the chunks around the viewer are kept")
	var near := s.loaded_ids()
	assert_true("c11" in near and "c10" in near, "the chunks at the end are loaded: %s" % [near])
	assert_false("c00" in near, "the first chunk was freed")
	assert_true("c00" in released, "and its file released")
	assert_eq(s.parent.get_child_count(), near.size(), "one scene per loaded chunk")


func test_clear_drops_loads_in_flight() -> void:
	var viewer := Node3D.new()
	add_child_autofree(viewer)
	var released: Array = []
	var s := _streamer(viewer, released)
	s.update_now()
	assert_eq(s.in_flight(), 2)
	s.clear()
	for i in 60:
		await get_tree().process_frame
	assert_eq(s.parent.get_child_count(), 0, "late loads are not added")
	assert_eq(s.loaded_ids().size(), 0)
	assert_true(released.has("c00") and released.has("c01"), "their files are released")


func test_failed_fetch_is_not_retried_every_tick() -> void:
	var viewer := Node3D.new()
	add_child_autofree(viewer)
	var calls := [0]
	var s := ChunkStreamer.new()
	s.viewer = viewer
	s.parent = viewer
	s.fetch = func(_c: Dictionary) -> Dictionary:
		calls[0] += 1
		return {"ok": false, "message": "404"}
	add_child_autofree(s)
	s.setup(_chunks.slice(0, 1))
	watch_signals(s)
	for i in 5:
		s.update_now()
	assert_eq(calls[0], 1)
	assert_signal_emitted(s, "chunk_failed")
	assert_eq(s.in_flight(), 0)
