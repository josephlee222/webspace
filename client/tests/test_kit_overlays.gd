extends GutTest
## 0.4.0 M26.21-M26.23: one overlay engine (OverlayPlacement) under Sheet,
## Dialog, Menu, Popover and the pane sheet. A table of form × screen ×
## sideways × keyboard to the rect each lands on; it was written against
## the two engines before they became one, so the switch moved nothing.
## Then what the forms share: what they cover, Back order, the scrim.

## Screens: a desktop window, a phone held upright and held sideways.
const DESKTOP := Vector2(1280, 720)
const PHONE := Vector2(400, 800)
const SIDEWAYS := Vector2(800, 400)
const CONTENT := Vector2(240, 200)

## Overlay cases: [name, screen, keyboard, form, expected panel rect].
## form: "center", "anchor_top" (an anchor at the top right), "anchor_low"
## (one near the bottom: above it), "side" (side_when_sideways).
const OVERLAYS := [
	["dialog on desktop", DESKTOP, 0.0, "center", Rect2(430, 236, 420, 248)],
	["dialog over a keyboard", DESKTOP, 300.0, "center", Rect2(430, 86, 420, 248)],
	["popover below its anchor", DESKTOP, 0.0, "anchor_top", Rect2(828, 94, 420, 248)],
	["popover above a low anchor", DESKTOP, 0.0, "anchor_low", Rect2(100, 396, 420, 248)],
	["action sheet on a phone", PHONE, 0.0, "center", Rect2(0, 568, 400, 232)],
	["action sheet on a keyboard", PHONE, 300.0, "center", Rect2(0, 268, 400, 232)],
	["action sheet sideways", SIDEWAYS, 0.0, "center", Rect2(80, 168, 640, 232)],
	["menu down the right sideways", SIDEWAYS, 0.0, "side", Rect2(380, 0, 420, 400)],
]

## Sheet cases: [name, screen, keyboard, edge, fit, top clearance, expected rect].
const SHEETS := [
	["side panel on desktop", DESKTOP, 0.0, Sheet.Edge.AUTO, true, 0.0, Rect2(888, 12, 380, 292)],
	["left panel under a bar", DESKTOP, 0.0, Sheet.Edge.LEFT, true, 60.0, Rect2(12, 72, 380, 292)],
	["right panel full height", DESKTOP, 0.0, Sheet.Edge.RIGHT, false, 0.0, Rect2(888, 12, 380, 696)],
	["bottom sheet on a phone", PHONE, 0.0, Sheet.Edge.AUTO, true, 0.0, Rect2(0, 508, 400, 292)],
	["bottom sheet on a keyboard", PHONE, 300.0, Sheet.Edge.BOTTOM, true, 0.0, Rect2(0, 208, 400, 292)],
	["side panel sideways", SIDEWAYS, 0.0, Sheet.Edge.AUTO, true, 0.0, Rect2(408, 12, 380, 292)],
]


var _kb := 0.0


func before_each() -> void:
	UiStack.keyboard_source = func() -> float: return _kb


func after_each() -> void:
	_keyboard(0.0)
	UiStack.keyboard_source = Platform.keyboard_height
	UiStack.top_clearance = 0.0


## The on-screen keyboard at `h` canvas pixels (the source speaks screen
## pixels).
func _keyboard(h: float) -> void:
	_kb = h / Ui.screen_to_canvas(1.0)
	UiStack.keyboard = h


func _screen(size: Vector2) -> Control:
	var vp := SubViewport.new()
	vp.size = Vector2i(size)
	vp.disable_3d = true
	add_child_autofree(vp)
	var root := Control.new()
	root.size = size
	vp.add_child(root)
	return root


func _content() -> Control:
	var c := Control.new()
	c.custom_minimum_size = CONTENT
	return c


func _open_overlay(root: Control, form: String) -> Overlay:
	var o := Overlay.new()
	o.edge_inset.add_child(_content())
	o.side_when_sideways = form == "side"
	if form.begins_with("anchor"):
		var a := Button.new()
		a.position = Vector2(1200, 40) if form == "anchor_top" else Vector2(100, 650)
		a.size = Vector2(48, 48)
		root.add_child(a)
		o.open_at(a, root)
	else:
		o.open(root)
	return o


func test_overlays_land_where_the_table_says() -> void:
	for c: Array in OVERLAYS:
		var root := _screen(c[1])
		_keyboard(c[2])
		var o := _open_overlay(root, c[3])
		await wait_process_frames(2)
		Motion.finish_now(o.panel)
		_expect(c[0], o.panel.get_rect(), c[4])
		o.close()
		Motion.finish_now(o.panel)
	_keyboard(0.0)


func test_sheets_land_where_the_table_says() -> void:
	for c: Array in SHEETS:
		var root := _screen(c[1])
		_keyboard(c[2])
		UiStack.top_clearance = c[5]
		var s := Sheet.new()
		s.edge = c[3]
		var body := s.add_scroll_body() if c[4] else s.content
		body.add_child(_content())
		root.add_child(s)
		s.open()
		await wait_process_frames(2)
		Motion.finish_now(s)
		_expect(c[0], s.get_rect(), c[6])
		s.close()
		Motion.finish_now(s)
		s.free()
	_keyboard(0.0)


