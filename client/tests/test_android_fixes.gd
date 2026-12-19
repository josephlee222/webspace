extends GutTest
## Android review batch A1: the stick lets go (B1), the chat sheet stays on
## screen (B4), links open twice (B5), Back protection (U1, B8), the room
## pause (B6; the live part is in test_presence.gd).

var _input: MoveInput


func after_each() -> void:
	Snackbar.clear_all()


func before_each() -> void:
	_input = MoveInput.new()
	add_child_autofree(_input)


func _touch_controls() -> TouchControls:
	var screen := Control.new()
	screen.size = Vector2(1280, 720)
	add_child_autofree(screen)
	var t := TouchControls.new()
	t.move_input = _input
	t.always_show = true
	screen.add_child(t)
	return t


func _touch(index: int, pos: Vector2, pressed: bool) -> InputEventScreenTouch:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.position = pos
	e.pressed = pressed
	return e


func _drag(index: int, pos: Vector2) -> InputEventScreenDrag:
	var e := InputEventScreenDrag.new()
	e.index = index
	e.position = pos
	return e


func _hold_stick(t: TouchControls) -> void:
	t.handle_touch(_touch(0, Vector2(200, 500), true))
	t.handle_touch(_drag(0, Vector2(200, 420)))
	assert_ne(_input.get_move(), Vector2.ZERO, "walking")


func test_stick_lets_go_when_the_controls_hide() -> void:
	var t := _touch_controls()
	_hold_stick(t)
	t.visible = false  # chat or the address bar took over
	assert_eq(_input.get_move(), Vector2.ZERO)
	assert_eq(t.stick_vector(), Vector2.ZERO)
	t.visible = true
	assert_eq(_input.get_move(), Vector2.ZERO, "still stopped when they come back")


func test_stick_lets_go_when_typing_starts() -> void:
	var t := _touch_controls()
	_hold_stick(t)
	_input.suspended = true
	_input.suspended = false
	assert_eq(_input.get_move(), Vector2.ZERO, "no walking off after the keyboard closes")
	t.handle_touch(_drag(0, Vector2(200, 400)))
	assert_eq(_input.get_move(), Vector2.ZERO, "the old finger no longer steers")


func test_stick_lets_go_on_pause_and_focus_loss() -> void:
	var t := _touch_controls()
	_hold_stick(t)
	t._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	assert_eq(_input.get_move(), Vector2.ZERO, "paused")
	_hold_stick(t)
	t._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_eq(_input.get_move(), Vector2.ZERO, "focus lost")
	var life := AppLifecycle.new()
	add_child_autofree(life)
	watch_signals(life)
	life.set_paused(true)
	life.set_paused(true)
	life.set_paused(false)
	assert_signal_emit_count(life, "paused", 1)
	assert_signal_emit_count(life, "resumed", 1)


func test_edge_touches_are_left_to_the_back_swipe() -> void:
	var t := _touch_controls()
	assert_false(t.handle_touch(_touch(0, Vector2(Ui.dp(10), 500), true)), "the edge band is the system's")
	assert_eq(t.stick_vector(), Vector2.ZERO)
	assert_true(t.handle_touch(_touch(1, Vector2(Ui.dp(40), 500), true)), "just inside starts the stick")
	var rects := t.exclusion_rects()
	assert_eq(rects.size(), 1)
	assert_eq(rects[0].position.x, 0, "on the left edge")
	assert_lte(float(rects[0].size.y), Ui.dp(TouchControls.EXCLUSION_DP) * Ui._canvas_scale() + 1.0, "within Android's 200 dp")
	t.visible = false
	assert_true(t.exclusion_rects().is_empty(), "cleared when hidden")


## A finger the system takes (a Back swipe from the right edge) comes up
## canceled: no tap on the world under it.
func test_a_canceled_lift_is_no_tap() -> void:
	var t := _touch_controls()
	var taps := []
	t.tapped.connect(func(at: Vector2) -> void: taps.append(at))
	var at := Vector2(1200, 300)
	t.handle_touch(_touch(0, at, true))
	var up := _touch(0, at, false)
	up.canceled = true
	t.handle_touch(up)
	assert_eq(taps.size(), 0, "canceled")
	t.handle_touch(_touch(0, at, true))
	t.handle_touch(_touch(0, at, false))
	assert_eq(taps.size(), 1, "a real tap still counts")


func test_chat_history_stays_inside_the_safe_area() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(891, 360)  # a small phone held sideways, in dp
	add_child_autofree(vp)
	var area := SafeArea.new()
	vp.add_child(area)
	var chat := ChatPanel.new()
	var kb := [0.0]
	chat.keyboard_source = func() -> float: return kb[0]
	area.add_child(chat)
	await wait_process_frames(1)
	chat.set_compact(true)
	chat.show_history()
	assert_true(chat.is_history_open())
	kb[0] = 200.0 * Ui._canvas_scale()  # a 200 dp keyboard
	chat._place_sheet()
	await wait_process_frames(1)
	var r := chat.chat_sheet.get_rect()
	assert_gte(r.position.y, 0.0, "the top stays on screen")
	assert_lte(r.end.y, 360.0 - 200.0, "above the keyboard")
	assert_gte(chat.sheet_scroll.size.y, Ui.dp(ChatHistory.LOG_MIN_DP) - 0.5, "two lines left")
	assert_lte(r.size.x, 891.0 * ChatPanel.HISTORY_SHARE + 0.5, "a panel on the left: the world shows on the right")
	kb[0] = 0.0
	chat._place_sheet()
	assert_almost_eq(chat.chat_sheet.offset_top, Ui.dp(ChatPanel.HISTORY_TOP_DP), 0.5, "below the top row")
	chat.close()


func test_the_same_link_opens_twice() -> void:
	var links := DeepLinks.new()
	add_child_autofree(links)
	assert_eq(links.accept_intent("webspace://a.example/plaza", 11), "webspace://a.example/plaza")
	assert_eq(links.accept_intent("webspace://a.example/plaza", 11), "", "a resume with the same intent: nothing new")
	assert_eq(links.accept_intent("webspace://a.example/plaza", 12), "webspace://a.example/plaza",
		"a second tap is a new intent: it opens again")
	assert_eq(links.accept_intent("", 13), "")


func test_back_in_a_space_without_history_asks_twice() -> void:
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--space=" + TestSamples.plaza_glb()])
	main.settings_path = OS.get_cache_dir().path_join("webspace-gut-a1-%d.cfg" % Time.get_ticks_usec())
	add_child_autofree(main)
	await wait_until(func() -> bool: return main.runtime.state == SpaceRuntime.State.READY, 10.0)
	main.handle_back()
	assert_false(main.nav.on_start, "the first Back only warns")
	assert_eq(Snackbar.current().label.text, "Press Back again to leave")
	main.handle_back()
	assert_true(main.nav.on_start, "the second, soon after, leaves")
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func test_presence_pause_and_resume_need_a_room() -> void:
	var p := PresenceSync.new()
	add_child_autofree(p)
	p.on_paused()  # no room: nothing to do
	p.on_resumed()
	assert_eq(p.state, "idle")
