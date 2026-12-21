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
	var p := m.palette()
	var counts := PackedInt64Array()  # read once, and only when a black entry needs it
	for i in p.size():
		var c := p[i]
		if c.r + c.g + c.b > 0.0:
			continue
		if counts.is_empty():
			counts = m.source.world.colour_counts(m.edit.layer)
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
