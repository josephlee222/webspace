extends GutTest
## 0.4.0 M23-B: the editor screen over a real project. The model opens a
## template on a worker, taps place cubes that undo and save, layers come
## and go, colours change kind, closing saves and reopening restores the
## camera; keys reach the model; the screen takes phone and desktop shapes;
## the start page's Create section makes a project and opens it. M23-C:
## the rail opens the Pieces and Stamps sheets, a picked piece lands where
## you tap and its inspector edits it, a stamp writes cubes, all on one undo.

const ROOT := "user://test_creator_editor"

var _was_compact := false
var _was_mode: InputMode.Kind


func before_all() -> void:
	InputActions.ensure_registered()


func before_each() -> void:
	CreatorProjects._remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(ROOT)
	_was_compact = AppState.compact
	_was_mode = InputMode.current


func after_each() -> void:
	AppState.compact = _was_compact
	InputMode.current = _was_mode


func after_all() -> void:
	CreatorProjects._remove_tree(ROOT)


func test_open_tap_undo_save_and_reopen() -> void:
	var m := await _open("lawn")
	assert_eq(m.project.state, CreatorProject.State.READY, m.project.error)
	assert_eq(m.project.title, "Test")
	assert_gt(m.layers.list().size(), 0)
	var before := m.project.source.world.layer_cubes(m.layers.current())
	m.cam.look(Vector3(0, 6, 8), Vector3(0, 0, 0))
	var centre := _centre(m)
	m.tools.tap(centre)
	assert_eq(m.project.source.world.layer_cubes(m.layers.current()), before + 1, "a tap places one cube")
	assert_eq(m.project.saved, CreatorProject.Saved.UNSAVED)
	assert_true(m.tools.can_undo())
	m.tools.undo()
	assert_eq(m.project.source.world.layer_cubes(m.layers.current()), before, "undo takes it back")
	m.tools.redo()
	assert_eq(m.project.source.world.layer_cubes(m.layers.current()), before + 1)

	m.tools.set_tool(CreatorTools.Tool.PAINT)
	assert_eq(m.tools.tool, CreatorTools.Tool.PAINT)
	m.tools.set_tool(CreatorTools.Tool.BLOCKS)
	m.tools.toggle_erase()
	m.tools.tap(centre)
	assert_eq(m.project.source.world.layer_cubes(m.layers.current()), before, "the eraser takes the cube away")
	m.tools.toggle_erase()
	m.tools.tap(centre)

	m.cam.focus = Vector3(1, 2, 3)
	m.cam.apply()
	var id := m.project.id
	m.close()
	assert_eq(m.project.state, CreatorProject.State.CLOSED)
	var back := CreatorSource.open(m.project.projects.source_dir(id))
	assert_eq(back.error, "")
	assert_eq(back.world.layer_cubes(0), before + 1, "closing saves the cube")
	m.open(id)
	await _wait_ready(m)
	assert_almost_eq(m.cam.focus, Vector3(1, 2, 3), Vector3.ONE * 0.01, "the camera comes back where it was")


func test_layers_colours_and_rename() -> void:
	var m := await _open("lawn")
	var n := m.layers.list().size()
	assert_eq(m.layers.add("  Trees\n", 0.25), "")
	assert_eq(m.layers.list().size(), n + 1)
	assert_eq(m.layers.list()[m.layers.current()].name, "Trees", "names are trimmed to one line")
	assert_ne(m.layers.add("Trees", 0.25), "", "names are unique")
	m.layers.set_visible(m.layers.current(), false)
	assert_false(m.layers.list()[m.layers.current()].visible)
	m.layers.set_locked(m.layers.current(), true)
	m.cam.look(Vector3(0, 6, 8), Vector3(0, 0, 0))
	var count := m.project.source.world.layer_cubes(m.layers.current())
	m.tools.tap(_centre(m))
	assert_eq(m.project.source.world.layer_cubes(m.layers.current()), count, "a locked layer takes no cubes")
	m.layers.remove(m.layers.current())
	assert_eq(m.layers.list().size(), n)

	var c := 5
	m.layers.set_colour(c)
	assert_eq(m.layers.colour(), c)
	m.layers.set_colour_kind(c, CreatorPalette.Kind.GLOW)
	assert_eq(m.layers.colour_kind(c), CreatorPalette.Kind.GLOW)
	m.layers.set_colour_kind(c, CreatorPalette.Kind.SOLID)
	assert_eq(m.layers.colour_kind(c), CreatorPalette.Kind.SOLID)
	m.layers.edit_colour(c, Color(0.2, 0.4, 0.6))
	assert_almost_eq(m.layers.palette()[c - 1].g, 0.4, 0.01, "swatch c - 1 is colour c")

	m.project.rename("  New name ")
	assert_eq(m.project.title, "New name")
	assert_eq(m.project.projects.meta(m.project.id).title, "New name")
	m.close()


