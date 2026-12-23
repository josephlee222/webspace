extends GutTest
## The free area. Open sheets tell UiStack what they cover; notices find a spot
## in the free area's top lane (beside the phone's bar, under the stat chips,
## under newer notices); prompts centre in it; pills sit in a row above the
## thumb cluster. Personal panes keep their pill only near where they opened
## and tell the room when the visitor leaves; a press from too far says Move
## closer; pane sheets show a cue for more below; a countdown row aligns to the
## top; Keyboard shortcuts needs a keyboard; Auto UI size steps up on laptops.

const LOGIC := {
	"format": "webspace-logic/1",
	"npcs": {"greeter": {"at": [0, 0, 2], "name": "Mabel", "avatar": "builtin:cy", "prompt": "Talk", "range": 3}},
	"panes": {
		"chat": {"document": "panes/chat.json", "style": "dialogue", "npc": "greeter"},
		"field": {"document": "panes/field.json"},
	},
}


class PressSpy:
	extends SpaceLogic
	var presses: Array = []

	func press_pane(pane: String, button: String, value := "") -> bool:
		presses.append([pane, button, value])
		return true


class FakeApp:
	extends Node
	var avatar: Node3D
	var mouse_look := MouseLook.new()
	var presence: Object = null


func after_each() -> void:
	UiStack.top_clearance = 0.0
	UiStack.notice_top = -1.0
	UiStack.notice_blockers = []
	Snackbar.clear_all()


func _holder(size: Vector2) -> Control:
	var vp := SubViewport.new()
	vp.size = Vector2i(size)
	vp.disable_3d = true
	add_child_autofree(vp)
	var holder := Control.new()
	holder.size = size
	vp.add_child(holder)
	return holder


func test_open_sheets_take_their_edge_from_the_free_area() -> void:
	var holder := _holder(Vector2(1280, 800))
	UiStack.top_clearance = 60.0
	assert_eq(UiStack.free_area(Vector2(1280, 800)), Rect2(0, 60, 1280, 740), "all of it under the bar")
	var sheet := Sheet.new()
	sheet.edge = Sheet.Edge.RIGHT
	holder.add_child(sheet)
	sheet.open()
	Motion.finish_now(sheet)  # where it settles, not where its slide-in is
	await wait_process_frames(2)
	var free := UiStack.free_area(Vector2(1280, 800))
	assert_almost_eq(free.end.x, sheet.get_rect().position.x - Ui.dp(UiTokens.SPACE_MD), 1.0,
		"ends a margin left of the side panel")
	sheet.close()
	assert_eq(UiStack.free_area(Vector2(1280, 800)).size.x, 1280.0, "closing gives it back at once")
	sheet.open()
	Motion.finish_now(sheet)
	assert_lt(UiStack.free_area(Vector2(1280, 800)).size.x, 1280.0)
	sheet.drag_released(Vector2(sheet.size.x * 0.8, 0), Vector2.ZERO)
	assert_false(sheet.is_open(), "swiped away")
	assert_eq(UiStack.free_area(Vector2(1280, 800)).size.x, 1280.0, "and so does a swipe")
	var node := Node.new()
	add_child(node)
	UiStack.cover(node, 0.0, 0.0, 300.0)
	assert_eq(UiStack.free_area(Vector2(400, 800)).end.y, 500.0, "a bottom sheet takes the bottom")
	node.free()
	assert_eq(UiStack.free_area(Vector2(400, 800)).end.y, 800.0, "a freed sheet takes nothing")


func _line(_w: float) -> float:
	return 40.0


