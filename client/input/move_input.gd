class_name MoveInput
extends Node
## Merges keyboard, mouse, gamepad and touch into one command per frame.
##
## The avatar reads this node and never looks at devices itself, so a new
## input source (VR, accessibility switch, network replay) only has to feed
## MoveInput. Touch controls feed it through set_touch_move(), add_look(),
## add_zoom() and request_jump().

## Mouse look, radians per pixel.
@export var mouse_sensitivity := 0.003
## Right stick look speed at full deflection, radians per second.
@export var stick_look_speed := 3.0
## Analog sticks run when pushed past this fraction (spec: 80%).
@export var run_threshold := 0.8
## A jump press is remembered this long, so a press just before landing counts.
@export var jump_buffer_sec := 0.15

## Settings > Look speed: multiplies every look source (mouse, stick, touch).
var look_scale := 1.0
## Settings > Invert look: up looks down.
var invert_y := false

## True while the person types in the shell (address bar): movement, run
## and jump read as idle so keys do not walk the avatar. Turning it on also
## drops the touch stick (review B1), and TouchControls lets go of its
## fingers (suspended_changed).
var suspended := false:
	set(v):
		if v == suspended:
			return
		suspended = v
		if v:
			release_touch()
		suspended_changed.emit(v)

signal suspended_changed(on: bool)

var _touch_move := Vector2.ZERO
var _look := Vector2.ZERO  # x = yaw (right +), y = pitch (down +), radians
var _zoom := 0.0  # steps; + = closer
var _run_toggled := false
var _jump_until_msec := 0


## Settings > Controls: look speed and invert look.
func bind_settings() -> void:
	Settings.on(self, UserSettings.LOOK_SPEED, func(v: Variant) -> void: look_scale = float(v))
	Settings.on(self, UserSettings.INVERT_LOOK, func(v: Variant) -> void: invert_y = bool(v))


func _ready() -> void:
	InputActions.ensure_registered()


## Movement on the ground plane: x = right, y = back (Godot's -Z is forward),
## length at most 1.
func get_move() -> Vector2:
	if suspended:
		return Vector2.ZERO
	var v := Input.get_vector(
		InputActions.MOVE_LEFT, InputActions.MOVE_RIGHT, InputActions.MOVE_FORWARD, InputActions.MOVE_BACK
	)
	return (v + _touch_move).limit_length(1.0)


## True while running: Shift held, run toggled (stick click), or an analog
## stick pushed past run_threshold. Keys alone walk.
func is_running() -> bool:
	if suspended:
		return false
	if Input.is_action_pressed(InputActions.RUN) or _run_toggled:
		return true
	return _analog_magnitude() > run_threshold


## Look change since the last call, in radians (x = yaw, y = pitch).
func consume_look() -> Vector2:
	var v := _look * look_scale
	_look = Vector2.ZERO
	if invert_y:
		v.y = -v.y
	return v


## Zoom steps since the last call (+ = closer).
func consume_zoom() -> float:
	var z := _zoom
	_zoom = 0.0
	return z


## True once per jump press, within the jump buffer; never while
## suspended (a gamepad A while typing, or placing a block in the build view).
func consume_jump() -> bool:
	if suspended:
		_jump_until_msec = 0
		return false
	if Time.get_ticks_msec() <= _jump_until_msec:
		_jump_until_msec = 0
		return true
	return false


## Forgets touch movement (the stick finger is gone or no longer counts).
func release_touch() -> void:
	_touch_move = Vector2.ZERO
	_run_toggled = false


func set_touch_move(v: Vector2) -> void:
	_touch_move = v.limit_length(1.0)


func add_look(radians: Vector2) -> void:
	_look += radians


func add_zoom(steps: float) -> void:
	_zoom += steps


func request_jump() -> void:
	_jump_until_msec = Time.get_ticks_msec() + int(jump_buffer_sec * 1000.0)


func _process(delta: float) -> void:
	var stick := Input.get_vector(
		InputActions.LOOK_LEFT, InputActions.LOOK_RIGHT, InputActions.LOOK_UP, InputActions.LOOK_DOWN
	)
	if stick != Vector2.ZERO:
		_look += stick * stick_look_speed * delta
	if _run_toggled and get_move() == Vector2.ZERO:
		_run_toggled = false  # toggle ends when the player stops, as in most games


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var looking := (
			Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or Input.is_action_pressed(InputActions.LOOK_DRAG)
		)
		if looking:
			_look += event.screen_relative * mouse_sensitivity
		return
	if event.is_action_pressed(InputActions.JUMP):
		request_jump()
	elif event.is_action_pressed(InputActions.RUN_TOGGLE):
		_run_toggled = not _run_toggled
	elif event.is_action_pressed(InputActions.ZOOM_IN):
		add_zoom(1.0)
	elif event.is_action_pressed(InputActions.ZOOM_OUT):
		add_zoom(-1.0)


func _analog_magnitude() -> float:
	var m := _touch_move.length()
	for pad in Input.get_connected_joypads():
		var v := Vector2(Input.get_joy_axis(pad, JOY_AXIS_LEFT_X), Input.get_joy_axis(pad, JOY_AXIS_LEFT_Y))
		m = maxf(m, v.length())
	return m
