extends GutTest
## Chat over the world: names in each person's colour, mentions, the
## phone's sheet and the desktop's docked bar.

var _dir := ""
var _mode: InputMode.Kind


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-chat-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	Places.open(_dir.path_join("places.json"))
	Motion.reduce_motion = true
	_mode = InputMode.current
	Haptics.enabled = true
	Haptics.history.clear()


func after_each() -> void:
	Places.flush()
	Places.open(ProjectSettings.globalize_path(Places.FILE))
	Snackbar.clear_all()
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


func test_chat_names_are_coloured_per_person() -> void:
	var a := ChatLine.person("Ada", "hi", "key-a", false)
	add_child_autofree(a)
	assert_eq(ChatLine.text_of(a), "Ada: hi")
	assert_string_contains(a.text, ChatLine.name_color("key-a", Ui.color(&"text").get_luminance() > 0.5).to_html(false))
	assert_eq(a.mouse_filter, Control.MOUSE_FILTER_IGNORE, "taps reach the world")
	assert_ne(ChatLine.name_color("key-a", true), ChatLine.name_color("key-b", true))
	var tricky := ChatLine.person("[b]Bob", "[color=red]x", "k", true)
	add_child_autofree(tricky)
	assert_eq(tricky.get_parsed_text(), "[b]Bob: [color=red]x", "BBCode shows as typed")
	assert_eq(tricky.theme_type_variation, &"OutlinedRichText")


func test_mentions_match_whole_names() -> void:
	assert_true(ChatModel.mentions("hey ada, over here", "Ada"))
	assert_true(ChatModel.mentions("ADA!", "Ada"))
	assert_true(ChatModel.mentions("thanks Ada Lovelace", "Ada Lovelace"))
	assert_false(ChatModel.mentions("canada is far", "Ada"), "part of a word")
	assert_false(ChatModel.mentions("hi guest", "Guest"), "the default name never counts")
	assert_true(ChatModel.mentions("a.b? hi", "a.b?"), "regex characters in names")


func test_world_log_is_short_on_phones_and_mentions_buzz() -> void:
	var panel := ChatPanel.new()
	add_child_autofree(panel)
	panel.set_compact(true)
	for i in 8:
		panel.add_line("Ada", "line %d" % i, "k")
	assert_eq(panel.log_box.get_child_count(), ChatLog.WORLD_LINES_COMPACT, "3 lines over the world")
	assert_eq(panel.composer.recent.get_child_count(), ChatComposer.RECENT_LINES, "3 over the chat bar")
	assert_eq(panel.history.list.rows.get_child_count(), 8, "the sheet keeps more")
	panel.set_compact(false)
	panel.add_line("", "a note")
	assert_eq(ChatLine.text_of(panel.history.list.rows.get_child(-1)), "a note")
	Haptics.history.clear()
	var p := PresenceSync.new()
	p.display_name = "Grace"
	add_child_autofree(p)
	panel.model.presence = p
	panel.model._on_chat(7, "Ada", "grace, look")
	assert_eq(Haptics.history, [Haptics.MENTION_MS] as Array[int], "a mention buzzes")
	panel.model._on_chat(7, "Ada", "hello")
	assert_eq(Haptics.history.size(), 1, "other lines don't")
	# wsd's own lines come from id 0: drawn as the server's, never a person's.
	panel.model._on_chat(ChatModel.SERVER_ID, "#0", "Restarting, back in a moment")
	var last: Dictionary = panel.model.lines[-1]
	assert_eq(last.who, "Server")
	assert_true(last.space, "a server line looks like a space line, which no person's can")
	assert_eq(last.text, "Restarting, back in a moment")


func test_chat_history_stays_inside_the_safe_area() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(891, 360)  # a small phone held sideways, in dp
	add_child_autofree(vp)
	var area := SafeArea.new()
	vp.add_child(area)
	var chat := ChatPanel.new()
	var kb := [0.0]
	chat.keyboard_source = func() -> float: return kb[0]
	area.add_child(chat)
	await wait_process_frames(1)
	chat.set_compact(true)
	chat.show_history()
	assert_true(chat.is_history_open())
	kb[0] = 200.0 * Ui._canvas_scale()  # a 200 dp keyboard
	chat._place_sheet()
	await wait_process_frames(1)
	var r := chat.chat_sheet.get_rect()
	assert_gte(r.position.y, 0.0, "the top stays on screen")
	assert_lte(r.end.y, 360.0 - 200.0, "above the keyboard")
	assert_gte(chat.sheet_scroll.size.y, Ui.dp(ChatHistory.LOG_MIN_DP) - 0.5, "two lines left")
	assert_lte(r.size.x, 891.0 * ChatPanel.HISTORY_SHARE + 0.5, "a panel on the left: the world shows on the right")
	kb[0] = 0.0
	chat._place_sheet()
	assert_almost_eq(chat.chat_sheet.offset_top, Ui.dp(ChatPanel.HISTORY_TOP_DP), 0.5, "below the top row")
	chat.close()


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


func test_desktop_chat_is_a_docked_bar_with_an_enter_keycap() -> void:
	InputMode.current = InputMode.Kind.MOUSE
	var main := await _space()
	var chat: ChatPanel = main.chat
	chat._show_room_ui(true)
	await wait_process_frames(1)
	assert_true(chat.log_view.docked, "docked on desktop with a mouse")
	assert_false(chat.chat_button.visible, "no chat disc")
	assert_false(chat.people_button.visible, "no people disc")
	assert_true(chat.log_view.input.visible, "the bar is always there")
	assert_true(chat.log_view.enter_cap.visible, "with an Enter keycap at rest")
	chat.log_view.open_input()
	await wait_process_frames(1)
	assert_false(chat.log_view.enter_cap.visible, "the keycap steps aside while typing")
	chat.log_view.close_input()
	await wait_process_frames(1)
	assert_true(chat.log_view.input.visible, "closing keeps the bar")
	InputMode.current = InputMode.Kind.TOUCH
	InputMode.changed.emit(InputMode.current)
	await wait_process_frames(2)
	assert_false(chat.log_view.docked, "touch keeps the discs")
	assert_true(chat.chat_button.visible)
