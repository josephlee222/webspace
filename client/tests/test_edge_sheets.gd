extends GutTest
## Panels attached to a screen edge reach the edge itself on phones, past
## the safe area, with their contents padded back inside it: the phone menu
## and dialogs (Overlay action sheets), bottom Sheets and the address
## sheet. Before this, a menu opened by a screen (MenuScreen) and every
## bottom Sheet stopped at the safe area, leaving a strip of world under a
## square-cornered panel.

## Landscape phone insets (dp): cutout left, rounded corners elsewhere.
const CUTOUT := Vector4(40, 24, 24, 24)


func after_each() -> void:
	UiStack.keyboard_source = Platform.keyboard_height
	UiStack.keyboard = 0.0
	for layer in UiStack.Layer.values():
		for c in UiStack.host(layer).get_children():
			c.free()


## A phone held sideways with a SafeArea inset by CUTOUT, and a full-rect
## control inside it standing in for a screen (overlays and sheets sit one
## or more levels under the SafeArea).
func _phone(dp := Vector2i(891, 411)) -> Array:
	var vp := SubViewport.new()
	vp.size = dp
	add_child_autofree(vp)
	var area := SafeArea.new()
	vp.add_child(area)
	await wait_process_frames(1)
	area.apply(CUTOUT)
	var screen := Control.new()
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	area.add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await wait_process_frames(1)
	return [vp, area, screen]


func test_insets_are_found_at_any_depth() -> void:
	var p: Array = await _phone()
	var deep := Control.new()
	(p[2] as Control).add_child(deep)
	assert_eq(SafeArea.around(deep), p[1])
	assert_eq(SafeArea.insets_of(deep), CUTOUT)
	assert_eq(SafeArea.insets_of(autofree(Control.new())), Vector4.ZERO, "outside a SafeArea: none")


func test_menu_opened_by_a_screen_reaches_the_bottom_edge() -> void:
	var p: Array = await _phone()
	var vp: SubViewport = p[0]
	var m := Menu.make([{id = &"share", text = "Share"}, {id = &"home", text = "Leave"}])
	m.set_header("Plaza", "webspace.cat2.link")
	m.open(p[2])  # as MenuScreen does: the menu is the screen's child
	await wait_process_frames(2)
	Motion.finish_now(m.panel)
	var r := m.panel.get_global_rect()
	assert_almost_eq(r.end.y, float(vp.size.y), 1.0, "down to the screen's edge, no strip of world below")
	var items := m.list.get_global_rect()
	assert_lte(items.end.y, vp.size.y - CUTOUT.w + 0.5, "the items stay above the gesture bar")


func test_upright_action_sheet_spans_the_width_without_a_blank_strip() -> void:
	var p: Array = await _phone(Vector2i(411, 891))
	var vp: SubViewport = p[0]
	var m := Menu.make([{id = &"open", text = "Open"}, {id = &"remove", text = "Remove", destructive = true}], "Gallery")
	m.set_header("Gallery", "gallery.cat2.link")
	m.open(p[2])
	await wait_process_frames(2)
	Motion.finish_now(m.panel)
	var r := m.panel.get_global_rect()
	assert_almost_eq(r.position.x, 0.0, 1.0, "from the left edge")
	assert_almost_eq(r.end.x, float(vp.size.x), 1.0, "to the right edge")
	assert_almost_eq(r.end.y, float(vp.size.y), 1.0, "down to the bottom edge")
	var items := m.list.get_global_rect()
	assert_gte(items.position.x, CUTOUT.x - 0.5, "items clear the rounded corners")
	var below := vp.size.y - items.end.y
	assert_between(below, CUTOUT.w - 0.5, CUTOUT.w + 0.5,
		"the sheet's own padding counts towards the gesture bar: no blank strip on top of it")
	assert_true(m.header.visible, "headed by what it is about")
	assert_false(m.title_label.visible, "the header replaces the plain title")
	assert_almost_eq(m.header.get_global_rect().position.x, items.position.x, 0.5, "in line with the items")


