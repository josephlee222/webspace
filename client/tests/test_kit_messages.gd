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
