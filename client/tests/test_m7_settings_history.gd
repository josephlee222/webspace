extends GutTest
## v0.2 M7-D, settings, history and thumbnails (review D7-D10, M7, M8,
## M10, M11): one row rhythm in settings with titled groups, segments side
## by side when their text fits, settings as a right sheet over the world
## on a landscape phone, and history grouped by day.

var _dir := ""


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-m7d-%d" % Time.get_ticks_usec())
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


func test_segments_stay_in_one_row_when_their_text_fits() -> void:
	var holder := Control.new()
	add_child_autofree(holder)
	var seg := SegmentedControl.make(["Dark", "Light", "High contrast"])
	holder.add_child(seg)
	seg.size = Vector2(Ui.dp(360), seg.size.y)
	seg._fit()
	assert_false(seg.is_stacked(), "three short-ish options share one row on a phone")
	var long := seg.buttons[2]
	assert_gt(long.size_flags_stretch_ratio, seg.buttons[0].size_flags_stretch_ratio, "the longer one gets more room")
	seg.size = Vector2(Ui.dp(140), seg.size.y)
	seg._fit()
	assert_true(seg.is_stacked(), "stacked only when even that would cut the text")


func test_settings_groups_rows_under_titles() -> void:
	_host(Vector2i(1280, 800))
	var settings := Router.open(&"settings", {section = "display"}) as SettingsScreen
	await wait_process_frames(2)
	var box := settings.sections["Display"] as VBoxContainer
	var titles: Array[String] = []
	for t: Node in box.find_children("SectionTitle", "Label", true, false):
		titles.append((t as Label).text)
	assert_eq(titles, ["Appearance", "Chat", "Performance"] as Array[String])
	assert_eq(box.theme_type_variation, &"RoomyVBox", "GROUP_GAP between groups")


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


func test_history_groups_visits_by_day() -> void:
	var now := 1_800_000_000
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var midnight := now - (now + bias) % 86400  # today's local midnight
	assert_eq(Places.day_index(now - 60, now), 0, "a minute ago: today")
	assert_eq(Places.day_index(midnight + 1, now), 0)
	assert_eq(Places.day_index(midnight - 1, now), 1, "just before midnight: yesterday")
	assert_eq(Places.day_index(midnight - 86400 - 1, now), 2, "the day before: earlier")
	assert_eq(Places.day_index(now - 400 * 86400, now), 2)


func test_spaces_without_a_picture_keep_one_of_the_view() -> void:
	assert_true(ViewThumbnails.wants("https://a.example/x", {}), "no thumbnail of its own")
	assert_false(ViewThumbnails.wants("https://a.example/x", {thumbnail = "https://a.example/t.png"}), "it has one")
	assert_false(ViewThumbnails.wants("", {}), "a local file has no address to file it under")
	var big := Image.create(1280, 800, false, Image.FORMAT_RGB8)
	var fit := Places.fit_thumbnail(big)
	assert_eq(fit.get_size(), Places.THUMB_SIZE, "cropped to 16:9 and shrunk")
	var small := Places.fit_thumbnail(Image.create(160, 160, false, Image.FORMAT_RGB8))
	assert_eq(small.get_size(), Vector2i(160, 90), "never enlarged")


func test_the_view_is_saved_off_the_main_thread_into_places() -> void:
	Places.open(_dir.path_join("places.json"))
	var address := "https://a.example/space"
	Places.record_visit(address, "A space", "", true)
	var path := Places.thumbnail_path(address)
	assert_eq(String(Places.history(1)[0].thumbnail), path, "the entry keeps the view's picture")
	var img := Image.create(1280, 720, false, Image.FORMAT_RGB8)
	img.fill(Color.ORANGE)
	var saved := [""]
	Places.save_view(address, img, func(p: String) -> void: saved[0] = p)
	assert_eq(saved[0], "", "written on a worker, not at once")
	await wait_until(func() -> bool: return saved[0] != "", 5.0)
	assert_eq(saved[0], path)
	var back := Image.load_from_file(path)
	assert_eq(back.get_size(), Places.THUMB_SIZE)
	Places.clear_history()
	Places.flush()
	await wait_process_frames(2)
	assert_false(FileAccess.file_exists(path), "clearing history removes it")
	Places.open(ProjectSettings.globalize_path(Places.FILE))


func test_the_runtime_says_when_a_space_is_about_to_go() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	vp.disable_3d = true
	add_child_autofree(vp)
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--space=" + TestSamples.plaza_glb()])
	main.settings_path = _dir.path_join("settings.cfg")
	vp.add_child(main)
	await wait_until(func() -> bool: return main.runtime.state == SpaceRuntime.State.READY, 20.0)
	var seen := []
	main.runtime.leaving.connect(func(address: String, _m: Dictionary) -> void:
		seen.append([address, main.runtime.current_root != null]))
	var row: TabRow = main.tab_strip.row
	assert_eq(row.tab_lead(0), &"dot", "a tab leads with its space's colour")
	assert_eq(main.tabs.tab(0).color, Places.tint(TestSamples.plaza_glb()), "a steady tint without an accent")
	main.runtime.close()
	assert_eq(seen, [["", true]], "once, with the scene still there to picture")
	assert_not_null(main.nav.thumbnails, "the app keeps pictures of spaces")
	main.runtime.open_file(TestSamples.plaza_glb())
	await wait_process_frames(1)
	assert_eq(row.tab_lead(0), &"loading", "a spinner while it loads")
	await wait_until(func() -> bool: return main.runtime.state == SpaceRuntime.State.READY, 20.0)
	await wait_process_frames(1)
	assert_eq(row.tab_lead(0), &"dot")
	assert_eq(Tabs.space_color("https://a.example/x", {accent = "#ff0000"}), Color.RED, "the manifest accent wins")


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
