extends GutTest
## TextField: help, errors, the action at its end, reading without typing,
## and the suggestions under it.


func before_each() -> void:
	Motion.reduce_motion = true


func after_each() -> void:
	Motion.reduce_motion = false
	Ui.set_ui_scale(1.0)


func _host(size := Vector2(1280, 720)) -> Control:
	var host := Control.new()
	host.size = size
	add_child_autofree(host)
	return host


func _holder(size: Vector2) -> Control:
	var h := Control.new()
	h.size = size
	add_child_autofree(h)
	return h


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


func test_text_field_help_error_and_password() -> void:
	var host := _host()
	var f := TextField.new()
	f.label_text = "Password"
	f.help_text = "Ask the host"
	f.secret = true
	host.add_child(f)
	await wait_process_frames(1)
	assert_true(f.label.visible)
	assert_eq(f.help.text, "Ask the host")
	assert_eq(f.edit.virtual_keyboard_type, LineEdit.KEYBOARD_TYPE_PASSWORD)
	assert_not_null(f.reveal, "passwords get a show button")
	f.reveal.pressed.emit()
	assert_false(f.edit.secret, "shown")
	assert_eq(f.reveal.icon_name, &"eye-off")
	f.error = "Wrong password"
	assert_eq(f.help.text, "Wrong password", "the error replaces the help")
	assert_eq(f.help.theme_type_variation, &"SmallDangerLabel")
	assert_eq(f.edit.theme_type_variation, &"ErrorEdit")
	f.edit.text = "x"
	f.edit.text_changed.emit("x")
	assert_eq(f.error, "", "typing clears the error")
	assert_eq(f.help.text, "Ask the host")
	watch_signals(f)
	f.edit.text_submitted.emit("x")
	assert_signal_emitted_with_parameters(f, "submitted", ["x"])
	assert_gte(f.edit.get_combined_minimum_size().y, Ui.MIN_TOUCH - 0.5)


func test_text_field_action_needs_text_and_runs_on_enter() -> void:
	var f := TextField.new()
	f.size = Vector2(320, 0)
	_holder(Vector2(400, 200)).add_child(f)
	var sent: Array[String] = []
	var b := f.set_action(&"send", "Send", func() -> void: sent.append(f.text), true)
	assert_eq(b, f.action)
	assert_true(b.disabled, "empty field: nothing to send")
	f.text = "hello"
	assert_false(b.disabled, "text arrived")
	b.pressed.emit()
	f.edit.text_submitted.emit("hello")
	assert_eq(sent, ["hello", "hello"] as Array[String], "tap and Enter both send")
	f.text = "   "
	assert_true(b.disabled, "spaces only")
	f.edit.text_submitted.emit("   ")
	assert_eq(sent.size(), 2, "Enter does nothing while disabled")
	assert_eq(b.accessibility_name, "Send")
	# Changing the action reuses the button.
	assert_eq(f.set_action(&"chevron-right", "Go", func() -> void: pass), b)
	assert_eq(b.icon_name, &"chevron-right")
	f.clear_action()
	assert_null(f.action)


func test_text_field_action_sits_right_of_the_reveal_button() -> void:
	var f := TextField.new()
	_holder(Vector2(400, 200)).add_child(f)
	f.size = Vector2(320, f.size.y)
	f.secret = true
	f.set_action(&"chevron-right", "Join", func() -> void: pass)
	await wait_process_frames(2)
	assert_eq(f.action.offset_right, 0.0)
	assert_eq(f.reveal.offset_right, -Ui.dp(UiTokens.MIN_TOUCH), "reveal left of the action")
	var box := f.edit.get_theme_stylebox(&"normal")
	assert_gt(box.content_margin_right, Ui.dp(UiTokens.MIN_TOUCH * 2 - UiTokens.SPACE_SM) - 1.0, "text stays clear of both")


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
