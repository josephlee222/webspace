extends GutTest
## M1.8: frame-time overlay.

var _overlay: DebugOverlay


func before_each() -> void:
	_overlay = DebugOverlay.new()
	add_child_autofree(_overlay)


func _f3() -> InputEventAction:
	var e := InputEventAction.new()
	e.action = InputActions.TOGGLE_DEBUG
	e.pressed = true
	return e


func _touch(index: int, pressed: bool) -> InputEventScreenTouch:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.pressed = pressed
	e.position = Vector2(100 * index, 100)
	return e


func test_hidden_by_default_and_f3_toggles() -> void:
	assert_false(_overlay.visible)
	_overlay._input(_f3())
	assert_true(_overlay.visible)
	_overlay._input(_f3())
	assert_false(_overlay.visible)


func test_shows_values() -> void:
	_overlay.toggle()
	await wait_physics_frames(3)
	_overlay.refresh()
	var text := _overlay.label.text
	for word in ["fps", "draw calls", "triangles", "memory"]:
		assert_string_contains(text, word)
	assert_true(RegEx.create_from_string("\\d+ fps").search(text) != null, "fps value: %s" % text)


func test_three_finger_tap_toggles() -> void:
	for i in 3:
		_overlay._input(_touch(i, true))
	for i in 3:
		_overlay._input(_touch(i, false))
	assert_true(_overlay.visible)


func test_two_fingers_or_slow_taps_do_not_toggle() -> void:
	for i in 2:
		_overlay._input(_touch(i, true))
	for i in 2:
		_overlay._input(_touch(i, false))
	assert_false(_overlay.visible, "two fingers is a pinch, not a tap")
	_overlay.tap_max_sec = 0.05
	for i in 3:
		_overlay._input(_touch(i, true))
	await wait_seconds(0.1)
	for i in 3:
		_overlay._input(_touch(i, false))
	assert_false(_overlay.visible, "held too long")
