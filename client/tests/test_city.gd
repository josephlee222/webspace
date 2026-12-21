extends GutTest
## Gates M24-C and M24-D, CI part: walk through the packed Neon City with its three
## district rings streaming (M24-A). Every frame stays under 33 ms on the CI
## machine, memory stays under 1 GB, no chunk outstays its free radius, every
## drawn district comes in on the way, and each 96 m cell is drawn by exactly
## one of its rings (near district, mid stand-in or far block) at every frame.
##
## The city is heavy, so it is built only on request:
##   python3 samples/city/generate.py && python tools/build.py pack samples/city
## Without it this test is pending, unless WEBSPACE_CITY=1 (the city CI job)
## makes a missing city a failure.

const SPEED := 30.0  # m/s: faster than walking, to stress the streamer
const FPS := 60.0
const COLS := "ABCDEF"
const ROWS := 6
const RINGS: Array[String] = ["near", "mid", "far"]
## Cells the city draws in full (samples/city/districts.py KINDS in DRAWN).
const DRAWN := 36

var _dir := ""
var _max_fps := 0


func before_all() -> void:
	_dir = TestSamples.repo_root().path_join("build/packed/city")
	# Headless frames are not paced: a fast machine would run the walk at
	# twice SPEED or more against loads that take real time.
	_max_fps = Engine.max_fps
	Engine.max_fps = int(FPS)


func after_all() -> void:
	Engine.max_fps = _max_fps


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


static func _cells() -> Array[String]:
	var out: Array[String] = []
	for r in ROWS:
		for c in COLS:
			out.append("%s%d" % [c, r + 1])
	return out


## Cells drawn by no ring, and by more than one, at this moment.
static func _draw_faults(shown: PackedStringArray, cells: Array[String]) -> Dictionary:
	var holes := []
	var doubles := []
	for cell in cells:
		var n := 0
		for ring in RINGS:
			if ("%s_%s" % [ring, cell]) in shown:
				n += 1
		if n == 0:
			holes.append(cell)
		elif n > 1:
			doubles.append(cell)
	return {"holes": holes, "doubles": doubles}


static func _distance(c: Dictionary, p: Vector3) -> float:
	return ChunkStreamer.distance_to_box(AABB(c.min, c.max - c.min), p)


## A chunk stays past its free radius while a coarser chunk it covers is
## wanted but not in yet (no hole): what the streamer promises.
static func _holds(c: Dictionary, loaded: PackedStringArray, by_id: Dictionary, p: Vector3) -> bool:
	for id: String in c.get("covers", []):
		if id not in loaded and _distance(by_id[id], p) <= ChunkStreamer.load_radius(by_id[id]):
			return true
	return false


func _settle(s: ChunkStreamer) -> void:
	for i in 900:
		s.update_now()
		await get_tree().process_frame
		if s.in_flight() == 0 and i > 2:
			s.update_now()
			if s.in_flight() == 0:
				return


