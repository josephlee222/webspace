class_name AvatarController
extends CharacterBody3D
## The local player's body (spec: Avatar, controls and navigation).
##
## A 0.35 m x 1.75 m capsule that walks at 1.6 m/s, runs at 4.5 m/s, jumps
## 1 m, steps up 0.35 m and climbs slopes up to 45 degrees. Movement is
## relative to the camera's yaw. It reads commands from a MoveInput and
## publishes `state` for the animation tree (M1.6) and, later, PresenceSync.
##
## Collision shape, visual placeholder and camera rig are created in code
## when missing, so the avatar works as a bare node: AvatarController.new().

enum State { IDLE, WALK, RUN, JUMP, FALL, LAND }

signal state_changed(state: State)
## teleport() moved the avatar (spawn, portal, respawn): PresenceSync tells
## the server so the jump is not treated as speeding.
signal teleported(xf: Transform3D)

const RADIUS := 0.35
const HEIGHT := 1.75

@export var walk_speed := 1.6
@export var run_speed := 4.5
@export var jump_height := 1.0
@export var step_height := 0.35
@export_range(0, 89) var max_slope_degrees := 45.0
## Horizontal acceleration on the ground and in the air, m/s^2.
@export var ground_accel := 20.0
@export var air_accel := 4.0
## How fast the visual turns to face the movement direction, radians/s.
@export var turn_speed := 12.0
## How fast the visual catches up after a step-up pop, 1/s.
@export var step_smoothing := 12.0
@export var input: MoveInput
## Multiplies walking and running speed: SpaceWater slows a wading avatar.
var speed_scale := 1.0
## On a seat (0.4.0 M25.4, sit()): held still, no gravity or collisions,
## until a move or a jump stands it up.
var seated := false

var state: State = State.IDLE
var camera_rig: CameraRig
## The node that faces the movement direction (the avatar model goes here).
var visual: Node3D
## Animates the model; null while the placeholder capsule is shown.
var animator: AvatarAnimator

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.81)
var _land_timer := 0.0
var _visual_offset := Vector3.ZERO
var _stand_at := Vector3.ZERO


func _ready() -> void:
	collision_mask = PhysicsLayers.AVATAR_MASK  # edge walls stop avatars, not cameras
	floor_max_angle = deg_to_rad(max_slope_degrees)
	floor_snap_length = step_height + 0.05  # stay glued to the ground walking down stairs
	floor_block_on_wall = true
	floor_constant_speed = true
	if input == null:
		input = MoveInput.new()
		input.name = "MoveInput"
		add_child(input)
	if not _has_shape():
		var col := CollisionShape3D.new()
		var capsule := CapsuleShape3D.new()
		capsule.radius = RADIUS
		capsule.height = HEIGHT
		col.shape = capsule
		col.position.y = HEIGHT / 2.0  # origin at the feet
		add_child(col)
	visual = get_node_or_null("Visual")
	if visual == null:
		visual = Node3D.new()
		visual.name = "Visual"
		add_child(visual)
		visual.add_child(_placeholder_mesh())
	camera_rig = get_node_or_null("CameraRig")
	if camera_rig == null:
		camera_rig = CameraRig.new()
		camera_rig.name = "CameraRig"
		add_child(camera_rig)
	camera_rig.input = input
	camera_rig.exclude(self)


## Replaces the visual with an avatar model (see AvatarCatalog) and starts
## its animations. Returns an error if the model lacks the shared clips.
func set_model(scene: PackedScene) -> Error:
	if scene == null:
		return ERR_INVALID_PARAMETER
	var model := scene.instantiate() as Node3D
	if model == null:
		return ERR_INVALID_DATA
	for c in visual.get_children():
		c.queue_free()
	model.name = "Model"
	visual.add_child(model)
	var anim := AvatarAnimator.new()
	anim.name = "Animator"
	visual.add_child(anim)
	var err := anim.setup(model)
	if err != OK:
		anim.queue_free()
		return err
	animator = anim
	return OK


## Moves the avatar to `xf` (position and facing), stopping all motion.
func teleport(xf: Transform3D) -> void:
	seated = false
	global_position = xf.origin
	velocity = Vector3.ZERO
	var fwd := -xf.basis.z
	var yaw := atan2(-fwd.x, -fwd.z)
	if camera_rig:
		camera_rig.yaw = yaw
	if visual:
		visual.rotation.y = yaw
	_visual_offset = Vector3.ZERO
	reset_physics_interpolation()
	teleported.emit(xf)


## Sits on a seat (SpaceSeats.pose): the body moves to `at` (facing its
## -Z) and plays the sit gesture; moving or jumping stands it up at
## `stand_at`. Others see the sit as the avatar's anim code.
func sit(at: Transform3D, stand_at: Vector3) -> void:
	teleport(at)
	seated = true
	_stand_at = stand_at
	_set_state(State.IDLE)
	if animator:
		animator.play_gesture(&"sit")


## Gets up from a seat, in front of it (the camera keeps its turn).
func stand() -> void:
	if not seated:
		return
	seated = false
	global_position = _stand_at
	velocity = Vector3.ZERO
	reset_physics_interpolation()
	teleported.emit(Transform3D(visual.global_basis if visual else Basis(), _stand_at))
	if animator:
		animator.end_gesture()


## Gravity strength in m/s² (positive pulls down). Spaces set it from the
## manifest's environment.gravity.
func set_gravity(strength: float) -> void:
	_gravity = maxf(strength, 0.0)


