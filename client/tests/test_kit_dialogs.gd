extends GutTest
## Dialog, Menu and Popover: how they open and close, and the stack that
## decides which layer Back closes.

var _mode: InputMode.Kind


class FakeLayer:
	extends Control
	var open := false
	var closed_count := 0

	func is_open() -> bool:
		return open

	func close() -> void:
		open = false
		closed_count += 1


func before_each() -> void:
	Motion.reduce_motion = true
	_mode = InputMode.current


func after_each() -> void:
	Motion.reduce_motion = false
	Ui.set_ui_scale(1.0)
	InputMode.current = _mode
	UiStack.keyboard_nav = false
	for layer in UiStack.Layer.values():
		for c in UiStack.host(layer).get_children():
			c.free()


func _host(size := Vector2(1280, 720)) -> Control:
	var host := Control.new()
	host.size = size
	add_child_autofree(host)
	return host


## A phone-sized viewport: Ui.is_compact() is true inside it.
func _phone() -> Control:
	var vp := SubViewport.new()
	vp.size = Vector2i(400, 800)
	add_child_autofree(vp)
	var root := Control.new()
	root.size = Vector2(400, 800)
	vp.add_child(root)
	return root


func _fake(layer: int, host: Control) -> FakeLayer:
	var f := FakeLayer.new()
	host.add_child(f)
	UiStack.track(f, layer)
	return f


func _items() -> Array:
	return [
		{id = &"open", text = "Open", icon = &"external-link", shortcut = "Enter"},
		{id = &"grid", text = "Show grid", checked = true},
		{separator = true},
		{id = &"remove", text = "Remove", icon = &"trash-2", destructive = true},
	]


## A full-screen root on a layer above the test runner's own UI.
func _root() -> Control:
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child_autofree(layer)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	return root


