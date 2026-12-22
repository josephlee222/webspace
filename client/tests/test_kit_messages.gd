extends GutTest
## 0.4.0 M26.18-M26.20: the message family. One card (MessageCard) in two
## lanes: Notice at the top for app notes, space messages and nudges;
## Snackbar at the bottom for an action on what the visitor just did.
## Toast is gone (B2: an app note could land on a space's notice).


func after_each() -> void:
	Snackbar.clear_all()


func test_an_app_note_and_a_space_notice_share_one_lane() -> void:
	var space := Notice.from_source("Plaza", "The fountain is off")
	var note := Notice.say("Link copied", &"good")
	await wait_process_frames(3)
	assert_eq(Notice.notices(), [note, space] as Array[Notice], "one lane, newest first")
	assert_false(note.behind, "the note in front")
	assert_true(space.behind, "the space's notice waits behind it")
	var front := note._rest  # where each sits, whatever the arrival tween is at
	var back := space._rest
	assert_almost_eq(back.end.y - front.end.y, Ui.dp(Notice.PEEK), 1.0, "only its edge shows under the note")
	assert_lt(back.size.x, front.size.x, "and it is narrower, so it reads as a card behind")


func test_the_tone_sets_the_icon() -> void:
	var good := Notice.say("Link copied", &"good")
	var plain := Notice.say("Saved")
	var warn := Notice.say("Also used for Jump", &"warn")
	await wait_process_frames(2)
	assert_true(good.icon.visible, "good has an icon")
	assert_not_null(good.icon.texture)
	assert_true(warn.icon.visible)
	assert_false(plain.icon.visible, "neutral has none")
	good.tone = &"neutral"
	assert_false(good.icon.visible, "the icon follows the tone")
	for t: StringName in MessageCard.ICONS:
		assert_true(UiTokens.TONES.has(t), "%s is a kit tone" % t)


func test_a_snackbar_waits_its_turn_and_urgent_cuts_in() -> void:
	var first := Snackbar.say("Bookmark removed", "Undo", func() -> void: pass)
	var second := Snackbar.say("Space saved")
	assert_eq(Snackbar.current(), first, "one at a time")
	assert_false(second.is_inside_tree(), "the next one waits")
	var urgent := Snackbar.say("Connection lost", "", Callable(), MessageCard.LONG, true)
	assert_eq(Snackbar.current(), urgent, "urgent replaces the current one")
	assert_true(first._leaving, "which leaves")


func test_the_lanes_never_overlap() -> void:
	var bar := Snackbar.say("Bookmark removed", "Undo", func() -> void: pass)
	var note := Notice.say("Link copied", &"good")
	await wait_process_frames(3)
	assert_false(bar.get_global_rect().intersects(note.get_global_rect()), "bottom lane and top lane")
	assert_gt(bar.get_global_rect().position.y, note.get_global_rect().end.y)


func test_clear_all_clears_both_lanes() -> void:
	Snackbar.say("Bookmark removed")
	Notice.say("Link copied")
	Notice.from_source("Plaza", "Hello")
	Snackbar.clear_all()
	assert_null(Snackbar.current())
	assert_eq(Notice.notices().size(), 0)


func test_snackbars_queue_and_urgent_ones_replace() -> void:
	var first := Snackbar.say("One")
	var second := Snackbar.say("Two")
	assert_eq(Snackbar.current(), first, "one at a time")
	assert_false(second.is_inside_tree(), "the next waits")
	var urgent := Snackbar.say("Now", "", Callable(), Snackbar.SHORT, true)
	assert_eq(Snackbar.current(), urgent, "urgent replaces at once")
	assert_false(UiStack.close_top(), "Back does not close a snackbar")
	urgent.leave()
	await wait_process_frames(1)
	Motion.finish_now(urgent)
	await wait_until(func() -> bool: return Snackbar.current() == second, 2.0)
	assert_eq(Snackbar.current(), second, "then the queue goes on")


func test_snackbar_action_and_placement() -> void:
	var undone := [false]
	UiStack.bottom_clearance = 120.0
	var bar := Snackbar.say("Bookmark removed", "Undo", func() -> void: undone[0] = true)
	await wait_process_frames(2)
	Motion.finish_now(bar)
	var area := bar.get_parent_control().size
	assert_almost_eq(bar.get_rect().end.y, area.y - Ui.dp(Snackbar.MARGIN) - 120.0, 1.0, "above the thumb cluster")
	assert_almost_eq(bar.get_rect().get_center().x, area.x / 2.0, 1.0, "centred")
	assert_gte(bar.action_button.get_combined_minimum_size().y, Ui.MIN_TOUCH - 0.5)
	bar.action_button.pressed.emit()
	assert_true(undone[0], "the action runs")
	assert_false(bar.is_open(), "and the snackbar leaves")
	UiStack.bottom_clearance = 0.0


func test_the_same_notice_again_counts_up() -> void:
	var a := Notice.from_source("Debug space", "Hi Ken, this toast is only for you")
	var b := Notice.from_source("Debug space", "Hi Ken, this toast is only for you")
	assert_eq(a, b, "one card")
	assert_eq(Notice.notices().size(), 1)
	assert_eq(a.count_label.text, "×2")
	assert_true(a.count_label.visible)
	var other := Notice.from_source("Plaza", "Hi Ken, this toast is only for you")
	assert_ne(other, a, "the same words from another space are another notice")


func test_older_notices_wait_behind_the_newest() -> void:
	var first := Notice.from_source("Debug space", "Toast 1 of 3")
	var second := Notice.from_source("Debug space", "Toast 2 of 3")
	var third := Notice.from_source("Debug space", "Toast 3 of 3")
	await wait_process_frames(3)
	assert_false(third.behind, "the newest in front")
	for n: Notice in [first, second]:
		assert_true(n.behind, "%s waits behind it" % n.label.text)
		assert_true(n._life.paused, "its time stands still")
		assert_eq(n.mouse_filter, Control.MOUSE_FILTER_IGNORE, "taps go to the front one")
	assert_lt(first.size.x, second.size.x, "each step back is narrower")
	assert_gt(first.get_rect().end.y, second.get_rect().end.y, "and peeks out further")
	assert_eq(third.drag_close_direction(), Vector2.RIGHT)
	assert_eq(second.drag_close_direction(), Vector2.ZERO, "only the front one swipes away")
	third._gone()
	await wait_process_frames(3)
	assert_false(second.behind, "the next one comes forward")
	assert_false(second._life.paused)
	assert_gte(second._life.time_left, Snackbar.SHORT - 0.1, "with time to read it")
	assert_true(first.behind)


func test_placing_the_front_notice_never_loops() -> void:
	# A crash on the phone after a few toasts: each placing of the front one
	# queued a re-stack, whose placing queued another, until the message
	# queue ran out. Placing it again where it already is queues nothing.
	var notes: Array[Notice] = []
	for i in 3:
		notes.append(Notice.from_source("Debug space", "Toast %d of 3" % (i + 1)))
	await wait_process_frames(3)
	var front: Notice = Notice.notices()[0]
	for i in 5:
		front._place()
	assert_false(Notice._restack_queued, "no re-stack for a notice that did not move")
	notes[0]._gone()
	notes[1]._gone()
	assert_true(Notice._restack_queued, "two leaving: one re-stack queued")
	await wait_process_frames(2)
	assert_false(Notice._restack_queued)
	assert_eq(Notice.notices().size(), 1)
	assert_false(Notice.notices()[0].behind)
