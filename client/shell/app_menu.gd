class_name AppMenu
extends Control
## The desktop menu (plan M6.13): Esc, gamepad Start or ⋯ open it. Resume,
## Copy link, Bookmark, Settings, Leave to start page and Quit, each with
## its shortcut, beside the list of controls read from the InputMap (so a
## remapped key shows as remapped). Picking an item emits `command`; main
## runs it through the same path as the shortcut.

signal command(id: StringName)

const ITEMS: Array[StringName] = [&"resume", &"copy_link", &"bookmark", &"settings", &"home", &"quit"]

var items: MenuList
var controls_list: VBoxContainer
var _closing := false  # fading out: no longer counts as open


func _init() -> void:
	name = "AppMenu"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	UiStack.track(self, UiStack.Layer.MENU)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Ui.color(&"scrim")
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.gui_input.connect(func(e: InputEvent) -> void:
		if (e is InputEventMouseButton or e is InputEventScreenTouch) and e.pressed:
			dismiss())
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
	pad.theme_type_variation = &"Pad20"
	card.add_child(pad)
	var row := HBoxContainer.new()
	row.theme_type_variation = &"WideHBox"
	pad.add_child(row)

	var left := VBoxContainer.new()
	left.custom_minimum_size.x = Ui.dp(280)
	row.add_child(left)
	left.add_child(Text.title("Menu"))
	items = MenuList.new()
	items.name = "Items"
	items.picked.connect(pick)
	left.add_child(items)
	for id in ITEMS:
		if id == &"resume":
			items.add_item(id, "Resume", &"", "Esc")
		else:
			items.add_item(id, Commands.label(id), &"", Commands.shortcut_text(id))

	var right := VBoxContainer.new()
	right.custom_minimum_size.x = Ui.dp(330)
	row.add_child(right)
	right.add_child(Text.title("Controls"))
	controls_list = VBoxContainer.new()
	controls_list.name = "Controls"
	controls_list.theme_type_variation = &"TightVBox"
	right.add_child(controls_list)


func button(id: StringName) -> Button:
	return items.item(id)


## Opens the menu. `in_space` false hides the items that need a space.
func open(in_space := true) -> void:
	for id: StringName in [&"copy_link", &"bookmark", &"home"]:
		items.item(id).visible = in_space
	_fill_controls()
	_closing = false
	Motion.show(self, Motion.Kind.POP, Motion.FAST)
	items.item(&"resume").grab_focus.call_deferred()


func close() -> void:
	if visible:
		_closing = true
		Motion.hide(self, Motion.Kind.FADE, Motion.FAST)


func is_open() -> bool:
	return visible and not _closing


func pick(id: StringName) -> void:
	close()
	command.emit(id)


## Back, Esc, Start or a click outside: Resume (UiStack calls this).
func dismiss() -> void:
	pick(&"resume")


func _unhandled_input(event: InputEvent) -> void:
	if is_open() and (event.is_action_pressed(InputActions.MENU) or event.is_action_pressed(&"ui_cancel")):
		dismiss()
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
	var b := Text.muted(how)
	b.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.custom_minimum_size.x = Ui.dp(150)
	row.add_child(b)
	controls_list.add_child(row)
