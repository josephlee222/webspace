extends GutTest
## Desktop shell, window and links (plans M6.13, M6.14): the menu, shortcuts,
## key remapping, single instance and the saved window.

var _path := ""
var _mode: InputMode.Kind = InputMode.Kind.MOUSE


func before_each() -> void:
	_path = OS.get_cache_dir().path_join("webspace-gut-desktop-%d.cfg" % Time.get_ticks_usec())
	# A mouse and keyboard, whatever an earlier script's touches left behind
	# (Settings shows the key list only then).
	_mode = InputMode.current
	InputMode.current = InputMode.Kind.MOUSE


func after_each() -> void:
	InputMode.current = _mode
	InputRemap.reset(_path)  # the InputMap is global: leave the defaults
	DirAccess.remove_absolute(_path)
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func _main() -> Node:
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--space=" + TestSamples.plaza_glb()])
	main.settings_path = _path
	add_child_autofree(main)
	return main


func _menu_key() -> InputEventAction:
	var e := InputEventAction.new()
	e.action = InputActions.MENU
	e.pressed = true
	return e


## v0.2 M7.12: like pointer lock in a browser, the first Esc only frees a
## captured mouse; the next one opens the menu, and Esc closes it again.
func test_esc_frees_the_mouse_first_then_opens_the_menu() -> void:
	var main := _main()
	await wait_until(func() -> bool: return main.runtime.state == SpaceRuntime.State.READY, 10.0)
	main.mouse_look.capture()
	assert_true(main.mouse_look.captured, "a click in a ready space captures the mouse")
	Input.parse_input_event(_menu_key())
	Input.flush_buffered_events()
	await wait_process_frames(1)
	assert_false(main.mouse_look.captured, "the first Esc gives the pointer back")
	assert_false(Router.is_open(&"menu"), "and only that")
	Input.parse_input_event(_menu_key())
	Input.flush_buffered_events()
	await wait_process_frames(1)
	assert_true(Router.is_open(&"menu"), "the second Esc opens the menu")
	assert_not_null(main.menu.button(&"home"), "space items shown in a space")
	assert_false(main.mouse_look.captured, "the menu never captures again by itself")
	Input.parse_input_event(_menu_key())
	Input.flush_buffered_events()
	await wait_process_frames(1)
	assert_false(Router.is_open(&"menu"), "Esc closes it")


func test_menu_does_not_capture_over_screens() -> void:
	var main := _main()
	await wait_until(func() -> bool: return main.runtime.state == SpaceRuntime.State.READY, 10.0)
	main.show_settings("")
	main.mouse_look.capture()
	assert_false(main.mouse_look.captured, "no capture while settings are open")


func test_every_menu_item_has_a_working_shortcut() -> void:
	var holder := Control.new()
	holder.size = Vector2(1280, 720)
	add_child_autofree(holder)
	var menu := MenuScreen.new()
	holder.add_child(menu)
	menu.open({in_space = true, touch = false})
	watch_signals(menu.model)
	for item: Dictionary in (menu.model as MenuModel).items():
		if item.has("separator"):
			continue
		var id: StringName = item.id
		assert_true(Commands.LIST.has(id), "%s is a command" % id)
		assert_eq(Commands.match_event(Commands.event(id)), id, "%s shortcut matches it" % id)
		var shortcut := menu.button(id).get_node(^"Shortcut") as KeyCap
		assert_eq(shortcut.keys, KeyCap.split(Commands.shortcut_text(id)), "%s shows its shortcut" % id)
	var picked: StringName = (menu.model as MenuModel).items()[0].id
	menu.pick(picked)
	assert_signal_emitted_with_parameters(menu.model, "command", [picked])
	var ids := {}
	for id: StringName in Commands.LIST:
		if Commands.shortcut_text(id) == "":
			continue
		var key := Commands.event(id).as_text()
		assert_false(ids.has(key), "%s and %s share %s" % [id, ids.get(key), key])
		ids[key] = id


