extends GutTest
## v0.2 M7-A kit additions: KeyCap, ScrimChip, Popover, SheetHeader and
## Sheet edges, TileGrid, IconDisc, StatusChip good/small, ListView
## sections, SuggestList thumbs and exclude, TabRow leads, read-only
## TextField and B.section. Taps and keys go through Input, as a person's
## would.


var _mode: InputMode.Kind


func before_each() -> void:
	Motion.reduce_motion = true
	_mode = InputMode.current


func after_each() -> void:
	Motion.reduce_motion = false
	Ui.set_ui_scale(1.0)
	InputMode.current = _mode
	UiStack.keyboard_nav = false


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


func _viewport(size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	add_child_autofree(vp)
	var host := Control.new()
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vp.add_child(host)
	return vp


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


## Types `text` with real key events into whatever has focus.
func _type(text: String) -> void:
	for ch in text:
		for pressed: bool in [true, false]:
			var k := InputEventKey.new()
			k.keycode = OS.find_keycode_from_string(ch.to_upper())
			k.unicode = ch.unicode_at(0) if pressed else 0
			k.pressed = pressed
			Input.parse_input_event(k)
			Input.flush_buffered_events()
		await wait_process_frames(1)


# --- KeyCap -----------------------------------------------------------------

func test_keycap_splits_shortcuts_into_caps() -> void:
	assert_eq(KeyCap.split("Ctrl+Shift+C"), PackedStringArray(["Ctrl", "Shift", "C"]))
	assert_eq(KeyCap.split("Ctrl++"), PackedStringArray(["Ctrl", "+"]), "a plus key stays a key")
	assert_eq(KeyCap.split(""), PackedStringArray())
	var k := KeyCap.parse("Ctrl+T")
	_root().add_child(k)
	await wait_process_frames(1)
	assert_eq(k.accessibility_name, "Ctrl+T")
	assert_eq(k.auto_translate_mode, Node.AUTO_TRANSLATE_MODE_DISABLED, "key names are data")
	var one := KeyCap.make(["T"]).get_combined_minimum_size()
	assert_gt(k.get_combined_minimum_size().x, one.x * 1.5, "two caps are wider than one")
	assert_eq(one.y, Ui.dp(KeyCap.HEIGHT_DP))


func test_keycap_for_action_follows_remaps_and_gamepad() -> void:
	InputActions.ensure_registered()
	var k := KeyCap.for_action(InputActions.JUMP)
	_root().add_child(k)
	await wait_process_frames(1)
	var keys := InputRemap.describe(InputRemap.binding(InputActions.JUMP, InputRemap.Slot.KEYS))
	assert_eq("+".join(k.keys), keys, "shows the keyboard binding")
	var pad := InputRemap.binding(InputActions.JUMP, InputRemap.Slot.PAD)
	if pad:
		InputMode.current = InputMode.Kind.PAD
		InputMode.changed.emit(InputMode.Kind.PAD)
		assert_eq("+".join(k.keys), InputRemap.describe(pad), "gamepad players see the pad button")


# --- ScrimChip ----------------------------------------------------------------

func test_scrim_chip_shows_text_icon_and_keys() -> void:
	var c := ScrimChip.make("3 people here", &"users")
	_root().add_child(c)
	await wait_process_frames(1)
	assert_eq(c.theme_type_variation, &"ScrimChip")
	assert_eq(c.text, "3 people here")
	assert_true(c.icon_rect.visible)
	assert_false(c.key_cap.visible, "no keys until asked")
	c.set_keys(["E"])
	assert_true(c.key_cap.visible)
	assert_true(c.key_cap.over_world, "world colours over the scrim")
	assert_eq(c.key_cap.keys, PackedStringArray(["E"]))


# --- Popover --------------------------------------------------------------------

func test_popover_opens_by_its_button_and_closes_on_a_click_outside() -> void:
	var root := _root()
	var at := Button.new()
	at.text = "Lock"
	at.position = Vector2(40, 40)
	at.size = Vector2(80, 48)
	root.add_child(at)
	var body := B.vbox(&"", [SheetHeader.make("Connection is not secure", "", false, false), Text.body("Details")])
	var p := Popover.make(body, 320.0)
	autofree(p)
	p.open_at(at, root)
	await wait_process_frames(3)
	assert_true(p.is_open())
	assert_eq(p.panel.theme_type_variation, &"PopoverPanel", "desktop: a popover panel")
	assert_almost_eq(p.panel.size.x, Ui.dp(320.0), 1.0, "its width")
	assert_eq(p.column.get_child(0), body)
	# A click far from the panel lands on the scrim.
	await _click(p.scrim, Vector2(p.scrim.size.x - 10, p.scrim.size.y - 10))
	assert_false(p.is_open(), "closed by a click outside")


# --- SheetHeader and Sheet edges ---------------------------------------------------

func test_sheet_header_shows_only_what_it_is_given() -> void:
	var h := SheetHeader.make("Avatar", "Settings", true)
	_root().add_child(h)
	watch_signals(h)
	await wait_process_frames(1)
	assert_true(h.back_button.visible)
	assert_true(h.eyebrow_label.visible)
	assert_eq(h.title, "Avatar")
	var clicked := [false]
	var b := h.add_action("Import", func() -> void: clicked[0] = true)
	await wait_process_frames(1)
	await _click(b)
	assert_true(clicked[0], "a click runs the action")
	await _click(h.back_button)
	assert_signal_emitted(h, "back")
	await _click(h.close_button)
	assert_signal_emitted(h, "closed")
	h.eyebrow = ""
	assert_false(h.eyebrow_label.visible)


func test_sheet_keeps_its_title_and_close_on_the_header() -> void:
	var s := Sheet.new()
	autofree(s)
	s.title = "People here"
	assert_eq(s.header.title, "People here")
	assert_eq(s.title_label, s.header.title_label)
	assert_eq(s.close_button, s.header.close_button)


func test_sheet_edges_pin_it_left_right_or_bottom() -> void:
	var desk := _viewport(Vector2i(1280, 720))
	var left := Sheet.new()
	left.edge = Sheet.Edge.LEFT
	left.side_width = UiTokens.SIDE_SHEET
	desk.get_child(0).add_child(left)
	left.open()
	Motion.finish_now(left)
	assert_eq(left.anchor_right, 0.0, "left: anchored left")
	assert_almost_eq(left.size.x, Ui.dp(UiTokens.SIDE_SHEET), 1.0)
	assert_almost_eq(left.size.y, 720.0 - Ui.dp(UiTokens.SPACE_MD) * 2.0, 1.0, "full height")
	left.header.close_button.pressed.emit()
	Motion.finish_now(left)
	assert_false(left.visible, "the header's × closes it")
	# A pinned side panel stays a side panel on a phone.
	var phone := _viewport(Vector2i(1280, 540))
	var side := Sheet.new()
	side.edge = Sheet.Edge.LEFT
	side.side_width = UiTokens.SIDE_SHEET
	phone.get_child(0).add_child(side)
	side.open()
	Motion.finish_now(side)
	assert_eq(side.current_edge(), Sheet.Edge.LEFT)
	assert_eq(side.anchor_bottom, 1.0)
	assert_eq(side.anchor_top, 0.0, "not a bottom sheet")
	# Never wider than the screen.
	var narrow := _viewport(Vector2i(360, 640))
	var wide := Sheet.new()
	wide.edge = Sheet.Edge.RIGHT
	wide.side_width = 900.0
	narrow.get_child(0).add_child(wide)
	wide.open()
	Motion.finish_now(wide)
	assert_lte(wide.size.x, 360.0 - Ui.dp(UiTokens.SPACE_MD) * 2.0 + 0.5)
	var bottom := Sheet.new()
	bottom.edge = Sheet.Edge.BOTTOM
	desk.get_child(0).add_child(bottom)
	bottom.open()
	Motion.finish_now(bottom)
	assert_eq(bottom.anchor_top, 1.0, "bottom on desktop too")


# --- TileGrid -----------------------------------------------------------------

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


# --- IconDisc and StatusChip ---------------------------------------------------

func test_icon_disc_takes_its_colours_from_the_tone() -> void:
	var d := IconDisc.of(&"check", &"good", 88.0, 40.0)
	_root().add_child(d)
	await wait_process_frames(1)
	assert_eq(d.fallback_icon_color, Ui.tone(&"good", &"text"))
	assert_eq(d.custom_minimum_size, Vector2.ONE * Ui.dp(88.0))
	assert_eq(d.fallback_icon_dp, 40.0)
	assert_eq(d.tint, Ui.tone(&"good", &"soft"), "the tone's soft fill (0.4.0 M26.4)")


func test_status_chip_good_tone_and_small_size() -> void:
	assert_true(UiTokens.palette(UiTokens.Scheme.DARK).has(&"good"))
	assert_true(UiTokens.palette(UiTokens.Scheme.LIGHT).has(&"good"))
	assert_true(UiTokens.palette(UiTokens.Scheme.HIGH_CONTRAST).has(&"good"))
	var big := StatusChip.make("Right", &"check", &"good")
	var small := StatusChip.make("Right", &"check", &"good")
	small.small = true
	_root().add_child(big)
	_root().add_child(small)
	await wait_process_frames(1)
	assert_eq(small.get_combined_minimum_size().y, Ui.dp(StatusChip.SMALL_HEIGHT_DP))
	assert_lt(small.get_combined_minimum_size().x, big.get_combined_minimum_size().x)


# --- ListView sections -----------------------------------------------------------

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


# --- SuggestList ------------------------------------------------------------------

func test_suggest_list_leaves_out_the_excluded_value_and_shows_thumbs() -> void:
	var root := _root()
	var field := TextField.new()
	field.position = Vector2(20, 20)
	field.size = Vector2(400, 48)
	root.add_child(field)
	var pic := KitGallery._sample_picture()
	var s := SuggestList.new()
	root.add_child(s)
	s.attach(field.edit, func(_t: String, limit: int) -> Array:
		var out := []
		for i in 8:
			out.append({text = "Space %d" % i, detail = "", icon = &"history", value = "s%d" % i,
				thumb = pic if i == 1 else null})
		return out.slice(0, limit))
	s.exclude = "s0"
	field.edit.grab_focus()
	await wait_process_frames(1)
	await _type("sp")
	await wait_process_frames(2)
	assert_eq(s.rows.size(), SuggestList.ROWS, "still a full list")
	assert_eq(s.rows[0].tooltip_text, "s1", "s0 is left out")
	assert_not_null(s.rows[0].leading, "a thumb row has a picture")
	assert_true(s.rows[0].leading is Thumbnail)


# --- TabRow leads -----------------------------------------------------------------

func test_tab_lead_shows_a_dot_or_a_spinner_before_the_title() -> void:
	var tabs := TabRow.make(["Plaza", "City"])
	tabs.size = Vector2(400, 48)
	_root().add_child(tabs)
	await wait_process_frames(1)
	tabs.set_tab_lead(0, &"dot", Color.RED)
	tabs.set_tab_lead(1, &"loading")
	await wait_process_frames(1)
	assert_eq(tabs.tab_lead(0), &"dot")
	assert_not_null(tabs.buttons[0].get_node_or_null(^"Lead"))
	assert_true(tabs.buttons[1].get_node(^"Lead") is Spinner)
	assert_not_null(tabs.buttons[0].icon, "room kept for the lead")
	tabs.set_tab_lead(1, &"")
	await wait_process_frames(1)
	assert_null(tabs.buttons[1].get_node_or_null(^"Lead"), "loaded: gone")
	tabs.remove_tab(0)
	assert_eq(tabs.tab_lead(0), &"", "leads move with their tabs")


# --- TextField read only, B.section, Menu ----------------------------------------------

func test_read_only_field_can_be_selected_but_not_typed_in() -> void:
	var f := TextField.new()
	f.text = "https://webspace.cat2.link/plaza"
	f.read_only = true
	_root().add_child(f)
	await wait_process_frames(1)
	assert_false(f.edit.editable)
	assert_false(f.edit.clear_button_enabled, "nothing to clear")
	f.edit.grab_focus()
	await wait_process_frames(1)
	await _type("x")
	assert_eq(f.text, "https://webspace.cat2.link/plaza", "typing does nothing")
	f.read_only = false
	assert_true(f.edit.clear_button_enabled)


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


func test_menu_items_show_keycaps_except_on_touch() -> void:
	InputMode.current = InputMode.Kind.MOUSE
	var list := MenuList.new()
	_root().add_child(list)
	var b := list.add_item(&"tab", "New tab", &"plus", "Ctrl+T")
	await wait_process_frames(1)
	var keys := b.get_node(^"Shortcut") as KeyCap
	assert_eq(keys.keys, PackedStringArray(["Ctrl", "T"]))
	assert_true(keys.visible)
	assert_gt(b.custom_minimum_size.x, keys.get_combined_minimum_size().x, "room for label and keys")
	InputMode.current = InputMode.Kind.TOUCH
	InputMode.changed.emit(InputMode.Kind.TOUCH)
	assert_false(keys.visible, "touch screens have no keys")


func test_menu_header_shows_on_phones() -> void:
	var phone := _viewport(Vector2i(1280, 540))
	var m := Menu.make([{id = &"open", text = "Open"}], "Plaza")
	m.set_header("Plaza", "webspace.cat2.link")
	m.open(phone.get_child(0))
	await wait_process_frames(2)
	assert_true(m.compact)
	assert_true(m.header.visible)
	assert_false(m.title_label.visible, "the header replaces the plain title")
	assert_eq(m.header_subtitle.text, "webspace.cat2.link")
	m.close()
