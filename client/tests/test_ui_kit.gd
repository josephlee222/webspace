extends GutTest
## Shared UI kit (plan M6.18): theme, icons and kit controls.

const KIT := ["IconButton", "Card", "Sheet", "MessageCard", "SliderRow", "ToggleRow", "SegmentedRow"]


func after_each() -> void:
	Ui.set_ui_scale(1.0)


func _make(kit: String) -> Control:
	match kit:
		"IconButton":
			return IconButton.make(&"star", "Bookmark")
		"Card":
			return Card.new()
		"Sheet":
			var s := Sheet.new()
			s.title = "Chat"
			return s
		"MessageCard":
			var t := MessageCard.new()
			t.label.text = "Bookmark added"
			return t
		"SliderRow":
			return SliderRow.new("Render scale", 0.5, 1.0, 0.05, 0.8)
		"ToggleRow":
			return ToggleRow.new("Show frame rate", true, "Top left corner")
		"SegmentedRow":
			return SegmentedRow.new("Graphics", PackedStringArray(["Low", "Medium", "High"]), 1)
	return null


func _host() -> Control:
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	return host


func test_project_theme_is_the_kit_theme() -> void:
	var theme := ThemeDB.get_project_theme()
	assert_not_null(theme)
	assert_eq(theme.resource_path, Ui.THEME_PATH)
	assert_true(theme.default_font is FontVariation, "Varela Round with system fallbacks")
	assert_false((theme.default_font as FontVariation).fallbacks.is_empty(), "fallback for scripts Varela lacks")
	assert_true(Ui.color(&"accent").is_equal_approx(Color.html("#5B9CFF")), "palette from the theme")


func test_every_kit_control_instances_with_the_theme_and_a_touch_size() -> void:
	var host := _host()
	for kit in KIT:
		var c := _make(kit)
		assert_not_null(c, kit)
		host.add_child(c)
		c.visible = true
		await wait_process_frames(1)
		var min_size := c.get_combined_minimum_size()
		assert_gt(c.get_theme_default_font_size(), 0, kit)
		if kit in ["IconButton"]:
			assert_gte(min_size.x, Ui.MIN_TOUCH - 0.5, kit + " width")
		if kit not in ["Card", "MessageCard"]:
			assert_gte(min_size.y, Ui.MIN_TOUCH - 0.5, kit + " height")
	var seg := host.get_children().filter(func(n: Node) -> bool: return n is SegmentedRow)[0] as SegmentedRow
	for b in seg.buttons:
		assert_gte(b.get_combined_minimum_size().y, Ui.MIN_TOUCH - 0.5, "segment button")
	var toggle := host.get_children().filter(func(n: Node) -> bool: return n is ToggleRow)[0] as ToggleRow
	assert_gte(toggle.check.get_combined_minimum_size().x, Ui.MIN_TOUCH - 0.5, "switch")


func test_ui_size_scales_the_theme() -> void:
	var theme := ThemeDB.get_project_theme()
	var base_font := theme.default_font_size
	var base_margin := theme.get_stylebox(&"normal", &"Button").get_content_margin(SIDE_LEFT)
	var base_radius := (theme.get_stylebox(&"panel", &"Card") as StyleBoxFlat).corner_radius_top_left
	for s in [0.8, 1.25, 1.5]:
		Ui.set_ui_scale(s)
		assert_eq(theme.default_font_size, roundi(base_font * s), "font size at %s" % s)
		assert_eq(theme.get_stylebox(&"normal", &"Button").get_content_margin(SIDE_LEFT), roundf(base_margin * s), "margin at %s" % s)
		assert_eq((theme.get_stylebox(&"panel", &"Card") as StyleBoxFlat).corner_radius_top_left, roundi(base_radius * s), "radius at %s" % s)
	Ui.set_ui_scale(1.0)
	assert_eq(theme.default_font_size, base_font, "back to 1.0 restores the theme exactly")
	Ui.set_ui_scale(3.0)
	assert_eq(Ui.ui_scale, Ui.MAX_SCALE, "clamped")