func test_a_notice_sits_beside_the_bar_when_the_row_has_room() -> void:
	var bar: Array[Rect2] = [Rect2(12, 8, 40, 40), Rect2(60, 8, 120, 40), Rect2(188, 8, 40, 40)]
	var stats: Array[Rect2] = [Rect2(12, 56, 220, 32)]
	var r := NoticeLane.place(Rect2(12, 56, 450, 300), 8.0, bar + stats, 200.0, 260.0, _line, 8.0)
	assert_eq(r.position.y, 8.0, "in the top row")
	assert_gte(r.position.x, 236.0, "clear of the bar's buttons")
	assert_lte(r.end.x, 462.0, "inside the free area")
	# A narrow free area: no room beside the bar or the chips, so under both.
	r = NoticeLane.place(Rect2(12, 56, 300, 300), 8.0, bar + stats, 200.0, 260.0, _line, 8.0)
	assert_gte(r.position.y, 96.0, "under the stat chips")
	for b in bar + stats:
		assert_false(r.intersects(b), "covers nothing: %s" % b)


func test_a_long_notice_goes_under_a_score_bar() -> void:
	var bar: Array[Rect2] = [Rect2(490, 8, 300, 36)]
	var tall := func(w: float) -> float: return ceilf(900.0 / w) * 20.0 + 20.0  # as wrapped text is
	var r := NoticeLane.place(Rect2(12, 0, 1256, 700), 8.0, bar, 200.0, 460.0, tall, 8.0)
	assert_eq(r.position, Vector2(12, 8), "beside it where it reads well")
	r = NoticeLane.place(Rect2(12, 0, 760, 700), 8.0, bar, 200.0, 760.0, tall, 8.0)
	assert_eq(r.position.y, 8.0)
	bar = [Rect2(240, 8, 300, 36)]
	r = NoticeLane.place(Rect2(12, 0, 756, 700), 8.0, bar, 200.0, 740.0, tall, 8.0)
	assert_gte(r.position.y, 52.0, "under it, not one word a line")
	assert_eq(r.size.x, 740.0)


func test_notices_stay_left_of_an_open_panel_and_off_the_chips() -> void:
	var holder := _holder(Vector2(844, 390))
	UiStack.top_clearance = 48.0
	var host := UiStack.host(UiStack.Layer.SNACKBAR)
	var sheet := Sheet.new()
	sheet.edge = Sheet.Edge.RIGHT
	holder.add_child(sheet)
	sheet.open()
	UiStack.notice_top = 8.0
	var chips: Array[Rect2] = [Rect2(12, 8, 230, 40), Rect2(12, 56, 220, 32)]
	UiStack.notice_blockers = chips
	var a := Notice.post("Ada switched the fountain on")
	var b := Notice.post("This space saves your progress. Back up your identity so you can't lose it.")
	await wait_seconds(Motion.STANDARD + 0.3)  # done dropping in
	var panel_x := UiStack.free_area(host.size).end.x
	for n: Notice in [a, b]:
		assert_lte(n.get_rect().end.x, panel_x + 0.5, "left of the panel")
		for c in chips:
			assert_false(n.get_rect().intersects(c), "not on the bar or the chips")
	assert_true(a.behind, "the older notice waits behind the newer one")
	assert_lte(a.get_rect().end.y - b.get_rect().end.y, Ui.dp(Notice.PEEK) + 0.5, "only its edge shows")
	sheet.close()


func test_a_notice_moves_off_what_came_while_it_dropped_in() -> void:
	Notice.clear_all()
	UiStack.notice_top = 8.0
	var n := Notice.post("Get to the ring!")
	await wait_process_frames(2)
	assert_true(Motion.is_animating(n) or Motion.reduce_motion, "on its way in")
	var bar: Array[Rect2] = [Rect2(n.get_rect().position, Vector2(300, 36))]
	UiStack.notice_blockers = bar
	await wait_seconds(Motion.STANDARD + 0.3)
	assert_false(n.get_rect().intersects(bar[0]), "clear of the score bar")
	Notice.clear_all()


