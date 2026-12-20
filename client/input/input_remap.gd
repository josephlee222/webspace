class_name InputRemap
extends RefCounted
## The person's own key and gamepad bindings (plan M6.13), saved in
## [webspace_input]
## of user://settings.cfg and laid over the defaults at start. Each action
## has two slots: keyboard (or mouse button) and gamepad. Setting one slot
## keeps the other.

## Not "input": settings.cfg also overrides project settings, where
## input/<action> is the engine's own action table.
const SECTION := "webspace_input"

## Keys that only change other keys: never shown as "Shift+Shift".
const MODIFIER_KEYS: Array[Key] = [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]
enum Slot { KEYS, PAD }

## The walking actions the settings screen lets people change, in display order.
const REMAPPABLE: Array[StringName] = [
	InputActions.MOVE_FORWARD, InputActions.MOVE_BACK, InputActions.MOVE_LEFT, InputActions.MOVE_RIGHT,
	InputActions.JUMP, InputActions.INTERACT, InputActions.EMOTE, InputActions.RUN, InputActions.CHAT, InputActions.MENU,
	InputActions.TOGGLE_DEBUG,
]

## Building on a canvas (0.4.0), its own group: the same key may do one
## thing walking and another building.
const BUILDING: Array[StringName] = [
	InputActions.BUILD_PLACE, InputActions.BUILD_ERASE, InputActions.BUILD_PICK, InputActions.BUILD_MIRROR,
	InputActions.BUILD_UNDO, InputActions.BUILD_REDO, InputActions.BUILD_COLOUR_NEXT, InputActions.BUILD_COLOUR_PREV,
]

## The space editor (0.4.0 M23.10), its own group.
const CREATING: Array[StringName] = [
	InputActions.CREATE_PLACE, InputActions.CREATE_ERASE, InputActions.CREATE_PICK, InputActions.CREATE_ERASER,
	InputActions.CREATE_MIRROR, InputActions.CREATE_UNDO, InputActions.CREATE_REDO, InputActions.CREATE_CONFIRM,
	InputActions.CREATE_FLY_UP, InputActions.CREATE_FLY_DOWN, InputActions.CREATE_PLANE_UP,
	InputActions.CREATE_PLANE_DOWN, InputActions.CREATE_FRAME, InputActions.CREATE_COLOUR_NEXT,
	InputActions.CREATE_COLOUR_PREV, InputActions.CREATE_COPY, InputActions.CREATE_PASTE, InputActions.CREATE_DELETE,
	InputActions.CREATE_TURN,
]

## Settings > Controls lists each group under its own heading, and only
## warns about a key used twice within a group. A new mode adds a line here.
const GROUPS: Array[Dictionary] = [
	{name = &"walking", title = "Walking", actions = REMAPPABLE},
	{name = &"building", title = "Building", actions = BUILDING},
	{name = &"creating", title = "Creating", actions = CREATING},
]

const LABELS := {
	InputActions.MOVE_FORWARD: "Move forward",
	InputActions.MOVE_BACK: "Move back",
	InputActions.MOVE_LEFT: "Move left",
	InputActions.MOVE_RIGHT: "Move right",
	InputActions.JUMP: "Jump",
	InputActions.INTERACT: "Interact",
	InputActions.EMOTE: "Emotes (hold for more)",
	InputActions.RUN: "Run (hold)",
	InputActions.CHAT: "Chat",
	InputActions.MENU: "Menu",
	InputActions.TOGGLE_DEBUG: "Debug info",
	InputActions.LOOK_DRAG: "Look (hold)",
	InputActions.ZOOM_IN: "Zoom in",
	InputActions.ZOOM_OUT: "Zoom out",
	InputActions.BUILD_PLACE: "Place a block",
	InputActions.BUILD_ERASE: "Erase a block",
	InputActions.BUILD_PICK: "Pick a colour",
	InputActions.BUILD_MIRROR: "Mirror",
	InputActions.BUILD_UNDO: "Undo",
	InputActions.BUILD_REDO: "Redo",
	InputActions.BUILD_COLOUR_NEXT: "Next colour",
	InputActions.BUILD_COLOUR_PREV: "Previous colour",
	InputActions.CREATE_PLACE: "Place",
	InputActions.CREATE_ERASE: "Remove",
	InputActions.CREATE_PICK: "Pick a colour",
	InputActions.CREATE_ERASER: "Eraser on or off",
	InputActions.CREATE_MIRROR: "Mirror",
	InputActions.CREATE_UNDO: "Undo",
	InputActions.CREATE_REDO: "Redo",
	InputActions.CREATE_CONFIRM: "Place the box",
	InputActions.CREATE_FLY_UP: "Fly up",
	InputActions.CREATE_FLY_DOWN: "Fly down",
	InputActions.CREATE_PLANE_UP: "Raise the grid",
	InputActions.CREATE_PLANE_DOWN: "Lower the grid",
	InputActions.CREATE_FRAME: "Frame the space",
	InputActions.CREATE_COLOUR_NEXT: "Next colour",
	InputActions.CREATE_COLOUR_PREV: "Previous colour",
	InputActions.CREATE_COPY: "Copy",
	InputActions.CREATE_PASTE: "Paste",
	InputActions.CREATE_DELETE: "Delete",
	InputActions.CREATE_TURN: "Turn",
}


