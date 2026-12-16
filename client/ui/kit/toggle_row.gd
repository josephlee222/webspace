class_name ToggleRow
extends HBoxContainer
## Title (and hint) with an on/off switch (plan M6.18). The whole row is the
## touch target.

signal toggled(on: bool)

var check: CheckButton


func _init(title := "", on := false, hint := "") -> void:
	custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	texts.add_theme_constant_override("separation", 0)
	add_child(texts)
	var l := Label.new()
	l.text = title
	texts.add_child(l)
	if hint != "":
		var h := Label.new()
		h.theme_type_variation = &"CaptionLabel"
		h.text = hint
		h.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		texts.add_child(h)
	check = CheckButton.new()
	check.button_pressed = on
	check.focus_mode = Control.FOCUS_NONE
	check.custom_minimum_size = Vector2(Ui.dp(Ui.MIN_TOUCH), Ui.dp(Ui.MIN_TOUCH))
	check.toggled.connect(func(v: bool) -> void: toggled.emit(v))
	_style_switch()
	add_child(check)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
		check.button_pressed = not check.button_pressed
		accept_event()


var on: bool:
	get:
		return check.button_pressed
	set(v):
		check.button_pressed = v


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _style_switch())
	_style_switch()


func _style_switch() -> void:
	if not is_inside_tree():
		return
	for state: StringName in [&"checked", &"checked_disabled"]:
		check.add_theme_icon_override(state, Ui.switch_icon(true))
	for state: StringName in [&"unchecked", &"unchecked_disabled"]:
		check.add_theme_icon_override(state, Ui.switch_icon(false))