func test_pills_sit_in_a_row_above_the_cluster() -> void:
	var jump := _sized(Vector2(64, 64))
	var talk := _sized(Vector2(48, 48))
	var pill := _sized(Vector2(100, 48))
	var pane_pill := _sized(Vector2(90, 48))
	for c in [pill, pane_pill]:
		c.set_meta(HudLayout.ABOVE_THUMB, true)
	var shown: Array[Control] = [jump, talk, pill, pane_pill]
	ThumbCluster.arrange(shown, Vector2(800, 400), 8.0)
	assert_eq(pill.get_rect().end, Vector2(800, 400 - 64 - 8), "first pill: right edge at the corner, above the cluster")
	assert_eq(pane_pill.position.y, pill.position.y, "the next one beside it, in the same row")
	assert_eq(pane_pill.get_rect().end.x, pill.position.x - 8.0)
	ThumbCluster.arrange(shown, Vector2(800, 400), 8.0, 650.0)
	assert_lt(pane_pill.position.y, pill.position.y, "no room in the row: one row up")
	for c in shown:
		c.free()


func _sized(s: Vector2) -> Control:
	var c := Control.new()
	c.custom_minimum_size = s
	return c


func test_the_prompt_centres_in_the_free_area() -> void:
	var hud := InteractHud.new()
	_holder(Vector2(1000, 500)).add_child(hud)
	await wait_process_frames(1)
	hud.chip.visible = true
	hud.chip.text = "Switch the fountain"
	var node := Node.new()
	add_child_autofree(node)
	UiStack.cover(node, 0.0, 400.0)
	hud._place()
	var free := UiStack.free_area(hud.size)
	assert_almost_eq(hud.chip.get_rect().get_center().x, free.get_center().x, 1.0, "in the middle of what is left")
	assert_lte(hud.chip.get_rect().end.x, 600.0, "never under the panel")
	UiStack.uncover(node)
	hud.button.free()  # the owner places it; here nobody did


func _panes(spy: PressSpy) -> AppPanes:
	var app := FakeApp.new()
	add_child_autofree(app)
	add_child_autofree(app.mouse_look)
	app.avatar = Node3D.new()
	app.add_child(app.avatar)
	var ap := AppPanes.new(app)
	add_child_autofree(ap)
	ap.logic = spy
	ap.panes = add_child_autofree(SpacePanes.new())
	ap.sheet = add_child_autofree(PaneSheet.new())
	ap.pill = add_child_autofree(RoundButton.new())
	ap.sheet.closed.connect(ap._on_sheet_closed)
	return ap


func _spy() -> PressSpy:
	var spy := PressSpy.new()
	add_child_autofree(spy)
	spy.use(LogicDef.parse(JSON.stringify(LOGIC)))
	spy.live = true
	return spy


func test_a_personal_pane_pill_shows_only_near_where_it_opened() -> void:
	var spy := _spy()
	var ap := _panes(spy)
	ap.app.avatar.position = Vector3(10, 0, 10)
	spy.personal = {"field": {visible = true, data = {}}}
	ap._check_personal()
	assert_true(ap.sheet.is_open(), "a personal pane opens by itself")
	ap.sheet.close()
	assert_eq(spy.presses, [["field", "close", ""]], "closing it tells the room")
	assert_true(ap.pill.visible, "the room keeps it: a pill to reopen it")
	assert_eq(ap.pill.text, "Field", "named after the pane")
	ap.app.avatar.position = Vector3(13, 0, 10)
	ap._check_personal_reach()
	assert_true(ap.pill.visible, "a few steps away: still there")
	ap.app.avatar.position = Vector3(40, 0, 10)  # walked off, or teleported
	ap._check_personal_reach()
	assert_false(ap.pill.visible, "far away: no pill")
	assert_eq(spy.presses.size(), 1, "close went out once")


func test_leaving_an_open_personal_pane_closes_it_and_tells_the_room() -> void:
	var spy := _spy()
	var ap := _panes(spy)
	spy.personal = {"field": {visible = true, data = {}}}
	ap._check_personal()
	assert_true(ap.sheet.is_open())
	ap.app.avatar.position = Vector3(0, 0, 50)
	ap._check_personal_reach()
	assert_false(ap.sheet.is_open(), "walked away: the sheet closes")
	assert_eq(spy.presses, [["field", "close", ""]], "and the room hears close")
	assert_false(ap.pill.visible)