## Every action of every group, in display order.
static func all_remappable() -> Array[StringName]:
	var out: Array[StringName] = []
	for g: Dictionary in GROUPS:
		out.append_array(g.actions)
	return out


## The group `action` belongs to (its actions), or [] for none.
static func group_of(action: StringName) -> Array[StringName]:
	for g: Dictionary in GROUPS:
		if action in (g.actions as Array):
			return g.actions
	return []


## Applies saved bindings over the InputMap (after ensure_registered).
static func load_saved(path := UserSettings.PATH) -> void:
	InputActions.ensure_registered()
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK or not cfg.has_section(SECTION):
		return
	for key in cfg.get_section_keys(SECTION):
		var action := StringName(key)
		var events = cfg.get_value(SECTION, key, [])
		if not InputMap.has_action(action) or not events is Array:
			continue
		var valid: Array[InputEvent] = []
		for e in events:
			if e is InputEventKey or e is InputEventMouseButton or e is InputEventJoypadButton or e is InputEventJoypadMotion:
				valid.append(e)
		if valid.is_empty():
			continue
		InputMap.action_erase_events(action)
		for e in valid:
			InputMap.action_add_event(action, e)


## Which slot an event belongs to.
static func slot_of(e: InputEvent) -> Slot:
	return Slot.PAD if (e is InputEventJoypadButton or e is InputEventJoypadMotion) else Slot.KEYS


## Whether `e` can be bound (a key, mouse button or gamepad press).
static func bindable(e: InputEvent) -> bool:
	if e is InputEventKey:
		return e.pressed and not e.echo and (e.physical_keycode != KEY_NONE or e.keycode != KEY_NONE)
	if e is InputEventMouseButton:
		return e.pressed and e.button_index != MOUSE_BUTTON_LEFT  # left click is click-to-look
	if e is InputEventJoypadButton:
		return e.pressed
	if e is InputEventJoypadMotion:
		return absf(e.axis_value) > 0.6
	return false


## The first binding of `action` in `slot`, or null.
static func binding(action: StringName, slot: Slot) -> InputEvent:
	for e in InputMap.action_get_events(action):
		if slot_of(e) == slot:
			return e
	return null


## Replaces `action`'s binding in the event's slot with `e` and saves.
static func bind(action: StringName, e: InputEvent, path := UserSettings.PATH) -> Error:
	var ev := _clean(e)
	var slot := slot_of(ev)
	var keep: Array[InputEvent] = []
	for old in InputMap.action_get_events(action):
		if slot_of(old) != slot:
			keep.append(old)
	keep.push_front(ev)
	InputMap.action_erase_events(action)
	for x in keep:
		InputMap.action_add_event(action, x)
	return _save(action, keep, path)


## Back to the default bindings for every action.
static func reset(path := UserSettings.PATH) -> Error:
	var defs := InputActions.defaults()
	for action: StringName in defs:
		if InputMap.has_action(action):
			InputMap.action_erase_events(action)
			for e: InputEvent in defs[action]:
				InputMap.action_add_event(action, e)
	var cfg := ConfigFile.new()
	cfg.load(path)
	if cfg.has_section(SECTION):
		cfg.erase_section(SECTION)
	return cfg.save(path)


## "W", "Space", "Mouse 2", "Pad A", "Left stick up"...
static func describe(e: InputEvent) -> String:
	if e == null:
		return "—"
	if e is InputEventKey:
		var code: Key = e.physical_keycode if e.physical_keycode != KEY_NONE else e.keycode
		if e.physical_keycode != KEY_NONE and _has_layouts():
			code = DisplayServer.keyboard_get_keycode_from_physical(e.physical_keycode)
		var parts := _modifier_names(e, code)
		parts.append(_key_name(code))
		return "+".join(parts)
	if e is InputEventMouseButton:
		match e.button_index:
			MOUSE_BUTTON_RIGHT:
				return TranslationServer.translate("Right mouse")
			MOUSE_BUTTON_MIDDLE:
				return TranslationServer.translate("Middle mouse")
			MOUSE_BUTTON_WHEEL_UP:
				return TranslationServer.translate("Wheel up")
			MOUSE_BUTTON_WHEEL_DOWN:
				return TranslationServer.translate("Wheel down")
		return TranslationServer.translate("Mouse %d") % e.button_index
	if e is InputEventJoypadButton:
		return TranslationServer.translate("Pad %s") % _pad_button_name(e.button_index)
	if e is InputEventJoypadMotion:
		return _axis_name(e.axis, e.axis_value)
	return e.as_text()


