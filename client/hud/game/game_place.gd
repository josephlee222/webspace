class_name GamePlace
extends RefCounted
## Where HudLayout puts a game's parts: the score bar in the middle at the top,
## level with the bar's buttons on a phone held sideways when they leave it
## room, else under them; the countdown and the result in the middle of the
## screen, a little high, so your avatar stays in view.

## The middle of the CENTRE slot, as a share of the height.
const CENTRE_AT := 0.42
## Once under the top row, how much more room than it needs the bar wants on
## each side to go back up: it gets a little narrower and wider as its numbers
## change, and would hop between the rows.
const BACK_UP_DP := 56


## Places the GAME and CENTRE slots of `layout`: `row` is where the top row
## starts and `below` where what goes under it does. Returns the bar's rect
## (empty when it doesn't show).
static func arrange(layout: HudLayout, row: float, below: float, margin: float, gap: float) -> Rect2:
	var bar := layout.slot(HudLayout.Slot.GAME)
	var rect := Rect2()
	for c: Control in bar.get_children():
		c.set(&"room", layout.size.x - 2.0 * margin)
		if not c.visible:
			continue
		var need := c.get_combined_minimum_size()
		rect = Rect2(Vector2((layout.size.x - need.x) * 0.5, below).round(), need)
		if layout.compact:
			var level := Rect2(Vector2(rect.position.x, row), need)
			var clear := level.grow(gap - 1.0)
			if c.get_meta(&"under", false):
				clear = clear.grow_individual(Ui.dp(BACK_UP_DP), 0.0, Ui.dp(BACK_UP_DP), 0.0)
			var under := taken(layout).any(func(r: Rect2) -> bool: return r.intersects(clear))
			c.set_meta(&"under", under)
			if not under:
				rect = level
		c.position = rect.position
		c.size = need
	var centre := layout.slot(HudLayout.Slot.CENTRE)
	for c: Control in centre.get_children():
		c.set(&"room", layout.size.x - 2.0 * margin)
		if c.visible:
			var need := c.get_combined_minimum_size()
			var at := Rect2(Vector2((layout.size.x - need.x) * 0.5, layout.size.y * CENTRE_AT - need.y * 0.5), need)
			for r in taken(layout) + ([rect] as Array[Rect2]):
				if r.has_area() and at.grow(gap).intersects(r):
					at.position.y = r.end.y + gap
			at.position.y = minf(at.position.y, layout.size.y - margin - need.y)
			c.size = need
			c.position = at.position.round()
	return rect


## The rects of what shows in the top row and under it in the middle (the
## reconnect banner).
static func taken(layout: HudLayout) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for s in [HudLayout.Slot.TOP, HudLayout.Slot.TOP_END, HudLayout.Slot.BANNER]:
		HudLane.add_parts(layout.slot(s), layout.global_position, out)
	return out


## Where something `size` big at `at` goes to keep clear of `bar`: under it.
static func clear_of(bar: Rect2, at: Vector2, size: Vector2, gap: float) -> Vector2:
	if bar.has_area() and size.x > 0.0 and Rect2(at, size.max(Vector2.ONE)).grow(gap * 0.5).intersects(bar):
		return Vector2(at.x, bar.end.y + gap)
	return at
