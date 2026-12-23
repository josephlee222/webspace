class_name RadioList
extends VBoxContainer
## One of a few, each on its own row with a ring that fills when it is the one:
## for choices whose names are too long for a SegmentedControl ("Most points
## when the time is up") and that are worth seeing at once, not in a Menu.
##
##     var list := RadioList.make(["Most points", "First to a score"], 0)
##     list.selected.connect(func(i: int) -> void: ...)

signal selected(index: int)

var rows: Array[ListRow] = []
var index := 0:
	set(v):
		index = v
		_show_index()


## `options`: the rows' words; `hints` (optional) a line under each.
static func make(options: Array, index_ := 0, hints: Array = []) -> RadioList:
	var l := RadioList.new()
	for i in options.size():
		var row := ListRow.make(options[i], String(hints[i]) if i < hints.size() else "")
		row.set_leading(Ring.new())
		row.wrap_title()
		row.pressed.connect(func() -> void: l._pick(i))
		l.rows.append(row)
		l.add_child(row)
	l.index = index_
	return l


func _init() -> void:
	B.spacing(self, &"none")


func _pick(i: int) -> void:
	if i == index:
		return
	index = i
	selected.emit(i)


func _show_index() -> void:
	for i in rows.size():
		(rows[i].leading as Ring).on = i == index
		rows[i].accessibility_description = tr("Chosen") if i == index else ""


## The ring in front of a row.
class Ring extends Control:
	const SIDE_DP := 20.0
	const LINE_DP := 2.0
	const DOT := 0.5
	var on := false:
		set(v):
			on = v
			queue_redraw()

	func _init() -> void:
		B.size(self, SIDE_DP, SIDE_DP)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		Ui.colors_changed.connect(queue_redraw)

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(c.x, c.y) - Ui.dp(LINE_DP)
		draw_arc(c, r, 0.0, TAU, 48, Ui.color(&"accent") if on else Ui.color(&"text2"), Ui.dp(LINE_DP), true)
		if on:
			draw_circle(c, r * DOT, Ui.color(&"accent"), true, -1.0, true)
