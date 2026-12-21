class_name SegmentedRow
extends FieldRow
## Title (and hint) with a SegmentedControl under them (plan M6.18; a
## FieldRow preset since 0.4.0 M26.14), e.g. graphics tier Low / Medium /
## High.

signal selected(index: int)

var buttons: Array[Button]:
	get:
		return (control as SegmentedControl).buttons
var index: int:
	get:
		return (control as SegmentedControl).index
	set(i):
		(control as SegmentedControl).index = i


func _init(title := "", options: PackedStringArray = [], index_ := 0, hint := "") -> void:
	var seg := SegmentedControl.make(Array(options), index_)
	seg.name = "Options"
	seg.selected.connect(func(i: int) -> void: selected.emit(i))
	setup(title, hint, seg, Place.BELOW)
	for b in seg.buttons:
		b.accessibility_description = title if hint == "" else "%s. %s" % [title, hint]
