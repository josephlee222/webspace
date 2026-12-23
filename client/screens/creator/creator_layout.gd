class_name CreatorLayout
extends RefCounted
## Placing the editor's floating parts: CreatorScreen puts its bars and pills
## over the world with these.

## Swatches the palette bar shows on a phone and on desktop, at most.
const SHOWN_PHONE := 9
const SHOWN_DESK := 16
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
	label.update_minimum_size()  # Label leaves it for its next draw
	if label.get_combined_minimum_size().x <= width:
		return label.get_combined_minimum_size()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = width
	label.size.x = width
	label.update_minimum_size()
	return Vector2(width, label.get_combined_minimum_size().y)


static func put(c: Control, at: Vector2) -> void:
	c.set_anchors_preset(Control.PRESET_TOP_LEFT)
	c.size = c.get_combined_minimum_size()
	c.position = at.round()


## The palette bar fitted to `width`. Only when the width or the colours
## changed since `fitted` (kept by the caller) was filled in.
static func fit_palette(palette: PaletteBar, width: float, compact: bool, fitted: Array) -> void:
	var key := [width, compact, palette.colours.size()]
	if key == fitted:
		return
	fitted.assign(key)
	palette.fit(width, SHOWN_PHONE if compact else SHOWN_DESK, SWATCH_DP, not compact)


## The tool or action bar at the world's top left and the grid's height at
## its top right, under the bar where both don't fit side by side.
static func place_tools(world: Rect2, margin: float, bars: Array[Control], plane: Control) -> void:
	var need := plane.get_combined_minimum_size()
	var at := Vector2(world.end.x - margin - need.x, world.position.y + margin)
	for bar in bars:
		bar.call(&"fit", world.size.x - 2.0 * margin)
		put(bar, world.position + Vector2(margin, margin))
		if bar.visible and bar.position.x + bar.size.x + margin > at.x:
			at.y = bar.position.y + bar.size.y + margin
	put(plane, at)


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
