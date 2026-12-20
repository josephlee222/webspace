class_name CameraRig
extends Node3D
## Third-person camera on a spring arm (spec: Camera).
##
## The rig sits at head height on the avatar and does not rotate with it:
## `yaw` turns the rig, `pitch` tilts the arm. The spring arm pulls the camera
## in when walls get between it and the avatar. Distance runs from
## min_distance to max_distance in zoom steps (wheel, pinch, shoulders).
##
## Orbit mode (0.4.0 M20.21, the build view): orbit(centre, radius) turns
## the camera around a point instead, framing a ball of `radius` metres,
## with no wall pull; pan() slides the point within the ball and
## follow_avatar() comes back, to the yaw, pitch and distance it left.
## Both moves ease over TRANSITION_S. A camera with another target (the
## creator's fly camera) adds a Mode and overrides target_position().

@export var head_height := 1.6
@export var distance := 3.5
@export var min_distance := 1.0
@export var max_distance := 8.0
## Fraction of the current distance one zoom step moves.
@export var zoom_step := 0.15
@export var min_pitch_degrees := -80.0
@export var max_pitch_degrees := 60.0
@export var input: MoveInput
## Turn speed of the follow swing at full walk speed, radians per second.
@export var follow_speed := 1.2
## Seconds after the last look input before the camera follows again.
@export var follow_pause_sec := 1.5
## Widest angle between the camera and the walking direction that still
## swings; walking back towards the camera never spins it round.
@export var follow_max_degrees := 100.0

## Swing slowly behind the avatar while it walks and nobody is looking
## around (touch stick and gamepad, setting "Camera follows"; review U2).
var follow := false

## Radians. 0 looks towards -Z; positive turns left (Godot rotation.y).
var yaw := 0.0
## Radians. Negative looks down.
var pitch := deg_to_rad(-15.0)

enum Mode { FOLLOW, ORBIT }

## Seconds the camera takes to move between the avatar and an orbit.
const TRANSITION_S := 0.35
## Orbit: the framed ball fills this share of the view's height.
const ORBIT_FILL := 0.8
## Orbit: zoom from this share of the framing distance to this many times it.
const ORBIT_NEAR := 0.35
const ORBIT_FAR := 2.5
## Orbit: tilt limits, degrees (always looking a little down at the build).
const ORBIT_MIN_PITCH := -85.0
const ORBIT_MAX_PITCH := -5.0

var mode := Mode.FOLLOW
## Orbit: the point the camera turns around, the centre it was given and
## the ball's radius (pan keeps the point inside it).
var focus := Vector3.ZERO
var orbit_centre := Vector3.ZERO
var orbit_radius := 1.0

var arm: SpringArm3D
var camera: Camera3D
var _look_quiet := 0.0  # seconds since the last look input
var _saved := {}  # yaw, pitch, distance when the orbit started
var _from := Vector3.ZERO  # where the last move between targets started
var _blend := 1.0  # 0..1 along that move


func _ready() -> void:
	top_level = true  # follow position only, never the avatar's rotation
	# The rig moves every rendered frame to the avatar's interpolated
	# position, so it needs no interpolation of its own (Android review P2).
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	arm = SpringArm3D.new()
	arm.name = "SpringArm"
	var probe := SphereShape3D.new()
	probe.radius = 0.2  # keep the near plane out of walls
	arm.shape = probe
	arm.margin = 0.05
	arm.collision_mask = PhysicsLayers.CAMERA_MASK  # portal planes, not edge walls
	add_child(arm)
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.near = 0.05
	camera.far = 2000.0
	arm.add_child(camera)
	camera.current = true
	_apply()


## The spring arm ignores the avatar's own body.
func exclude(body: CollisionObject3D) -> void:
	if arm == null:
		await ready
	arm.add_excluded_object(body.get_rid())


func _process(delta: float) -> void:
	if input:
		var look := input.consume_look()
		_look_quiet = 0.0 if look != Vector2.ZERO else _look_quiet + delta
		turn(look)
		var z := input.consume_zoom()
		if z != 0.0:
			zoom(z)
	var parent := get_parent() as Node3D
	if mode == Mode.FOLLOW and follow and _look_quiet >= follow_pause_sec and parent is CharacterBody3D:
		yaw = follow_yaw(yaw, (parent as CharacterBody3D).velocity, delta)
	var target := target_position()
	if _blend < 1.0:
		_blend = minf(1.0, _blend + delta / TRANSITION_S) if not Motion.reduce_motion else 1.0
		target = _from.lerp(target, ease(_blend, -2.0))
	global_position = target
	_apply()


