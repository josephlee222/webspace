class_name Stepper
extends PanelContainer
## A whole number set with − and + in a rounded track (v0.3.1): how many
## seeds to buy in a pane's shop row (the pane `stepper` block). Both
## buttons are full touch targets; − greys out at `low` and + at `high`.
## Keyboard and gamepad reach each button; Enter or A steps.
##
##     var s := Stepper.make(1, 9, 1, tr("Carrots to buy"))
##     s.value_changed.connect(func(n: int) -> void: ...)

signal value_changed(value: int)

## Wide enough for three digits at any UI scale.
const VALUE_DP := 28.0
## Each button's side: a full touch target (Ui.MIN_TOUCH).
const BUTTON_DP := 48.0
const ICON_DP := 18.0

var low := 1
var high := 9
var value := 1
var minus: IconButton
var plus: IconButton
var label: Label


## `what` names the number for screen readers ("Carrots to buy").
static func make(low_: int, high_: int, start: int, what := "") -> Stepper:
	var s := Stepper.new()
	s.low = low_
	s.high = maxi(high_, low_)
	s.value = clampi(start, s.low, s.high)
	s.accessibility_name = what
	s._refresh()
	return s


func _init() -> void:
	theme_type_variation = &"Segmented"
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	minus = IconButton.make(&"minus", tr("Fewer"), step.bind(-1))
	plus = IconButton.make(&"plus", tr("More"), step.bind(1))
	for b: IconButton in [minus, plus]:
		b.size_dp = BUTTON_DP
		b.icon_size = ICON_DP
	label = Text.line("", &"")
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	B.data(label)
	var row := B.hbox(&"Flush", [minus, label, plus])
	row.name = "Row"
	add_child(row)


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh())
	_refresh()


## Moves the number by `by`, within low..high.
func step(by: int) -> void:
	set_value(value + by)


## Sets the number (kept within low..high); `value_changed` only when it moves.
func set_value(n: int, notify := true) -> void:
	var v := clampi(n, low, high)
	if v == value:
		return
	value = v
	_refresh()
	if notify:
		value_changed.emit(value)


## On the wall a stepper is a picture: it shows its number and takes no input.
func set_interactive(on: bool) -> void:
	for b: IconButton in [minus, plus]:
		b.mouse_filter = Control.MOUSE_FILTER_STOP if on else Control.MOUSE_FILTER_IGNORE
		b.focus_mode = Control.FOCUS_ALL if on else Control.FOCUS_NONE


func _refresh() -> void:
	label.text = str(value)
	label.custom_minimum_size.x = Ui.dp(VALUE_DP)
	minus.disabled = value <= low
	plus.disabled = value >= high
	label.accessibility_name = "%s %d" % [accessibility_name, value] if accessibility_name != "" else str(value)
