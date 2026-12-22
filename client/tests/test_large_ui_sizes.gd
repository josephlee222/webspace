extends GutTest
## Parts that make room for themselves on a narrow phone or at a large UI
## size: what doesn't fit folds, wraps or moves, and nothing leaves the
## screen. (`build.py screens` audits every whole screen at UI size 1.5.)

var _vp: SubViewport


func before_each() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(400, 860)
	_vp.disable_3d = true
	add_child_autofree(_vp)


func after_each() -> void:
	Ui.set_ui_scale(1.0)


func _bar(ui_size: float) -> CreatorTopBar:
	Ui.set_ui_scale(ui_size)
	var bar := CreatorTopBar.new()
	_vp.add_child(bar)
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	var m := CreatorModel.new()
	m.project.title = "My garden"
	bar.arrange(true)
	bar.show_state(m)
	return bar


func test_the_editor_bar_folds_what_has_no_room_into_more() -> void:
	for ui_size: float in [1.0, 1.2, 1.5]:
		var bar := _bar(ui_size)
		await wait_process_frames(2)
		assert_true(bar.more.visible, "at %.1f" % ui_size)
		assert_true(bar.publish.visible, "Publish always shows")
		assert_lte(bar.size.x, 400.0, "the bar is no wider than the phone at %.1f" % ui_size)
		assert_eq(UiAudit.clipped_text(_vp), PackedStringArray(), "at %.1f" % ui_size)
		bar.free()
	var small := _bar(1.0)
	await wait_process_frames(2)
	assert_true(small.undo.visible, "Undo is the last tool to go")
	assert_false(small.walk.visible)


func test_more_does_what_the_hidden_buttons_do() -> void:
	var bar := _bar(1.5)
	await wait_process_frames(2)
	watch_signals(bar)
	bar.more.pressed.emit()
	for id: StringName in [&"rename", &"undo", &"redo", &"walk", &"budget"]:
		assert_not_null(bar.more_menu.item(id), String(id))
		bar.more_menu.picked.emit(id)
	for s: String in ["rename_pressed", "undo_pressed", "redo_pressed", "walk_pressed", "budget_pressed"]:
		assert_signal_emitted(bar, s)
	bar.more_menu.close()


func test_a_wide_bar_shows_everything() -> void:
	_vp.size = Vector2i(860, 400)
	var bar := _bar(1.0)
	await wait_process_frames(2)
	assert_false(bar.more.visible)
	for c: Control in [bar.walk, bar.undo, bar.redo, bar.budget]:
		assert_true(c.visible, String(c.name))


func test_the_tool_bar_drops_names_then_becomes_a_column() -> void:
	var bar := CreatorToolBar.new()
	_vp.add_child(bar)
	bar.arrange(true)
	bar.show_state(CreatorModel.new())
	bar.fit(1000.0)
	assert_eq(bar.tools.labels, ToolGroup.Labels.BESIDE)
	var wide := bar.get_combined_minimum_size().x
	bar.fit(wide - 1.0)
	assert_eq(bar.tools.labels, ToolGroup.Labels.NONE)
	assert_false(bar.tools.vertical)
	bar.fit(100.0)
	assert_true(bar.tools.vertical)
	assert_lte(bar.get_combined_minimum_size().x, 100.0)


func test_the_action_bar_wraps_into_rows() -> void:
	var m := CreatorModel.new()
	var bar := CreatorActionBar.new(m)
	_vp.add_child(bar)
	bar.arrange(true)
	for c: Control in bar.grid.get_children():
		c.visible = true
	bar.add_piece.label_shown = false
	bar.stamp.label_shown = false
	bar.fit(1000.0)
	assert_eq(bar.grid.columns, bar.grid.get_child_count(), "one row where there is room")
	bar.fit(300.0)
	assert_lte(bar.get_combined_minimum_size().x, 300.0)
	assert_gt(bar.grid.columns, 1)


