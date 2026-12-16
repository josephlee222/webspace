class_name SafeArea
extends Control
## A full-screen UI root inset by the display's safe area: notches, camera
## cutouts and system bars from DisplayServer, plus a small floor on phones
## and tablets so nothing sits under rounded corners (which the OS does not
## always report). Put HUD controls inside it and anchor them as usual.
##
## Recomputed whenever the window size or orientation changes.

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
	if not Platform.is_mobile():
		margins = Vector4.ZERO  # desktop windows: the work area is not our concern
	else:
		margins = _mobile()
	offset_left = margins.x
	offset_top = margins.y
	offset_right = -margins.z
	offset_bottom = -margins.w


func _mobile() -> Vector4:
	return compute(
		Rect2(DisplayServer.get_display_safe_area()),
		Vector2(DisplayServer.screen_get_size()),
		Vector2(DisplayServer.window_get_size()),
		get_viewport().get_visible_rect().size,
		mobile_min_margin
	)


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
