class_name CreatorGrid
extends MeshInstance3D
## The grid plane the editor builds on air with (0.4.0 M23-B): a faint grid
## at the plane's height, one line per cube of the current layer, fading
## out SPAN_M from the camera's focus (creator_grid.gdshader).

const SHADER := preload("res://creator/creator_grid.gdshader")
## Metres across the drawn plane.
const SPAN_M := 160.0
const FADE_M := 28.0

var height := 0.0
var cell := 0.25
var _material := ShaderMaterial.new()


func _init() -> void:
	name = "Grid"
	var plane := PlaneMesh.new()
	plane.size = Vector2(SPAN_M, SPAN_M)
	mesh = plane
	_material.shader = SHADER
	material_override = _material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	place(0.0, 0.25, Vector3.ZERO)


## The plane at `at_height` metres, lines every `cube` metres, centred
## under `focus`.
func place(at_height: float, cube: float, focus: Vector3) -> void:
	height = at_height
	cell = maxf(cube, 0.001)
	# A hair over the plane, so the grid shows on cubes' tops at the height.
	position = Vector3(snappedf(focus.x, cell * 4.0), height + 0.002, snappedf(focus.z, cell * 4.0))
	_material.set_shader_parameter("cell", cell)
	_material.set_shader_parameter("focus", Vector2(focus.x, focus.z))
	_material.set_shader_parameter("fade", FADE_M)


## Where a ray meets the plane, or null (parallel, or behind the origin).
func hit(origin: Vector3, dir: Vector3) -> Variant:
	if absf(dir.y) < 1e-5:
		return null
	var t := (height - origin.y) / dir.y
	if t <= 0.0:
		return null
	return origin + dir * t
