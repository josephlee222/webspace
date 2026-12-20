extends GutTest
## Android review batch A4: camera follows (U2), input mode (U3), running
## rim (U4), haptics (U5), chat names and mentions (U6), tablets rotate
## (U9).

var _input: MoveInput
var _mode_before: int


func before_each() -> void:
	_input = MoveInput.new()
	add_child_autofree(_input)
	_mode_before = InputMode.current
	Haptics.enabled = true
	Haptics.history.clear()


func after_each() -> void:
	InputMode.current = _mode_before as InputMode.Kind
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func _key(pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = KEY_W
	e.pressed = pressed
	return e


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


# --- U3 input mode -----------------------------------------------------------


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


# --- U2 camera follows ---------------------------------------------------------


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


# --- U4 running rim ------------------------------------------------------------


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


# --- U5 haptics, U6 chat -----------------------------------------------------------


func test_chat_names_are_coloured_per_person() -> void:
	var a := ChatLine.person("Ada", "hi", "key-a", false)
	add_child_autofree(a)
	assert_eq(ChatLine.text_of(a), "Ada: hi")
	assert_string_contains(a.text, ChatLine.name_color("key-a", Ui.color(&"text").get_luminance() > 0.5).to_html(false))
	assert_eq(a.mouse_filter, Control.MOUSE_FILTER_IGNORE, "taps reach the world")
	assert_ne(ChatLine.name_color("key-a", true), ChatLine.name_color("key-b", true))
	var tricky := ChatLine.person("[b]Bob", "[color=red]x", "k", true)
	add_child_autofree(tricky)
	assert_eq(tricky.get_parsed_text(), "[b]Bob: [color=red]x", "BBCode shows as typed")
	assert_eq(tricky.theme_type_variation, &"OutlinedRichText")


func test_mentions_match_whole_names() -> void:
	assert_true(ChatModel.mentions("hey ada, over here", "Ada"))
	assert_true(ChatModel.mentions("ADA!", "Ada"))
	assert_true(ChatModel.mentions("thanks Ada Lovelace", "Ada Lovelace"))
	assert_false(ChatModel.mentions("canada is far", "Ada"), "part of a word")
	assert_false(ChatModel.mentions("hi guest", "Guest"), "the default name never counts")
	assert_true(ChatModel.mentions("a.b? hi", "a.b?"), "regex characters in names")


func test_world_log_is_short_on_phones_and_mentions_buzz() -> void:
	var panel := ChatPanel.new()
	add_child_autofree(panel)
	panel.set_compact(true)
	for i in 8:
		panel.add_line("Ada", "line %d" % i, "k")
	assert_eq(panel.log_box.get_child_count(), ChatLog.WORLD_LINES_COMPACT, "3 lines over the world")
	assert_eq(panel.composer.recent.get_child_count(), ChatComposer.RECENT_LINES, "3 over the chat bar")
	assert_eq(panel.history.list.rows.get_child_count(), 8, "the sheet keeps more")
	panel.set_compact(false)
	panel.add_line("", "a note")
	assert_eq(ChatLine.text_of(panel.history.list.rows.get_child(-1)), "a note")
	Haptics.history.clear()
	var p := PresenceSync.new()
	p.display_name = "Grace"
	add_child_autofree(p)
	panel.model.presence = p
	panel.model._on_chat(7, "Ada", "grace, look")
	assert_eq(Haptics.history, [Haptics.MENTION_MS] as Array[int], "a mention buzzes")
	panel.model._on_chat(7, "Ada", "hello")
	assert_eq(Haptics.history.size(), 1, "other lines don't")
	# wsd's own lines come from id 0: drawn as the server's, never a person's.
	panel.model._on_chat(ChatModel.SERVER_ID, "#0", "Restarting, back in a moment")
	var last: Dictionary = panel.model.lines[-1]
	assert_eq(last.who, "Server")
	assert_true(last.space, "a server line looks like a space line, which no person's can")
	assert_eq(last.text, "Restarting, back in a moment")


func test_portal_entry_bumps() -> void:
	Haptics.history.clear()
	Haptics.bump()
	assert_eq(Haptics.history, [Haptics.BUMP_MS] as Array[int])
	Haptics.enabled = false
	Haptics.bump()
	assert_eq(Haptics.history.size(), 1, "off with Vibration off")
	Haptics.enabled = true


# --- settings ----------------------------------------------------------------------


func test_camera_follows_setting_has_a_row() -> void:
	assert_eq(UserSettings.DEFAULTS[UserSettings.CAMERA_FOLLOWS], true)
	var s := SettingsScreen.new()
	add_child_autofree(s)
	assert_not_null(s.find_child("CameraFollows", true, false))
