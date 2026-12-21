class_name OverlayPlacement
extends RefCounted
## Where an overlay's panel goes (0.4.0 M26.21): the one placement engine
## under Overlay (Dialog, Menu, Popover) and Sheet (the pane sheet, the
## colour palette, the people list). Pure geometry, so a test can ask it
## without a scene; the forms keep their own APIs and fill one of these.
##
## A form is where the panel sits:
##   BOTTOM       along the bottom edge (a phone's action or bottom sheet),
##                reaching past the safe area there, and out to both sides
##                when it spans the screen; it stands on the keyboard.
##   SIDE_LEFT,   down a side: `attached` runs the full height against the
##   SIDE_RIGHT   edge (a phone held sideways), otherwise a card inset by
##                `margin` under `top`, as tall as it needs.
##   CENTER       centred in what the keyboard leaves (a dialog).
##   ANCHOR       by `anchor`: below it, above when there is no room.
##
## Use it in three steps, because the edges a panel reaches change its
## padding (EdgeInset) and so its size:
##
##     var p := OverlayPlacement.new()
##     p.form = OverlayPlacement.Form.BOTTOM
##     p.area = size
##     edge_inset.edges = p.edges()
##     p.out = edge_inset.insets
##     p.apply(panel, p.rect(minf(p.room(), wanted_height)))

enum Form { BOTTOM, SIDE_LEFT, SIDE_RIGHT, CENTER, ANCHOR }

## An attached side panel never takes more of the width than this, nor
## starts narrower than MIN_SIDE_FRACTION of it.
const SIDE_MAX_FRACTION := 0.75
const MIN_SIDE_FRACTION := 0.6
## A centred or anchored panel leaves this share of the width free.
const CENTER_MAX_FRACTION := 0.9

var form := Form.CENTER
## The host's size (inside the safe area), px.
var area := Vector2.ZERO
## How far the on-screen keyboard reaches into the area (UiStack.keyboard_over), px.
var keyboard := 0.0
## The safe-area insets the panel reaches under, once its edges are set
## (EdgeInset.insets: left, top, right, bottom), px.
var out := Vector4.ZERO
## The panel's own smallest size (its minimum), px.
var need := Vector2.ZERO
## Width, px. CENTER and ANCHOR: the panel's; a side: the panel's (an
## attached one grows for wider contents); BOTTOM: the widest it gets
## before it stops spanning the screen and centres (0: always spans).
var width := 0.0
## A side runs the full height against its edge, reaching under the bars.
var attached := false
## Gap to the screen's edges (a floating side card, a popover), px.
var margin := 0.0
## Kept clear at the top (the app's top bar): a floating side card starts
## a margin under it, and a bottom sheet on the keyboard stops at it (or
## at the margin), px.
var top := 0.0
## Kept clear beside a floating side card's edge (a rail), px.
var edge_gap := 0.0
## BOTTOM without a keyboard: the most of the height it takes.
var fraction := 1.0
## ANCHOR: the anchor, in the host's coordinates.
var anchor := Rect2()

## Set by rect(): a side card that needed all the height it had.
var fills := false


## The screen edges the panel reaches past the safe area at (EdgeInset
## flags): its contents stay inside, its surface goes to the edge.
func edges() -> int:
	match form:
		Form.BOTTOM:
			var e := EdgeInset.BOTTOM if keyboard == 0.0 else 0
			return e | (EdgeInset.LEFT | EdgeInset.RIGHT if spans() else 0)
		Form.SIDE_LEFT, Form.SIDE_RIGHT:
			if attached:
				return EdgeInset.TOP | EdgeInset.BOTTOM | (EdgeInset.LEFT if form == Form.SIDE_LEFT else EdgeInset.RIGHT)
	return 0


## A bottom panel runs the whole width (no strip of page beside it).
func spans() -> bool:
	return form == Form.BOTTOM and (width <= 0.0 or area.x <= width)


## The tallest the panel may be here, px: what a form with a scrolling
## part fits that part to.
func room() -> float:
	match form:
		Form.BOTTOM:
			if keyboard > 0.0:
				return area.y - keyboard - maxf(margin, top)
			return area.y * fraction + out.w
		Form.SIDE_LEFT, Form.SIDE_RIGHT:
			if attached:
				return area.y + out.y + out.w
			return area.y - _side_top() - margin - keyboard
		Form.CENTER:
			return area.y - keyboard - 2.0 * margin
	return area.y - 2.0 * margin


