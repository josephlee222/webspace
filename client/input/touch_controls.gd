class_name TouchControls
extends Control
## On-screen controls for phones and tablets (spec: Controls, Mobile).
##
## - Left half: a floating move stick. It appears where the finger lands.
## - Right half: drag to look; two fingers pinch to zoom.
## - Jump is a RoundButton in the HUD's thumb cluster (HudLayout), which
##   takes any finger, so jumping works while the stick is held.
##
## Every finger is tracked by its index, so moving, looking and jumping work
## at the same time. A finger that lands on a button or panel (any visible
## Control that stops mouse input, such as the address bar or the chat
## button) is left to that control. The node feeds a MoveInput; it holds no game logic.
## It hides itself on devices without a touchscreen unless `always_show`.

@export var move_input: MoveInput
## Stick radius in pixels at 1x UI scale; full deflection at this distance.
@export var stick_radius := 90.0
## Look speed for drags, radians per pixel.
@export var look_sensitivity := 0.005
## Pinch distance change, in pixels, that counts as one zoom step.
@export var pinch_step_px := 60.0
@export var always_show := false

## The stick was used for the first time (the HUD hides its hint).
signal stick_used

const _NO_FINGER := -1

var _stick_finger := _NO_FINGER
var _stick_origin := Vector2.ZERO
var _stick_pos := Vector2.ZERO
var _look_fingers := {}  # index -> last position
var _pinch_dist := 0.0
var _stick_used := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE  # never steal mouse clicks on desktop
	visible = always_show or has_touch()


## A touchscreen is present (phones, tablets, touch laptops).
static func has_touch() -> bool:
	return DisplayServer.is_touchscreen_available()


## Current stick vector (x right, y down/back), length at most 1.
func stick_vector() -> Vector2:
	if _stick_finger == _NO_FINGER:
		return Vector2.ZERO
	return ((_stick_pos - _stick_origin) / stick_radius).limit_length(1.0)


func _input(event: InputEvent) -> void:
	if visible and handle_touch(event):
		get_viewport().set_input_as_handled()


## Handles one touch event. Public so tests can drive it. Returns true if used.
func handle_touch(event: InputEvent) -> bool:
	if event is InputEventScreenTouch:
		return _on_touch(event)
	if event is InputEventScreenDrag:
		return _on_drag(event)
	return false


func _on_touch(e: InputEventScreenTouch) -> bool:
	if e.pressed:
		if _gui_at(e.position):
			return false  # a button or panel under the finger gets it
		if e.position.x < size.x * 0.5 and _stick_finger == _NO_FINGER:
			_stick_finger = e.index
			_stick_origin = e.position
			_stick_pos = e.position
			_push_move()
			if not _stick_used:
				_stick_used = true
				stick_used.emit()
		else:
			_look_fingers[e.index] = e.position
			_pinch_dist = _current_pinch()
		queue_redraw()
		return true
	# released
	if e.index == _stick_finger:
		_stick_finger = _NO_FINGER
		_push_move()
		queue_redraw()
		return true
	if _look_fingers.erase(e.index):
		_pinch_dist = _current_pinch()
		return true
	return false


func _on_drag(e: InputEventScreenDrag) -> bool:
	if e.index == _stick_finger:
		_stick_pos = e.position
		# Drag the origin along when the finger goes past the rim, so the
		# stick never "sticks" at the edge.
		var off := _stick_pos - _stick_origin
		if off.length() > stick_radius:
			_stick_origin = _stick_pos - off.normalized() * stick_radius
		_push_move()
		queue_redraw()
		return true
	if not _look_fingers.has(e.index):
		return false
	var prev: Vector2 = _look_fingers[e.index]
	_look_fingers[e.index] = e.position
	if _look_fingers.size() >= 2:
		var d := _current_pinch()
		if _pinch_dist > 0.0 and move_input:
			var steps := (d - _pinch_dist) / pinch_step_px
			if absf(steps) >= 1.0:
				move_input.add_zoom(steps)
				_pinch_dist = d
		else:
			_pinch_dist = d
	elif move_input:
		move_input.add_look((e.position - prev) * look_sensitivity)
	return true


## True when a visible Control that takes taps covers `pos`. Godot feeds
## touches to this node before the GUI sees the emulated mouse click, so
## without this check the stick would swallow taps on buttons. Runs only
## when a finger goes down.
func _gui_at(pos: Vector2) -> bool:
	# Look in our UI layer (the HUD), or our parent when not under one.
	var scope: Node = get_parent()
	var up: Node = scope
	while up:
		if up is CanvasLayer:
			scope = up
			break
		up = up.get_parent()
	for node in scope.find_children("*", "Control", true, false):
		var c := node as Control
		if c == self or c.is_ancestor_of(self) or c.mouse_filter != Control.MOUSE_FILTER_STOP or not c.is_visible_in_tree():
			continue
		if c.get_global_rect().has_point(pos):
			return true
	return false


func _current_pinch() -> float:
	if _look_fingers.size() < 2:
		return 0.0
	var pts: Array = _look_fingers.values()
	return (pts[0] as Vector2).distance_to(pts[1])


func _push_move() -> void:
	if move_input:
		move_input.set_touch_move(stick_vector())


func _draw() -> void:
	if _stick_finger == _NO_FINGER:
		return
	draw_circle(_stick_origin, stick_radius, Color(1, 1, 1, 0.15))
	draw_arc(_stick_origin, stick_radius, 0, TAU, 48, Color(1, 1, 1, 0.5), 2.0, true)
	draw_circle(_stick_origin + stick_vector() * stick_radius, stick_radius * 0.4, Color(1, 1, 1, 0.6))