func test_shortcuts_run_in_the_app() -> void:
	var main := _main()
	await wait_until(func() -> bool: return main.runtime.state == SpaceRuntime.State.READY, 10.0)
	var tabs_before: int = main.tabs.count()
	main.commands._unhandled_key_input(Commands.event(&"new_tab"))
	assert_eq(main.tabs.count(), tabs_before + 1, "Ctrl+T opens a tab")
	main.commands._unhandled_key_input(Commands.event(&"close_tab"))
	assert_eq(main.tabs.count(), tabs_before, "Ctrl+W closes it")
	main.commands._unhandled_key_input(Commands.event(&"settings"))
	assert_true(main.settings.is_open(), "Ctrl+, opens settings")


func test_remapped_key_survives_a_restart() -> void:
	InputActions.ensure_registered()
	var j := InputEventKey.new()
	j.physical_keycode = KEY_J
	j.pressed = true
	assert_eq(InputRemap.bind(InputActions.JUMP, j, _path), OK)
	var pad_before := InputRemap.binding(InputActions.JUMP, InputRemap.Slot.PAD)
	# A restart: the defaults, then the saved bindings over them.
	for action: StringName in InputActions.defaults():
		InputMap.action_erase_events(action)
		for e: InputEvent in InputActions.defaults()[action]:
			InputMap.action_add_event(action, e)
	assert_ne((InputRemap.binding(InputActions.JUMP, InputRemap.Slot.KEYS) as InputEventKey).physical_keycode, KEY_J)
	InputRemap.load_saved(_path)
	var keys := InputRemap.binding(InputActions.JUMP, InputRemap.Slot.KEYS) as InputEventKey
	assert_eq(keys.physical_keycode, KEY_J, "J jumps after the restart")
	var pad := InputRemap.binding(InputActions.JUMP, InputRemap.Slot.PAD)
	assert_true(pad != null and pad.is_match(pad_before), "the controller button is kept")
	var cfg := ConfigFile.new()
	cfg.load(_path)
	assert_false(cfg.has_section("input"), "never the engine's own input section")


func test_remap_list_listens_and_cancels() -> void:
	InputActions.ensure_registered()
	var list := RemapList.new(_path)
	add_child_autofree(list)
	var b := list.button(InputActions.CHAT, InputRemap.Slot.KEYS)
	b.pressed.emit()
	assert_eq(b.text, RemapList.LISTEN_TEXT)
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_Y
	pad.pressed = true
	list._input(pad)
	assert_eq(list.listening, b, "a pad button doesn't fill the keyboard slot")
	var k := InputEventKey.new()
	k.physical_keycode = KEY_K
	k.keycode = KEY_K
	k.pressed = true
	list._input(k)
	assert_null(list.listening)
	assert_eq(b.text, InputRemap.describe(k))
	assert_eq((InputRemap.binding(InputActions.CHAT, InputRemap.Slot.KEYS) as InputEventKey).physical_keycode, KEY_K)
	b.pressed.emit()
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	list._input(esc)
	assert_null(list.listening, "Esc cancels")
	assert_eq((InputRemap.binding(InputActions.CHAT, InputRemap.Slot.KEYS) as InputEventKey).physical_keycode, KEY_K,
		"and keeps the key")
	list.reset_all()
	assert_ne((InputRemap.binding(InputActions.CHAT, InputRemap.Slot.KEYS) as InputEventKey).physical_keycode, KEY_K,
		"reset brings the default back")


func _fits(c: Control, area: Rect2, what: String) -> void:
	var r := c.get_global_rect()
	assert_true(area.grow(1.0).encloses(r), "%s %s inside %s" % [what, r, area])


