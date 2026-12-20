class_name InputActions
extends RefCounted
## Action names and default bindings (spec: Avatar, controls and navigation).
##
## Everything reads input through these InputMap actions, so remapping is a
## settings screen, not code. Defaults are registered at startup; an action
## that already exists (from project.godot or saved user remaps) is left as is.

const MOVE_FORWARD := &"move_forward"
const MOVE_BACK := &"move_back"
const MOVE_LEFT := &"move_left"
const MOVE_RIGHT := &"move_right"
const LOOK_LEFT := &"look_left"
const LOOK_RIGHT := &"look_right"
const LOOK_UP := &"look_up"
const LOOK_DOWN := &"look_down"
## Hold to run (Shift).
const RUN := &"run"
## Toggle running (left stick click).
const RUN_TOGGLE := &"run_toggle"
const JUMP := &"jump"
## Hold to look with the mouse (right button), when the mouse is not captured.
const LOOK_DRAG := &"look_drag"
const ZOOM_IN := &"camera_zoom_in"
const ZOOM_OUT := &"camera_zoom_out"
const TOGGLE_DEBUG := &"toggle_debug_overlay"
const CHAT := &"chat"
const FOCUS_ADDRESS := &"focus_address_bar"
const NAV_BACK := &"nav_back"
const NAV_FORWARD := &"nav_forward"
const MENU := &"menu"
## Press the interactable in reach (v0.2 M10.12).
const INTERACT := &"interact"
## Emotes (v0.3 M13.20): a tap waves, holding opens the emote wheel.
const EMOTE := &"emote"

## Building on a canvas (0.4.0 M20.24, the build view): Settings >
## Controls > Building. The build view also turns with the moving keys,
## zooms with the zoom actions and moves its cursor with the left stick.
const BUILD_PLACE := &"build_place"
const BUILD_ERASE := &"build_erase"
const BUILD_PICK := &"build_pick"
const BUILD_MIRROR := &"build_mirror"
const BUILD_UNDO := &"build_undo"
const BUILD_REDO := &"build_redo"
const BUILD_COLOUR_NEXT := &"build_colour_next"
const BUILD_COLOUR_PREV := &"build_colour_prev"

## The space editor (0.4.0 M23.10): Settings > Controls > Creating. The
## editor also flies with the moving keys (and the left stick) and turns
## with the right stick.
const CREATE_PLACE := &"create_place"
const CREATE_ERASE := &"create_erase"
const CREATE_PICK := &"create_pick"
const CREATE_ERASER := &"create_eraser"
const CREATE_MIRROR := &"create_mirror"
const CREATE_UNDO := &"create_undo"
const CREATE_REDO := &"create_redo"
const CREATE_CONFIRM := &"create_confirm"
const CREATE_FLY_UP := &"create_fly_up"
const CREATE_FLY_DOWN := &"create_fly_down"
const CREATE_PLANE_UP := &"create_plane_up"
const CREATE_PLANE_DOWN := &"create_plane_down"
const CREATE_FRAME := &"create_frame"
const CREATE_COLOUR_NEXT := &"create_colour_next"
const CREATE_COLOUR_PREV := &"create_colour_prev"
## Select, Pieces and Stamps (0.4.0 M23-C).
const CREATE_COPY := &"create_copy"
const CREATE_PASTE := &"create_paste"
const CREATE_DELETE := &"create_delete"
const CREATE_TURN := &"create_turn"

## Analog dead zone for sticks (fraction of full deflection).
const DEADZONE := 0.2


