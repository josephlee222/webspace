class_name Stepper
extends PanelContainer
## A whole number set with − and + in a rounded track (v0.3.1): how many
## seeds to buy in a pane's shop row (the pane `stepper` block). Both
## buttons are full touch targets; − greys out at `low` and + at `high`.
## Keyboard and gamepad reach each button; Enter or A steps. Holding a button
## keeps stepping, faster after a while, so 0 to 500 takes a few seconds.
##
##     var s := Stepper.make(1, 9, 1, tr("Carrots to buy"))
##     s.value_changed.connect(func(n: int) -> void: ...)
##     s.by = 15                                   # steps of 15 from `low`
##     s.format = func(n: int) -> String: return clock(n)   # "3:00"

signal value_changed(value: int)

## The number's least room; longer ones ("10:00") get what low and high need,
## so the buttons stay put while it counts.
const VALUE_DP := 28.0
## Each button's side: a full touch target (Ui.MIN_TOUCH).
const BUTTON_DP := 48.0
const ICON_DP := 18.0
## Holding: seconds before it repeats and between repeats, and after how
## many repeats each one moves five steps, then twenty-five.
const HOLD_S := 0.45
const REPEAT_S := 0.08
const FASTER_AFTER := 12

var low := 1
var high := 9
var value := 1
## How much one press adds or takes.
var by := 1
## How the number is written (seconds as a clock); setting it shows it again.
var format := func(n: int) -> String: return str(n):
	set(f):
		format = f
		_refresh()
var minus: IconButton
var plus: IconButton
var label: Label
var _holding := 0  # -1 or 1 while a button is held
var _hold_left := 0.0
var _repeats := 0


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
	minus = IconButton.make(&"minus", tr("Fewer"), _pressed.bind(-1))
	plus = IconButton.make(&"plus", tr("More"), _pressed.bind(1))
	minus.button_down.connect(_hold.bind(-1))
	plus.button_down.connect(_hold.bind(1))
	set_process(false)
	for b: IconButton in [minus, plus]:
		b.size_dp = BUTTON_DP
		b.icon_size = ICON_DP
	label = Text.line("")
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	B.data(label)
	label.theme_changed.connect(_refresh)  # its room goes by the font
	var row := B.hbox(&"none", [minus, label, plus])
	row.name = "Row"
	add_child(row)


func _ready() -> void:
	_refresh()


## Moves the number by `n` steps, within low..high.
func step(n: int) -> void:
	set_value(value + n * by)


func _pressed(way: int) -> void:
	if _repeats == 0:  # else the hold did the stepping
		step(way)
	_repeats = 0


func _hold(way: int) -> void:
	_holding = way
	_hold_left = HOLD_S
	_repeats = 0
	set_process(true)


func _process(delta: float) -> void:
	var b := minus if _holding < 0 else plus
	if not b.is_pressed() or b.disabled:  # let go, scrolled away or at the end
		set_process(false)
		return
	_hold_left -= delta
	if _hold_left > 0.0:
		return
	_hold_left = REPEAT_S
	_repeats += 1
	@warning_ignore("integer_division")
	var many: int = [1, 5, 25][mini(_repeats / FASTER_AFTER, 2)]
	var to := value + _holding * many * by
	set_value(roundi(float(to) / (many * by)) * many * by if many > 1 else to)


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
	var shown: String = format.call(value)
	label.text = shown
	label.custom_minimum_size.x = maxf(Ui.dp(VALUE_DP), maxf(_width_of(low), _width_of(high)))
	minus.disabled = value <= low
	plus.disabled = value >= high
	label.accessibility_name = "%s %s" % [accessibility_name, shown] if accessibility_name != "" else shown


func _width_of(n: int) -> float:
	return ceilf(label.get_theme_font(&"font").get_string_size(format.call(n), HORIZONTAL_ALIGNMENT_LEFT, -1,
		label.get_theme_font_size(&"font_size")).x) + 1.0
