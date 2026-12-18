extends GutTest
## Layout helpers (v0.3 M13-A): Inset, ContentColumn, Stack, Split,
## SizeSwitch and the B helpers that make them, at UI size 1 and 1.5.

var _vp: SubViewport


func before_each() -> void:
	Ui.set_ui_scale(1.0)
	_vp = SubViewport.new()
	_vp.size = Vector2i(1280, 800)
	add_child_autofree(_vp)


func after_all() -> void:
	Ui.set_ui_scale(1.0)


func _box(w: float, h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(w, h)
	return c


func _host(child: Control, rect := Rect2(0, 0, 1280, 800)) -> Control:
	child.position = rect.position
	child.size = rect.size
	_vp.add_child(child)
	return child


func test_inset_sides_follow_css_order() -> void:
	assert_eq(Inset.sides_dp(&"lg"), Vector4(16, 16, 16, 16))
	assert_eq(Inset.sides_dp([&"sm", &"lg"]), Vector4(8, 16, 8, 16))
	assert_eq(Inset.sides_dp([&"none", &"lg", &"xl"]), Vector4(0, 16, 20, 16))
	assert_eq(Inset.sides_dp([&"xs", &"sm", &"md", &"lg"]), Vector4(4, 8, 12, 16))
	assert_eq(Inset.sides_dp([&"p32", &"p40"]), Vector4(32, 40, 32, 40))


func test_inset_pads_its_child_and_follows_ui_size() -> void:
	var child := _box(10, 10)
	var inset: Inset = _host(B.inset(child, [&"sm", &"lg", &"xl", &"xs"]), Rect2(0, 0, 200, 100))
	await wait_process_frames(2)
	assert_eq(child.position, Vector2(4, 8), "left 4, top 8")
	assert_eq(child.size, Vector2(200 - 4 - 16, 100 - 8 - 20))
	Ui.set_ui_scale(1.5)
	await wait_process_frames(2)
	assert_eq(child.position, Vector2(6, 12), "1.5x")
	assert_eq(inset.get_theme_constant(&"margin_bottom"), 30)


func test_column_caps_and_centres() -> void:
	var child := _box(100, 50)
	var col: ContentColumn = _host(B.column(child, &"form"))
	await wait_process_frames(2)
	assert_eq(child.size.x, 680.0, "form width on a wide window")
	assert_eq(child.position.x, (1280.0 - 680.0) / 2.0, "centred")
	col.width_name = &"narrow"
	await wait_process_frames(2)
	assert_eq(child.size.x, 480.0)
	col.size.x = 500.0  # narrower than the cap: the gutters show
	await wait_process_frames(2)
	assert_eq(child.size.x, 500.0 - 2.0 * col.gutter())
	assert_gt(col.gutter(), 0.0)


func test_column_gutters_follow_size_class() -> void:
	_vp.size = Vector2i(400, 860)
	var child := _box(10, 10)
	var col: ContentColumn = _host(B.column(child, &"page"), Rect2(0, 0, 400, 860))
	await wait_process_frames(2)
	assert_eq(col.gutter(), float(UiTokens.GUTTERS[UiTokens.SizeClass.COMPACT]))
	assert_eq(child.size.x, 400.0 - 2.0 * UiTokens.GUTTERS[UiTokens.SizeClass.COMPACT])


func test_stack_overlays_and_aligns() -> void:
	var back := _box(10, 10)
	var badge := B.align(_box(20, 12), &"end", &"start")
	var mid := B.align(_box(30, 30))
	_host(B.stack([back, badge, mid]), Rect2(0, 0, 200, 100))
	await wait_process_frames(2)
	assert_eq(back.size, Vector2(200, 100), "fills")
	assert_eq(badge.position, Vector2(180, 0), "top right corner")
	assert_eq(badge.size, Vector2(20, 12))
	assert_eq(mid.position, Vector2(85, 35), "centred")


func test_split_side_by_side_then_stacked() -> void:
	var a := _box(50, 40)
	var b := _box(50, 60)
	var s: Split = _host(B.split(a, b, 0.25), Rect2(0, 0, 816, 300))
	await wait_process_frames(2)
	assert_true(s.is_side_by_side())
	assert_eq(a.size, Vector2(200, 300), "a quarter of (816 - 16)")
	assert_eq(b.position.x, 216.0)
	s.size = Vector2(400, 300)
	await wait_process_frames(2)
	assert_false(s.is_side_by_side(), "under 600 dp it stacks")
	assert_eq(a.size, Vector2(400, 40))
	assert_eq(b.position, Vector2(0, 56))
	assert_eq(s.get_combined_minimum_size().y, 40.0 + 16.0 + 60.0, "stacked: both heights")
	s.size = Vector2(816, 300)
	await wait_process_frames(2)
	assert_eq(s.get_combined_minimum_size().y, 60.0, "side by side: the taller part")


func test_by_size_shows_one_part() -> void:
	var phone := _box(1, 1)
	var desk := _box(1, 1)
	var sw: SizeSwitch = _host(B.by_size(phone, null, desk))
	await wait_process_frames(2)
	assert_eq(sw.shown, UiTokens.SizeClass.EXPANDED)
	assert_true(desk.visible)
	assert_false(phone.visible)
	_vp.size = Vector2i(700, 900)  # medium: falls back to the compact part
	await wait_process_frames(2)
	assert_eq(sw.shown, UiTokens.SizeClass.MEDIUM)
	assert_true(phone.visible)
	assert_false(desk.visible)


func test_spacer_gap_align_aspect() -> void:
	var left := _box(10, 10)
	var right := _box(10, 10)
	var row := _host(B.hbox(&"Flush", [left, B.spacer(), right]), Rect2(0, 0, 300, 20))
	await wait_process_frames(2)
	assert_eq(right.position.x, 290.0, "pushed to the end")
	assert_eq(B.gap(&"xl").custom_minimum_size, Vector2(20, 20))
	var pic := _box(1, 1)
	_host(B.aspect(pic, 2.0), Rect2(0, 0, 300, 300))
	await wait_process_frames(2)
	assert_eq(pic.size, Vector2(300, 150))
	assert_eq(row.get_child_count(), 3)
