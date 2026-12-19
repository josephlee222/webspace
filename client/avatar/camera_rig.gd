class_name CameraRig
extends Node3D
## Third-person camera on a spring arm (spec: Camera).
##
## The rig sits at head height on the avatar and does not rotate with it:
## `yaw` turns the rig, `pitch` tilts the arm. The spring arm pulls the camera
## in when walls get between it and the avatar. Distance runs from
## min_distance to max_distance in zoom steps (wheel, pinch, shoulders).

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

var arm: SpringArm3D
var camera: Camera3D
var _look_quiet := 0.0  # seconds since the last look input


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
		yaw -= look.x
		pitch = clampf(pitch - look.y, deg_to_rad(min_pitch_degrees), deg_to_rad(max_pitch_degrees))
		var z := input.consume_zoom()
		if z != 0.0:
			distance = clampf(distance * pow(1.0 - zoom_step, z), min_distance, max_distance)
	var parent := get_parent() as Node3D
	if follow and _look_quiet >= follow_pause_sec and parent is CharacterBody3D:
		yaw = follow_yaw(yaw, (parent as CharacterBody3D).velocity, delta)
	if parent:
		# Between physics ticks: smooth at 90/120 Hz and at 30 fps when hot.
		var at := parent.global_position
		if parent.is_physics_interpolated_and_enabled():
			at = parent.get_global_transform_interpolated().origin
		global_position = at + Vector3.UP * head_height
	_apply()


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
