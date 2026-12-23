extends GutTest
## Every piece's settings, every If and Then line and the game's own settings
## fit the editor's side panel and a small phone's sheet at 150 % size. A row
## wider than the panel pushes the whole panel past the window's edge, so a
## new piece or line is checked here without a list to keep up.

const ROOT := "user://test_creator_inspectors"
## Room for the settings, dp: a 400 px wide phone at 150 % size, less the sheet's sides.
const PHONE_DP := 400.0 / 1.5 - 2.0 * UiTokens.SPACE_LG
const T := CreatorLines.Part.THEN
const IF := CreatorLines.Part.IF

var m: CreatorModel
var inspectors: CreatorInspectors
var _was_scale := 1.0


func before_all() -> void:
	InputActions.ensure_registered()


func before_each() -> void:
	CreatorProjects.remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(ROOT)
	m = CreatorModel.new()
	m.project.projects = CreatorProjects.new(ROOT)
	m.stage = add_child_autofree(CreatorStage.new())
	m.cam = add_child_autofree(CreatorCamera.new())
	m.open(m.project.projects.create("Test", "arena"))  # a game, so teams and rules show too
	for i in 1200:
		m.tick(0.016)
		if m.project.state != CreatorProject.State.LOADING and not m.stage.busy():
			break
		await wait_process_frames(1)
	assert_eq(m.project.state, CreatorProject.State.READY, m.project.error)
	inspectors = CreatorInspectors.new(m, autofree(CreatorDialogs.new(m)))
	add_child_autofree(inspectors)


func after_each() -> void:
	m.close()
	await wait_process_frames(1)


func after_all() -> void:
	CreatorProjects.remove_tree(ROOT)


func test_every_piece_fits() -> void:
	var lib := m.tools.pieces.lib
	for kind in lib.kinds():
		var name := m.tools.pieces.add(kind, Vector3(0, 0.125, 2))
		for p: Dictionary in lib.params(kind):
			if p.type == "questions":
				m.tools.pieces.set_setting(name, p.name, [{q = "Which one?", answers = ["One", "Two", "Three", "Four"], correct = 2},
					{q = "And here?", answers = ["Yes", "No"], correct = 0}])
			elif p.type == "points":
				m.tools.pieces.set_setting(name, p.name, [[-12.5, 10.25, -14.5], [12.5, 10.25, 14.5]])
		m.tools.piece_tool.select(name)
		await _fits(kind)
		m.tools.pieces.remove(name)


func test_every_line_fits() -> void:
	var lines := m.tools.game.lines
	var name := m.tools.pieces.add("button", Vector3(0, 0.125, 2))
	var p: Dictionary = m.tools.pieces.lib.params("button").filter(func(q: Dictionary) -> bool: return q.type == "steps")[0]
	var roles := CreatorLines.event_roles(p)
	m.tools.piece_tool.select(name)
	for which: CreatorLines.Part in [IF, T]:
		for kind in lines.offered(which, roles):
			var line := lines.new_line(which, kind, roles)
			var step := lines.new_line(T, lines.offered(T, roles)[0], roles)
			var value: Variant = CreatorLibrary.with_lines([line], [step, step]) if which == IF else [line, line]
			m.tools.pieces.set_setting(name, p.name, value)
			await _fits("%s %s" % ["If" if which == IF else "Then", kind])


func test_the_game_and_the_layer_fit() -> void:
	m.tools.deselect()
	await _fits("layer")
	m.tools.set_tool(CreatorTools.Tool.GAME)
	for tab: CreatorGameInspector.Tab in CreatorGameInspector.Tab.values():
		inspectors.game.tab = tab
		await _fits("game tab %d" % tab)
	for i in m.tools.pieces.game().rules.size():
		inspectors.game.open_rule(i)
		await _fits("game rule %d" % i)


func _fits(what: String) -> void:
	inspectors.choose(m)
	inspectors.fill(m)
	for room: float in [CreatorScreen.PANEL_DP - 2.0 * UiTokens.SPACE_LG, PHONE_DP]:
		inspectors.size = Vector2(Ui.dp(room), 0)
		await wait_process_frames(2)
		var need := inspectors.get_combined_minimum_size().x / Ui.ui_scale
		assert_lte(need, room + 0.5, "%s: %s" % [what, _widest(inspectors)])


## The deepest control that is as wide as the whole, to name the row at fault.
func _widest(c: Control) -> String:
	var at := c
	while true:
		var next: Control = null
		for k in at.get_children():
			if k is Control and k.visible and (next == null or k.get_combined_minimum_size().x > next.get_combined_minimum_size().x):
				next = k
		if next == null or next.get_combined_minimum_size().x < at.get_combined_minimum_size().x * 0.8:
			return "%s of %s" % [c.get_path_to(at), at.get_child(0) if at.get_child_count() else ""]
		at = next
	return ""


## A long question used to show only the words that fit one line.
func test_long_text_wraps() -> void:
	for at: Array in [["quiz_board", "Param_questions"], ["npc", "Param_lines"], ["notice_board", "Param_text"]]:
		var name := m.tools.pieces.add(at[0], Vector3(0, 0.125, 2))
		m.tools.piece_tool.select(name)
		inspectors.choose(m)
		inspectors.fill(m)
		await wait_process_frames(1)
		var box := inspectors.piece.settings_box.get_node(NodePath(at[1]))
		var areas := box.find_children("*", "TextEdit", true, false)
		assert_gt(areas.size(), 0, "%s: a box that wraps" % at[0])
		var area := (areas[0] as Node).get_parent() as TextArea
		area.edit.text = "How many hearts does an octopus have, and what are they for?"
		area.edit.text_changed.emit()
		assert_string_contains(JSON.stringify(m.tools.pieces.settings(name)), "an octopus have, and", "%s: saved as typed" % at[0])


## The buttons over the world became a circle once they took three rows.
func test_the_piece_buttons_keep_small_corners_in_rows() -> void:
	m.tools.piece_tool.select(m.tools.pieces.add("sign_board", Vector3(0, 0.125, 2)))
	var bar := CreatorActionBar.new(m)
	add_child_autofree(bar)
	bar.arrange(true)
	bar.show_state(m)
	bar.fit(Ui.dp(2000.0))
	assert_false(bar.tall, "a pill in one row")
	bar.fit(Ui.dp(200.0))
	assert_true(bar.tall, "a box in several")
