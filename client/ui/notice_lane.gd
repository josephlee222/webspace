class_name NoticeLane
extends RefCounted
## Where a notice goes (docs/ui.md "The free area"): in the top lane of the
## free area, clear of what already sits there. On a phone the first try is the
## top row itself, beside the bar's Back, title and ⋯ (the bar is short and
## leaves the rest of the row empty); a row without room for it sends it under
## what is in the way, then under that, so it never covers the bar, a game's
## stat chips or the people chip.
##
## With HUD in the lane (any blocker) it lines up with it: at the start of
## its clear span, beside the bar or under the chips, the way the chips
## line up under the bar (device session 1: centred in the gap it hung in
## mid-air). With nothing there (a desktop window) it centres.
##
##     var r := NoticeLane.place(free, top, blockers, min_w, want_w, height_for, gap)
##
## Pure geometry: Notice asks it, a test can too.

## A row where wrapping makes the notice this many times as tall as it wants to
## be is no room for it: a sentence squeezed beside a score bar reads one word a
## line.
const SQUEEZED := 2.0
## Rows tried before the notice goes under everything in the lane.
const MAX_TRIES := 8


## The rect for a notice in `free` (its x range; the lane starts at `top`)
## at least `min_w` and at most `want_w` wide (the width its text wants),
## `height_for.call(w)` tall at width w, at least `gap` from every rect in
## `blockers`. It starts at the widest clear span of its row (centred in it when there are no blockers).
static func place(free: Rect2, top: float, blockers: Array[Rect2], min_w: float, want_w: float,
		height_for: Callable, gap: float) -> Rect2:
	var lo := free.position.x
	var hi := free.end.x
	var room := maxf(hi - lo, 0.0)
	min_w = minf(min_w, room)
	want_w = clampf(want_w, min_w, room)
	var y := top
	for _try in MAX_TRIES:
		var h := float(height_for.call(want_w))
		var span := widest(clear_spans(lo, hi, y, h, blockers, gap))
		var w := minf(want_w, span.y - span.x)
		if w >= min_w and float(height_for.call(w)) < h * SQUEEZED:
			# Narrower wraps taller: check the row again at its own height.
			h = float(height_for.call(w))
			var fits := widest(clear_spans(span.x, span.y, y, h, blockers, gap))
			if fits.y - fits.x >= w:
				if w < want_w:
					w = balanced(w, min_w, height_for)
				var x := fits.x if not blockers.is_empty() else fits.x + (fits.y - fits.x - w) * 0.5
				return Rect2(x, y, w, h).abs()
		var below := _under(lo, hi, y, h, blockers, gap)
		if below <= y:
			break
		y = below
	var h_last := float(height_for.call(want_w))
	return Rect2(lo if not blockers.is_empty() else lo + (room - want_w) * 0.5, y, want_w, h_last)


## The narrowest width down to `min_w` at which wrapped text is still as
## tall as at `w`: its lines come out even, so a squeezed notice reads
## "Ada switched the / fountain on" instead of leaving "on" alone.
static func balanced(w: float, min_w: float, height_for: Callable) -> float:
	var h := float(height_for.call(w))
	var lo := min_w
	var hi := w
	if float(height_for.call(lo)) <= h:
		return lo
	for _step in 8:
		var mid := (lo + hi) * 0.5
		if float(height_for.call(mid)) <= h:
			hi = mid
		else:
			lo = mid
	return ceilf(hi)


## The parts of [lo, hi] that no blocker (grown by `gap`) overlaps between
## y and y + h, as Vector2(from, to) spans, left to right.
static func clear_spans(lo: float, hi: float, y: float, h: float, blockers: Array[Rect2], gap: float) -> Array[Vector2]:
	var spans: Array[Vector2] = [Vector2(lo, hi)]
	for b in blockers:
		var g := b.grow(gap)
		if g.size.x <= 0.0 or g.position.y >= y + h or g.end.y <= y:
			continue
		var next: Array[Vector2] = []
		for s in spans:
			if g.end.x <= s.x or g.position.x >= s.y:
				next.append(s)
				continue
			if g.position.x > s.x:
				next.append(Vector2(s.x, g.position.x))
			if g.end.x < s.y:
				next.append(Vector2(g.end.x, s.y))
		spans = next
	return spans


## The widest span (Vector2(lo, lo) when there is none).
static func widest(spans: Array[Vector2]) -> Vector2:
	var best := Vector2.ZERO
	for s in spans:
		if s.y - s.x > best.y - best.x:
			best = s
	return best


## The first y under the blockers in this row (the lowest of their bottom
## edges is not needed: the next row tries again from the nearest one).
static func _under(lo: float, hi: float, y: float, h: float, blockers: Array[Rect2], gap: float) -> float:
	var out := INF
	for b in blockers:
		var g := b.grow(gap)
		if g.position.y < y + h and g.end.y > y and g.end.x > lo and g.position.x < hi:
			out = minf(out, g.end.y)
	return out if out < INF else y
