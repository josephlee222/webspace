class_name FitGrid
extends Container
## Equal cells in as many columns as fit the width, up to `max_columns`: the
## words of a recovery phrase, tiles (TileGrid). A GridContainer keeps its
## column count and grows past a narrow phone instead.
##
##     var words := FitGrid.make(3)
##     B.add(words, chips)

## Most columns, whatever the width (0: as many as fit).
var max_columns := 0:
	set(v):
		max_columns = v
		update_minimum_size()
		queue_sort()
## Columns in the last layout.
var columns := 1


static func make(max_columns_ := 0, children: Array = []) -> FitGrid:
	var g := FitGrid.new()
	g.max_columns = max_columns_
	return B.add(g, children)


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: queue_sort())


## Least width of a cell, px (its widest child may need more).
func _least_cell() -> float:
	return 0.0


## After each layout (TileGrid links the focus of its rows).
func _placed(_cells_: Array[Control]) -> void:
	pass


func _gap() -> float:
	return Ui.dp(UiTokens.SPACE_SM)


func _cells() -> Array[Control]:
	var out: Array[Control] = []
	for c in get_children():
		if c is Control and (c as Control).visible:
			out.append(c)
	return out


func _cell_width() -> float:
	var w := _least_cell()
	for c in _cells():
		w = maxf(w, c.get_combined_minimum_size().x)
	return w


func _row_height() -> float:
	var h := 0.0
	for c in _cells():
		h = maxf(h, c.get_combined_minimum_size().y)
	return h


func _fit(width: float) -> int:
	var cell := _cell_width()
	var n := maxi(1, floori((width + _gap()) / (cell + _gap())))
	return n if max_columns <= 0 else mini(n, max_columns)


## One cell wide; as tall as the rows at the current width.
func _get_minimum_size() -> Vector2:
	var n := _cells().size()
	if n == 0:
		return Vector2.ZERO
	var cols := _fit(size.x) if size.x > 0.0 else 1
	var rows := ceili(float(n) / cols)
	return Vector2(_cell_width(), rows * _row_height() + (rows - 1) * _gap())


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN:
		_layout()
	elif what == NOTIFICATION_RESIZED:
		var cols := _fit(size.x)
		if cols != columns:
			columns = cols
			update_minimum_size()


## Equal cells across the width, rows as tall as the tallest cell.
func _layout() -> void:
	var cells := _cells()
	if cells.is_empty():
		return
	columns = _fit(size.x)
	var gap := _gap()
	var w := (size.x - gap * (columns - 1)) / columns
	var h := _row_height()
	for i in cells.size():
		var col := i % columns
		var row := i / columns
		fit_child_in_rect(cells[i], Rect2(col * (w + gap), row * (h + gap), w, h))
	_placed(cells)
