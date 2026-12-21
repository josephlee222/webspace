extends GutTest
## Traffic lanes (0.4.0 M24-B): "ws:traffic" node extras become TrafficLane
## MultiMeshes moved on the GPU from the shared clock. Gate: 400 cars on 12
## lanes (tools/gltfgen/traffic_fixtures.py, written by python
## tools/build.py assets) cost under 0.3 ms of a desktop frame.

const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")
const TOWN := "res://tests/fixtures/traffic/town12/scene.glb"
const GATE_MS := 0.3
const LANES := 12
const CARS := 400

var _path := ""
var _clock: Callable


func before_each() -> void:
	_clock = TrafficLane.clock


func after_each() -> void:
	TrafficLane.clock = _clock
	if _path != "":
		DirAccess.remove_absolute(_path)
		_path = ""


func _load(path: String) -> Node3D:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(path)
	assert_true(r.ok(), r.message)
	add_child_autofree(r.root)
	return r.root


func _load_bytes(bytes: PackedByteArray) -> Node3D:
	_path = OS.get_user_data_dir().path_join("traffic_%d.glb" % randi())
	var f := FileAccess.open(_path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	return await _load(_path)


func _lanes(root: Node) -> Array[TrafficLane]:
	var out: Array[TrafficLane] = []
	for n in root.find_children("*", "Node3D", true, false):
		if n is TrafficLane:
			out.append(n)
	return out


func test_read_checks_a_lane() -> void:
	var good := {"path": [[0, 0, 0], [10, 0, 0]], "loop": false, "speed": 8.0, "count": 5}
	var lane := TrafficLane.read(good)
	assert_eq(lane.path, PackedVector3Array([Vector3.ZERO, Vector3(10, 0, 0)]))
	assert_eq([lane.loop, lane.speed, lane.count], [false, 8.0, 5])
	assert_true(TrafficLane.read({"path": [[0, 0, 0], [1, 0, 0]], "speed": 1, "count": 1}).loop, "loops by default")
	for bad: Dictionary in [
		{"path": [[0, 0, 0]], "speed": 8.0, "count": 5},
		{"path": [[0, 0, 0], [1, 0]], "speed": 8.0, "count": 5},
		{"path": [[0, 0, 0], [1, 0, "x"]], "speed": 8.0, "count": 5},
		{"path": [[0, 0, 0], [1, 0, 0]], "speed": 200.0, "count": 5},
		{"path": [[0, 0, 0], [1, 0, 0]], "speed": 8.0, "count": 0},
		{"path": [[0, 0, 0], [1, 0, 0]], "speed": 8.0, "count": 5, "loop": 1},
	]:
		assert_eq(TrafficLane.read(bad), {}, str(bad))
	assert_eq(TrafficLane.read("lane"), {})


func test_everyone_sees_the_same_cars() -> void:
	# The phase depends only on the clock, so two visitors agree, and it
	# keeps its precision at today's Unix times.
	var t := 1_797_850_000.25
	assert_almost_eq(TrafficLane.phase_at(t, 10.0, 100.0), fposmod(t / 10.0, 1.0), 1e-6)
	assert_almost_eq(TrafficLane.phase_at(t + 1.0, 10.0, 100.0) - TrafficLane.phase_at(t, 10.0, 100.0), 0.1, 1e-6)
	assert_eq(TrafficLane.phase_at(t, 10.0, 100.0), TrafficLane.phase_at(t, 10.0, 100.0))


func test_a_clock_that_is_gone_falls_back_to_the_device() -> void:
	# The app sets the room's clock; once the app is gone the lanes keep going.
	var owner := Node.new()
	TrafficLane.clock = Callable(owner, &"get_instance_id")
	owner.free()
	assert_almost_eq(TrafficLane.now(), Time.get_unix_time_from_system(), 1.0)


func test_a_lane_from_extras() -> void:
	var root := await _load_bytes(GlbBuilder.with_triangle([
		{"name": "traffic_loop", "children": [2, 3], "extras": {"ws:traffic": {
			"path": [[0, 0, 0], [10, 0, 0], [10, 0, 10]], "loop": true, "speed": 5.0, "count": 5}}},
		{"name": "traffic_bad", "children": [4], "extras": {"ws:traffic": {"path": [[0, 0, 0]], "speed": 5.0,
			"count": 5}}},
		{"name": "traffic_loop_cab", "mesh": 0, "extras": {"ws:visible_until": 0.01}},
		{"name": "traffic_loop_van", "mesh": 0, "extras": {"ws:visible_until": 0.01}},
		{"name": "traffic_bad_cab", "mesh": 0, "extras": {"ws:visible_until": 0.01}},
	]))
	var lanes := _lanes(root)
	assert_eq(lanes.size(), 1, "the bad lane is left out")
	var lane := lanes[0]
	assert_almost_eq(lane.travel, 10.0 + 10.0 + sqrt(200.0), 1e-4, "a loop closes back to its start")
	var cars: Array = lane.get_children()
	assert_eq(cars.size(), 2, "one MultiMesh per model")
	assert_eq([cars[0].multimesh.instance_count, cars[1].multimesh.instance_count], [3, 2], "models take turns")
	assert_eq(TrafficLane.offsets_of(1, 2, 5), PackedFloat32Array([0.2, 0.6]), "evenly spaced, models in turn")
	assert_true(cars[0].custom_aabb.has_point(Vector3(10, 0, 10)), "the lane's box keeps cars from being culled")
	var m: ShaderMaterial = cars[0].multimesh.mesh.surface_get_material(0)
	assert_eq(m.shader, TrafficLane.SHADER)
	assert_eq(m.get_shader_parameter(&"point_count"), 4)
	assert_eq(root.find_children("traffic_*_cab", "", true, false), [], "the model nodes are gone")
	# Draw distances per tier.
	TrafficLane.apply_distance(cars[0], 150.0)
	assert_gt(cars[0].visibility_range_end, 150.0, "drawn while any of the lane is near")
	TrafficLane.apply_distance(cars[0], 0.0)
	assert_eq(cars[0].visibility_range_end, 0.0)


func test_phase_follows_the_clock() -> void:
	var root := await _load_bytes(GlbBuilder.with_triangle([
		{"name": "traffic_line", "children": [1], "extras": {"ws:traffic": {
			"path": [[0, 0, 0], [20, 0, 0]], "loop": false, "speed": 4.0, "count": 1}}},
		{"name": "traffic_line_cab", "mesh": 0},
	]))
	var lane: TrafficLane = _lanes(root)[0]
	assert_eq(lane.travel, 40.0, "back and forth goes the length twice")
	TrafficLane.clock = func() -> float: return 1000.0 + 5.0
	# process_frame comes before the frame's _process calls: wait for two.
	await get_tree().process_frame
	await get_tree().process_frame
	var m: ShaderMaterial = lane.get_child(0).multimesh.mesh.surface_get_material(0)
	assert_almost_eq(float(m.get_shader_parameter(&"phase")), fposmod(1005.0 * 4.0 / 40.0, 1.0), 1e-5)


func test_quality_sets_the_draw_distance() -> void:
	var root := await _load_bytes(GlbBuilder.with_triangle([
		{"name": "traffic_line", "children": [1], "extras": {"ws:traffic": {
			"path": [[0, 0, 0], [20, 0, 0]], "speed": 4.0, "count": 2}}},
		{"name": "traffic_line_cab", "mesh": 0},
	]))
	var q := QualityManager.new()
	add_child_autofree(q)
	var cars: MultiMeshInstance3D = _lanes(root)[0].get_child(0)
	q.tier = QualityManager.Tier.LOW
	q.apply_to_scene(root)
	assert_between(cars.visibility_range_end, 150.0, 200.0)
	q.tier = QualityManager.Tier.HIGH
	q.apply_to_scene(root)
	assert_eq(cars.visibility_range_end, 0.0, "every lane on High")


func test_gate_400_cars_on_12_lanes() -> void:
	if not FileAccess.file_exists(TOWN):
		fail_test("python tools/build.py assets writes the traffic test town to %s" % TOWN)
		return
	var root := await _load(ProjectSettings.globalize_path(TOWN))
	var lanes := _lanes(root)
	assert_eq(lanes.size(), LANES)
	var cars := 0
	var neon := false
	for lane in lanes:
		for mmi: MultiMeshInstance3D in lane.get_children():
			cars += mmi.multimesh.instance_count
			for s in mmi.multimesh.mesh.get_surface_count():
				neon = neon or mmi.multimesh.mesh.surface_get_material(s).get_shader_parameter(&"neon")
	assert_eq(cars, CARS)
	assert_true(neon, "the neon lamps keep glowing")
	# The lanes' whole frame cost: the clock and every lane's uniforms.
	var t := 1_797_850_000.0
	var frames := 300
	var started := Time.get_ticks_usec()
	for f in frames:
		t += 1.0 / 60.0
		var now := t
		TrafficLane.clock = func() -> float: return now
		for lane in lanes:
			lane._tick()
	var ms := float(Time.get_ticks_usec() - started) / 1000.0 / frames
	gut.p("traffic: %d cars on %d lanes, %.3f ms a frame" % [cars, lanes.size(), ms])
	assert_lt(ms, GATE_MS)
