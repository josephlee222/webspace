class_name ThumbCluster
extends RefCounted
## Where HudLayout puts the bottom-right thumb buttons: control 0 (jump) in
## the corner, 1 to its left, 2 above it, 3 above 1, and so on. Controls
## registered with HudLayout.register_above_thumb() (the Interact pill,
## v0.2 M10.12; a pane's reopen pill) sit in a row above the whole
## cluster, right to left from the corner in registration order, and wrap
## to a new row above when a row reaches `left` (v0.4.0 R.19).
##
## The corner is the free area's bottom right (UiStack.free_area): when a
## side panel opens the cluster slides to its left edge, and back when it
## closes (v0.4.0 R.27, mockup board 7), so no button hides under it.

## How fast the cluster slides to a new corner (1/s): about 0.2 s.
const SLIDE_RATE := 18.0


## The corner for a HUD of `size` with `margin` to the screen's edges: the
## free area's bottom right, inside the margins.
static func corner_in(free: Rect2, size: Vector2, margin: float) -> Vector2:
	return Vector2(minf(size.x - margin, free.end.x), minf(size.y - margin, free.end.y)).round()


## One frame of sliding from `at` to `to`; lands on `to` within half a pixel.
static func slide(at: Vector2, to: Vector2, delta: float) -> Vector2:
	var next := at.lerp(to, 1.0 - exp(-SLIDE_RATE * delta))
	return to if next.distance_to(to) < 0.5 else next


## Places `shown` (visible, in registration order) and returns the
## bounding rect.
static func arrange(shown: Array[Control], corner: Vector2, gap: float, left := -INF) -> Rect2:
	var ring: Array[Control] = []
	var above: Array[Control] = []
	for c in shown:
		(above if c.has_meta(HudLayout.ABOVE_THUMB) else ring).append(c)
	var rect := _ring(ring, corner, gap)
	var bottom := rect.position.y - (gap if rect.size.y > 0.0 else 0.0)
	var x := corner.x
	var row_h := 0.0
	for c in above:
		var s := c.get_combined_minimum_size()
		if x < corner.x and x - s.x < left:  # this row is full: start one above it
			bottom -= row_h + gap
			x = corner.x
			row_h = 0.0
		c.position = Vector2(x - s.x, bottom - s.y)
		c.size = s
		x = c.position.x - gap
		row_h = maxf(row_h, s.y)
		rect = rect.merge(Rect2(c.position, s))
	return rect


static func _ring(shown: Array[Control], corner: Vector2, gap: float) -> Rect2:
	if shown.is_empty():
		return Rect2(corner, Vector2.ZERO)
	var rect := Rect2(corner, Vector2.ZERO)
	var main_size := shown[0].get_combined_minimum_size()
	var main_pos := corner - main_size
	for i in shown.size():
		var c := shown[i]
		var s := c.get_combined_minimum_size()
		var p: Vector2
		match i:
			0:
				p = main_pos
			1:  # left of the main button, bottoms aligned
				p = Vector2(main_pos.x - gap - s.x, corner.y - s.y)
			2:  # above the main button, right edges aligned
				p = Vector2(corner.x - s.x, main_pos.y - gap - s.y)
			_:  # further left, then further up
				var prev := shown[i - 2]
				p = prev.position - Vector2(0, gap + s.y) if i % 2 == 1 else prev.position - Vector2(gap + s.x, 0)
		c.position = p
		c.size = s
		rect = rect.merge(Rect2(p, s))
	return rect
