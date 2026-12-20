class_name WrapRow
extends Container
## A row that wraps (device session 1, v0.4.0): laid out exactly like an
## HBoxContainer while its children fit (expand flags and stretch ratios
## share the width the same way), and onto more lines, each laid out the
## same, once they don't. Its minimum width is its widest child, so a row
## of four buttons on a phone's side sheet wraps instead of pushing the
## sheet off the screen. HFlowContainer shares a line differently (extra
## space on top of each minimum), which would move every pane's row.
##
##     var row := B.wrap_row(&"Snug", [a, b, c])
##
## The gap between children and between lines is the theme's `separation`
## for its type variation (B.wrap_row sets "<gap>HBox", the HBox styles).

## The lines of the last layout, as arrays of children (tests read it).
var lines: Array = []


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_SORT_CHILDREN:
			_lay_out()
		NOTIFICATION_RESIZED:
			update_minimum_size()  # a new width can change the line count
		NOTIFICATION_THEME_CHANGED:
			update_minimum_size()


func _get_minimum_size() -> Vector2:
	var kids := _kids()
	if kids.is_empty():
		return Vector2.ZERO
	var widest := 0.0
	for c in kids:
		widest = maxf(widest, c.get_combined_minimum_size().x)
	var height := 0.0
	var split := _split(kids, size.x if size.x > 0.0 else INF)
	for line: Array in split:
		height += _line_height(line)
	return Vector2(widest, height + _gap() * float(split.size() - 1))


func _lay_out() -> void:
	var kids := _kids()
	lines = _split(kids, size.x)
	var y := 0.0
	var rtl := is_layout_rtl()
	for line: Array in lines:
		var h := _line_height(line)
		var widths := shares(line, size.x, _gap())
		var x := 0.0
		for i in line.size():
			var c: Control = line[i]
			var r := Rect2(x, y, widths[i], h)
			if rtl:
				r.position.x = size.x - x - widths[i]
			fit_child_in_rect(c, r)
			x += widths[i] + _gap()
		y += h + _gap()


## The width each child of a line gets, as an HBoxContainer shares it:
## children without SIZE_EXPAND keep their minimum, the rest split what is
## left by stretch ratio, and one whose share is under its minimum keeps
## its minimum and leaves the share to the others.
static func shares(line: Array, width: float, gap: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var space := width - gap * float(maxi(line.size() - 1, 0))
	var growing: Array[int] = []
	for i in line.size():
		var c: Control = line[i]
		out.append(c.get_combined_minimum_size().x)
		if c.size_flags_horizontal & Control.SIZE_EXPAND:
			growing.append(i)
		else:
			space -= out[i]
	var settled := false
	while not settled and not growing.is_empty():
		settled = true
		var total := 0.0
		for i in growing:
			total += maxf((line[i] as Control).size_flags_stretch_ratio, 0.0)
		for i in growing:
			var share := space * maxf((line[i] as Control).size_flags_stretch_ratio, 0.0) / maxf(total, 0.0001)
			if share < out[i]:
				space -= out[i]
				growing.erase(i)
				settled = false
				break
		if settled:
			for i in growing:
				out[i] = space * maxf((line[i] as Control).size_flags_stretch_ratio, 0.0) / maxf(total, 0.0001)
	return out


## Children in lines no wider than `width` (a child wider than it gets a
## line of its own).
func _split(kids: Array[Control], width: float) -> Array:
	var out: Array = []
	var line: Array = []
	var used := 0.0
	for c in kids:
		var w := c.get_combined_minimum_size().x
		if not line.is_empty() and used + _gap() + w > width + 0.5:
			out.append(line)
			line = []
			used = 0.0
		used += w if line.is_empty() else _gap() + w
		line.append(c)
	if not line.is_empty():
		out.append(line)
	return out


func _line_height(line: Array) -> float:
	var h := 0.0
	for c: Control in line:
		h = maxf(h, c.get_combined_minimum_size().y)
	return h


func _gap() -> float:
	return float(get_theme_constant(&"separation", theme_type_variation if theme_type_variation != &"" else &"HBoxContainer"))


func _kids() -> Array[Control]:
	var out: Array[Control] = []
	for c in get_children():
		if c is Control and (c as Control).visible and not (c as Control).top_level:
			out.append(c)
	return out
