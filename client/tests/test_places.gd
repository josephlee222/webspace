extends GutTest
## Places in the app (plan M6.1): visits, the star button, history sheet,
## thumbnails. The native store has its own Catch2 tests.

var _dir := ""


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-places-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	Places.open(_dir.path_join("places.json"))


func after_each() -> void:
	Snackbar.clear_all()
	Places.flush()
	Places.open(ProjectSettings.globalize_path(Places.FILE))
	_remove_dir(_dir)


func test_visits_are_remembered_across_a_restart() -> void:
	Places.record_visit("https://a.example/plaza#lobby", "Plaza")
	Places.record_visit("https://b.example/gallery", "Gallery")
	assert_eq(Places.history(10).size(), 2)
	assert_eq(Places.history(10)[0].title, "Gallery", "most recent first")
	assert_true(Places.flush())
	Places.open(_dir.path_join("places.json"))
	assert_eq(Places.load_result, "ok")
	assert_eq(Places.history(10).size(), 2)
	assert_eq(Places.history(10)[1].address, "https://a.example/plaza", "stored without the spawn")


func test_star_adds_and_removes_a_bookmark() -> void:
	var runtime := SpaceRuntime.new()
	runtime.cache_dir = _dir.path_join("cache")
	add_child_autofree(runtime)
	var shell := BrowserShell.new()
	shell.space.attach(runtime)
	add_child_autofree(shell)
	assert_true(shell.bar.star_button.disabled, "nothing to bookmark without a space")
	runtime.current_url = "https://a.example/plaza"
	runtime.current_manifest = {"title": "Plaza"}
	shell.show_address("https://a.example/plaza#fountain")
	assert_false(shell.bar.star_button.disabled)
	shell.bar.star_button.pressed.emit()
	assert_true(Places.is_bookmarked("https://a.example/plaza#fountain"), "the bookmark keeps the spawn")
	assert_eq(Places.bookmarks()[0].title, "Plaza")
	assert_eq(Snackbar.current().label.text, "Bookmark added", "a snackbar says so")
	var key := InputEventKey.new()
	key.keycode = KEY_D
	key.ctrl_pressed = true
	key.pressed = true
	shell._unhandled_key_input(key)
	assert_false(Places.is_bookmarked("https://a.example/plaza#fountain"), "Ctrl+D removes it again")


func test_history_screen_searches_and_deletes() -> void:
	for i in 5:
		Places.record_visit("https://s%d.example/space" % i, "Space %d" % i)
	Places.record_visit("https://park.example/x", "Sunny park")
	var screen := HistoryScreen.new()
	add_child_autofree(screen)
	screen.open()
	assert_eq(_live_rows(screen).size(), 6)
	assert_not_null(screen.list.header_for("Today"), "grouped by day")
	screen.search.text = "sunny"
	screen.search.edit.text_changed.emit("sunny")
	screen.model.flush()
	var rows := _live_rows(screen)
	assert_eq(rows.size(), 1, "search narrows the list")
	watch_signals(screen.model)
	var row := rows[0] as ListRow
	assert_eq(row.title, "Sunny park")
	row.pressed.emit()
	assert_signal_emitted_with_parameters(screen.model, "open_requested", ["https://park.example/x"])
	screen.open()
	screen.search.edit.text_changed.emit("sunny")
	screen.model.flush()
	(_live_rows(screen)[0].trailing.get_node("Remove") as Button).pressed.emit()
	assert_eq(Places.history(10).size(), 5, "x removes one entry")
	screen.clear_button.pressed.emit()
	assert_eq(Places.history(10).size(), 5, "clear all asks first")
	assert_eq(UiStack.top(), screen.dialog, "the question is on top")
	screen.dialog.dismiss()
	assert_eq(Places.history(10).size(), 5, "Back keeps the history")
	screen.clear_button.pressed.emit()
	screen.dialog.choose(&"ok")
	assert_eq(Places.history(10).size(), 0, "clear all")


