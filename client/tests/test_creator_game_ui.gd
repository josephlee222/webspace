extends GutTest
## The Game tool on the editor's screen. An arena is made on a phone with taps
## and menus only (a team start each, a zone, lava, four rules), the pill
## saying what comes next until Try a round; the panel's Setup and Rules show
## and change the game; undo shows in both; a picked piece and the Layers
## button swap what the panel shows. The controls made for it: a stepper that
## keeps stepping while held, a radio list, a pill that hugs its sentence.

const ROOT := "user://test_creator_game_ui"

var _was_compact := false
var m: CreatorModel
var screen: CreatorScreen


func before_all() -> void:
	InputActions.ensure_registered()


func before_each() -> void:
	CreatorProjects._remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(ROOT)
	_was_compact = AppState.compact


func after_each() -> void:
	AppState.compact = _was_compact
	if screen:
		screen.leave()
		screen = null
	m = null


func after_all() -> void:
	CreatorProjects._remove_tree(ROOT)


func test_an_arena_on_a_phone_without_typing() -> void:
	await _open(true, Vector2i(400, 860))
	var pill := screen.game_pill
	screen.rail.game_pressed.emit()
	await _settle()
	assert_true(screen._compact)
	assert_true(screen.inspector_sheet.is_open(), "the ready-made starts")
	assert_false(pill.visible)
	(screen.inspectors.game.starts.get_node("Start_zone") as Card).pressed.emit()
	await _until(func() -> bool: return not screen.inspector_sheet.is_open())
	assert_true(m.tools.game.is_on())
	# The pill asks for the starts and the zone, one after the other.
	var asked := []
	for at in [Vector2(0, -90), Vector2(0, 90), Vector2(0, 0)]:
		assert_true(pill.visible, "after %s" % [asked])
		asked.append(pill.label.text)
		pill.button.pressed.emit()
		assert_ne(m.tools.piece_tool.placing, "", "the next tap puts it down")
		await _settle()
		assert_false(pill.visible, "while it waits for the tap")
		m.tools.tap(_centre() + at)
		m.tools.deselect()
		await _settle()
	assert_eq(asked, ["Put down a start for Red.", "Put down a start for Blue.", "Rule 2 needs a zone."])
	assert_eq(pill.button.text, "Try a round")
	assert_eq(CreatorHints.stand_ins(m), 2, "somebody to play against, and with")
	# Lava, and a rule for whoever touches it, and one that ends the round.
	m.tools.add_piece("hazard", {})
	m.tools.tap(_centre() + Vector2(60, 0))
	var lava := m.tools.selected_piece()
	m.tools.deselect()
	screen._open_game()
	screen.inspectors.game.tabs.selected.emit(CreatorGameInspector.Tab.RULES)
	var rules := screen.inspectors.game.rules
	assert_not_null(rules.get_node_or_null("Rule1"), "the start's rules are cards")
	await _choose(rules.get_node("AddRule"), &"touch")
	assert_eq(m.tools.game.rules()[2].when, {"on": "touch", "piece": lava}, "the only thing to touch is picked")
	await _choose(_part(rules, "If/AddIf"), &"round_on")
	await _choose(_part(rules, "Then/AddStep"), &"send")
	await _choose(_part(rules, "Then/AddStep"), &"points")
	var by := _part(rules, "Then/Step1").find_child("Param_by", true, false) as StepperRow
	by.stepper.step(-2)
	await _choose(rules.get_node("AddRule"), &"team_score")
	await _choose(_part(rules, "Then/AddStep"), &"end_round")
	assert_eq(m.tools.game.rules().size(), 4)
	assert_eq(m.tools.game.rules()[2].then, [{"do": "send", "who": "player"}, {"do": "points", "who": "player", "by": -1}])
	assert_eq(CreatorGameCheck.problems(m.tools.game), [] as Array[Dictionary])
	assert_true(CreatorGameCheck.next_step(m.tools.game).ready)
	(_part(rules, "Done") as Button).pressed.emit()
	await _settle()
	var said: Array = rules.find_children("*", "TonePill", true, false).map(func(p: TonePill) -> String: return p.text)
	assert_has(said, "Take 1 point from them")
	assert_has(said, "Only one team is in Zone")


