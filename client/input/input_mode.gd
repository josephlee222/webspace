extends Node
## Autoload `InputMode`: which kind of input the person used last (Android
## review U3). The HUD hides the touch stick and jump button after keyboard
## or gamepad input (Bluetooth pads, Samsung DeX, Chromebooks) and shows
## them again on the next touch; the camera follows the avatar only with
## touch or a gamepad.
##
## Events are read from the window's `window_input` signal, before any node
## can mark them handled, so a touch that the stick takes still counts.

enum Kind { TOUCH, MOUSE, KEYS, PAD }

signal changed(kind: Kind)

## Gamepad sticks must move this far to count (drift stays below it).
const PAD_DEADZONE := 0.5
## Mouse moves shorter than this, in pixels, don't count (a bumped desk).
const MOUSE_MIN_PX := 4.0

var current := Kind.TOUCH
## A keyboard or gamepad has been used since the app started (a phone with
## neither need not list their bindings).
var keys_or_pad_seen := false


func _ready() -> void:
	current = Kind.TOUCH if DisplayServer.is_touchscreen_available() else Kind.MOUSE
	get_window().window_input.connect(note)


## Touch controls belong on screen: the last input was a touch.
func wants_touch_controls() -> bool:
	return current == Kind.TOUCH


## Sorts one event into a Kind and announces a change. Public so tests can
## feed events.
func note(event: InputEvent) -> void:
	var kind := _kind_of(event)
	if kind in [Kind.KEYS, Kind.PAD]:
		keys_or_pad_seen = true
	if kind < 0 or kind == current:
		return
	current = kind as Kind
	changed.emit(current)


func _kind_of(event: InputEvent) -> int:
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		return Kind.TOUCH
	if event is InputEventJoypadButton:
		return Kind.PAD if event.pressed else -1
	if event is InputEventJoypadMotion:
		return Kind.PAD if absf(event.axis_value) >= PAD_DEADZONE else -1
	if event is InputEventKey:
		# The on-screen keyboard types keys too; text going into a field is
		# not a reason to hide the stick.
		if not event.pressed or _typing_in_field():
			return -1
		return Kind.KEYS
	if event is InputEventMouse:
		if event.device == InputEvent.DEVICE_ID_EMULATION:
			return -1  # a mouse event made from a touch
		if event is InputEventMouseButton:
			return Kind.MOUSE if event.pressed else -1
		if event is InputEventMouseMotion:
			return Kind.MOUSE if event.relative.length() >= MOUSE_MIN_PX else -1
	return -1


func _typing_in_field() -> bool:
	var focus := get_viewport().gui_get_focus_owner()
	return focus is LineEdit or focus is TextEdit or Platform.keyboard_height() > 0
