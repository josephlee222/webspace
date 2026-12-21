extends GutTest
## Gate M24-A: the 3 x 3 test city (tools/gltfgen/district_fixtures.py,
## written by python tools/build.py assets) streams both rings at 30 m/s.
## Every frame, each tile is drawn by exactly one of its two chunks (the near
## district or the mid-ring tile it covers): no holes and no double drawing.
## No frame takes 33 ms or more, and a memory warning frees the far ring.

const SPEED := 30.0
const FPS := 60.0
const SIDE := 3

var _dir := ""


func before_all() -> void:
	_dir = ProjectSettings.globalize_path("res://tests/fixtures/districts/city3")


func _chunks() -> Array:
	var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_dir.path_join("space.json")))
	var out := []
	for c: Dictionary in m.chunks:
		var entry := {
			"id": c.id, "url": _dir.path_join(c.url),
			"min": Vector3(c.bounds[0][0], c.bounds[0][1], c.bounds[0][2]),
			"max": Vector3(c.bounds[1][0], c.bounds[1][1], c.bounds[1][2]),
		}
		for key in ["load", "free", "covers"]:
			if c.has(key):
				entry[key] = c[key]
		out.append(entry)
	return out


func _streamer(viewer: Node3D, chunks: Array) -> ChunkStreamer:
	var s := ChunkStreamer.new()
	var parent := Node3D.new()
	add_child_autofree(parent)
	s.parent = parent
	s.viewer = viewer
	s.fetch = func(c: Dictionary) -> Dictionary: return {"ok": true, "path": c.url, "pin": c.id}
	add_child_autofree(s)
	s.setup(chunks)
	return s


## Plans and lets loads land until nothing more is wanted.
func _settle(s: ChunkStreamer) -> void:
	for i in 600:
		s.update_now()
		await get_tree().process_frame
		if s.in_flight() == 0 and i > 2:
			s.update_now()
			if s.in_flight() == 0:
				return


## Tiles drawn by neither chunk, and by both, at this moment.
func _draw_faults(s: ChunkStreamer) -> Dictionary:
	var shown := s.shown_ids()
	var holes := []
	var doubles := []
	for i in SIDE:
		for j in SIDE:
			var n := ("near_%d_%d" % [i, j]) in shown
			var m := ("mid_%d_%d" % [i, j]) in shown
			if not n and not m:
				holes.append("%d_%d" % [i, j])
			elif n and m:
				doubles.append("%d_%d" % [i, j])
	return {"holes": holes, "doubles": doubles}


func test_flying_through_both_rings() -> void:
	if not FileAccess.file_exists(_dir.path_join("space.json")):
		fail_test("python tools/build.py assets writes the district test city to %s" % _dir)
		return
	var chunks := _chunks()
	assert_eq(chunks.size(), 2 * SIDE * SIDE, "a near district and a mid tile for each tile")

	var viewer := Node3D.new()
	add_child_autofree(viewer)
	# 300 m west of the centre, along the middle row of tiles (z = 0):
	# every mid tile is inside 350 m, no district inside 60 m.
	var start := Vector3(-300, 1.7, 0)
	var finish := Vector3(300, 1.7, 0)
	viewer.look_at_from_position(start, finish)
	var s := _streamer(viewer, chunks)
	await _settle(s)
	var first := s.loaded_ids()
	assert_eq(first.size(), SIDE * SIDE, "the mid ring is in before the flight: %s" % [first])
	assert_true(Array(first).all(func(id: String) -> bool: return id.begins_with("mid_")))

	var ever := {}
	var covered_events := [0]
	s.chunk_loaded.connect(func(id: String, _r: Node3D) -> void: ever[id] = true)
	s.chunk_covered.connect(func(_id: String, _covered: bool) -> void: covered_events[0] += 1)
	var holes := {}
	var doubles := {}
	var worst_ms := 0.0
	var frames := 0
	var plan_every := int(ChunkStreamer.PLAN_INTERVAL * FPS)
	var step := SPEED / FPS
	var last := Time.get_ticks_usec()
	while viewer.position.x < finish.x:
		viewer.position.x = minf(finish.x, viewer.position.x + step)
		frames += 1
		if frames % plan_every == 0:
			s.update_now()
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst_ms = maxf(worst_ms, (now - last) / 1000.0)
		last = now
		var faults := _draw_faults(s)
		for t: String in faults.holes:
			holes[t] = viewer.position.x
		for t: String in faults.doubles:
			doubles[t] = viewer.position.x
	await _settle(s)
	gut.p("district flight: %d frames, worst %.1f ms, %d chunks loaded on the way, %d cover changes" % [
		frames, worst_ms, ever.size(), covered_events[0]])
	assert_eq(holes, {}, "no tile is ever drawn by neither ring (tile: x where it happened)")
	assert_eq(doubles, {}, "no tile is ever drawn by both rings")
	assert_lt(worst_ms, 33.0, "no frame over 33 ms")
	var near_seen := ever.keys().filter(func(id: String) -> bool: return id.begins_with("near_"))
	assert_eq(near_seen.size(), SIDE * SIDE, "every district came in on the way (the outer rows are 32 m off)")
	assert_true(covered_events[0] >= 2 * SIDE * SIDE, "each tile was hidden and shown again")

	# 300 m east: the districts are gone, the mid ring draws the city again.
	var end := s.loaded_ids()
	assert_eq(end.size(), SIDE * SIDE, "only the mid ring is left: %s" % [end])
	assert_eq(_draw_faults(s), {"holes": [], "doubles": []})

	# A memory warning halves both rings: tiles over 210 m (half of 420) go.
	s.trim_memory()
	var kept := Array(s.loaded_ids())
	kept.sort()
	assert_eq(kept, ["mid_2_0", "mid_2_1", "mid_2_2"], "only the nearest column (about 205 m) stays")
	assert_eq(s.parent.get_child_count(), kept.size())
	await get_tree().process_frame  # the freed tiles go at the end of the frame


