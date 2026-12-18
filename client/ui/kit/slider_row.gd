class_name SliderRow
extends VBoxContainer
## Title and value text over a full-width slider (plan M6.18, two lines
## since K3 so it fits phones at UI size 1.5), e.g. "Render scale  80%",
## with an optional help line under the title (v0.3 Settings > Sound).

signal value_changed(value: float)

var slider: HSlider
var value_label: Label
var _touch_value := NAN
## Formats the value text; default shows two decimals.
var format := func(v: float) -> String: return "%.2f" % v


func _init(title := "", min_value := 0.0, max_value := 1.0, step := 0.05, value := 0.0, hint := "") -> void:
	theme_type_variation = &"FlushVBox"
	var top := HBoxContainer.new()
	add_child(top)
	var l := Label.new()
	l.text = title
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	top.add_child(l)
	slider = HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.value = value
	slider.accessibility_name = title
	slider.custom_minimum_size = Vector2(Ui.dp(Ui.MIN_TOUCH), Ui.dp(Ui.MIN_TOUCH))
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label = Label.new()
	value_label.theme_type_variation = &"MutedLabel"
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top.add_child(value_label)
	add_child(slider)
	if hint != "":
		var help := Text.wrapped(hint, &"CaptionLabel")
		help.name = "Help"
		add_child(help)
		move_child(help, 1)  # under the title, over the slider
		slider.accessibility_description = hint
	slider.value_changed.connect(func(v: float) -> void:
		value_label.text = format.call(v)
		value_changed.emit(v))
	slider.gui_input.connect(_on_slider_input)
	value_label.text = format.call(value)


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


var value: float:
	get:
		return slider.value
	set(v):
		slider.value = v
