class_name Stack
extends Container
## Children on top of each other, each filling the stack (v0.3 M13.3): a
## picture with a label over it, a badge over a corner (with B.align), a
## card and its loading placeholder. The last child is drawn on top.
##
##     B.stack([picture, B.align(badge, &"end", &"start")])
##
## A child's size flags place it: fill (the default) covers the stack,
## B.align() keeps it at its own size at a side or the centre.


func _notification(what: int) -> void:
	if what != NOTIFICATION_SORT_CHILDREN:
		return
	for c in get_children():
		if not (c is Control) or not c.visible or c.top_level:
			continue
		var want: Vector2 = c.get_combined_minimum_size()
		var r := Rect2(Vector2.ZERO, size)
		r = _place(r, want.x, c.size_flags_horizontal, 0)
		r = _place(r, want.y, c.size_flags_vertical, 1)
		fit_child_in_rect(c, r)


static func _place(r: Rect2, want: float, flags: int, axis: int) -> Rect2:
	if flags & Control.SIZE_FILL:
		return r
	var free := r.size[axis] - want
	var at := 0.0
	if flags & Control.SIZE_SHRINK_CENTER:
		at = free / 2.0
	elif flags & Control.SIZE_SHRINK_END:
		at = free
	r.position[axis] += maxf(at, 0.0)
	r.size[axis] = minf(want, r.size[axis])
	return r


func _get_minimum_size() -> Vector2:
	var m := Vector2.ZERO
	for c in get_children():
		if c is Control and c.visible and not c.top_level:
			m = m.max(c.get_combined_minimum_size())
	return m