func test_a_conversation_pill_is_named_after_the_npc() -> void:
	var spy := _spy()
	var ap := _panes(spy)
	spy.personal = {"chat": {visible = true, data = {}}}
	ap._check_personal()
	ap.sheet.close()
	assert_true(ap.pill.visible)
	assert_eq(ap.pill.text, "Mabel", "who you were talking to")
	assert_eq(ap.pill.icon_name, AppPanes.PILL.talk)


func test_a_press_from_too_far_says_move_closer() -> void:
	var p := PresenceSync.new()
	add_child_autofree(p)
	watch_signals(p)
	p._handle({type = "error", code = PresenceSync.ERROR_NOT_ALLOWED, message = PresenceSync.TOO_FAR_MESSAGE})
	assert_signal_emitted_with_parameters(p, "refused", [PresenceSync.TOO_FAR_MESSAGE])
	assert_signal_not_emitted(p, "notice", "not a chat line")
	var logic := AppLogic.new(Node.new())
	logic._on_refused(PresenceSync.TOO_FAR_MESSAGE)
	assert_eq(Notice.notices().size(), 1)
	assert_eq(Notice.notices()[0].label.text, "Move closer")
	logic.app.free()
	logic.free()


func test_a_pane_sheet_cues_more_below() -> void:
	var holder := _holder(Vector2(844, 390))
	var scroll := ScrollContainer.new()
	scroll.size = Vector2(300, 200)
	holder.add_child(scroll)
	var fade := ScrollFade.attach(scroll, &"sheet", true)
	var tall := Control.new()
	tall.custom_minimum_size = Vector2(280, 900)
	scroll.add_child(tall)
	await wait_process_frames(3)
	assert_true(fade.visible and fade.cue.visible, "more below: the cue shows")
	var was := scroll.scroll_vertical
	Motion.reduce_motion = true
	fade.page_down()
	Motion.reduce_motion = false
	assert_gt(scroll.scroll_vertical, was, "a tap scrolls down")
	scroll.scroll_vertical = 10000
	await wait_process_frames(3)
	assert_false(fade.visible, "at the end: gone")


func test_a_countdown_row_reads_from_the_top() -> void:
	assert_eq(PaneLayout.row_valign({children = [{kind = "heading"}, {kind = "countdown"}]}), "start")
	assert_eq(PaneLayout.row_valign({valign = "center", children = [{kind = "countdown"}]}), "center", "its own wins")
	assert_eq(PaneLayout.row_valign({children = [{kind = "text"}, {kind = "button"}]}), "")


func test_keyboard_shortcuts_needs_a_keyboard() -> void:
	var m := MenuModel.new()
	m.touch = false
	m.has_keys = false
	assert_false(m.shows(&"shortcuts"), "a tablet with a mouse and no keys")
	m.has_keys = true
	assert_true(m.shows(&"shortcuts"))


func test_auto_ui_size_steps_up_on_laptop_screens() -> void:
	assert_eq(Platform.ui_step_for(1366.0), Platform.LAPTOP_UI_STEP, "a 1366 px laptop")
	assert_eq(Platform.ui_step_for(1536.0), Platform.LAPTOP_UI_STEP, "1920 px at 125%")
	assert_eq(Platform.ui_step_for(1920.0), 1.0, "a desktop monitor")
	assert_eq(Platform.ui_step_for(0.0), 1.0, "unknown")
	assert_eq(UserSettings.auto_ui_scale(1.0, Platform.LAPTOP_UI_STEP), 1.1)
	assert_eq(UserSettings.auto_ui_scale(1.4, Platform.LAPTOP_UI_STEP), 1.5, "within the 1.5x top")
