class_name CreatorLayout
extends RefCounted
## Placing the editor's floating parts (0.4.0 M23-B): CreatorScreen puts its
## bars and pills over the world with these.

## Swatches the palette bar shows on a phone and on desktop, and at least.
const SHOWN_PHONE := 9
const SHOWN_DESK := 16
const SHOWN_MIN := 5
const SWATCH_DP := 34.0


## The palette bar's colours: an entry that is still black and has no cubes
## is an empty slot (ColourSwatch draws a clear colour as an outline), not
## a black swatch to pick by mistake.
static func bar_colours(m: CreatorModel) -> PackedColorArray:
	var p := m.layers.palette()
	var counts := PackedInt64Array()  # read once, and only when a black entry needs it
	for i in p.size():
		var c := p[i]
		if c.r + c.g + c.b > 0.0:
			continue
		if counts.is_empty():
			counts = m.project.source.world.colour_counts(m.edit.layer)
		if i + 1 >= counts.size() or counts[i + 1] == 0:
			c.a = 0.0
			p[i] = c
	return p


## One line when it fits, else wrapped to `width`; returns the label's size.
static func wrap(label: Label, width: float) -> Vector2:
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.custom_minimum_size.x = 0.0
	if label.get_combined_minimum_size().x <= width:
		return label.get_combined_minimum_size()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = width
	label.size.x = width
	return Vector2(width, label.get_combined_minimum_size().y)


static func put(c: Control, at: Vector2) -> void:
	c.set_anchors_preset(Control.PRESET_TOP_LEFT)
	c.size = c.get_combined_minimum_size()
	c.position = at.round()


## As many swatches as fit across `width` (a narrow phone shows fewer; the
## rest are behind More). Only when the width or the colours changed since
## `fitted` (kept by the caller) was filled in.
static func fit_palette(palette: PaletteBar, width: float, compact: bool, fitted: Array) -> void:
	var key := [width, compact, palette.colours.size()]
	if key == fitted:
		return
	fitted.assign(key)
	var n := SHOWN_PHONE if compact else SHOWN_DESK
	palette.set_layout(n, SWATCH_DP, not compact)
	while n > SHOWN_MIN and palette.get_combined_minimum_size().x > width:
		n -= 1
		palette.set_layout(n, SWATCH_DP, not compact)


## The world's top-left corner: under the top bar, right of the rail, in
## the screen's own units (the safe area's).
static func bars_corner(top_bar: CreatorTopBar, rail: CreatorRail) -> Vector2:
	return Vector2(rail.get_combined_minimum_size().x - rail.edge.insets.x,
		top_bar.get_combined_minimum_size().y - top_bar.edge.insets.y)


## The top bar and the rail reach past the safe area to the screen's edges,
## so no strip of world shows around them on a phone with a notch, a status
## bar or a gesture bar; their buttons stay inside it (EdgeInset). Placed
## afresh each time: a bar whose minimum shrank (phone shape, shorter title)
## shrinks back to the screen's width.
static func place_bars(top_bar: CreatorTopBar, rail: CreatorRail) -> void:
	var corner := bars_corner(top_bar, rail)
	var t := top_bar.edge.insets
	top_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top_bar.offset_left = -t.x
	top_bar.offset_top = -t.y
	top_bar.offset_right = t.z
	top_bar.offset_bottom = corner.y
	var r := rail.edge.insets
	rail.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	rail.offset_left = -r.x
	rail.offset_top = corner.y
	rail.offset_right = corner.x
	rail.offset_bottom = r.w


## Side sheets open under the top bar; `beside_rail` (the left ones) also
## clear the rail.
static func gap_sheets(world: Rect2, sheets: Array[Sheet], beside_rail: Array[Sheet]) -> void:
	for sheet in sheets:
		sheet.top_gap = world.position.y
	for sheet in beside_rail:
		sheet.edge_gap = world.position.x
