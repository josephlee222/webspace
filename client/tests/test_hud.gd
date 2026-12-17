extends GutTest
## HUD behaviour on phones (plans M6.11, M6.12): chrome fading, the chat
## sheet above the keyboard, and the Android Back order.


func _phone() -> SubViewport:
	var vp := SubViewport.new()
	vp.size = Vector2i(891, 411)  # a phone held sideways, in dp
	add_child_autofree(vp)
	return vp


func test_chrome_fades_while_exploring_and_comes_back() -> void:
	var vp := _phone()
	var hud := HudLayout.new()
	vp.add_child(hud)
	var b := Button.new()
	b.custom_minimum_size = Vector2(48, 48)
	hud.register(b, HudLayout.Slot.TOP)
	await wait_process_frames(2)
	assert_true(hud.compact, "phone layout")
	hud._process(HudLayout.IDLE_HIDE_S + 0.1)
	assert_false(hud.is_faded(), "never outside a space")
	hud.in_space = true
	hud._process(HudLayout.IDLE_HIDE_S + 0.1)
	assert_true(hud.is_faded(), "fades after 4 s")
	var tap := InputEventScreenTouch.new()
	tap.pressed = true
	tap.position = Vector2(400, 20)
	hud._input(tap)
	assert_false(hud.is_faded(), "a tap in the top band brings it back")
	hud.hold(&"portal", true)
	hud._process(HudLayout.IDLE_HIDE_S + 0.1)
	assert_false(hud.is_faded(), "held while the portal card shows")
	hud.hold(&"portal", false)
	hud._process(HudLayout.IDLE_HIDE_S + 0.1)
	assert_true(hud.is_faded())


func test_larger_screens_put_the_top_row_on_a_solid_toolbar() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 800)
	add_child_autofree(vp)
	var hud := HudLayout.new()
	vp.add_child(hud)
	var b := Button.new()
	b.custom_minimum_size = Vector2(48, 40)
	hud.register(b, HudLayout.Slot.TOP)
	hud.top_inset = 48.0  # the tab strip
	await wait_process_frames(3)
	assert_false(hud.compact)
	var band := hud.toolbar_rect()
	assert_true(band.has_area(), "the toolbar band shows")
	assert_eq(band.position.y, 48.0, "starts under the tab strip")
	assert_eq(band.size.x, hud.size.x, "spans the window")
	var top := hud.slot(HudLayout.Slot.TOP).get_global_rect()
	assert_true(band.encloses(top), "holds the whole top row")
	var rect := hud.get_node("Toolbar") as ColorRect
	assert_eq(rect.color, Ui.color(&"chrome"), "opaque chrome colour")
	assert_eq(rect.color.a, 1.0)
	assert_eq(rect.mouse_filter, Control.MOUSE_FILTER_STOP, "clicks stay off the space")
	b.visible = false  # the start page hides the bar
	await wait_process_frames(2)
	assert_false(hud.toolbar_rect().has_area(), "no band without a top row")
	b.visible = true
	vp.size = Vector2i(891, 411)
	await wait_process_frames(3)
	assert_true(hud.compact)
	assert_false(hud.toolbar_rect().has_area(), "phones keep the floating chrome")


func test_tab_strip_is_opaque() -> void:
	var strip := TabStrip.new()
	add_child_autofree(strip)
	assert_eq(strip.mouse_filter, Control.MOUSE_FILTER_STOP)


func test_chat_bar_sits_on_the_keyboard() -> void:
	var vp := _phone()
	var area := SafeArea.new()
	vp.add_child(area)
	var chat := ChatPanel.new()
	var kb := [0.0]
	chat.keyboard_source = func() -> float: return kb[0]
	area.add_child(chat)
	await wait_process_frames(1)
	area.margins = Vector4(0, 0, 0, 16)
	chat.set_compact(true)
	chat.open_input()
	assert_true(chat.is_sheet_open(), "the bar opens")
	assert_true(chat.composer.visible, "the bar, not the history")
	chat._place_sheet()
	var m := Ui.dp(HudLayout.MARGIN)
	assert_almost_eq(chat.composer.offset_bottom, -m, 0.5, "no keyboard: a margin above the bottom edge")
	kb[0] = 300.0 * Ui._canvas_scale()  # keyboard heights come in screen pixels
	chat._place_sheet()
	assert_almost_eq(chat.composer.offset_bottom, -284.0 - Ui.dp(HudLayout.GAP), 0.5, "a gap above the keyboard, less the safe inset already kept")
	var f := chat.composer.field
	assert_true(f.action.disabled, "Send waits for text")
	f.text = "hello"
	assert_false(f.action.disabled)
	f.action.pressed.emit()
	assert_eq(f.text, "", "sent: the field empties for the next line")
	assert_true(chat.is_open(), "Back closes chat first")
	chat.close()
	assert_false(chat.is_typing(), "closing ends typing at once")


func test_back_closes_sheets_then_goes_back_then_home() -> void:
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--space=" + TestSamples.plaza_glb()])
	main.settings_path = OS.get_cache_dir().path_join("webspace-gut-back-%d.cfg" % Time.get_ticks_usec())
	add_child_autofree(main)
	await wait_process_frames(2)
	main.show_settings("")
	Router.open(&"history")
	assert_true(main.settings.is_open() and main.history_screen.is_open())
	main.handle_back()
	assert_false(main.settings.is_open() and not Motion.is_animating(main.settings), "settings drew last: closed first")
	Motion.finish_now(main.settings)
	assert_true(main.history_screen.is_open(), "history is still open")
	main.handle_back()
	Motion.finish_now(main.history_screen.sheet)
	assert_false(main.history_screen.is_open())
	main.handle_back()
	assert_false(main.nav.on_start, "no history: the first Back only warns")
	main.handle_back()
	assert_true(main.nav.on_start, "nothing to close and no history: Back twice goes to the start page")
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false
