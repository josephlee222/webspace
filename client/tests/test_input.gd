extends GutTest
## M1.4: input actions, MoveInput and touch controls.

var _input: MoveInput


func before_each() -> void:
	_input = MoveInput.new()
	add_child_autofree(_input)


func after_each() -> void:
	for a in [InputActions.MOVE_FORWARD, InputActions.MOVE_RIGHT, InputActions.RUN, InputActions.JUMP]:
		Input.action_release(a)


func test_default_actions_registered() -> void:
	for action in InputActions.defaults():
		assert_true(InputMap.has_action(action), "missing action %s" % action)
	assert_true(InputMap.event_is_action(_key(KEY_W), InputActions.MOVE_FORWARD))
	assert_true(InputMap.event_is_action(_key(KEY_SPACE), InputActions.JUMP))


func test_user_remap_is_kept() -> void:
	InputMap.action_erase_events(InputActions.CHAT)
	InputMap.action_add_event(InputActions.CHAT, _key(KEY_T))
	InputActions.ensure_registered()
	assert_true(InputMap.event_is_action(_key(KEY_T), InputActions.CHAT))
	assert_false(InputMap.event_is_action(_key(KEY_ENTER), InputActions.CHAT))
	# restore
	InputMap.erase_action(InputActions.CHAT)
	InputActions.ensure_registered()


func test_keys_walk_and_shift_runs() -> void:
	Input.action_press(InputActions.MOVE_FORWARD)
	assert_almost_eq(_input.get_move(), Vector2(0, -1), Vector2(0.001, 0.001))
	assert_false(_input.is_running(), "keys alone walk")
	Input.action_press(InputActions.RUN)
	assert_true(_input.is_running())


func test_diagonal_is_not_faster() -> void:
	Input.action_press(InputActions.MOVE_FORWARD)
	Input.action_press(InputActions.MOVE_RIGHT)
	assert_almost_eq(_input.get_move().length(), 1.0, 0.001)


func test_simulated_actions_move_a_test_body() -> void:
	var body := CharacterBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = CapsuleShape3D.new()
	body.add_child(col)
	add_child_autofree(body)
	Input.action_press(InputActions.MOVE_FORWARD)
	for i in 30:  # half a second of physics frames
		await get_tree().physics_frame
		var m := _input.get_move()
		body.velocity = Vector3(m.x, 0, m.y) * 1.6
		body.move_and_slide()
	assert_lt(body.position.z, -0.5, "moved forward (towards -Z)")
	assert_almost_eq(body.position.x, 0.0, 0.01)


func test_jump_is_buffered_once() -> void:
	_input.request_jump()
	assert_true(_input.consume_jump())
	assert_false(_input.consume_jump(), "one press, one jump")


func test_jump_buffer_expires() -> void:
	_input.jump_buffer_sec = 0.05
	_input.request_jump()
	await wait_seconds(0.1)
	assert_false(_input.consume_jump())


func test_look_and_zoom_accumulate_and_reset() -> void:
	_input.add_look(Vector2(0.1, 0.2))
	_input.add_look(Vector2(0.1, 0.0))
	assert_almost_eq(_input.consume_look(), Vector2(0.2, 0.2), Vector2(0.0001, 0.0001))
	assert_eq(_input.consume_look(), Vector2.ZERO)
	_input.add_zoom(2)
	assert_eq(_input.consume_zoom(), 2.0)
	assert_eq(_input.consume_zoom(), 0.0)


# --- touch ------------------------------------------------------------------


func _touch_controls() -> TouchControls:
	# A 1280x720 screen; the controls fill it (full-rect anchors).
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


func _drag(index: int, pos: Vector2, rel: Vector2) -> InputEventScreenDrag:
	var e := InputEventScreenDrag.new()
	e.index = index
	e.position = pos
	e.relative = rel
	return e


