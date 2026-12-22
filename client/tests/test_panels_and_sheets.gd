extends GutTest
## v0.3.1 M19-B: panels and sheets. Side panels start under the top bar,
## a phone held sideways gets side panels instead of tall bottom sheets,
## pane sheets keep pinned blocks in a footer, pane buttons have one main
## action per row, the People list puts you first and the nearest next,
## the person card steps back to it, and a conversation closes when you
## walk away.


class FakePresence:
	extends RefCounted
	var your_id := 1
	var people := FakePeople.new()


class FakePeople:
	extends RefCounted
	var far := {}

	func distance_to(id: int) -> float:
		return far.get(id, INF)

	func role_of(_id: int) -> String:
		return ""

	func is_muted(_id: int) -> bool:
		return false

	func is_blocked(_id: int) -> bool:
		return false


func after_each() -> void:
	UiStack.top_clearance = 0.0


func _viewport(size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	vp.disable_3d = true
	add_child_autofree(vp)
	return vp


func test_a_sideways_phone_gets_side_panels() -> void:
	var sideways := _viewport(Vector2i(844, 390))
	var upright := _viewport(Vector2i(390, 844))
	var desktop := _viewport(Vector2i(1280, 800))
	assert_true(Ui.is_phone_sideways(sideways))
	assert_false(Ui.is_phone_sideways(upright))
	assert_false(Ui.is_phone_sideways(desktop), "not a phone")
	assert_false(Sheet.bottom_fits(sideways), "too short for a bottom sheet")
	assert_true(Sheet.bottom_fits(upright))
	assert_false(Sheet.bottom_fits(desktop), "desktop sheets are side panels")


func test_side_panels_start_under_the_top_bar() -> void:
	var vp := _viewport(Vector2i(1280, 800))
	var holder := Control.new()
	holder.size = Vector2(1280, 800)
	vp.add_child(holder)
	var sheet := Sheet.new()
	sheet.edge = Sheet.Edge.RIGHT
	sheet.content.add_child(Text.line("Hello"))
	holder.add_child(sheet)
	UiStack.top_clearance = 120.0
	sheet.open()
	await wait_process_frames(3)
	assert_gte(sheet.position.y, 120.0, "below the bar, which stays usable")
	UiStack.top_clearance = 40.0
	await wait_process_frames(3)
	assert_lt(sheet.position.y, 120.0, "follows the bar when it moves")


func test_buttons_after_the_first_in_a_row_are_plain() -> void:
	var blocks := [
		{kind = "row", children = [
			{kind = "button", style = ""}, {kind = "button", style = ""}, {kind = "button", style = "warning"}]},
		{kind = "button", style = ""},
		{kind = "column", children = [{kind = "row", children = [
			{kind = "text"}, {kind = "button", style = ""}, {kind = "button", style = ""}]}]},
	]
	PaneLayout.default_button_styles(blocks)
	var row: Array = blocks[0].children
	assert_eq(row[0].style, "", "the first is the main action")
	assert_eq(row[1].style, "plain")
	assert_eq(row[2].style, "warning", "an own style stays")
	assert_eq(blocks[1].style, "", "alone on its line: the main action")
	var inner: Array = blocks[2].children[0].children
	assert_eq([inner[1].style, inner[2].style], ["", "plain"], "rows inside columns too")
	assert_eq(PaneLayout.button_look(row[0]), [&"filled", &"accent"])
	assert_eq(PaneLayout.button_look(row[1]), [&"outline", &"neutral"])
	assert_eq(PaneLayout.button_look(row[2]), [&"outline", &"danger"])
	assert_eq([PaneLayout.button_look(row[0], true), PaneLayout.button_look(row[1], true)],
		[[&"tonal", &"accent"], [&"tonal", &"accent"]], "an NPC's answers: one look for the row")
	assert_eq(PaneLayout.button_look(row[2], true), [&"outline", &"danger"], "a warning stays a warning")


func test_pinned_blocks_stay_in_the_sheet_footer() -> void:
	var r := SpacePanes.parse_document(JSON.stringify({"format": "webspace-pane/1", "title": "Shop", "blocks": [
		{"heading": "Shop"},
		{"text": "Seeds for sale"},
		{"row": [{"button": "Back", "name": "back"}, {"button": "Bye", "name": "bye"}], "pin": "bottom"},
	]}).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	var m := PaneModel.make("shop", null)
	m.set_document(r.document)
	assert_eq(m.sheet_blocks().map(func(b: Dictionary) -> String: return b.kind), ["text"],
		"the title heading and the pinned row are left out")
	assert_eq(m.sheet_blocks(true).map(func(b: Dictionary) -> String: return b.kind), ["row"])
	var bye: Dictionary = m.sheet_blocks(true)[0].children[1]
	assert_eq(bye.style, "plain", "Bye is the second button in its row")
	var sheet: PaneSheet = add_child_autofree(PaneSheet.new())
	sheet.show_model(m)
	await wait_process_frames(1)
	assert_not_null(sheet.footer_view, "a footer view for the pinned row")
	assert_true(sheet.footer.visible)
	assert_eq(sheet.footer_view.get_parent(), sheet.footer)
	var plain := PaneModel.make("plain", null)
	plain.set_document(SpacePanes.parse_document(JSON.stringify({"format": "webspace-pane/1",
		"blocks": [{"text": "Hi"}]}).to_utf8_buffer()).document)
	sheet.show_model(plain)
	await wait_process_frames(1)
	assert_null(sheet.footer_view, "nothing pinned: no footer")
	assert_false(sheet.footer.visible)


func test_people_are_you_first_then_the_nearest() -> void:
	var chat := ChatModel.new()
	var presence := FakePresence.new()
	presence.people.far = {2: 30.0, 3: 4.0, 4: 12.0, 5: 4.0, 6: INF, 7: 1.0, 8: 50.0}
	chat.presence = presence
	var users := []
	for i in range(8, 0, -1):  # join order, you last
		users.append({id = i, name = "Guest %d" % i, key = ""})
	chat.set_people(users)
	var ids := chat.people.map(func(p: Dictionary) -> int: return int(p.id))
	assert_eq(ids, [1, 7, 3, 5, 4, 2, 8, 6], "you, then by distance, ties by name, out of view last")
	watch_signals(chat)
	chat.reorder_people()
	assert_signal_not_emitted(chat, "people_changed", "same order: no rebuild")
	presence.people.far[8] = 0.5
	chat.reorder_people()
	assert_signal_emit_count(chat, "people_changed", 1)
	assert_eq(int(chat.people[1].id), 8, "walked up: second")


func test_the_person_card_steps_back_to_the_people_list() -> void:
	var chat := ChatModel.new()
	chat.set_people([{id = 1, name = "Ada", key = ""}, {id = 2, name = "Bo", key = ""}])
	var people: PeopleSheet = add_child_autofree(PeopleSheet.new())
	people.render(chat)
	var card: PersonCard = add_child_autofree(PersonCard.new(chat, people))
	card.show_person(2)
	assert_false(card.header.back_button.visible, "opened from the world: no way back")
	card.close()
	people.open()
	card.show_person(1)
	assert_true(card.header.back_button.visible, "picked in the list: a step into it")
	card.header.back.emit()
	assert_false(card.is_open(), "Back closes the card")
	assert_true(people.is_open(), "and shows the list again")