func test_setup_changes_the_game_and_follows_undo() -> void:
	await _open(false, Vector2i(1280, 800))
	screen._open_game()
	m.tools.game.start(&"zone")
	await _settle()
	var setup := screen.inspectors.game.setup
	(setup.find_child("TeamCount", true, false) as SegmentedControl).selected.emit(2)
	await _settle()
	assert_eq(m.tools.game.pieces.teams().size(), 3)
	assert_not_null(setup.find_child("Row_team2", true, false))
	(setup.find_child("Row_team2", true, false) as ListRow).pressed.emit()
	await _settle()
	var name := setup.find_child("Param_name", true, false) as TextField
	name.text_changed.emit("Sea")
	assert_eq((setup.find_child("Row_team2", true, false) as ListRow).title, "Sea", "the row follows while typing")
	(setup.find_child("Win", true, false) as RadioList).rows[1].pressed.emit()
	await _settle()
	assert_eq(m.tools.game.value("win.by"), "first")
	assert_not_null(setup.find_child("Target", true, false), "a score to reach")
	m.tools.undo()
	m.tools.undo()
	m.tools.undo()
	screen.refresh()
	await _settle()
	assert_eq(m.tools.game.pieces.teams().size(), 2)
	assert_null(setup.find_child("Row_team2", true, false))
	assert_null(setup.find_child("Target", true, false))


func test_pieces_are_named_in_the_world() -> void:
	await _open(false, Vector2i(1280, 800))
	screen._open_game()
	m.tools.game.start(&"zone")
	for at in [Vector3(0, 0, 0), Vector3(0.25, 0, 0)]:
		m.tools.piece_tool.select("")
		var name := m.tools.pieces.add("team_start", at)
		m.tools.pieces.set_setting(name, "team", "team%d" % m.tools.pieces.pieces().size())
	m.tools.piece_tool.redraw()
	screen.refresh()
	screen.game_labels.follow(m.cam.camera, screen._world())
	var chips := screen.game_labels.get_children().filter(func(c: ScrimChip) -> bool: return c.visible)
	assert_eq(chips.size(), 2)
	assert_eq(chips[0].text + ", " + chips[1].text, "Red start, Blue start")
	assert_false((chips[0] as Control).get_rect().intersects((chips[1] as Control).get_rect()), "side by side, not on top of each other")
	var view := m.stage.markers.view("team_start")
	assert_eq(view.marker.modulate.a, 0.0, "the name stands in for the marker")
	m.tools.set_tool(CreatorTools.Tool.PIECES)
	screen.refresh()
	assert_eq(view.marker.modulate.a, 1.0)


func test_the_panel_shows_what_is_worked_on() -> void:
	await _open(false, Vector2i(1280, 800))
	screen._open_game()
	m.tools.game.start(&"empty")
	await _settle()
	var panels := screen.inspectors
	assert_true(panels.game.visible)
	assert_false(screen.rail.layers.button_pressed, "these are not the layers")
	assert_false(screen.palette.visible, "nothing is painted in a game")
	m.tools.add_piece("zone", {})
	m.tools.tap(_centre())
	await _settle()
	assert_true(panels.piece.visible, "a picked piece shows its own settings")
	screen.rail.layers_pressed.emit()
	await _settle()
	assert_true(panels.layer.visible, "Layers goes to the layers")
	assert_true(screen.panel.visible)
	assert_true(screen.rail.layers.button_pressed)
	screen.rail.layers_pressed.emit()
	await _settle()
	assert_false(screen.panel.visible, "and then hides them")


func test_a_stepper_keeps_stepping_while_held() -> void:
	var s := Stepper.make(0, 500, 10, "Points")
	s.by = 5
	add_child_autofree(s)
	s.plus.button_pressed = true
	s.plus.pressed.emit()
	assert_eq(s.value, 15, "a press is one step")
	s.format = func(n: int) -> String: return "%d points" % n
	var wide := s.label.custom_minimum_size.x
	s.set_value(500)
	assert_eq(s.label.custom_minimum_size.x, wide, "it keeps its width while it counts")
	assert_true(s.plus.disabled)


