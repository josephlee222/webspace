extends GutTest
## Settings (plan M6.2): stored values, the screen, and applying them live.

var _path := ""


func before_each() -> void:
	_path = OS.get_cache_dir().path_join("webspace-gut-settings-%d.cfg" % Time.get_ticks_usec())


func after_each() -> void:
	DirAccess.remove_absolute(_path)
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func test_values_default_and_round_trip() -> void:
	for key: String in UserSettings.DEFAULTS:
		assert_eq(UserSettings.get_value(key, _path), UserSettings.DEFAULTS[key], "%s default" % key)
	assert_eq(UserSettings.set_value(UserSettings.LOOK_SPEED, 1.5, _path), OK)
	assert_eq(UserSettings.get_value(UserSettings.LOOK_SPEED, _path), 1.5)
	UserSettings.set_value(UserSettings.PORTAL_DELAY, 2, _path)
	assert_typeof(UserSettings.get_value(UserSettings.PORTAL_DELAY, _path), TYPE_FLOAT, "an int read as a float")
	UserSettings.set_value(UserSettings.INVERT_LOOK, "yes", _path)
	assert_eq(UserSettings.get_value(UserSettings.INVERT_LOOK, _path), false, "wrong type falls back")


func test_last_space_opens_only_when_chosen() -> void:
	var main_script: GDScript = load("res://shell/main.gd")
	UserSettings.set_value(UserSettings.LAST_SPACE, "https://example.com/plaza", _path)
	assert_eq(main_script.launch_space(_path), "", "start page by default")
	UserSettings.set_value(UserSettings.OPEN_AT_LAUNCH, "last", _path)
	assert_eq(main_script.launch_space(_path), "https://example.com/plaza")


func _screen(size: Vector2) -> SettingsScreen:
	var holder := Control.new()
	holder.size = size
	add_child_autofree(holder)
	var s := SettingsScreen.new()
	s.path = _path
	holder.add_child(s)
	return s


func test_phones_drill_into_sections_two_panes_when_wide() -> void:
	var s := _screen(Vector2(411, 891))
	s.open()
	assert_false(s.two_pane)
	assert_false(s.drilled)
	assert_true(s.nav_scroll.visible, "the list of sections")
	assert_false(s.body_scroll.visible)
	assert_eq(s.head_title.text, "Settings")
	var row := s.nav.get_node(^"NavDisplay") as ListRow
	assert_not_null(row)
	assert_true(row.trailing.get_node(^"Chevron").visible, "rows drill in")
	row.pressed.emit()
	assert_true(s.drilled)
	assert_eq(s.current, "Display")
	assert_false(s.nav_scroll.visible)
	assert_true(s.body_scroll.visible)
	assert_eq(s.head_title.text, "Display", "the header names the section")
	var shown := SettingsScreen.SECTIONS.filter(func(t: String) -> bool: return s.sections[t].visible)
	assert_eq(shown, ["Display"], "one section at a time")
	UiStack.close_top()
	assert_false(s.drilled, "Back returns to the list")
	assert_true(s.is_open(), "and keeps settings open")
	assert_eq(s.head_title.text, "Settings")
	s.open("storage")
	assert_true(s.drilled, "opening at a section goes straight to it")
	assert_eq(s.current, "Storage")
	s.get_parent().size = Vector2(1280, 720)
	await wait_process_frames(1)
	assert_true(s.two_pane)
	assert_true(s.nav_scroll.visible and s.body_scroll.visible)
	assert_true((s.nav.get_node(^"NavStorage") as ListRow).selected, "the open section is marked")
	assert_false((s.nav.get_node(^"NavDisplay") as ListRow).selected)
	assert_false((s.nav.get_node(^"NavDisplay") as ListRow).trailing.get_node(^"Chevron").visible)
	shown = SettingsScreen.SECTIONS.filter(func(t: String) -> bool: return s.sections[t].visible)
	assert_eq(shown, ["Storage"], "one section at a time")
	assert_true(s.is_open())
	s.close()
	assert_false(s.is_open() and not Motion.is_animating(s))