func test_keys_reach_the_model() -> void:
	var m := await _open("lawn")
	m.cam.look(Vector3(0, 6, 8), Vector3(0, 0, 0))
	var before := m.project.source.world.layer_cubes(m.layers.current())
	m.tools.tap(_centre(m))
	var undo := InputEventAction.new()
	undo.action = InputActions.CREATE_UNDO
	undo.pressed = true
	assert_true(CreatorKeys.handle(undo, m, _centre(m)), "Ctrl+Z is the editor's")
	assert_eq(m.project.source.world.layer_cubes(m.layers.current()), before)
	var eraser := InputEventAction.new()
	eraser.action = InputActions.CREATE_ERASER
	eraser.pressed = true
	CreatorKeys.handle(eraser, m, _centre(m))
	assert_true(m.edit.erase, "X picks the eraser")
	m.close()


func test_problems_say_where() -> void:
	var m := await _open("lawn")
	for i in 20:
		m.tick(CreatorProject.CHECK_EVERY)
		await wait_process_frames(1)
	var ids := m.project.problems.map(func(p: Dictionary) -> String: return p.id)
	assert_false(ids.has("empty"), "a template is not empty")
	assert_false(ids.has("no_spawn"), "templates have a spawn")
	m.close()


func test_the_screen_takes_phone_and_desktop_shapes() -> void:
	for case: Array in [[Vector2i(390, 844), true], [Vector2i(844, 390), true], [Vector2i(1280, 720), false]]:
		AppState.compact = case[1]
		InputMode.current = InputMode.Kind.TOUCH if case[1] else InputMode.Kind.MOUSE
		var vp := SubViewport.new()
		vp.size = case[0]
		add_child_autofree(vp)
		var m := await _open("garden", vp)
		var screen := CreatorScreen.new()
		screen.model = m
		vp.add_child(screen)
		screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		await wait_process_frames(2)
		screen.refresh()
		screen._layout()
		var r := Rect2(Vector2.ZERO, Vector2(case[0]))
		for part: Control in [screen.top_bar, screen.rail, screen.tool_bar, screen.palette]:
			assert_true(part.visible, "%s shows" % part.name)
			assert_true(r.encloses(part.get_rect()), "%s on screen at %s: %s" % [part.name, case[0], part.get_rect()])
		if screen.hint.visible:
			assert_true(r.encloses(screen.hint.get_rect()), "the hint fits at %s: %s" % [case[0], screen.hint.get_rect()])
		screen.hint.text = "Box: 12 × 12 × 12 cubes · drag the round handles · tap Place, or Cancel to start again"
		screen._place()
		assert_true(r.encloses(screen.hint.get_rect()), "a long hint wraps at %s: %s" % [case[0], screen.hint.get_rect()])
		assert_lt(screen.hint.get_rect().end.y, screen.palette.position.y, "over the colours")
		assert_eq(screen.panel.visible, not case[1], "the inspector docks on desktops")
		assert_false(screen.status.visible, "no loading card once ready")
		var was := screen._inspector_showing()
		screen._toggle_inspector()
		await wait_process_frames(1)
		assert_ne(screen._inspector_showing(), was, "the Layers button shows or hides the inspector")
		m.close()


func test_the_ghost_goes_when_the_pointer_moves_onto_a_panel() -> void:
	AppState.compact = false
	InputMode.current = InputMode.Kind.MOUSE
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	add_child_autofree(vp)
	var m := await _open("garden", vp)
	var screen := CreatorScreen.new()
	screen.model = m
	screen.visible = true
	vp.add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await wait_process_frames(2)
	screen.refresh()
	screen._layout()
	vp.notify_mouse_entered()
	_move_mouse(vp, _centre(m))
	assert_false(m.tools.hover.is_empty(), "over the world: aiming at a cube")
	_move_mouse(vp, screen.rail.get_global_rect().get_center())
	assert_true(m.tools.hover.is_empty(), "over the tool rail: nothing")
	m.close()