## A stick direction or trigger, as one translatable phrase (word order
## differs between languages, so never "stick" + "direction").
static func _axis_name(axis: JoyAxis, value: float) -> String:
	var plus := value > 0.0
	match axis:
		JOY_AXIS_LEFT_X:
			return TranslationServer.translate("Left stick right" if plus else "Left stick left")
		JOY_AXIS_LEFT_Y:
			return TranslationServer.translate("Left stick down" if plus else "Left stick up")
		JOY_AXIS_RIGHT_X:
			return TranslationServer.translate("Right stick right" if plus else "Right stick left")
		JOY_AXIS_RIGHT_Y:
			return TranslationServer.translate("Right stick down" if plus else "Right stick up")
		JOY_AXIS_TRIGGER_LEFT:
			return TranslationServer.translate("Left trigger")
		JOY_AXIS_TRIGGER_RIGHT:
			return TranslationServer.translate("Right trigger")
	return TranslationServer.translate("Axis %d") % axis


## "Ctrl", "Shift"... held with a key (Cmd and Option on macOS). A lone
## modifier key bound as an action shows only its own name.
static func _modifier_names(e: InputEventKey, code: Key) -> PackedStringArray:
	var parts := PackedStringArray()
	if code in MODIFIER_KEYS:
		return parts
	var mac := OS.has_feature("macos")
	if e.command_or_control_autoremap or (e.ctrl_pressed and not mac) or (e.meta_pressed and mac):
		parts.append("Cmd" if mac else "Ctrl")
	elif e.ctrl_pressed:
		parts.append("Ctrl")
	if e.alt_pressed:
		parts.append("Option" if mac else "Alt")
	if e.shift_pressed:
		parts.append("Shift")
	return parts


## "[" rather than "BracketLeft": printable keys show their character.
static func _key_name(code: Key) -> String:
	if code > KEY_SPACE and code <= KEY_ASCIITILDE:
		return String.chr(code)
	return OS.get_keycode_string(code)


## Display servers that can name a physical key in the current layout
## ("Z" for the W position on AZERTY); others show the US name.
static func _has_layouts() -> bool:
	return DisplayServer.get_name() in ["Windows", "macOS", "X11", "Wayland"]


static func _pad_button_name(b: JoyButton) -> String:
	const NAMES := {
		JOY_BUTTON_A: "A", JOY_BUTTON_B: "B", JOY_BUTTON_X: "X", JOY_BUTTON_Y: "Y",
		JOY_BUTTON_BACK: "Back", JOY_BUTTON_START: "Start", JOY_BUTTON_LEFT_STICK: "L3",
		JOY_BUTTON_RIGHT_STICK: "R3", JOY_BUTTON_LEFT_SHOULDER: "LB", JOY_BUTTON_RIGHT_SHOULDER: "RB",
		JOY_BUTTON_DPAD_UP: "Up", JOY_BUTTON_DPAD_DOWN: "Down", JOY_BUTTON_DPAD_LEFT: "Left",
		JOY_BUTTON_DPAD_RIGHT: "Right",
	}
	return NAMES.get(b, str(b))


## A copy with only what a binding needs (no position, pressure, device).
static func _clean(e: InputEvent) -> InputEvent:
	if e is InputEventKey:
		var k := InputEventKey.new()
		k.physical_keycode = e.physical_keycode if e.physical_keycode != KEY_NONE else e.keycode
		if not k.physical_keycode in MODIFIER_KEYS:  # keep Ctrl+Z, drop Shift on Shift itself
			var mac := OS.has_feature("macos")
			k.command_or_control_autoremap = e.meta_pressed if mac else e.ctrl_pressed
			k.alt_pressed = e.alt_pressed
			k.shift_pressed = e.shift_pressed
		return k
	if e is InputEventMouseButton:
		var m := InputEventMouseButton.new()
		m.button_index = e.button_index
		return m
	if e is InputEventJoypadButton:
		var b := InputEventJoypadButton.new()
		b.button_index = e.button_index
		b.device = -1
		return b
	var j := InputEventJoypadMotion.new()
	j.axis = e.axis
	j.axis_value = signf(e.axis_value)
	j.device = -1
	return j


static func _save(action: StringName, events: Array[InputEvent], path: String) -> Error:
	var cfg := ConfigFile.new()
	cfg.load(path)
	cfg.set_value(SECTION, String(action), events)
	return cfg.save(path)
