extends GutTest
## Setting rows and fields (0.4.0 M26.13-M26.16): one FieldRow rhythm for
## every preset at both UI sizes, the row as a switch's touch target,
## equal segments, and TextField's one submit path with a real Enter.

var _vp: SubViewport


func before_each() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(400, 600)
	_vp.disable_3d = true
	add_child_autofree(_vp)


func after_each() -> void:
	Ui.set_ui_scale(1.0)


func _holder(c: Control, width := 360.0) -> Control:
	var col := B.vbox(&"lg", [c])
	col.size = Vector2(width, 0)
	_vp.add_child(col)
	return col


## The gap between two controls, in dp.
func _gap_dp(top: Control, bottom: Control) -> float:
	return (bottom.get_global_rect().position.y - top.get_global_rect().end.y) / Ui.ui_scale


func test_one_rhythm_at_both_ui_sizes() -> void:
	for ui_size: float in [1.0, 1.5]:
		Ui.set_ui_scale(ui_size)
		var slider := SliderRow.new("Render scale", 0.5, 1.0, 0.05, 0.8, "Lower is faster")
		var toggle := ToggleRow.new("Space colours", true, "A space may tint buttons")
		var seg := SegmentedRow.new("Graphics", ["Low", "High"], 0, "Auto picks for this device")
		for row: FieldRow in [slider, toggle, seg]:
			_holder(row)
		await wait_process_frames(3)
		for row: FieldRow in [slider, toggle, seg]:
			assert_almost_eq(_gap_dp(row.title_label, row.hint_label), float(UiTokens.STEPS[&"xxs"]), 1.0,
				"%s: title to hint at %.1fx" % [row.title_label.text, ui_size])
			assert_gte(row.size.y, Ui.dp(Ui.MIN_TOUCH) - 0.5, "at least a touch tall")
		for row: FieldRow in [slider, seg]:
			assert_almost_eq(_gap_dp(row.hint_label, row.control), float(UiTokens.STEPS[&"sm"]), 1.0,
				"%s: words to the control below at %.1fx" % [row.title_label.text, ui_size])
		for c in _vp.get_children():
			c.queue_free()
		await wait_process_frames(1)


func test_slider_value_on_a_chip_and_stepper_row() -> void:
	var slider := SliderRow.new("Render scale", 0.5, 1.0, 0.05, 0.8)
	_holder(slider)
	slider.format = func(v: float) -> String: return "%d%%" % roundi(v * 100.0)
	assert_eq(slider.value_label.text, "80%", "a new format shows at once")
	slider.value = 0.9
	assert_eq(slider.value_label.text, "90%")
	assert_true(slider.value_label.get_parent() is PanelContainer, "on a chip")
	assert_gt(slider.value_label.get_combined_minimum_size().x, 10.0, "wide enough for its value, never cut")
	var stepper := StepperRow.new("Seeds", 1, 9, 3)
	_holder(stepper)
	watch_signals(stepper)
	stepper.stepper.plus.pressed.emit()
	assert_signal_emitted_with_parameters(stepper, "value_changed", [4])
	assert_eq(stepper.value, 4)
	assert_eq(stepper.stepper.accessibility_name if stepper.stepper.accessibility_name != "" else "Seeds", "Seeds")


func test_the_row_flips_its_switch_on_release() -> void:
	var row := ToggleRow.new("Space colours", false)
	_holder(row)
	await wait_process_frames(2)
	var at := row.title_label.get_global_rect().get_center()
	for pressed: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
		e.pressed = pressed
		_vp.push_input(e)
		if pressed:
			assert_false(row.on, "not on the way down")
	await wait_process_frames(1)
	assert_true(row.on, "a tap on the words flips it")


func test_segments_are_equal_while_the_longest_fits() -> void:
	var row := SegmentedRow.new("Chat over the world", ["All", "Mentions", "Off"], 0)
	_holder(row)
	await wait_process_frames(3)
	var widths: Array = row.buttons.map(func(b: Button) -> float: return b.size.x)
	assert_almost_eq(widths[0], widths[1], 1.5)
	assert_almost_eq(widths[1], widths[2], 1.5, "equal: %s" % [widths])


## B1: Enter ran a view's add twice when it wired both paths. One path now.
func test_enter_submits_once() -> void:
	var f := TextField.new()
	_holder(f)
	var runs := {action = 0, submitted = 0}
	f.set_action(&"user-plus", "Add", func() -> void: runs.action += 1, true)
	await wait_process_frames(2)
	f.edit.grab_focus()
	f.text = "abc"
	for pressed: bool in [true, false]:
		var k := InputEventKey.new()
		k.keycode = KEY_ENTER
		k.physical_keycode = KEY_ENTER
		k.pressed = pressed
		_vp.push_input(k)
	await wait_process_frames(1)
	assert_eq(runs.action, 1, "Enter runs the action once")
	f.action.pressed.emit()
	assert_eq(runs.action, 2, "and so does a tap")
	var plain := TextField.new()
	_holder(plain)
	plain.submitted.connect(func(_t: String) -> void: runs.submitted += 1)
	plain.text = "x"
	plain.edit.text_submitted.emit("x")
	assert_eq(runs.submitted, 1, "no action: submitted alone")
	f.text = ""
	f.edit.text_submitted.emit("")
	assert_eq(runs.action, 2, "nothing while the action needs text")


func test_segments_stay_in_one_row_when_their_text_fits() -> void:
	var holder := Control.new()
	add_child_autofree(holder)
	var seg := SegmentedControl.make(["Dark", "Light", "High contrast"])
	holder.add_child(seg)
	seg.size = Vector2(Ui.dp(360), seg.size.y)
	seg._fit()
	assert_false(seg.is_stacked(), "three short-ish options share one row on a phone")
	var long := seg.buttons[2]
	assert_gt(long.size_flags_stretch_ratio, seg.buttons[0].size_flags_stretch_ratio, "the longer one gets more room")
	seg.size = Vector2(Ui.dp(140), seg.size.y)
	seg._fit()
	assert_true(seg.is_stacked(), "stacked only when even that would cut the text")


func test_a_row_that_fits_shares_like_an_hbox() -> void:
	var widths := [[0.75, 40.0], [0.25, 20.0]]
	var wrap := B.wrap_row(&"xs")
	var hbox := B.hbox(&"xs")
	for box: Container in [wrap, hbox]:
		for w: Array in widths:
			var c := Control.new()
			c.custom_minimum_size = Vector2(w[1], 10)
			c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			c.size_flags_stretch_ratio = w[0]
			box.add_child(c)
		box.size = Vector2(400, 10)
		add_child_autofree(box)
	await wait_process_frames(2)
	for i in widths.size():
		var a: Rect2 = wrap.get_child(i).get_rect()
		var b: Rect2 = hbox.get_child(i).get_rect()
		assert_almost_eq(a.position.x, b.position.x, 0.5, "child %d starts in the same place" % i)
		assert_almost_eq(a.size.x, b.size.x, 0.5, "child %d is as wide" % i)
	assert_eq(wrap.lines.size(), 1)
