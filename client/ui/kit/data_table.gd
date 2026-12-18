class_name DataTable
extends Control
## Rows of short values in columns (v0.2 M10-C): the debug menu's Logic
## page (variables, states, events) and, from M11, pane tables. Drawn, not
## built from Labels, so a table refreshed four times a second with
## hundreds of rows costs a few draw calls and no node churn.
##
##     var t := DataTable.make([{title = "Name"}, {title = "Value", mono = true, expand = true}])
##     t.set_rows([["presses", "3"], ["flow", "true"]])
##     t.highlight(0)
##
## Columns: `title`, `width_dp` (fixed) or `expand` (shares what is left),
## `mono` (monospace: numbers and ids line up), `data` (true by default: the
## cells are shown as given, never translated). Cells that don't fit end
## in "…". At most MAX_ROWS rows; set_rows() keeps the last ones.

const MAX_ROWS := 256
const ROW_DP := 24.0
const HEADER_DP := 28.0
const PAD_DP := 8.0
## Default width of a column that neither sets width_dp nor expands.
const COLUMN_DP := 96.0
const TEXT_DP := UiTokens.TYPE_CAPTION

## Shown when there are no rows.
var empty_text := "Nothing yet":
	set(v):
		empty_text = v
		queue_redraw()

var columns: Array[Dictionary] = []
var rows: Array = []
var highlighted := -1

var _lines: Array = []  # per row, per column: TextLine (made at the width they get)
var _header: Array[TextLine] = []
var _widths := PackedFloat32Array()
var _dirty := true


static func make(cols: Array) -> DataTable:
	var t := DataTable.new()
	for c: Dictionary in cols:
		t.columns.append(c)
	return t


func _init() -> void:
	name = "DataTable"
	mouse_filter = Control.MOUSE_FILTER_PASS  # scroll containers still drag it
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clip_contents = true


func _on_scale(_s: float) -> void:
	_invalidate()


func _ready() -> void:
	resized.connect(_invalidate)
	Ui.colors_changed.connect(queue_redraw)
	Ui.scale_changed.connect(_on_scale)
	_refresh_size()


## Replaces the rows (each an Array or PackedStringArray of cells). Does
## nothing when they did not change.
func set_rows(new_rows: Array) -> void:
	var kept := new_rows.slice(maxi(new_rows.size() - MAX_ROWS, 0))
	var plain: Array = []
	for r: Variant in kept:
		var cells: Array = []
		for c: Variant in r:
			cells.append(str(c))
		plain.append(cells)
	if plain == rows:
		return
	rows = plain
	if highlighted >= rows.size():
		highlighted = -1
	accessibility_name = tr("%d rows") % rows.size()
	_invalidate()
	_refresh_size()


## Marks row `i` (-1: none), e.g. the newest event.
func highlight(i: int) -> void:
	highlighted = i
	queue_redraw()


func _refresh_size() -> void:
	var h := Ui.dp(HEADER_DP) + Ui.dp(ROW_DP) * maxi(rows.size(), 1)
	custom_minimum_size.y = h


func _invalidate() -> void:
	_dirty = true
	queue_redraw()


func _layout() -> void:
	_dirty = false
	var pad := Ui.dp(PAD_DP)
	var fixed := 0.0
	var expanders := 0
	_widths.resize(columns.size())
	for i in columns.size():
		var c := columns[i]
		if c.get("expand", false):
			expanders += 1
			continue
		_widths[i] = Ui.dp(float(c.get("width_dp", COLUMN_DP)))
		fixed += _widths[i]
	var left := maxf(size.x - fixed, 0.0)
	for i in columns.size():
		if columns[i].get("expand", false):
			_widths[i] = left / expanders
	var font_size := roundi(Ui.dp(TEXT_DP))
	_header.clear()
	for i in columns.size():
		_header.append(_line(tr(String(columns[i].get("title", ""))), get_theme_font(&"font", &"HeadingLabel"),
			font_size, _widths[i] - pad * 2.0))
	_lines.clear()
	for r: Array in rows:
		var line: Array = []
		for i in columns.size():
			var text: String = r[i] if i < r.size() else ""
			if not columns[i].get("data", true):
				text = tr(text)
			var font := get_theme_font(&"font", &"MonoLabel") if columns[i].get("mono", false) \
				else get_theme_font(&"font", &"Label")
			line.append(_line(text, font, font_size, _widths[i] - pad * 2.0))
		_lines.append(line)


static func _line(text: String, font: Font, font_size: int, width: float) -> TextLine:
	var t := TextLine.new()
	t.add_string(text, font, font_size)
	t.width = maxf(width, 1.0)
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return t


func _draw() -> void:
	if _dirty:
		_layout()
	var pad := Ui.dp(PAD_DP)
	var head_h := Ui.dp(HEADER_DP)
	var row_h := Ui.dp(ROW_DP)
	var text := Ui.color(&"text")
	var muted := Ui.color(&"muted")
	draw_line(Vector2(0, head_h - 0.5), Vector2(size.x, head_h - 0.5), Ui.color(&"border"), 1.0)
	var x := 0.0
	for i in _header.size():
		var line: TextLine = _header[i]
		line.draw(get_canvas_item(), Vector2(x + pad, (head_h - line.get_size().y) * 0.5), muted)
		x += _widths[i]
	if rows.is_empty():
		var empty := _line(tr(empty_text), get_theme_font(&"font", &"Label"), roundi(Ui.dp(TEXT_DP)), size.x - pad * 2.0)
		empty.draw(get_canvas_item(), Vector2(pad, head_h + (row_h - empty.get_size().y) * 0.5), muted)
		return
	var stripe := Ui.color(&"text")
	stripe.a = 0.04
	var mark := Ui.color(&"accent")
	mark.a = 0.18
	for r in _lines.size():
		var y := head_h + r * row_h
		if r == highlighted:
			draw_rect(Rect2(0, y, size.x, row_h), mark)
		elif r % 2 == 1:
			draw_rect(Rect2(0, y, size.x, row_h), stripe)
		x = 0.0
		for i in (_lines[r] as Array).size():
			var line: TextLine = _lines[r][i]
			line.draw(get_canvas_item(), Vector2(x + pad, y + (row_h - line.get_size().y) * 0.5), text)
			x += _widths[i]
