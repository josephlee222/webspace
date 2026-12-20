class_name CreatorGhost
extends Node3D
## The editor's preview (0.4.0 M23-B): a ghost box over the cube the tool
## would change, or over a whole shape while it is drawn (box, line,
## sphere, a selection), in the place colour or the erase colour; and the
## round handles a pending box is resized with. Positions are metres in the
## space.

const SHADER := preload("res://creator/creator_ghost.gdshader")
const PLACE_COLOUR := Color(0.36, 0.62, 1.0)
const ERASE_COLOUR := Color(1.0, 0.36, 0.33)
const SELECT_COLOUR := Color(1.0, 0.82, 0.3)
## Handle radius in metres for each metre from the camera.
const HANDLE_SCALE := 0.022

enum Kind { PLACE, ERASE, SELECT }

var box := MeshInstance3D.new()
var handles: Array[MeshInstance3D] = []
var _material := ShaderMaterial.new()
var _handle_material := StandardMaterial3D.new()


func _init() -> void:
	name = "Ghost"
	box.name = "Box"
	box.mesh = BoxMesh.new()
	_material.shader = SHADER
	_material.render_priority = 1
	box.material_override = _material
	box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(box)
	_handle_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_handle_material.albedo_color = PLACE_COLOUR
	_handle_material.no_depth_test = true
	_handle_material.render_priority = 2
	hide_all()


## The ghost over `area` (metres), slightly larger so it shows over faces.
func show_box(area: AABB, kind := Kind.PLACE) -> void:
	var grow := maxf(area.size.x, maxf(area.size.y, area.size.z)) * 0.004 + 0.004
	var a := area.grow(grow)
	box.position = a.get_center()
	box.scale = a.size
	_material.set_shader_parameter("size", a.size)
	_material.set_shader_parameter("color", _colour(kind))
	box.visible = true


func hide_box() -> void:
	box.visible = false


## Round handles at `points` (metres); none when empty.
func show_handles(points: Array[Vector3], camera_at: Vector3) -> void:
	while handles.size() < points.size():
		var h := MeshInstance3D.new()
		var s := SphereMesh.new()
		s.radius = 0.5
		s.height = 1.0
		s.radial_segments = 16
		s.rings = 8
		h.mesh = s
		h.material_override = _handle_material
		h.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(h)
		handles.append(h)
	for i in handles.size():
		var on := i < points.size()
		handles[i].visible = on
		if on:
			handles[i].position = points[i]
			handles[i].scale = Vector3.ONE * maxf(points[i].distance_to(camera_at) * HANDLE_SCALE * 2.0, 0.05)


func hide_all() -> void:
	hide_box()
	for h in handles:
		h.visible = false


static func _colour(kind: Kind) -> Color:
	match kind:
		Kind.ERASE:
			return ERASE_COLOUR
		Kind.SELECT:
			return SELECT_COLOUR
	return PLACE_COLOUR
