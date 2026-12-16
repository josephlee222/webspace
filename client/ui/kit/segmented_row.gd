class_name SegmentedRow
extends VBoxContainer
## Title with one-of-N buttons under it (plan M6.18), e.g. graphics tier
## Low / Medium / High.

signal selected(index: int)

var buttons: Array[Button] = []
var _group := ButtonGroup.new()


func _init(title := "", options: PackedStringArray = [], index := 0) -> void:
	var l := Label.new()
	l.text = title
	add_child(l)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	add_child(row)
	for i in options.size():
		var b := Button.new()
		b.text = options[i]
		b.toggle_mode = true
		b.button_group = _group
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
		b.button_pressed = i == index
		b.pressed.connect(func() -> void: selected.emit(i))
		row.add_child(b)
		buttons.append(b)


var index: int:
	get:
		for i in buttons.size():
			if buttons[i].button_pressed:
				return i
		return -1
	set(i):
		if i >= 0 and i < buttons.size():
			buttons[i].button_pressed = true
