extends GutTest
## Device session 1 (v0.4.0): notices stack instead of filling the top of
## a phone, a name tag's words sit in the middle of its card (the NPC line
## and its chip centred together), a speech bubble sits over the tag, and
## a pane's rows wrap instead of pushing its sheet off the screen.

const TOASTS := {
	"format": "webspace-pane/1", "title": "Toast lab",
	"blocks": [
		{"text": "The room sends each visitor 2 toasts a second."},
		{"row": [
			{"button": "Toast me", "name": "me"},
			{"button": "Toast everyone", "name": "all", "style": "plain"},
			{"button": "Chat line", "name": "chat", "style": "plain"},
			{"button": "Portal card", "name": "portal", "style": "plain"},
		], "gap": "sm"},
	],
}


class Source:
	extends RefCounted
	var state := {visible = true, data = {}, personal = false}

	func pane_state(_name: String) -> Dictionary:
		return state

	func my_vars() -> Dictionary:
		return {}

	func press_pane(_pane: String, _button: String, _value: String) -> bool:
		return true

	func status_note() -> String:
		return ""


func after_each() -> void:
	Snackbar.clear_all()


func test_the_same_notice_again_counts_up() -> void:
	var a := Snackbar.from_source("Debug space", "Hi Ken, this toast is only for you")
	var b := Snackbar.from_source("Debug space", "Hi Ken, this toast is only for you")
	assert_eq(a, b, "one card")
	assert_eq(Snackbar.notices().size(), 1)
	assert_eq(a.count_label.text, "×2")
	assert_true(a.count_label.visible)
	var other := Snackbar.from_source("Plaza", "Hi Ken, this toast is only for you")
	assert_ne(other, a, "the same words from another space are another notice")


func test_older_notices_wait_behind_the_newest() -> void:
	var first := Snackbar.from_source("Debug space", "Toast 1 of 3")
	var second := Snackbar.from_source("Debug space", "Toast 2 of 3")
	var third := Snackbar.from_source("Debug space", "Toast 3 of 3")
	await wait_process_frames(3)
	assert_false(third.behind, "the newest in front")
	for n: Snackbar in [first, second]:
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
	var notes: Array[Snackbar] = []
	for i in 3:
		notes.append(Snackbar.from_source("Debug space", "Toast %d of 3" % (i + 1)))
	await wait_process_frames(3)
	var front: Snackbar = Snackbar.notices()[0]
	for i in 5:
		front._place()
	assert_false(Snackbar._restack_queued, "no re-stack for a notice that did not move")
	notes[0]._gone()
	notes[1]._gone()
	assert_true(Snackbar._restack_queued, "two leaving: one re-stack queued")
	await wait_process_frames(2)
	assert_false(Snackbar._restack_queued)
	assert_eq(Snackbar.notices().size(), 1)
	assert_false(Snackbar.notices()[0].behind)


func test_a_name_tag_card_holds_both_lines() -> void:
	var tag := NameTag.new()
	add_child_autofree(tag)
	tag.set_lines("Ada", "NPC · Talk")
	var card := tag.card_rect()
	var name_h := NameTag.line_m(NameTag.NAME_PX)
	var line_h := NameTag.line_m(NameTag.LINE_PX)
	var name_y := tag.name_label.position.y
	assert_gte(card.end.y, name_y + name_h * 0.5 + NameTag.PAD.y - 0.001, "over the name's whole line")
	assert_lte(card.position.y, -line_h * 0.5 - NameTag.PAD.y + 0.001, "under the second line")
	assert_almost_eq(name_y - tag.line_label.position.y, NameTag.line_drop(), 0.0001)
	assert_almost_eq(tag.line_label.position.y, 0.0, 0.0001, "the bottom line at the tag's height: it grows up, off the head")
	assert_gt(NameTag.line_drop(), (name_h + line_h) * 0.5 - 0.02, "the lines don't run into each other")


func test_an_npc_line_and_its_chip_centre_together() -> void:
	var tag := NameTag.new()
	add_child_autofree(tag)
	tag.set_lines("Ada", "NPC · Talk")
	var plain := tag.card_rect().size.x
	tag.lead = 0.1
	assert_almost_eq(tag.line_label.position.x, 0.05, 0.0001, "the text moves right by half the chip's room")
	assert_almost_eq(tag.card_rect().size.x, plain + 0.1, 0.0001, "the card makes room for the chip once")


func test_a_bubble_goes_over_the_tag() -> void:
	var tag := NameTag.new()
	add_child_autofree(tag)
	tag.rest_at(2.0)
	tag.set_lines("Ada", "NPC · Talk")
	var top := tag.top_y()
	assert_gt(top, 2.0, "the card's top is over the name")
	tag.scale = Vector3.ONE * 2.0
	assert_almost_eq(tag.top_y() - 2.0, (top - 2.0) * 2.0, 0.0001, "and grows with the tag")


func test_a_row_too_wide_for_the_sheet_wraps() -> void:
	var r := SpacePanes.parse_document(JSON.stringify(TOASTS).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	var m := PaneModel.make("toasts", Source.new())
	m.set_document(r.document)
	var view := PaneDocumentView.make(m, true)
	var box := Control.new()
	box.size = Vector2(Ui.dp(UiTokens.SIDE_SHEET_COMPACT) - Ui.dp(UiTokens.SPACE_XL) * 2.0, 600)
	add_child_autofree(box)
	box.add_child(view)
	await wait_process_frames(3)
	var rows: Array = []
	for c in view.find_children("*", "Container", true, false):
		if c is WrapRow:
			rows.append(c)
	assert_eq(rows.size(), 1)
	assert_lte(view.get_combined_minimum_size().x, box.size.x, "no wider than the sheet")
	assert_gt((rows[0] as WrapRow).lines.size(), 1, "the four buttons take two lines")


func test_a_row_that_fits_shares_like_an_hbox() -> void:
	var widths := [[0.75, 40.0], [0.25, 20.0]]
	var wrap := B.wrap_row(&"Snug")
	var hbox := B.hbox(&"Snug")
	for box: Container in [wrap, hbox]:
		for w: Array in widths:
			var c := Control.new()
			c.custom_minimum_size = Vector2(w[1], 10)
			c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			c.size_flags_stretch_ratio = w[0]
			box.add_child(c)
		box.size = Vector2(400, 10)
		add_child_autofree(box)
	await wait_process_frames(2)
	for i in widths.size():
		var a: Rect2 = wrap.get_child(i).get_rect()
		var b: Rect2 = hbox.get_child(i).get_rect()
		assert_almost_eq(a.position.x, b.position.x, 0.5, "child %d starts in the same place" % i)
		assert_almost_eq(a.size.x, b.size.x, 0.5, "child %d is as wide" % i)
	assert_eq(wrap.lines.size(), 1)
