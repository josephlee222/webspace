class_name PaletteSheet
extends Sheet
## Every colour of a palette in a grid (0.4.0 M20.23, the build view's
## More): a bottom sheet on a phone held upright, a side panel elsewhere.
## Picking one closes it.

signal picked(index: int)

## Swatch side and columns.
const SWATCH_DP := 44.0
const COLUMNS := 6
const SIDE_DP := 340.0

var grid: GridContainer


func _init() -> void:
	super()
	name = "Colours"
	title = tr("Colours")
	side_width = SIDE_DP
	sheet_fraction = 0.5
	grid = B.grid(COLUMNS)
	grid.name = "Grid"
	content.add_child(grid)
	fit_to = grid


## Fills the grid with `colours`, `selected` (1-based) ringed.
func show_colours(colours: PackedColorArray, selected: int) -> void:
	for c in grid.get_children():
		grid.remove_child(c)
		c.queue_free()
	for i in colours.size():
		var s := ColourSwatch.make(colours[i], SWATCH_DP, tr("Colour %d") % (i + 1))
		s.name = "Swatch%d" % (i + 1)
		s.selected = i + 1 == selected
		s.pressed.connect(func() -> void:
			picked.emit(i + 1)
			close())
		grid.add_child(s)
