extends GutTest
## Lists and grids: rows, sections, cards and tiles, by tap and by key.


func before_each() -> void:
	Motion.reduce_motion = true


func after_each() -> void:
	Motion.reduce_motion = false
	Ui.set_ui_scale(1.0)
	UiStack.keyboard_nav = false


func _host(size := Vector2(1280, 720)) -> Control:
	var host := Control.new()
	host.size = size
	add_child_autofree(host)
	return host


func _wide_host() -> Control:
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	return host


## A full-screen root on a layer above the test runner's own UI.
func _root() -> Control:
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child_autofree(layer)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	return root


## A real click (press and release) at the centre of `c`, or at `at`.
func _click(c: Control, at := Vector2(-1, -1)) -> void:
	var local := c.size * 0.5 if at.x < 0.0 else at
	var p := get_viewport().get_final_transform() * (c.get_global_transform_with_canvas() * local)
	for pressed: bool in [true, false]:
		var m := InputEventMouseButton.new()
		m.button_index = MOUSE_BUTTON_LEFT
		m.position = p
		m.global_position = p
		m.pressed = pressed
		m.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		Input.parse_input_event(m)
		Input.flush_buffered_events()
		await wait_process_frames(2)


func _key(code: Key) -> void:
	for pressed: bool in [true, false]:
		var k := InputEventKey.new()
		k.keycode = code
		k.physical_keycode = code
		k.pressed = pressed
		Input.parse_input_event(k)
		Input.flush_buffered_events()
		await wait_process_frames(1)


func test_list_row_parts() -> void:
	var host := _host()
	var row := ListRow.make("Plaza", "webspace.cat2.link · now", &"history")
	row.add_chevron()
	host.add_child(row)
	await wait_process_frames(1)
	assert_gte(row.get_combined_minimum_size().y, Ui.MIN_TOUCH, "touch height")
	assert_true(row.subtitle_label.visible)
	assert_eq(row.subtitle_label.theme_type_variation, &"CaptionLabel")
	assert_eq(row.accessibility_name, "Plaza")
	var plain := ListRow.make("Ada")
	var sw := plain.add_switch(false)
	host.add_child(plain)
	await wait_process_frames(1)
	assert_false(plain.subtitle_label.visible)
	plain.pressed.emit()
	assert_true(sw.button_pressed, "a tap on the row flips its switch")


func test_card_taps_and_long_presses() -> void:
	var host := _wide_host()
	var card := Card.new()
	card.custom_minimum_size = Vector2(200, 100)
	host.add_child(card)
	await wait_process_frames(1)
	watch_signals(card)
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = Vector2(50, 50)
	card._gui_input(down)
	var up := down.duplicate() as InputEventMouseButton
	up.pressed = false
	card._gui_input(up)
	assert_signal_emitted(card, "pressed")
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	right.pressed = true
	card._gui_input(right)
	assert_signal_emitted(card, "long_pressed", "right click is a long press")
	card._gui_input(down)
	await wait_seconds(Card.HOLD_TIME + 0.1)
	card._gui_input(up)
	assert_signal_emit_count(card, "pressed", 1, "a hold does not also tap")
	assert_signal_emit_count(card, "long_pressed", 2)


func test_tile_grid_picks_by_click_and_by_keys() -> void:
	var root := _root()
	var grid := TileGrid.new()
	grid.size = Vector2(520, 0)
	root.add_child(grid)
	grid.add_tile(Tile.make(&"robot", "Robot", "Default"))
	grid.add_tile(Tile.make(&"fox", "Fox"))
	grid.add_tile(Tile.make(&"cat", "Cat"))
	var add := grid.add_add_tile("Import", "A .vrm or .glb file")
	grid.selected_id = &"robot"
	watch_signals(grid)
	await wait_process_frames(3)
	assert_eq(grid.get_child(-1), add, "the add tile stays last")
	grid.add_tile(Tile.make(&"owl", "Owl"))
	assert_eq(grid.get_child(-1), add, "still last after another tile")
	assert_gt(grid.columns, 1, "several columns fit 520 px")
	assert_true(grid.tile(&"robot").selected)
	assert_true(grid.tile(&"robot").tag.visible)
	assert_false(grid.tile(&"fox").tag.visible, "no tag given")
	assert_null(grid.tile(&"fox").picture.texture, "no picture: the initial")
	assert_eq(grid.tile(&"fox").picture.letter, "F")
	await _click(grid.tile(&"fox"))
	assert_signal_emitted_with_parameters(grid, "chosen", [&"fox"])
	assert_eq(grid.selected_id, &"fox")
	assert_false(grid.tile(&"robot").selected, "the ring moved")
	# Keys: focus a tile, Right, Enter.
	UiStack.keyboard_nav = true
	grid.tile(&"fox").grab_focus()
	await _key(KEY_RIGHT)
	assert_true(grid.tile(&"cat").has_focus(), "Right moves to the next tile")
	await _key(KEY_ENTER)
	assert_eq(grid.selected_id, &"cat", "Enter picks it")
	await _click(add)
	assert_signal_emitted(grid, "add_pressed")


func test_tile_grid_columns_follow_the_width() -> void:
	var root := _root()
	var grid := TileGrid.new()
	root.add_child(grid)
	for i in 6:
		grid.add_tile(Tile.make(StringName("t%d" % i), "Tile %d" % i))
	grid.size = Vector2(Ui.dp(Tile.MIN_WIDTH_DP) * 1.5, 0)
	await wait_process_frames(2)
	assert_eq(grid.columns, 1, "narrow: one column")
	grid.size = Vector2(1000, 0)
	await wait_process_frames(2)
	assert_gt(grid.columns, 4, "wide: more columns")


func test_list_view_puts_headers_where_the_section_changes() -> void:
	var list := ListView.new()
	list.size = Vector2(400, 600)
	_root().add_child(list)
	list.key = &"id"
	list.section_of = func(it: Dictionary) -> String: return it.day
	list.row_builder = func(it: Dictionary) -> Control: return ListRow.make(it.title)
	list.set_items([
		{id = 1, day = "Today", title = "A"},
		{id = 2, day = "Today", title = "B"},
		{id = 3, day = "Yesterday", title = "C"},
	])
	var kids := list.rows.get_children()
	assert_eq(kids.size(), 5, "2 headers + 3 rows")
	assert_eq(kids[0], list.header_for("Today"))
	assert_eq(kids[3], list.header_for("Yesterday"))
	assert_eq(kids[4], list.row_for(3))
	var b := list.row_for(2)
	# Deleting the only Yesterday item drops its header and keeps the rows.
	list.set_items([{id = 1, day = "Today", title = "A"}, {id = 2, day = "Today", title = "B"}])
	await wait_process_frames(1)
	assert_null(list.header_for("Yesterday"))
	assert_eq(list.row_for(2), b, "unchanged rows are kept")
	assert_eq(list.rows.get_child_count(), 3)


func test_section_has_a_caption_title_over_its_rows() -> void:
	var row := Text.body("Row")
	var s := B.section("Appearance", [row])
	autofree(s)
	var head := s.get_child(0) as SectionHeader
	assert_not_null(head, "a SectionHeader heads it")
	assert_eq(head.title_label.name, &"SectionTitle")
	assert_eq(head.title_label.theme_type_variation, &"CaptionLabel")
	assert_false(head.count_label.visible, "no count line")
	assert_eq(s.get_child(1), row)
	var bare := B.section("", [Text.body("Row")])
	autofree(bare)
	assert_eq(bare.get_child_count(), 1, "no title")
