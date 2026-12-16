class_name AppMenu
extends Control
## The desktop menu (plan M6.13): Esc, gamepad Start or ⋯ open it. Resume,
## Copy link, Bookmark, Settings, Leave to start page and Quit, each with
## its shortcut, beside the list of controls read from the InputMap (so a
## remapped key shows as remapped). Picking an item emits `command`; main
## runs it through the same path as the shortcut.

signal command(id: StringName)

const ITEMS: Array[StringName] = [&"resume", &"copy_link", &"bookmark", &"settings", &"home", &"quit"]

var items: VBoxContainer
var controls_list: VBoxContainer
var _buttons := {}  # id -> Button
var _closing := false  # fading out: no longer counts as open


func _init() -> void:
	name = "AppMenu"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_to_group(&"back_closable")


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.5)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.gui_input.connect(func(e: InputEvent) -> void:
		if (e is InputEventMouseButton or e is InputEventScreenTouch) and e.pressed:
			pick(&"resume"))
	add_child(dim)
	Ui.bleed(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var card := PanelContainer.new()
	card.name = "Card"
	card.theme_type_variation = &"Card"
	center.add_child(card)
	var pad := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		pad.add_theme_constant_override("margin_" + side, roundi(Ui.dp(20)))
	card.add_child(pad)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", roundi(Ui.dp(32)))
	pad.add_child(row)

	items = VBoxContainer.new()
	items.name = "Items"
	items.custom_minimum_size.x = Ui.dp(280)
	items.add_theme_constant_override("separation", roundi(Ui.dp(4)))
	row.add_child(items)
	var title := Label.new()
	title.text = "Menu"
	title.theme_type_variation = &"TitleLabel"
	items.add_child(title)
	for id in ITEMS:
		items.add_child(_item(id))

	var right := VBoxContainer.new()
	right.custom_minimum_size.x = Ui.dp(330)
	row.add_child(right)
	var ctitle := Label.new()
	ctitle.text = "Controls"
	ctitle.theme_type_variation = &"TitleLabel"
	right.add_child(ctitle)
	controls_list = VBoxContainer.new()
	controls_list.name = "Controls"
	controls_list.add_theme_constant_override("separation", roundi(Ui.dp(2)))
	right.add_child(controls_list)


func _item(id: StringName) -> Button:
	var b := Button.new()
	b.name = String(id)
	b.theme_type_variation = &"FlatButton"
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	b.focus_mode = Control.FOCUS_ALL  # keyboard and gamepad navigation
	b.pressed.connect(pick.bind(id))
	var shortcut := Label.new()
	shortcut.theme_type_variation = &"MutedLabel"
	shortcut.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	shortcut.offset_left = -Ui.dp(140)
	shortcut.offset_right = -Ui.dp(12)
	shortcut.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	shortcut.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	shortcut.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(shortcut)
	if id == &"resume":
		b.text = "Resume"
		shortcut.text = "Esc"
	else:
		b.text = Commands.label(id)
		shortcut.text = Commands.shortcut_text(id)
	_buttons[id] = b
	return b


func button(id: StringName) -> Button:
	return _buttons.get(id)


## Opens the menu. `in_space` false hides the items that need a space.
func open(in_space := true) -> void:
	for id: StringName in [&"copy_link", &"bookmark", &"home"]:
		_buttons[id].visible = in_space
	_fill_controls()
	_closing = false
	Motion.show(self, Motion.Kind.POP, Motion.FAST)
	_buttons[&"resume"].grab_focus.call_deferred()


func close() -> void:
	if visible:
		_closing = true
		Motion.hide(self, Motion.Kind.FADE, Motion.FAST)


func is_open() -> bool:
	return visible and not _closing


func pick(id: StringName) -> void:
	close()
	command.emit(id)


func _unhandled_input(event: InputEvent) -> void:
	if is_open() and (event.is_action_pressed(InputActions.MENU) or event.is_action_pressed(&"ui_cancel")):
		pick(&"resume")
		get_viewport().set_input_as_handled()


## The controls as they are bound now.
func _fill_controls() -> void:
	for c in controls_list.get_children():
		controls_list.remove_child(c)
		c.queue_free()
	_control_row("Look", "Click, then move the mouse · or hold " +
		InputRemap.describe(InputRemap.binding(InputActions.LOOK_DRAG, InputRemap.Slot.KEYS)))
	for action: StringName in InputRemap.REMAPPABLE:
		var keys := InputRemap.describe(InputRemap.binding(action, InputRemap.Slot.KEYS))
		var pad := InputRemap.binding(action, InputRemap.Slot.PAD)
		_control_row(InputRemap.LABELS.get(action, String(action)), keys + ("  ·  " + InputRemap.describe(pad) if pad else ""))
	_control_row("Zoom", "Mouse wheel")
	for id: StringName in [&"new_tab", &"close_tab", &"next_tab", &"history", &"fullscreen"]:
		_control_row(Commands.label(id), Commands.shortcut_text(id))


func _control_row(what: String, how: String) -> void:
	var row := HBoxContainer.new()
	var a := Label.new()
	a.text = what
	a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(a)
	var b := Label.new()
	b.text = how
	b.theme_type_variation = &"MutedLabel"
	b.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.custom_minimum_size.x = Ui.dp(150)
	row.add_child(b)
	controls_list.add_child(row)
