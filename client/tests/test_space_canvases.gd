extends GutTest
## 0.4.0 M20-C: build canvases in the app. logic.json's canvases read with
## their palettes; the room's cells mesh by region on worker threads with
## the scene's voxel material; the room's revisions decide what shows;
## this visitor's edits show at once and roll back when refused; distance
## tiers and a triangle budget; blueprint outlines; hidden builds; the
## Build prompt; and the room's "space updated" goodbye.

const HUT_VOX := "res://native/core/tests/testdata/canvas_hut.vox"

const LOGIC := {
	"format": "webspace-logic/1",
	"palettes": {"warm": ["#c83c28", "#f0c850", "#3e6fa8"]},
	"canvases": {
		"bench": {"at": [2, 0, -3], "size": [8, 6, 8], "voxel": 0.25, "palette": "warm", "prompt": "Build",
			"range": 3},
		"turned": {"at": [10, 0, 0], "size": [20, 4, 4], "voxel": 0.5, "yaw": 90, "palette": ["#ffffff"]},
	},
}


class FakeRoom:
	extends RefCounted
	var builds: Array = []
	var canvases := true

	func stop() -> void:
		pass

	func has_canvases() -> bool:
		return canvases

	func send_build(canvas: String, edits: PackedByteArray, seq: int) -> bool:
		builds.append([canvas, edits, seq])
		return true

	func send_logic_input(_kind: String, _target: String, _button := "", _value := "", _index := -1) -> bool:
		return true


func test_logic_file_reads_canvases_and_palettes() -> void:
	var d := LogicDef.parse(JSON.stringify(LOGIC))
	assert_eq(d.palettes.warm.size(), 3)
	var bench: Dictionary = d.canvases.bench
	assert_eq(bench.at, Vector3(2, 0, -3))
	assert_eq(bench.size, Vector3i(8, 6, 8))
	assert_eq(bench.voxel, 0.25)
	assert_eq(bench.palette[0], Color.html("#c83c28"), "a named palette")
	assert_eq(bench.prompt, "Build")
	assert_eq(bench.range, 3.0)
	assert_eq(d.canvases.turned.yaw, 90.0)
	assert_eq(d.canvases.turned.range, Contract.DEFAULT_CANVAS_RANGE)
	assert_false(d.is_empty())
	var odd := LogicDef.parse(JSON.stringify({
		"format": "webspace-logic/1",
		"interactables": {"twin": {"at": [0, 0, 0]}},
		"canvases": {
			"twin": {"at": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.25, "palette": ["#ffffff"]},
			"big": {"at": [0, 0, 0], "size": [33, 4, 4], "voxel": 0.25, "palette": ["#ffffff"]},
			"tilted": {"at": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.25, "yaw": 45, "palette": ["#ffffff"]},
			"dull": {"at": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.25, "palette": "nope"},
			"fine": {"at": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.01, "palette": ["#ffffff"]},
			"odd": {"at": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.25, "palette": ["red"]},
		},
	}))
	assert_eq(odd.canvases.size(), 0, "a clash, too big, a turn that isn't square, no palette, too fine, a bad colour")
	assert_gt(odd.problems.size(), 0)


func test_room_cells_mesh_by_region_with_the_scene_material() -> void:
	var s := _space()
	var c: SpaceCanvases = s.logic.canvases
	var bench: CanvasView = c.views.bench
	assert_eq(bench.get_parent(), s.root)
	assert_eq(bench.position, Vector3(2, 0, -3))
	assert_almost_eq(c.views.turned.basis.x, Vector3(0, 0, -1), Vector3.ONE * 1e-5, "turned about +Y")
	assert_eq(c.material, s.material, "the scene's voxel material")
	var cells := _cells(Vector3i(8, 6, 8), func(x: int, y: int, z: int) -> int: return 1 + (x + z) % 3 if y < 2 else 0)
	s.logic.handle({type = "logic", full = true, canvases = {bench = {rev = 4, size = Vector3i(8, 6, 8), cells = cells,
		can_build = true, label = "Ada's hut", owner = "abcdefghijkl"}}})
	assert_eq(bench.rev, 4)
	assert_true(bench.can_build)
	await _meshed(c)
	var whole := bench.get_node_or_null(^"Whole") as MeshInstance3D
	assert_not_null(whole, "at rest a canvas is one mesh")
	assert_false(bench.by_region())
	assert_gt(bench.full_triangles(), 0)
	assert_eq(whole.mesh.surface_get_material(0), s.material)
	var label := bench.get_node_or_null(^"Label") as Label3D
	assert_eq(label.text, "Ada's hut")