func test_bottom_sheet_reaches_the_edge_with_square_corners() -> void:
	var p: Array = await _phone()
	var vp: SubViewport = p[0]
	var area: SafeArea = p[1]
	var s := Sheet.new()
	s.edge = Sheet.Edge.BOTTOM
	(p[2] as Control).add_child(s)
	s.open()
	await wait_process_frames(2)
	Motion.finish_now(s)
	assert_eq(s.theme_type_variation, &"BottomSheet")
	var box := s.get_theme_stylebox(&"panel") as StyleBoxFlat
	assert_eq(box.corner_radius_bottom_left, 0, "square where it meets the edge")
	assert_gt(box.corner_radius_top_left, 0, "rounded above")
	assert_almost_eq(s.get_global_rect().end.y, float(vp.size.y), 1.0, "down to the screen's edge")
	assert_eq(s.edge_inset.insets.w, CUTOUT.w)
	assert_lte(s.content.get_global_rect().end.y, vp.size.y - CUTOUT.w + 0.5, "contents above the gesture bar")
	# Turning the phone moves the insets: the sheet follows.
	area.apply(Vector4.ZERO)
	await wait_process_frames(1)
	assert_eq(s.edge_inset.insets.w, 0.0)
	assert_almost_eq(s.get_global_rect().end.y, float(vp.size.y), 1.0, "still on the edge")


func test_side_sheet_stays_a_floating_card() -> void:
	var p: Array = await _phone()
	var s := Sheet.new()
	s.edge = Sheet.Edge.RIGHT
	(p[2] as Control).add_child(s)
	s.open()
	await wait_process_frames(2)
	Motion.finish_now(s)
	assert_eq(s.theme_type_variation, &"Sheet", "rounded all round")
	assert_eq(s.edge_inset.insets, Vector4.ZERO, "inside the safe area: no extra padding")


func test_address_sheet_reaches_the_top_and_side_edges() -> void:
	var p: Array = await _phone()
	var vp: SubViewport = p[0]
	var a := AddressScreen.new()
	(p[2] as Control).add_child(a)
	a.open({address = "https://webspace.cat2.link/plaza"})
	await wait_process_frames(2)
	Motion.finish_now(a)
	var r := a.panel.get_global_rect()
	assert_almost_eq(r.position.y, 0.0, 1.0, "from the top edge")
	assert_almost_eq(r.position.x, 0.0, 1.0, "from the left edge")
	assert_almost_eq(r.end.x, float(vp.size.x), 1.0, "to the right edge")
	var f := a.field.get_global_rect()
	assert_gte(f.position.x, CUTOUT.x - 0.5, "the field clears the cutout")
	assert_gte(f.position.y, CUTOUT.y - 0.5, "and the rounded corner")
	var close := a.find_child("Close", true, false) as Control
	assert_lte(close.get_global_rect().end.x, vp.size.x - CUTOUT.z + 0.5, "Close clears the right side")


## The on-screen keyboard covers `px` canvas units from the screen's bottom
## (UiStack reads it as the OS would report it, in screen pixels).
func _keyboard(px: float) -> void:
	var screen := px / Ui.screen_to_canvas(1.0)
	UiStack.keyboard_source = func() -> float: return screen
	UiStack.keyboard = 0.5  # keeps it asking with no field focused in the root viewport
	await wait_process_frames(3)


func test_the_keyboard_height_is_read_while_typing() -> void:
	var px := [300]  # a lambda copies a plain local
	UiStack.keyboard_source = func() -> int: return px[0]
	await wait_process_frames(2)
	assert_eq(UiStack.keyboard, 0.0, "nothing focused: not asked")
	var edit: LineEdit = add_child_autofree(LineEdit.new())
	edit.grab_focus()
	await wait_process_frames(2)
	assert_almost_eq(UiStack.keyboard, Ui.screen_to_canvas(300.0), 0.01)
	px[0] = 0
	await wait_process_frames(2)
	assert_eq(UiStack.keyboard, 0.0, "it went away")


