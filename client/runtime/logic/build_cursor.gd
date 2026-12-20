class_name BuildCursor
extends MeshInstance3D
## The build view's cursor (0.4.0 M20.22): a see-through block where the
## next block lands, in the colour it will be, or a red box round the block
## an erase takes away. SpaceCanvases owns it; the build view moves it.

## How much bigger than a block it is drawn, so it never fights the faces.
const PLACE_SCALE := 1.02
const ERASE_SCALE := 1.08
const PLACE_ALPHA := 0.55
const ERASE_COLOUR := Color(1.0, 0.32, 0.3, 0.45)

var _material := StandardMaterial3D.new()


func _init() -> void:
	name = "BuildCursor"
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	mesh = box
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_material.no_depth_test = true  # seen through the build it sits in
	_material.render_priority = 1
	material_override = _material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false


## Shows the cursor on the cell box `cell_xf` (SpaceCanvases.cell_transform):
## a block of `colour` to place, or the erase box.
func show_at(cell_xf: Transform3D, colour: Color, erase: bool) -> void:
	var s := ERASE_SCALE if erase else PLACE_SCALE
	global_transform = cell_xf * Transform3D(Basis.from_scale(Vector3.ONE * s), Vector3.ZERO)
	var c := ERASE_COLOUR if erase else Color(colour, PLACE_ALPHA)
	_material.albedo_color = c
	visible = true
