extends GutTest
## ToolGroup: pick-one and toggle sections, one tab stop with arrows inside, a
## fold into a Menu on phones, real key and pointer events, and the editor's
## and Build Yard's tools on it.

var _vp: SubViewport
var _scale_was := 1.0


func before_each() -> void:
	_scale_was = Ui.ui_scale
	_vp = SubViewport.new()
	_vp.size = Vector2i(900, 500)
	_vp.disable_3d = true
	_vp.gui_disable_input = false
	add_child_autofree(_vp)


func after_each() -> void:
	Ui.set_ui_scale(_scale_was)


func _group(vertical := false) -> ToolGroup:
	var g := ToolGroup.make(vertical)
	g.add_section(&"shape", ToolGroup.Kind.PICK_ONE, [
		{id = &"place", icon = &"box", text = "Place"},
		{id = &"line", icon = &"minus", text = "Line"},
		{id = &"fill", icon = &"paint-bucket", text = "Fill"}], "Shape")
	g.add_section(&"edit", ToolGroup.Kind.TOGGLES, [
		{id = &"mirror", icon = &"flip-horizontal-2", text = "Mirror"},
		{id = &"pick", icon = &"pipette", text = "Pick"}])
	_vp.add_child(g)
	return g


func _key(code: Key) -> void:
	for pressed: bool in [true, false]:
		var k := InputEventKey.new()
		k.keycode = code
		k.physical_keycode = code
		k.pressed = pressed
		_vp.push_input(k)
	await wait_process_frames(1)


func _click(c: Control) -> void:
	var at := c.get_global_rect().get_center()
	for pressed: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
		e.pressed = pressed
		_vp.push_input(e)
	await wait_process_frames(1)


func test_a_tap_asks_and_the_owner_answers() -> void:
	var g := _group()
	g.pick(&"place")
	await wait_process_frames(2)
	watch_signals(g)
	await _click(g.button(&"line"))
	assert_signal_emitted_with_parameters(g, "picked", [&"line"])
	assert_true(g.button(&"place").selected, "nothing moves until the owner says so")
	assert_false(g.button(&"line").button_pressed)
	g.pick(&"line")
	assert_eq([g.button(&"place").selected, g.button(&"line").selected], [false, true])
	assert_true(g.button(&"line").button_pressed, "a pressed state for screen readers")
	await _click(g.button(&"mirror"))
	assert_signal_emitted_with_parameters(g, "toggled", [&"mirror", true])
	g.set_on(&"mirror", true)
	await _click(g.button(&"mirror"))
	assert_signal_emitted_with_parameters(g, "toggled", [&"mirror", false], 1)
	assert_true(g.button(&"line").selected, "a toggle leaves the pick alone")


func test_one_tab_stop_and_arrows_inside() -> void:
	var g := _group()
	g.pick(&"line")
	await wait_process_frames(2)
	var stops := g.reachable().filter(func(b: IconButton) -> bool: return b.focus_mode == Control.FOCUS_ALL)
	assert_eq(stops, [g.button(&"line")], "one stop: the tool in use")
	g.button(&"line").grab_focus()
	await _key(KEY_RIGHT)
	assert_true(g.button(&"fill").has_focus(), "right moves along")
	await _key(KEY_RIGHT)
	assert_true(g.button(&"mirror").has_focus(), "and on into the next section")
	await _key(KEY_LEFT)
	await _key(KEY_LEFT)
	assert_true(g.button(&"line").has_focus())
	await _key(KEY_END)
	assert_true(g.button(&"pick").has_focus(), "End: the last")
	assert_eq(g.button(&"pick").focus_mode, Control.FOCUS_ALL, "the stop follows focus")
	assert_eq(g.button(&"line").focus_mode, Control.FOCUS_CLICK)
	await _key(KEY_HOME)
	assert_true(g.button(&"place").has_focus(), "Home: the first")
	watch_signals(g)
	await _key(KEY_ENTER)
	assert_signal_emitted_with_parameters(g, "picked", [&"place"])


func test_arrows_leave_past_the_ends() -> void:
	var before := Button.new()
	before.text = "Before"
	_vp.add_child(before)
	var g := _group()
	g.position = Vector2(200, 0)
	g.pick(&"place")
	await wait_process_frames(2)
	# Godot's own neighbours take over (named here: a SubViewport that
	# isn't drawn finds none by position).
	g.button(&"place").focus_neighbor_left = g.button(&"place").get_path_to(before)
	g.button(&"place").grab_focus()
	await _key(KEY_LEFT)
	assert_true(before.has_focus(), "a gamepad never gets stuck inside")


