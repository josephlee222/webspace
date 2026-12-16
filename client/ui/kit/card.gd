class_name Card
extends PanelContainer
## A rounded surface that can be tapped (plan M6.18): start page cards,
## settings groups. Emits `pressed` on a tap or click and `long_pressed` on
## a 500 ms hold or a right click (rename or remove, plan M6.10). A drag
## that moves more than 10 dp is a scroll, not a tap.

signal pressed
signal long_pressed

const HOLD_TIME := 0.5
const SLOP_DP := 10.0

## Taps do nothing when false (a plain surface).
@export var clickable := true

var _down_at := Vector2.ZERO
var _down := false
var _held := false
var _hold: SceneTreeTimer


func _init() -> void:
	theme_type_variation = &"Card"
	mouse_filter = Control.MOUSE_FILTER_PASS


func _gui_input(event: InputEvent) -> void:
	if not clickable:
		return
	var mb := event as InputEventMouseButton
	if mb:
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			long_pressed.emit()
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_press(mb.pressed, mb.position)
		return
	var st := event as InputEventScreenTouch
	if st:
		_press(st.pressed, st.position)
		return
	var motion := event as InputEventMouseMotion
	if motion and _down and motion.position.distance_to(_down_at) > Ui.dp(SLOP_DP):
		_cancel()
	var drag := event as InputEventScreenDrag
	if drag and _down and drag.position.distance_to(_down_at) > Ui.dp(SLOP_DP):
		_cancel()


func _press(down: bool, at: Vector2) -> void:
	if down:
		_down = true
		_held = false
		_down_at = at
		Motion.press(self)
		Haptics.tap()
		_hold = get_tree().create_timer(HOLD_TIME)
		_hold.timeout.connect(func() -> void:
			if _down:
				_held = true
				_down = false
				Haptics.long_press()
				long_pressed.emit())
	elif _down:
		_down = false
		if not _held:
			pressed.emit()


func _cancel() -> void:
	_down = false
