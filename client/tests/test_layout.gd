extends GutTest
## Phone layout (plan M6.11): the in-space HUD at four screens. Every
## control is at least 48 dp, inside the safe area, and none overlap.

## Screen pixels, dp per pixel, and the safe-area insets (dp) of a phone.
const SCREENS := {
	"phone portrait": {"px": Vector2(1080, 2340), "scale": 420.0 / 160.0, "safe": Vector4(0, 32, 0, 24)},
	"phone landscape": {"px": Vector2(2340, 1080), "scale": 420.0 / 160.0, "safe": Vector4(32, 0, 24, 16)},
	"tablet": {"px": Vector2(2048, 1536), "scale": 264.0 / 160.0, "safe": Vector4(0, 24, 0, 20)},
	"desktop": {"px": Vector2(1920, 1080), "scale": 1.0, "safe": Vector4.ZERO},
}


func test_canvas_is_measured_in_dp() -> void:
	assert_eq(Ui.canvas_size(Vector2(1080, 2340), 420.0 / 160.0), Vector2i(411, 891), "phone: about 411 x 891 dp")
	assert_eq(Ui.canvas_size(Vector2(2048, 1536), 264.0 / 160.0), Vector2i(1241, 931), "tablet")
	assert_eq(Ui.canvas_size(Vector2(1920, 1080), 1.0), Vector2i(1920, 1080), "desktop at 96 dpi")


func test_hud_fits_every_screen() -> void:
	for screen: String in SCREENS:
		await _check(screen, SCREENS[screen])


## Waits for the plaza to finish loading: a load that lands after the
## banner is shown closes it (RoomNotice closes on `loaded`), which made the
## overlap checks below race the loader on slow machines.
func _await_space(main: Node) -> void:
	for i in 600:
		if main.runtime.current_root != null:
			return
		await wait_process_frames(1)
	fail_test("the plaza did not load")


func test_reconnect_banner_keeps_its_width_after_a_narrow_start() -> void:
	# A wrapping message could shrink the banner to one word per line when
	# its first layout saw a narrow width; HudLayout now sets its width.
	var vp := SubViewport.new()
	vp.size = Vector2i(411, 891)
	vp.disable_3d = true
	add_child_autofree(vp)
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--space=" + TestSamples.plaza_glb()])
	vp.add_child(main)
	await _await_space(main)
	var banner: Banner = main.hud_controller.room_notice.banner
	main.hud_controller.room_notice.show_problem("connection_lost", "")
	Motion.finish_now(banner)
	banner.size = Vector2(100, banner.size.y)  # the narrow first layout
	banner._fit()
	main.hud.queue_arrange()
	await wait_process_frames(3)
	assert_true(banner.visible, "still showing")
	var expect := minf(411.0 - 2.0 * Ui.dp(HudLayout.MARGIN), Ui.dp(HudLayout.BANNER_MAX_W))
	assert_almost_eq(banner.size.x, expect, 1.0, "full width")
	assert_lt(banner.size.y, Ui.dp(120), "a slim banner, not one word per line")


