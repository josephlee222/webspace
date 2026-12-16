extends GutTest
## Mobile UI insets: notches, cutouts and rounded corners.


func test_no_cutout_gives_the_floor() -> void:
	var m := SafeArea.compute(Rect2(0, 0, 2400, 1080), Vector2(2400, 1080), Vector2(2400, 1080), Vector2(1280, 576), 24.0)
	assert_eq(m, Vector4(24, 24, 24, 24))


func test_cutout_is_scaled_to_ui_pixels() -> void:
	# Landscape phone, camera cutout on the left (120 px), gesture bar at the
	# bottom (48 px); the UI is rendered at half the screen resolution.
	var safe := Rect2(120, 0, 2400 - 120, 1080 - 48)
	var m := SafeArea.compute(safe, Vector2(2400, 1080), Vector2(2400, 1080), Vector2(1200, 540), 0.0)
	assert_almost_eq(m.x, 60.0, 0.01, "left cutout")
	assert_almost_eq(m.y, 0.0, 0.01)
	assert_almost_eq(m.z, 0.0, 0.01)
	assert_almost_eq(m.w, 24.0, 0.01, "gesture bar")
	var floored := SafeArea.compute(safe, Vector2(2400, 1080), Vector2(2400, 1080), Vector2(1200, 540), 24.0)
	assert_eq(floored, Vector4(60, 24, 24, 24), "the floor only raises small insets")


func test_unknown_safe_area_falls_back_to_the_floor() -> void:
	assert_eq(SafeArea.compute(Rect2(), Vector2(2400, 1080), Vector2(2400, 1080), Vector2(1280, 576), 16.0), Vector4(16, 16, 16, 16))


func test_children_are_inset() -> void:
	var holder := Control.new()
	holder.size = Vector2(1280, 720)
	add_child_autofree(holder)
	var s := SafeArea.new()
	holder.add_child(s)
	s.margins = Vector4(40, 10, 30, 20)
	s.offset_left = 40
	s.offset_top = 10
	s.offset_right = -30
	s.offset_bottom = -20
	var b := Button.new()
	s.add_child(b)
	b.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	assert_eq(b.get_global_rect().position, Vector2(40, 10))
	assert_eq(s.size, Vector2(1210, 690))