## Turns by `radians` (x = yaw, y = pitch), within this mode's tilt limits.
func turn(radians: Vector2) -> void:
	yaw -= radians.x
	var lo := ORBIT_MIN_PITCH if mode == Mode.ORBIT else min_pitch_degrees
	var hi := ORBIT_MAX_PITCH if mode == Mode.ORBIT else max_pitch_degrees
	pitch = clampf(pitch - radians.y, deg_to_rad(lo), deg_to_rad(hi))


## Zooms `steps` (+ = closer) within this mode's distances.
func zoom(steps: float) -> void:
	distance = clampf(distance * pow(1.0 - zoom_step, steps), min_distance, max_distance)


## Where the rig stands now: at the avatar's head, or the orbit's point.
func target_position() -> Vector3:
	if mode == Mode.ORBIT:
		return focus
	var parent := get_parent() as Node3D
	if parent == null:
		return global_position
	# Between physics ticks: smooth at 90/120 Hz and at 30 fps when hot.
	var at := parent.global_position
	if parent.is_physics_interpolated_and_enabled():
		at = parent.get_global_transform_interpolated().origin
	return at + Vector3.UP * head_height


## Turns around `centre`, framing a ball of `radius` metres (a canvas's
## half diagonal), from the side the camera looks from now. Walls no longer
## pull the camera in: the build is what it looks at.
func orbit(centre: Vector3, radius: float) -> void:
	if mode != Mode.ORBIT:
		_saved = {yaw = yaw, pitch = pitch, distance = distance, low = min_distance, high = max_distance}
	_start_move()
	mode = Mode.ORBIT
	orbit_centre = centre
	orbit_radius = maxf(radius, 0.1)
	focus = centre
	var frame := frame_distance(orbit_radius)
	min_distance = frame * ORBIT_NEAR
	max_distance = frame * ORBIT_FAR
	distance = frame
	pitch = clampf(pitch, deg_to_rad(ORBIT_MIN_PITCH), deg_to_rad(-25.0))
	if arm:
		arm.collision_mask = 0


## Back behind the avatar, as it was before the orbit.
func follow_avatar() -> void:
	if mode == Mode.FOLLOW:
		return
	_start_move()
	mode = Mode.FOLLOW
	yaw = _saved.get("yaw", yaw)
	pitch = _saved.get("pitch", pitch)
	distance = _saved.get("distance", 3.5)
	min_distance = _saved.get("low", 1.0)
	max_distance = _saved.get("high", 8.0)
	if arm:
		arm.collision_mask = PhysicsLayers.CAMERA_MASK


## Orbit: slides the point it turns around by `metres` across the view
## (x right, y up), kept inside the framed ball.
func pan(metres: Vector2) -> void:
	if mode != Mode.ORBIT:
		return
	var basis := Basis.from_euler(Vector3(pitch, yaw, 0.0))
	var moved := focus + basis.x * metres.x + basis.y * metres.y
	focus = orbit_centre + (moved - orbit_centre).limit_length(orbit_radius)


## How far back the camera must be for a ball of `radius` to fill
## ORBIT_FILL of the view's height.
func frame_distance(radius: float) -> float:
	var fov := deg_to_rad(camera.fov if camera else 75.0)
	return radius / (sin(fov * 0.5) * ORBIT_FILL)


func _start_move() -> void:
	_from = global_position
	_blend = 0.0 if is_inside_tree() else 1.0


## The rig's yaw after one frame of following `velocity` (the avatar's
## motion): turns towards the walking direction, faster the faster it walks.
func follow_yaw(from: float, velocity: Vector3, delta: float) -> float:
	var flat := Vector2(velocity.x, velocity.z)
	var speed := flat.length()
	if speed < 0.5:
		return from
	var heading := atan2(-flat.x, -flat.y)
	if absf(angle_difference(from, heading)) > deg_to_rad(follow_max_degrees):
		return from
	return rotate_toward(from, heading, follow_speed * minf(speed / 4.0, 1.5) * delta)


func _apply() -> void:
	rotation = Vector3(0, yaw, 0)
	if arm:
		arm.rotation = Vector3(pitch, 0, 0)
		arm.spring_length = distance