func test_the_grid_height_moves_under_a_long_bar() -> void:
	var bar := CreatorToolBar.new()
	var plane := Control.new()
	plane.custom_minimum_size = Vector2(60, 100)
	_vp.add_child(bar)
	_vp.add_child(plane)
	bar.arrange(true)
	bar.show_state(CreatorModel.new())
	bar.visible = true
	bar.fit(1000.0)
	var wide := bar.get_combined_minimum_size().x
	CreatorLayout.place_tools(Rect2(0, 0, wide + 200.0, 700), 12.0, [bar], plane)
	assert_eq(plane.position.y, 12.0, "side by side")
	CreatorLayout.place_tools(Rect2(0, 0, wide + 40.0, 700), 12.0, [bar], plane)
	assert_gte(plane.position.y, bar.position.y + bar.size.y, "under it")
	assert_false(plane.get_rect().intersects(bar.get_rect()))


func test_fit_grid_takes_the_columns_that_fit() -> void:
	var g := FitGrid.make(3)
	for i in 6:
		var c := Control.new()
		c.custom_minimum_size = Vector2(100, 20)
		g.add_child(c)
	_vp.add_child(g)
	g.size = Vector2(1000, 10)
	await wait_process_frames(2)
	assert_eq(g.columns, 3, "never more than asked")
	g.size.x = 250.0
	await wait_process_frames(2)
	assert_eq(g.columns, 2)
	assert_almost_eq((g.get_child(0) as Control).size.x, (g.get_child(1) as Control).size.x, 0.01)
	assert_lte(g.get_combined_minimum_size().x, 100.0, "one cell: it never widens a page")


func test_a_long_section_title_wraps_instead_of_widening_the_page() -> void:
	Ui.set_ui_scale(1.5)
	var h := SectionHeader.make("Spaces on a.long.host.example", "37 people here", "See all", func() -> void: pass)
	_vp.add_child(h)
	assert_lt(h.get_combined_minimum_size().x, 300.0)


func test_a_phone_held_sideways_stays_sideways_at_every_ui_size() -> void:
	_vp.size = Vector2i(860, 400)
	for ui_size: float in [0.8, 1.0, 1.5]:
		Ui.set_ui_scale(ui_size)
		assert_true(Ui.is_phone_sideways(_vp), "at %.1f" % ui_size)
		assert_false(Sheet.bottom_fits(_vp), "sheets go down the side at %.1f" % ui_size)
	_vp.size = Vector2i(400, 860)
	assert_false(Ui.is_phone_sideways(_vp))


func test_the_palette_shows_what_fits() -> void:
	var bar := PaletteBar.make(10, 34.0)
	_vp.add_child(bar)
	var colours := PackedColorArray()
	for i in 20:
		colours.append(Color.from_hsv(i / 20.0, 0.5, 0.8))
	bar.set_colours(colours)
	bar.fit(1000.0, 10, 34.0, false)
	assert_eq(bar.shown, 10)
	bar.fit(260.0, 10, 34.0, false)
	assert_lte(bar.get_combined_minimum_size().x, 260.0)
	assert_gte(bar.shown, PaletteBar.LEAST)


func test_the_emote_wheel_is_round_and_on_a_short_screen() -> void:
	_vp.size = Vector2i(860, 400)
	Ui.set_ui_scale(1.5)
	var ring := RadialMenu.make([{icon = &"hand", label = "Wave"}, {icon = &"sparkles", label = "Clap"},
		{icon = &"armchair", label = "Sit"}, {icon = &"party-popper", label = "Cheer"}])
	_vp.add_child(ring)
	ring.open_at(Vector2(800, 390))
	await wait_process_frames(1)
	for b in ring.buttons:
		assert_almost_eq(b.size.x, b.size.y, 0.5, "%s is round" % b.text)
		assert_true(Rect2(0, 0, 860, 400).grow(0.5).encloses(Rect2(b.position, b.size)), "%s is on screen" % b.text)
	for i in ring.buttons.size():
		var next := ring.buttons[(i + 1) % ring.buttons.size()]
		assert_gte(ring.buttons[i].get_rect().get_center().distance_to(next.get_rect().get_center()), next.size.x)
	ring.close()
