class_name SizeSwitch
extends Container
## Shows one of its children by the window's size class (v0.3 M13.3):
## a list on phones, a grid on tablets, a two-pane layout on desktop,
## without the screen code checking sizes itself.
##
##     B.by_size(phone_list, tablet_grid, desktop_panes)
##
## Children are kept and only hidden, so their state survives a turn or a
## window resize. A missing medium or expanded child falls back to the
## next smaller one.

## Children for COMPACT, MEDIUM, EXPANDED (null: the next smaller one).
var parts: Array[Control] = [null, null, null]
## The size class shown now (UiTokens.SizeClass).
var shown := -1


static func of(compact: Control, medium: Control = null, expanded: Control = null) -> SizeSwitch:
	var s := SizeSwitch.new()
	s.parts = [compact, medium, expanded]
	for c: Control in s.parts:
		if c and c.get_parent() == null:
			s.add_child(c)
	return s


func _ready() -> void:
	get_viewport().size_changed.connect(_pick)
	Ui.scale_changed.connect(_on_scale_changed)
	_pick()


func _on_scale_changed(_s: float) -> void:
	_pick()


## The child for a size class.
func part_for(size_class: int) -> Control:
	for i in range(clampi(size_class, 0, 2), -1, -1):
		if parts[i]:
			return parts[i]
	return null


func _pick() -> void:
	if not is_inside_tree():
		return
	shown = Ui.size_class(get_viewport())
	var want := part_for(shown)
	for c: Control in parts:
		if c:
			c.visible = c == want
	queue_sort()
	update_minimum_size()


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN:
		for c in get_children():
			if c is Control and c.visible and not c.top_level:
				fit_child_in_rect(c, Rect2(Vector2.ZERO, size))


func _get_minimum_size() -> Vector2:
	var m := Vector2.ZERO
	for c in get_children():
		if c is Control and c.visible and not c.top_level:
			m = m.max(c.get_combined_minimum_size())
	return m
