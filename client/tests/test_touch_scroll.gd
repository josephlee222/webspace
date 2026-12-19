extends GutTest
## Drag to scroll on touch screens (TouchScroller, S4): from the Android
## feedback that settings were hard to scroll and options flipped under a
## scrolling finger. Real touch events, end to end (emulated mouse included).

var layer: CanvasLayer
var scroll: ScrollContainer
var toggles: Array[ToggleRow] = []
var slider: SliderRow
var button: Button
var presses := 0


func before_each() -> void:
	layer = CanvasLayer.new()
	layer.layer = 120  # above the test runner's own UI
	add_child_autofree(layer)
	scroll = ScrollContainer.new()
	scroll.size = Vector2(400, 400)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	layer.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	toggles.clear()
	for i in 4:
		var row := ToggleRow.new("Option %d" % i)
		box.add_child(row)
		toggles.append(row)
	slider = SliderRow.new("Look speed", 0.0, 1.0, 0.01, 0.5)
	box.add_child(slider)
	presses = 0
	for i in 12:
		var b := Button.new()
		b.text = "Button %d" % i
		b.custom_minimum_size.y = 48
		b.pressed.connect(func() -> void: presses += 1)
		box.add_child(b)
		if i == 0:
			button = b
	await wait_process_frames(2)


## Back to the top, with any fling stopped.
func _top() -> void:
	UiStack.scroller.stop()
	scroll.scroll_vertical = 0
	await wait_process_frames(1)


func _at(c: Control, fraction := Vector2(0.5, 0.5)) -> Vector2:
	return get_viewport().get_final_transform() * (c.get_global_transform_with_canvas() * (c.size * fraction))


## A finger from `from` (window pixels), moved by `by` (viewport pixels)
## in `steps`, then lifted (or taken by the system: `canceled`).
func _drag(from: Vector2, by: Vector2, steps := 8, canceled := false) -> void:
	by = get_viewport().get_final_transform().basis_xform(by)
	var t := InputEventScreenTouch.new()
	t.position = from
	t.pressed = true
	Input.parse_input_event(t)
	Input.flush_buffered_events()
	await wait_process_frames(1)
	for i in steps:
		var d := InputEventScreenDrag.new()
		d.position = from + by * float(i + 1) / steps
		d.relative = by / steps
		Input.parse_input_event(d)
		Input.flush_buffered_events()
		await wait_process_frames(1)
	t = InputEventScreenTouch.new()
	t.position = from + by
	t.pressed = false
	t.canceled = canceled
	Input.parse_input_event(t)
	Input.flush_buffered_events()
	await wait_process_frames(1)


func test_a_drag_on_a_switch_row_scrolls_and_leaves_the_switch() -> void:
	await _drag(_at(toggles[0]), Vector2(0, -150))
	assert_gt(scroll.scroll_vertical, 100, "the list followed the finger")
	assert_false(toggles.any(func(r: ToggleRow) -> bool: return r.on), "no switch flipped")
	await _top()
	await _drag(_at(toggles[1]), Vector2(0, 3))  # a tap that wobbles a little
	assert_true(toggles[1].on, "a tap still flips it")


func test_a_drag_on_a_button_or_slider_scrolls_without_using_them() -> void:
	await _drag(_at(button), Vector2(0, -120))
	assert_gt(scroll.scroll_vertical, 80)
	assert_eq(presses, 0, "the button was let go, not pressed")
	await _top()
	await _drag(_at(slider.slider, Vector2(0.95, 0.5)), Vector2(0, -120))
	assert_gt(scroll.scroll_vertical, 80)
	assert_almost_eq(slider.value, 0.5, 0.001, "a slider that jumped to the finger goes back")
	await _drag(_at(slider.slider, Vector2(0.5, 0.5)), Vector2(100, 0))
	assert_gt(slider.value, 0.5, "a sideways drag still moves the slider")


## Android's back swipe (gesture navigation) starts as a touch on the app:
## the system takes the finger once it sees the gesture and the app gets a
## canceled lift. That is no tap, so the row under the screen's edge does
## not open before Back closes things (Back needed two swipes).
func test_a_finger_the_system_takes_is_no_tap() -> void:
	var edge := _at(button, Vector2(0.02, 0.5))
	await _drag(edge, Vector2(30, 0), 4, true)
	assert_eq(presses, 0, "a canceled lift does not press the button")
	await _drag(_at(toggles[2], Vector2(0.02, 0.5)), Vector2(30, 0), 4, true)
	assert_false(toggles[2].on, "nor flip a switch")
	await _drag(_at(toggles[0]), Vector2(0, -150), 8, true)
	assert_gt(scroll.scroll_vertical, 100, "a scroll the system takes stays where it was")
	var stopped := scroll.scroll_vertical
	await wait_process_frames(5)
	assert_eq(scroll.scroll_vertical, stopped, "without a fling")
	await _top()
	await _drag(_at(button), Vector2.ZERO, 1)
	assert_eq(presses, 1, "the next tap works")


## The same for the kit's rows (Settings, menus), which read the finger
## themselves; the system can take it before it moves past their slop.
func test_a_finger_the_system_takes_leaves_rows_alone() -> void:
	var row := ListRow.make("Appearance", "Theme and text size")
	var taps := [0]
	row.pressed.connect(func() -> void: taps[0] += 1)
	row.custom_minimum_size = Vector2(380, 56)
	scroll.get_child(0).add_child(row)
	scroll.get_child(0).move_child(row, 0)
	await wait_process_frames(2)
	await _drag(_at(row, Vector2(0.02, 0.5)), Vector2(4, 0), 2, true)
	assert_eq(taps[0], 0, "a canceled lift does not open the row")
	await _drag(_at(row), Vector2.ZERO, 1)
	assert_eq(taps[0], 1, "a tap still does")


func test_a_quick_flick_keeps_scrolling() -> void:
	await _drag(_at(toggles[3]), Vector2(0, -150), 3)
	var at_release := scroll.scroll_vertical
	await wait_process_frames(10)
	assert_gt(scroll.scroll_vertical, at_release, "it coasts after the finger lifts")
	await _drag(_at(toggles[0], Vector2(0.5, 0.1)), Vector2.ZERO, 1)
	var stopped := scroll.scroll_vertical
	await wait_process_frames(5)
	assert_eq(scroll.scroll_vertical, stopped, "a touch stops it")


func test_short_lists_and_sideways_drags_are_left_alone() -> void:
	assert_null(TouchScroller.scrollable(toggles[0], false), "no sideways scrolling here")
	assert_eq(TouchScroller.scrollable(toggles[0], true), scroll)
	var short := ScrollContainer.new()
	short.size = Vector2(200, 400)
	layer.add_child(short)
	var one := Button.new()
	short.add_child(one)
	await wait_process_frames(1)
	assert_null(TouchScroller.scrollable(one, true), "nothing to scroll")