func test_revisions_decide_what_shows() -> void:
	var s := _space()
	var c: SpaceCanvases = s.logic.canvases
	var v: CanvasView = c.views.bench
	var empty := PackedByteArray()
	empty.resize(8 * 6 * 8)
	s.logic.handle({type = "logic", full = true, canvases = {bench = {rev = 10, size = Vector3i(8, 6, 8), cells = empty}}})
	var at := v.index_of(Vector3i(1, 0, 1))
	s.logic.handle({type = "canvas_edits", batches = [{canvas = "bench", rev = 10, by = 7, seq = 1,
		edits = _edits([[at, 2]])}]})
	assert_eq(v.canvas.get_cell(Vector3i(1, 0, 1)), 0, "a batch no newer than our cells is old news")
	s.logic.handle({type = "canvas_edits", batches = [{canvas = "bench", rev = 11, by = 7, seq = 1,
		edits = _edits([[at, 2]])}]})
	assert_eq(v.canvas.get_cell(Vector3i(1, 0, 1)), 2)
	assert_eq(v.rev, 11)
	var older := empty.duplicate()
	s.logic.handle({type = "logic", canvases = {bench = {rev = 9, size = Vector3i(8, 6, 8), cells = older}}})
	assert_eq(v.canvas.get_cell(Vector3i(1, 0, 1)), 2, "older whole cells don't win")
	s.logic.handle({type = "logic", canvases = {bench = {rev = 11, size = Vector3i(8, 6, 8), cells = older}}})
	assert_eq(v.canvas.get_cell(Vector3i(1, 0, 1)), 0, "whole cells as new as ours replace them")


func test_own_edits_show_at_once_and_roll_back_when_refused() -> void:
	var s := _space()
	var c: SpaceCanvases = s.logic.canvases
	var v: CanvasView = c.views.bench
	var room := _join(s)
	var empty := PackedByteArray()
	empty.resize(8 * 6 * 8)
	s.logic.handle({type = "logic", full = true, canvases = {bench = {rev = 1, size = Vector3i(8, 6, 8), cells = empty,
		can_build = true}}})
	await _meshed(c)
	var before := v.full_triangles()
	assert_true(c.build("bench", [Vector3i(0, 0, 0), Vector3i(1, 0, 0)], PackedByteArray([2])))
	assert_eq(room.builds.size(), 1)
	assert_eq(room.builds[0][0], "bench")
	assert_eq(room.builds[0][1], _edits([[0, 2], [1, 2]]))
	var seq: int = room.builds[0][2]
	assert_eq(v.canvas.get_cell(Vector3i(1, 0, 0)), 2, "shown before the room answers")
	await wait_physics_frames(2)
	c._process(0.0)
	assert_true(v.by_region(), "while building, one mesh per region")
	assert_not_null(v.get_node_or_null(^"Region0"))
	assert_gt(v.full_triangles(), before, "on screen within two frames")
	assert_false(c.build("bench", [Vector3i(0, 0, 0)], PackedByteArray([2])), "nothing to change")
	assert_false(c.build("bench", [Vector3i(0, 0, 0)], PackedByteArray([9])), "past the palette")
	# The room takes the first and refuses the second (by = us, seq echoed).
	s.logic.handle({type = "canvas_edits", batches = [{canvas = "bench", rev = 2, by = 5, seq = seq,
		edits = _edits([[0, 2]])}]})
	assert_eq(v.canvas.get_cell(Vector3i(0, 0, 0)), 2)
	assert_eq(v.canvas.get_cell(Vector3i(1, 0, 0)), 0, "refused: back to the room's cells")
	assert_true(v.pending.is_empty())
	# A later prediction survives someone else's batch.
	assert_true(c.build("bench", [Vector3i(3, 0, 3)], PackedByteArray([1])))
	s.logic.handle({type = "canvas_edits", batches = [{canvas = "bench", rev = 3, by = 8, seq = 40,
		edits = _edits([[v.index_of(Vector3i(3, 0, 3)), 3]])}]})
	assert_eq(v.canvas.get_cell(Vector3i(3, 0, 3)), 1, "ours until the room answers us")
	# Big drags go in messages of 64.
	var many: Array = []
	for x in 8:
		for z in 8:
			for y in 2:
				many.append(Vector3i(x, 2 + y, z))
	room.builds.clear()
	assert_true(c.build("bench", many, PackedByteArray([3])))
	assert_eq(room.builds.size(), 2)
	assert_eq((room.builds[0][1] as PackedByteArray).size(), 64 * 3)
	# Not allowed, or an old room: nothing is sent or shown.
	v.can_build = false
	assert_false(c.build("bench", [Vector3i(5, 5, 5)], PackedByteArray([1])))
	v.can_build = true
	room.canvases = false
	assert_false(c.build("bench", [Vector3i(5, 5, 5)], PackedByteArray([1])))


