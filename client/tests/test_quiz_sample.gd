extends GutTest
## v0.2 M11-B: the quiz hall keeps the contracts its rules, the gallery and
## the load bot rely on (samples/quiz/generate.py docstring): the spawn, the
## way back to the gallery, a pane node for each screen document, answer
## columns and the start podium within reach of solid floor, and logic.json
## naming them all (the personal answer sheet has no node: a sheet only).

var _space: Node3D
var _info: SpaceInfo
var _def: LogicDef


func before_all() -> void:
	var dir := TestSamples.quiz_dir()
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(dir.path_join("scene.glb"))
	assert_true(r.ok(), r.message)
	_space = r.root
	add_child(_space)
	_info = SpaceInfo.from_scene(_space)
	_def = LogicDef.parse(FileAccess.get_file_as_string(dir.path_join("logic.json")))
	await get_tree().physics_frame
	await get_tree().physics_frame


func after_all() -> void:
	if _space:
		_space.free()


func _ray_down(x: float, z: float) -> Dictionary:
	var from := Vector3(x, 4.5, z)
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 10)
	return _space.get_world_3d().direct_space_state.intersect_ray(q)


func test_spawn_and_the_way_back() -> void:
	assert_eq(_info.spawn_points.keys(), ["entrance"])
	assert_almost_eq(_info.pick_spawn("entrance").origin, Vector3(0, 0, 8.5), Vector3.ONE * 0.01)
	var links := {}
	for p in _space.find_children("*", "Node3D", true, false):
		if p.has_meta(OmiLinkExtension.META):
			links[String(p.name)] = p.get_meta(OmiLinkExtension.META)
	assert_eq(links, {"gallery_gate": "../gallery#quiz_door"})


func test_panes_and_logic_match() -> void:
	var nodes := {}
	for n in _space.find_children("*", "Node3D", true, false):
		if n.has_meta(WsPaneExtension.META):
			var pane: String = n.get_meta(WsPaneExtension.META).name
			nodes[pane] = nodes.get(pane, 0) + 1
	assert_eq(nodes, {"lobby": 1, "question": 1, "results": 1, "scores": 2}, "the screen's three, a scoreboard a side")
	assert_eq(_def.panes.keys().size(), 5)
	assert_false(nodes.has("answer"), "each player's answer sheet is a sheet only")
	assert_true(_def.panes.lobby.visible, "the lobby screen shows before the room speaks")
	assert_false(_def.panes.question.visible)
	for k in ["a", "b", "c", "d"]:
		assert_true(_def.interactables.has("answer_" + k))
		assert_eq(_def.lights.get("light_" + k, {}).get("nodes", PackedStringArray()), PackedStringArray(["spot_" + k]))


func test_columns_and_podium_stand_on_the_floor() -> void:
	for name: String in ["start", "answer_a", "answer_b", "answer_c", "answer_d"]:
		var at: Vector3 = _def.interactables[name].at
		# Someone standing a metre in front (south) of it is on the floor and in reach.
		var stand := Vector2(at.x, at.z + 1.0)
		var hit := _ray_down(stand.x, stand.y)
		assert_false(hit.is_empty(), "%s: floor in front" % name)
		if not hit.is_empty():
			assert_almost_eq(hit.position.y, 0.0, 0.01)
			assert_lt(Vector3(stand.x, 0.0, stand.y).distance_to(at), float(_def.interactables[name].range))
	var stage := _ray_down(0, -10.5)
	assert_false(stage.is_empty(), "the stage")
	if not stage.is_empty():
		assert_almost_eq(stage.position.y, 0.5, 0.01)
