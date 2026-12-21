extends GutTest
## v0.3 M13-D: sound buses and Settings > Sound (Sfx), interface sounds,
## and emotes (clips, anim codes, the emote wheel and its action).

var _volumes := {}


func before_each() -> void:
	for bus: StringName in [Sfx.MASTER, Sfx.SPACE, Sfx.INTERFACE]:
		_volumes[bus] = Sfx.volume(bus)


func after_each() -> void:
	for bus: StringName in _volumes:
		Sfx.set_volume(bus, _volumes[bus])
	Sfx.set_in_background(false)
	Sfx.mute_in_background = true


func _bus(name: StringName) -> int:
	return AudioServer.get_bus_index(name)


func test_space_and_interface_buses_send_to_master() -> void:
	for bus: StringName in [Sfx.SPACE, Sfx.INTERFACE]:
		assert_gt(_bus(bus), 0, "%s exists" % bus)
		assert_eq(AudioServer.get_bus_send(_bus(bus)), Sfx.MASTER)
	Sfx.ensure_buses()
	assert_eq(AudioServer.bus_count, 3, "adding them twice makes no more")


func test_volume_zero_mutes_and_background_silences_master() -> void:
	Sfx.set_volume(Sfx.SPACE, 0.5)
	assert_almost_eq(AudioServer.get_bus_volume_linear(_bus(Sfx.SPACE)), 0.5, 0.001)
	assert_false(AudioServer.is_bus_mute(_bus(Sfx.SPACE)))
	Sfx.set_volume(Sfx.SPACE, 0.0)
	assert_true(AudioServer.is_bus_mute(_bus(Sfx.SPACE)), "0 is silent")
	Sfx.set_volume(Sfx.MASTER, 1.0)
	Sfx.set_in_background(true)
	assert_true(AudioServer.is_bus_mute(_bus(Sfx.MASTER)), "muted in the background")
	Sfx.mute_in_background = false
	assert_false(AudioServer.is_bus_mute(_bus(Sfx.MASTER)), "unless the setting is off")
	Sfx.mute_in_background = true
	Sfx.set_in_background(false)
	assert_false(AudioServer.is_bus_mute(_bus(Sfx.MASTER)), "and back on return")


func test_one_interface_sound_per_frame_and_none_when_off() -> void:
	Sfx.set_volume(Sfx.INTERFACE, 0.5)
	Sfx.play(&"tap")
	Sfx.play(&"open")
	Sfx.play(&"tap")
	assert_eq(Sfx.pending(), &"open", "the button that opened a sheet plays open, not a tap")
	await wait_process_frames(2)
	assert_eq(Sfx.pending(), &"", "played")
	Sfx.set_volume(Sfx.INTERFACE, 0.0)
	Sfx.play(&"success")
	assert_eq(Sfx.pending(), &"", "off: nothing plays")
	for kind: StringName in Sfx.KINDS:
		var w := Sfx.stream(kind)
		assert_gt(w.get_length(), 0.02, "%s is a short tone" % kind)
		assert_lt(w.get_length(), 0.3)


func test_buttons_tap_and_overlays_open() -> void:
	Sfx.set_volume(Sfx.INTERFACE, 1.0)
	var b := B.button("Go", &"filled", Callable())
	add_child_autofree(b)
	b.pressed.emit()
	assert_eq(Sfx.pending(), &"tap", "every button taps")
	await wait_process_frames(2)
	var d := Dialog.make("Hello")
	d.open()
	assert_eq(Sfx.pending(), &"open", "an overlay opening plays open")
	d.close()
	await wait_seconds(0.4)
	assert_false(is_instance_valid(d) and d.visible)


func test_space_sounds_go_through_the_space_bus() -> void:
	var sounds := LogicSounds.new()
	add_child_autofree(sounds)
	for p in sounds.get_children():
		assert_eq((p as AudioStreamPlayer).bus, Sfx.SPACE)


func test_settings_have_a_sound_section_with_interface_sounds_off() -> void:
	var titles := SettingsSchema.SECTIONS.map(func(s: Dictionary) -> String: return s.title)
	assert_has(titles, "Sound")
	assert_eq(UserSettings.DEFAULTS[UserSettings.SOUND_INTERFACE], 0.0, "off by default")
	assert_eq(UserSettings.DEFAULTS[UserSettings.SOUND_MASTER], 1.0)
	assert_eq(UserSettings.DEFAULTS[UserSettings.MUTE_IN_BACKGROUND], true)


func _avatar() -> AvatarController:
	var a := AvatarController.new()
	add_child_autofree(a)
	a.set_physics_process(false)  # no floor here: it would fall out of the gesture
	assert_eq(a.set_model(AvatarCatalog.scene("ada")), OK)
	return a