func test_touch_stick_moves_and_runs_past_80_percent() -> void:
	var t := _touch_controls()
	t.handle_touch(_touch(0, Vector2(200, 500), true))
	t.handle_touch(_drag(0, Vector2(200, 500 - 45), Vector2(0, -45)))  # half radius up
	assert_almost_eq(_input.get_move(), Vector2(0, -0.5), Vector2(0.01, 0.01))
	assert_false(_input.is_running())
	t.handle_touch(_drag(0, Vector2(200, 500 - 85), Vector2(0, -40)))
	assert_true(_input.is_running(), "past 80% runs")
	t.handle_touch(_touch(0, Vector2(200, 415), false))
	assert_eq(_input.get_move(), Vector2.ZERO, "release stops")


func test_stick_origin_follows_past_the_rim() -> void:
	var t := _touch_controls()
	t.handle_touch(_touch(0, Vector2(200, 500), true))
	t.handle_touch(_drag(0, Vector2(500, 500), Vector2(300, 0)))
	assert_almost_eq(t.stick_vector(), Vector2(1, 0), Vector2(0.01, 0.01))
	t.handle_touch(_drag(0, Vector2(450, 500), Vector2(-50, 0)))
	assert_lt(t.stick_vector().x, 0.5, "pulling back responds at once")


func test_right_half_drag_looks_and_two_fingers_pinch() -> void:
	var t := _touch_controls()
	t.handle_touch(_touch(1, Vector2(900, 300), true))
	t.handle_touch(_drag(1, Vector2(1000, 300), Vector2(100, 0)))
	assert_gt(_input.consume_look().x, 0.0, "drag right turns right")
	t.handle_touch(_touch(2, Vector2(900, 500), true))
	# pinch out: fingers 1 and 2 move apart by 200 px in total
	t.handle_touch(_drag(2, Vector2(900, 700), Vector2(0, 200)))
	assert_gt(_input.consume_zoom(), 0.0, "pinch out zooms in")
	assert_eq(_input.consume_look(), Vector2.ZERO, "pinching does not look")


func test_stick_and_look_at_the_same_time() -> void:
	var t := _touch_controls()
	t.handle_touch(_touch(0, Vector2(200, 500), true))
	t.handle_touch(_touch(1, Vector2(900, 300), true))
	t.handle_touch(_drag(0, Vector2(290, 500), Vector2(90, 0)))
	t.handle_touch(_drag(1, Vector2(900, 350), Vector2(0, 50)))
	assert_almost_eq(_input.get_move(), Vector2(1, 0), Vector2(0.01, 0.01))
	assert_gt(_input.consume_look().y, 0.0)


func test_taps_on_buttons_are_left_to_the_buttons() -> void:
	var t := _touch_controls()
	var button := Button.new()  # like Back or Chat, on the stick's half
	button.position = Vector2(20, 640)
	button.size = Vector2(80, 50)
	t.get_parent().add_child(button)
	assert_false(t.handle_touch(_touch(0, Vector2(50, 660), true)), "the button gets the tap")
	assert_eq(t.stick_vector(), Vector2.ZERO, "no stick under a button")
	button.visible = false
	assert_true(t.handle_touch(_touch(1, Vector2(50, 660), true)), "a hidden button does not block")
	t.handle_touch(_touch(1, Vector2(50, 660), false))
	var label := Label.new()  # ignores the mouse, like the chat log
	label.position = Vector2(20, 400)
	label.size = Vector2(300, 100)
	t.get_parent().add_child(label)
	assert_true(t.handle_touch(_touch(2, Vector2(100, 450), true)), "text that ignores taps does not block")


