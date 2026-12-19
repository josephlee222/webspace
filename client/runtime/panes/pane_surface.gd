class_name PaneSurface
extends Node3D
## Where a pane shows in the world (v0.2 M11.3): a quad on a WS_pane node,
## facing its +Z, textured by a SubViewport that holds the pane's 2D view.
##
## The SubViewport renders only when asked (request_update) and only while
## the pane is `live` (SpacePanes: on screen, within 30 m, one of the 4
## nearest); a frozen pane keeps its last picture and catches up when it is
## live again. It never takes input: the sheet is where visitors press.

signal ticked

## The 2D view's size in dp per metre of pane, the same at every UI scale,
## so a document looks the same on every device.
const DP_PER_METRE := 160.0
## Frames rendered after a change: the second one shows sizes that settle a
## frame late (wrapped text growing its container).
const SETTLE_FRAMES := 2
const BACK_COLOR := Color(0.16, 0.17, 0.2)

var pane := ""
var metres := Vector2(2.0, 1.125)
## The width the document was made for (its `size`, metres): the view is
## laid out that wide at the pane's own shape, so a 4 m document on an 8 m
## pane shows twice as big. 0: the pane's own width.
var design_width := 0.0
var viewport: SubViewport
var quad: MeshInstance3D
var back: MeshInstance3D
var content: Control
## Renders on request; false: frozen (changes wait).
var live := true
## Times the viewport rendered (the debug menu's pane stats).
var renders := 0

var _frames := 0
var _dirty := false
var _rendered := false
var _shown := Callable()


static func create(pane_name: String, size_m: Vector2, texture: Vector2i) -> PaneSurface:
	var s := PaneSurface.new()
	s.name = "Pane_%s" % pane_name
	s.pane = pane_name
	s.metres = size_m
	s._build(texture)
	return s


func _build(texture: Vector2i) -> void:
	viewport = SubViewport.new()
	viewport.name = "View"
	viewport.disable_3d = true
	viewport.transparent_bg = false
	viewport.gui_disable_input = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	viewport.size_2d_override_stretch = true
	add_child(viewport)
	set_texture_size(texture)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = viewport.get_texture()
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	mat.disable_receive_shadows = true
	quad = MeshInstance3D.new()
	quad.name = "Quad"
	var mesh := QuadMesh.new()
	mesh.size = metres
	mesh.material = mat
	quad.mesh = mesh
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(quad)
	# The back: a plain board, so a pane in the open is not a hole from behind.
	var back_mat := StandardMaterial3D.new()
	back_mat.albedo_color = BACK_COLOR
	back = MeshInstance3D.new()
	back.name = "Back"
	var back_mesh := QuadMesh.new()
	back_mesh.size = metres
	back_mesh.material = back_mat
	back.mesh = back_mesh
	back.rotation.y = PI
	back.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(back)


## The texture's pixels (the document's size times its pixels_per_metre,
## at most 1024 a side).
func set_texture_size(px: Vector2i) -> void:
	viewport.size = Vector2i(maxi(px.x, 16), maxi(px.y, 16))
	_fit_view()
	request_update()


## The document's texture pixels and the width it was made for.
func set_design(texture: Vector2i, width_m: float) -> void:
	design_width = maxf(width_m, 0.0)
	set_texture_size(texture)


## The view's layout size in dp (before the UI scale).
func layout_size() -> Vector2:
	var w := design_width if design_width > 0.0 else metres.x
	return Vector2(w, w * metres.y / metres.x) * DP_PER_METRE


## The pane's 2D view (the owner makes it: runtime knows no HUD classes).
func set_content(c: Control) -> void:
	if content:
		content.queue_free()
	content = c
	viewport.add_child(c)
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	request_update()


## The view's layout size times the UI scale (Ui.dp units).
func _fit_view() -> void:
	viewport.size_2d_override = Vector2i((layout_size() * Ui.ui_scale).round())


## Shows, hides and repaints with the app's model of its pane (runtime
## knows no HUD classes): `changed` fires after each change, `shown`
## says whether the pane shows now. The connection is the surface's own,
## so every surface of a pane follows it (Godot keeps one connection per
## signal and method, whatever arguments are bound) and it goes when the
## surface does.
func follow(changed: Signal, shown: Callable) -> void:
	_shown = shown
	visible = shown.call()
	changed.connect(_on_followed_change)


func _on_followed_change() -> void:
	var appearing: bool = _shown.call() and not visible
	visible = _shown.call()
	if appearing:
		set_live(true)  # draw it now, not its old picture until the next beat ranks it
	request_update()


## Re-render after a change (now if live, else when it is live again).
func request_update() -> void:
	_dirty = true
	if live or not _rendered:
		_frames = SETTLE_FRAMES
		set_process(true)


func set_live(on: bool) -> void:
	if on == live:
		return
	live = on
	if on and _dirty:
		request_update()
	elif not on and _rendered and _frames > 0:
		_frames = 0  # frozen now: the rest waits (still dirty)


## Seen by `cam`: shown, and its middle or a corner in the view.
func on_screen(cam: Camera3D) -> bool:
	if not is_visible_in_tree() or cam == null:
		return false
	var h := metres * 0.5
	for p: Vector2 in [Vector2.ZERO, h, -h, Vector2(h.x, -h.y), Vector2(-h.x, h.y)]:
		if cam.is_position_in_frustum(global_transform * Vector3(p.x, p.y, 0.0)):
			return true
	return false


## SpacePanes' 4 Hz beat, for live panes: countdowns and slides move.
func tick() -> void:
	ticked.emit()


## Where a ray hits the pane's front, in metres from its centre (x right,
## y up), or null.
func hit(from: Vector3, dir: Vector3) -> Variant:
	if not is_visible_in_tree():
		return null
	var inv := global_transform.affine_inverse()
	var o := inv * from
	var d := inv.basis * dir
	if d.z >= -0.0001 or o.z <= 0.0:  # from behind, or along it
		return null
	var t := -o.z / d.z
	var p := o + d * t
	if absf(p.x) > metres.x * 0.5 or absf(p.y) > metres.y * 0.5:
		return null
	return Vector2(p.x, p.y)


func _ready() -> void:
	set_process(_frames > 0)
	Ui.scale_changed.connect(_on_scale)


func _on_scale(_s: float) -> void:
	_fit_view()
	request_update()


func _process(_delta: float) -> void:
	if _frames <= 0:
		set_process(false)
		return
	_frames -= 1
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	renders += 1
	_rendered = true
	if _frames == 0:
		_dirty = false