func test_clear_history_is_a_danger_row_with_a_confirm() -> void:
	var s := _screen(Vector2(1280, 720))
	s.open("storage")
	var clear := s.find_child("ClearHistory", true, false) as Button
	assert_eq(clear.theme_type_variation, &"FlatDangerButton")
	assert_true(s.history_row.is_ancestor_of(clear), "on the History row")
	clear.pressed.emit()
	assert_not_null(s.dialog)
	assert_true(s.dialog.is_open())
	s.dialog.dismiss()
	await wait_process_frames(1)


func test_rows_save_and_announce() -> void:
	var s := _screen(Vector2(1280, 720))
	watch_signals(s)
	(s.rows[UserSettings.INVERT_LOOK] as ToggleRow).on = true
	assert_signal_emitted_with_parameters(s, "changed", [UserSettings.INVERT_LOOK, true])
	assert_eq(UserSettings.get_value(UserSettings.INVERT_LOOK, _path), true, "saved at once")
	(s.rows[UserSettings.PORTAL_DELAY] as SliderRow).value = 0.0
	assert_eq((s.rows[UserSettings.PORTAL_DELAY] as SliderRow).value_label.text, "Instant")
	var g := s.rows[UserSettings.GRAPHICS] as SegmentedRow
	g.buttons[1].pressed.emit()
	assert_eq(UserSettings.get_value(UserSettings.GRAPHICS, _path), "low")
	var name_edit := s.rows[UserSettings.DISPLAY_NAME] as LineEdit
	name_edit.text = "  "
	name_edit.text_submitted.emit(name_edit.text)
	assert_eq(name_edit.text, "Guest", "an empty name goes back to the default")
	name_edit.text = "Joss"
	name_edit.text_submitted.emit(name_edit.text)
	assert_eq(UserSettings.get_value(UserSettings.DISPLAY_NAME, _path), "Joss")


func test_main_applies_settings() -> void:
	UserSettings.set_value(UserSettings.LOOK_SPEED, 2.0, _path)
	UserSettings.set_value(UserSettings.INVERT_LOOK, true, _path)
	UserSettings.set_value(UserSettings.PORTAL_DELAY, 0.0, _path)
	UserSettings.set_value(UserSettings.RENDER_SCALE, 0.7, _path)
	UserSettings.set_value(UserSettings.SEPARATE_IDENTITY, false, _path)
	UserSettings.set_value(UserSettings.DISPLAY_NAME, "Joss", _path)
	var main: Node = load("res://shell/main.tscn").instantiate()
	main.args_override = PackedStringArray(["--no-start-args"])
	main.settings_path = _path
	add_child_autofree(main)
	await wait_process_frames(1)
	assert_eq(main.avatar.input.look_scale, 2.0)
	assert_true(main.avatar.input.invert_y)
	assert_eq(main.shell.portal_card.delay, 0.0)
	assert_almost_eq(main.quality.max_scale(), 0.7, 0.001)
	assert_true(main.quality.render_scale <= 0.7 + 0.001, "render scale capped")
	assert_false(main.presence.identity.separate)
	assert_eq(main.presence.display_name, "Joss")
	main.settings.open("")
	(main.settings.rows[UserSettings.LOOK_SPEED] as SliderRow).value = 0.5
	assert_eq(main.avatar.input.look_scale, 0.5, "applies live")


func test_shared_identity_is_one_seed() -> void:
	var store := IdentityStore.new(_path + ".seeds")
	var a := store.seed_for("https://a.example/x")
	store.separate = false
	var s1 := store.seed_for("https://a.example/x")
	var s2 := store.seed_for("https://b.example/y")
	assert_eq(s1, s2, "one identity everywhere")
	assert_ne(s1, a)
	assert_eq(store.origins(), ["https://a.example"], "the shared seed is not a server")
	DirAccess.remove_absolute(_path + ".seeds")


func test_licences_match_third_party_md() -> void:
	var md := FileAccess.get_file_as_string(TestSamples.repo_root().path_join("THIRD_PARTY.md"))
	assert_ne(md, "", "THIRD_PARTY.md found")
	var shipped: Array = []
	for line in md.split("\n"):
		if not line.begins_with("| ") or line.begins_with("| What") or line.begins_with("| ---"):
			continue
		var cells := line.split("|")
		var what := cells[1].strip_edges()
		var used := cells[2].strip_edges()
		if "server" in used.to_lower() or "not shipped" in what.to_lower():
			continue
		shipped.append([what, used, cells[3].strip_edges()])
	assert_eq(Licences.LIST, shipped, "Settings > Licences lists what the app ships")
