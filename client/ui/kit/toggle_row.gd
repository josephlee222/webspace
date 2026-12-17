class_name ToggleRow
extends HBoxContainer
## Title (and hint) with an on/off switch (plan M6.18). The whole row is the
## touch target.

signal toggled(on: bool)

var check: CheckButton
var _down := false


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


## Flips on release, like a button: a finger that slides off (or starts
## scrolling the list, TouchScroller) leaves the switch as it was.
func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_down = true
		elif _down:
			_down = false
			if Rect2(Vector2.ZERO, size).has_point(mb.position):
				check.button_pressed = not check.button_pressed
		accept_event()
	elif event is InputEventMouseMotion and _down and not Rect2(Vector2.ZERO, size).has_point(event.position):
		_down = false


var on: bool:
	get:
		return check.button_pressed
	set(v):
		check.button_pressed = v