func test_canvas_goes_back_to_one_mesh_when_building_stops() -> void:
	var s := _space()
	var c: SpaceCanvases = s.logic.canvases
	var v: CanvasView = c.views.bench
	_join(s)
	var cells := _cells(Vector3i(8, 6, 8), func(_x: int, y: int, _z: int) -> int: return 1 if y == 0 else 0)
	s.logic.handle({type = "logic", full = true, canvases = {bench = {rev = 1, size = Vector3i(8, 6, 8), cells = cells,
		can_build = true}}})
	await _meshed(c)
	var tris := v.full_triangles()
	assert_true(c.build("bench", [Vector3i(2, 1, 2)], PackedByteArray([2])))
	await _meshed(c)
	assert_true(v.by_region())
	assert_true((v.get_node(^"Region0") as MeshInstance3D).visible)
	assert_null((v.get_node(^"Whole") as MeshInstance3D).mesh, "the whole mesh went once the regions were in")
	v.built_ms -= CanvasView.ACTIVE_MS  # building stopped a while ago
	await _meshed(c)
	assert_false(v.by_region(), "one mesh again")
	assert_null(v.get_node_or_null(^"Region0"))
	assert_gt(v.full_triangles(), tris, "with the new block")


func test_build_prompt_only_with_a_build_view_in_reach() -> void:
	var s := _space()
	var logic: SpaceLogic = s.logic
	var c := logic.canvases
	logic.handle({type = "logic", full = true, canvases = {bench = {rev = 1, can_build = true}}})
	var near := Vector3(3, 0, -4)  # beside the bench's box
	assert_eq(logic.in_reach(near), PackedStringArray(), "no build view yet: no prompt")
	var opened: Array = []
	c.open_build = func(n: String) -> void: opened.append(n)
	assert_eq(logic.in_reach(near), PackedStringArray(["canvas:bench"]))
	assert_eq(logic.prompt("canvas:bench"), "Build")
	assert_eq(logic.in_reach(Vector3(2, 0, 10)), PackedStringArray(), "out of range")
	assert_true(logic.interact("canvas:bench"))
	assert_eq(opened, ["bench"])
	logic.handle({type = "logic", canvases = {bench = {rev = 2, can_build = false}}})
	assert_eq(logic.in_reach(near), PackedStringArray(), "not allowed to build now")


func test_builds_of_blocked_people_are_hidden() -> void:
	var s := _space()
	var c: SpaceCanvases = s.logic.canvases
	var blocked := {}
	c.blocked_ids = func() -> Dictionary: return blocked
	var cells := _cells(Vector3i(8, 6, 8), func(_x: int, y: int, _z: int) -> int: return 1 if y == 0 else 0)
	s.logic.handle({type = "logic", full = true, canvases = {bench = {rev = 1, size = Vector3i(8, 6, 8), cells = cells,
		owner = WebspaceCanvas.key_id("ed25519:bo"), label = "Bo's tower"}}})
	await _meshed(c)
	var v: CanvasView = c.views.bench
	assert_false(v.hidden_build)
	blocked[WebspaceCanvas.key_id("ed25519:bo")] = true
	c.refresh_hidden()
	assert_true(v.hidden_build)
	assert_false((v.get_node(^"Whole") as MeshInstance3D).visible)
	assert_eq((v.get_node(^"Label") as Label3D).text, "Hidden build")
	assert_eq(c.triangles(), 0)
	blocked.clear()
	c.refresh_hidden()
	assert_eq((v.get_node(^"Label") as Label3D).text, "Bo's tower")
	assert_eq((autofree(RoomPeople.new()) as RoomPeople).blocked_key_ids(), {}, "no blocks, no ids")


