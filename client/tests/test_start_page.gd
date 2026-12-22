extends GutTest
## Start page.

const TinyHttpServer := preload("res://tests/helpers/tiny_http_server.gd")

var _dir := ""
var _server: TinyHttpServer


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-start-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	Places.open(_dir.path_join("places.json"))
	_server = TinyHttpServer.new()
	assert_true(_server.start())
	_server.add_space("/plaza", "Plaza", FileAccess.get_file_as_bytes(TestSamples.plaza_glb()), "lobby")


func after_each() -> void:
	Snackbar.clear_all()
	_server.stop()
	Places.flush()
	Places.open(ProjectSettings.globalize_path(Places.FILE))
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func _main(args := PackedStringArray()) -> Node:
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = args if not args.is_empty() else PackedStringArray(["--no-start-args"])
	add_child_autofree(main)
	return main


func test_launch_with_no_address_shows_the_start_page_and_no_space() -> void:
	var main := _main()
	await wait_process_frames(2)
	assert_true(main.start_page.visible, "start page at launch")
	assert_null(main.runtime.current_root, "no space loaded")
	assert_eq(main.runtime.state, SpaceRuntime.State.IDLE)
	assert_true(get_viewport().disable_3d, "no 3D world while it shows")
	assert_true(OS.low_processor_usage_mode)
	assert_eq(main.avatar.process_mode, Node.PROCESS_MODE_DISABLED, "avatar off")
	assert_false(main.touch.visible, "touch stick off")
	assert_true(main.start_page.recent_empty.visible, "empty history says how it fills")


func test_a_link_skips_the_start_page() -> void:
	var main := _main(PackedStringArray(["--url=" + _server.url("/plaza")]))
	await wait_process_frames(1)
	assert_false(main.start_page.visible and main.start_page.modulate.a > 0.99, "no start page")
	assert_false(get_viewport().disable_3d)
	assert_ne(main.runtime.state, SpaceRuntime.State.IDLE, "the space is opening")


func test_tapping_a_recent_card_opens_that_space() -> void:
	Places.record_visit(_server.url("/plaza"), "Plaza")
	var main := _main()
	await wait_process_frames(2)
	var cards: Array[Node] = main.start_page.recent_grid.get_children()
	assert_eq(cards.size(), 1)
	var loaded := [false]
	main.runtime.loaded.connect(func(_u: String, _m: Dictionary, _r: Node3D, _s: Transform3D, _i: SpaceInfo) -> void: loaded[0] = true)
	var failed := []
	main.runtime.failed.connect(func(k: String, m: String, u: String) -> void: failed.append([k, m, u]))
	(cards[0] as Card).pressed.emit()
	assert_false(get_viewport().disable_3d, "3D back on")
	var frames := 0
	while not loaded[0] and frames < 1200:
		_server.poll()
		await wait_process_frames(1)
		frames += 1
	assert_true(loaded[0], "the space opened %s" % [failed])
	assert_eq(main.runtime.current_url, _server.url("/plaza"))
	assert_eq(Places.history(5)[0].visits, 2, "the visit was recorded")
	main.go_home()
	await wait_process_frames(1)
	assert_true(main.start_page.visible, "Home goes back to the start page")
	assert_null(main.runtime.current_root, "and frees the space")


func test_bookmarks_row_and_menu() -> void:
	Places.store.add_bookmark(_server.url("/plaza#lobby"), "Plaza lobby")
	var main := _main()
	await wait_process_frames(2)
	assert_true(main.start_page.bookmarks_box.visible)
	var chip := main.start_page.bookmarks_flow.get_child(0) as Card
	chip.long_pressed.emit()
	var menu: Menu = main.start_page.menu
	assert_not_null(menu, "a hold opens the card menu")
	assert_true(menu.is_open())
	assert_eq(UiStack.top(), menu, "the menu is on top")
	menu.list.item(&"remove_bookmark").pressed.emit()
	await wait_process_frames(1)
	assert_false(menu.is_open(), "picking closes the menu")
	assert_false(main.start_page.bookmarks_box.visible, "removed: the row hides")
	var bar := Snackbar.current()
	assert_not_null(bar, "a snackbar offers Undo")
	bar.action_button.pressed.emit()
	await wait_process_frames(1)
	assert_true(main.start_page.bookmarks_box.visible, "Undo brings the bookmark back")
	Snackbar.clear_all()


