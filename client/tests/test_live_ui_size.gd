extends GutTest
## The UI size changes while things are on the screen (Settings > UI size):
## sizes, icons and layouts follow. (`build.py screens` compares every phone
## screen resized live with one opened at that size.)


func before_each() -> void:
	Motion.reduce_motion = true


func after_each() -> void:
	Motion.reduce_motion = false
	Ui.set_ui_scale(1.0)


func test_sizes_and_icons_follow() -> void:
	var c := Control.new()
	B.size(c, 40.0, 20.0)
	add_child_autofree(c)
	var b := Button.new()
	B.icon(b, &"plus", 18.0)
	add_child_autofree(b)
	var t := TextureRect.new()
	B.icon(t, &"plus", 24.0)
	add_child_autofree(t)
	Ui.set_ui_scale(1.5)
	assert_eq(c.custom_minimum_size, Vector2(60, 30))
	assert_eq(b.icon.get_size(), Vector2(27, 27))
	assert_eq(t.texture.get_size(), Vector2(36, 36))
	B.icon(b, &"", 18.0)
	Ui.set_ui_scale(1.0)
	assert_null(b.icon, "no icon stays no icon")
	assert_eq(c.custom_minimum_size, Vector2(40, 20))


func test_a_size_that_changed_while_away_is_right_on_return() -> void:
	var c := Control.new()
	B.width(c, 100.0)
	add_child_autofree(c)
	remove_child(c)
	Ui.set_ui_scale(1.5)
	assert_eq(c.custom_minimum_size.x, 100.0, "nothing runs for a control off the tree")
	add_child(c)
	assert_eq(c.custom_minimum_size.x, 150.0)


func test_a_size_its_owner_set_since_is_left_alone() -> void:
	var c := Control.new()
	add_child_autofree(c)
	B.size(c, 10.0, 10.0)
	c.custom_minimum_size.x = 77.0
	Ui.set_ui_scale(1.5)
	assert_eq(c.custom_minimum_size, Vector2(77, 15))
	B.width(c, 10.0)
	assert_eq(c.custom_minimum_size.x, 15.0, "asked for again, it follows again")


func test_layouts_run_again_and_once_more_when_texts_have_settled() -> void:
	var view := _Counting.new()
	add_child_autofree(view)
	Bind.layout(view, view.place)
	view.size = Vector2(50, 50)
	assert_eq(view.times, 1, "resized")
	Ui.set_ui_scale(1.2)
	Ui.set_ui_scale(1.5)
	assert_eq(view.times, 3, "at once, each time")
	await wait_process_frames(2)
	assert_eq(view.times, 4, "and one last time")


func test_menu_icons_and_room_for_keys_follow() -> void:
	var made := MenuList.new()
	add_child_autofree(made)
	made.add_item(&"open", "Open", &"external-link", "Ctrl+O")
	made.add_item(&"grid", "Show grid", &"", "", false)
	Ui.set_ui_scale(1.5)
	var fresh := MenuList.new()
	add_child_autofree(fresh)
	fresh.add_item(&"open", "Open", &"external-link", "Ctrl+O")
	fresh.add_item(&"grid", "Show grid", &"", "", false)
	for id: StringName in [&"open", &"grid"]:
		assert_eq(made.item(id).icon.get_size(), fresh.item(id).icon.get_size(), String(id))
		assert_eq(made.item(id).get_combined_minimum_size(), fresh.item(id).get_combined_minimum_size(), String(id))


func test_an_open_emote_wheel_is_placed_again() -> void:
	var host := Control.new()
	host.size = Vector2(860, 400)
	add_child_autofree(host)
	var ring := RadialMenu.make(AppEmotes.EMOTES)
	host.add_child(ring)
	ring.open_at(Vector2(700, 300))
	var before := ring.buttons[0].size.x
	Ui.set_ui_scale(1.5)
	await wait_process_frames(2)
	assert_gt(ring.buttons[0].size.x, before)
	for b in ring.buttons:
		assert_true(Rect2(0, 0, 860, 400).grow(0.5).encloses(b.get_rect()), "%s is on screen" % b.name)


func test_names_the_theme_does_not_have_are_errors() -> void:
	Ui.color(&"background")
	assert_push_error("no palette colour background")
	var p := B.card(null, &"Crad")
	assert_push_error("no variation Crad")
	p.free()


class _Counting:
	extends Control
	var times := 0

	func place() -> void:
		times += 1
