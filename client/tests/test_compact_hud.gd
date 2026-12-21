extends GutTest
## P1: the compact phone HUD. Controls drawn smaller still take taps over
## 48 dp, chat over the world is short and optional, and the people count
## moves onto the People button.


func _layer() -> Control:
	var layer := CanvasLayer.new()
	layer.layer = 120  # above the test runner's own UI
	add_child_autofree(layer)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	return root


func _tap(at: Vector2) -> void:
	var p := get_viewport().get_final_transform() * at
	for down: bool in [true, false]:
		var t := InputEventScreenTouch.new()
		t.position = p
		t.pressed = down
		Input.parse_input_event(t)
		Input.flush_buffered_events()
		await wait_process_frames(2)


func test_small_buttons_take_taps_past_their_edge() -> void:
	var root := _layer()
	var icon := IconButton.make(&"ellipsis", "Menu")
	icon.size_dp = 40.0
	root.add_child(icon)
	icon.position = Vector2(100, 100)
	var jump := RoundButton.make(&"chevrons-up", "Jump", 68.0)
	jump.touch_dp = 80.0
	root.add_child(jump)
	jump.position = Vector2(300, 100)
	await wait_process_frames(2)
	assert_almost_eq(icon.size.x, Ui.dp(40.0), 0.5, "drawn at 40 dp")
	assert_almost_eq(Ui.touch_rect(icon).size.x, Ui.dp(Ui.MIN_TOUCH), 0.5, "hit at 48 dp")
	assert_almost_eq(Ui.touch_rect(jump).size.x, Ui.dp(80.0), 0.5, "jump hit at 80 dp")
	watch_signals(icon)
	watch_signals(jump)
	var r := icon.get_global_rect()
	await _tap(Vector2(r.end.x + Ui.dp(3), r.get_center().y))
	assert_signal_emitted(icon, "pressed", "a tap 3 dp past the drawn edge presses it")
	var j := jump.get_global_rect()
	await _tap(Vector2(j.get_center().x, j.end.y + Ui.dp(5)))
	assert_signal_emitted(jump, "pressed", "a tap 5 dp under the jump disc jumps")
	await _tap(Vector2(r.end.x + Ui.dp(8), r.get_center().y))
	assert_signal_emit_count(icon, "pressed", 1, "but not past 48 dp")


func test_audit_counts_touch_size_not_drawn_size() -> void:
	var root := _layer()
	var b := IconButton.make(&"x", "Close")
	b.size_dp = 40.0
	root.add_child(b)
	await wait_process_frames(1)
	assert_eq(UiAudit.touch_sizes(root).size(), 0, "40 dp drawn, 48 dp touch: fine")


func test_phone_world_lines_are_short_and_small() -> void:
	var panel := ChatPanel.new()
	add_child_autofree(panel)
	panel.set_compact(true)
	var long := "it's behind the pillars on the left, past the fountain and the benches, then up the stairs by the trees"
	panel.add_line("Ada", long, "k")
	var world: RichTextLabel = panel.log_box.get_child(-1)
	assert_eq(world.theme_type_variation, &"OutlinedSmallRichText")
	assert_true(ChatLine.text_of(world).length() > 0)
	assert_true(world.get_parsed_text().ends_with("…"), "cut short over the world")
	assert_eq(ChatLine.text_of(panel.history.list.rows.get_child(-1)), "Ada: " + long, "whole in the history")
	panel.set_compact(false)
	assert_eq(world.theme_type_variation, &"OutlinedRichText", "full size on larger screens")


func test_chat_over_the_world_setting() -> void:
	var panel := ChatPanel.new()
	add_child_autofree(panel)
	panel.set_compact(true)
	panel.model.overlay = ChatModel.OVERLAY_MENTIONS
	panel.add_line("Ada", "hello", "k")
	panel.add_line("Bo", "hey Grace", "k2", true)
	assert_eq(panel.log_box.get_child_count(), 1, "mentions only: just the mention")
	assert_eq(panel.history.list.rows.get_child_count(), 2, "the history keeps everything")
	panel.model.overlay = ChatModel.OVERLAY_OFF
	panel.add_line("Ada", "again", "k")
	assert_eq(panel.log_box.get_child_count(), 1, "off: nothing new over the world")
	assert_eq(panel.composer.recent.get_child_count(), 1, "nor over the chat bar")
	assert_eq(panel.history.list.rows.get_child_count(), 3)


func test_overlay_setting_is_saved_and_applied() -> void:
	assert_eq(UserSettings.DEFAULTS[UserSettings.CHAT_OVERLAY], ChatModel.OVERLAY_ALL)
	var path := OS.get_cache_dir().path_join("webspace-gut-p1-%d.cfg" % Time.get_ticks_usec())
	Settings.open(path)
	var s := SettingsScreen.new()
	add_child_autofree(s)
	await wait_process_frames(1)
	var row: SegmentedRow = s.rows[UserSettings.CHAT_OVERLAY]
	assert_not_null(row, "a row in Display")
	row.selected.emit(1)
	assert_eq(UserSettings.get_value(UserSettings.CHAT_OVERLAY, path), ChatModel.OVERLAY_MENTIONS)
	var panel := ChatPanel.new()
	add_child_autofree(panel)
	panel.bind_settings()
	assert_eq(panel.model.overlay, ChatModel.OVERLAY_MENTIONS, "applied through Settings.on")
	Settings.open(UserSettings.PATH)
	DirAccess.remove_absolute(path)


func test_people_count_is_a_badge_on_phones() -> void:
	var panel := ChatPanel.new()
	add_child_autofree(panel)
	panel._show_room_ui(true)
	panel.model.people = [{id = 1}, {id = 2}, {id = 3}]  # as refresh_people() sets it from the room
	assert_true(panel.people_chip.visible, "larger screens: the chip")
	assert_eq(panel.people_button.badge, 0)
	panel.set_compact(true)
	assert_false(panel.people_chip.visible, "phones: no chip")
	assert_eq(panel.people_button.badge, panel.model.people.size(), "the count on People")
	assert_eq(panel.people_button.badge_view().tone, &"neutral", "a plain count, not news")
	assert_eq(panel.people_button.badge_view().accessibility_name, "%d here" % panel.model.people.size())
	assert_almost_eq(panel.chat_button.size.x, Ui.dp(48.0), 0.5, "smaller thumb buttons")


func test_history_swaps_with_the_bar() -> void:
	var panel := ChatPanel.new()
	add_child_autofree(panel)
	await wait_process_frames(1)
	panel.set_compact(true)
	panel.open_input()
	assert_true(panel.composer.visible)
	var edit := panel.composer.field.edit
	edit.text = "hi"
	panel.composer.field._refresh()  # the relayout that used to turn it back on
	await wait_process_frames(2)
	assert_false(edit.clear_button_enabled, "one X only: Close sits beside the field")
	panel.composer.history_requested.emit()
	assert_true(panel.is_history_open())
	assert_true(panel.chat_sheet.visible, "the history panel shows")
	assert_true(panel.is_typing(), "still chatting: the avatar stays put")
	panel.open_input()
	assert_false(panel.is_history_open(), "back to the bar")
	panel.composer.close_requested.emit()
	assert_false(panel.is_typing())
