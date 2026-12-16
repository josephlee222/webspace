class_name SliderRow
extends HBoxContainer
## Title, slider and value text (plan M6.18), e.g. "Render scale 0.80".

signal value_changed(value: float)

var slider: HSlider
var value_label: Label
## Formats the value text; default shows two decimals.
var format := func(v: float) -> String: return "%.2f" % v


func _init(title := "", min_value := 0.0, max_value := 1.0, step := 0.05, value := 0.0) -> void:
	custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	var l := Label.new()
	l.text = title
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(l)
	slider = HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.value = value
	slider.custom_minimum_size = Vector2(Ui.dp(160), Ui.dp(Ui.MIN_TOUCH))
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(slider)
	value_label = Label.new()
	value_label.theme_type_variation = &"MutedLabel"
	value_label.custom_minimum_size.x = Ui.dp(48)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	add_child(value_label)
	slider.value_changed.connect(func(v: float) -> void:
		value_label.text = format.call(v)
		value_changed.emit(v))
	value_label.text = format.call(value)


var value: float:
	get:
		return slider.value
	set(v):
		slider.value = v