func test_rename_bookmark_dialog() -> void:
	var a := _server.url("/plaza")
	Places.store.add_bookmark(a, "Plaza")
	var main := _main()
	await wait_process_frames(2)
	var d: Dialog = main.start_page.rename(a, "Plaza")
	await wait_process_frames(2)
	assert_eq(UiStack.top(), d, "the dialog is on top")
	assert_eq(d.field.text, "Plaza", "starts with the current name")
	d.field.text = "Town square"
	d.field.edit.text_submitted.emit(d.field.text)  # Enter saves
	await wait_process_frames(1)
	assert_false(d.is_open())
	assert_eq(Places.bookmarks()[0].title, "Town square")


func test_page_shrinks_after_turning_to_portrait() -> void:
	for i in 6:
		Places.store.visit("https://s%d.example.org/space" % i, "Space %d" % i, "")
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	var page := StartScreen.new()
	host.add_child(page)
	page.open()
	await wait_process_frames(2)
	assert_eq(page._column.size.x, Ui.dp(UiTokens.COLUMNS.page), "the page column on a wide screen")
	host.size = Vector2(400, 860)  # rotated to portrait
	await wait_process_frames(3)
	assert_lte(page._column.size.x, 400.0, "the column fits the narrow screen")
	assert_lte(page.page.size.x, 400.0, "and so does the page")
	assert_eq(page.recent_grid.columns, 2, "2 recent columns when narrow")
	assert_lte(page.sample_button.size.x, 400.0, "the sample button wraps")


func test_500_history_entries_build_the_page_quickly() -> void:
	for i in 500:
		Places.store.visit("https://s%d.example.org/space/%d" % [i % 40, i], "Space number %d" % i, "")
	var page := StartScreen.new()
	add_child_autofree(page)
	await wait_process_frames(1)
	var ms := INF
	for i in 3:  # the best of three: other test processes share the processor
		var t0 := Time.get_ticks_usec()
		page.refresh()
		ms = minf(ms, (Time.get_ticks_usec() - t0) / 1000.0)
	gut.p("start page with 500 history entries built in %.2f ms" % ms)
	assert_lt(ms, 16.0)
	assert_eq(page.recent_grid.get_child_count(), StartModel.RECENT, "only the last 12 become cards")


func test_address_field_suggests_and_opens() -> void:
	Places.record_visit("https://gallery.example/art", "Gallery")
	var page := StartScreen.new()
	add_child_autofree(page)
	page.open()
	await wait_process_frames(1)
	var model: StartModel = page.model
	watch_signals(model)
	page.address.edit.grab_focus()
	page.address.text = "gall"
	page.address.edit.text_changed.emit("gall")
	assert_true(page.suggest.is_open(), "suggestions while typing")
	page.suggest.rows[0].pressed.emit()
	assert_signal_emitted_with_parameters(model, "open_requested", ["https://gallery.example/art"])
	page.address.text = "192.168.1.20:8080/plaza"
	page.address.edit.text_submitted.emit(page.address.text)  # Enter
	assert_signal_emitted_with_parameters(model, "open_requested", ["192.168.1.20:8080/plaza"])
	assert_signal_emit_count(model, "open_requested", 2, "Enter opens once, not twice")
	page.address.text = "  "
	assert_true(page.address.action.disabled, "the Open arrow waits for text")
	page.address.text = "192.168.1.20:8080/gallery"
	page.address.action.pressed.emit()
	assert_signal_emitted_with_parameters(model, "open_requested", ["192.168.1.20:8080/gallery"])


## S3: about: pages typed in the start page or the address bar open the
## app's own screens, not a space.
func test_about_pages_from_the_address_fields() -> void:
	var main := _main()
	await wait_process_frames(2)
	main.start_page.address.text = "about:settings/display"
	main.start_page.address.edit.text_submitted.emit(main.start_page.address.text)
	assert_true(Router.is_open(&"settings"), "Settings opened")
	assert_eq(main.settings.current, "Display")
	assert_eq(main.runtime.state, SpaceRuntime.State.IDLE, "no space is opened")
	assert_true(main.start_page.is_open(), "the start page stays")
	Router.close(&"settings")
	main.shell.address.text = "about:history"
	main.shell.address.submitted.emit(main.shell.address.text)
	assert_true(Router.is_open(&"history"))
	assert_eq(main.shell.address.text, "", "the bar shows the open space again")
	Router.close(&"history")
	main.shell.open_typed("about:home")
	assert_true(main.start_page.is_open())
