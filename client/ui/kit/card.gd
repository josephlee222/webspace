class_name Card
extends PanelContainer
## A rounded surface that can be tapped (plan M6.18): start page cards,
## settings groups. Emits `pressed` on a tap or click and `long_pressed` on
## a 500 ms hold or a right click (rename or remove, plan M6.10). A drag
## that moves more than 10 dp is a scroll, not a tap. With keys or a
## gamepad it takes focus: Enter / A taps it, the Menu key or gamepad Y
## (or X) opens its long-press menu.

signal pressed
signal long_pressed

const HOLD_TIME := 0.5
const SLOP_DP := 10.0

## Taps do nothing when false (a plain surface).
@export var clickable := true:
	set(value):
		clickable = value
		focus_mode = Control.FOCUS_ALL if value else Control.FOCUS_NONE

var _down_at := Vector2.ZERO
var _down := false
var _held := false
var _hold: SceneTreeTimer


func _init() -> void:
	theme_type_variation = &"Card"
	mouse_filter = Control.MOUSE_FILTER_PASS
	focus_mode = Control.FOCUS_ALL
	FocusRing.attach(self)


func _gui_input(event: InputEvent) -> void:
	if not clickable:
		return
	if event is InputEventKey or event is InputEventJoypadButton:
		if event.is_action_pressed(&"ui_accept"):
			Motion.press(self)
			pressed.emit()
			accept_event()
		elif event.is_pressed() and _is_menu_key(event):
			long_pressed.emit()
			accept_event()
		return
	var mb := event as InputEventMouseButton
	if mb:
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			long_pressed.emit()
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.canceled:
				_cancel()
			else:
				_press(mb.pressed, mb.position)
		return
	var st := event as InputEventScreenTouch
	if st:
		if st.canceled:
			_cancel()  # the system took the finger (Android's back swipe): no tap
		else:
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


static func _is_menu_key(event: InputEvent) -> bool:
	var k := event as InputEventKey
	if k:
		return k.keycode == KEY_MENU or (k.keycode == KEY_F10 and k.shift_pressed)
	var j := event as InputEventJoypadButton
	return j != null and (j.button_index == JOY_BUTTON_Y or j.button_index == JOY_BUTTON_X)


## A tappable card drawn under Ui.MIN_TOUCH (the phone title pill) still
## takes taps over MIN_TOUCH.
func touch_pad() -> Vector2:
	return Ui.touch_pad(size) if clickable else Vector2.ZERO


func _has_point(point: Vector2) -> bool:
	var p := touch_pad()
	return Rect2(-p, size + 2.0 * p).has_point(point)
