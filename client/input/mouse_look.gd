class_name MouseLook
extends Node
## Click-to-look on desktop (plan M6.13): a left click on the world (one no
## Control took) captures the mouse, so moving it turns the camera; Esc,
## gamepad Start or leaving the window frees it. Holding the right button
## to look (InputActions.LOOK_DRAG) keeps working either way.
##
## MoveInput already reads mouse motion while the mouse is captured; this
## node only decides when it is. Esc while captured only frees the mouse
## (v0.2 M7.12); a second Esc opens the menu, like pointer lock in a
## browser.

## Settings > Controls > Click to look.
var enabled := true
## func() -> bool: whether a click may capture now (main: in a loaded space,
## with no menu, sheet or error page up).
var gate: Callable = func() -> bool: return true
## Tests: whether captured, without a real window to capture in.
var captured := false
## func(position: Vector2) -> bool: a click on the world went to something
## in it (a space's button, v0.2 M10.12) instead of capturing the mouse.
var click_world: Callable
## func() -> bool: a click with the mouse captured (the centre dot) went
## to something in the world.
var click_aimed: Callable


## Settings > Controls > Click to look.
func bind_settings() -> void:
	Settings.on(self, UserSettings.CLICK_TO_LOOK, func(v: Variant) -> void: enabled = bool(v))

func capture() -> void:
	if not enabled or not gate.call():
		return
	captured = true
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func release() -> void:
	if not captured:
		return
	captured = false
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and not captured \
			and mb.device != InputEvent.DEVICE_ID_EMULATION:  # not a touch
		if click_world.is_valid() and click_world.call(mb.position):
			get_viewport().set_input_as_handled()
			return
		capture()
		if captured:
			get_viewport().set_input_as_handled()
	elif mb and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and captured:
		if click_aimed.is_valid() and click_aimed.call():
			get_viewport().set_input_as_handled()
	elif captured and event.is_action_pressed(InputActions.MENU):
		release()
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		release()
