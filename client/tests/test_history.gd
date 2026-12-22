extends GutTest
## History: visits by day, and the picture a space keeps of its view.

var _dir := ""


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-history-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	Settings.open(_dir.path_join("settings.cfg"))
	Motion.reduce_motion = true


func after_each() -> void:
	Motion.reduce_motion = false
	AppState.in_space = false
	AppState.compact = false
	Router.reset()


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