func test_a_dialog_field_stays_above_the_keyboard_on_a_sideways_phone() -> void:
	var p: Array = await _phone()
	var vp: SubViewport = p[0]
	var d := Dialog.make("Add a server", "A server's host can invite you to make spaces there; or type its address.")
	d.add_field("Address", "", "https://")
	d.add_action(Dialog.CANCEL, "Cancel")
	d.add_action(&"add", "Add", Dialog.Style.ACCENT)
	d.open(p[2])
	await wait_process_frames(2)
	Motion.finish_now(d.panel)
	assert_almost_eq(d.panel.get_global_rect().end.y, float(vp.size.y), 1.0, "no keyboard: on the edge")
	assert_true(d.actions is HBoxContainer, "a sideways phone has the width for a row of answers")
	var kb := 230.0
	await _keyboard(kb)
	var top := vp.size.y - kb
	var r := d.panel.get_global_rect()
	assert_almost_eq(r.end.y, top, 1.0, "stands on the keyboard")
	assert_gte(r.position.y, 0.0, "and fits above it")
	assert_lte(d.action(&"add").get_global_rect().end.y, top + 0.5, "the answers stay in view")
	assert_lt(d.fit_scroll.size.y, d.fit_scroll.get_child(0).get_combined_minimum_size().y,
		"the text scrolls in what is left")
	await _keyboard(0.0)
	assert_almost_eq(d.panel.get_global_rect().end.y, float(vp.size.y), 1.0, "back on the edge")
	assert_almost_eq(d.fit_scroll.size.y, (d.fit_scroll.get_child(0) as Control).get_combined_minimum_size().y, 1.0,
		"all the text shows again")


func test_sheets_end_above_the_keyboard() -> void:
	var p: Array = await _phone()
	var vp: SubViewport = p[0]
	var side := Sheet.new()
	side.edge = Sheet.Edge.LEFT
	var body := side.add_scroll_body([LineEdit.new()])
	for i in 30:
		body.add_child(Text.body("Row %d" % i))
	(p[2] as Control).add_child(side)
	side.open()
	await wait_process_frames(2)
	Motion.finish_now(side)
	assert_lte(side.get_global_rect().end.y, vp.size.y - CUTOUT.w + 0.5, "a long list: the full height")
	await _keyboard(200.0)
	assert_lte(side.get_global_rect().end.y, vp.size.y - 200.0, "ends above the keyboard")
	var bottom := Sheet.new()
	bottom.edge = Sheet.Edge.BOTTOM
	(p[2] as Control).add_child(bottom)
	bottom.open()
	await wait_process_frames(2)
	Motion.finish_now(bottom)
	assert_almost_eq(bottom.get_global_rect().end.y, vp.size.y - 200.0, 1.0, "a bottom sheet stands on it")
	assert_gte(bottom.get_global_rect().position.y, 0.0)



func test_a_sideways_menu_of_long_labels_stays_on_screen() -> void:
	var p: Array = await _phone()
	var vp: SubViewport = p[0]
	var items: Array = []
	for i in 13:
		items.append({id = StringName("s%d" % i), text = "Send an event to hand-written rules, number %d" % i})
	var m := Menu.make(items, "Then")
	m.open(p[2])
	await wait_process_frames(3)
	Motion.finish_now(m.panel)
	assert_true(m.side, "a sideways phone: down the right edge")
	var r := m.panel.get_global_rect()
	assert_almost_eq(r.end.x, float(vp.size.x), 1.0, "on the right edge")
	assert_gte(r.position.x, 0.0, "the whole panel on screen")
	assert_false(m.list_right.visible, "too long for two columns: one")
	assert_lte(m.list.get_global_rect().size.x, r.size.x, "no label runs off the panel")
	assert_lte(m.fit_scroll.get_global_rect().end.y, float(vp.size.y), "the items scroll inside the screen")
	var short: Array = []
	for i in 8:
		short.append({id = StringName("o%d" % i), text = "Item %d" % i})
	var two := Menu.make(short, "Short")
	two.open(p[2])
	await wait_process_frames(3)
	assert_true(two.list_right.visible, "short labels keep two columns")
