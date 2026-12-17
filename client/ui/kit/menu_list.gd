class_name MenuList
extends VBoxContainer
## A column of menu items (UI kit 2, K1): icon, label, shortcut on the
## right, check marks, destructive (red) items, separators and section
## titles. Menu shows one as a popover or action sheet; MenuScreen (Esc menu)
## uses one directly. Items are FlatButtons at least 48 dp tall that take
## keyboard and gamepad focus.
##
## Items can be given as dictionaries (see add()):
##     {id = &"rename", text = "Rename", icon = &"pencil"}
##     {id = &"grid", text = "Show grid", checked = true}
##     {id = &"remove", text = "Remove", icon = &"trash-2", destructive = true}
##     {separator = true}

signal picked(id: StringName)

const ICON_DP := 18.0

var _buttons := {}  # id -> Button


func _init() -> void:
	theme_type_variation = &"TightVBox"


## Adds items from dictionaries (keys as in add_item, plus separator/title).
func add(items: Array) -> void:
	for it: Dictionary in items:
		if it.get("separator", false):
			add_separator()
		elif it.has("title"):
			add_title(it.title)
		else:
			add_item(it.id, it.get("text", String(it.id)), it.get("icon", &""), it.get("shortcut", ""),
				it.get("checked", null), it.get("destructive", false), it.get("disabled", false))


## Adds one item. `checked` null makes a plain item, true/false a checkable
## one (a check mark where the icon goes).
func add_item(id: StringName, text: String, icon_name := &"", shortcut := "", checked: Variant = null,
		destructive := false, disabled := false) -> Button:
	var b := Button.new()
	b.name = String(id)
	b.text = text
	b.theme_type_variation = &"FlatDangerButton" if destructive else &"FlatButton"
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size.y = Ui.dp(UiTokens.MIN_TOUCH)
	b.focus_mode = Control.FOCUS_ALL  # keyboard and gamepad navigation
	b.disabled = disabled
	b.set_meta(&"icon_name", icon_name)
	b.pressed.connect(func() -> void:
		Motion.press(b)
		picked.emit(id))
	var keys := Label.new()
	keys.name = "Shortcut"
	keys.theme_type_variation = &"MutedLabel"
	keys.text = shortcut
	keys.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # key names
	keys.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	keys.offset_left = -Ui.dp(140)
	keys.offset_right = -Ui.dp(12)
	keys.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	keys.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	keys.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(keys)
	if shortcut != "":
		# Room for the shortcut so long labels don't run under it.
		b.custom_minimum_size.x = Ui.dp(140) + b.get_theme_font(&"font").get_string_size(
			text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size(&"font_size")).x
	if checked != null:
		b.set_meta(&"checkable", true)
		b.toggle_mode = false
	add_child(b)
	_buttons[id] = b
	set_checked(id, bool(checked) if checked != null else false)
	return b


func add_separator() -> void:
	var s := HSeparator.new()
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(s)


func add_title(text: String) -> Label:
	var l := Text.caption(text)
	l.custom_minimum_size.y = Ui.dp(28)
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
		b.icon = Ui.icon(&"check", ICON_DP) if b.get_meta(&"checked", false) else Ui.blank_icon(ICON_DP)
	else:
		var n: StringName = b.get_meta(&"icon_name", &"")
		b.icon = Ui.icon(n, ICON_DP) if n != &"" else null
	b.accessibility_description = "checked" if b.get_meta(&"checked", false) else ""
