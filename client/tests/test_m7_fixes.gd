extends GutTest
## v0.2 M7-B, bugs on common paths (review D1, D2, D3, D10, M1-M5): the
## developer status line leaves the HUD, local files and failed spaces
## show what they are, the address sheet suggests only after an edit and
## keeps its chips visible, the composer is not covered by the People
## button, recent cards keep their time, the tab rule spans the strip.

var _dir := ""
var _mode: InputMode.Kind


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-m7b-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	Places.open(_dir.path_join("places.json"))
	Motion.reduce_motion = true
	_mode = InputMode.current


func after_each() -> void:
	Places.flush()
	Places.open(ProjectSettings.globalize_path(Places.FILE))
	Motion.reduce_motion = false
	InputMode.current = _mode
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func _app(args: PackedStringArray, size := Vector2i(1280, 800)) -> Node:
	var vp := SubViewport.new()
	vp.size = size
	vp.disable_3d = true
	add_child_autofree(vp)
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = args
	main.settings_path = _dir.path_join("settings.cfg")
	vp.add_child(main)
	await wait_process_frames(2)
	return main


func _space(size := Vector2i(1280, 800)) -> Node:
	var main := await _app(PackedStringArray(["--space=" + TestSamples.plaza_glb()]), size)
	for i in 600:
		if main.runtime.state == SpaceRuntime.State.READY:
			break
		await wait_process_frames(1)
	assert_eq(main.runtime.state, SpaceRuntime.State.READY, "the plaza loaded")
	await wait_process_frames(2)
	return main


## Types into the focused control of `vp` with real key events.
func _type(vp: Viewport, text: String) -> void:
	for ch in text:
		for pressed: bool in [true, false]:
			var k := InputEventKey.new()
			k.keycode = OS.find_keycode_from_string(ch.to_upper())
			k.unicode = ch.unicode_at(0) if pressed else 0
			k.pressed = pressed
			vp.push_input(k)
		await wait_process_frames(1)


# --- M7.6 status line -------------------------------------------------------------

func test_status_lines_stay_off_the_hud() -> void:
	var main := await _space()
	assert_null(main.ui.get_node_or_null(^"Status"), "no status label over the world")
	assert_null(main.get_node_or_null(^"HUD/Status"))
	main.hud_controller.status("Plaza · http://127.0.0.1:8080/plaza")
	var found := false
	for l in DebugLog.shared.lines():
		found = found or "http://127.0.0.1:8080/plaza" in l
	assert_true(found, "it goes to the debug log")


# --- M7.7 / M7.8 local files and failed spaces ---------------------------------------

func test_a_local_file_shows_its_path_and_a_file_icon() -> void:
	var main := await _space()
	var space: SpaceModel = main.shell.space
	assert_true(space.is_local_file())
	var bar: SpaceToolbar = main.shell.bar
	assert_eq(bar.address.text, TestSamples.plaza_glb(), "the path, not the placeholder")
	assert_eq(bar.address.leading_icon, &"file-text")
	assert_eq(space.pill_title(), "scene.glb", "no manifest title: the file's name")
	assert_eq(space.pill_subtitle(), "", "no host line under a local file")
	# Enter on the path itself opens nothing (no "not found" page).
	space.open_typed(TestSamples.plaza_glb())
	assert_eq(main.runtime.state, SpaceRuntime.State.READY)


func test_the_pill_names_a_failed_address_with_a_warning() -> void:
	var space := SpaceModel.new()
	space.show_address("https://webspace.cat2.link/plazza")
	space._on_state(SpaceRuntime.State.ERROR)
	assert_eq(space.site_icon(), &"triangle-alert")
	assert_eq(space.site_tone(), &"danger")
	assert_eq(space.pill_title(), "https://webspace.cat2.link/plazza", "the failed address")
	assert_eq(space.pill_subtitle(), "")
	var pill := TitlePill.new()
	add_child_autofree(pill)
	pill.show_space(space.pill_title(), space.pill_subtitle(), space.site_icon(), space.site_tone())
	await wait_process_frames(1)
	assert_true(pill.title_label.visible)
	assert_false(pill.host_label.visible, "one line")
	assert_eq(pill.lock.modulate, Ui.color(&"danger"))
	# A loaded space with a title keeps both lines.
	space._on_loaded("https://webspace.cat2.link/plaza", {title = "Plaza"}, null, Transform3D(), null)
	assert_eq(space.pill_subtitle(), "webspace.cat2.link")
	assert_eq(space.site_icon(), &"lock")


# --- M7.9 address sheet ---------------------------------------------------------------

