class_name ModelPreview
extends Control
## A 3D model on a turntable (v0.2 M9.5): the avatar import screen shows
## the imported avatar with it, and its portrait for the avatar grid comes
## from capture_portrait().
##
##     var preview := ModelPreview.new()
##     preview.show_node(avatar_instance)  # the preview owns and frees it
##
## It is a second render, so it is kept cheap: its own small world, at most
## MAX_PX pixels across, no shadows, drawn only while visible, and it stops
## turning while hidden or when motion is reduced. Drag to turn it by hand.

const MAX_PX := 384
const TURN_DEG_S := 24.0
const FOV := 30.0
## Framing margin around the model's bounds.
const MARGIN := 1.15
## Portraits frame the top PORTRAIT_SHARE of the model (head and shoulders).
const PORTRAIT_SHARE := 0.3
const DRAG_DEG_PER_DP := 0.6
const PICTURE_DP := 240.0

## Turns by itself (off while dragging, or with reduced motion).
var turning := true

var viewport: SubViewport
var picture: TextureRect
var _camera: Camera3D
var _pivot: Node3D
var _model: Node3D
var _bounds := AABB()
var _dragging := false


func _init() -> void:
	custom_minimum_size = Vector2.ONE * Ui.dp(PICTURE_DP)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.positional_shadow_atlas_size = 0
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	viewport.size = Vector2i(MAX_PX, MAX_PX)
	add_child(viewport)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 0.6
	viewport.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, 150, 0)  # from the front left (the model faces -Z)
	viewport.add_child(sun)
	_pivot = Node3D.new()
	viewport.add_child(_pivot)
	_camera = Camera3D.new()
	_camera.fov = FOV
	_camera.current = true
	viewport.add_child(_camera)
	picture = TextureRect.new()
	picture.texture = viewport.get_texture()
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(picture)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_fit_viewport()


## Shows `node` (and frees the one shown before). Null clears.
func show_node(node: Node3D) -> void:
	if _model:
		_model.queue_free()
	_model = node
	_pivot.rotation = Vector3.ZERO
	if node == null:
		return
	_pivot.add_child(node)
	_bounds = bounds_of(node)
	frame(_bounds)


## The model shown, or null.
func model() -> Node3D:
	return _model


## Points the camera at `box` from the front (the model faces -Z), filling
## the square picture with its taller side.
func frame(box: AABB) -> void:
	var half := maxf(maxf(box.size.x, box.size.y) * 0.5, 0.01) * MARGIN
	var depth := box.size.z * 0.5
	var dist := half / tan(deg_to_rad(FOV * 0.5)) + depth
	var centre := box.get_center()
	# A local transform, so a preview can show a model before it is in the
	# tree (look_at needs the tree; the camera's parent sits at the origin).
	_camera.transform = Transform3D(Basis(), centre + Vector3(0, 0, -dist)).looking_at(centre, Vector3.UP)
	var reach := maxf(box.size.length(), 0.01)
	_camera.near = maxf(dist - reach, 0.01)
	_camera.far = dist + reach


## Turns the model back to face the camera.
func face_front() -> void:
	_pivot.rotation = Vector3.ZERO


## A square picture of the top of the model, facing the camera, `px` pixels
## across; null where nothing renders (headless).
func capture_portrait(px: int) -> Image:
	if _model == null or DisplayServer.get_name() == "headless":
		return null
	var keep_rot := _pivot.rotation
	var keep_size := viewport.size
	_pivot.rotation = Vector3.ZERO
	var top := _bounds.size.y * PORTRAIT_SHARE
	var head := AABB(Vector3(_bounds.position.x, _bounds.end.y - top, _bounds.position.z),
		Vector3(_bounds.size.x * 0.5, top, _bounds.size.z))
	head.position.x = _bounds.get_center().x - head.size.x * 0.5
	frame(head)
	viewport.size = Vector2i(px, px)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var img := viewport.get_texture().get_image()
	viewport.size = keep_size
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_pivot.rotation = keep_rot
	frame(_bounds)
	return img if img and img.get_width() > 1 else null


## Bounds of every mesh under `node`, in `node`'s parent space (rest pose).
static func bounds_of(node: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for vi: VisualInstance3D in node.find_children("*", "VisualInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var n: Node = vi
		while n and n != node.get_parent():
			if n is Node3D:
				xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var b := xf * vi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


func _process(delta: float) -> void:
	if turning and not _dragging and is_visible_in_tree() and not Motion.reduce_motion:
		_pivot.rotate_y(deg_to_rad(TURN_DEG_S) * delta)


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.button_index == MOUSE_BUTTON_LEFT:
		_dragging = mb.pressed
		accept_event()
	var mm := event as InputEventMouseMotion
	if mm and _dragging:
		_pivot.rotate_y(deg_to_rad(mm.relative.x / Ui.dp(1.0) * DRAG_DEG_PER_DP))
		accept_event()


func _fit_viewport() -> void:
	var px := mini(int(maxf(size.x, size.y)), MAX_PX)
	if px > 0 and viewport.size != Vector2i(px, px):
		viewport.size = Vector2i(px, px)
