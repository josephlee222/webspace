extends GutTest
## Touch controls and the camera: the stick lets go when it should, edge
## swipes and canceled lifts are no taps, controls follow the last kind of
## input, and the camera swings behind the walk.

var _input: MoveInput
var _mode_before: int


func before_each() -> void:
	_input = MoveInput.new()
	add_child_autofree(_input)
	_mode_before = InputMode.current
	Haptics.enabled = true
	Haptics.history.clear()


func after_each() -> void:
	Snackbar.clear_all()
	InputMode.current = _mode_before as InputMode.Kind
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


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


func _key(pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = KEY_W
	e.pressed = pressed
	return e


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


func test_input_mode_follows_the_last_kind_of_input() -> void:
	InputMode.current = InputMode.Kind.TOUCH
	watch_signals(InputMode)
	InputMode.note(_key())
	assert_eq(InputMode.current, InputMode.Kind.KEYS, "a key press")
	assert_false(InputMode.wants_touch_controls())
	InputMode.note(_touch(0, Vector2(10, 10), true))
	assert_eq(InputMode.current, InputMode.Kind.TOUCH, "a touch")
	assert_true(InputMode.wants_touch_controls())
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_A
	pad.pressed = true
	InputMode.note(pad)
	assert_eq(InputMode.current, InputMode.Kind.PAD, "a gamepad button")
	assert_signal_emit_count(InputMode, "changed", 3)


func test_input_mode_ignores_noise() -> void:
	InputMode.current = InputMode.Kind.TOUCH
	var drift := InputEventJoypadMotion.new()
	drift.axis = JOY_AXIS_LEFT_X
	drift.axis_value = 0.2
	InputMode.note(drift)
	assert_eq(InputMode.current, InputMode.Kind.TOUCH, "stick drift")
	var emulated := InputEventMouseButton.new()
	emulated.device = InputEvent.DEVICE_ID_EMULATION
	emulated.button_index = MOUSE_BUTTON_LEFT
	emulated.pressed = true
	InputMode.note(emulated)
	assert_eq(InputMode.current, InputMode.Kind.TOUCH, "a mouse click made from a touch")
	InputMode.note(_key(false))
	assert_eq(InputMode.current, InputMode.Kind.TOUCH, "a key release")
	var field := LineEdit.new()
	add_child_autofree(field)
	field.grab_focus()
	InputMode.note(_key())
	assert_eq(InputMode.current, InputMode.Kind.TOUCH, "typing into a field")
	field.release_focus()


func test_touch_controls_hide_after_a_gamepad_and_return_on_touch() -> void:
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--space=" + TestSamples.plaza_glb()])
	main.settings_path = OS.get_cache_dir().path_join("webspace-gut-a4-%d.cfg" % Time.get_ticks_usec())
	add_child_autofree(main)
	await wait_until(func() -> bool: return main.runtime.state == SpaceRuntime.State.READY, 10.0)
	assert_eq(main.hud_controller.landscape_locked, Ui.is_compact(main.get_viewport()), "landscape only on phone-sized screens")
	main.touch.always_show = true
	InputMode.note(_touch(0, Vector2(5, 5), true))
	main.hud_controller.update_touch()
	assert_true(main.touch.visible and main.hud_controller.jump_button.visible, "shown on touch")
	var pad := InputEventJoypadButton.new()
	pad.pressed = true
	InputMode.note(pad)
	assert_false(main.touch.visible, "stick hidden after the gamepad")
	assert_false(main.hud_controller.jump_button.visible, "jump hidden too")
	assert_true(main.avatar.camera_rig.follow, "a gamepad walks with the camera following")
	InputMode.note(_key())
	assert_false(main.avatar.camera_rig.follow, "keys steer the camera themselves")
	InputMode.note(_touch(0, Vector2(5, 5), true))
	assert_true(main.touch.visible and main.hud_controller.jump_button.visible, "back on the next touch")
	assert_true(main.avatar.camera_rig.follow)
	Settings.set_value(UserSettings.CAMERA_FOLLOWS, false)
	assert_false(main.avatar.camera_rig.follow, "the setting turns it off")


func test_camera_swings_towards_the_walking_direction() -> void:
	var rig := CameraRig.new()
	add_child_autofree(rig)
	var heading := deg_to_rad(60.0)
	var walk := Vector3(-sin(heading), 0, -cos(heading)) * 3.0
	var yaw := 0.0
	for i in 120:
		yaw = rig.follow_yaw(yaw, walk, 1.0 / 60.0)
	assert_gt(yaw, deg_to_rad(30.0), "turned most of the way in 2 s")
	assert_lte(yaw, heading + 0.001, "never past the heading")
	assert_eq(rig.follow_yaw(0.0, Vector3(0, 0, 3), 0.1), 0.0, "walking towards the camera never spins it")
	assert_eq(rig.follow_yaw(0.0, Vector3(0.1, 0, 0), 0.1), 0.0, "standing still")


func test_camera_waits_after_looking_around() -> void:
	var body := CharacterBody3D.new()
	add_child_autofree(body)
	var rig := CameraRig.new()
	rig.input = _input
	body.add_child(rig)
	rig.follow = true
	body.velocity = Vector3(-3, 0, 0)  # walking left
	_input.add_look(Vector2(0.01, 0))
	rig._process(0.1)
	var after_look := rig.yaw
	rig._process(0.5)
	assert_almost_eq(rig.yaw, after_look, 0.0001, "still paused just after a look")
	for i in 20:
		rig._process(0.1)
	assert_gt(rig.yaw, after_look, "follows once the look finger is quiet")


func test_stick_rim_turns_accent_while_running() -> void:
	var screen := Control.new()
	screen.size = Vector2(1280, 720)
	add_child_autofree(screen)
	var t := TouchControls.new()
	t.move_input = _input
	t.always_show = true
	screen.add_child(t)
	t.handle_touch(_touch(0, Vector2(300, 500), true))
	t.handle_touch(_drag(0, Vector2(300, 470)))
	assert_false(t.is_running(), "a small push walks")
	assert_ne(t.rim_color(), Ui.color(&"accent"))
	t.handle_touch(_drag(0, Vector2(300, 400)))
	assert_true(t.is_running() and _input.is_running(), "a full push runs")
	assert_eq(t.rim_color(), Ui.color(&"accent"))
	t.handle_touch(_touch(0, Vector2(300, 400), false))
	assert_false(t.is_running())


func test_portal_entry_bumps() -> void:
	Haptics.history.clear()
	Haptics.bump()
	assert_eq(Haptics.history, [Haptics.BUMP_MS] as Array[int])
	Haptics.enabled = false
	Haptics.bump()
	assert_eq(Haptics.history.size(), 1, "off with Vibration off")
	Haptics.enabled = true


func test_camera_follows_setting_has_a_row() -> void:
	assert_eq(UserSettings.DEFAULTS[UserSettings.CAMERA_FOLLOWS], true)
	var s := SettingsScreen.new()
	add_child_autofree(s)
	assert_not_null(s.find_child("CameraFollows", true, false))
