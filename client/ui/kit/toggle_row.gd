class_name ToggleRow
extends FieldRow
## Title (and hint) with an on/off switch beside them (plan M6.18; a
## FieldRow preset since 0.4.0 M26.14). The whole row is the touch target.

signal toggled(on: bool)

var check: CheckButton
var on: bool:
	get:
		return check.button_pressed
	set(v):
		check.button_pressed = v


func _init(title := "", on_ := false, hint := "") -> void:
	check = KitSwitch.new(on_)
	check.toggled.connect(func(v: bool) -> void: toggled.emit(v))
	setup(title, hint, check)