func test_pieces_and_stamps_from_the_sheets() -> void:
	AppState.compact = false
	InputMode.current = InputMode.Kind.MOUSE
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	add_child_autofree(vp)
	var m := await _open("lawn", vp)
	var screen := CreatorScreen.new()
	screen.model = m
	vp.add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await wait_process_frames(2)
	m.cam.look(Vector3(0, 6, 8), Vector3(0, 0, 0))
	var pieces_before := m.tools.pieces.items().size()
	# Rail: Pieces picks the tool, a second press opens its sheet; picking
	# a sign places one where you tap.
	screen.rail.pieces.pressed.emit()
	assert_eq(m.tools.tool, CreatorTools.Tool.PIECES)
	var sheet := screen.dialogs.pieces_sheet
	assert_false(sheet.is_open(), "the first press only picks the tool")
	screen.rail.pieces.pressed.emit()
	await wait_process_frames(1)
	assert_true(sheet.is_open(), "the second opens the Pieces sheet")
	var row := sheet.list.get_node_or_null("Piece_sign_board") as ListRow
	assert_not_null(row, "the sheet lists the library")
	sheet.search.text = "zzz no such piece"
	sheet.search.text_changed.emit(sheet.search.text)
	assert_true(sheet.empty.visible, "a search with no match says so")
	sheet.search.text = ""
	sheet.search.text_changed.emit("")
	(sheet.list.get_node("Piece_sign_board") as ListRow).pressed.emit()
	assert_eq(m.tools.piece_tool.placing, "sign_board")
	m.tools.tap(_centre(m))
	assert_eq(m.tools.pieces.items().size(), pieces_before + 1, "one tap, one sign")
	var name := m.tools.selected_piece()
	assert_ne(name, "", "the new piece is selected")
	screen.refresh()
	await wait_process_frames(1)
	assert_true(screen.piece_inspector.visible, "its inspector shows")
	assert_false(screen.inspector.visible, "instead of the layer's")
	assert_true(screen.panel.visible, "the panel opens on desktops")
	assert_gt(screen.piece_inspector.settings_box.get_child_count(), 0, "with its settings")
	# A setting: only differences from the template are kept, and undo.
	m.tools.piece_tool.set_setting("text", "Hello")
	assert_eq(m.tools.pieces.settings(name).text, "Hello")
	m.tools.piece_tool.set_setting("colour", "#ffffff")
	m.tools.piece_tool.set_setting("text", "Welcome!")
	assert_false(m.tools.pieces._entry(name).get("params", {}).has("text"), "a default is not stored")
	m.tools.undo()
	assert_eq(m.tools.pieces.settings(name).text, "Hello", "undo takes back the last setting")
	m.tools.undo()
	assert_eq(m.tools.pieces.settings(name).colour, "#2f3a4a")
	m.tools.undo()
	assert_eq(m.tools.pieces.settings(name).text, "Welcome!", "quick changes to one setting are one step, like typing")
	m.tools.undo()
	assert_eq(m.tools.pieces.items().size(), pieces_before, "and then the piece goes")
	m.tools.redo()
	assert_eq(m.tools.pieces.items().size(), pieces_before + 1)
	# Stamps: the sheet lists the catalog; a tap writes the stamp, one undo.
	m.tools.deselect()
	screen.rail.stamps.pressed.emit()
	await wait_process_frames(1)
	assert_true(screen.dialogs.stamps_sheet.is_open(), "no stamp yet: the sheet opens at once")
	assert_not_null(screen.dialogs.stamps_sheet.grid.find_child("Stamp_oak", true, false))
	screen.dialogs.stamps_sheet.picked.emit("bench")
	assert_eq(m.tools.tool, CreatorTools.Tool.STAMPS)
	var cubes := m.project.source.world.layer_cubes(m.layers.current())
	m.tools.pointer_moved(_centre(m))
	assert_true(m.stage.ghost.visible, "the stamp's box follows the pointer")
	m.tools.tap(_centre(m))
	assert_gt(m.project.source.world.layer_cubes(m.layers.current()), cubes, "the stamp writes cubes")
	m.tools.undo()
	assert_eq(m.project.source.world.layer_cubes(m.layers.current()), cubes)
	screen.leave()
	m.close()


func test_create_section_makes_and_opens_a_space() -> void:
	var start := StartModel.new()
	start.projects = CreatorProjects.new(ROOT)
	assert_eq(start.my_spaces(), [])
	assert_eq(StartModel.templates().size(), CreatorProjects.TEMPLATE_NAMES.size())
	for t: Dictionary in StartModel.templates():
		assert_true(t.picture is Texture2D, "%s has a picture" % t.name)
	var opened: Array[String] = []
	start.project_requested.connect(func(id: String) -> void: opened.append(id))
	start.create_space("Mine", "island")
	assert_true(start.creating())
	for i in 200:
		await wait_process_frames(1)
		if not opened.is_empty():
			break
	assert_eq(opened.size(), 1, "creating opens the editor")
	var mine := start.my_spaces()
	assert_eq(mine.size(), 1)
	assert_eq(mine[0].title, "Mine")
	start.rename_project(opened[0], "Yours")
	assert_eq(start.my_spaces()[0].title, "Yours")

	var section := CreateSection.new(start)
	add_child_autofree(section)
	section.render()
	assert_eq(section.list.get_child_count(), 1)
	assert_false(section.empty.visible)
	start.remove_project(opened[0])
	section.render()
	assert_eq(section.list.get_child_count(), 0)
	assert_true(section.empty.visible, "no spaces says how to start one")
	await wait_process_frames(1)  # the old rows' queue_free


