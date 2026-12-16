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


## Android review B7: split screen and pop-up windows.
func test_half_screen_window_gets_only_its_own_insets() -> void:
	var screen := Rect2(0, 0, 1080, 2400)
	var safe := Rect2(0, 120, 1080, 2400 - 120 - 60)  # status bar on top, gesture bar below
	var top_half := Rect2(0, 0, 1080, 1180)
	var m := SafeArea.compute_in_window(safe, screen, top_half, Vector2(1080, 1180), 24.0)
	assert_eq(m.y, 120.0, "the status bar is in the top window")
	assert_eq(m.w, 0.0, "the gesture bar is not: the bottom edge is the split line")
	assert_eq(m.x, 24.0, "left edge is on the screen edge: rounded-corner floor")
	var bottom_half := Rect2(0, 1220, 1080, 1180)
	m = SafeArea.compute_in_window(safe, screen, bottom_half, Vector2(540, 590), 24.0)
	assert_eq(m.y, 0.0, "no status bar inside the bottom window")
	assert_eq(m.w, 30.0, "60 px gesture bar at half scale")
	var full := SafeArea.compute_in_window(safe, screen, screen, Vector2(1080, 2400), 24.0)
	var old := SafeArea.compute(safe, screen.size, screen.size, Vector2(1080, 2400), 24.0)
	assert_eq(full, old, "a full-screen window is unchanged")
	var popup := Rect2(200, 600, 600, 800)
	assert_eq(SafeArea.compute_in_window(safe, screen, popup, Vector2(600, 800), 24.0), Vector4.ZERO,
		"a pop-up window in the middle needs no insets")
