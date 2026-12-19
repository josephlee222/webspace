class_name Portal
extends Area3D
## A walk-through link to another space (OMI_link). Built by
## OmiLinkExtension at import; SpaceRuntime sets `target` (absolute URL) once
## the manifest URL is known. Emits entered/left for the avatar only; the
## shell decides what to do (preview card, then navigate).

signal avatar_entered(portal: Portal)
signal avatar_exited(portal: Portal)
## The avatar left through the back of the portal: it walked or ran right
## through (v0.3.1). Leaving through the front, the way it came, is
## avatar_exited (step back to cancel).
signal avatar_crossed(portal: Portal)
## The avatar walked into a closed portal (space logic closed it, v0.3 M16).
signal avatar_refused(portal: Portal)

## How thick the camera's slab on the portal plane is, metres.
const CAMERA_SLAB := 0.1

## As written in the glTF file (may be relative or "#spawn").
var uri := ""
## Absolute URL after resolving against the manifest; empty = disabled.
var target := ""
## Shown on the card until the target's manifest answers.
var title := ""
var size := OmiLinkExtension.DEFAULT_SIZE
## How it looks and travels (ws:portal_style, v0.3 M16); null = plain.
var style: PortalStyle
## The URL of the scene file it came from, for files its style names.
var asset_base := ""
## False while space logic keeps it closed (SpacePortals.set_active): it is
## dimmed and takes nobody through.
var active := true:
	set(on):
		active = on
		var pane := get_node_or_null("PortalSurface") as Node3D
		if pane:
			pane.visible = on


static func create(link_uri: String, box: Vector3, label := "", look: PortalStyle = null) -> Portal:
	var p := Portal.new()
	p.name = "Portal"
	p.uri = link_uri
	p.title = label
	p.size = box
	p.style = look
	p.monitorable = false
	var shape := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = box
	shape.shape = b
	shape.position = Vector3(0, box.y * 0.5, 0)  # node origin sits on the floor
	p.add_child(shape)
	p.add_child(_camera_block(box))
	return p


# A thin slab on the portal's plane that only the camera's spring arm hits,
# so the camera stays on the near side instead of inside the swirl. Avatars
# and the trigger itself never see it.
static func _camera_block(box: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "CameraBlock"
	body.collision_layer = PhysicsLayers.CAMERA_BLOCK
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var slab := BoxShape3D.new()
	slab.size = Vector3(box.x, box.y, CAMERA_SLAB)
	col.shape = slab
	col.position = Vector3(0, box.y * 0.5, 0)
	body.add_child(col)
	return body


func _ready() -> void:
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)
	if get_parent() is Node3D and not _parent_has_mesh() and not _styled_surface():
		var pane := _surface()
		pane.visible = active
		add_child(pane)


## Where to put someone coming back through this portal: in front of it,
## facing away from it, so they do not walk straight back in.
func return_transform() -> Transform3D:
	var xf := global_transform
	var out := xf.basis.z.normalized()  # glTF +Z faces the viewer
	var pos := xf.origin + out * (size.z * 0.5 + 1.0)
	var basis := Basis.looking_at(out, Vector3.UP)
	return Transform3D(basis, pos)


func _on_body_entered(body: Node3D) -> void:
	if body is AvatarController and target != "":
		if active:
			avatar_entered.emit(self)
		else:
			avatar_refused.emit(self)


func _on_body_exited(body: Node3D) -> void:
	if body is AvatarController:
		if crossed_by(body.global_position):
			avatar_crossed.emit(self)
		else:
			avatar_exited.emit(self)


## True when `point` (global) is behind the portal's plane: glTF +Z faces the
## viewer, so someone who walked in from the front and is now at local z < 0
## went through rather than stepping back out.
func crossed_by(point: Vector3) -> bool:
	return (global_transform.affine_inverse() * point).z < 0.0


# The style draws its own surface (PortalLook), or asks for none.
func _styled_surface() -> bool:
	return style != null and (style.surface != "" or style.texture != "")


func _parent_has_mesh() -> bool:
	for c in get_parent().get_children():
		if c is MeshInstance3D:
			return true
	return false


# A soft glowing pane, for portals the author did not model a frame for.
func _surface() -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.name = "PortalSurface"
	var q := QuadMesh.new()
	q.size = Vector2(size.x, size.y)
	m.mesh = q
	m.position = Vector3(0, size.y * 0.5, 0)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(0.35, 0.7, 1.0, 0.35)
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return m
