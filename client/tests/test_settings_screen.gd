extends GutTest
## Settings: rows in titled groups, a right sheet over the world on a phone
## held sideways, and avatars as a grid of portraits.

var _dir := ""


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-settings-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	Settings.open(_dir.path_join("settings.cfg"))
	Motion.reduce_motion = true


func after_each() -> void:
	Motion.reduce_motion = false
	AppState.in_space = false
	AppState.compact = false
	Router.reset()


func _host(size: Vector2i) -> Control:
	var vp := SubViewport.new()
	vp.size = size
	vp.disable_3d = true
	add_child_autofree(vp)
	var host := Control.new()
	host.size = Vector2(size)
	vp.add_child(host)
	Router.mount(host)
	return host


func test_settings_groups_rows_under_titles() -> void:
	_host(Vector2i(1280, 800))
	var settings := Router.open(&"settings", {section = "display"}) as SettingsScreen
	await wait_process_frames(2)
	var box := settings.sections["Display"] as VBoxContainer
	var titles: Array[String] = []
	for t: Node in box.find_children("SectionTitle", "Label", true, false):
		titles.append((t as Label).text)
	assert_eq(titles, ["Appearance", "Chat", "Performance"] as Array[String])
	assert_eq(box.theme_type_variation, &"VBox2xl", "one gap between groups")


func test_settings_from_a_space_on_a_landscape_phone_is_a_right_sheet() -> void:
	AppState.in_space = true
	AppState.compact = true
	var host := _host(Vector2i(860, 400))
	var settings := Router.open(&"settings", {}) as SettingsScreen
	await wait_process_frames(3)
	assert_true(settings.side, "a sheet beside the world")
	assert_almost_eq(settings.frame.size.x, Ui.dp(UiTokens.SIDE_SHEET), 1.0, "SIDE_SHEET wide")
	assert_almost_eq(settings.frame.get_global_rect().end.x, host.get_global_rect().end.x, 1.0, "on the right edge")
	assert_false(settings.two_pane, "drills in place")
	assert_eq(settings.close_button.icon_name, &"x", "the list level closes")
	settings.show_section("Display")
	assert_eq(settings.close_button.icon_name, &"chevron-left", "a section goes back")
	assert_true(Router.back())
	assert_true(Router.is_open(&"settings"), "Back returns to the list first")
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	settings._on_catcher_input(e)
	assert_false(Router.is_open(&"settings"), "a tap on the world closes it")
	Router.close(&"settings")
	AppState.in_space = false
	settings = Router.open(&"settings", {}) as SettingsScreen
	await wait_process_frames(2)
	assert_false(settings.side, "from the start page: the full page")
	assert_almost_eq(settings.frame.size.x, host.size.x, 1.0)


func test_avatars_are_a_grid_of_portraits() -> void:
	_host(Vector2i(1280, 800))
	var settings := Router.open(&"settings", {section = "you"}) as SettingsScreen
	await wait_process_frames(2)
	var grid := settings.rows[UserSettings.AVATAR] as TileGrid
	assert_not_null(grid, "Settings > You shows a TileGrid")
	assert_eq(grid.tiles().size(), AvatarCatalog.names().size())
	for t in grid.tiles():
		assert_not_null(t.picture.texture, "%s has a portrait (python tools/build.py portraits)" % t.id)
	assert_not_null(grid.add_button, "the Import tile (M9)")
	grid.choose(&"bo")
	assert_eq(Settings.get_value(UserSettings.AVATAR), "bo", "picking a tile saves it")
	assert_eq(grid.selected_id, &"bo")
