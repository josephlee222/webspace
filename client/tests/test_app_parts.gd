extends GutTest
## The app's composition root and the in-space parts it wires (UI structure
## plan, S4): SpaceModel, ChatModel, named router hosts and the error route
## under the top bar.

const APP_MAX_LINES := 250


func after_each() -> void:
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func test_app_stays_a_small_composition_root() -> void:
	var text := FileAccess.get_file_as_string("res://app/app.gd")
	assert_lt(text.split("\n").size(), APP_MAX_LINES, "app.gd under 250 lines: parts go in AppNavigation, HudController...")
	for ui_call: String in ["Motion.", "Ui.dp(", ".new(\"", "theme_type_variation"]:
		assert_false(ui_call in text, "no UI logic in app.gd (%s)" % ui_call)


func test_space_model_follows_the_runtime() -> void:
	var rt := SpaceRuntime.new()
	add_child_autofree(rt)
	var space := SpaceModel.new()
	space.attach(rt)
	var renders := [0]
	space.changed.connect(func() -> void: renders[0] += 1)
	rt.state_changed.emit(SpaceRuntime.State.RESOLVING)
	assert_true(space.is_loading())
	assert_eq(space.loading_title(), "Finding space…")
	assert_eq(space.progress, -1.0, "size unknown: the bar sweeps")
	assert_eq(renders[0], 1, "sent at once, not next frame")
	rt.resolved.emit("http://example.com:8080/plaza#fountain", {"title": "Plaza"})
	assert_eq(space.loading_title(), "Plaza")
	assert_eq(space.host(), "example.com:8080")
	assert_true(space.insecure(), "plain http")
	rt.progress.emit(0.5)
	assert_eq(space.progress, 0.5)
	rt.state_changed.emit(SpaceRuntime.State.LOADING)
	assert_string_ends_with(space.loading_host(), " · building")
	rt.failed.emit("network", "refused", "https://other.example/x")
	assert_eq(space.phase, SpaceModel.Phase.FAILED)
	assert_false(space.is_loading())
	assert_eq(space.url, "https://other.example/x", "the address shows what failed")


func test_space_model_bookmarks_keep_the_typed_spawn() -> void:
	var rt := SpaceRuntime.new()
	add_child_autofree(rt)
	var space := SpaceModel.new()
	space.attach(rt)
	assert_eq(space.bookmark_address(), "", "nothing open")
	rt.current_url = "https://a.example/plaza"
	assert_eq(space.bookmark_address("https://a.example/plaza#fountain"), "https://a.example/plaza#fountain")
	assert_eq(space.bookmark_address("https://b.example/other"), "https://a.example/plaza", "the field shows something else")


func test_chat_model_overlay_trim_and_unread() -> void:
	var chat := ChatModel.new()
	var plain := chat.add_line("Ada", "hi", "k")
	var mention := chat.add_line("Bo", "hey Grace", "k2", true)
	var note := chat.add_line("", "Joined")
	assert_true(chat.shows_over_world(plain))
	chat.overlay = ChatModel.OVERLAY_MENTIONS
	assert_false(chat.shows_over_world(plain))
	assert_true(chat.shows_over_world(mention))
	assert_true(chat.shows_over_world(note), "app notes still show")
	chat.overlay = ChatModel.OVERLAY_OFF
	assert_false(chat.shows_over_world(mention))
	for i in ChatModel.KEEP + 5:
		chat.add_line("Ada", "line %d" % i)
	assert_eq(chat.lines.size(), ChatModel.KEEP, "keeps the last KEEP lines")
	assert_eq(chat.last(2).back().text, "line %d" % (ChatModel.KEEP + 4))
	assert_false(chat.send("   "), "nothing to send")


func test_named_router_hosts() -> void:
	var main_host := Control.new()
	var under := Control.new()
	add_child_autofree(main_host)
	add_child_autofree(under)
	Router.reset()
	Router.mount(main_host)
	Router.register(&"under_test", {screen = Screen, layer = &"HUD", closable = false, host = &"under_test_host"})
	Router.register(&"fallback_test", {screen = Screen, layer = &"HUD", host = &"nowhere"})
	Router.mount(under, &"under_test_host")
	assert_eq(Router.screen(&"under_test").get_parent(), under, "a route with a host goes there")
	assert_eq(Router.screen(&"fallback_test").get_parent(), main_host, "an unmounted host falls back to the main one")
	Router.reset()
	Router.unregister(&"under_test")
	Router.unregister(&"fallback_test")


func test_error_page_sits_under_the_top_bar() -> void:
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--no-start-args"])
	add_child_autofree(main)
	await wait_process_frames(2)
	main.nav.show_start(false)
	Router.open(&"error", {kind = "not_found", url = "https://example.com/plazza"})
	var page := Router.screen(&"error") as ErrorScreen
	assert_true(page.visible)
	var ui: Control = main.ui
	var holder := page.get_parent()
	assert_eq(holder.get_parent(), ui)
	assert_lt(holder.get_index(), main.hud.get_index(), "under the HUD's top row")
	assert_false(main.hud.slot(HudLayout.Slot.THUMB).visible, "the world's controls go meanwhile")
	main.runtime.state_changed.emit(SpaceRuntime.State.RESOLVING)
	assert_false(Router.is_open(&"error"), "the next try takes over")
	assert_true(main.hud.slot(HudLayout.Slot.THUMB).visible)
