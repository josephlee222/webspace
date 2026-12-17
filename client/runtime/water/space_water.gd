class_name SpaceWater
extends Node3D
## Being in a space's water (v0.2 M8.9): water deeper than WADE_DEPTH slows
## the avatar, wading leaves ripple rings, and a camera under the surface
## sees the water's colour as fog.
##
## The app adds the space's root and each streamed chunk (add / remove);
## the surfaces come from WsMaterialExtension. One _physics_process call per
## frame, and only while the open space has water.

const WADE_DEPTH := 0.4
const WADE_SPEED := 0.6
## Ripples: how many rings at once, how long each lives (s), how often a
## moving avatar makes one (s), how wide a ring grows (m).
const RIPPLES := 6
const RIPPLE_LIFE := 1.2
const RIPPLE_EVERY := 0.3
const RIPPLE_SIZE := 1.6
## Moving slower than this (m/s) makes no ripples.
const RIPPLE_MIN_SPEED := 0.3
const RIPPLE_SHADER := preload("res://runtime/water/ripple.gdshader")

var surfaces := WaterSurfaces.new()
var avatar: AvatarController
var environment: SpaceEnvironment
## The camera to test for being under water (default: the viewport's).
var camera: Camera3D
## Rect the avatar stands in now (-1 = dry); for tests and the debug menu.
var wading_rect := -1
var underwater := false

var _rings: Array[MeshInstance3D] = []
var _ages := PackedFloat32Array()
var _next_ring := 0
var _ripple_left := 0.0


func _ready() -> void:
	set_physics_process(false)


## Adds a loaded scene's water (the space root or a streamed chunk).
func add(root: Node3D) -> void:
	if surfaces.add(root):
		root.tree_exiting.connect(remove.bind(root), CONNECT_ONE_SHOT)
	set_physics_process(not surfaces.is_empty())


func remove(root: Node3D) -> void:
	surfaces.remove(root)
	if surfaces.is_empty():
		_dry()


## The space closed.
func clear() -> void:
	surfaces.clear()
	_dry()


func _dry() -> void:
	set_physics_process(false)
	wading_rect = -1
	if avatar:
		avatar.speed_scale = 1.0
	_set_underwater(false, Color.BLACK)
	for ring in _rings:
		ring.visible = false


func _physics_process(delta: float) -> void:
	_age_rings(delta)
	if avatar and avatar.is_inside_tree():
		var feet := avatar.global_position
		wading_rect = surfaces.surface_at(feet)
		var depth := surfaces.height(wading_rect) - feet.y if wading_rect >= 0 else 0.0
		avatar.speed_scale = WADE_SPEED if depth > WADE_DEPTH else 1.0
		_ripple_left -= delta
		var speed := Vector2(avatar.velocity.x, avatar.velocity.z).length()
		if wading_rect >= 0 and depth > 0.02 and speed > RIPPLE_MIN_SPEED and _ripple_left <= 0.0:
			_ripple_left = RIPPLE_EVERY
			ripple(Vector3(feet.x, surfaces.height(wading_rect) + 0.01, feet.z))
	var cam := camera if camera else get_viewport().get_camera_3d()
	if cam and cam.is_inside_tree():
		var eye := cam.global_position
		var r := surfaces.surface_at(eye)
		_set_underwater(r >= 0 and surfaces.height(r) > eye.y, surfaces.color(r) if r >= 0 else Color.BLACK)


## Starts a ring at `at` (on the water's surface), reusing the oldest.
func ripple(at: Vector3) -> void:
	if _rings.size() < RIPPLES:
		var ring := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2.ONE * RIPPLE_SIZE
		ring.mesh = plane
		var m := ShaderMaterial.new()
		m.shader = RIPPLE_SHADER
		ring.material_override = m
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(ring)
		_rings.append(ring)
		_ages.append(1.0)
	var i := _next_ring % _rings.size()
	_next_ring = i + 1
	_rings[i].global_position = at
	_rings[i].visible = true
	_ages[i] = 0.0
	(_rings[i].material_override as ShaderMaterial).set_shader_parameter(&"age", 0.0)


func active_ripples() -> int:
	var n := 0
	for ring in _rings:
		n += 1 if ring.visible else 0
	return n


func _age_rings(delta: float) -> void:
	for i in _rings.size():
		if not _rings[i].visible:
			continue
		_ages[i] += delta / RIPPLE_LIFE
		if _ages[i] >= 1.0:
			_rings[i].visible = false
		else:
			(_rings[i].material_override as ShaderMaterial).set_shader_parameter(&"age", _ages[i])


func _set_underwater(on: bool, color: Color) -> void:
	if on == underwater:
		return
	underwater = on
	if environment:
		environment.set_underwater(on, color)
