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
	var cancel := a.find_child("Cancel", true, false) as Control
	assert_lte(cancel.get_global_rect().end.x, vp.size.x - CUTOUT.z + 0.5, "Cancel clears the right side")
