class_name Skeleton
extends Control
## A grey placeholder shape (K2) where content is still coming (a
## thumbnail decoding, a list loading). It pulses gently unless Reduce
## motion is on, and stops animating while hidden.

## Corner radius in dp.
@export var radius_dp := float(UiTokens.RADIUS_SM):
	set(v):
		radius_dp = v
		queue_redraw()

const PULSE := 1.2  # seconds per breath

var _tween: Tween


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	accessibility_name = "Loading"


func _ready() -> void:
	Ui.colors_changed.connect(queue_redraw)
	visibility_changed.connect(_animate)
	_animate()


func _exit_tree() -> void:
	if _tween:
		_tween.kill()


func _animate() -> void:
	if _tween:
		_tween.kill()
		_tween = null
	modulate.a = 1.0
	if not is_visible_in_tree() or Motion.reduce_motion:
		return
	_tween = create_tween().set_loops()
	_tween.tween_property(self, "modulate:a", 0.55, PULSE * 0.5).set_trans(Tween.TRANS_SINE)
	_tween.tween_property(self, "modulate:a", 1.0, PULSE * 0.5).set_trans(Tween.TRANS_SINE)


func is_animating() -> bool:
	return _tween != null and _tween.is_running()


func _draw() -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = Ui.color(&"border")
	box.set_corner_radius_all(roundi(Ui.dp(radius_dp)))
	draw_style_box(box, Rect2(Vector2.ZERO, size))