func test_address_sheet_suggests_only_after_an_edit_and_keeps_its_chips() -> void:
	Places.record_visit("https://webspace.cat2.link/plaza", "Plaza")
	Places.record_visit("https://webspace.cat2.link/park", "Park")
	var main := await _app(PackedStringArray(["--no-start-args"]), Vector2i(400, 860))
	main.shell.open_address_sheet(true, "https://webspace.cat2.link/plaza")
	await wait_process_frames(4)
	var sheet := Router.screen(&"address") as AddressScreen
	assert_true(sheet.field.edit.has_focus(), "typing")
	assert_false(sheet.suggest.is_open(), "the open address is not suggested back")
	var chips_y := sheet.chips.get_global_rect().position.y
	sheet.field.edit.select_all()
	await _type(sheet.get_viewport(), "webspace")
	await wait_process_frames(2)
	assert_true(sheet.suggest.is_open(), "an edit opens suggestions")
	for r in sheet.suggest.rows:
		assert_ne(r.tooltip_text, "https://webspace.cat2.link/plaza", "never the open address")
	assert_eq(sheet.suggest.rows.size(), 1, "only the other place")
	var list := sheet.suggest.get_global_rect()
	assert_gt(sheet.chips.get_global_rect().position.y, chips_y, "the chips moved down")
	assert_gte(sheet.chips.get_global_rect().position.y, list.end.y - 0.5, "not covered")
	sheet.close()


func test_address_sheet_is_one_row_on_a_phone_held_sideways() -> void:
	var main := await _app(PackedStringArray(["--no-start-args"]), Vector2i(860, 400))
	main.shell.open_address_sheet(false, "https://webspace.cat2.link/plaza")
	await wait_process_frames(4)
	var sheet := Router.screen(&"address") as AddressScreen
	Motion.finish_now(sheet)
	assert_true(sheet.chips_inline(), "the commands sit beside the address")
	var field := sheet.field.get_global_rect()
	var chips := sheet.chips.get_global_rect()
	assert_almost_eq(chips.get_center().y, field.get_center().y, 2.0, "on the address row")
	assert_gt(chips.position.x, field.end.x - 0.5, "after the address")
	assert_gt(sheet.close_button.get_global_rect().position.x, chips.end.x - 0.5, "close last")
	assert_lt(sheet.panel.size.y, 400.0 / 4.0, "the sheet leaves most of the world in view")
	assert_false(sheet.field.edit.clear_button_enabled, "one x on the sheet: close")
	for b: IconButton in sheet.chips.get_children():
		assert_ne(b.tooltip_text, "", "%s names itself on hover or a long press" % b.name)
	sheet.close()


# --- M7.10 composer and recent cards ------------------------------------------------------

func test_people_button_hides_while_the_phone_composer_is_up() -> void:
	var main := await _space(Vector2i(860, 400))
	var chat: ChatPanel = main.chat
	assert_true(chat.compact)
	chat.model._set_in_room(true)
	assert_true(chat.people_button.visible)
	chat.open_input()
	assert_false(chat.people_button.visible, "not on the Send end of the bar")
	assert_false(chat.chat_button.visible)
	chat.close_input()
	assert_true(chat.people_button.visible, "back after typing")


func test_recent_cards_keep_a_short_time() -> void:
	var now := 1_800_000_000
	assert_eq(Places.when_short(now - 10, now), "Now")
	assert_eq(Places.when_short(now - 300, now), "5 min")
	var card := StartModel.card({address = "https://webspace.cat2.link/plaza", title = "Plaza",
		last_visit = int(Time.get_unix_time_from_system()) - 10})
	assert_eq(card.subtitle, "webspace.cat2.link", "the host alone")
	assert_eq(card.when, "Now")


# --- M7.11 tab rule and Clear all ---------------------------------------------------------

func test_tab_rule_spans_the_strip_and_clear_all_hugs_its_label() -> void:
	var strip := TabStrip.new()
	add_child_autofree(strip)
	assert_false(strip.row.show_rule, "the strip draws the rule itself, past the + button")
	Places.record_visit("https://webspace.cat2.link/plaza", "Plaza")
	var main := await _app(PackedStringArray(["--no-start-args"]))
	Router.open(&"history")
	await wait_process_frames(4)
	var clear: Button = main.history_screen.clear_button
	var sheet: Control = main.history_screen.sheet
	assert_lt(clear.size.x, sheet.size.x * 0.8, "as wide as its icon and label")
	assert_almost_eq(clear.get_global_rect().get_center().x, sheet.content.get_global_rect().get_center().x, 1.0,
		"centred")
