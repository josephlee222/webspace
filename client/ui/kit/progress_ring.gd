class_name ProgressRing
extends Control
## Determinate or indeterminate progress as a ring (K2): `value` from 0 to
## 1, or `indeterminate` for a turning arc. Same property names as
## ProgressBar, so it can replace one. Draws only; turns only while
## visible (no _process otherwise).

## Ring diameter in dp.
@export var size_dp := 32.0:
	set(v):
		size_dp = v
		_resize()
@export_range(0.0, 1.0) var value := 0.0:
	set(v):
		value = clampf(v, 0.0, 1.0)
		queue_redraw()
@export var indeterminate := false:
	set(v):
		indeterminate = v
		_update_processing()
		queue_redraw()
## Text in the middle, such as a countdown's seconds left (v0.2 M11-A pane
## countdowns): data, shown as given. Sized to the ring.
var text := "":
	set(v):
		if v == text:
			return
		text = v
		queue_redraw()
## Must match ProgressBar's API (max_value is ignored: value is 0 to 1).
var max_value := 1.0

## Turns a second, and the arc length breathes.
const TURN_SPEED := TAU
const TRACK_ALPHA := 0.25
## Text height as a share of the ring's radius.
const TEXT_FRACTION := 0.8

var _angle := 0.0
var _time := 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	accessibility_name = "Loading"


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _resize())
	Ui.colors_changed.connect(queue_redraw)
	visibility_changed.connect(_update_processing)
	_resize()
	_update_processing()


func _resize() -> void:
	custom_minimum_size = Vector2.ONE * Ui.dp(size_dp)
	queue_redraw()


func _update_processing() -> void:
	set_process(indeterminate and is_visible_in_tree())


func _process(delta: float) -> void:
	_time += delta
	# Reduce motion: still turns (it says "working"), but slower.
	_angle = fmod(_angle + delta * TURN_SPEED * (0.4 if Motion.reduce_motion else 1.0), TAU)
	queue_redraw()


func _draw() -> void:
	var r := minf(size.x, size.y) * 0.5
	var width := maxf(2.0, r * 0.18)
	var center := size * 0.5
	var radius := r - width * 0.5
	var accent := Ui.color(&"accent")
	draw_arc(center, radius, 0.0, TAU, 48, Color(Ui.color(&"muted"), TRACK_ALPHA), width, true)
	if indeterminate:
		var sweep := lerpf(0.6, 1.6, 0.5 + 0.5 * sin(_time * 2.0)) * PI * 0.5
		draw_arc(center, radius, _angle, _angle + sweep, 32, accent, width, true)
	elif value > 0.0:
		var start := -PI * 0.5
		draw_arc(center, radius, start, start + TAU * value, maxi(8, roundi(48 * value)), accent, width, true)
	if text != "":
		var font := get_theme_font(&"font", &"HeadingLabel")
		var font_size := maxi(8, roundi(r * TEXT_FRACTION))
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var base := center.y + (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
		draw_string(font, Vector2(center.x - w * 0.5, base), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size,
				Ui.color(&"text"))