func test_a_radio_list_picks_one() -> void:
	var l := RadioList.make(["Most points when the time is up", "First to a score"], 0)
	add_child_autofree(l)
	watch_signals(l)
	l.rows[0].pressed.emit()
	assert_signal_not_emitted(l, "selected", "it is the one already")
	l.rows[1].pressed.emit()
	assert_signal_emitted_with_parameters(l, "selected", [1])
	assert_eq(l.rows[1].accessibility_description, "Chosen")
	assert_eq(l.rows[0].accessibility_description, "")


func test_a_tone_pill_wraps_when_it_must() -> void:
	var box := Control.new()
	add_child_autofree(box)
	var p := TonePill.make("Give everyone on that team 25 points", &"good")
	box.add_child(p)
	p.size.x = 600
	await wait_process_frames(3)
	var one := p.get_combined_minimum_size().y
	p.size.x = 140
	await wait_process_frames(3)
	assert_gt(p.get_combined_minimum_size().y, one)


func test_the_pill_hugs_its_words() -> void:
	var p := CreatorGamePill.new(CreatorModel.new())
	add_child_autofree(p)
	p.label.text = "Put down a start for Blue."
	p.button.text = "Put it down"
	var heights: Array[float] = []
	for room: float in [800.0, 200.0]:
		p.fit(room)
		var need := p.get_combined_minimum_size()
		assert_lte(need.x, room)
		CreatorLayout.put(p, Vector2.ZERO)
		await wait_process_frames(3)
		assert_eq(p.size, need, "right at once, not a frame later")
		heights.append(need.y)
	assert_false(heights[0] >= heights[1])
	assert_true(p.tall, "the button goes under the words where both don't fit")


# --- helpers --------------------------------------------------------------------

func test_the_pill_comes_back_when_the_sheet_closes() -> void:
	await _open(true, Vector2i(400, 860))
	screen._open_game()
	screen.model.tools.game.start(&"zone")
	await _settle()
	screen._open_inspector()
	await _settle()
	assert_false(screen.game_pill.visible, "the sheet lies over it")
	screen.inspector_sheet.close()
	assert_true(screen.game_pill.visible, "nothing else has to change first")


func _open(compact: bool, size: Vector2i) -> void:
	AppState.compact = compact
	var vp := SubViewport.new()
	vp.size = size
	add_child_autofree(vp)
	m = CreatorModel.new()
	m.project.projects = CreatorProjects.new(ROOT)
	m.stage = CreatorStage.new()
	m.cam = CreatorCamera.new()
	vp.add_child(m.stage)
	vp.add_child(m.cam)
	m.cam.camera.current = true
	m.open(m.project.projects.create("Arena", "lawn"))
	await _until(func() -> bool: return m.is_ready() or m.project.state == CreatorProject.State.FAILED)
	screen = CreatorScreen.new()
	screen.model = m
	vp.add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	AppState.compact = compact
	screen._layout()
	await _settle()
	m.cam.look(Vector3(0, 12, 8), Vector3.ZERO)


func _centre() -> Vector2:
	return m.cam.camera.unproject_position(Vector3.ZERO)


func _settle() -> void:
	await wait_process_frames(3)


func _until(done: Callable) -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while not done.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


## A part of the open rule: "If/AddIf", "Done".
func _part(rules: CreatorGameRules, path: String) -> Control:
	var at: Node = rules.get_node("Open")
	for part in path.split("/"):
		at = at.find_child(part, true, false)
	return at as Control


## Opens the menu of `button` and picks `id`.
func _choose(button: Node, id: StringName) -> void:
	(button as Button).pressed.emit()
	await _settle()
	var menus := get_tree().root.find_children("*", "Menu", true, false).filter(func(x: Menu) -> bool: return x.is_open())
	assert_eq(menus.size(), 1)
	if not menus.is_empty():
		assert_not_null((menus[0] as Menu).item(id), "the menu offers %s" % id)
		(menus[0] as Menu).pick(id)
	await _settle()
	screen.refresh()
	await _settle()
