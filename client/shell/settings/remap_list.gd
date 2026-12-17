class_name RemapList
extends VBoxContainer
## Settings > Controls > Keyboard and controller (plan M6.13): one row per
## remappable action with a key chip and a controller chip, beside the name
## when there is room and under it (sharing the width) on phones. Press a
## button, then the new key, mouse button or pad button; Esc cancels. All
## storage goes through InputRemap, so this is only the screen.

signal rebound(action: StringName)

const LISTEN_TEXT := "Press a key…"
const LISTEN_PAD_TEXT := "Press a button…"
## Width of a key chip beside the name (dp).
const CHIP_DP := 170.0
## Narrower than this (dp), the chips go under the action's name.
const NARROW_DP := 520.0

## Settings file (tests use their own).
var path := UserSettings.PATH
## The button waiting for input, or null.
var listening: Button
var buttons := {}  # "action/slot" -> Button
## Chips under the names (narrow) or beside them.
var stacked := false
var _rows: Array[Dictionary] = []  # {line, chips}

var _action := &""
var _slot := InputRemap.Slot.KEYS


func _init(settings_path := UserSettings.PATH) -> void:
	path = settings_path
	name = "Remap"
	theme_type_variation = &"SnugVBox"
	var head := HBoxContainer.new()
	add_child(head)
	var title := Text.heading("Keyboard and controller")
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var reset := Button.new()
	reset.name = "Reset"
	reset.text = "Reset to defaults"
	reset.theme_type_variation = &"TextButton"
	reset.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	reset.pressed.connect(reset_all)
	head.add_child(reset)
	for action: StringName in InputRemap.REMAPPABLE:
		var label: String = InputRemap.LABELS.get(action, String(action).capitalize())
		var row := VBoxContainer.new()
		row.name = String(action)
		row.theme_type_variation = &"SnugVBox"
		add_child(row)
		var line := HBoxContainer.new()
		line.name = "Line"
		row.add_child(line)
		var l := Text.line(label)
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
		line.add_child(l)
		var chips := HBoxContainer.new()
		chips.name = "Chips"
		line.add_child(chips)
		for slot in [InputRemap.Slot.KEYS, InputRemap.Slot.PAD]:
			var b := Button.new()
			b.name = "Keys" if slot == InputRemap.Slot.KEYS else "Pad"
			b.theme_type_variation = &"ChipButton"
			b.clip_text = true
			b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			b.tooltip_text = "Change the %s for %s" % [
				"key" if slot == InputRemap.Slot.KEYS else "controller button", label.to_lower()]
			b.pressed.connect(listen.bind(action, slot))
			chips.add_child(b)
			buttons["%s/%d" % [action, slot]] = b
		_rows.append({"row": row, "line": line, "chips": chips})
	refresh()


func button(action: StringName, slot: InputRemap.Slot) -> Button:
	return buttons.get("%s/%d" % [action, slot])


## Shows the current bindings.
func refresh() -> void:
	for action: StringName in InputRemap.REMAPPABLE:
		for slot in [InputRemap.Slot.KEYS, InputRemap.Slot.PAD]:
			button(action, slot).text = InputRemap.describe(InputRemap.binding(action, slot))


## Waits for the next key (or pad button) for `action`.
func listen(action: StringName, slot: InputRemap.Slot) -> void:
	cancel()
	_action = action
	_slot = slot
	listening = button(action, slot)
	listening.text = LISTEN_TEXT if slot == InputRemap.Slot.KEYS else LISTEN_PAD_TEXT
	set_process_input(true)


func cancel() -> void:
	if listening == null:
		return
	listening = null
	set_process_input(false)
	refresh()


func reset_all() -> void:
	cancel()
	InputRemap.reset(path)
	refresh()
	rebound.emit(&"")


func _ready() -> void:
	set_process_input(false)
	resized.connect(_fit)
	Ui.scale_changed.connect(func(_s: float) -> void: _fit(true))
	_fit(true)


## Chips beside the names when there is room, else under them, each taking
## half the width; sizes and icons follow the UI size.
func _fit(force := false) -> void:
	var narrow := size.x > 0.0 and size.x < Ui.dp(NARROW_DP)
	if narrow == stacked and not force:
		return
	stacked = narrow
	for r: Dictionary in _rows:
		var chips: HBoxContainer = r.chips
		chips.reparent(r.row if narrow else r.line, false)
		chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL if narrow else Control.SIZE_FILL
		for b: Button in chips.get_children():
			b.custom_minimum_size = Vector2(0.0 if narrow else Ui.dp(CHIP_DP), Ui.dp(Ui.MIN_TOUCH))
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL if narrow else Control.SIZE_FILL
			b.icon = Ui.icon(&"keyboard" if b.name == "Keys" else &"gamepad-2", 16)


## _input, not _unhandled_input: the new key must reach us before shortcuts,
## the menu or the settings screen's own Esc handling.
func _input(event: InputEvent) -> void:
	if listening == null:
		return
	var key := event as InputEventKey
	if key and key.pressed and (key.keycode == KEY_ESCAPE or key.physical_keycode == KEY_ESCAPE):
		cancel()
		get_viewport().set_input_as_handled()
		return
	var mb := event as InputEventMouseButton
	if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		cancel()  # a click elsewhere gives up; left click stays click-to-look
		return
	if not InputRemap.bindable(event) or InputRemap.slot_of(event) != _slot:
		if event is InputEventKey or event is InputEventJoypadButton or event is InputEventMouseButton:
			get_viewport().set_input_as_handled()  # don't let it move or jump meanwhile
		return
	get_viewport().set_input_as_handled()
	var action := _action
	InputRemap.bind(action, event, path)
	var clash := _used_elsewhere(action, InputRemap.binding(action, _slot))
	cancel()
	if clash != &"":
		Toast.say(_toast_parent(), "Also used for %s" % InputRemap.LABELS.get(clash, String(clash)).to_lower())
	rebound.emit(action)


## Another remappable action already bound to the same input, or &"".
static func _used_elsewhere(action: StringName, e: InputEvent) -> StringName:
	if e == null:
		return &""
	for other: StringName in InputRemap.REMAPPABLE:
		if other == action:
			continue
		for x in InputMap.action_get_events(other):
			if x.is_match(e, true):
				return other
	return &""


func _toast_parent() -> Control:
	var n: Node = self
	while n.get_parent() is Control:
		n = n.get_parent()
	return n as Control
