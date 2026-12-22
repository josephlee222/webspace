class_name PaletteBar
extends WorldPanel
## A row of colours to build with and a More button: as many swatches as
## `shown` (10 on a phone held sideways and on desktops, 7 upright), numbered 1
## to 0 on desktops, the rest in a PaletteSheet. When the colour in use is past
## the row, the last swatch shows it, so it is always in view.
##
##     var bar := PaletteBar.make(10, 36.0)
##     bar.set_colours(palette)
##     bar.picked.connect(func(i: int) -> void: ...)  # 1-based

signal picked(index: int)
signal more_pressed

## fit() keeps at least this many.
const LEAST := 3

var shown := 10
var swatch_dp := 36.0
var numbered := false
var colours := PackedColorArray()
var selected := 1
var row: HBoxContainer
var more: IconButton


static func make(shown_: int, swatch_dp_: float, numbered_ := false) -> PaletteBar:
	var b := PaletteBar.new()
	b.shown = shown_
	b.swatch_dp = swatch_dp_
	b.numbered = numbered_
	return b


func _init() -> void:
	super()
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	row = B.hbox(&"xs")
	row.name = "Row"
	add_child(row)
	more = IconButton.make(&"ellipsis", tr("More colours"), func() -> void: more_pressed.emit())
	more.name = "More"


## The palette (Color per colour, in order).
func set_colours(c: PackedColorArray) -> void:
	colours = c
	_render()


## Rings colour `index` (1-based).
func set_selected(index: int) -> void:
	selected = index
	_render()


## Changes how many swatches show, how big, and whether numbered.
func set_layout(shown_: int, swatch_dp_: float, numbered_: bool) -> void:
	shown = shown_
	swatch_dp = swatch_dp_
	numbered = numbered_
	_render()


## As many swatches as fit across `width` px, at most `most`: a narrow phone
## or a large UI size shows fewer, the rest are behind More.
func fit(width: float, most: int, swatch_dp_: float, numbered_: bool) -> void:
	set_layout(most, swatch_dp_, numbered_)
	while shown > LEAST and get_combined_minimum_size().x > width:
		shown -= 1
		_render()


## The palette indexes (1-based) the row shows now.
func visible_indexes() -> PackedInt32Array:
	var out := PackedInt32Array()
	var n := mini(shown, colours.size())
	for i in n:
		out.append(i + 1)
	if colours.size() > n and n > 0 and selected > n:
		out[n - 1] = selected
	return out


func _render() -> void:
	var idx := visible_indexes()
	if more.get_parent():
		row.remove_child(more)
	while row.get_child_count() > idx.size():
		var c := row.get_child(row.get_child_count() - 1)
		row.remove_child(c)
		c.queue_free()
	while row.get_child_count() < idx.size():
		var s := ColourSwatch.make(Color.WHITE, swatch_dp)
		var slot := row.get_child_count()
		s.pressed.connect(func() -> void: picked.emit(visible_indexes()[slot]))
		row.add_child(s)
	for k in idx.size():
		var s := row.get_child(k) as ColourSwatch
		var i: int = idx[k]
		s.name = "Swatch%d" % (k + 1)
		s.colour = colours[i - 1]
		s.size_dp = swatch_dp
		s.selected = i == selected
		s.number = str(i % 10) if numbered and i <= 10 else ""
		s.accessibility_name = tr("Colour %d") % i
	more.size_dp = swatch_dp
	more.visible = colours.size() > shown
	row.add_child(more)
