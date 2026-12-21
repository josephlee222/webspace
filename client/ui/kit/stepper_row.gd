class_name StepperRow
extends FieldRow
## Title (and hint) with a Stepper beside them (0.4.0 M26.14), e.g. "Seeds
## to buy  − 3 +".

signal value_changed(value: int)

var stepper: Stepper
var value: int:
	get:
		return stepper.value
	set(v):
		stepper.set_value(v, false)


func _init(title := "", low := 1, high := 9, start := 1, hint := "") -> void:
	stepper = Stepper.make(low, high, start, title)
	stepper.value_changed.connect(func(v: int) -> void: value_changed.emit(v))
	setup(title, hint, stepper)
