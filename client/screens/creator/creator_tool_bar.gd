class_name CreatorToolBar
extends WorldPanel
## The tool's options over the world, top left (mockups "Main" and
## "PhoneEditor"): for Blocks the shapes (Place, Box, Line, Sphere, Fill,
## Extrude), the eraser, mirror and the pipette; for Paint the brush or replace
## and the pipette. A ToolGroup: the option in use is filled with the accent
## colour, and on a phone the shapes fold into one button that opens a menu.

signal shape_picked(shape: CreatorEdit.Shape)
signal paint_picked(paint: CreatorEdit.Paint)
signal erase_pressed
signal mirror_pressed
signal pick_pressed

const SHAPES := {&"place": CreatorEdit.Shape.PLACE, &"box": CreatorEdit.Shape.BOX, &"line": CreatorEdit.Shape.LINE,
	&"sphere": CreatorEdit.Shape.SPHERE, &"fill": CreatorEdit.Shape.FILL, &"extrude": CreatorEdit.Shape.EXTRUDE}
const PAINTS := {&"brush": CreatorEdit.Paint.BRUSH, &"replace": CreatorEdit.Paint.REPLACE}
const BUTTON_DP := 40.0

var tools: ToolGroup
var _fitted := []  # what fit() last fitted


func _init() -> void:
	super()
	name = "ToolBar"
	tools = ToolGroup.make(false, ToolGroup.Labels.BESIDE)
	tools.size_dp = BUTTON_DP
	tools.add_section(&"shape", ToolGroup.Kind.PICK_ONE, [
		{id = &"place", icon = &"box", text = "Place"},
		{id = &"box", icon = &"square", text = "Box"},
		{id = &"line", icon = &"minus", text = "Line"},
		{id = &"sphere", icon = &"circle", text = "Sphere"},
		{id = &"fill", icon = &"paint-bucket", text = "Fill"},
		{id = &"extrude", icon = &"arrow-up-from-line", text = "Extrude"}], "Shape")
	tools.add_section(&"paint", ToolGroup.Kind.PICK_ONE, [
		{id = &"brush", icon = &"paintbrush", text = "Brush"},
		{id = &"replace", icon = &"replace", text = "Replace", tip = tr("Replace a colour")}])
	tools.add_section(&"edit", ToolGroup.Kind.TOGGLES, [
		{id = &"erase", icon = &"eraser", text = "Eraser", tip = B.shortcut_tip(tr("Eraser"), "X"), icon_only = true},
		{id = &"mirror", icon = &"flip-horizontal-2", text = "Mirror", tip = B.shortcut_tip(tr("Mirror"), "M"),
			icon_only = true},
		{id = &"pick", icon = &"pipette", text = "Pick a colour", tip = B.shortcut_tip(tr("Pick a colour"), "Alt+click"),
			icon_only = true}])
	tools.picked.connect(func(id: StringName) -> void:
		if SHAPES.has(id):
			shape_picked.emit(SHAPES[id])
		else:
			paint_picked.emit(PAINTS[id]))
	tools.toggled.connect(_toggled)
	add_child(tools)


func _toggled(id: StringName, _on: bool) -> void:
	if id == &"erase":
		erase_pressed.emit()
	elif id == &"mirror":
		mirror_pressed.emit()
	else:
		pick_pressed.emit()


## On a phone the shapes fold into one button and a menu.
func arrange(compact: bool) -> void:
	tools.folded = compact


## In `room` px of width: without names when they don't fit, and as a column
## when the icons don't either (a phone held upright at a large UI size).
func fit(room: float) -> void:
	var key := [room, Ui.ui_scale, tools.folded, tools.reachable().size(), tools.button(&"mirror").label]
	if key == _fitted:
		return
	_fitted = key
	tools.labels = ToolGroup.Labels.BESIDE
	tools.turn(false)
	if get_combined_minimum_size().x > room:
		tools.labels = ToolGroup.Labels.NONE
	if get_combined_minimum_size().x > room:
		tools.turn(true)


func show_state(m: CreatorModel) -> void:
	var blocks := m.tools.tool == CreatorTools.Tool.BLOCKS
	var painting := m.tools.tool == CreatorTools.Tool.PAINT
	visible = blocks or painting
	tools.show_section(&"shape", blocks)
	tools.show_section(&"paint", painting)
	tools.show_tool(&"erase", blocks)
	tools.show_tool(&"mirror", blocks)
	tools.pick(&"" if m.edit.erase else SHAPES.find_key(m.edit.shape), &"shape")
	tools.pick(PAINTS.find_key(m.edit.paint))
	tools.set_on(&"erase", m.edit.erase)
	tools.set_on(&"mirror", m.tools.mirror_axis >= 0)
	tools.set_on(&"pick", m.edit.picking)
	var mirror := tools.button(&"mirror")
	mirror.label = {-1: "", 0: "X", 2: "Z"}[m.tools.mirror_axis]
	mirror.accessibility_name = tr("Mirror")  # not "X"
	mirror.accessibility_description = tr("Off") if m.tools.mirror_axis < 0 else tr("Across %s") % mirror.label
