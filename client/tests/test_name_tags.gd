extends GutTest
## Name tags on a dark card drawn over the world, fading out past 14 m unless
## the person spoke lately, lifted apart when they would overlap; NPCs have one
## tag with "NPC · <prompt>"; chat lines over the world get their own backing.


func _camera() -> Camera3D:
	var cam := Camera3D.new()
	add_child_autofree(cam)
	cam.current = true
	cam.global_position = Vector3(0, 1.6, 0)
	return cam


func _person(id: int, name_: String, at: Vector3) -> RemoteAvatar:
	var a := RemoteAvatar.new()
	a.setup(id, name_, "builtin:ada")
	add_child_autofree(a)
	a.global_position = at
	return a


func test_the_card_fits_the_lines() -> void:
	var tag := NameTag.new()
	add_child_autofree(tag)
	tag.set_lines("Ada", "")
	var one := tag.card_rect()
	tag.set_lines("Ada", "Moderator of this server")
	var two := tag.card_rect()
	assert_gt(two.size.y, one.size.y, "a second line makes it taller")
	assert_gt(two.size.x, one.size.x, "and as wide as the longer line")
	assert_true(tag.name_label.no_depth_test and tag.line_label.no_depth_test, "drawn over the world")


func test_tags_fade_out_far_away_unless_they_spoke() -> void:
	var cam := _camera()
	var near := _person(1, "Bo", Vector3(0, 0, -6))
	var far := _person(2, "Cy", Vector3(0, 0, -20))
	for a: RemoteAvatar in [near, far]:
		a.lod_viewer = cam
		a._fit_to_camera()
	assert_almost_eq(near.tags.alpha, 1.0, 0.01, "6 m: shows")
	assert_false(far.tags.visible, "20 m: hidden")
	far.say("over here!")
	far._fit_to_camera()
	assert_true(far.tags.visible, "talking: shows again")


func test_overlapping_tags_are_lifted_apart() -> void:
	var cam := _camera()
	var front := _person(1, "Ada", Vector3(0, 0, -5))
	var back := _person(2, "Bo", Vector3(0.1, 0, -7))
	for a: RemoteAvatar in [front, back]:
		a.lod_viewer = cam
		a._fit_to_camera()
	await wait_process_frames(1)
	TagStack.layout(cam, get_viewport().get_visible_rect().size.y)
	assert_eq(front.tags.lift, 0.0, "the nearest keeps its place")
	assert_gt(back.tags.lift, 0.0, "the one behind goes above it")


func test_an_npc_has_one_tag_with_its_role() -> void:
	var npc := NpcAvatar.new()
	npc.setup_npc("mabel", "Mabel", "builtin:cy", "Talk")
	add_child_autofree(npc)
	assert_eq(npc.name_tag.text, "Mabel")
	assert_eq(npc.role_tag.text, "NPC · Talk", "what pressing does, on the same card")
	assert_eq(npc.tags.get_parent(), npc)
	assert_gt(npc.tags.card_rect().size.x, npc.tags._width(npc.role_tag), "room for the chip")


func test_chat_lines_draw_on_a_backing() -> void:
	var log := ChatLog.new()
	add_child_autofree(log)
	log.size = Vector2(400, 200)
	log.add(ChatLine.make({who = "Ada", text = "anyone selling pumpkins?", key = "k1", mention = false}, true)).visible = true
	await wait_process_frames(2)
	assert_true(log.has_theme_stylebox(&"panel", &"ChatLineBacking"), "the theme has the backing")
	assert_gt(ChatLog._words_width(log.box.get_child(0)), 0.0, "as wide as the words")
	log.set_world_light(0.0)
	log.queue_redraw()
	await wait_process_frames(1)
	assert_almost_eq(log.self_modulate.a, ChatLog.BACKING_NIGHT, 0.01, "lighter at night")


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
	tag.set_icon(&"bot", Color.WHITE)
	var room := tag._icon_m() * (1.0 + NameTag.ICON_GAP)
	assert_almost_eq(tag.line_label.position.x, room * 0.5, 0.0001, "the text moves right by half the icon's room")
	assert_almost_eq(tag.card_rect().size.x, plain + room, 0.0001, "the card makes room for the icon once")
	tag.set_icon(&"")
	assert_almost_eq(tag.card_rect().size.x, plain, 0.0001, "and takes it back")


func test_a_bubble_goes_over_the_tag() -> void:
	var tag := NameTag.new()
	add_child_autofree(tag)
	tag.rest_at(2.0)
	tag.set_lines("Ada", "NPC · Talk")
	var top := tag.top_y()
	assert_gt(top, 2.0, "the card's top is over the name")
	tag.scale = Vector3.ONE * 2.0
	assert_almost_eq(tag.top_y() - 2.0, (top - 2.0) * 2.0, 0.0001, "and grows with the tag")
