class_name SafeArea
extends Control
## A full-screen UI root inset by the display's safe area: notches, camera
## cutouts and system bars from DisplayServer, plus a small floor on phones
## and tablets so nothing sits under rounded corners (which the OS does not
## always report). Put HUD controls inside it and anchor them as usual.
##
## Recomputed whenever the window size or orientation changes.
##
## Panels attached to a screen edge (bottom sheets, action sheets, the
## phone address sheet) reach past these insets to the edge itself and pad
## their contents by them instead: `insets_of()` gives the insets for any
## control under a SafeArea, however deep, and `changed` says when they move.

## The insets changed (rotation, split screen, the cutout moving sides).
signal changed

## Minimum inset on touch devices, in UI pixels, for rounded corners.
@export var mobile_min_margin := 24.0

## Current insets in UI pixels: x = left, y = top, z = right, w = bottom.
var margins := Vector4.ZERO


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	get_viewport().size_changed.connect(refresh)
	refresh()


func refresh() -> void:
	# Desktop windows: the work area is not our concern.
	apply(_mobile() if Platform.is_mobile() else Vector4.ZERO)


## Insets the area by `m` (UI pixels: left, top, right, bottom) and tells
## edge-attached panels when they moved. Tests and the screen catalog call
## it to stand in for a phone's cutouts.
func apply(m: Vector4) -> void:
	var moved := m != margins
	margins = m
	offset_left = m.x
	offset_top = m.y
	offset_right = -m.z
	offset_bottom = -m.w
	if moved:
		changed.emit()


## The nearest SafeArea above `node`, or null.
static func around(node: Node) -> SafeArea:
	var n := node.get_parent() if node else null
	while n:
		if n is SafeArea:
			return n
		n = n.get_parent()
	return null


## The insets between `node` and the screen edges, in UI pixels (x = left,
## y = top, z = right, w = bottom): the margins of the SafeArea it sits in,
## at any depth, or zero outside one. A full-rect control under it is that
## far from each edge, so an edge-attached panel grows by them to reach the
## edge.
static func insets_of(node: Node) -> Vector4:
	var sa := around(node)
	return sa.margins if sa else Vector4.ZERO


func _mobile() -> Vector4:
	return compute_in_window(
		Rect2(DisplayServer.get_display_safe_area()),
		Rect2(Vector2(DisplayServer.screen_get_position()), Vector2(DisplayServer.screen_get_size())),
		Rect2(Vector2(DisplayServer.window_get_position()), Vector2(DisplayServer.window_get_size())),
		get_viewport().get_visible_rect().size,
		mobile_min_margin
	)


## Insets in UI pixels for a window that may cover only part of the screen
## (split screen, pop-up windows, desktop windowing on tablets; Android
## review B7). All rects are in screen pixels. Only the parts of the unsafe
## border that overlap the window count, and the rounded-corner floor
## applies only on window edges that lie on the screen's edge.
static func compute_in_window(safe: Rect2, screen: Rect2, window: Rect2, ui: Vector2, floor_px := 0.0) -> Vector4:
	if window.size.x <= 0.0 or window.size.y <= 0.0:
		return Vector4(floor_px, floor_px, floor_px, floor_px)
	var scale := ui / window.size  # screen pixels -> UI pixels (stretch mode)
	var m := Vector4.ZERO
	if safe.size.x > 0.0 and safe.size.y > 0.0:
		m = Vector4(
			clampf(safe.position.x - window.position.x, 0.0, window.size.x) * scale.x,
			clampf(safe.position.y - window.position.y, 0.0, window.size.y) * scale.y,
			clampf(window.end.x - safe.end.x, 0.0, window.size.x) * scale.x,
			clampf(window.end.y - safe.end.y, 0.0, window.size.y) * scale.y
		)
	const EDGE := 2.0  # px: a window edge this close to the screen's is on it
	var on_edge := [
		window.position.x - screen.position.x <= EDGE,
		window.position.y - screen.position.y <= EDGE,
		screen.end.x - window.end.x <= EDGE,
		screen.end.y - window.end.y <= EDGE,
	]
	for i in 4:
		if on_edge[i]:
			m[i] = maxf(m[i], floor_px)
	return m


## Insets in UI pixels from the safe rect (screen pixels). The window is
## assumed to cover the screen, as on phones; on desktop the safe area is the
## whole screen, so the result is the floor (0 there).
static func compute(safe: Rect2, screen: Vector2, window: Vector2, ui: Vector2, floor_px := 0.0) -> Vector4:
	var m := Vector4.ZERO
	if safe.size.x > 0.0 and safe.size.y > 0.0 and window.x > 0.0 and window.y > 0.0:
		var scale := ui / window  # screen pixels -> UI pixels (stretch mode)
		m = Vector4(
			maxf(safe.position.x, 0.0) * scale.x,
			maxf(safe.position.y, 0.0) * scale.y,
			maxf(screen.x - safe.end.x, 0.0) * scale.x,
			maxf(screen.y - safe.end.y, 0.0) * scale.y
		)
	return Vector4(maxf(m.x, floor_px), maxf(m.y, floor_px), maxf(m.z, floor_px), maxf(m.w, floor_px))
