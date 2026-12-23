class_name HudLane
extends RefCounted
## Tells notices where their lane starts and what is in it (NoticeLane,
## docs/ui.md "The free area"), from HudLayout's slots: on phones the top row
## itself, beside the bar's buttons; on larger screens under the toolbar band.
## HudLayout calls it every frame (a few rects), since the bar's buttons move
## inside their boxes after it places them; UiStack passes it on only when
## something moved.


static func publish(layout: HudLayout) -> void:
	var top := layout.slot(HudLayout.Slot.TOP)
	if not layout.is_visible_in_tree() or not _shows_any(top):
		UiStack.notice_top = -1.0
		UiStack.notice_blockers = []
		return
	UiStack.notice_top = top.position.y if layout.compact else UiStack.top_clearance + Ui.dp(HudLayout.GAP)
	var out: Array[Rect2] = []
	var origin := layout.global_position
	if layout.compact:
		add_parts(top, origin, out)
		add_parts(layout.slot(HudLayout.Slot.TOP_END), origin, out)
	for s in [HudLayout.Slot.STATS, HudLayout.Slot.BANNER, HudLayout.Slot.GAME]:
		add_parts(layout.slot(s), origin, out)
	UiStack.notice_blockers = out


## The rects (relative to `origin`) of `box`'s visible controls, and of the
## controls inside a row or column among them (a bar's buttons, not its
## whole row).
static func add_parts(box: Control, origin: Vector2, out: Array[Rect2]) -> void:
	for c: Control in box.get_children():
		if not c.visible:
			continue
		if c is BoxContainer:
			add_parts(c, origin, out)
		elif c.size.x > 0.0 and c.size.y > 0.0:
			out.append(Rect2(c.global_position - origin, c.size))


static func _shows_any(box: Control) -> bool:
	for c: Control in box.get_children():
		if c.visible:
			return true
	return false
