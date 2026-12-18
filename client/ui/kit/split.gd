class_name Split
extends Container
## Two parts side by side when there is room, one above the other when
## there isn't (v0.3 M13.3): a picture beside its text, a list beside its
## details. The choice is by the split's own width (UiTokens.SPLIT_MIN, or
## `min_dp`), so it works the same in a window, a sheet or a pane.
##
##     B.split(picture, text, 0.4)   # the first part gets 40% of the width
##
## Side by side the parts share the width by `ratio` and take the full
## height; stacked each takes its own minimum height.

## The first part's share of the width when side by side (0.1 to 0.9).
var ratio := 0.5:
	set(v):
		ratio = clampf(v, 0.1, 0.9)
		queue_sort()
## Below this width (dp) the parts stack.
var min_dp := float(UiTokens.SPLIT_MIN):
	set(v):
		min_dp = v
		queue_sort()
		update_minimum_size()
## Space between the parts, a UiTokens.INSETS step.
var gap := &"lg":
	set(v):
		gap = v
		queue_sort()
		update_minimum_size()


static func of(first: Control, second: Control, share := 0.5) -> Split:
	var s := Split.new()
	s.ratio = share
	for c in [first, second]:
		if c:
			s.add_child(c)
	return s


func _ready() -> void:
	Ui.scale_changed.connect(_on_scale_changed)


func _on_scale_changed(_s: float) -> void:
	queue_sort()
	update_minimum_size()


## True when the parts sit side by side at the current width.
func is_side_by_side() -> bool:
	return size.x >= Ui.dp(min_dp)


func _parts() -> Array[Control]:
	var out: Array[Control] = []
	for c in get_children():
		if c is Control and c.visible and not c.top_level:
			out.append(c)
	return out


func _gap_px() -> float:
	return Ui.dp(UiTokens.INSETS.get(gap, UiTokens.SPACE_LG))


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		update_minimum_size()  # the height depends on the form
	if what != NOTIFICATION_SORT_CHILDREN:
		return
	var parts := _parts()
	if parts.is_empty():
		return
	if parts.size() == 1:
		fit_child_in_rect(parts[0], Rect2(Vector2.ZERO, size))
		return
	var g := _gap_px()
	if is_side_by_side():
		var w0 := floorf((size.x - g) * ratio)
		fit_child_in_rect(parts[0], Rect2(0.0, 0.0, w0, size.y))
		fit_child_in_rect(parts[1], Rect2(w0 + g, 0.0, size.x - w0 - g, size.y))
	else:
		var h0: float = parts[0].get_combined_minimum_size().y
		var h1: float = parts[1].get_combined_minimum_size().y
		if parts[1].size_flags_vertical & Control.SIZE_EXPAND:
			h1 = maxf(h1, size.y - h0 - g)
		fit_child_in_rect(parts[0], Rect2(0.0, 0.0, size.x, h0))
		fit_child_in_rect(parts[1], Rect2(0.0, h0 + g, size.x, h1))


func _get_minimum_size() -> Vector2:
	var parts := _parts()
	if parts.size() < 2:
		return parts[0].get_combined_minimum_size() if parts.size() == 1 else Vector2.ZERO
	var a: Vector2 = parts[0].get_combined_minimum_size()
	var b: Vector2 = parts[1].get_combined_minimum_size()
	# Stacked is the narrow form, so the width it needs is the wider part's.
	# The height follows the form the current width gives (only the height
	# depends on the width, so the layout settles in one pass).
	if is_side_by_side():
		return Vector2(maxf(a.x, b.x), maxf(a.y, b.y))
	return Vector2(maxf(a.x, b.x), a.y + _gap_px() + b.y)