func test_a_stand_in_hides_only_once_its_district_is_in_the_tree() -> void:
	if not FileAccess.file_exists(_dir.path_join("space.json")):
		fail_test("python tools/build.py assets writes the district test city to %s" % _dir)
		return
	var chunks := _chunks().filter(func(c: Dictionary) -> bool: return c.id.ends_with("_1_1"))
	var viewer := Node3D.new()
	add_child_autofree(viewer)
	viewer.position = Vector3(-200, 1.7, 0)  # the mid tile only
	var s := _streamer(viewer, chunks)
	await _settle(s)
	assert_eq(s.shown_ids(), PackedStringArray(["mid_1_1"]))
	var order := []
	s.chunk_loaded.connect(func(id: String, root: Node3D) -> void:
		order.append("+%s %s" % [id, "in tree" if root.is_inside_tree() else "not in tree"]))
	s.chunk_covered.connect(func(id: String, covered: bool) -> void:
		order.append("%s %s" % [id, "hidden" if covered else "shown"]))
	viewer.position = Vector3(0, 1.7, 0)
	await _settle(s)
	assert_eq(order, ["mid_1_1 hidden", "+near_1_1 in tree"], "hidden in the same frame the district arrives")
	var mid: Node3D = s.parent.get_node("Chunk_mid_1_1")
	assert_false(mid.visible)
	assert_eq(mid.process_mode, Node.PROCESS_MODE_DISABLED, "its colliders are off too")
	assert_eq(s.shown_ids(), PackedStringArray(["near_1_1"]))

	order.clear()
	viewer.position = Vector3(-200, 1.7, 0)
	await _settle(s)
	assert_eq(order, ["mid_1_1 shown"], "the district went and the tile is back")
	assert_true(mid.visible)
	assert_eq(mid.process_mode, Node.PROCESS_MODE_INHERIT)
	assert_eq(s.loaded_ids(), PackedStringArray(["mid_1_1"]))


## Three rings (Neon City): a near district covers its mid tile, which covers
## a far block. With the mid tile never fetched (its district was in first),
## the far block still hides under the district, and shows again once the
## district has gone.
func test_rings_nest_through_a_tile_never_fetched() -> void:
	var box := {min = Vector3(-10, 0, -10), max = Vector3(10, 10, 10)}
	var chunks := [
		box.merged({id = "near", load = 60.0, covers = ["mid"]}),
		box.merged({id = "mid", load = 350.0, covers = ["far"]}),
		box.merged({id = "far", load = 10000.0}),
	]
	var links := ChunkStreamer.links_of(chunks)
	var root := Node3D.new()
	add_child_autofree(root)
	var state := {
		"near": {status = ChunkStreamer.Status.LOADED, root = root},
		"far": {status = ChunkStreamer.Status.LOADED, root = root},
	}
	assert_true(ChunkStreamer._all_shown(links.covered_by["far"], state, links.covered_by),
		"the far block is drawn over through the mid tile")
	var p := ChunkStreamer.plan(chunks, Vector3.ZERO, Vector3.FORWARD, state, 0, 1.0, links)
	assert_eq(p.load, [], "the mid tile is not fetched under its district")
	state.erase("near")
	assert_false(ChunkStreamer._all_shown(links.covered_by["far"], state, links.covered_by),
		"no district, no mid tile: the far block draws the place")
