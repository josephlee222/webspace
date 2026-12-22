class_name CreatorKeys
extends RefCounted
## The editor's keys and pad buttons (0.4.0 M23.10, Settings > Controls >
## Creating), kept out of CreatorScreen so the rules are testable: one
## event in, one model call out. The moving keys fly the camera
## (fly_input, each frame).

## Seconds of a held grid key before it repeats.
const PLANE_REPEAT_S := 0.18


## Handles a key or button event at pointer `at`; true when it was ours.
static func handle(event: InputEvent, m: CreatorModel, at: Vector2) -> bool:
	if event.is_action_pressed(InputActions.CREATE_UNDO, false, true):  # exact: Ctrl+Shift+Z is not undo
		m.tools.undo()
	elif event.is_action_pressed(InputActions.CREATE_REDO, false, true):
		m.tools.redo()
	elif event.is_action_pressed(InputActions.CREATE_CONFIRM) and m.tools.has_pending_box():
		m.tools.commit_box()
	elif event.is_action_pressed(InputActions.CREATE_PLACE):
		m.tools.tap(at)
	elif event.is_action_pressed(InputActions.CREATE_PICK):
		m.tools.pick_at(at)
	elif event.is_action_pressed(InputActions.CREATE_ERASER):
		m.tools.toggle_erase()
	elif event.is_action_pressed(InputActions.CREATE_MIRROR):
		m.tools.cycle_mirror()
	elif event.is_action_pressed(InputActions.CREATE_PLANE_UP, true):
		m.tools.step_plane(1)
	elif event.is_action_pressed(InputActions.CREATE_PLANE_DOWN, true):
		m.tools.step_plane(-1)
	elif event.is_action_pressed(InputActions.CREATE_FRAME):
		m.frame_all()
	elif event.is_action_pressed(InputActions.CREATE_COLOUR_NEXT, true):
		step_colour(m, 1)
	elif event.is_action_pressed(InputActions.CREATE_COLOUR_PREV, true):
		step_colour(m, -1)
	elif event.is_action_pressed(InputActions.CREATE_COPY, false, true):
		m.tools.copy_selection()
	elif event.is_action_pressed(InputActions.CREATE_PASTE, false, true):
		m.tools.paste(at)
	elif event.is_action_pressed(InputActions.CREATE_DELETE):
		m.tools.delete_thing()
	elif event.is_action_pressed(InputActions.CREATE_TURN):
		m.tools.turn_thing()
	elif _is_erase_button(event):
		m.tools.erase_at(at)
	else:
		return number_key(event, m)
	return true


## The pad's erase button (the mouse's right button is the screen's).
static func _is_erase_button(event: InputEvent) -> bool:
	return event is InputEventJoypadButton and event.is_action_pressed(InputActions.CREATE_ERASE)


## 1 to 9 and 0 pick the first ten colours.
static func number_key(event: InputEvent, m: CreatorModel) -> bool:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or k.ctrl_pressed or k.alt_pressed or k.meta_pressed:
		return false
	var code := k.physical_keycode
	if code < KEY_0 or code > KEY_9:
		return false
	m.layers.set_colour(10 if code == KEY_0 else code - KEY_0)
	return true


static func step_colour(m: CreatorModel, by: int) -> void:
	var n := m.layers.palette().size()
	if n > 0:
		m.layers.set_colour(posmod(m.layers.colour() - 1 + by, n) + 1)


## The fly direction the moving keys and the left stick hold now (x right,
## y up, z forward).
static func fly_input() -> Vector3:
	var flat := Input.get_vector(InputActions.MOVE_LEFT, InputActions.MOVE_RIGHT, InputActions.MOVE_BACK,
		InputActions.MOVE_FORWARD)
	var up := Input.get_action_strength(InputActions.CREATE_FLY_UP) - Input.get_action_strength(InputActions.CREATE_FLY_DOWN)
	return Vector3(flat.x, up, flat.y)


## The right stick turns the camera (radians a second per unit).
static func look_input() -> Vector2:
	return Input.get_vector(InputActions.LOOK_LEFT, InputActions.LOOK_RIGHT, InputActions.LOOK_UP,
		InputActions.LOOK_DOWN)
