class_name AddressSheet
extends Control
## The phone's address and menu panel (plan M6.11): the title pill opens it
## to type an address (full width, with suggestions), and the ⋯ button opens
## it for the commands that do not fit the compact bar: Forward, Reload,
## Bookmark, Home, Settings. It covers the top of the screen over a dimmed
## world; Cancel, Back or a tap outside closes it.

signal submitted(address: String)
signal command(id: StringName)
signal typing_changed(typing: bool)

## Commands shown as chips, in order: id, icon, label.
const COMMANDS := [
	[&"forward", &"chevron-right", "Forward"],
	[&"reload", &"rotate-cw", "Reload"],
	[&"bookmark", &"star", "Bookmark"],
	[&"share", &"share-2", "Share"],
	[&"home", &"house", "Home"],
	[&"settings", &"settings", "Settings"],
]

var field: TextField
var panel: PanelContainer
var chips: HFlowContainer
var suggest: AddressSuggest
var _chip_buttons := {}  # id -> IconButton


func _init() -> void:
	name = "AddressSheet"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	UiStack.track(self, UiStack.Layer.SHEET)
	var dim := ColorRect.new()
	dim.color = Ui.color(&"scrim")
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.gui_input.connect(func(e: InputEvent) -> void:
		if (e is InputEventMouseButton or e is InputEventScreenTouch) and e.pressed:
			close())
	add_child(dim)
	panel = PanelContainer.new()
	panel.theme_type_variation = &"Toolbar"
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE)
	add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)
	var row := HBoxContainer.new()
	box.add_child(row)
	field = TextField.new()
	field.name = "Address"
	field.edit_style = &"AddressEdit"
	field.leading_icon = &"search"
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	field.placeholder = "Type a space address"
	field.edit.accessibility_name = "Address"
	field.keyboard = TextField.KEYBOARD_URL
	field.submitted.connect(_on_submit)
	field.edit.focus_entered.connect(func() -> void: typing_changed.emit(true))
	field.edit.focus_exited.connect(func() -> void: typing_changed.emit(false))
	row.add_child(field)
	var cancel := Button.new()
	cancel.name = "Cancel"
	cancel.text = "Cancel"
	cancel.theme_type_variation = &"TextButton"
	cancel.focus_mode = Control.FOCUS_ALL
	cancel.custom_minimum_size = Vector2(Ui.dp(Ui.MIN_TOUCH), Ui.dp(Ui.MIN_TOUCH))
	cancel.pressed.connect(close)
	row.add_child(cancel)
	chips = HFlowContainer.new()
	chips.name = "Commands"
	box.add_child(chips)
	for c: Array in COMMANDS:
		var id: StringName = c[0]
		var b := IconButton.make(c[1], c[2], func() -> void: _run(id), c[2])
		b.style = &"ChipButton"
		b.name = String(id).capitalize()
		chips.add_child(b)
		_chip_buttons[id] = b
	suggest = AddressSuggest.new()
	add_child(suggest)
	suggest.attach(field.edit)
	suggest.chosen.connect(func(a: String) -> void:
		close()
		submitted.emit(a))


func _ready() -> void:
	Ui.bleed(get_child(0) as Control)  # the dim reaches under notches
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func is_open() -> bool:
	return visible


## Opens the panel. With `typing`, the field takes focus (the keyboard
## comes up); from the ⋯ button it does not.
func open(address: String, typing: bool) -> void:
	field.text = address
	Motion.show(self, Motion.Kind.DROP)
	if typing:
		field.edit.grab_focus()
		field.edit.select_all()


func close() -> void:
	if not visible:
		return
	field.edit.release_focus()
	suggest.close()
	Motion.hide(self, Motion.Kind.DROP)


## Greys out commands that cannot run now (no Forward, nothing to reload).
func set_enabled(id: StringName, on: bool) -> void:
	if _chip_buttons.has(id):
		_chip_buttons[id].disabled = not on


func chip(id: StringName) -> IconButton:
	return _chip_buttons.get(id)


func _run(id: StringName) -> void:
	close()
	command.emit(id)


func _on_submit(text: String) -> void:
	if text.strip_edges() == "":
		return
	close()
	submitted.emit(text.strip_edges())


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed(&"ui_cancel") and UiStack.top() == self:
		close()
		get_viewport().set_input_as_handled()