func test_ui_size_lays_out_without_errors() -> void:
	var host := _host()
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	host.add_child(box)
	for kit in KIT:
		if kit in ["Sheet", "MessageCard"]:
			continue
		box.add_child(_make(kit))
	await wait_process_frames(1)
	var heights := {}
	for s in [0.8, 1.0, 1.5]:
		Ui.set_ui_scale(s)
		await wait_process_frames(2)
		heights[s] = box.get_combined_minimum_size().y
		for c in box.get_children():
			var r := (c as Control).get_rect()
			assert_true(r.size.x >= 0 and r.size.y >= 0, "%s has a valid size at %s" % [c.get_class(), s])
			assert_true(r.position.y >= 0.0, "laid out in order at %s" % s)
	assert_lt(heights[0.8], heights[1.0], "smaller UI size, shorter column")
	assert_lt(heights[1.0], heights[1.5], "larger UI size, taller column")
	var b := box.get_child(0) as IconButton
	assert_almost_eq(b.custom_minimum_size.x, Ui.MIN_TOUCH * 1.5, 0.5, "icon buttons follow the UI size")


func test_every_listed_icon_loads() -> void:
	for name in UiIcons.NAMES:
		var tex := Ui.icon(name, 24)
		assert_not_null(tex, String(name))
		var img := tex.get_image()
		assert_true(img != null and not img.is_empty(), "%s rasterised" % name)
		assert_true(img.get_used_rect().size.x > 0, "%s draws something" % name)


func test_icons_rasterise_at_the_drawn_size() -> void:
	var small := Ui.icon(&"star", 16)
	var big := Ui.icon(&"star", 32)
	assert_eq(small.get_size(), Vector2(16, 16))
	assert_gt(big.get_image().get_width(), small.get_image().get_width())
	Ui.set_ui_scale(1.5)
	assert_eq(Ui.icon(&"star", 16).get_size(), Vector2(24, 24), "logical size follows the UI size")


func test_a_missing_icon_fails() -> void:
	var tex := UiIcons.texture(&"no-such-icon", 24, 24)
	assert_push_error("no icon named 'no-such-icon'")
	assert_false(UiIcons.has(&"no-such-icon"))
	assert_eq(tex.get_image().get_pixel(12, 12), Color(1, 0, 1), "placeholder is loud magenta")


## Build check: the bundled icons are exactly UiIcons.NAMES, every name is
## used somewhere in the client, and every icon the code asks for is listed.
func test_only_listed_icons_are_bundled() -> void:
	var files := DirAccess.get_files_at(UiIcons.DIR)
	var svgs: Array[StringName] = []
	for f in files:
		if f.ends_with(".svg"):
			svgs.append(StringName(f.get_basename()))
			assert_true(files.has(f + ".import") or OS.has_feature("template"), "%s is imported as Keep File" % f)
	svgs.sort()
	var listed := UiIcons.NAMES.duplicate()
	listed.sort()
	assert_eq(svgs, listed, "res://ui/icons holds exactly UiIcons.NAMES")
	var used := {}
	# gdlint:ignore = max-line-length
	var re := RegEx.create_from_string("(?:(?<![\\w])icon\\(|set_action\\(|Row\\.make\\([^\\n&]*|icon_name = |icon = |Button\\.make\\(|icon_name\":? ?|\"icon\": |\"[A-Z][A-Za-z ]*\": |\\[&\"[a-z_]+\", (?=&\"[a-z0-9-]+\", \"))&\"([a-z0-9-]+)\"")
	for path in _scripts("res://"):
		for m in re.search_all(FileAccess.get_file_as_string(path)):
			used[StringName(m.get_string(1))] = path
	for name in used:
		assert_true(UiIcons.has(name), "%s asks for unlisted icon %s" % [used[name], name])
	for name in UiIcons.NAMES:
		assert_true(used.has(name), "icon %s is bundled but never used" % name)


func _scripts(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for d in DirAccess.get_directories_at(dir):
		if d in ["addons", "tests", ".godot"]:
			continue
		out.append_array(_scripts(dir.path_join(d)))
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	return out


func test_card_taps_and_long_presses() -> void:
	var host := _host()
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


func _viewport(size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	add_child_autofree(vp)
	var host := Control.new()
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vp.add_child(host)
	return vp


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