func test_walk_through_the_city() -> void:
	if not FileAccess.file_exists(_dir.path_join("space.json")):
		if OS.get_environment("WEBSPACE_CITY") == "1":
			fail_test("packed city missing at %s" % _dir)
		else:
			pending("city not built (python3 samples/city/generate.py && python tools/build.py pack samples/city)")
		return
	var chunks := _chunks()
	var cells := _cells()
	assert_eq(chunks.size(), 2 * cells.size() + DRAWN, "a far block and a mid stand-in per cell, %d districts" % DRAWN)

	var base: SpaceLoader.Result = await SpaceLoader.new().load_glb(_dir.path_join("scene.glb"))
	assert_true(base.ok(), base.message)
	add_child_autofree(base.root)

	var walker := Node3D.new()
	add_child_autofree(walker)
	# A ring along the avenues between the outer two columns and rows: from
	# the Spire west (Market), north between A and B (Gardens), east between
	# rows 1 and 2 (Stacks), south between E and F (Corporate Row, the
	# Docks), west between the canal rows 5 and 6 and back to the Spire.
	# Every cell comes within its near radius.
	var path: Array[Vector3] = [Vector3(0, 1.7, 0), Vector3(-192, 1.7, 0), Vector3(-192, 1.7, -192),
		Vector3(192, 1.7, -192), Vector3(192, 1.7, 192), Vector3(-192, 1.7, 192), Vector3(0, 1.7, 96),
		Vector3(0, 1.7, 0)]
	walker.look_at_from_position(path[0], path[1])
	var streamer := ChunkStreamer.new()
	streamer.parent = base.root
	streamer.viewer = walker
	streamer.fetch = func(c: Dictionary) -> Dictionary: return {"ok": true, "path": c.url, "pin": c.id}
	add_child_autofree(streamer)
	streamer.setup(chunks)
	await _settle(streamer)
	assert_eq(_draw_faults(streamer.shown_ids(), cells), {"holes": [], "doubles": []}, "whole before the walk")

	var by_id := {}
	for c: Dictionary in chunks:
		by_id[c.id] = c
	# The streamer re-plans every PLAN_INTERVAL, so a chunk may stay this
	# much past its free radius before it goes (two plans: one may have
	# held it for a stand-in that landed just after).
	var slack := 2.0 * SPEED * ChunkStreamer.PLAN_INTERVAL + 1.0
	var ever := {}
	for id in streamer.loaded_ids():  # in at the start
		ever[id] = true
	var events := []  # what happened in the current frame, for the worst one
	streamer.chunk_loaded.connect(func(id: String, _r: Node3D) -> void:
		ever[id] = true
		events.append("+" + id))
	streamer.chunk_unloaded.connect(func(id: String) -> void: events.append("-" + id))
	var worst_ms := 0.0
	var worst_events := []
	var peak_mem := 0.0
	var kept_too_far := {}
	var holes := {}
	var doubles := {}
	var frames := 0
	var plan_every := int(ChunkStreamer.PLAN_INTERVAL * FPS)
	var step := SPEED / FPS
	var last := Time.get_ticks_usec()
	for leg in path.size() - 1:
		var a := path[leg]
		var b := path[leg + 1]
		walker.look_at_from_position(a, b)
		var length := a.distance_to(b)
		var walked := 0.0
		while walked < length:
			walked = minf(length, walked + step)
			walker.position = a.lerp(b, walked / length)
			frames += 1
			if frames % plan_every == 0:
				streamer.update_now()
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			var ms := (now - last) / 1000.0
			if ms > worst_ms:
				worst_ms = ms
				worst_events = events.duplicate()
			events.clear()
			last = now
			var faults := _draw_faults(streamer.shown_ids(), cells)
			for cell: String in faults.holes:
				holes[cell] = walker.position
			for cell: String in faults.doubles:
				doubles[cell] = walker.position
			var loaded := streamer.loaded_ids()
			for id in loaded:
				var c: Dictionary = by_id[id]
				if _distance(c, walker.position) > ChunkStreamer.free_radius(c) + slack and not _holds(c, loaded, by_id,
						walker.position):
					kept_too_far[id] = walker.position
			peak_mem = maxf(peak_mem, Performance.get_monitor(Performance.MEMORY_STATIC))
	var near_seen := ever.keys().filter(func(id: String) -> bool: return id.begins_with("near_"))
	gut.p("city walk: %d frames, worst %.1f ms (%s), peak memory %.0f MB, %d districts drawn" % [
		frames, worst_ms, ", ".join(worst_events) if worst_events else "no chunk events", peak_mem / 1e6,
		near_seen.size()])
	assert_lt(worst_ms, 33.0, "no frame over 33 ms")
	assert_lt(peak_mem, 1e9, "under 1 GB")
	assert_eq(kept_too_far, {}, "no chunk outstays its free radius, but to hold a place (id: where)")
	assert_eq(holes, {}, "no cell is ever drawn by no ring (cell: where)")
	assert_eq(doubles, {}, "no cell is ever drawn by two rings (cell: where)")
	var missed := by_id.keys().filter(func(id: String) -> bool: return id.begins_with("near_") and id not in ever)
	assert_eq(missed, [], "the walk passes every drawn district")
