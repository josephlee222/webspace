class_name CreatorToolBar
extends PanelContainer
## The tool's options over the world, top left (0.4.0 M23-B, mockups
## "Main" and "PhoneEditor"): for Blocks the shapes (Place, Box, Line,
## Sphere, Fill, Extrude), the eraser, mirror and the pipette; for Paint
## the brush or replace and the pipette. On a phone the shapes fold into
## one button that opens a menu. The option in use is filled with the
## accent colour.

signal shape_picked(shape: CreatorEdit.Shape)
signal paint_picked(paint: CreatorEdit.Paint)
signal erase_pressed
signal mirror_pressed
signal pick_pressed

const SHAPES := [
	{shape = CreatorEdit.Shape.PLACE, icon = &"box", text = "Place"},
	{shape = CreatorEdit.Shape.BOX, icon = &"square", text = "Box"},
	{shape = CreatorEdit.Shape.LINE, icon = &"minus", text = "Line"},
	{shape = CreatorEdit.Shape.SPHERE, icon = &"circle", text = "Sphere"},
	{shape = CreatorEdit.Shape.FILL, icon = &"paint-bucket", text = "Fill"},
	{shape = CreatorEdit.Shape.EXTRUDE, icon = &"arrow-up-from-line", text = "Extrude"},
]
const BUTTON_DP := 40.0

var shapes: Array[IconButton] = []
var shape_menu_button: IconButton
var brush: IconButton
var replace: IconButton
var erase: IconButton
var mirror: IconButton
var pick: IconButton
var menu: Menu
var _compact := false
var _shape := CreatorEdit.Shape.PLACE


func _init() -> void:
	name = "ToolBar"
	theme_type_variation = &"ScrimChip"
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var row := B.hbox(&"Snug")
	for s: Dictionary in SHAPES:
		var shape: CreatorEdit.Shape = s.shape
		var b := IconButton.make(s.icon, tr(s.text), func() -> void: shape_picked.emit(shape), tr(s.text))
		b.name = s.text
		shapes.append(b)
		row.add_child(b)
	shape_menu_button = B.named(IconButton.make(&"box", tr("Shape"), _open_menu, tr("Place")), "ShapeMenu") as IconButton
	row.add_child(shape_menu_button)
	brush = B.named(IconButton.make(&"paintbrush", tr("Brush"), func() -> void: paint_picked.emit(CreatorEdit.Paint.BRUSH),
		tr("Brush")), "Brush") as IconButton
	replace = B.named(IconButton.make(&"replace", tr("Replace a colour"),
		func() -> void: paint_picked.emit(CreatorEdit.Paint.REPLACE), tr("Replace")), "Replace") as IconButton
	erase = B.named(IconButton.make(&"eraser", B.shortcut_tip(tr("Eraser"), "X"), func() -> void: erase_pressed.emit()),
		"Eraser") as IconButton
	mirror = B.named(IconButton.make(&"flip-horizontal-2", B.shortcut_tip(tr("Mirror"), "M"),
		func() -> void: mirror_pressed.emit()), "Mirror") as IconButton
	pick = B.named(IconButton.make(&"pipette", B.shortcut_tip(tr("Pick a colour"), "Alt+click"),
		func() -> void: pick_pressed.emit()), "Pick") as IconButton
	B.add(row, [brush, replace, erase, mirror, pick])
	for b: IconButton in shapes + [shape_menu_button, brush, replace, erase, mirror, pick]:
		b.size_dp = BUTTON_DP
	add_child(row)


func arrange(compact: bool) -> void:
	_compact = compact
	for b in shapes:
		b.text = "" if compact else b.tooltip_text


func show_state(m: CreatorModel) -> void:
	var blocks := m.tool == CreatorModel.Tool.BLOCKS
	var painting := m.tool == CreatorModel.Tool.PAINT
	visible = blocks or painting
	_shape = m.edit.shape
	for i in shapes.size():
		shapes[i].visible = blocks and not _compact
		shapes[i].style = &"AccentButton" if SHAPES[i].shape == _shape and not m.edit.erase else &"FlatButton"
	shape_menu_button.visible = blocks and _compact
	shape_menu_button.icon_name = SHAPES[_shape].icon
	shape_menu_button.text = tr(SHAPES[_shape].text)
	brush.visible = painting
	replace.visible = painting
	brush.style = &"AccentButton" if m.edit.paint == CreatorEdit.Paint.BRUSH else &"FlatButton"
	replace.style = &"AccentButton" if m.edit.paint == CreatorEdit.Paint.REPLACE else &"FlatButton"
	erase.visible = blocks
	erase.style = &"AccentButton" if m.edit.erase else &"FlatButton"
	erase.accessibility_description = tr("On") if m.edit.erase else tr("Off")
	mirror.visible = blocks
	mirror.style = &"AccentButton" if m.mirror_axis >= 0 else &"FlatButton"
	mirror.text = {-1: "", 0: "X", 2: "Z"}[m.mirror_axis]
	mirror.accessibility_description = tr("Off") if m.mirror_axis < 0 else tr("Across %s") % mirror.text
	pick.style = &"AccentButton" if m.picking else &"FlatButton"


func _open_menu() -> void:
	var items: Array = []
	for s: Dictionary in SHAPES:
		items.append({id = StringName(s.text), text = s.text, icon = s.icon})
	menu = Menu.make(items, tr("Shape"))
	menu.picked.connect(func(id: StringName) -> void:
		for s: Dictionary in SHAPES:
			if StringName(s.text) == id:
				shape_picked.emit(s.shape))
	menu.open_at(shape_menu_button)
