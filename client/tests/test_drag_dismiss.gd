extends GutTest
## Dragging sheets and snackbars away, with real touch events, and lists
## that scroll before their sheet moves.

var _saved_reduce := false
var _scale_size := Vector2i.ZERO


func before_each() -> void:
	_scale_size = get_tree().root.content_scale_size
	_saved_reduce = Motion.reduce_motion
	Motion.reduce_motion = false
	Motion.manual = true


func after_each() -> void:
	Motion.step(10.0)
	Motion.manual = false
	Motion.reduce_motion = _saved_reduce
	Snackbar.clear_all()
	get_tree().root.content_scale_size = _scale_size  # later tests lay out at the usual size


func _host(size := Vector2(400, 800)) -> Control:
	var layer := CanvasLayer.new()
	layer.layer = 120  # above the test runner's own UI
	add_child_autofree(layer)
	var host := Control.new()
	host.size = size
	layer.add_child(host)
	return host


func _sheet(host: Control) -> Sheet:
	var s := Sheet.new()
	s.edge = Sheet.Edge.BOTTOM
	host.add_child(s)
	s.title = "People"
	var rows := VBoxContainer.new()
	for i in 4:
		var l := Label.new()
		l.text = "Person %d" % i
		rows.add_child(l)
	s.content.add_child(rows)
	s.open()
	Motion.step(1.0)
	return s


## End to end with real touch events: a finger on the header pulls the
## sheet down; on its list, a list scrolled down scrolls first.
func _touch_drag(from: Vector2, by: Vector2, steps := 8) -> void:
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
	Input.parse_input_event(t)
	Input.flush_buffered_events()
	await wait_process_frames(1)


func _window_point(c: Control) -> Vector2:
	return get_viewport().get_final_transform() * (c.get_global_transform_with_canvas() * (c.size * 0.5))


func test_drag_moves_a_sheet_and_a_short_one_springs_back() -> void:
	var host := _host()
	var s := _sheet(host)
	var rest := s.offset_top
	s.drag_moved(Vector2(0, 40))
	assert_almost_eq(s.offset_top, rest + 40.0, 0.5, "follows the finger")
	s.drag_moved(Vector2(0, -40))
	assert_almost_eq(s.offset_top, rest - 40.0 * DragDismiss.RESIST, 0.5, "resists the wrong way")
	s.drag_moved(Vector2(0, 40))
	s.drag_released(Vector2(0, 40), Vector2(0, 100))
	assert_true(s.is_open(), "short and slow: stays")
	Motion.step(1.0)
	assert_eq(s.offset_top, rest, "back at rest")


func test_a_long_drag_or_a_fling_closes_the_sheet() -> void:
	var host := _host()
	var s := _sheet(host)
	var rest := s.offset_top
	watch_signals(s)
	var far := s.size.y * (DragDismiss.CLOSE_FRACTION + 0.1)
	s.drag_moved(Vector2(0, far))
	s.drag_released(Vector2(0, far), Vector2.ZERO)
	assert_false(s.is_open(), "past the dismiss point: closing")
	assert_signal_emitted(s, "closed")
	Motion.step(1.0)
	assert_false(s.visible)
	assert_eq(s.offset_top, rest, "offsets back for the next open")
	s.open()
	Motion.step(1.0)
	s.drag_moved(Vector2(0, 20))
	s.drag_released(Vector2(0, 20), Vector2(0, Ui.dp(DragDismiss.FLING_DP) * 2.0))
	assert_false(s.is_open(), "a fling closes from anywhere")


func test_snackbar_swipes_away_either_way() -> void:
	Motion.manual = false
	var bar := Snackbar.say("Bookmark removed", "Undo")
	await wait_process_frames(3)
	Motion.finish_now(bar)
	Motion.manual = true
	var gone := [false]
	bar.dismissed.connect(func() -> void: gone[0] = true)
	var rest := bar.offset_left
	bar.drag_moved(Vector2(-60, 0))
	assert_almost_eq(bar.offset_left, rest - 60.0, 0.5, "follows the finger left")
	assert_lt(bar.modulate.a, 1.0, "fades with the distance")
	bar.drag_released(Vector2(-60, 0), Vector2.ZERO)
	Motion.step(1.0)
	assert_true(bar.is_open(), "a short swipe springs back")
	assert_almost_eq(bar.modulate.a, 1.0, 0.001)
	var far := bar.size.x * 0.6
	bar.drag_moved(Vector2(-far, 0))
	bar.drag_released(Vector2(-far, 0), Vector2.ZERO)
	Motion.step(1.0)
	assert_true(gone[0], "a long swipe dismisses it")


func test_a_finger_on_the_header_drags_the_sheet_away() -> void:
	Motion.manual = false
	var host := _host(Vector2(get_viewport().get_visible_rect().size))
	var s := Sheet.new()
	s.edge = Sheet.Edge.BOTTOM
	host.add_child(s)
	s.title = "People"
	s.open()
	await wait_seconds(Motion.SLOW + 0.1)
	var by := get_viewport().get_final_transform().basis_xform(Vector2(0, s.size.y * 0.8))
	await _touch_drag(_window_point(s.header.title_label), by)
	assert_false(s.is_open(), "pulled down past the dismiss point")


func test_a_scrolled_list_scrolls_before_the_sheet_moves() -> void:
	Motion.manual = false
	var host := _host(Vector2(get_viewport().get_visible_rect().size))
	var s := Sheet.new()
	s.edge = Sheet.Edge.BOTTOM
	host.add_child(s)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in 40:
		var l := Label.new()
		l.text = "Row %d" % i
		l.custom_minimum_size.y = 40
		box.add_child(l)
	sc.add_child(box)
	s.content.add_child(sc)
	s.open()
	await wait_seconds(Motion.SLOW + 0.1)
	sc.scroll_vertical = 300
	await wait_process_frames(1)
	var rest := s.offset_top
	var by := get_viewport().get_final_transform().basis_xform(Vector2(0, 120))
	await _touch_drag(_window_point(sc), by)
	UiStack.scroller.stop()
	assert_true(s.is_open(), "the list took the drag")
	assert_lt(sc.scroll_vertical, 300, "and scrolled up")
	assert_eq(s.offset_top, rest, "the sheet did not move")