## Dialogs, menus and pages sit in UiStack's layers above the HUD: their
## buttons get the tap, not the stick or look (the large-download dialog's
## buttons did nothing on phones).
func test_taps_on_overlays_are_left_to_the_overlays() -> void:
	var t := _touch_controls()
	var dialog := Dialog.confirm("Download 26 MB on mobile data?", "City needs up to 26 MB.", "Download")
	dialog.open()
	await wait_process_frames(2)
	var ok := dialog.action(&"ok")
	var at := ok.get_global_rect().get_center()
	watch_signals(dialog)
	assert_false(t.handle_touch(_touch(0, at, true)), "the dialog's button gets the tap")
	assert_eq(t.stick_vector(), Vector2.ZERO, "no stick under a dialog")
	var right := Vector2(t.size.x * 0.75, at.y)
	assert_false(t.handle_touch(_touch(1, right, true)), "nor a look drag on its scrim")
	dialog.dismiss()
	Motion.finish_now(dialog.scrim)
	Motion.finish_now(dialog.panel)
	await wait_process_frames(2)
	assert_true(t.handle_touch(_touch(2, right, true)), "the world takes touches again once it closes")
	t.handle_touch(_touch(2, right, false))


func test_jump_button_area_is_left_to_the_button() -> void:
	var t := _touch_controls()
	var jump := RoundButton.make(&"chevrons-up", "Jump", 80.0)
	t.get_parent().add_child(jump)
	jump.position = t.size - Vector2(112, 112)
	var on_button := jump.position + Vector2(40, 40)
	assert_false(t.handle_touch(_touch(3, on_button, true)), "jump button touches are not look drags")


func test_round_button_takes_any_finger_and_holds_its_action() -> void:
	var b := RoundButton.make(&"chevrons-up", "Jump", 80.0)
	b.action = InputActions.JUMP
	add_child_autofree(b)
	watch_signals(b)
	# A second finger (the stick holds the first) presses it.
	_feed(b, _touch(1, Vector2(10, 10), true))
	assert_true(Input.is_action_pressed(InputActions.JUMP), "held while the finger is down")
	assert_signal_emit_count(b, "pressed", 1)
	_feed(b, _touch(2, Vector2(10, 10), true))
	assert_signal_emit_count(b, "pressed", 1, "a second finger on it is the same press")
	_feed(b, _touch(1, Vector2(10, 10), false))
	assert_true(Input.is_action_pressed(InputActions.JUMP), "still held by finger 2")
	_feed(b, _touch(2, Vector2(10, 10), false))
	assert_false(Input.is_action_pressed(InputActions.JUMP))
	# Hiding it mid-press lets go.
	_feed(b, _touch(0, Vector2(10, 10), true))
	b.visible = false
	Input.flush_buffered_events()
	assert_false(Input.is_action_pressed(InputActions.JUMP), "hidden: released")
	assert_gte(b.size.x, Ui.dp(Ui.MIN_TOUCH))


## The 0.1.4 bug: the button held the action but sent no event, so MoveInput
## (which waits for a press event) never jumped. Real taps, end to end.
func test_tapping_the_jump_button_jumps() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 120  # above the test runner's own UI
	add_child_autofree(layer)
	var b := RoundButton.make(&"chevrons-up", "Jump", 80.0)
	b.action = InputActions.JUMP
	layer.add_child(b)
	b.position = Vector2(60, 60)
	await wait_process_frames(2)
	var at := get_viewport().get_final_transform() * (b.get_global_transform_with_canvas() * (b.size * 0.5))
	for index in [0, 1]:  # the first finger, and a second while the stick holds the first
		for pressed: bool in [true, false]:
			var t := InputEventScreenTouch.new()
			t.index = index
			t.position = at
			t.pressed = pressed
			Input.parse_input_event(t)
			Input.flush_buffered_events()
			await wait_process_frames(1)
		assert_true(_input.consume_jump(), "finger %d jumps" % index)
		assert_false(Input.is_action_pressed(InputActions.JUMP), "released after the tap")


func _feed(b: RoundButton, e: InputEvent) -> void:
	b._gui_input(e)
	Input.flush_buffered_events()


func _key(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.pressed = true
	return e