## Jump take-off speed for `jump_height` under the current gravity.
func jump_velocity() -> float:
	return sqrt(2.0 * _gravity * jump_height)


func _physics_process(delta: float) -> void:
	if seated:
		if input.get_move().length_squared() > 0.01 or input.consume_jump():
			stand()
		else:
			velocity = Vector3.ZERO
			return
	var move := input.get_move()
	var running := input.is_running()
	var yaw := camera_rig.yaw if camera_rig else 0.0
	var dir := Vector3(move.x, 0, move.y).rotated(Vector3.UP, yaw)
	# Keys give full walk speed; an analog stick walks slower when barely
	# pushed. Running (Shift, toggle or stick past 80%) is always full speed.
	var speed := (run_speed if running else walk_speed * move.length()) * speed_scale
	var target := dir.normalized() * speed if dir.length_squared() > 0.0001 else Vector3.ZERO

	var on_floor := is_on_floor()
	var accel := ground_accel if on_floor else air_accel
	var horiz := Vector3(velocity.x, 0, velocity.z).move_toward(target, accel * delta)
	velocity.x = horiz.x
	velocity.z = horiz.z

	if on_floor:
		if input.consume_jump():
			velocity.y = jump_velocity()
			on_floor = false
	else:
		velocity.y -= _gravity * delta

	if on_floor and horiz.length_squared() > 0.0001 and _try_step_up(horiz * delta):
		# Already moved this frame by the step; let move_and_slide only
		# update floor contact, then restore the horizontal velocity.
		velocity = Vector3(0, minf(velocity.y, 0.0), 0)
		move_and_slide()
		velocity.x = horiz.x
		velocity.z = horiz.z
	else:
		move_and_slide()
	_face(horiz, delta)
	_smooth_visual(delta)
	_update_state(delta, horiz.length(), running)
	if animator:
		animator.apply_state(state, Vector2(velocity.x, velocity.z).length())


## Climbs a ledge up to step_height: if moving forward is blocked, try the
## move from step_height higher and keep it only if we land on walkable
## ground. CharacterBody3D has no stair stepping of its own.
##
## The probe reaches at least half the capsule radius ahead: with a tiny
## per-frame motion the rounded capsule bottom would only touch the step's
## edge and see a steep normal. The pop that causes is smoothed out on the
## visual (see _smooth_visual). Returns true if it moved the body.
func _try_step_up(motion: Vector3) -> bool:
	var from := global_transform
	var blocked := KinematicCollision3D.new()
	if not test_move(from, motion, blocked):
		return false  # nothing in the way
	if blocked.get_angle() <= floor_max_angle:
		return false  # a walkable slope: move_and_slide climbs it
	var up := Vector3.UP * step_height
	if test_move(from, up):
		return false  # head would hit something
	var probe := motion.normalized() * maxf(motion.length(), RADIUS * 0.5)
	var raised := from.translated(up)
	if test_move(raised, probe):
		return false  # still blocked higher up: a wall, not a step
	raised = raised.translated(probe)
	var hit := KinematicCollision3D.new()
	if not test_move(raised, Vector3.DOWN * (step_height + 0.05), hit):
		return false  # nothing to land on
	if hit.get_angle() > floor_max_angle:
		return false  # landing on a steep slope does not count
	raised = raised.translated(hit.get_travel())
	if raised.origin.y - from.origin.y < 0.01:
		return false
	global_transform = raised
	# Show the jump as a smooth rise: start the visual where it was.
	_visual_offset += from.origin - raised.origin + motion
	return true


func _smooth_visual(delta: float) -> void:
	if visual == null:
		return
	_visual_offset = _visual_offset.lerp(Vector3.ZERO, minf(1.0, step_smoothing * delta))
	if _visual_offset.length_squared() < 1e-6:
		_visual_offset = Vector3.ZERO
	visual.position = _visual_offset


func _face(horiz: Vector3, delta: float) -> void:
	if visual == null or horiz.length_squared() < 0.01:
		return
	var target_yaw := atan2(-horiz.x, -horiz.z)
	visual.rotation.y = rotate_toward(visual.rotation.y, target_yaw, turn_speed * delta)


func _update_state(delta: float, speed: float, running: bool) -> void:
	var s := state
	if not is_on_floor():
		s = State.JUMP if velocity.y > 0.0 else State.FALL
	elif state == State.FALL or state == State.JUMP:
		s = State.LAND
		_land_timer = 0.15
	elif state == State.LAND and _land_timer > 0.0:
		_land_timer -= delta
	elif speed > 0.1:
		s = State.RUN if running and speed > walk_speed + 0.1 else State.WALK
	else:
		s = State.IDLE
	_set_state(s)


func _set_state(s: State) -> void:
	if s != state:
		state = s
		state_changed.emit(s)


func _has_shape() -> bool:
	for c in get_children():
		if c is CollisionShape3D:
			return true
	return false


static func _placeholder_mesh() -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.name = "Placeholder"
	var cap := CapsuleMesh.new()
	cap.radius = RADIUS
	cap.height = HEIGHT
	m.mesh = cap
	m.position.y = HEIGHT / 2.0
	var nose := MeshInstance3D.new()  # shows which way the avatar faces
	var box := BoxMesh.new()
	box.size = Vector3(0.15, 0.1, 0.2)
	nose.mesh = box
	nose.position = Vector3(0, 0.55, -0.35)
	m.add_child(nose)
	return m
