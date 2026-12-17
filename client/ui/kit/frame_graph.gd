class_name FrameGraph
extends Control
## Frame times as a line against the 16.7 ms (60 fps) budget (plan M6.17;
## part of the kit since S5).
## Drawn with one polyline from samples handed in at refresh rate, so it
## costs a draw call, not a node per sample.

## The budget line, in ms.
var budget_ms := 1000.0 / 60.0
## Top of the graph, in ms: two budgets, or more to fit the worst frame
## (whole budgets, so the scale doesn't wobble).
var top_ms := 2000.0 / 60.0
## Frames taller than this are clipped.
const MAX_TOP_MS := 250.0
## Smallest size, dp.
const MIN_W_DP := 200.0
const MIN_H_DP := 48.0
## The line's width, dp.
const LINE_DP := 1.5
## How strong the budget line is.
const BUDGET_ALPHA := 0.6
var samples := PackedFloat32Array()

var _points := PackedVector2Array()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(Ui.dp(MIN_W_DP), Ui.dp(MIN_H_DP))


func set_samples(v: PackedFloat32Array) -> void:
	samples = v
	var worst := 0.0
	for x in v:
		worst = maxf(worst, x)
	top_ms = clampf(ceilf(worst * 1.1 / budget_ms) * budget_ms, 2.0 * budget_ms, MAX_TOP_MS)
	queue_redraw()


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, Ui.color(&"scrim"))
	var y_budget := _y(budget_ms)
	var budget := Ui.color(&"warn")
	budget.a *= BUDGET_ALPHA
	draw_line(Vector2(0, y_budget), Vector2(size.x, y_budget), budget, 1.0)
	var n := samples.size()
	if n < 2:
		return
	_points.resize(n)
	var step := size.x / float(n - 1)
	for i in n:
		_points[i] = Vector2(i * step, _y(samples[i]))
	draw_polyline(_points, Ui.color(&"accent"), maxf(1.0, Ui.dp(LINE_DP)))


func _y(ms: float) -> float:
	return size.y * (1.0 - clampf(ms / top_ms, 0.0, 1.0))
