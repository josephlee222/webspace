class_name Menu
extends Overlay
## A list of actions for one thing (UI kit 2, K1): a popover next to the
## button or card it belongs to on desktop, an action sheet along the
## bottom on phones. Replaces Godot's PopupMenu, which is small on phones
## and ignores the kit theme.
##
##     var m := Menu.make([
##         {id = &"open", text = "Open", icon = &"external-link"},
##         {id = &"remove", text = "Remove", icon = &"trash-2", destructive = true},
##     ], "Plaza")
##     m.picked.connect(func(id: StringName) -> void: ...)
##     m.open_at(card)

signal picked(id: StringName)

var list: MenuList
var title_label: Label
var _column: VBoxContainer


static func make(items: Array = [], title := "") -> Menu:
	var m := Menu.new()
	m.list.add(items)
	m.title = title
	return m


func _init() -> void:
	super()
	name = "Menu"
	layer = 4  # UiStack.Layer.MENU
	desktop_style = &"MenuPanel"
	desktop_width = 240.0
	_column = VBoxContainer.new()
	_column.theme_type_variation = &"TightVBox"
	panel.add_child(_column)
	title_label = Text.line("", &"CaptionLabel")
	title_label.visible = false
	title_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # the thing's name: data
	_column.add_child(title_label)
	list = MenuList.new()
	list.picked.connect(pick)
	_column.add_child(list)


## Shown above the items on phones (the thing the menu is about, such as a
## space's title: shown as is, never translated).
var title: String:
	get:
		return title_label.text
	set(value):
		title_label.text = value
		title_label.visible = value != "" and compact


func _prepare() -> void:
	title_label.visible = title_label.text != "" and compact
	if title_label.visible:
		title_label.custom_minimum_size.y = Ui.dp(32)
		title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER


## Menus opened by a tap or click get no focus ring; from keys or a
## gamepad the first item takes focus (Overlay._focus_first).


func pick(id: StringName) -> void:
	if not is_open():
		return
	close()
	picked.emit(id)