func test_built_in_avatars_clap_and_cheer() -> void:
	var a := _avatar()
	await wait_process_frames(2)
	for g: StringName in AvatarAnimator.GESTURES:
		a.animator.play_gesture(g)
		await wait_seconds(0.3)
		assert_eq(a.animator.current_node(), g, "%s plays" % g)
		assert_eq(RemoteAvatar.GESTURE_OF_ANIM[PresenceSync.anim_code(a)], g, "and goes out as its anim code")
	a.animator.play_gesture(&"dance")
	await wait_seconds(0.3)
	assert_eq(a.animator.current_node(), &"cheer", "unknown gestures are ignored")


func test_emote_ids_and_anim_codes_match_old_apps() -> void:
	assert_eq(RemoteAvatar.ANIM_SIT, 6, "v0.2 codes kept")
	assert_eq(RemoteAvatar.ANIM_WAVE, 7)
	assert_eq(RemoteAvatar.GESTURE_OF_EMOTE[1], &"wave", "v0.2 emote ids kept")
	assert_eq(RemoteAvatar.GESTURE_OF_EMOTE[2], &"sit")


func test_ring_directions() -> void:
	assert_eq(RadialMenu.index_towards(Vector2.UP, 4), 0, "first at the top")
	assert_eq(RadialMenu.index_towards(Vector2.RIGHT, 4), 1, "then clockwise")
	assert_eq(RadialMenu.index_towards(Vector2.DOWN, 4), 2)
	assert_eq(RadialMenu.index_towards(Vector2.LEFT, 4), 3)
	assert_eq(RadialMenu.index_towards(Vector2(1, -0.2), 4), 1, "nearest direction wins")
	assert_almost_eq(RadialMenu.offset_of(1, 4, 10.0).x, 10.0, 0.001)


func _ring() -> RadialMenu:
	var host := Control.new()
	host.size = Vector2(800, 600)
	add_child_autofree(host)
	var ring := RadialMenu.make(AppEmotes.EMOTES)
	host.add_child(ring)  # fills the host
	return ring


func test_holding_and_sliding_picks_the_emote_under_the_finger() -> void:
	var ring := _ring()
	watch_signals(ring)
	ring.open_at(Vector2(400, 300))
	await wait_process_frames(1)
	assert_false(ring.release(), "letting go in the middle keeps it open")
	assert_true(ring.is_open())
	ring.point_at(ring.get_global_rect().position + ring.center + Vector2(Ui.dp(80), 0))
	assert_eq(ring.highlighted, 1, "right is the second emote")
	assert_true(ring.release())
	assert_signal_emitted_with_parameters(ring, "picked", [1])
	assert_false(ring.is_open())


func test_ring_stays_on_screen_and_keys_reach_every_item() -> void:
	var ring := _ring()
	ring.open_at(Vector2(790, 590))
	await wait_process_frames(1)
	for b in ring.buttons:
		var r := b.get_global_rect()
		assert_true(ring.get_global_rect().encloses(r), "%s is on screen" % b.name)
	var top := ring.buttons[1].get_node(ring.buttons[1].focus_neighbor_top)
	assert_eq(top, ring.buttons[0], "Up goes to the top item from anywhere")
	var left := ring.buttons[0].get_node(ring.buttons[0].focus_neighbor_left)
	assert_eq(left, ring.buttons[3])
	ring.close()


func _app() -> Node:
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--no-start-args"])
	add_child_autofree(main)
	await wait_process_frames(2)
	main.nav.show_start(false)
	main.hud_controller.update_touch()
	await wait_process_frames(2)
	return main


func _action(down: bool) -> void:
	var e := InputEventAction.new()
	e.action = InputActions.EMOTE
	e.pressed = down
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func test_emote_action_taps_wave_and_holds_open_the_wheel() -> void:
	var main := await _app()
	var emotes: AppEmotes = main.hud_controller.emotes
	assert_true(emotes.button.is_visible_in_tree(), "the Emotes disc shows in a space")
	assert_eq(emotes.button.action, InputActions.EMOTE)
	var played := []
	emotes.wheel.picked.connect(func(i: int) -> void: played.append(AppEmotes.EMOTES[i].gesture))
	_action(true)
	await wait_process_frames(2)
	_action(false)
	await wait_process_frames(2)
	assert_false(emotes.wheel.is_open(), "a tap doesn't open the wheel")
	if main.avatar.animator:
		assert_eq(emotes.last_played, &"wave", "a tap waves")
	_action(true)
	await wait_seconds(AppEmotes.HOLD_S + 0.15)
	assert_true(emotes.wheel.is_open(), "holding opens the wheel")
	assert_eq(UiStack.top(), emotes.wheel, "on top, so Back closes it")
	_action(false)
	await wait_process_frames(2)
	assert_true(emotes.wheel.is_open(), "a key hold leaves it open to pick with keys")
	emotes.wheel.buttons[3].pressed.emit()
	assert_eq(played, [&"cheer"])
	main.nav.show_start(true)
	main.hud_controller.update_touch()
	assert_false(emotes.button.visible, "not on the start page")
