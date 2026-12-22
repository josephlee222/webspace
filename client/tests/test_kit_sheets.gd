extends GutTest
## Sheets: their size and edge on desktops and phones, the header they
## share, and the fade that marks more below.


func before_each() -> void:
	Motion.reduce_motion = true


func after_each() -> void:
	Motion.reduce_motion = false
	Ui.set_ui_scale(1.0)


func _viewport(size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	add_child_autofree(vp)
	var host := Control.new()
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vp.add_child(host)
	return vp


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


## A wrapping label measured before it has a width asks for a tall minimum
## for a moment; the sheet grew to it and never shrank, so the empty history
## sat low and Clear all history was off the screen.
func test_sheet_shrinks_back_after_a_passing_tall_minimum() -> void:
	var desk := _viewport(Vector2i(1280, 720))
	var sheet := Sheet.new()
	desk.get_child(0).add_child(sheet)
	sheet.open()
	Motion.finish_now(sheet)
	var placed := sheet.size.y
	var tall := Control.new()
	tall.custom_minimum_size.y = 2000.0
	sheet.content.add_child(tall)
	await wait_process_frames(2)
	assert_gt(sheet.size.y, placed, "grows while the content needs it")
	tall.custom_minimum_size.y = 10.0
	await wait_process_frames(2)
	assert_almost_eq(sheet.size.y, placed, 0.5, "back to its place")
	assert_lte(sheet.get_rect().end.y, 720.0, "inside the screen")


func test_sheet_is_a_side_panel_on_desktop_and_a_bottom_sheet_on_phones() -> void:
	var desk := _viewport(Vector2i(1280, 720))
	var sheet := Sheet.new()
	desk.get_child(0).add_child(sheet)
	sheet.open()
	Motion.finish_now(sheet)
	assert_true(sheet.visible)
	assert_eq(sheet.anchor_left, 1.0, "desktop: anchored right")
	sheet.close()
	Motion.finish_now(sheet)
	assert_false(sheet.visible)
	var phone := _viewport(Vector2i(540, 1170))  # upright phone, short side under 600
	var sheet2 := Sheet.new()
	phone.get_child(0).add_child(sheet2)
	sheet2.open()
	Motion.finish_now(sheet2)
	assert_eq(sheet2.anchor_top, 1.0, "phone: anchored to the bottom")
	assert_eq(sheet2.anchor_left, 0.0)
	assert_almost_eq(sheet2.offset_top, -sheet2.get_parent_area_size().y * sheet2.sheet_fraction, 1.0, "60% of the screen")
	# v0.3.1 B5: held sideways it is too short for that, so a side panel.
	var sideways := _viewport(Vector2i(1280, 540))
	var sheet3 := Sheet.new()
	sideways.get_child(0).add_child(sheet3)
	sheet3.open()
	Motion.finish_now(sheet3)
	assert_eq(sheet3.current_edge(), Sheet.Edge.RIGHT, "a sideways phone: side panel")
	assert_eq(sheet3.anchor_left, 1.0)


func test_bottom_sheet_fits_its_list_and_centres() -> void:
	var phone := _viewport(Vector2i(590, 1280))  # upright phone wider than BOTTOM_SHEET_MAX
	var sheet := Sheet.new()
	var list := B.vbox()
	sheet.content.add_child(B.scroll(list))
	sheet.fit_to = list
	sheet.bottom_max_width = UiTokens.BOTTOM_SHEET_MAX
	phone.get_child(0).add_child(sheet)
	for i in 2:
		var row := Control.new()
		row.custom_minimum_size.y = Ui.dp(56)
		list.add_child(row)
	sheet.open()
	Motion.finish_now(sheet)
	await get_tree().process_frame
	var area := sheet.get_parent_area_size()
	var short := -sheet.offset_top
	assert_lt(short, area.y * sheet.sheet_fraction, "two rows: shorter than 60%")
	assert_almost_eq(short, sheet.get_combined_minimum_size().y + list.get_combined_minimum_size().y, 1.0,
		"as tall as header and rows")
	assert_almost_eq(sheet.size.x, Ui.dp(UiTokens.BOTTOM_SHEET_MAX), 1.0, "no wider than BOTTOM_SHEET_MAX")
	assert_almost_eq(sheet.offset_left, -sheet.offset_right, 1.0, "centred")
	for i in 20:
		var row := Control.new()
		row.custom_minimum_size.y = Ui.dp(56)
		list.add_child(row)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_almost_eq(-sheet.offset_top, area.y * sheet.sheet_fraction, 1.0, "a long list: 60%, scrolling")


## Review U2: a side panel with fit_to is a card as tall as its content,
## also when the content grows while it slides in, and full height once the
## content is taller than the window.
func test_side_sheet_fits_its_content() -> void:
	var desk := _viewport(Vector2i(1280, 800))
	var sheet := Sheet.new()
	sheet.edge = Sheet.Edge.RIGHT
	var list := B.vbox()
	sheet.content.add_child(B.scroll(list))
	sheet.fit_to = list
	desk.get_child(0).add_child(sheet)
	sheet.open()  # sliding in while the rows arrive
	for i in 3:
		var row := Control.new()
		row.custom_minimum_size.y = Ui.dp(56)
		list.add_child(row)
	await get_tree().process_frame
	await get_tree().process_frame
	Motion.finish_now(sheet)
	var want := sheet.get_combined_minimum_size().y + list.get_combined_minimum_size().y
	assert_eq(sheet.anchor_bottom, 0.0, "a card, not full height")
	assert_almost_eq(sheet.size.y, want, 1.0, "as tall as header and rows, after the slide")
	assert_almost_eq(sheet.offset_top, Ui.dp(UiTokens.SPACE_MD), 1.0)
	for i in 20:
		var row := Control.new()
		row.custom_minimum_size.y = Ui.dp(56)
		list.add_child(row)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_eq(sheet.anchor_bottom, 1.0, "taller than the window: full height, scrolling")


## ScrollFade shows only while more of the list is below.
func test_scroll_fade_marks_more_below() -> void:
	var desk := _viewport(Vector2i(400, 300))
	var list := B.vbox()
	var scroll := B.scroll(list)
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	desk.get_child(0).add_child(scroll)
	var fade := ScrollFade.attach(scroll)
	assert_eq(scroll.get_child_count(), 1, "internal: not part of the scrolled content")
	var all := scroll.get_children(true)
	assert_eq(all.find(fade), all.size() - 1, "drawn after the content and bars")
	var row := Control.new()
	row.custom_minimum_size.y = 100
	list.add_child(row)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_false(fade.visible, "everything fits")
	row.custom_minimum_size.y = 1000
	await get_tree().process_frame
	await get_tree().process_frame
	assert_true(fade.visible, "more below")
	assert_almost_eq(fade.size.y, Ui.dp(ScrollFade.HEIGHT_DP), 0.5, "keeps its size after the scroll sorts")
	assert_almost_eq(fade.position.y + fade.size.y, scroll.size.y, 0.5, "at the bottom edge")
	scroll.scroll_vertical = 10000
	await get_tree().process_frame
	assert_false(fade.visible, "at the end")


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
