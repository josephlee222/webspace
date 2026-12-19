class_name LinearProgress
extends Control
## A thin progress bar (U1): how far a download or a load has got, on the
## portal card and the space loading card. `value` from 0 to 1, or
## `indeterminate` for a sliding segment. Same property names as
## ProgressBar and ProgressRing, so it can replace either. Draws only, and
## animates only while indeterminate and visible.
##
##     var bar := LinearProgress.new()
##     bar.value = 0.4

## Bar thickness in dp.
@export var height_dp := 4.0:
	set(v):
		height_dp = v
		_resize()
@export_range(0.0, 1.0) var value := 0.0:
	set(v):
		value = clampf(v, 0.0, 1.0)
		queue_redraw()
@export var indeterminate := false:
	set(v):
		indeterminate = v
		_time = 0.0
		_update_processing()
		queue_redraw()
## Must match ProgressBar's API (max_value is ignored: value is 0 to 1).
var max_value := 1.0
## The filled part's colour; alpha 0 means the theme's accent.
var color := Color(0, 0, 0, 0):
	set(c):
		color = c
		queue_redraw()

## Seconds for the segment to cross the bar.
const SWEEP_SEC := 1.4
const TRACK_ALPHA := 0.25
## Segment length as a share of the bar.
const SEGMENT := 0.35

var _time := 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	accessibility_name = "Progress"


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _resize())
	Ui.colors_changed.connect(queue_redraw)
	visibility_changed.connect(_update_processing)
	_resize()
	_update_processing()


func _resize() -> void:
	custom_minimum_size.y = Ui.dp(height_dp)
	queue_redraw()


func _update_processing() -> void:
	set_process(indeterminate and is_visible_in_tree())


func _process(delta: float) -> void:
	# Reduce motion: still moves (it says "working"), but slower.
	_time += delta * (0.4 if Motion.reduce_motion else 1.0)
	queue_redraw()


## Where the filled part is, as [start, end] from 0 to 1 (tests, drawing).
func fill() -> Vector2:
	if not indeterminate:
		return Vector2(0.0, value)
	var t := fmod(_time / SWEEP_SEC, 1.0)
	var head := t * (1.0 + SEGMENT)
	return Vector2(clampf(head - SEGMENT, 0.0, 1.0), clampf(head, 0.0, 1.0))


func _draw() -> void:
	var h := minf(Ui.dp(height_dp), size.y)
	var y := (size.y - h) * 0.5
	var r := roundi(h * 0.5)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(Ui.color(&"muted"), TRACK_ALPHA)
	track.set_corner_radius_all(r)
	draw_style_box(track, Rect2(0, y, size.x, h))
	var f := fill()
	var w := (f.y - f.x) * size.x
	if w <= 0.0:
		return
	var bar := StyleBoxFlat.new()
	bar.bg_color = color if color.a > 0.0 else Ui.color(&"accent")
	bar.set_corner_radius_all(r)
	draw_style_box(bar, Rect2(f.x * size.x, y, maxf(w, h), h))