## Device session 2: from the start page the editor drew nothing on a
## phone, as the start page's curtain stayed closed over its world.
func test_the_app_shows_the_editor_world() -> void:
	var was_root := CreatorProjects.default_root
	CreatorProjects.default_root = ROOT
	var id := CreatorProjects.new(ROOT).create("Test", "garden")
	var main: Node = load("res://app/app.tscn").instantiate()
	main.settings_path = ROOT.path_join("settings.cfg")
	main.args_override = PackedStringArray()
	add_child_autofree(main)
	await wait_process_frames(4)
	assert_eq(main.nav.curtain.cover, 1.0, "the start page sits on the curtain")
	(main.creator as AppCreator).open_project(id)
	var m := Router.model(AppCreator.ROUTE) as CreatorModel
	var deadline := Time.get_ticks_msec() + 20000
	while (m.project.state != CreatorProject.State.READY or main.nav.curtain.visible) and Time.get_ticks_msec() < deadline:
		await wait_process_frames(1)
	assert_eq(m.project.state, CreatorProject.State.READY, m.project.error)
	assert_false(main.nav.curtain.visible, "the curtain opened on the editor's world")
	assert_false(get_viewport().disable_3d)
	assert_eq(get_viewport().get_camera_3d(), (main.creator as AppCreator).cam.camera)
	Router.close(AppCreator.ROUTE)
	await wait_process_frames(2)
	assert_eq(main.nav.curtain.cover, 1.0, "back on the start page")
	CreatorProjects.default_root = was_root
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func test_bars_reach_the_screen_edges_past_a_notch() -> void:
	AppState.compact = true
	InputMode.current = InputMode.Kind.TOUCH
	var vp := SubViewport.new()
	vp.size = Vector2i(844, 390)
	add_child_autofree(vp)
	var m := await _open("garden", vp)
	var area := SafeArea.new()
	vp.add_child(area)
	area.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await wait_process_frames(1)
	var notch := Vector4(44, 20, 30, 18)  # a sideways phone: cutout left, status bar, gesture bar
	area.apply(notch)
	var screen := CreatorScreen.new()
	screen.model = m
	screen.visible = true
	area.add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await wait_process_frames(2)
	screen.refresh()
	screen._layout()
	await wait_process_frames(1)
	var bar := screen.top_bar.get_global_rect()
	var rail := screen.rail.get_global_rect()
	assert_eq(bar.position, Vector2.ZERO, "the top bar reaches the top-left corner: no world shows past it")
	assert_almost_eq(bar.end.x, float(vp.size.x), 1.0, "and the right edge")
	assert_almost_eq(rail.position.x, 0.0, 1.0, "the rail reaches the left edge")
	assert_almost_eq(rail.end.y, float(vp.size.y), 1.0, "and the bottom")
	assert_almost_eq(rail.position.y, bar.end.y, 1.0, "right under the bar")
	var back := screen.top_bar.back.get_global_rect()
	assert_gte(back.position.x, notch.x - 0.5, "the buttons stay clear of the cutout")
	assert_gte(back.position.y, notch.y - 0.5, "and of the status bar")
	var column := (screen.rail.edge.get_child(0) as ScrollContainer).get_global_rect()
	assert_lte(column.end.y, vp.size.y - notch.w + 0.5, "and of the gesture bar (they scroll on a short phone)")
	assert_almost_eq(screen._world().position.y + notch.y, bar.end.y, 1.0, "the world starts under the bar")
	m.close()
	await wait_process_frames(1)


func _open(template: String, host: Node = null) -> CreatorModel:
	var m := CreatorModel.new()
	m.project.projects = CreatorProjects.new(ROOT)
	var stage := CreatorStage.new()
	var cam := CreatorCamera.new()
	var parent: Node = host if host else self
	parent.add_child(stage)
	parent.add_child(cam)
	autofree(stage)
	autofree(cam)
	cam.camera.current = true
	m.stage = stage
	m.cam = cam
	var id := m.project.projects.create("Test", template)
	assert_ne(id, "")
	m.open(id)
	await _wait_ready(m)
	return m


func _wait_ready(m: CreatorModel) -> void:
	for i in 300:
		m.tick(0.016)
		if m.project.state != CreatorProject.State.LOADING and not m.stage.busy():
			break
		await wait_process_frames(1)


func _move_mouse(vp: SubViewport, at: Vector2) -> void:
	var move := InputEventMouseMotion.new()
	move.position = at
	move.global_position = at
	vp.push_input(move, true)


func _centre(m: CreatorModel) -> Vector2:
	return m.cam.camera.get_viewport().get_visible_rect().size * 0.5
