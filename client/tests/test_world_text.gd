extends GutTest
## v0.3.1 M19.15–M19.16: text in the world stays readable near and far
## (WorldText), speech bubbles wrap to three lines and fade past their
## range, and people fade out right in front of the camera.


func _camera(at: Vector3) -> Camera3D:
	var vp := SubViewport.new()
	vp.size = Vector2i(860, 400)
	add_child_autofree(vp)
	var cam := Camera3D.new()
	cam.fov = 70.0
	vp.add_child(cam)
	cam.position = at
	cam.current = true
	return cam


func test_text_keeps_its_size_while_it_reads_well() -> void:
	var cam := _camera(Vector3.ZERO)
	var line := 0.192  # a name tag
	assert_almost_eq(WorldText.scale_for(line, 4.0, cam, 400.0), 1.0, 1e-3, "a few metres: its own size")
	var far := WorldText.scale_for(line, 25.0, cam, 400.0)
	assert_gt(far, 1.0, "far: grown to stay readable")
	var per_m := 400.0 / (2.0 * 25.0 * tan(deg_to_rad(35.0)))
	assert_almost_eq(line * per_m * far, Ui.dp(WorldText.MIN_DP), 0.01, "exactly the smallest size")
	var close := WorldText.scale_for(line, 0.3, cam, 400.0)
	assert_lt(close, 1.0, "right in front: no bigger than MAX_DP")


func test_fit_scales_a_node_for_its_camera() -> void:
	var cam := _camera(Vector3.ZERO)
	var tag := Node3D.new()
	cam.get_parent().add_child(tag)
	tag.position = Vector3(0, 0, -30)
	var dist := WorldText.fit(tag, 0.192, cam)
	assert_almost_eq(dist, 30.0, 1e-3)
	assert_gt(tag.scale.x, 1.0)


func test_fades() -> void:
	assert_eq(WorldText.fade(10.0, 20.0, 25.0), 1.0)
	assert_almost_eq(WorldText.fade(22.5, 20.0, 25.0), 0.5, 1e-3)
	assert_eq(WorldText.fade(30.0, 20.0, 25.0), 0.0)
	assert_eq(WorldText.near_alpha(0.5), 0.0, "0.5 m: gone")
	assert_eq(WorldText.near_alpha(1.2), 1.0, "1.2 m: all there")
	assert_eq(WorldText.near_alpha(3.0), 1.0, "3 m: all there")
	assert_almost_eq(WorldText.near_alpha(0.85), 0.5, 1e-3, "fading between")


func test_people_fade_in_front_of_the_camera() -> void:
	var cam := _camera(Vector3(0, RemoteAvatar.BODY_MID, 0))
	var av := RemoteAvatar.new()
	av.setup(2, "Bo", "builtin:bo")
	cam.get_parent().add_child(av)
	av.lod_viewer = cam
	for z: float in [3.0, 0.5]:
		av.position = Vector3(0, 0, -z)
		av._fit_to_camera()
		if z == 3.0:
			assert_eq(av.near_alpha, 1.0, "3 m: solid")
			assert_true(av.visual.visible)
		else:
			assert_eq(av.near_alpha, 0.0, "0.5 m: gone")
			assert_false(av.visual.visible, "not drawn at all")
			assert_false(av.tags.visible)
	av.position = Vector3(0, 0, -0.85)
	av._fit_to_camera()
	assert_almost_eq(av.near_alpha, 0.5, 0.01)
	assert_true(av.visual.visible)


func test_bubbles_wrap_to_three_lines_and_fade_past_range() -> void:
	var long := SpeechBubble.fit("word ".repeat(200))
	assert_true(long.ends_with("…"))
	assert_lte(SpeechBubble._lines(long), 3)
	var cam := _camera(Vector3.ZERO)
	var b := SpeechBubble.new()
	b.viewer = cam
	cam.get_parent().add_child(b)
	b.position = Vector3(0, 0, -10)
	b.say("Hi, welcome to the plaza!")
	assert_almost_eq(b.label.modulate.a, 1.0, 1e-3, "in range")
	b.position = Vector3(0, 0, -(b.range_m + SpeechBubble.RANGE_FADE_M + 1.0))
	b._update()
	assert_eq(b.label.modulate.a, 0.0, "past its range: faded out")
	assert_gt(b.scale.x, 1.0, "far: grown to stay readable")