## A thousand visits from a fake places service: the first page of rows
## is built at once, the rest as the list scrolls, and deleting one keeps
## every other row.
func test_history_builds_long_lists_a_page_at_a_time() -> void:
	var fake := FakePlaces.new()
	for i in 1000:
		fake.visits.append({address = "https://s%d.example/" % i, title = "Space %d" % i, last_visit = 0})
	Services.provide(Services.PLACES, fake)
	var screen := HistoryScreen.new()
	add_child_autofree(screen)
	var started := Time.get_ticks_usec()
	screen.open()
	var took_ms := (Time.get_ticks_usec() - started) / 1000.0
	assert_eq(screen.list.item_count(), HistoryModel.LIMIT, "at most LIMIT listed")
	assert_eq(screen.list.built_count(), ListView.PAGE, "one page built")
	assert_lt(took_ms, 1000.0, "opens quickly")
	var second: Control = screen.list.row_for("https://s1.example/")
	screen.list.grow()
	assert_eq(screen.list.built_count(), ListView.PAGE * 2, "the next page on scroll")
	screen.model.remove("https://s0.example/")
	screen.model.flush()
	assert_eq(screen.list.row_for("https://s1.example/"), second, "other rows are kept")
	assert_null(screen.list.row_for("https://s0.example/"), "the removed row is gone")
	Services.restore(Services.PLACES)


func _live_rows(screen: HistoryScreen) -> Array:
	return screen.list.rows.get_children().filter(func(n: Node) -> bool: return n is ListRow and not n.is_queued_for_deletion())


## Enough of Places for history.
class FakePlaces:
	extends RefCounted
	signal changed
	var visits: Array = []

	func history(limit := 500) -> Array:
		return visits.slice(0, limit)

	func search_history(query: String, limit := 200) -> Array:
		return visits.filter(func(e: Dictionary) -> bool: return query in e.title).slice(0, limit)

	func remove_history(address: String) -> void:
		visits = visits.filter(func(e: Dictionary) -> bool: return e.address != address)
		changed.emit()

	func clear_history() -> void:
		visits.clear()
		changed.emit()


func test_thumbnails_are_copied_and_shrunk_off_the_main_thread() -> void:
	var src := _dir.path_join("thumb.png")
	var img := Image.create_empty(1280, 720, false, Image.FORMAT_RGB8)
	img.fill(Color(0.2, 0.4, 0.8))
	img.save_png(src)
	Places.record_visit("https://a.example/plaza", "Plaza", src)
	var dest: String = Places.history(1)[0].thumbnail
	assert_eq(dest, Places.thumbnail_path("https://a.example/plaza"))
	var waited := 0
	while not FileAccess.file_exists(dest) and waited < 200:
		await wait_process_frames(1)
		waited += 1
	assert_true(FileAccess.file_exists(dest), "copied into places")
	var got: Array = []
	Places.load_thumbnail(dest, func(tex: Texture2D) -> void: got.append(tex))
	while got.is_empty() and waited < 400:
		await wait_process_frames(1)
		waited += 1
	assert_not_null(got[0] if not got.is_empty() else null)
	if not got.is_empty() and got[0]:
		assert_true(got[0].get_width() <= 320 and got[0].get_height() <= 180, "at most 320x180")
	Places.remove_history("https://a.example/plaza")
	assert_false(FileAccess.file_exists(dest), "removing the entry deletes its thumbnail")


func test_relative_times() -> void:
	var now := 1_800_000_000
	assert_eq(Places.when(now - 10, now), "Just now")
	assert_eq(Places.when(now - 300, now), "5 min ago")
	assert_eq(Places.when(now - 86400 * 30, now).length() <= 6, true, "an old visit shows a date")
	assert_eq(Places.host_of("https://webspace.cat2.link/plaza#x"), "webspace.cat2.link")
	assert_eq(Places.host_of("192.168.1.20:8080/plaza"), "192.168.1.20:8080")


func _remove_dir(path: String) -> void:
	for d in DirAccess.get_directories_at(path):
		_remove_dir(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)
