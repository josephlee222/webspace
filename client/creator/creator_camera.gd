class_name CreatorCamera
extends Node3D
## The editor's fly camera (0.4.0 M23-B, docs/creating.md): it orbits a
## focus point at a distance, like the build view's orbit mode (M20-D), and
## also pans, zooms towards the point under the pointer, flies with keys
## and frames a box. Its own Camera3D, so the avatar's rig stays as it was
## for Walk here.
##
## Turning and panning take pixels from BuildGestures; the model scales
## them. Everything moves at once: the editor is a tool, not a film.

## Radians per pixel turned (the model passes dp-scaled pixels).
const TURN_PER_PX := 0.008
const MIN_PITCH := deg_to_rad(-89.0)
const MAX_PITCH := deg_to_rad(-2.0)
const MIN_DISTANCE := 1.0
const MAX_DISTANCE := 220.0
## One zoom step moves this share of the distance.
const ZOOM_STEP := 0.15
## Flying: metres a second for each metre of distance, within limits.
const FLY_PER_M := 0.9
const FLY_MIN := 3.0
const FLY_MAX := 60.0
const FOV := 60.0
## Framing leaves this much room round the box.
const FRAME_FILL := 1.25

var camera := Camera3D.new()
var focus := Vector3.ZERO
var yaw := deg_to_rad(45.0)
var pitch := deg_to_rad(-35.0)
var distance := 30.0


func _init() -> void:
	name = "CreatorCamera"
	camera.name = "Camera"
	camera.fov = FOV
	camera.near = 0.05
	camera.far = 600.0
	add_child(camera)
	apply()


func make_current() -> void:
	camera.current = true


## Turns round the focus by `px` pixels (x yaw, y pitch).
func turn(px: Vector2) -> void:
	yaw -= px.x * TURN_PER_PX
	pitch = clampf(pitch - px.y * TURN_PER_PX, MIN_PITCH, MAX_PITCH)
	apply()


## Moves the focus by `px` pixels across the view (the world follows the
## finger), for a view `view_height` pixels tall.
func pan(px: Vector2, view_height: float) -> void:
	var metres_per_px := 2.0 * distance * tan(deg_to_rad(camera.fov) * 0.5) / maxf(view_height, 1.0)
	var b := camera.global_transform.basis if camera.is_inside_tree() else _basis()
	focus += (-b.x * px.x + b.y * px.y) * metres_per_px
	apply()


## Zooms by `steps` (positive closer), towards `toward` when given (the
## point under the pointer), so what is under the pointer stays there.
func zoom(steps: float, toward: Variant = null) -> void:
	var before := distance
	distance = clampf(distance * pow(1.0 - ZOOM_STEP, steps), MIN_DISTANCE, MAX_DISTANCE)
	if toward is Vector3 and before > 0.0:
		focus = focus.lerp(toward, 1.0 - distance / before)
	apply()


## Flies by a move direction (x right, y up, z forward; -1..1 each) for
## `delta` seconds, flat in the camera's facing.
func fly(move: Vector3, delta: float) -> void:
	if move == Vector3.ZERO:
		return
	var speed := clampf(distance * FLY_PER_M, FLY_MIN, FLY_MAX)
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	focus += (right * move.x + Vector3.UP * move.y + forward * move.z) * speed * delta
	apply()


## Looks at `box` from the current direction, near enough to fill the view.
func frame(box: AABB) -> void:
	focus = box.get_center()
	var radius := maxf(box.size.length() * 0.5, 1.0)
	distance = clampf(radius * FRAME_FILL / sin(deg_to_rad(camera.fov) * 0.5), MIN_DISTANCE, MAX_DISTANCE)
	apply()


## Looks from `eye` at `target` (a view in voxspace.json).
func look(eye: Vector3, target: Vector3) -> void:
	var d := eye - target
	distance = clampf(d.length(), MIN_DISTANCE, MAX_DISTANCE)
	focus = target
	if d.length() > 0.001:
		yaw = atan2(d.x, d.z)
		pitch = clampf(-asin(clampf(d.y / d.length(), -1.0, 1.0)), MIN_PITCH, MAX_PITCH)
	apply()


## The ray under a viewport point: [origin, direction].
func ray(at: Vector2) -> Array:
	return [camera.project_ray_origin(at), camera.project_ray_normal(at)]


## Where the camera sits.
func eye() -> Vector3:
	return focus + _basis().z * distance


func apply() -> void:
	camera.transform = Transform3D(_basis(), focus + _basis().z * distance)


func _basis() -> Basis:
	return Basis.from_euler(Vector3(pitch, yaw, 0.0), EULER_ORDER_YXZ)
