class_name CreatorToolBar
extends PanelContainer
## The tool's options over the world, top left (0.4.0 M23-B, mockups
## "Main" and "PhoneEditor"): for Blocks the shapes (Place, Box, Line,
## Sphere, Fill, Extrude), the eraser, mirror and the pipette; for Paint
## the brush or replace and the pipette. A ToolGroup (0.4.0 M26.10): the
## option in use is filled with the accent colour, and on a phone the
## shapes fold into one button that opens a menu.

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


func _init() -> void:
	name = "ToolBar"
	theme_type_variation = &"ScrimChip"
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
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
	mirror.text = {-1: "", 0: "X", 2: "Z"}[m.tools.mirror_axis]
	mirror.accessibility_description = tr("Off") if m.tools.mirror_axis < 0 else tr("Across %s") % mirror.text
