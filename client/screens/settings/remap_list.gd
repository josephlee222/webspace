class_name RemapList
extends VBoxContainer
## Settings > Controls > Keyboard and controller (plan M6.13): one row per
## remappable action with a key chip and a controller chip, beside the name
## when there is room and under it (sharing the width) on phones, grouped
## under InputRemap.GROUPS' headings (Walking, Building, Creating: 0.4.0). Press a
## button, then the new key, mouse button or pad button; Esc cancels. All
## storage goes through InputRemap, so this is only the screen.

signal rebound(action: StringName)

const LISTEN_TEXT := "Press a key…"
const LISTEN_PAD_TEXT := "Press a button…"
## Width of a key chip beside the name (dp).
const CHIP_DP := 170.0
## Narrower than this (dp), the chips go under the action's name.
const NARROW_DP := 520.0

## Settings file the bindings are saved to (Settings.path; tests use
## their own).
var path := ""
## The button waiting for input, or null.
var listening: Button
var buttons := {}  # "action/slot" -> Button
## Chips under the names (narrow) or beside them.
var stacked := false
var _rows: Array[Dictionary] = []  # {row, line, chips}

var _action := &""
var _slot := InputRemap.Slot.KEYS


func _init(settings_path: String) -> void:
	path = settings_path
	name = "Remap"
	theme_type_variation = &"SnugVBox"
	var title := B.expand(Text.heading("Keyboard and controller")) as Label
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(B.hbox(&"", [title, B.named(B.button("Reset to defaults", &"TextButton", reset_all), "Reset")]))
	for group: Dictionary in InputRemap.GROUPS:
		var heading := Text.line(group.title, &"MutedLabel")
		heading.name = String(group.name).capitalize()
		add_child(heading)
		for action: StringName in group.actions:
			add_child(_row(action))
	refresh()


## One action: its name, then its key chip and controller chip.
func _row(action: StringName) -> Control:
	var label: String = InputRemap.LABELS.get(action, String(action).capitalize())
	var l := B.expand(Text.line(label)) as Label
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	var chips := B.named(B.hbox(), "Chips") as HBoxContainer
	for slot in [InputRemap.Slot.KEYS, InputRemap.Slot.PAD]:
		var tip := tr("Change the key for %s") if slot == InputRemap.Slot.KEYS else tr("Change the controller button for %s")
		var b := B.button("", &"ChipButton", listen.bind(action, slot), tip % tr(label).to_lower())
		b.name = "Keys" if slot == InputRemap.Slot.KEYS else "Pad"
		B.data(b)  # key names, from InputRemap.describe() (translated there)
		b.clip_text = true
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		chips.add_child(b)
		buttons["%s/%d" % [action, slot]] = b
	var line := B.named(B.hbox(&"", [l, chips]), "Line") as HBoxContainer
	var row := B.named(B.vbox(&"Snug", [line]), String(action)) as VBoxContainer
	_rows.append({"row": row, "line": line, "chips": chips})
	return row


func button(action: StringName, slot: InputRemap.Slot) -> Button:
	return buttons.get("%s/%d" % [action, slot])


## Shows the current bindings.
func refresh() -> void:
	for action: StringName in InputRemap.all_remappable():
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
		Toast.say(_toast_parent(), tr("Also used for %s") % tr(InputRemap.LABELS.get(clash, String(clash))).to_lower())
	rebound.emit(action)


## Another action of the same group already bound to the same input, or &"".
static func _used_elsewhere(action: StringName, e: InputEvent) -> StringName:
	if e == null:
		return &""
	for other: StringName in InputRemap.group_of(action):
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
