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
	texts.theme_type_variation = &"FlushVBox"
	add_child(texts)
	texts.add_child(Text.body(title))
	if hint != "":
		texts.add_child(Text.wrapped(hint, &"CaptionLabel"))
	check = KitSwitch.new(on)
	check.accessibility_name = title
	check.accessibility_description = hint
	check.toggled.connect(func(v: bool) -> void: toggled.emit(v))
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