func _check(screen: String, spec: Dictionary) -> void:
	var dp := Vector2(Ui.canvas_size(spec.px, spec.scale))
	var vp := SubViewport.new()
	vp.size = Vector2i(dp)
	vp.disable_3d = true  # the layout is all this checks
	add_child_autofree(vp)
	# gdlint:ignore = duplicated-load
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--space=" + TestSamples.plaza_glb()])
	vp.add_child(main)
	await _await_space(main)
	var safe: Vector4 = spec.safe
	main.ui.margins = safe
	main.ui.offset_left = safe.x
	main.ui.offset_top = safe.y
	main.ui.offset_right = -safe.z
	main.ui.offset_bottom = -safe.w
	main.touch.always_show = true
	InputMode.current = InputMode.Kind.TOUCH
	main.hud_controller.update_touch()
	main.chat._show_room_ui(true)
	main.chat.people_chip.text = "● 3 here"
	main.hud_controller.room_notice.show_problem("connection_lost", "")
	Motion.finish_now(main.hud_controller.room_notice.banner)
	await wait_process_frames(3)
	assert_true(main.hud_controller.room_notice.banner.visible, "%s: the banner shows" % screen)

	var compact: bool = Ui.is_compact(vp)
	assert_eq(compact, screen.begins_with("phone"), "%s: compact layout" % screen)
	assert_eq(main.shell.compact, compact, "%s: the bar follows" % screen)
	assert_eq(main.shell.bar.pill.visible, compact, "%s: title pill on phones only" % screen)
	assert_eq(main.shell.address.visible, not compact, "%s: address field on larger screens" % screen)
	if compact:
		# Back, a pill as wide as its text, then ⋯, side by side.
		var shell: BrowserShell = main.shell
		var back := shell.bar.back_button.get_global_rect()
		var pill := shell.bar.pill.get_global_rect()
		var menu := shell.bar.menu_button.get_global_rect()
		assert_true(back.end.x <= pill.position.x + 0.5 and pill.end.x <= menu.position.x + 0.5,
			"%s: back %s, pill %s and menu %s do not overlap" % [screen, back, pill, menu])
		assert_lt(pill.size.x, Ui.dp(TitlePill.MAX_DP) + Ui.dp(80), "%s: pill sized to its text" % screen)
		# A local file: its name alone, on one line centred in the pill (M7.8).
		var name_rect := shell.bar.pill.title_label.get_global_rect()
		assert_false(shell.bar.pill.host_label.visible, "%s: no empty host line" % screen)
		assert_almost_eq(name_rect.get_center().y, pill.get_center().y, 2.0, "%s: the name is centred" % screen)

	var area := Rect2(Vector2(safe.x, safe.y), dp - Vector2(safe.x + safe.z, safe.y + safe.w))
	var tappable: Array[Control] = [main.hud_controller.jump_button, main.chat.chat_button, main.chat.people_button]
	# Phones show the count as a badge on People instead of the chip (P1).
	assert_eq(main.chat.people_chip.visible, not compact, "%s: people chip on larger screens only" % screen)
	if not compact:
		tappable.append(main.chat.people_chip)
	for c: Control in main.shell.bar.get_children():
		if c.visible and (c is BaseButton or c is LineEdit or c is TextField or c is Card):
			tappable.append(c)
	for c: Control in tappable:
		assert_true(c.is_visible_in_tree(), "%s: %s shown" % [screen, c.name])
		# Kit controls may be drawn smaller; where they take taps counts.
		var t := Ui.touch_rect(c)
		assert_true(minf(t.size.x, t.size.y) >= Ui.dp(Ui.MIN_TOUCH) - 0.5,
			"%s: %s takes taps over %s, at least 48 dp" % [screen, c.name, t.size])
		var r := c.get_global_rect()
		assert_true(area.grow(0.5).encloses(r), "%s: %s %s inside the safe area %s" % [screen, c.name, r, area])

	# Blocks that must not overlap: the top row, the banner, the chat lines,
	# the thumb buttons and the stick hint.
	var blocks: Array[Control] = [
		main.shell.bar, main.hud_controller.room_notice.banner, main.hud_controller.jump_button,
		main.chat.chat_button, main.chat.people_button, main.hud_controller.stick_hint,
	]
	if not compact:
		blocks.append(main.chat.people_chip)
	for i in blocks.size():
		for j in range(i + 1, blocks.size()):
			var a := blocks[i].get_global_rect()
			var b := blocks[j].get_global_rect()
			assert_false(a.intersects(b), "%s: %s %s overlaps %s %s" % [screen, blocks[i].name, a, blocks[j].name, b])
	var log_rect: Rect2 = main.chat.log_root.get_global_rect()
	for c: Control in [main.hud_controller.jump_button, main.chat.chat_button, main.chat.people_button, main.shell.bar]:
		assert_false(log_rect.intersects(c.get_global_rect()), "%s: chat lines clear of %s" % [screen, c.name])
	if compact:
		# P1: the chat over the world stays small on phones...
		for i in 6:
			main.chat.add_line("Ada", "a long line about where the portal to the gallery is, past the fountain and up the stairs", "k")
		await wait_process_frames(3)
		var lines: Rect2 = main.chat.log_root.get_global_rect()
		assert_lte(lines.get_area(), area.get_area() * 0.25, "%s: chat lines cover at most a quarter of the screen (%s)" % [screen, lines])
		# ...and typing leaves the world in view above the keyboard.
		var kb_dp := area.size.y * 0.45
		main.chat.keyboard_source = func() -> float: return kb_dp * Ui._canvas_scale()
		main.chat.open_input()
		Motion.finish_now(main.chat.composer)
		main.chat._place_sheet()
		await wait_process_frames(3)
		var bar: Rect2 = main.chat.composer.get_global_rect()
		# Spaces are landscape on phones (U9); portrait only has to fit.
		if dp.x > dp.y:
			assert_lte(bar.size.y, Ui.dp(ChatComposer.MAX_DP), "%s: the chat bar and its lines stay small (%s)" % [screen, bar])
		assert_lte(bar.end.y, dp.y - kb_dp + 0.5, "%s: above the keyboard (it rises from the screen's edge)" % screen)
		assert_false(bar.intersects(main.shell.bar.get_global_rect()), "%s: the chat bar is clear of the top row" % screen)
		main.chat.close()
	vp.remove_child(main)
	main.free()
	vp.queue_free()
	await wait_process_frames(1)


func after_each() -> void:
	InputMode.current = InputMode.Kind.MOUSE
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false
