extends GutTest
## 0.4.0 M23-B: the editor screen over a real project. The model opens a
## template on a worker, taps place cubes that undo and save, layers come
## and go, colours change kind, closing saves and reopening restores the
## camera; keys reach the model; the screen takes phone and desktop shapes;
## the start page's Create section makes a project and opens it.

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
	assert_eq(m.state, CreatorModel.State.READY, m.error)
	assert_eq(m.title, "Test")
	assert_gt(m.layers().size(), 0)
	var before := m.source.world.layer_cubes(m.layer())
	m.cam.look(Vector3(0, 6, 8), Vector3(0, 0, 0))
	var centre := _centre(m)
	m.tap(centre)
	assert_eq(m.source.world.layer_cubes(m.layer()), before + 1, "a tap places one cube")
	assert_eq(m.saved, CreatorModel.Saved.UNSAVED)
	assert_true(m.can_undo())
	m.undo()
	assert_eq(m.source.world.layer_cubes(m.layer()), before, "undo takes it back")
	m.redo()
	assert_eq(m.source.world.layer_cubes(m.layer()), before + 1)

	m.set_tool(CreatorModel.Tool.PAINT)
	assert_eq(m.tool, CreatorModel.Tool.PAINT)
	m.set_tool(CreatorModel.Tool.BLOCKS)
	m.toggle_erase()
	m.tap(centre)
	assert_eq(m.source.world.layer_cubes(m.layer()), before, "the eraser takes the cube away")
	m.toggle_erase()
	m.tap(centre)

	m.cam.focus = Vector3(1, 2, 3)
	m.cam.apply()
	var id := m.project_id
	m.close()
	assert_eq(m.state, CreatorModel.State.CLOSED)
	var back := CreatorSource.open(m.projects.source_dir(id))
	assert_eq(back.error, "")
	assert_eq(back.world.layer_cubes(0), before + 1, "closing saves the cube")
	m.open(id)
	await _wait_ready(m)
	assert_almost_eq(m.cam.focus, Vector3(1, 2, 3), Vector3.ONE * 0.01, "the camera comes back where it was")


func test_layers_colours_and_rename() -> void:
	var m := await _open("lawn")
	var n := m.layers().size()
	assert_eq(m.add_layer("  Trees\n", 0.25), "")
	assert_eq(m.layers().size(), n + 1)
	assert_eq(m.layers()[m.layer()].name, "Trees", "names are trimmed to one line")
	assert_ne(m.add_layer("Trees", 0.25), "", "names are unique")
	m.set_layer_visible(m.layer(), false)
	assert_false(m.layers()[m.layer()].visible)
	m.set_layer_locked(m.layer(), true)
	m.cam.look(Vector3(0, 6, 8), Vector3(0, 0, 0))
	var count := m.source.world.layer_cubes(m.layer())
	m.tap(_centre(m))
	assert_eq(m.source.world.layer_cubes(m.layer()), count, "a locked layer takes no cubes")
	m.remove_layer(m.layer())
	assert_eq(m.layers().size(), n)

	var c := 5
	m.set_colour(c)
	assert_eq(m.colour(), c)
	m.set_colour_kind(c, CreatorPalette.Kind.GLOW)
	assert_eq(m.colour_kind(c), CreatorPalette.Kind.GLOW)
	m.set_colour_kind(c, CreatorPalette.Kind.SOLID)
	assert_eq(m.colour_kind(c), CreatorPalette.Kind.SOLID)
	m.edit_colour(c, Color(0.2, 0.4, 0.6))
	assert_almost_eq(m.palette()[c - 1].g, 0.4, 0.01, "swatch c - 1 is colour c")

	m.rename("  New name ")
	assert_eq(m.title, "New name")
	assert_eq(m.projects.meta(m.project_id).title, "New name")
	m.close()


func test_keys_reach_the_model() -> void:
	var m := await _open("lawn")
	m.cam.look(Vector3(0, 6, 8), Vector3(0, 0, 0))
	var before := m.source.world.layer_cubes(m.layer())
	m.tap(_centre(m))
	var undo := InputEventAction.new()
	undo.action = InputActions.CREATE_UNDO
	undo.pressed = true
	assert_true(CreatorKeys.handle(undo, m, _centre(m)), "Ctrl+Z is the editor's")
	assert_eq(m.source.world.layer_cubes(m.layer()), before)
	var eraser := InputEventAction.new()
	eraser.action = InputActions.CREATE_ERASER
	eraser.pressed = true
	CreatorKeys.handle(eraser, m, _centre(m))
	assert_true(m.edit.erase, "X picks the eraser")
	m.close()


func test_problems_say_where() -> void:
	var m := await _open("lawn")
	for i in 20:
		m.tick(CreatorModel.CHECK_EVERY)
		await wait_process_frames(1)
	var ids := m.problems.map(func(p: Dictionary) -> String: return p.id)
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


func _open(template: String, host: Node = null) -> CreatorModel:
	var m := CreatorModel.new()
	m.projects = CreatorProjects.new(ROOT)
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
	var id := m.projects.create("Test", template)
	assert_ne(id, "")
	m.open(id)
	await _wait_ready(m)
	return m


func _wait_ready(m: CreatorModel) -> void:
	for i in 300:
		m.tick(0.016)
		if m.state != CreatorModel.State.LOADING and not m.stage.busy():
			break
		await wait_process_frames(1)


func _centre(m: CreatorModel) -> Vector2:
	return m.cam.camera.get_viewport().get_visible_rect().size * 0.5