func _viewport(size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	add_child_autofree(vp)
	var host := Control.new()
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vp.add_child(host)
	return vp


## A real click (press and release) at the centre of `c`, or at `at`.
func _click(c: Control, at := Vector2(-1, -1)) -> void:
	var local := c.size * 0.5 if at.x < 0.0 else at
	var p := get_viewport().get_final_transform() * (c.get_global_transform_with_canvas() * local)
	for pressed: bool in [true, false]:
		var m := InputEventMouseButton.new()
		m.button_index = MOUSE_BUTTON_LEFT
		m.position = p
		m.global_position = p
		m.pressed = pressed
		m.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		Input.parse_input_event(m)
		Input.flush_buffered_events()
		await wait_process_frames(2)


func test_back_closes_the_top_layer_first() -> void:
	var host := _host()
	var sheet := _fake(UiStack.Layer.SHEET, host)
	var page := _fake(UiStack.Layer.PAGE, host)
	var dialog := _fake(UiStack.Layer.DIALOG, host)
	assert_null(UiStack.top(), "nothing open")
	assert_false(UiStack.close_top())
	dialog.open = true
	sheet.open = true
	page.open = true
	UiStack.raise(sheet)  # opened last, but a lower layer
	assert_eq(UiStack.top(), dialog, "a dialog is above a page and a sheet")
	assert_eq(UiStack.open_stack(), [sheet, page, dialog] as Array[Node])
	assert_true(UiStack.close_top())
	assert_eq(UiStack.top(), page)
	UiStack.close_top()
	assert_eq(UiStack.top(), sheet)
	UiStack.close_top()
	assert_false(UiStack.any_open())
	assert_eq([sheet.closed_count, page.closed_count, dialog.closed_count], [1, 1, 1])


func test_same_layer_last_opened_is_on_top() -> void:
	var host := _host()
	var a := _fake(UiStack.Layer.SHEET, host)
	var b := _fake(UiStack.Layer.SHEET, host)
	a.open = true
	b.open = true
	UiStack.raise(b)
	UiStack.raise(a)
	assert_eq(UiStack.top(), a, "raised last")
	a.visible = false
	a.visible = true  # showing again raises it too
	b.visible = false
	b.visible = true
	assert_eq(UiStack.top(), b)


func test_freed_overlays_drop_out() -> void:
	var host := _host()
	var a := _fake(UiStack.Layer.DIALOG, host)
	a.open = true
	assert_eq(UiStack.top(), a)
	a.free()
	assert_null(UiStack.top())


func test_dialog_desktop_form_is_a_centred_card() -> void:
	var host := _host()
	var d := Dialog.confirm("Clear history?", "This can't be undone.", "Clear", &"danger")
	watch_signals(d)
	d.open(host)
	await wait_process_frames(2)
	assert_false(d.compact)
	Motion.finish_now(d.panel)
	assert_eq(d.panel.theme_type_variation, &"DialogPanel")
	var r := d.panel.get_rect()
	assert_almost_eq(r.get_center().x, host.size.x / 2.0, 1.0, "centred")
	assert_almost_eq(r.size.x, Ui.dp(d.desktop_width), 1.0, "card width")
	assert_true(d.actions is HBoxContainer, "actions in a row")
	assert_eq(d.actions.get_child(1).name, "ok", "primary last on desktop")
	assert_eq(d.action(&"ok").theme_type_variation, &"FilledDangerButton")
	assert_gte(d.action(&"ok").get_combined_minimum_size().y, Ui.MIN_TOUCH - 0.5)
	assert_eq(UiStack.top(), d)
	UiStack.close_top()  # Back
	assert_signal_emitted_with_parameters(d, "chosen", [Dialog.CANCEL, ""])
	assert_false(d.is_open())


func test_dialog_phone_form_is_a_bottom_sheet() -> void:
	var root := _phone()
	var d := Dialog.confirm("Leave space?", "", "Leave")
	d.open(root)
	await wait_process_frames(2)
	assert_true(d.compact, "phone viewport")
	assert_eq(d.panel.theme_type_variation, &"ActionSheet")
	Motion.finish_now(d.panel)
	var r := d.panel.get_rect()
	assert_almost_eq(r.end.y, root.size.y, 1.0, "along the bottom edge")
	assert_almost_eq(r.size.x, root.size.x, 1.0, "full width")
	assert_true(d.actions is VBoxContainer, "actions stacked")
	assert_eq(d.actions.get_child(0).name, "ok", "primary on top on phones")
	assert_eq(d.action(&"ok").size_flags_horizontal, Control.SIZE_EXPAND_FILL)


func test_dialog_field_submits_the_primary_action() -> void:
	var host := _host()
	var d := Dialog.make("Room password")
	var f := d.add_field("", "", "Password", true)
	d.add_action(Dialog.CANCEL, "Cancel")
	d.add_action(&"join", "Join", &"accent")
	watch_signals(d)
	d.open(host)
	await wait_process_frames(2)
	assert_true(f.edit.has_focus(), "the field takes focus")
	f.text = "hunter2"
	f.edit.text_submitted.emit(f.text)
	assert_signal_emitted_with_parameters(d, "chosen", [&"join", "hunter2"])


func test_dialog_holds_at_most_three_actions() -> void:
	var d := Dialog.make("Too many")
	for i in 3:
		d.add_action(StringName("a%d" % i), "A")
	assert_null(d.add_action(&"a3", "A"))
	assert_push_error("at most 3 actions")
	d.free()


func test_menu_desktop_form_is_a_popover_by_its_anchor() -> void:
	var host := _host()
	var anchor := Button.new()
	anchor.position = Vector2(1200, 40)
	anchor.size = Vector2(48, 48)
	host.add_child(anchor)
	var m := Menu.make(_items(), "Plaza")
	watch_signals(m)
	m.open_at(anchor, host)
	await wait_process_frames(2)
	Motion.finish_now(m.panel)
	assert_eq(m.panel.theme_type_variation, &"MenuPanel")
	var r := m.panel.get_rect()
	assert_almost_eq(r.position.y, anchor.get_rect().end.y + Ui.dp(Overlay.POPOVER_GAP), 1.0, "below the anchor")
	assert_lte(r.end.x, host.size.x, "kept on screen")
	assert_false(m.title_label.visible, "the title is for phones")
	assert_true(m.list.is_checked(&"grid"))
	assert_eq(m.list.item(&"remove").theme_type_variation, &"PlainDangerButton")
	for id in m.list.ids():
		assert_gte(m.list.item(id).get_combined_minimum_size().y, Ui.MIN_TOUCH - 0.5, "%s touch height" % id)
	assert_eq(UiStack.top(), m)
	m.list.item(&"remove").pressed.emit()
	assert_signal_emitted_with_parameters(m, "picked", [&"remove"])
	assert_false(m.is_open())


func test_menu_phone_form_is_an_action_sheet() -> void:
	var root := _phone()
	var anchor := Button.new()
	root.add_child(anchor)
	var m := Menu.make(_items(), "Plaza")
	watch_signals(m)
	m.open_at(anchor, root)
	await wait_process_frames(2)
	Motion.finish_now(m.panel)
	assert_eq(m.panel.theme_type_variation, &"ActionSheet")
	assert_almost_eq(m.panel.get_rect().end.y, root.size.y, 1.0, "along the bottom")
	assert_true(m.title_label.visible, "names what it is about")
	m.dismiss()  # Back
	assert_signal_not_emitted(m, "picked")
	assert_false(m.is_open())


func test_popover_opens_by_its_button_and_closes_on_a_click_outside() -> void:
	var root := _root()
	var at := Button.new()
	at.text = "Lock"
	at.position = Vector2(40, 40)
	at.size = Vector2(80, 48)
	root.add_child(at)
	var body := B.vbox(&"", [SheetHeader.make("Connection is not secure", "", false, false), Text.body("Details")])
	var p := Popover.make(body, 320.0)
	autofree(p)
	p.open_at(at, root)
	await wait_process_frames(3)
	assert_true(p.is_open())
	assert_eq(p.panel.theme_type_variation, &"PopoverPanel", "desktop: a popover panel")
	assert_almost_eq(p.panel.size.x, Ui.dp(320.0), 1.0, "its width")
	assert_eq(p.column.get_child(0), body)
	# A click far from the panel lands on the scrim.
	await _click(p.scrim, Vector2(p.scrim.size.x - 10, p.scrim.size.y - 10))
	assert_false(p.is_open(), "closed by a click outside")


func test_menu_items_show_keycaps_except_on_touch() -> void:
	InputMode.current = InputMode.Kind.MOUSE
	var list := MenuList.new()
	_root().add_child(list)
	var b := list.add_item(&"tab", "New tab", &"plus", "Ctrl+T")
	await wait_process_frames(1)
	var keys := b.get_node(^"Shortcut") as KeyCap
	assert_eq(keys.keys, PackedStringArray(["Ctrl", "T"]))
	assert_true(keys.visible)
	assert_gt(b.custom_minimum_size.x, keys.get_combined_minimum_size().x, "room for label and keys")
	InputMode.current = InputMode.Kind.TOUCH
	InputMode.changed.emit(InputMode.Kind.TOUCH)
	assert_false(keys.visible, "touch screens have no keys")


func test_menu_header_shows_on_phones() -> void:
	var phone := _viewport(Vector2i(1280, 540))
	var m := Menu.make([{id = &"open", text = "Open"}], "Plaza")
	m.set_header("Plaza", "webspace.cat2.link")
	m.open(phone.get_child(0))
	await wait_process_frames(2)
	assert_true(m.compact)
	assert_true(m.header.visible)
	assert_false(m.title_label.visible, "the header replaces the plain title")
	assert_eq(m.header_subtitle.text, "webspace.cat2.link")
	m.close()
