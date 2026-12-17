extends GutTest
## Motion system (plan M6.15).

var _saved_reduce := false


func before_each() -> void:
	_saved_reduce = Motion.reduce_motion
	Motion.reduce_motion = false


func after_each() -> void:
	Motion.reduce_motion = _saved_reduce


func _panel(at := Vector2(100, 200)) -> Control:
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(200, 120)
	host.add_child(p)
	p.position = at
	p.visible = false
	return p


func test_show_ends_visible_opaque_and_in_place() -> void:
	for kind in Motion.Kind.values():
		var p := _panel()
		var tween := Motion.show(p, kind)
		assert_true(p.visible, "visible at once (input is not blocked)")
		assert_true(Motion.is_animating(p))
		await tween.finished
		assert_true(p.visible)
		assert_almost_eq(p.modulate.a, 1.0, 0.001, "kind %d opaque" % kind)
		assert_eq(p.position, Vector2(100, 200), "kind %d at rest" % kind)
		assert_eq(p.scale, Vector2.ONE)


func test_hide_ends_hidden_and_restored() -> void:
	var p := _panel()
	p.visible = true
	var tween := Motion.hide(p, Motion.Kind.SLIDE_UP)
	await tween.finished
	assert_false(p.visible)
	assert_eq(p.modulate.a, 1.0, "modulate restored for the next show")
	assert_eq(p.position, Vector2(100, 200))


func test_leaving_is_shorter_than_entering() -> void:
	var p := _panel()
	var t0 := Time.get_ticks_msec()
	await Motion.show(p, Motion.Kind.FADE, 0.3).finished
	var enter := Time.get_ticks_msec() - t0
	t0 = Time.get_ticks_msec()
	await Motion.hide(p, Motion.Kind.FADE, 0.3).finished
	var leave := Time.get_ticks_msec() - t0
	assert_lt(leave, enter, "exit runs about a third shorter")


func test_hide_during_show_ends_hidden() -> void:
	var p := _panel()
	Motion.show(p, Motion.Kind.RISE)
	await wait_process_frames(2)
	var tween := Motion.hide(p, Motion.Kind.RISE)
	await tween.finished
	await wait_process_frames(2)
	assert_false(p.visible)
	assert_eq(p.position, Vector2(100, 200), "interrupted slide returns to its resting place")


func test_show_during_hide_ends_shown() -> void:
	var p := _panel()
	p.visible = true
	Motion.hide(p, Motion.Kind.SLIDE_UP)
	await wait_process_frames(2)
	await Motion.show(p, Motion.Kind.SLIDE_UP).finished
	assert_true(p.visible)
	assert_almost_eq(p.modulate.a, 1.0, 0.001)
	assert_eq(p.position, Vector2(100, 200))


func test_reduce_motion_uses_fades_only() -> void:
	Motion.reduce_motion = true
	var p := _panel()
	Motion.show(p, Motion.Kind.SHEET)
	assert_eq(p.position, Vector2(100, 200), "no slide offset")
	assert_eq(p.scale, Vector2.ONE, "no scale")
	await wait_process_frames(1)
	assert_lt(p.modulate.a, 1.0, "still fades")
	await wait_seconds(Motion.REDUCED + 0.05)
	assert_almost_eq(p.modulate.a, 1.0, 0.001)
	var b := Button.new()
	add_child_autofree(b)
	Motion.press(b)
	assert_false(Motion.is_animating(b), "no press scale")


func test_reduce_motion_follows_the_choice_then_the_os() -> void:
	Motion.refresh_reduce_motion("on")
	assert_true(Motion.reduce_motion)
	Motion.refresh_reduce_motion("off")
	assert_false(Motion.reduce_motion)
	Motion.refresh_reduce_motion("")
	assert_eq(Motion.reduce_motion, Platform.reduce_motion(), "unset follows the OS")


func test_twenty_panels_cost_little_script_time() -> void:
	var panels: Array[Control] = []
	for i in 20:
		panels.append(_panel(Vector2(i * 10, 100)))
	var t0 := Time.get_ticks_usec()
	for p in panels:
		Motion.show(p, Motion.Kind.RISE)
	var start_cost := Time.get_ticks_usec() - t0
	assert_lt(start_cost, 2000, "starting 20 animations: %d us" % start_cost)
	assert_false(Motion.is_processing(), "Motion runs no per-frame script; tweens run in the engine")
	# Frame cost while they animate: process time minus an idle baseline.
	var busy := 0.0
	for i in 5:
		await get_tree().process_frame
		busy = maxf(busy, Performance.get_monitor(Performance.TIME_PROCESS))
	gut.p("process time while 20 panels animate: %.3f ms" % (busy * 1000.0))
	assert_lt(busy * 1000.0, 5.0, "sanity bound for a headless run")


## Slides move a free-standing Control by its offsets, so a size it had for
## a moment (a wrapping label measured before it had a width) is not kept:
## the history sheet used to end taller than the screen, its last row cut off.
func test_a_slide_does_not_keep_a_passing_size() -> void:
	var host := Control.new()
	host.size = Vector2(400, 800)
	add_child_autofree(host)
	var panel := VBoxContainer.new()
	host.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	panel.offset_top = -300.0
	panel.visible = false
	var tall := Control.new()
	tall.custom_minimum_size.y = 2000.0
	panel.add_child(tall)
	Motion.show(panel, Motion.Kind.SHEET)
	await wait_process_frames(2)
	tall.custom_minimum_size.y = 10.0
	Motion.finish_now(panel)
	await wait_process_frames(1)
	assert_almost_eq(panel.size.y, 300.0, 0.5, "back to the size its offsets give")
	assert_almost_eq(panel.get_rect().end.y, 800.0, 0.5, "inside its parent")
	assert_eq(panel.offset_top, -300.0, "offsets back at rest")
