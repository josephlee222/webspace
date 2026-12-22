class_name MenuList
extends VBoxContainer
## A column of menu items (UI kit 2): icon, label, shortcut keycaps on the
## right (hidden on touch screens), check marks, destructive (red) items,
## separators and section titles. Menu shows one as a popover or action sheet;
## MenuScreen (Esc menu) uses one directly. Items are FlatButtons at least 48
## dp tall that take keyboard and gamepad focus.
##
## Items can be given as dictionaries (see add()):
##     {id = &"rename", text = "Rename", icon = &"pencil"}
##     {id = &"grid", text = "Show grid", checked = true}
##     {id = &"remove", text = "Remove", icon = &"trash-2", destructive = true}
##     {id = &"tab:0", text = space_title, data = true}  # shown as is, never translated
##     {separator = true}

signal picked(id: StringName)

const ICON_DP := 18.0
## Gap between an item's label and its keycaps, and from the right edge.
const KEYS_GAP_DP := 24.0
const KEYS_INSET_DP := 12.0

var _buttons := {}  # id -> Button


func _init() -> void:
	B.spacing(self, &"xxs")


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _buttons.values().map(_fit_keys))
	InputMode.changed.connect(func(_k: InputMode.Kind) -> void: _show_keys())
	_show_keys()


## Keycaps only where there are keys: not on touch.
func _show_keys() -> void:
	var on := InputMode.current != InputMode.Kind.TOUCH
	for b: Button in _buttons.values():
		var keys := b.get_node_or_null(^"Shortcut") as KeyCap
		if keys:
			keys.visible = on and not keys.keys.is_empty()


## Adds items from dictionaries (keys as in add_item, plus separator/title).
func add(items: Array) -> void:
	for it: Dictionary in items:
		if it.get("separator", false):
			add_separator()
		elif it.has("title"):
			add_title(it.title)
		else:
			var b := add_item(it.id, it.get("text", String(it.id)), it.get("icon", &""), it.get("shortcut", ""),
				it.get("checked", null), it.get("destructive", false), it.get("disabled", false))
			if it.get("data", false):
				B.data(b)


## Adds one item. `checked` null makes a plain item, true/false a checkable
## one (a check mark where the icon goes).
func add_item(id: StringName, text: String, icon_name := &"", shortcut := "", checked: Variant = null,
		destructive := false, disabled := false) -> Button:
	var b := Button.new()
	b.name = String(id)
	b.text = text
	B.look_of(b, &"plain", &"danger" if destructive else &"neutral")
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	B.height(b, UiTokens.MIN_TOUCH)
	b.focus_mode = Control.FOCUS_ALL  # keyboard and gamepad navigation
	b.disabled = disabled
	b.set_meta(&"icon_name", icon_name)
	b.pressed.connect(func() -> void:
		Motion.press(b)
		picked.emit(id))
	var keys := KeyCap.parse(shortcut)
	keys.name = "Shortcut"
	keys.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	keys.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	keys.grow_vertical = Control.GROW_DIRECTION_BOTH
	keys.visible = shortcut != "" and InputMode.current != InputMode.Kind.TOUCH
	b.add_child(keys)
	_fit_keys(b)
	if checked != null:
		b.set_meta(&"checkable", true)
		b.toggle_mode = false
	add_child(b)
	_buttons[id] = b
	set_checked(id, bool(checked) if checked != null else false)
	return b


## Room for the keycaps, so long labels don't run under them.
func _fit_keys(b: Button) -> void:
	var keys := b.get_node(^"Shortcut") as KeyCap
	keys.offset_right = -Ui.dp(KEYS_INSET_DP)
	keys.offset_left = keys.offset_right
	if not keys.keys.is_empty():
		b.custom_minimum_size.x = keys.get_combined_minimum_size().x + Ui.dp(KEYS_GAP_DP + KEYS_INSET_DP) \
			+ Ui.dp(ICON_DP + 32.0) + b.get_theme_font(&"font").get_string_size(
			b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size(&"font_size")).x


func add_separator() -> void:
	var s := HSeparator.new()
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(s)


func add_title(text: String) -> Label:
	var l := Text.caption(text)
	B.height(l, 28)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(l)
	return l


func item(id: StringName) -> Button:
	return _buttons.get(id)


func ids() -> Array[StringName]:
	var out: Array[StringName] = []
	out.assign(_buttons.keys())
	return out


func set_checked(id: StringName, on: bool) -> void:
	var b: Button = _buttons.get(id)
	if b == null:
		return
	b.set_meta(&"checked", on)
	_set_icon(b)


func is_checked(id: StringName) -> bool:
	var b: Button = _buttons.get(id)
	return b != null and b.get_meta(&"checked", false)


func clear() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_buttons.clear()


func _set_icon(b: Button) -> void:
	if b.get_meta(&"checkable", false):
		B.icon(b, &"check" if b.get_meta(&"checked", false) else Follow.BLANK, ICON_DP)
	else:
		B.icon(b, b.get_meta(&"icon_name", &""), ICON_DP)
	b.accessibility_description = "checked" if b.get_meta(&"checked", false) else ""
