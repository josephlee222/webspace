extends GutTest
## Gate M5, CI part: walk through the packed city (M5.8) with chunk
## streaming (M5.4). Every frame stays under 33 ms on the CI machine, memory
## stays under 1 GB, and only the chunks around the walker are kept.
##
## The city is heavy, so it is built only on request:
##   python tools/build.py assets --city && python tools/build.py pack samples/city
## Without it this test is pending, unless WEBSPACE_CITY=1 (the city CI job)
## makes a missing city a failure.

const SPEED := 20.0  # m/s: faster than walking, to stress the streamer

var _dir := ""


func before_all() -> void:
	_dir = TestSamples.repo_root().path_join("build/packed/city")


func _manifest_chunks() -> Array:
	var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_dir.path_join("space.json")))
	var out := []
	for c: Dictionary in m.chunks:
		out.append({
			"id": c.id, "url": _dir.path_join(c.url),
			"min": Vector3(c.bounds[0][0], c.bounds[0][1], c.bounds[0][2]),
			"max": Vector3(c.bounds[1][0], c.bounds[1][1], c.bounds[1][2]),
		})
	return out


func test_walk_through_the_city() -> void:
	if not FileAccess.file_exists(_dir.path_join("space.json")):
		if OS.get_environment("WEBSPACE_CITY") == "1":
			fail_test("packed city missing at %s" % _dir)
		else:
			pending("city not built (python tools/build.py assets --city && python tools/build.py pack samples/city)")
		return
	var chunks := _manifest_chunks()
	assert_eq(chunks.size(), 12)

	var base: SpaceLoader.Result = await SpaceLoader.new().load_glb(_dir.path_join("scene.glb"))
	assert_true(base.ok(), base.message)
	add_child_autofree(base.root)

	var walker := Node3D.new()
	add_child_autofree(walker)
	var streamer := ChunkStreamer.new()
	streamer.parent = base.root
	streamer.viewer = walker
	streamer.fetch = func(c: Dictionary) -> Dictionary: return {"ok": true, "path": c.url, "pin": c.id}
	add_child_autofree(streamer)
	streamer.setup(chunks)

	# West to east along the middle street, then back along a northern one.
	var path: Array[Vector3] = [Vector3(-190, 1.7, 0), Vector3(190, 1.7, 0), Vector3(190, 1.7, -96), Vector3(-190, 1.7, -96)]
	var worst_ms := 0.0
	var peak_mem := 0.0
	var max_loaded := 0
	var kept_too_far := 0
	var boxes := {}
	for c: Dictionary in chunks:
		boxes[c.id] = AABB(c.min, c.max - c.min)
	# The streamer re-plans every PLAN_INTERVAL, so a chunk may stay this
	# much past UNLOAD_RADIUS before it goes.
	var slack := SPEED * ChunkStreamer.PLAN_INTERVAL + 1.0
	var loaded_ever := {}
	var events := []  # what happened in the current frame, for the worst one
	streamer.chunk_loaded.connect(func(id: String, _r: Node3D) -> void:
		loaded_ever[id] = true
		events.append("+" + id))
	streamer.chunk_unloaded.connect(func(id: String) -> void: events.append("-" + id))
	var worst_events := []
	for leg in path.size() - 1:
		var a := path[leg]
		var b := path[leg + 1]
		walker.look_at_from_position(a, b)
		# Moves by real time, like a person would, so the streamer's 4 Hz
		# plan sees the same distances as on a device.
		var length := a.distance_to(b)
		var walked := 0.0
		var last := Time.get_ticks_usec()
		while walked < length:
			await get_tree().process_frame
			walked = minf(length, walked + SPEED * get_process_delta_time())
			walker.position = a.lerp(b, walked / length)
			var now := Time.get_ticks_usec()
			var ms := (now - last) / 1000.0
			if ms > worst_ms:
				worst_ms = ms
				worst_events = events.duplicate()
			events.clear()
			last = now
			var loaded := streamer.loaded_ids()
			max_loaded = maxi(max_loaded, loaded.size())
			for id in loaded:
				if ChunkStreamer.distance_to_box(boxes[id], walker.position) > ChunkStreamer.UNLOAD_RADIUS + slack:
					kept_too_far += 1
			peak_mem = maxf(peak_mem, Performance.get_monitor(Performance.MEMORY_STATIC))
	gut.p("city walk: worst frame %.1f ms (%s), peak memory %.0f MB, at most %d of 12 chunks, %d visited" % [
		worst_ms, ", ".join(worst_events) if worst_events else "no chunk events", peak_mem / 1e6, max_loaded,
		loaded_ever.size()])
	assert_lt(worst_ms, 33.0, "no frame over 33 ms")
	assert_lt(peak_mem, 1e9, "under 1 GB")
	assert_eq(kept_too_far, 0, "no chunk is kept beyond the unload radius")
	# 96 m chunks and a 90 m radius: at most the 3 x 3 block around you.
	assert_lte(max_loaded, 9, "streaming keeps only nearby chunks")
	assert_eq(loaded_ever.size(), 12, "the walk passes every chunk")