func test_blueprint_outline_shows_what_is_left_and_extras() -> void:
	var s := _space()
	var c: SpaceCanvases = s.logic.canvases
	var path := ProjectSettings.globalize_path(HUT_VOX)
	assert_true(FileAccess.file_exists(path))
	c.fetch = func(url: String, _a: String, _b: int, _p: int, _o: Array, _m: int) -> Dictionary:
		return {ok = url == "blueprints/hut.vox", path = path, pin = ""}
	var empty := PackedByteArray()
	empty.resize(8 * 6 * 8)
	empty[8 * 6 * 8 - 1] = 1  # an extra block in the far top corner
	s.logic.handle({type = "logic", full = true, canvases = {bench = {rev = 1, size = Vector3i(8, 6, 8), cells = empty,
		ghost = "blueprints/hut.vox"}}})
	await wait_until(func() -> bool: return c._blueprints.get("blueprints/hut.vox") != null, 5.0)
	c._ghost_wait = 0.0
	c._process(0.0)
	var ghost := c.views.bench.get_node_or_null(^"Ghost") as MultiMeshInstance3D
	assert_not_null(ghost)
	var bp: WebspaceCanvas = c._blueprints["blueprints/hut.vox"]
	assert_eq(ghost.multimesh.instance_count, bp.count() + 1, "every hut block to build, plus the extra")
	assert_true(ghost.visible)


func test_tiers_by_distance_and_budget() -> void:
	var s := _space()
	var c: SpaceCanvases = s.logic.canvases
	var cam := Camera3D.new()
	s.root.add_child(cam)
	cam.current = true
	var full := _cells(Vector3i(8, 6, 8), func(x: int, y: int, z: int) -> int: return 1 + (x * 3 + y + z * 5) % 3)
	s.logic.handle({type = "logic", full = true, canvases = {bench = {rev = 1, size = Vector3i(8, 6, 8), cells = full}}})
	cam.global_position = Vector3(3, 1, 0)
	c._tiers()
	assert_eq(c.views.bench.tier, CanvasView.Tier.FULL)
	cam.global_position = Vector3(3, 1, 50)
	c._tiers()
	assert_eq(c.views.bench.tier, CanvasView.Tier.COARSE)
	await _meshed(c)
	assert_gt(c.views.bench.coarse_triangles(), 0, "the coarse copy meshes when needed")
	assert_lt(c.views.bench.coarse_triangles(), c.views.bench.full_triangles() + 1000)
	cam.global_position = Vector3(3, 1, 200)
	c._tiers()
	assert_eq(c.views.bench.tier, CanvasView.Tier.HIDDEN)
	assert_eq(c.triangles(), 0)


func test_space_updated_kick_reloads_and_edits_reach_logic() -> void:
	var p := PresenceSync.new()
	add_child_autofree(p)
	watch_signals(p)
	p._handle({type = "kicked", code = PresenceSync.KICK_SPACE_UPDATED, message = "this space was updated"})
	assert_signal_emitted(p, "space_updated")
	p._handle({type = "canvas_edits", batches = []})
	assert_signal_emitted(p, "logic_received")


func _space() -> Dictionary:
	var root := Node3D.new()
	root.name = "Space"
	add_child_autofree(root)
	# A scene mesh with the kit's voxel material, as a voxel space has.
	var material := StandardMaterial3D.new()
	material.resource_name = "voxel_voxel"
	material.vertex_color_use_as_albedo = true
	var box := BoxMesh.new()
	box.material = material
	var mi := MeshInstance3D.new()
	mi.mesh = box
	root.add_child(mi)
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	logic.scene.add_root(root)
	logic.canvases.root = root
	logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	return {logic = logic, root = root, material = material}


func _join(s: Dictionary) -> FakeRoom:
	var presence := PresenceSync.new()
	add_child_autofree(presence)
	var room := FakeRoom.new()
	presence.room = room
	presence.state = "joined"
	presence.people.your_id = 5
	s.logic.presence = presence
	s.logic.canvases.presence = presence
	s.logic.live = true
	return room


func _meshed(c: SpaceCanvases) -> void:
	c._tier_wait = 0.0
	await wait_until(func() -> bool:
		c._process(0.0)
		return not c.busy(), 5.0)


static func _cells(size: Vector3i, colour: Callable) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(size.x * size.y * size.z)
	for y in size.y:
		for z in size.z:
			for x in size.x:
				out[x + size.x * (z + size.z * y)] = colour.call(x, y, z)
	return out


static func _edits(list: Array) -> PackedByteArray:
	var idx := PackedInt32Array()
	var col := PackedByteArray()
	for e: Array in list:
		idx.append(e[0])
		col.append(e[1])
	return WebspaceCanvas.pack_edits(idx, col)