static func _key(code: Key, ctrl := false, alt := false, shift := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code  # layout-independent: WASD stays WASD on AZERTY
	e.command_or_control_autoremap = ctrl  # Cmd on macOS, Ctrl elsewhere
	e.alt_pressed = alt
	e.shift_pressed = shift
	return e


static func _mouse(button: MouseButton) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	return e


static func _pad_button(button: JoyButton) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	e.device = -1  # any pad
	return e


static func _pad_axis(axis: JoyAxis, sign_: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = sign_
	e.device = -1
	return e


## Default bindings: action -> [events]. Touch controls drive the same
## actions or feed MoveInput directly (see touch_controls.gd).
static func defaults() -> Dictionary:
	return {
		MOVE_FORWARD: [_key(KEY_W), _key(KEY_UP), _pad_axis(JOY_AXIS_LEFT_Y, -1.0)],
		MOVE_BACK: [_key(KEY_S), _key(KEY_DOWN), _pad_axis(JOY_AXIS_LEFT_Y, 1.0)],
		MOVE_LEFT: [_key(KEY_A), _key(KEY_LEFT), _pad_axis(JOY_AXIS_LEFT_X, -1.0)],
		MOVE_RIGHT: [_key(KEY_D), _key(KEY_RIGHT), _pad_axis(JOY_AXIS_LEFT_X, 1.0)],
		LOOK_LEFT: [_pad_axis(JOY_AXIS_RIGHT_X, -1.0)],
		LOOK_RIGHT: [_pad_axis(JOY_AXIS_RIGHT_X, 1.0)],
		LOOK_UP: [_pad_axis(JOY_AXIS_RIGHT_Y, -1.0)],
		LOOK_DOWN: [_pad_axis(JOY_AXIS_RIGHT_Y, 1.0)],
		RUN: [_key(KEY_SHIFT)],
		RUN_TOGGLE: [_pad_button(JOY_BUTTON_LEFT_STICK)],
		JUMP: [_key(KEY_SPACE), _pad_button(JOY_BUTTON_A)],
		LOOK_DRAG: [_mouse(MOUSE_BUTTON_RIGHT)],
		ZOOM_IN: [_mouse(MOUSE_BUTTON_WHEEL_UP), _pad_button(JOY_BUTTON_RIGHT_SHOULDER)],
		ZOOM_OUT: [_mouse(MOUSE_BUTTON_WHEEL_DOWN), _pad_button(JOY_BUTTON_LEFT_SHOULDER)],
		TOGGLE_DEBUG: [_key(KEY_F3)],
		CHAT: [_key(KEY_ENTER)],
		FOCUS_ADDRESS: [_key(KEY_L, true)],
		NAV_BACK: [_key(KEY_LEFT, false, true)],
		NAV_FORWARD: [_key(KEY_RIGHT, false, true)],
		MENU: [_key(KEY_ESCAPE), _pad_button(JOY_BUTTON_START)],
		INTERACT: [_key(KEY_E), _pad_button(JOY_BUTTON_X)],
		EMOTE: [_key(KEY_G), _pad_button(JOY_BUTTON_DPAD_UP)],
		# Building: a click places and a right-click erases; these are the
		# keys and pad buttons beside them.
		BUILD_PLACE: [_pad_button(JOY_BUTTON_A)],
		BUILD_ERASE: [_mouse(MOUSE_BUTTON_RIGHT), _pad_button(JOY_BUTTON_B)],
		BUILD_PICK: [_key(KEY_I), _pad_button(JOY_BUTTON_X)],
		BUILD_MIRROR: [_key(KEY_M), _pad_button(JOY_BUTTON_Y)],
		BUILD_UNDO: [_key(KEY_Z, true), _pad_button(JOY_BUTTON_DPAD_DOWN)],
		BUILD_REDO: [_key(KEY_Y, true), _pad_button(JOY_BUTTON_DPAD_UP)],
		BUILD_COLOUR_NEXT: [_key(KEY_BRACKETRIGHT), _pad_button(JOY_BUTTON_DPAD_RIGHT)],
		BUILD_COLOUR_PREV: [_key(KEY_BRACKETLEFT), _pad_button(JOY_BUTTON_DPAD_LEFT)],
		# Creating: a click places, right-click erases, the moving keys fly.
		CREATE_PLACE: [_pad_button(JOY_BUTTON_A)],
		CREATE_ERASE: [_mouse(MOUSE_BUTTON_RIGHT), _pad_button(JOY_BUTTON_B)],
		CREATE_PICK: [_key(KEY_I), _pad_button(JOY_BUTTON_X)],
		CREATE_ERASER: [_key(KEY_X)],
		CREATE_MIRROR: [_key(KEY_M), _pad_button(JOY_BUTTON_Y)],
		CREATE_UNDO: [_key(KEY_Z, true), _pad_button(JOY_BUTTON_DPAD_DOWN)],
		CREATE_REDO: [_key(KEY_Y, true), _pad_button(JOY_BUTTON_DPAD_UP)],
		CREATE_CONFIRM: [_key(KEY_ENTER)],
		CREATE_FLY_UP: [_key(KEY_E), _pad_button(JOY_BUTTON_RIGHT_SHOULDER)],
		CREATE_FLY_DOWN: [_key(KEY_Q), _pad_button(JOY_BUTTON_LEFT_SHOULDER)],
		CREATE_PLANE_UP: [_key(KEY_PAGEUP), _pad_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)],
		CREATE_PLANE_DOWN: [_key(KEY_PAGEDOWN), _pad_axis(JOY_AXIS_TRIGGER_LEFT, 1.0)],
		CREATE_FRAME: [_key(KEY_F)],
		CREATE_COLOUR_NEXT: [_key(KEY_BRACKETRIGHT), _pad_button(JOY_BUTTON_DPAD_RIGHT)],
		CREATE_COLOUR_PREV: [_key(KEY_BRACKETLEFT), _pad_button(JOY_BUTTON_DPAD_LEFT)],
		CREATE_COPY: [_key(KEY_C, true)],
		CREATE_PASTE: [_key(KEY_V, true)],
		CREATE_DELETE: [_key(KEY_DELETE), _key(KEY_BACKSPACE)],
		CREATE_TURN: [_key(KEY_R)],
	}


## Adds every default action that is not in the InputMap yet. Safe to call
## more than once.
static func ensure_registered() -> void:
	var defs := defaults()
	for action: StringName in defs:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action, DEADZONE)
		for ev: InputEvent in defs[action]:
			InputMap.action_add_event(action, ev)
	ensure_ui_navigation()


## Gamepad A picks and B goes back in menus and pages (K3): Godot's ui_*
## actions have the D-pad and left stick but not these. Safe to call twice.
static func ensure_ui_navigation() -> void:
	for pair: Array in [[&"ui_accept", JOY_BUTTON_A], [&"ui_cancel", JOY_BUTTON_B]]:
		var action: StringName = pair[0]
		var has := InputMap.action_get_events(action).any(func(e: InputEvent) -> bool:
			return e is InputEventJoypadButton and (e as InputEventJoypadButton).button_index == pair[1])
		if not has:
			InputMap.action_add_event(action, _pad_button(pair[1]))
