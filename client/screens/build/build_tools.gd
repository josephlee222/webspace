class_name BuildTools
extends GridContainer
## The build view's tool buttons (0.4.0 M20.22, mockups "Build view"):
## Place, Erase, Pick, Mirror, Undo, Redo, each an icon over its name. Two
## columns beside the build on a phone held sideways, one row at the
## bottom held upright, one column on the right on desktops (BuildScreen
## sets the shape). The tool in use and Mirror while on are filled with
## the accent colour; Undo and Redo grey out with nothing to take back.

signal tool_picked(tool: BuildModel.Tool)
signal mirror_pressed
signal undo_pressed
signal redo_pressed

const ICON_DP := 20.0

var place: IconButton
var erase: IconButton
var pick: IconButton
var mirror: IconButton
var undo: IconButton
var redo: IconButton


func _init() -> void:
	name = "Tools"
	place = _tool(IconButton.make(&"box", "Place", func() -> void: tool_picked.emit(BuildModel.Tool.PLACE), "Place"))
	erase = _tool(IconButton.make(&"eraser", "Erase", func() -> void: tool_picked.emit(BuildModel.Tool.ERASE), "Erase"))
	pick = _tool(IconButton.make(&"pipette", "Pick", func() -> void: tool_picked.emit(BuildModel.Tool.PICK), "Pick"))
	mirror = _tool(IconButton.make(&"flip-horizontal-2", "Mirror", func() -> void: mirror_pressed.emit(), "Mirror"))
	undo = _tool(IconButton.make(&"undo-2", "Undo", func() -> void: undo_pressed.emit(), "Undo"))
	redo = _tool(IconButton.make(&"redo-2", "Redo", func() -> void: redo_pressed.emit(), "Redo"))


## The order the shapes read in: sideways the grid pairs Place with Undo.
## Wider than `max_width` pixels with names under the icons, the names go
## (each button keeps its name for screen readers and as its tooltip).
func arrange(cols: int, side_dp: float, max_width := INF) -> void:
	columns = cols
	var order: Array[IconButton] = [place, erase, pick, mirror, undo, redo]
	if cols == 2:
		order = [place, undo, erase, redo, pick, mirror]
	for i in order.size():
		move_child(order[i], i)
		order[i].size_dp = side_dp
		order[i].text = order[i].tooltip_text
	if get_combined_minimum_size().x > max_width:
		for b in order:
			b.text = ""


## Shows the model's tool, mirror and history.
func show_state(m: BuildModel) -> void:
	place.style = &"AccentButton" if m.tool == BuildModel.Tool.PLACE else &""
	erase.style = &"AccentButton" if m.tool == BuildModel.Tool.ERASE else &""
	pick.style = &"AccentButton" if m.tool == BuildModel.Tool.PICK else &""
	mirror.style = &"AccentButton" if m.mirror else &""
	mirror.accessibility_description = tr("On") if m.mirror else tr("Off")
	undo.disabled = not m.can_undo()
	redo.disabled = not m.can_redo()


func _tool(b: IconButton) -> IconButton:
	b.name = b.text
	b.style = &""
	b.stacked = true
	b.icon_size = ICON_DP
	add_child(b)
	return b
