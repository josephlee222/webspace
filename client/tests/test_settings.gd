extends GutTest
## Settings: stored values, the screen, and applying them live.

var _path := ""


func before_each() -> void:
	_path = OS.get_cache_dir().path_join("webspace-gut-settings-%d.cfg" % Time.get_ticks_usec())


func after_each() -> void:
	Router.reset()
	Settings.open(UserSettings.PATH)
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
	var main_script: GDScript = AppNavigation
	UserSettings.set_value(UserSettings.LAST_SPACE, "https://example.com/plaza", _path)
	assert_eq(main_script.launch_space(_path), "", "start page by default")
	UserSettings.set_value(UserSettings.OPEN_AT_LAUNCH, "last", _path)
	assert_eq(main_script.launch_space(_path), "https://example.com/plaza")


func _screen(size: Vector2) -> SettingsScreen:
	var holder := Control.new()
	holder.size = size
	add_child_autofree(holder)
	Settings.open(_path)
	Router.mount(holder)
	var s := Router.screen(&"settings") as SettingsScreen
	s.ensure_built()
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
	Motion.finish_now(s.nav_scroll)  # the list slides out under the section
	assert_false(s.nav_scroll.visible)
	assert_true(s.body_scroll.visible)
	assert_eq(s.head_title.text, "Display", "the header names the section")
	var shown := SettingsScreen.SECTIONS.filter(func(t: String) -> bool: return s.sections[t].visible)
	assert_eq(shown, ["Display"], "one section at a time")
	UiStack.close_top()
	assert_false(s.drilled, "Back returns to the list")
	assert_true(s.is_open(), "and keeps settings open")
	assert_eq(s.head_title.text, "Settings")
	s.open({section = "storage"})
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
	s.open({section = "storage"})
	var clear := s.find_child("ClearHistory", true, false) as Button
	assert_eq(clear.theme_type_variation, &"PlainDangerButton")
	assert_true(s.history_row.is_ancestor_of(clear), "on the History row")
	clear.pressed.emit()
	assert_not_null(s.dialog)
	assert_true(s.dialog.is_open())
	s.dialog.dismiss()
	await wait_process_frames(1)


func test_rows_save_and_announce() -> void:
	var s := _screen(Vector2(1280, 720))
	watch_signals(Settings)
	(s.rows[UserSettings.INVERT_LOOK] as ToggleRow).on = true
	assert_signal_emitted_with_parameters(Settings, "changed", [UserSettings.INVERT_LOOK, true])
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
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--no-start-args"])
	main.settings_path = _path
	add_child_autofree(main)
	await wait_process_frames(1)
	assert_eq(main.avatar.input.look_scale, 2.0)
	assert_true(main.avatar.input.invert_y)
	assert_eq(main.shell.portal_card.model.delay, 0.0)
	assert_almost_eq(main.quality.max_scale(), 0.7, 0.001)
	assert_true(main.quality.render_scale <= 0.7 + 0.001, "render scale capped")
	assert_false(main.presence.identity.separate)
	assert_eq(main.presence.display_name, "Joss")
	main.show_settings("")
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


## Every setting the app applies live has a handler once the app is up
## (Settings.on next to the code that uses it), and every row is a schema
## entry with a default.
func test_every_live_setting_has_a_handler() -> void:
	# gdlint:ignore = duplicated-load
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--no-start-args"])
	main.settings_path = _path
	add_child_autofree(main)
	await wait_process_frames(1)
	for key: String in SettingsSchema.live_keys():
		assert_true(Settings.has_handler(key), "%s: add Settings.on(...) where it is used" % key)
	for e: Dictionary in SettingsSchema.ENTRIES:
		if e.kind != SettingsSchema.Kind.CUSTOM:
			assert_true(UserSettings.DEFAULTS.has(e.key), "%s has a default" % e.key)
			if e.kind != SettingsSchema.Kind.STORED:
				assert_true(e.section in SettingsSchema.section_titles(), "%s is in a section" % e.key)
		else:
			assert_true(SettingCustomRows.has(e.custom), "%s builder" % e.custom)


func test_handlers_run_at_once_on_change_and_go_with_their_owner() -> void:
	Settings.open(_path)
	var a := Listener.new()
	add_child(a)
	assert_eq(a.seen, [1.0], "runs at once with the current value")
	Settings.set_value(UserSettings.LOOK_SPEED, 1.5)
	assert_eq(a.seen, [1.0, 1.5], "and on every change")
	assert_eq(UserSettings.get_value(UserSettings.LOOK_SPEED, _path), 1.5, "saved")
	a.free()
	Settings.set_value(UserSettings.LOOK_SPEED, 0.5)  # no call on the freed listener


## A lambda that uses nothing of its object belongs to none, so it stayed for
## good: each app a test started made every later start slower.
func test_a_handler_that_uses_nothing_of_its_owner_goes_too() -> void:
	Settings.open(_path)
	var calls := [0]
	var a := Node.new()
	Settings.on(a, UserSettings.LOOK_SPEED, func(_v: Variant) -> void: calls[0] += 1)
	assert_eq(calls[0], 1)
	a.free()
	Settings.set_value(UserSettings.LOOK_SPEED, 0.5)
	assert_eq(calls[0], 1, "not called once its owner is gone")


func test_a_closed_app_leaves_no_handlers() -> void:
	Settings.open(_path)
	var before := Motion.reduce_motion_changed.get_connections().size()
	# gdlint:ignore = duplicated-load
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--no-start-args"])
	main.settings_path = _path
	add_child(main)
	await wait_process_frames(1)
	assert_true(Settings.has_handler(UserSettings.THEME))
	main.free()
	for key: String in SettingsSchema.live_keys():
		if key not in [UserSettings.CRASH_REPORTS, UserSettings.CRASH_SERVER]:  # an autoload has these
			assert_false(Settings.has_handler(key), "%s: its handler went with the app" % key)
	assert_eq(Motion.reduce_motion_changed.get_connections().size(), before)


## Listens to Look speed while it lives.
class Listener:
	extends Node
	var seen := []

	func _ready() -> void:
		Settings.on(self, UserSettings.LOOK_SPEED, func(v: Variant) -> void: seen.append(v))
