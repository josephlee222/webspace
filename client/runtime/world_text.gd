class_name WorldText
extends RefCounted
## Text in the world that stays readable (v0.3.1 M19.15): name tags,
## speech bubbles and set labels. A Label3D of a fixed world size is a
## smudge across a square and huge up close, and `fixed_size` alone makes
## far text as big as near text (no sense of distance, clutter). These
## keep their world size while that reads well and are scaled to stay
## between MIN_DP and MAX_DP lines on screen otherwise; no shader, one
## scale per node, so any renderer and every OS draws them the same.
##
## Also the fade of people right in front of the camera (M19.16): within
## NEAR_FADE_M they fade out, gone by NEAR_HIDE_M, so a crowd at a door
## doesn't fill the screen with the inside of someone's head.

## Smallest and largest height of one line of text on screen, in dp.
const MIN_DP := 13.0
const MAX_DP := 26.0
## People closer to the camera than NEAR_FADE_M fade; at NEAR_HIDE_M and
## closer they are gone.
const NEAR_FADE_M := 1.2
const NEAR_HIDE_M := 0.5


## The scale for text whose line is `line_m` metres tall, `dist` metres
## from `camera`, on a viewport `view_h` pixels tall: 1 while the line is
## between MIN_DP and MAX_DP on screen, else what brings it to the limit.
static func scale_for(line_m: float, dist: float, camera: Camera3D, view_h: float) -> float:
	if camera == null or line_m <= 0.0 or dist <= 0.01 or view_h <= 0.0:
		return 1.0
	var px := line_m * pixels_per_metre(dist, camera, view_h)
	return clampf(px, Ui.dp(MIN_DP), Ui.dp(MAX_DP)) / px


## How many pixels one metre takes on screen `dist` metres from `camera`,
## on a viewport `view_h` pixels tall.
static func pixels_per_metre(dist: float, camera: Camera3D, view_h: float) -> float:
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		return view_h / maxf(camera.size, 0.01)
	return view_h / (2.0 * maxf(dist, 0.01) * tan(deg_to_rad(camera.fov) * 0.5))


## Scales `node` (a label, or a bubble with its card) for `camera`; returns
## its distance from the camera. Only writes the scale when it changed.
static func fit(node: Node3D, line_m: float, camera: Camera3D) -> float:
	if camera == null or not node.is_inside_tree():
		return INF
	var dist := node.global_position.distance_to(camera.global_position)
	var s := scale_for(line_m, dist, camera, node.get_viewport().get_visible_rect().size.y)
	if not is_equal_approx(node.scale.x, s):
		node.scale = Vector3.ONE * s
	return dist


## 1 up to `from` metres, 0 from `to` on, linear between (text that fades
## past its range).
static func fade(dist: float, from: float, to: float) -> float:
	if to <= from:
		return 1.0 if dist <= from else 0.0
	return clampf((to - dist) / (to - from), 0.0, 1.0)


## How visible a person is at `dist` metres from the camera: 0 within
## NEAR_HIDE_M, 1 from NEAR_FADE_M.
static func near_alpha(dist: float) -> float:
	return clampf((dist - NEAR_HIDE_M) / (NEAR_FADE_M - NEAR_HIDE_M), 0.0, 1.0)
