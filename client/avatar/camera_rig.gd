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

## Radians. 0 looks towards -Z; positive turns left (Godot rotation.y).
var yaw := 0.0
## Radians. Negative looks down.
var pitch := deg_to_rad(-15.0)

var arm: SpringArm3D
var camera: Camera3D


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


func _process(_delta: float) -> void:
	if input:
		var look := input.consume_look()
		yaw -= look.x
		pitch = clampf(pitch - look.y, deg_to_rad(min_pitch_degrees), deg_to_rad(max_pitch_degrees))
		var z := input.consume_zoom()
		if z != 0.0:
			distance = clampf(distance * pow(1.0 - zoom_step, z), min_distance, max_distance)
	var parent := get_parent() as Node3D
	if parent:
		# Between physics ticks: smooth at 90/120 Hz and at 30 fps when hot.
		var at := parent.global_position
		if parent.is_physics_interpolated_and_enabled():
			at = parent.get_global_transform_interpolated().origin
		global_position = at + Vector3.UP * head_height
	_apply()


func _apply() -> void:
	rotation = Vector3(0, yaw, 0)
	if arm:
		arm.rotation = Vector3(pitch, 0, 0)
		arm.spring_length = distance
