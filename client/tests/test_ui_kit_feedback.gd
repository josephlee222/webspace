extends GutTest
## K2 feedback and states: progress, placeholders, empty states, banners,
## people, badges, touch tooltips and haptics.


func before_each() -> void:
	Haptics.enabled = true
	Haptics.history.clear()


func after_each() -> void:
	Haptics.enabled = true
	Motion.reduce_motion = false


func test_progress_ring_and_spinner() -> void:
	var ring := ProgressRing.new()
	add_child_autofree(ring)
	ring.value = 1.5
	assert_eq(ring.value, 1.0, "clamped")
	assert_false(ring.is_processing(), "a determinate ring does not animate")
	ring.indeterminate = true
	assert_true(ring.is_processing(), "an indeterminate ring turns")
	ring.visible = false
	assert_false(ring.is_processing(), "and stops while hidden")
	var spin := Spinner.new()
	add_child_autofree(spin)
	assert_true(spin.indeterminate and spin.is_processing())
	assert_eq(spin.custom_minimum_size, Vector2.ONE * Ui.dp(24))
	await wait_process_frames(2)
	assert_ne(spin._angle, 0.0, "it turned")


func test_skeleton_pulses_unless_reduce_motion() -> void:
	var s := Skeleton.new()
	s.size = Vector2(100, 40)
	add_child_autofree(s)
	assert_true(s.is_animating())
	s.visible = false
	assert_false(s.is_animating(), "stops while hidden")
	Motion.reduce_motion = true
	s.visible = true
	assert_false(s.is_animating(), "still under Reduce motion")
	assert_eq(s.modulate.a, 1.0)


func test_empty_state() -> void:
	var e := EmptyState.make(&"history", "No history yet", "Spaces you visit are listed here.", "Open the plaza")
	add_child_autofree(e)
	assert_eq(e.title_label.text, "No history yet")
	assert_true(e.line_label.visible and e.action_button.visible and e.icon_rect.texture != null)
	watch_signals(e)
	e.action_button.pressed.emit()
	assert_signal_emitted(e, "action_pressed")
	e.set_content(&"", "Nothing", "", "")
	assert_false(e.line_label.visible or e.action_button.visible or e.icon_rect.visible, "empty parts hide")


## Before its first layout the line used to measure one word wide and very
## tall, so the history sheet holding it grew off the screen (Clear all
## history out of reach) and kept the empty state low.
func test_empty_state_never_measures_tall() -> void:
	var e := EmptyState.make(&"history", "No history yet", "Spaces you visit are listed here, with a picture.")
	add_child_autofree(e)
	assert_gte(e.line_label.custom_minimum_size.x, Ui.dp(EmptyState.LINE_MIN_DP))
	assert_lt(e.get_combined_minimum_size().y, Ui.dp(200), "a few lines, not one word per line")


func test_banner_kinds_and_actions() -> void:
	var b := Banner.make(Banner.Kind.WARNING, "Connection lost", "Retry", true)
	add_child_autofree(b)
	assert_eq(b.theme_type_variation, &"BannerWarning")
	assert_eq(b.label.text, "Connection lost")
	assert_eq(b.icon_rect.modulate, Ui.color(&"warn"))
	watch_signals(b)
	b.action_button.pressed.emit()
	assert_signal_emitted(b, "action_pressed")
	b.close_button.pressed.emit()
	assert_signal_emitted(b, "dismissed")
	b.kind = Banner.Kind.ERROR
	assert_eq(b.theme_type_variation, &"BannerError")
	b.set_action("")
	assert_false(b.action_button.visible)
	for kind in [&"Banner", &"BannerWarning", &"BannerError"]:
		assert_true(ThemeDB.get_project_theme().has_stylebox(&"panel", kind), "%s is in the theme" % kind)


func test_room_notice_uses_a_banner() -> void:
	var notice := RoomNotice.new()
	add_child_autofree(notice)
	assert_true(notice.banner is Banner)
	assert_eq(notice.banner.kind, Banner.Kind.WARNING)
	assert_eq(notice.banner.find_child("RetryNow", true, false), notice.banner.action_button)


func test_person_colours_are_stable_and_readable() -> void:
	assert_eq(PersonChip.color_for("key-a"), PersonChip.color_for("key-a"))
	var seen := {}
	for i in 40:
		seen[PersonChip.color_for("person-%d" % i)] = true
	assert_gt(seen.size(), 4, "people get different colours")
	for c in PersonChip.COLORS:
		assert_gte(UiTokens.contrast(Color.WHITE, c), 3.0, "white initial on %s" % c.to_html())
	var chip := PersonChip.make("ada", "key-a")
	add_child_autofree(chip)
	assert_eq((chip.avatar.get_child(0) as Label).text, "A")
	assert_eq(chip.name_label.text, "ada")
	assert_false(chip.muted_icon.visible)
	chip.muted = true
	assert_true(chip.muted_icon.visible)
	chip.speaking = true
	assert_true(chip._ring.visible)
	assert_eq((PersonChip.initial("  ") .get_child(0) as Label).text, "?", "a blank name still gets a mark")


