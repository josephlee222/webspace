class_name SegmentedRow
extends VBoxContainer
## Title with a SegmentedControl under it (plan M6.18), e.g. graphics tier
## Low / Medium / High, and an optional hint under that.

signal selected(index: int)

var control: SegmentedControl
var buttons: Array[Button]:
	get:
		return control.buttons


func _init(title := "", options: PackedStringArray = [], index := 0, hint := "") -> void:
	add_child(Text.body(title))
	control = SegmentedControl.make(Array(options), index)
	control.name = "Options"
	control.selected.connect(func(i: int) -> void: selected.emit(i))
	add_child(control)
	if hint != "":
		add_child(Text.wrapped(hint, &"CaptionLabel"))
	for b in control.buttons:
		b.accessibility_description = title if hint == "" else "%s. %s" % [title, hint]


var index: int:
	get:
		return control.index
	set(i):
		control.index = i
