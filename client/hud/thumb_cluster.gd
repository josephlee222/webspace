class_name ThumbCluster
extends RefCounted
## Where HudLayout puts the bottom-right thumb buttons: control 0 (jump) in
## the corner, 1 to its left, 2 above it, 3 above 1, and so on. Controls
## registered with HudLayout.register_above_thumb() (the Interact pill,
## v0.2 M10.12) stack above the whole cluster, right edges at the corner.


## Places `shown` (visible, in registration order) and returns the
## bounding rect.
static func arrange(shown: Array[Control], corner: Vector2, gap: float) -> Rect2:
	var ring: Array[Control] = []
	var above: Array[Control] = []
	for c in shown:
		(above if c.has_meta(HudLayout.ABOVE_THUMB) else ring).append(c)
	var rect := _ring(ring, corner, gap)
	var top := rect.position.y
	for c in above:
		var s := c.get_combined_minimum_size()
		c.position = Vector2(corner.x - s.x, top - (gap if rect.size.y > 0.0 else 0.0) - s.y)
		c.size = s
		top = c.position.y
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