## Desktop windows in dp: 1280x720 at 100%, 1920x1080 at 100%, and a 4K
## screen at 200% (also 1920x1080 dp), with UI size 1.0 and 1.5.
func test_desktop_layouts_fit() -> void:
	for ui_size: float in [1.0, 1.5]:
		Ui.set_ui_scale(ui_size)
		for dp: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
			var holder := Control.new()
			holder.size = dp
			add_child_autofree(holder)
			var menu := MenuScreen.new()
			holder.add_child(menu)
			menu.open({in_space = true})
			Motion.finish_now(menu)
			Settings.open(_path)
			var settings := SettingsScreen.new()
			holder.add_child(settings)
			settings.open({section = "controls"})
			Motion.finish_now(settings)
			await wait_process_frames(2)
			var area := Rect2(Vector2.ZERO, dp)
			_fits(menu.menu.panel, area, "menu at %s x%.1f" % [dp, ui_size])
			assert_true(settings.two_pane, "two panes at %s" % dp)
			var remap: RemapList = settings.remap
			assert_true(remap.is_visible_in_tree(), "key list shown")
			assert_lte(remap.get_global_rect().end.x, dp.x + 1.0, "key list fits across at %s x%.1f" % [dp, ui_size])
			holder.queue_free()
	Ui.set_ui_scale(1.0)


func test_single_instance_hands_links_to_the_running_app() -> void:
	var lock := OS.get_cache_dir().path_join("webspace-gut-instance-%d.cfg" % Time.get_ticks_usec())
	var first := SingleInstance.new()
	first.lock_path = lock
	add_child_autofree(first)
	assert_true(first.become_primary())
	watch_signals(first)
	# Same process, so pretend the lock file is another app's.
	var cfg := ConfigFile.new()
	cfg.load(lock)
	cfg.set_value("instance", "pid", 0)
	cfg.save(lock)
	var second := SingleInstance.new()
	second.lock_path = lock
	assert_true(second.hand_off("webspace://example.com/plaza"), "the running app takes the link")
	await wait_for_signal(first.link_received, 2.0)
	assert_signal_emitted_with_parameters(first, "link_received", ["webspace://example.com/plaza"])
	cfg.set_value("instance", "token", "not-the-token")
	cfg.save(lock)
	assert_false(second.hand_off("webspace://evil.example/x", 500), "a wrong token is refused")
	cfg.set_value("instance", "pid", OS.get_process_id())
	cfg.save(lock)
	assert_false(second.hand_off("webspace://example.com/plaza"), "never hands off to itself")
	second.free()
	first.stop()
	cfg.set_value("instance", "pid", 0)
	cfg.set_value("instance", "port", 1)  # nothing listens
	cfg.save(lock)
	var third := SingleInstance.new()
	third.lock_path = lock
	assert_false(third.hand_off("webspace://example.com/plaza", 500), "no app running: this one starts")
	third.free()
	DirAccess.remove_absolute(lock)


func test_window_state_round_trip() -> void:
	var state := {"size": Vector2i(1500, 900), "position": Vector2i(40, 60), "maximized": true, "fullscreen": false}
	assert_eq(WindowState.write(state, _path), OK)
	assert_eq(WindowState.read(_path), state)
	var cfg := ConfigFile.new()
	cfg.load(_path)
	assert_false(cfg.has_section("window"), "never the engine's display/window settings")


func test_window_fits_on_the_screens_there_are() -> void:
	var screens: Array[Rect2i] = [Rect2i(0, 0, 1920, 1040), Rect2i(1920, 0, 2560, 1400)]
	assert_eq(WindowState.fit_on_screens(Rect2i(2000, 100, 1280, 720), screens), Rect2i(2000, 100, 1280, 720),
		"left alone on the second monitor")
	var one: Array[Rect2i] = [screens[0]]
	assert_eq(WindowState.fit_on_screens(Rect2i(2000, 100, 1280, 720), one), Rect2i(320, 160, 1280, 720),
		"monitor unplugged: centred on the one left")
	assert_eq(WindowState.fit_on_screens(Rect2i(1800, 900, 1280, 720), one), Rect2i(640, 320, 1280, 720),
		"hanging off the edge: pulled in")
	assert_eq(WindowState.fit_on_screens(Rect2i(0, 0, 3000, 2000), one), Rect2i(0, 0, 1920, 1040), "shrunk to fit")