func _expect(what: String, got: Rect2, want: Rect2) -> void:
	var near := got.position.distance_to(want.position) <= 1.0 and got.size.distance_to(want.size) <= 1.0
	assert_true(near, "%s: %s, expected %s" % [what, got, want])


func test_the_engine_reaches_under_the_bars_but_not_the_keyboard() -> void:
	var p := OverlayPlacement.new()
	p.form = OverlayPlacement.Form.BOTTOM
	p.area = Vector2(400, 760)
	p.fraction = 0.5
	assert_eq(p.edges(), EdgeInset.BOTTOM | EdgeInset.LEFT | EdgeInset.RIGHT, "spans the screen")
	p.out = Vector4(0, 24, 0, 34)
	assert_eq(p.rect(200.0), Rect2(0, 594, 400, 200), "to the screen's edge, under the gesture bar")
	assert_eq(p.room(), 414.0, "half the height, and the bar")
	assert_eq(p.cover(p.rect(200.0)), Vector3(0, 0, 166), "takes its height above the safe edge")
	p.keyboard = 300.0
	assert_eq(p.edges(), EdgeInset.LEFT | EdgeInset.RIGHT, "on the keyboard, not under it")
	p.width = 320.0
	p.keyboard = 0.0
	assert_eq(p.edges(), EdgeInset.BOTTOM, "narrower than the screen: centred, not spanning")
	assert_eq(p.rect(200.0).position.x, 40.0)
	p.form = OverlayPlacement.Form.SIDE_RIGHT
	p.attached = true
	p.out = Vector4(0, 24, 48, 34)
	p.need = Vector2(100, 100)
	assert_eq(p.edges(), EdgeInset.TOP | EdgeInset.BOTTOM | EdgeInset.RIGHT)
	assert_eq(p.rect(0.0), Rect2(160, -24, 288, 818), "60% of the width and the cutout, under both bars")


func test_an_open_sheet_takes_its_side_from_the_free_area() -> void:
	var root := _screen(DESKTOP)
	var s := Sheet.new()
	s.edge = Sheet.Edge.RIGHT
	root.add_child(s)
	s.open()
	await wait_process_frames(2)
	var m := Ui.dp(UiTokens.SPACE_MD)
	assert_eq(UiStack.free_area(DESKTOP).size.x, DESKTOP.x - Ui.dp(s.side_width) - 2.0 * m, "its width and a margin each side")
	s.close()
	assert_eq(UiStack.free_area(DESKTOP).size.x, DESKTOP.x, "given back as it starts to close")
	s.free()


func test_back_closes_the_newest_overlay_first() -> void:
	var root := _screen(DESKTOP)
	var s := Sheet.new()
	root.add_child(s)
	s.open()
	var o := Overlay.new()
	o.free_on_close = false
	o.open(root)
	await wait_process_frames(2)
	assert_eq(UiStack.top(), o, "the dialog over the sheet")
	UiStack.close_top()
	assert_false(o.is_open())
	assert_true(s.is_open(), "the sheet stays for the next Back")
	UiStack.close_top()
	assert_false(s.is_open())
	s.free()
	o.free()


func test_a_phone_action_sheet_swipes_away() -> void:
	var root := _screen(PHONE)
	var o := Overlay.new()
	o.edge_inset.add_child(_content())
	watch_signals(o)
	o.open(root)
	await wait_process_frames(2)
	Motion.finish_now(o.panel)
	assert_eq(o.drag_close_direction(), Vector2.DOWN, "down, the way it came")
	o.drag_released(Vector2(0, 20), Vector2.ZERO)
	assert_true(o.is_open(), "a short drag springs back")
	o.drag_released(Vector2(0, o.panel.size.y * 0.5), Vector2.ZERO)
	assert_false(o.is_open(), "past a third of it: gone")
	assert_signal_emitted(o, "closed")
	var desk := Overlay.new()
	desk.open(_screen(DESKTOP))
	await wait_process_frames(2)
	assert_eq(desk.drag_close_direction(), Vector2.ZERO, "a desktop card stays put")
	desk.close()


func test_fit_to_outside_a_scroll_is_counted_once() -> void:
	# The colour palette, new space and checks sheets fit a grid or list
	# that is not in a scroll: it was counted in the minimum and again on
	# top, which left an empty band its height under it.
	var root := _screen(DESKTOP)
	var s := Sheet.new()
	s.edge = Sheet.Edge.RIGHT
	var grid := _content()
	s.content.add_child(grid)
	s.fit_to = grid
	root.add_child(s)
	s.open()
	await wait_process_frames(2)
	Motion.finish_now(s)
	assert_almost_eq(s.size.y, s.get_combined_minimum_size().y, 0.5, "as tall as it needs, no more")
	s.close()
	Motion.finish_now(s)
	s.free()