func test_fold_turns_a_pick_one_section_into_a_menu() -> void:
	var g := _group()
	g.pick(&"fill")
	g.folded = true
	await wait_process_frames(2)
	var fold := g.fold_button(&"shape")
	assert_true(fold.visible)
	assert_false(g.button(&"place").visible, "the shapes fold away")
	assert_true(g.button(&"mirror").visible, "toggles stay")
	assert_eq(fold.icon_name, &"paint-bucket", "the fold shows the shape in use")
	assert_true(fold.selected)
	watch_signals(g)
	await _click(fold)
	assert_not_null(g.menu, "a press opens the menu")
	g.menu.pick(&"line")
	assert_signal_emitted_with_parameters(g, "picked", [&"line"])
	g.pick(&"", &"shape")
	assert_false(fold.selected, "nothing in use (the eraser on): not selected")
	g.folded = false
	assert_false(fold.visible)
	assert_true(g.button(&"place").visible)
	if g.menu and is_instance_valid(g.menu):
		g.menu.close()
	await wait_process_frames(2)


func test_rules_only_between_shown_sections() -> void:
	var g := _group()
	await wait_process_frames(1)
	var rule := g.get_child(1) as Separator
	assert_true(rule is VSeparator, "a row gets upright rules")
	assert_true(rule.visible)
	g.show_section(&"shape", false)
	assert_false(rule.visible, "no rule with nothing before it")
	var down := _group(true)
	assert_true(down.get_child(1) is HSeparator)


func test_audit_at_ui_size_point_8_and_1_5() -> void:
	for ui_size: float in [0.8, 1.5]:
		Ui.set_ui_scale(ui_size)
		for labels: ToolGroup.Labels in [ToolGroup.Labels.UNDER, ToolGroup.Labels.BESIDE, ToolGroup.Labels.NONE]:
			var g := _group(labels == ToolGroup.Labels.UNDER)
			g.labels = labels
			g.pick(&"place")
			await wait_process_frames(2)
			var problems := UiAudit.touch_sizes(g) + UiAudit.names(g) + UiAudit.focusable(g)
			assert_eq(problems, PackedStringArray(), "%s at %.1fx" % [labels, ui_size])
			g.queue_free()
			await wait_process_frames(1)


func test_build_tools_on_a_tool_group() -> void:
	var tools := BuildTools.new()
	_vp.add_child(tools)
	var m := BuildModel.new()
	m.set_tool(BuildModel.Tool.ERASE)
	tools.show_state(m)
	assert_true(tools.button(&"erase").selected)
	assert_false(tools.button(&"mirror").selected)
	assert_eq(tools.button(&"place").theme_type_variation, &"", "filled, to read over the build")
	watch_signals(tools)
	tools.button(&"pick").pressed.emit()
	assert_signal_emitted_with_parameters(tools, "tool_picked", [BuildModel.Tool.PICK])
	tools.button(&"mirror").pressed.emit()
	assert_signal_emitted(tools, "mirror_pressed")
	assert_true(tools.undo.disabled, "nothing to undo yet")


## The rule between sections was chosen before the owner turned the group
## (Build Yard's tools had an upright rule in a column), and tools in one
## column had different widths.
func test_turning_a_group_turns_its_rules_and_evens_its_widths() -> void:
	var g := _group()
	assert_not_null(g.find_children("*", "VSeparator", true, false).front(), "upright between tools in a row")
	g.turn(true)
	await wait_process_frames(2)
	assert_eq(g.find_children("*", "VSeparator", true, false), [] as Array[Node])
	assert_eq(g.find_children("*", "HSeparator", true, false).size(), 1)
	var width := g.button(&"place").size.x
	for id: StringName in [&"line", &"fill", &"mirror", &"pick"]:
		assert_eq(g.button(id).size.x, width, String(id))


func test_icons_are_centred_when_their_names_go() -> void:
	var g := _group(true)
	g.labels = ToolGroup.Labels.NONE
	for id: StringName in [&"place", &"mirror"]:
		var b := g.button(id)
		assert_eq(b.icon_alignment, HORIZONTAL_ALIGNMENT_CENTER)
		assert_eq(b.vertical_icon_alignment, VERTICAL_ALIGNMENT_CENTER)
		assert_ne(b.accessibility_name, "", "still named")


## "X" beside the icon says which way it mirrors; its name stays Mirror.
func test_the_mirror_tool_says_its_axis_and_keeps_its_name() -> void:
	var bar := CreatorToolBar.new()
	_vp.add_child(bar)
	var m := CreatorModel.new()
	m.tools.mirror_axis = 0
	bar.show_state(m)
	var mirror := bar.tools.button(&"mirror")
	assert_eq(mirror.text, "X")
	assert_eq(mirror.icon_alignment, HORIZONTAL_ALIGNMENT_LEFT, "the icon is not under the letter")
	assert_eq(mirror.accessibility_name, "Mirror")
