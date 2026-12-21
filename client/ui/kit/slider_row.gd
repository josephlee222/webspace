class_name SliderRow
extends FieldRow
## Title, its value on a chip and a full-width slider under them (plan
## M6.18; a FieldRow preset since 0.4.0 M26.14), e.g. "Render scale  80%",
## with an optional hint under the title.

signal value_changed(value: float)

var slider: HSlider
## Formats the value text; default shows two decimals. Setting it shows
## the value again.
var format := func(v: float) -> String: return "%.2f" % v:
	set(f):
		format = f
		if value_label:
			value_label.text = f.call(slider.value)
var value: float:
	get:
		return slider.value
	set(v):
		slider.value = v
var _touch_value := NAN


func _init(title := "", min_value := 0.0, max_value := 1.0, step := 0.05, value_ := 0.0, hint := "") -> void:
	slider = HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.value = value_
	slider.custom_minimum_size = Vector2(Ui.dp(Ui.MIN_TOUCH), Ui.dp(Ui.MIN_TOUCH))
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	setup(title, hint, slider, Place.BELOW)
	set_value(format.call(value_))
	slider.value_changed.connect(func(v: float) -> void:
		value_label.text = format.call(v)
		value_changed.emit(v))
	slider.gui_input.connect(_on_slider_input)


## The value when the finger came down: a tap on the track moves the
## slider at once, so a finger that turns out to be scrolling the list puts
## it back (TouchScroller calls cancel_touch).
func _on_slider_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
		_touch_value = slider.value


func cancel_touch() -> void:
	if not is_nan(_touch_value):
		slider.value = _touch_value
	_touch_value = NAN
