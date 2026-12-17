extends GutTest
## Android review batch A5: ask before large downloads on mobile data (U8),
## adaptive and themed launcher icon (U10), Share (U11; wsd's landing page
## is tested in server/internal/site).

const MB := 1024 * 1024


func after_each() -> void:
	while UiStack.close_top():
		pass
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func _manifest(scene_bytes: int, chunk_bytes: Array = []) -> Dictionary:
	var chunks := []
	for b: int in chunk_bytes:
		chunks.append({url = "https://big.test/c%d.glb" % chunks.size(), sha256 = "", bytes = b, id = "c%d" % chunks.size()})
	return {
		title = "Big city", thumbnail = "", url = "https://big.test/city/space.json",
		scene = {url = "https://big.test/city/scene.glb", sha256 = "", bytes = scene_bytes},
		scene_desktop = {}, chunks = chunks, allowed_origins = [],
	}


func _runtime() -> SpaceRuntime:
	var rt := SpaceRuntime.new()
	add_child_autofree(rt)
	return rt


func test_download_size_adds_the_scene_and_every_chunk() -> void:
	var rt := _runtime()
	assert_eq(rt.download_size(_manifest(5 * MB, [10 * MB, 12 * MB])), 27 * MB)
	assert_eq(rt.download_size(_manifest(0)), 0, "unknown sizes count nothing")


func test_declining_a_large_download_goes_nowhere() -> void:
	var rt := _runtime()
	var asked := []
	rt.download_gate = func(url: String, title: String, bytes: int) -> bool:
		asked.append([url, title, bytes])
		return false
	watch_signals(rt)
	rt._nav_id = 41
	rt._on_resolved(41, {ok = true, url = "https://big.test/city", manifest = _manifest(5 * MB, [20 * MB]), fragment = ""})
	await wait_process_frames(1)
	assert_eq(asked, [["https://big.test/city", "Big city", 25 * MB]], "asked once with the size")
	assert_signal_emitted_with_parameters(rt, "download_declined", ["https://big.test/city"])
	assert_eq(rt.state, SpaceRuntime.State.IDLE, "back to nothing open")
	assert_false(rt.history.can_back(), "not added to history")
	assert_eq(rt._scene_ticket, 0, "nothing downloaded")


func test_small_spaces_never_ask() -> void:
	var rt := _runtime()
	var asked := [false]
	rt.download_gate = func(_u: String, _t: String, _b: int) -> bool:
		asked[0] = true
		return true
	rt._nav_id = 3
	rt._on_resolved(3, {ok = true, url = "https://big.test/small", manifest = _manifest(2 * MB), fragment = ""})
	assert_false(asked[0], "under 20 MB")
	rt._cancel_pending()


func _main() -> Node:
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--space=" + TestSamples.plaza_glb()])
	main.settings_path = OS.get_cache_dir().path_join("webspace-gut-a5-%d.cfg" % Time.get_ticks_usec())
	add_child_autofree(main)
	return main


func test_the_question_shows_the_size_and_follows_the_setting() -> void:
	var main := _main()
	await wait_until(func() -> bool: return main.runtime.state == SpaceRuntime.State.READY, 10.0)
	assert_true(await main.nav.confirm_large_download("https://big.test/city", "City", 27 * MB, false), "Wi-Fi: no question")
	assert_null(main.download_dialog)
	var answer := [null]
	var ask := func() -> void: answer[0] = await main.nav.confirm_large_download("https://big.test/city", "City", 27 * MB, true)
	ask.call()
	await wait_process_frames(2)
	assert_not_null(main.download_dialog, "mobile data: asks")
	assert_string_contains(main.download_dialog.title_label.text, "27")
	assert_string_contains(main.download_dialog.body_label.text, "City")
	main.download_dialog.choose(Dialog.CANCEL)
	await wait_process_frames(1)
	assert_eq(answer[0], false, "Cancel declines")
	UserSettings.set_value(UserSettings.ASK_LARGE_DOWNLOADS, false, main.settings_path)
	assert_true(await main.nav.confirm_large_download("https://big.test/city", "City", 27 * MB, true), "setting off: no question")
	main.runtime.download_declined.emit("https://big.test/city")
	assert_false(main.nav.on_start, "declined while a space is open: stay in it")


func test_share_needs_an_address_and_falls_back_to_copy() -> void:
	var main := _main()
	await wait_until(func() -> bool: return main.runtime.state == SpaceRuntime.State.READY, 10.0)
	assert_eq(main.commands.share_space(), "", "a local file has no address to share")
	main.runtime.current_url = "https://webspace.test/plaza"
	assert_eq(main.commands.share_space(), "copied", "no share sheet on desktop: copied")
	var chip: IconButton = main.shell.address_sheet.chip(&"share")
	assert_not_null(chip, "Share chip in the address sheet")
	# The sheet's commands run like shortcuts (S3: Share from the sheet did
	# nothing before).
	var ran := []
	(Router.model(&"address") as AddressModel).command.connect(func(id: StringName) -> void: ran.append(id))
	for old in main.ui.get_children():
		if old is Toast:
			old.free()
	main.shell.open_address_sheet(false)
	await wait_process_frames(1)
	chip.pressed.emit()
	assert_eq(ran, [&"share"])
	assert_false(Router.is_open(&"address"), "a command closes the sheet")
	assert_true(main.ui.get_children().any(func(c: Node) -> bool: return c is Toast), "main shared it (copied, on desktop)")
	assert_eq(Commands.tooltip(&"share"), "Share", "no shortcut, no empty brackets")
	assert_eq(Commands.match_event(InputEventKey.new()), &"", "a key without keycode runs nothing")


func test_android_presets_have_adaptive_and_themed_icons_and_no_backup() -> void:
	var cfg := ConfigFile.new()
	assert_eq(cfg.load("res://export_presets.cfg"), OK)
	var androids := 0
	for section in cfg.get_sections():
		if not section.ends_with(".options") or cfg.get_value(section.trim_suffix(".options"), "platform", "") != "Android":
			continue
		androids += 1
		for key in ["adaptive_foreground_432x432", "adaptive_background_432x432", "adaptive_monochrome_432x432"]:
			var path := String(cfg.get_value(section, "launcher_icons/" + key, ""))
			assert_true(FileAccess.file_exists(path), "%s %s: %s" % [section, key, path])
			var img := Image.new()
			assert_eq(img.load_png_from_buffer(FileAccess.get_file_as_bytes(path)), OK, key)
			assert_eq(img.get_size(), Vector2i(432, 432), key)
		# Identity seeds live in user://identity: no Android auto backup to
		# the cloud (review C8).
		assert_eq(cfg.get_value(section, "user_data_backup/allow", true), false, "%s: no user data backup" % section)
	assert_eq(androids, 2, "both Android presets")
