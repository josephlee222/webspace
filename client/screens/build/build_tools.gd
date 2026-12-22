class_name BuildTools
extends ToolGroup
## The build view's tools (mockups "Build view"): Place, Erase and Pick (one in
## use) and Mirror (on or off), each an icon over its name, filled so they read
## over the build. A column beside the build on a phone held sideways and on
## desktops, one row at the bottom held upright (BuildScreen sets the shape).
## Undo and Redo sit in the top row, as in the editor (`undo`, `redo`:
## BuildScreen places them).

signal tool_picked(tool: BuildModel.Tool)
signal mirror_pressed
signal undo_pressed
signal redo_pressed

const TOOLS := {&"place": BuildModel.Tool.PLACE, &"erase": BuildModel.Tool.ERASE, &"pick": BuildModel.Tool.PICK}

var undo: IconButton
var redo: IconButton


func _init() -> void:
	super()
	look = &"filled"
	add_section(&"tool", Kind.PICK_ONE, [
		{id = &"place", icon = &"box", text = "Place"},
		{id = &"erase", icon = &"eraser", text = "Erase"},
		{id = &"pick", icon = &"pipette", text = "Pick"}])
	add_section(&"mirror", Kind.TOGGLES, [{id = &"mirror", icon = &"flip-horizontal-2", text = "Mirror"}])
	picked.connect(func(id: StringName) -> void: tool_picked.emit(TOOLS[id]))
	toggled.connect(func(_id: StringName, _on: bool) -> void: mirror_pressed.emit())
	undo = B.named(IconButton.make(&"undo-2", _tip(tr("Undo"), InputActions.BUILD_UNDO), undo_pressed.emit), "Undo")
	redo = B.named(IconButton.make(&"redo-2", _tip(tr("Redo"), InputActions.BUILD_REDO), redo_pressed.emit), "Redo")


## `across` buttons side by side in a column (`down`), or one row. Wider
## than `max_width` or taller than `max_height` pixels with names under the
## icons, the names go (each button keeps its name for screen readers and
## as its tooltip), and a column still too tall becomes two.
func arrange(down: bool, across_: int, side_dp: float, max_width := INF, max_height := INF) -> void:
	turn(down)
	across = across_
	size_dp = side_dp
	labels = Labels.UNDER
	var need := get_combined_minimum_size()
	if need.x > max_width or need.y > max_height:
		labels = Labels.NONE
	if down and get_combined_minimum_size().y > max_height:
		across = across_ + 1  # shorter: another column


## Shows the model's tool, mirror and history.
func show_state(m: BuildModel) -> void:
	pick(TOOLS.find_key(m.tool))
	set_on(&"mirror", m.mirror)
	undo.disabled = not m.can_undo()
	redo.disabled = not m.can_redo()


## "Undo (Ctrl+Z)", with the key the person has it on.
static func _tip(text: String, action: StringName) -> String:
	return B.shortcut_tip(text, InputRemap.describe(InputRemap.binding(action, InputRemap.Slot.KEYS)))
