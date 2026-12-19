class_name ArriveEffect
extends Node3D
## The effect at the spawn point you arrive at through a styled portal
## (v0.3 M16.5): "ring" widens a ring of glowing cubes on the floor,
## "sparkle" bursts sparks upwards. Both last about LIFE seconds and free
## themselves. Reduce motion gives a ring that fades in place.

const LIFE := 0.6
const RING_CUBES := 16
const RING_FROM := 0.3
const RING_TO := 1.2
const CUBE := 0.1
const SPARKS := 24
const SPARK_SPEED := 2.2

var kind := ""
var color := PortalStyle.DEFAULT_COLOR
var still := false

var _age := 0.0
var _cubes: MultiMeshInstance3D
var _material: StandardMaterial3D


## Plays `kind` at `at` under `parent`; null for "none" or an unknown kind.
static func play(parent: Node, kind_name: String, at: Vector3, tint: Color, reduce_motion: bool) -> ArriveEffect:
	if not kind_name in ["ring", "sparkle"]:
		return null
	var e := ArriveEffect.new()
	e.name = "Arrive"
	e.kind = kind_name
	e.color = tint
	e.still = reduce_motion
	parent.add_child(e)
	e.global_position = at
	return e


func _ready() -> void:
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.albedo_color = color.lightened(0.25)
	if kind == "sparkle" and not still:
		_sparks()
	else:
		_ring()
	_step(0.0)


func _process(delta: float) -> void:
	_step(delta)


func _step(delta: float) -> void:
	_age += delta
	var t := clampf(_age / LIFE, 0.0, 1.0)
	if _cubes:
		var r := RING_TO if still else lerpf(RING_FROM, RING_TO, 1.0 - pow(1.0 - t, 3.0))
		for i in RING_CUBES:
			var a := TAU * i / RING_CUBES
			_cubes.multimesh.set_instance_transform(
				i, Transform3D(Basis.from_euler(Vector3(0, -a, 0)), Vector3(cos(a) * r, CUBE * 0.5, sin(a) * r))
			)
		_material.albedo_color.a = sin(t * PI) if still else 1.0 - t
	if _age >= LIFE * (2.0 if kind == "sparkle" and not still else 1.0):
		queue_free()


func _ring() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var box := BoxMesh.new()
	box.size = Vector3.ONE * CUBE
	box.material = _material
	mm.mesh = box
	mm.instance_count = RING_CUBES
	_cubes = MultiMeshInstance3D.new()
	_cubes.multimesh = mm
	_cubes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_cubes)


func _sparks() -> void:
	var p := CPUParticles3D.new()
	p.amount = SPARKS
	p.one_shot = true
	p.explosiveness = 0.9
	p.lifetime = LIFE * 2.0
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
	p.emission_ring_axis = Vector3.UP
	p.emission_ring_radius = 0.5
	p.emission_ring_inner_radius = 0.3
	p.emission_ring_height = 0.1
	p.direction = Vector3.UP
	p.spread = 25.0
	p.initial_velocity_min = SPARK_SPEED * 0.6
	p.initial_velocity_max = SPARK_SPEED
	p.gravity = Vector3(0, -3.0, 0)
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.0
	p.color = color.lightened(0.4)
	var q := QuadMesh.new()
	q.size = Vector2.ONE * CUBE * 0.6
	var m := _material.duplicate() as StandardMaterial3D
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color.WHITE
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	q.material = m
	p.mesh = q
	p.emitting = true
	add_child(p)