func test_badge_counts_and_dots() -> void:
	var host := Button.new()
	host.size = Vector2(100, 40)
	add_child_autofree(host)
	var b := Badge.attach(host)
	assert_false(b.visible, "0 hides it")
	b.count = 5
	assert_true(b.visible)
	assert_eq(b.text(), "5")
	b.count = 150
	assert_eq(b.text(), "99+")
	assert_gt(b.size.x, b.size.y, "wide enough for 99+")
	assert_gt(b.position.x, 50.0, "on the right corner")
	b.count = 0
	b.dot = true
	assert_true(b.visible and b.text() == "")
	var round := RoundButton.make(&"message-circle", "Chat", 56.0)
	add_child_autofree(round)
	round.badge = 3
	assert_eq(round._badge.text(), "3", "RoundButton badges are Badges")


func _touch(button: Control, down: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.pressed = down
	e.position = Vector2(10, 10)
	button.gui_input.emit(e)


func test_touch_hold_shows_the_label() -> void:
	var b := IconButton.make(&"house", "Home (Alt+Home)")
	b.position = Vector2(200, 300)
	add_child_autofree(b)
	await wait_process_frames(1)
	_touch(b, true)
	await wait_seconds(TouchTooltip.HOLD + 0.1)
	var bubble := TouchTooltip.bubble()
	assert_not_null(bubble, "a bubble after a 500 ms hold")
	if bubble:
		assert_eq((bubble.get_child(0) as Label).text, "Home", "the label without the shortcut")
		assert_lt(bubble.global_position.y, b.global_position.y, "above the button")
	assert_true(b.disabled, "the release will not press it")
	assert_eq(Haptics.history.back(), Haptics.LONG_PRESS_MS)
	_touch(b, false)
	await wait_process_frames(2)
	assert_false(b.disabled, "usable again after the release")


func test_a_short_tap_shows_no_label() -> void:
	var b := IconButton.make(&"house", "Back")
	add_child_autofree(b)
	await wait_process_frames(1)
	var before := TouchTooltip.bubble()
	var shown_before := before != null and before.visible and before.modulate.a > 0.0
	_touch(b, true)
	await wait_seconds(0.1)
	_touch(b, false)
	await wait_seconds(TouchTooltip.HOLD)
	assert_false(b.disabled)
	if not shown_before:
		var bubble := TouchTooltip.bubble()
		assert_true(bubble == null or not bubble.visible or bubble.modulate.a == 0.0, "no bubble for a tap")


func test_haptics_follow_the_setting() -> void:
	var card := Card.new()
	add_child_autofree(card)
	card._press(true, Vector2.ZERO)
	card._press(false, Vector2.ZERO)
	assert_eq(Haptics.history, [Haptics.TAP_MS] as Array[int], "a tick on a press")
	Haptics.history.clear()
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--no-start-args"])
	main.settings_path = OS.get_cache_dir().path_join("webspace-gut-haptics-%d.cfg" % Time.get_ticks_usec())
	add_child(main)
	Haptics.enabled = true
	# Settings > Controls > Vibration goes through the store to main's handler.
	Settings.set_value(UserSettings.HAPTICS, false)
	assert_false(Haptics.enabled)
	DirAccess.remove_absolute(main.settings_path)
	main.free()
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false
	card._press(true, Vector2.ZERO)
	card._press(false, Vector2.ZERO)
	Haptics.tap()
	Haptics.long_press()
	assert_eq(Haptics.history.size(), 0, "nothing while Vibration is off")


func test_start_page_placeholders_and_empty_states() -> void:
	var tmp := OS.get_user_data_dir().path_join("k2_thumb.png")
	var img := Image.create(32, 18, false, Image.FORMAT_RGB8)
	img.fill(Color.RED)
	img.save_png(tmp)
	var page := StartScreen.new()
	add_child_autofree(page)
	await wait_process_frames(1)
	var card: Card = page._recent_card(StartModel.card({address = "https://a.example/x", title = "X", thumbnail = tmp, last_visit = 0}))
	add_child_autofree(card)
	assert_not_null(card.find_child("Skeleton", true, false), "a placeholder while the picture decodes")
	await wait_seconds(0.5)
	assert_null(card.find_child("Skeleton", true, false), "gone once it is there")
	var plain: Card = page._recent_card(StartModel.card({address = "https://b.example/y", title = "Y", thumbnail = "", last_visit = 0}))
	add_child_autofree(plain)
	assert_null(plain.find_child("Skeleton", true, false), "no placeholder without a picture")
	DirAccess.remove_absolute(tmp)
	var history := HistoryScreen.new()
	add_child_autofree(history)
	history.open()
	history.model.query = "zzzz-nothing"
	history.refresh()
	assert_true(history.empty.visible)
	assert_eq(history.empty.title_label.text, "Nothing found")
	var chat := ChatPanel.new()
	add_child_autofree(chat)
	chat._refresh_people()
	assert_not_null(chat.people_list.find_child("Alone", true, false), "alone in the room says so")