## Where a panel `h` px tall goes, in the host's coordinates: fit it to
## room() first (a panel taller than that keeps its height and grows away
## from its edge); an attached side always runs the full height.
func rect(h: float) -> Rect2:
	fills = false
	match form:
		Form.BOTTOM:
			var w := area.x + out.x + out.z if spans() else width
			var bottom := area.y + out.w if keyboard == 0.0 else area.y - keyboard
			return Rect2(-out.x if spans() else (area.x - w) * 0.5, bottom - h, w, h)
		Form.SIDE_LEFT, Form.SIDE_RIGHT:
			return _side(h)
		Form.CENTER:
			var size := Vector2(panel_width(), h)
			return Rect2(((Vector2(area.x, area.y - keyboard) - size) * 0.5).round(), size)
	return _by_anchor(Vector2(panel_width(), h))


## A centred or anchored panel's width: `width`, less on a narrow screen,
## never under what its contents need.
func panel_width() -> float:
	return maxf(minf(width, area.x * CENTER_MAX_FRACTION), need.x)


## What an open panel takes from the free area (UiStack.cover): left,
## right and bottom, px. A floating side card counts a margin each side.
func cover(r: Rect2) -> Vector3:
	match form:
		Form.BOTTOM:
			return Vector3(0.0, 0.0, area.y - r.position.y)
		Form.SIDE_LEFT:
			return Vector3(r.size.x + (0.0 if attached else 2.0 * margin), 0.0, 0.0)
		Form.SIDE_RIGHT:
			return Vector3(0.0, r.size.x + (0.0 if attached else 2.0 * margin), 0.0)
	return Vector3.ZERO


## Puts `c` at `r`, pinned to the edge it sits on, so a wider minimum
## grows it away from that edge, never off the screen.
func apply(c: Control, r: Rect2) -> void:
	var pin := Vector4.ZERO  # anchor left, top, right, bottom
	c.grow_horizontal = Control.GROW_DIRECTION_END
	c.grow_vertical = Control.GROW_DIRECTION_END
	match form:
		Form.BOTTOM:
			pin = Vector4(0, 1, 1, 1)
			c.grow_vertical = Control.GROW_DIRECTION_BEGIN
		Form.SIDE_LEFT:
			pin = Vector4(0, 0, 0, 1 if attached or fills else 0)
		Form.SIDE_RIGHT:
			pin = Vector4(1, 0, 1, 1 if attached or fills else 0)
			c.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	c.anchor_left = pin.x
	c.anchor_top = pin.y
	c.anchor_right = pin.z
	c.anchor_bottom = pin.w
	c.offset_left = r.position.x - pin.x * area.x
	c.offset_top = r.position.y - pin.y * area.y
	c.offset_right = r.end.x - pin.z * area.x
	c.offset_bottom = r.end.y - pin.w * area.y


func _side_top() -> float:
	return maxf(margin, top + margin)


func _side(h: float) -> Rect2:
	var left := form == Form.SIDE_LEFT
	if attached:
		var lo := minf(width, area.x * MIN_SIDE_FRACTION) + (out.x if left else out.z)
		var w := clampf(need.x, lo, area.x * SIDE_MAX_FRACTION + (out.x if left else out.z))
		return Rect2(-out.x if left else area.x + out.z - w, -out.y, w, area.y + out.y + out.w)
	var w := minf(width, area.x - 2.0 * margin)
	var y := _side_top()
	fills = h >= room()
	h = minf(h, room())
	var x := margin + edge_gap if left else area.x - w - margin - edge_gap
	return Rect2(x, y, w, h)


## Below the anchor, right edges aligned when it would overflow; above
## when there is no room below; always on the screen.
func _by_anchor(size: Vector2) -> Rect2:
	var gap := margin
	var pos := Vector2(anchor.position.x, anchor.end.y + gap)
	if pos.x + size.x > area.x - gap:
		pos.x = anchor.end.x - size.x
	if pos.y + size.y > area.y - gap and anchor.position.y - gap - size.y >= gap:
		pos.y = anchor.position.y - gap - size.y
	pos.x = clampf(pos.x, gap, maxf(gap, area.x - size.x - gap))
	pos.y = clampf(pos.y, gap, maxf(gap, area.y - size.y - gap))
	return Rect2(pos.round(), size)
