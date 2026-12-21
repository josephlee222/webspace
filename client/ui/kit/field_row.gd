class_name FieldRow
extends VBoxContainer
## One setting's row (0.4.0 M26.13): its title, an optional hint and the
## control that sets it, BESIDE the words (a switch, a stepper, a value) or
## BELOW them (a slider, segments). One rhythm for every row: xxs from the
## title to its hint, sm from the words to a control below them, and rows
## lg apart in their list (B.vbox(&"lg")). A row is at least MIN_TOUCH
## tall. A switch beside its words makes the whole row its touch target,
## flipping on release like a button, so a finger that slides off or
## starts scrolling (TouchScroller) leaves it as it was.
##
##     FieldRow.make("Space colours", "A space may tint buttons", KitSwitch.new(true))
##     FieldRow.make("Render scale", "", slider, FieldRow.Place.BELOW).set_value("80%")
##
## ToggleRow, SliderRow, SegmentedRow and StepperRow are its presets.

enum Place { BESIDE, BELOW }

var place := Place.BESIDE
var title_label: Label
## The hint under the title (null without one).
var hint_label: Label
var control: Control
## The value beside the title, on a chip (set_value; null until then).
var value_label: Label
## The words and a control beside them (BESIDE rows; null BELOW).
var line: HBoxContainer
var _value_chip: PanelContainer
var _title_row: HBoxContainer
var _down := false


static func make(title: String, hint: String, control_: Control, place_ := Place.BESIDE) -> FieldRow:
	var r := FieldRow.new()
	r.setup(title, hint, control_, place_)
	return r


## Lays the row out (presets call it from their _init).
func setup(title: String, hint: String, control_: Control, place_ := Place.BESIDE) -> void:
	place = place_
	control = control_
	title_label = Text.body(title)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title_row = B.hbox(&"sm", [title_label])
	var words := B.vbox(&"xxs", [_title_row])
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	if hint != "":
		hint_label = B.named(Text.wrapped(hint, &"caption"), "Hint") as Label
		words.add_child(hint_label)
	if control.accessibility_name == "":
		control.accessibility_name = title
	if control.accessibility_description == "":
		control.accessibility_description = hint
	if place == Place.BESIDE:
		B.spacing(self, &"none")
		line = B.hbox(&"md", [B.expand(words), control])
		line.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
		control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(line)
	else:
		B.spacing(self, &"sm")
		B.add(self, [words, control])
	if _flips():
		mouse_filter = Control.MOUSE_FILTER_STOP


## Puts `c` (an icon) before the words.
func set_lead(c: Control) -> void:
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var row := line if line else _title_row
	row.add_child(c)
	row.move_child(c, 0)


## Shows `text` on a chip beside the title (a slider's value).
func set_value(text: String) -> FieldRow:
	if value_label == null:
		value_label = B.data(Text.make("", &"small")) as Label
		value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_value_chip = B.named(B.card(value_label, &"PillCard"), "Value") as PanelContainer
		_value_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_title_row.add_child(_value_chip)
	value_label.text = text
	return self


## A switch (or any toggle) beside the words: the row is its touch target.
func _flips() -> bool:
	return place == Place.BESIDE and control is BaseButton and (control as BaseButton).toggle_mode


func _gui_input(event: InputEvent) -> void:
	if not _flips():
		return
	var mb := event as InputEventMouseButton
	if mb and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_down = true
		elif _down:
			_down = false
			if Rect2(Vector2.ZERO, size).has_point(mb.position):
				var b := control as BaseButton
				b.button_pressed = not b.button_pressed
		accept_event()
	elif event is InputEventMouseMotion and _down and not Rect2(Vector2.ZERO, size).has_point(event.position):
		_down = false
