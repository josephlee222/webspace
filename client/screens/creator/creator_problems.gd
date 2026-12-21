class_name CreatorProblems
extends Sheet
## What the editor's checks found (0.4.0 M23-B, mockup "PhoneProblems"):
## each problem or warning with what to do and, where it has a place, Show
## me, which frames it in the world. Opened from the budget in the top bar.

signal show_me(index: int)

const SIDE_DP := 360.0

var list: VBoxContainer
var empty: EmptyState


func _init() -> void:
	super()
	name = "Problems"
	title = tr("Checks")
	side_width = SIDE_DP
	sheet_fraction = 0.55
	list = B.named(B.vbox(&""), "List") as VBoxContainer
	empty = EmptyState.make(&"circle-check", tr("All good"), tr("Nothing here would stop the space from being published."))
	content.add_child(list)
	content.add_child(empty)
	fit_to = list


func show_problems(items: Array[Dictionary]) -> void:
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	empty.visible = items.is_empty()
	for i in items.size():
		var p: Dictionary = items[i]
		var problem: bool = p.level == CreatorChecks.Level.PROBLEM
		var icon := IconImage.of(&"circle-alert" if problem else &"triangle-alert", 20, &"danger" if problem else &"warn")
		icon.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		var text := B.data(Text.wrapped(p.text)) as Label
		var row := B.hbox(&"", [icon, B.expand(text)])
		if p.where != null:
			var at := i
			var b := B.button(tr("Show me"), &"plain", func() -> void:
				show_me.emit(at)
				close(), &"accent")
			b.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			row.add_child(b)
		row.name = "Problem%d" % i
		list.add_child(row)
