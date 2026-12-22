extends GutTest
## K3 navigation, input and accessibility: segments, tabs, pages, focus and
## gamepad navigation, swipe actions, the gallery and the layout audit.

var _path := ""


func before_each() -> void:
	_path = OS.get_cache_dir().path_join("webspace-gut-k3-%d.cfg" % Time.get_ticks_usec())
	Motion.reduce_motion = true  # no tweens to wait for
	UiStack.keyboard_nav = false


func after_each() -> void:
	DirAccess.remove_absolute(_path)
	Motion.reduce_motion = false
	UiStack.keyboard_nav = false
	PageStack.shared().clear()
	Ui.set_ui_scale(1.0)
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func _holder(size: Vector2) -> Control:
	var h := Control.new()
	h.size = size
	add_child_autofree(h)
	return h


func _key(code: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = pressed
	return e


func test_segmented_control_picks_and_stacks_when_narrow() -> void:
	var h := _holder(Vector2(600, 100))
	var seg := SegmentedControl.make(["Low", "Medium", {text = "High", icon = &"star"}], 1)
	seg.size = Vector2(600, 0)
	h.add_child(seg)
	assert_eq(seg.index, 1)
	watch_signals(seg)
	seg.buttons[2].pressed.emit()
	assert_signal_emitted_with_parameters(seg, "selected", [2])
	seg.index = 0
	assert_true(seg.buttons[0].button_pressed and not seg.buttons[1].button_pressed, "one at a time")
	assert_eq(seg.buttons[2].accessibility_name, "High")
	var badge := seg.set_badge(1, 5)
	assert_true(badge.visible)
	await wait_process_frames(2)
	assert_true(Rect2(Vector2.ZERO, seg.buttons[1].size).encloses(badge.get_rect()), "the row's scroll can't cut it off")
	assert_false(seg.is_stacked(), "side by side when they fit")
	seg.size = Vector2(Ui.dp(120), seg.size.y)
	await wait_process_frames(2)
	assert_true(seg.is_stacked(), "stacked when the text would be cut")
	assert_eq(UiAudit.clipped_text(seg), PackedStringArray())


func test_segmented_row_keeps_its_api() -> void:
	var r := SegmentedRow.new("Graphics", ["Auto", "Low", "High"], 2)
	add_child_autofree(r)
	assert_eq(r.index, 2)
	assert_eq(r.buttons.size(), 3)
	watch_signals(r)
	r.buttons[0].pressed.emit()
	assert_signal_emitted_with_parameters(r, "selected", [0])


func test_tab_row_moves_its_indicator() -> void:
	var h := _holder(Vector2(480, 60))
	var tabs := TabRow.make(["Chat", "People", {text = "Places", icon = &"history"}])
	tabs.size = Vector2(480, 48)
	h.add_child(tabs)
	await wait_process_frames(2)
	var first := tabs.indicator()
	assert_gt(first.y, 0.0, "an indicator under the first tab")
	watch_signals(tabs)
	tabs.buttons[2].button_pressed = true
	tabs.buttons[2].pressed.emit()
	assert_signal_emitted_with_parameters(tabs, "tab_changed", [2])
	assert_eq(tabs.current, 2)
	assert_gt(tabs.indicator().x, first.x, "it moved to the chosen tab")
	var dot := tabs.set_badge(0, 0, true)
	assert_true(dot.visible, "a dot badge")
	assert_true(Rect2(Vector2.ZERO, tabs.buttons[0].size).encloses(dot.get_rect()), "whole at the row's edge")


func test_tabs_scroll_instead_of_cutting_text() -> void:
	var h := _holder(Vector2(160, 60))
	var tabs := TabRow.make(["Conversations", "Participants", "Destinations"])
	tabs.size = Vector2(160, 48)
	h.add_child(tabs)
	await wait_process_frames(2)
	assert_eq(UiAudit.clipped_text(tabs), PackedStringArray(), "no tab text is cut")
	assert_lt(tabs.get_combined_minimum_size().x, 160.0, "the row itself stays narrow")


func test_page_stack_pushes_pops_and_backs_out() -> void:
	var pages := PageStack.shared()
	var body := VBoxContainer.new()
	body.add_child(Text.body("Hello"))
	var page := pages.push("Licences", body)
	assert_eq(pages.depth(), 1)
	assert_eq(UiStack.top(), pages, "pages are on top of the stack")
	assert_eq((page.find_child("Title", true, false) as Label).text, "Licences")
	pages.push("More", VBoxContainer.new())
	assert_eq(pages.depth(), 2)
	assert_true(UiStack.close_top(), "Back pops one page")
	assert_eq(pages.depth(), 1)
	(page.find_child("Back", true, false) as Button).pressed.emit()
	assert_eq(pages.depth(), 0)
	assert_false(pages.is_open())
	await wait_process_frames(1)


## Focus goes at the end of the frame, when the page it was meant for may
## have been left (settings drilling in and out: "can't grab focus").
func test_focus_skips_a_control_that_went_away_meanwhile() -> void:
	var box: VBoxContainer = add_child_autofree(VBoxContainer.new())
	var first := Button.new()
	box.add_child(first)
	UiStack.focus_first(box, true)
	first.focus_mode = Control.FOCUS_NONE
	await wait_process_frames(1)
	assert_false(first.has_focus())
	first.focus_mode = Control.FOCUS_ALL
	UiStack.focus_first(box, true)
	first.free()
	await wait_process_frames(1)
	assert_engine_error_count(0)


func test_overlays_take_focus_only_from_keys() -> void:
	var d := Dialog.confirm("Delete?", "Gone for good.", "Delete")
	d.open(_holder(Vector2(800, 600)))
	await wait_process_frames(3)
	assert_null(get_viewport().gui_get_focus_owner(), "a tap opened it: no focus ring")
	d.close()
	UiStack.keyboard_nav = true
	var d2 := Dialog.confirm("Delete?", "Gone for good.", "Delete")
	d2.open(_holder(Vector2(800, 600)))
	await wait_process_frames(3)
	var f := get_viewport().gui_get_focus_owner()
	assert_not_null(f, "keys: the dialog's button takes focus")
	assert_true(d2.is_ancestor_of(f))
	d2.close()
	await wait_process_frames(2)


## Real taps and clicks, through the viewport like on a phone: every kit
## button must press. (Dropping focus on the finger going down cancelled
## every press-on-release: nothing worked on Android in 0.1.3.)
func test_taps_and_clicks_press_buttons() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 120  # above the test runner's own UI
	add_child_autofree(layer)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	var buttons: Array[Control] = [
		IconButton.make(&"settings", "Settings"),
		RoundButton.make(&"chevrons-up", "Jump", 80.0),
	]
	var plain := Button.new()
	plain.text = "Resume"
	plain.focus_mode = Control.FOCUS_ALL
	buttons.append(plain)
	var x := 40.0
	for b in buttons:
		root.add_child(b)
		b.position = Vector2(x, 60)
		b.size = Vector2(80, 80)
		x += 120.0
	await wait_process_frames(2)
	var vp := get_viewport()
	for touch: bool in [true, false]:
		for b in buttons:
			watch_signals(b)
			var at := b.get_global_transform_with_canvas() * (b.size * 0.5)
			at = vp.get_final_transform() * at
			for pressed: bool in [true, false]:
				var e: InputEvent
				if touch:
					var t := InputEventScreenTouch.new()
					t.position = at
					t.pressed = pressed
					e = t
				else:
					var m := InputEventMouseButton.new()
					m.button_index = MOUSE_BUTTON_LEFT
					m.position = at
					m.global_position = at
					m.pressed = pressed
					m.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
					e = m
				Input.parse_input_event(e)
				Input.flush_buffered_events()
				await wait_process_frames(2)
			assert_signal_emitted(b, "pressed", "%s pressed by a %s" % [b.name, "tap" if touch else "click"])
			assert_false(b.has_focus(), "%s: no focus ring left" % b.name)


func test_keys_and_pointer_set_navigation_mode() -> void:
	UiStack._input(_key(KEY_DOWN))
	assert_true(UiStack.keyboard_nav)
	var touch := InputEventScreenTouch.new()
	touch.pressed = true
	UiStack._input(touch)
	assert_false(UiStack.keyboard_nav)
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_DPAD_DOWN
	pad.pressed = true
	UiStack._input(pad)
	assert_true(UiStack.keyboard_nav)


func test_a_click_leaves_no_focus_on_buttons() -> void:
	var h := _holder(Vector2(400, 200))
	var b := IconButton.make(&"house", "Home (Alt+Home)")
	h.add_child(b)
	var field := LineEdit.new()
	h.add_child(field)
	UiStack._pointer_frame = Engine.get_process_frames()
	b.grab_focus()
	await wait_process_frames(1)
	assert_true(b.has_focus(), "kept while the finger is down (else the press is cancelled)")
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	UiStack._input(up)
	await wait_process_frames(1)
	assert_false(b.has_focus(), "focus from a click is dropped when it lifts")
	UiStack._pointer_frame = Engine.get_process_frames()
	field.grab_focus()
	await wait_process_frames(1)
	assert_true(field.has_focus(), "text fields keep it")
	UiStack._pointer_frame = -1
	b.grab_focus()
	await wait_process_frames(1)
	assert_true(b.has_focus(), "keys keep it")


func test_gamepad_a_and_b_drive_menus() -> void:
	InputActions.ensure_ui_navigation()
	InputActions.ensure_ui_navigation()  # twice is fine
	var a := InputEventJoypadButton.new()
	a.button_index = JOY_BUTTON_A
	a.pressed = true
	var b := InputEventJoypadButton.new()
	b.button_index = JOY_BUTTON_B
	b.pressed = true
	assert_true(a.is_action_pressed(&"ui_accept"))
	assert_true(b.is_action_pressed(&"ui_cancel"))
	var count := InputMap.action_get_events(&"ui_accept").filter(func(e: InputEvent) -> bool:
		return e is InputEventJoypadButton).size()
	assert_eq(count, 1, "added once")
	var pages := PageStack.shared()
	pages.push("Page", VBoxContainer.new())
	UiStack._unhandled_input(b)
	assert_eq(pages.depth(), 0, "B closes the top overlay")


func test_cards_answer_keys() -> void:
	var c := Card.new()
	add_child_autofree(c)
	assert_eq(c.focus_mode, Control.FOCUS_ALL)
	watch_signals(c)
	var enter := _key(KEY_ENTER)
	c._gui_input(enter)
	assert_signal_emitted(c, "pressed", "Enter taps it")
	c._gui_input(_key(KEY_MENU))
	assert_signal_emitted(c, "long_pressed", "the Menu key opens its menu")
	c.clickable = false
	assert_eq(c.focus_mode, Control.FOCUS_NONE, "a plain surface takes no focus")


func test_focus_ring_shows_for_keys_only() -> void:
	var c := Card.new()
	c.size = Vector2(120, 80)
	add_child_autofree(c)
	var ring := c.get_node(^"FocusRing") as FocusRing
	c.grab_focus()
	assert_false(ring.visible, "no ring after a tap")
	c.release_focus()
	UiStack.keyboard_nav = true
	c.grab_focus()
	assert_true(ring.visible)
	assert_eq(ring.size, c.size)


func test_round_button_presses_from_keys() -> void:
	var b := RoundButton.make(&"message-circle", "Chat (T)")
	add_child_autofree(b)
	assert_eq(b.accessibility_name, "Chat")
	watch_signals(b)
	var e := InputEventAction.new()
	e.action = &"ui_accept"
	e.pressed = true
	b._gui_input(e)
	assert_signal_emitted(b, "pressed")


func test_icon_button_names_drop_the_shortcut() -> void:
	var b := IconButton.make(&"house", "Home (Alt+Home)")
	add_child_autofree(b)
	assert_eq(b.accessibility_name, "Home")
	assert_eq(b.accessibility_description, "Alt+Home")
	assert_eq(b.focus_mode, Control.FOCUS_ALL)


func test_list_row_swipe_actions() -> void:
	var h := _holder(Vector2(400, 80))
	var row := ListRow.make("Plaza", "webspace.cat2.link")
	row.size = Vector2(400, 64)
	h.add_child(row)
	var removed := [false]
	var btn := row.add_swipe_action(&"trash-2", "Remove", func() -> void: removed[0] = true, true)
	await wait_process_frames(1)
	var down := InputEventScreenTouch.new()
	down.pressed = true
	down.position = Vector2(300, 30)
	row._gui_input(down)
	var drag := InputEventScreenDrag.new()
	drag.position = Vector2(150, 32)
	row._gui_input(drag)
	var up := InputEventScreenTouch.new()
	up.position = drag.position
	row._gui_input(up)
	assert_true(row.is_swiped_open(), "a swipe left opens it")
	assert_true(row.swipe_box.visible)
	watch_signals(row)
	btn.pressed.emit()
	assert_true(removed[0], "the action ran")
	assert_false(row.is_swiped_open(), "and the row closed")
	assert_signal_not_emitted(row, "pressed", "a swipe is not a tap")


func test_ui_size_follows_the_os_until_chosen() -> void:
	assert_false(UserSettings.is_set(UserSettings.UI_SCALE, _path))
	assert_eq(UserSettings.ui_scale(_path), UserSettings.auto_ui_scale(Platform.font_scale(), Platform.auto_ui_step()))
	UserSettings.set_value(UserSettings.UI_SCALE, 1.25, _path)
	assert_true(UserSettings.is_set(UserSettings.UI_SCALE, _path))
	assert_eq(UserSettings.ui_scale(_path), 1.25)


func test_gallery_passes_the_audit_on_phones_and_desktops() -> void:
	for ui_size: float in [0.8, 1.5]:
		Ui.set_ui_scale(ui_size)
		for size: Vector2 in [Vector2(400, 860), Vector2(1280, 800)]:
			var h := _holder(size)
			var g := KitGallery.new()
			g.size = size
			h.add_child(g)
			await wait_process_frames(3)
			for title: String in KitGallery.SECTIONS:
				assert_true(g.sections.has(title), "%s section" % title)
			var problems := UiAudit.touch_sizes(g) + UiAudit.names(g) + UiAudit.focusable(g)
			# Text width needs a real font size per UI size; layout checks
			# run in CI (build.py gallery), names and focus here.
			assert_eq(problems, PackedStringArray(), "%s at %.1fx" % [size, ui_size])
			h.queue_free()
			await wait_process_frames(1)


func test_settings_pass_the_audit_and_reach_every_control_by_dpad() -> void:
	for size: Vector2 in [Vector2(411, 891), Vector2(1280, 720)]:
		var h := _holder(size)
		Settings.open(_path)
		var s := SettingsScreen.new()
		h.add_child(s)
		s.open()
		await wait_process_frames(3)
		assert_eq(UiAudit.names(s) + UiAudit.focusable(s), PackedStringArray(), "settings at %s" % size)
		if not s.two_pane:
			assert_eq(await UiAudit.unreachable(s), PackedStringArray(), "every section by D-pad at %s" % size)
			for section: String in SettingsScreen.SECTIONS:
				s.show_section(section)
				await wait_process_frames(2)
				assert_eq(UiAudit.names(s) + UiAudit.focusable(s), PackedStringArray(), "%s at %s" % [section, size])
				assert_eq(await UiAudit.unreachable(s), PackedStringArray(), "every row of %s by D-pad" % section)
				s.back_to_list()
		h.queue_free()
		await wait_process_frames(1)


func test_licences_open_as_a_page() -> void:
	var h := _holder(Vector2(800, 600))
	Settings.open(_path)
	var s := SettingsScreen.new()
	h.add_child(s)
	s.open({section = "about"})
	var row := s.find_child("Licences", true, false) as ListRow
	assert_not_null(row)
	row.pressed.emit()
	assert_eq(PageStack.shared().depth(), 1)
	var list := PageStack.shared().top().find_child("LicenceList", true, false)
	assert_eq(list.get_child_count(), Licences.LIST.size())
	UiStack.close_top()
	assert_true(s.is_open(), "Back closed the page, not settings")
	await wait_process_frames(1)


func test_start_page_reachable_by_dpad() -> void:
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--no-start-args"])
	main.settings_path = _path
	add_child_autofree(main)
	await wait_process_frames(3)
	var page: Control = main.start_page
	assert_eq(UiAudit.names(page) + UiAudit.focusable(page), PackedStringArray())
	assert_eq(await UiAudit.unreachable(page), PackedStringArray())
