extends GutTest
## 0.4.0 M26.24-M26.29: pictures of people and places. One Avatar (initial
## at INITIAL of the disc, or a portrait), PersonHeader, PictureCard,
## SectionHeader, and Tile's two forms with one chosen look.


func _portrait() -> Texture2D:
	var img := Image.create(8, 8, false, Image.FORMAT_RGB8)
	img.fill(Color.ORANGE)
	return ImageTexture.create_from_image(img)


func test_the_initial_grows_with_the_disc() -> void:
	for dp: float in [24.0, 32.0, 56.0, 80.0]:
		var a := Avatar.of("bo", "key-b", dp)
		add_child_autofree(a)
		await wait_process_frames(1)
		assert_almost_eq(a.size.x, Ui.dp(dp), 0.5, "%d dp across" % dp)
		assert_eq(a.letter, "B")
		assert_eq(int(a.size.y * Avatar.INITIAL), int(Ui.dp(dp) * Avatar.INITIAL), "the letter is 45%% of %d dp" % dp)
	assert_eq(Avatar.of("bo", "key-b").tint, Avatar.of("someone else", "key-b").tint, "the key picks the colour")


func test_a_portrait_shows_and_the_initial_stands_in() -> void:
	var a := Avatar.of("Ada", "", 56.0, _portrait())
	add_child_autofree(a)
	assert_not_null(a.texture, "the built-in avatar's portrait")
	a.texture = null
	assert_eq(a.letter, "A", "without one: the initial")
	assert_eq(PersonCard.portrait_of("builtin:ada"), AvatarCatalog.portrait(&"ada"))
	assert_null(PersonCard.portrait_of("https://example.com/me.glb"), "a custom avatar has none here")


func test_a_person_header_names_who_and_their_chips() -> void:
	var h := PersonHeader.new()
	add_child_autofree(h)
	assert_false(h.avatar.visible)
	assert_false(h.chips.visible)
	h.show_person("Mabel", "", _portrait())
	h.add_chip(StatusChip.make("NPC"))
	assert_eq(h.title, "Mabel")
	assert_true(h.avatar.visible)
	assert_true(h.chips.visible, "a chip shows the row")
	assert_lt(h.avatar.get_index(), h.title_label.get_parent().get_index(), "the avatar leads")


func test_a_picture_card_shows_its_place() -> void:
	var c := PictureCard.make("Plaza", "home.example", "2 h ago", Color.CORNFLOWER_BLUE)
	add_child_autofree(c)
	c.meta_tone = &"good"
	assert_eq(c.picture.initial, "P", "a cover until the picture comes")
	assert_eq(c.meta_label.theme_type_variation, UiTokens.text_type(&"caption", &"good"))
	c.picture_dp = 72.0
	assert_almost_eq(c.picture.custom_minimum_size.y, Ui.dp(72.0), 0.5)
	watch_signals(c)
	c.hero = false
	c.pressed.emit()
	assert_signal_emitted(c, "pressed")
	var bare := PictureCard.make("Gallery")
	autofree(bare)
	assert_false(bare.line_label.visible, "no line, no empty row")


func test_a_section_header_has_a_count_and_one_action() -> void:
	var opened := []
	var h := SectionHeader.make("Spaces on home", "", "See all", func() -> void: opened.append(true))
	add_child_autofree(h)
	assert_false(h.count_label.visible)
	h.count_line = "22 people here now"
	assert_true(h.count_label.visible)
	assert_eq(h.action_button.icon_alignment, HORIZONTAL_ALIGNMENT_RIGHT, "a chevron after the words")
	h.action_button.pressed.emit()
	assert_eq(opened, [true])


func test_card_tiles_pick_by_keys_and_show_the_choice() -> void:
	var grid := TileGrid.new()
	grid.size = Vector2(400, 400)
	add_child_autofree(grid)
	for id: StringName in [&"lawn", &"garden", &"island"]:
		grid.add_tile(Tile.card(id, String(id).capitalize(), "A line"))
	grid.selected_id = &"garden"
	await wait_process_frames(2)
	var garden := grid.tile(&"garden")
	assert_eq(garden.form, Tile.Form.CARD)
	assert_true(garden.button_pressed, "chosen: pressed, for screen readers")
	assert_eq(garden.name_label.theme_type_variation, UiTokens.text_type(&"body", &"accent"), "its name in the accent")
	assert_false(grid.tile(&"lawn").button_pressed)
	assert_eq(grid.columns, 2, "two card tiles to a row in 400 px")
	var island := grid.tile(&"island")
	assert_eq(garden.get_node(garden.focus_neighbor_right), island, "the arrows walk in reading order")
	assert_eq(island.get_node(island.focus_neighbor_top), grid.tile(&"lawn"), "and by rows")
	watch_signals(grid)
	island.pressed.emit()  # what Enter or gamepad A on the focused tile does
	assert_signal_emitted_with_parameters(grid, "chosen", [&"island"])
	assert_true(island.selected)
	assert_false(garden.selected, "one at a time")
	assert_false(garden.button_pressed)


func _holder(size: Vector2) -> Control:
	var h := Control.new()
	h.size = size
	add_child_autofree(h)
	return h


func test_thumbnail_rounds_crops_and_falls_back() -> void:
	var t := Thumbnail.make(Color.CORNFLOWER_BLUE, 16.0)
	t.size = Vector2(200, 100)
	_holder(Vector2(300, 200)).add_child(t)
	await wait_process_frames(1)
	var r := Ui.dp(16.0)
	assert_eq(t.radii(), Vector4(r, r, r, r))
	t.top_only = true
	assert_eq(t.radii(), Vector4(r, r, 0, 0), "a picture on top of a card")
	assert_eq((t.material as ShaderMaterial).get_shader_parameter(&"box_size"), Vector2(200, 100))
	t.loading = true
	assert_not_null(t.get_node_or_null(^"Skeleton"), "pulses while loading")
	var img := Image.create(100, 100, false, Image.FORMAT_RGBA8)
	t.texture = ImageTexture.create_from_image(img)
	assert_false(t.loading, "a picture ends loading")
	await wait_process_frames(1)
	assert_null(t.get_node_or_null(^"Skeleton"))
	var cover := t.picture_rects()
	assert_eq(cover[0], Rect2(0, 0, 200, 100), "cover fills the box")
	assert_eq(cover[1], Rect2(0, 25, 100, 50), "and crops the middle")
	t.fit = Thumbnail.Fit.CONTAIN
	var contain := t.picture_rects()
	assert_eq(contain[0], Rect2(50, 0, 100, 100), "contain fits inside")
