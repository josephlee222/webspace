class_name CreatorPieceView
extends Node3D
## One piece as the editor shows it (docs/creating.md): what it becomes
## (CreatorPieceBuild) drawn plainly: props and set models as coloured boxes,
## panes as boards with their text, pictures in their frames, lights, portals in their style
## (PortalLook), NPCs in their look, spawn points, and the outlines of zones
## and build canvases. Plus its marker: the piece's icon floating over it,
## the same size on screen at any distance, so a piece with nothing to show (a
## sound spot) can still be found and picked. Walk here hides the markers and
## outlines (show_markers(false)).

const ICON_PX := 64
const ICON_SIZE := 0.045  # of the screen's height (Sprite3D fixed_size)
const ICON_LIFT := 0.5
const OUTLINE_ZONE := Color(0.4, 0.85, 0.55)
const OUTLINE_CANVAS := Color(0.95, 0.75, 0.35)
const PANE_COLOUR := Color(0.12, 0.14, 0.18)
const CANVAS_COLOUR := Color(0.925, 0.906, 0.863)  # the sides of a picture without a frame
const LABEL_PIXEL := 0.004
const LABEL_FONT := 48
const LIGHT_SHARE := 0.6  # previews light a little less than the build
const SPAWN_RADIUS := 0.45
const GHOST_SHADER := preload("res://creator/creator_ghost.gdshader")

## The piece's name, and its bounds in the space (metres) for picking.
var piece := ""
var bounds := AABB()
## What it was built from: [kind, position, yaw, settings JSON].
var built_from := []
var marker: Sprite3D
var _selected := false
var _labelled := false
var _outlines: Array[Node3D] = []
var _box_mesh := BoxMesh.new()


## Draws `name` of `kind` at `at`/`yaw` with `settings`.
func build(build: CreatorPieceBuild, kind: String, name: String, at: Vector3, yaw: float, settings: Dictionary) -> void:
	for c in get_children():
		remove_child(c)
		c.free()
	_outlines.clear()
	transform = Transform3D.IDENTITY
	piece = name
	self.name = "Piece_" + name
	built_from = [kind, at, yaw, JSON.stringify(settings)]
	bounds = AABB(at - Vector3(0.3, 0.0, 0.3), Vector3(0.6, 0.3, 0.6))
	var parts := build.expand(kind, name, at, yaw, settings)
	for p: Variant in parts.get("props", []):
		_model(build, p.get("model"), _vec(p.get("position"), at), float(p.get("yaw", yaw)))
	for s: Variant in parts.get("sets", []):
		_set_models(build, s, at, yaw)
	for p: Variant in parts.get("panes", []):
		_pane(p, settings, at, yaw)
	for p: Variant in parts.get("pictures", []):
		_picture(build.photos, p, at, yaw)
	for l: Variant in parts.get("lights", []):
		_light(l, at)
	for p: Variant in parts.get("portals", []):
		_portal(p, at, yaw)
	for n: Variant in parts.get("npcs", []):
		_npc(n, at, yaw)
	var plain := (parts.get("props", []) as Array).is_empty()  # a piece with a look needs no marker on the ground
	for s: Variant in (parts.get("spawns", []) if plain else []):
		_spawn(_vec(s.get("position"), at), float(s.get("yaw", yaw)), String(s.get("title", "")))
	for z: Variant in parts.get("zones", []):
		var b: Variant = z.get("box")
		if b is Dictionary:
			var lo := _vec(b.get("lo"), at)
			_outline(AABB(lo, _vec(b.get("hi"), at) - lo), OUTLINE_ZONE, z.get("round", false))
	for c: Variant in parts.get("canvases", []):
		_canvas(c, at, yaw)
	_marker(kind, at)


## Moves what was built to a new place and turn without building it again
## (a drag); build() again when the drag ends.
func move_to(at: Vector3, yaw: float) -> void:
	var at0: Vector3 = built_from[1]
	var turn := deg_to_rad(yaw - float(built_from[2]))
	transform = Transform3D(Basis(Vector3.UP, turn), at) * Transform3D(Basis.IDENTITY, -at0)


func show_markers(on: bool) -> void:
	marker.visible = on
	for o in _outlines:
		o.visible = on


## The bounds as they are now (after move_to).
func world_bounds() -> AABB:
	return transform * bounds.grow(0.1)


func _grow(box: AABB) -> void:
	bounds = bounds.merge(box)


func _model(build: CreatorPieceBuild, spec: Variant, at: Vector3, yaw: float) -> void:
	var m := build.model_cells(spec)
	if m.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _box_mesh
	var runs := _runs(m.cells)
	mm.instance_count = runs.size()
	var v: float = m.voxel
	var colours: PackedColorArray = m.colours
	var local := AABB()
	for i in runs.size():
		var r: Array = runs[i]
		var lo := Vector3(r[0]) * v
		var size := Vector3(r[1], 1, 1) * v
		mm.set_instance_transform(i, Transform3D(Basis.from_scale(size), lo + size * 0.5))
		var c: int = r[2]
		mm.set_instance_color(i, colours[c - 1] if c >= 1 and c <= colours.size() else Color.MAGENTA)
		local = AABB(lo, size) if i == 0 else local.merge(AABB(lo, size))
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = _cube_material()
	node.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), at)
	add_child(node)
	_grow(node.transform * local)


## Cells as runs along x of one colour: [[Vector3i start, length, colour]].
static func _runs(cells: Dictionary) -> Array:
	var keys := cells.keys()
	keys.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.z < b.z if a.z != b.z else a.x < b.x)
	var out := []
	for k: Vector3i in keys:
		var c: int = cells[k]
		if not out.is_empty():
			var last: Array = out[-1]
			var s: Vector3i = last[0]
			if s.y == k.y and s.z == k.z and s.x + int(last[1]) == k.x and int(last[2]) == c:
				last[1] = int(last[1]) + 1
				continue
		out.append([k, 1, c])
	return out


func _set_models(build: CreatorPieceBuild, s: Dictionary, at: Vector3, yaw: float) -> void:
	var models: Array = s.get("models", [])
	if models.is_empty():
		return
	var want := String(s.get("initial", ""))
	var shown: Dictionary = models[0]
	for m: Variant in models:
		if m is Dictionary and m.get("name") == want:
			shown = m
	var positions: Variant = s.get("positions", [])
	for p: Variant in (positions if positions is Array else []):
		_model(build, shown.get("model"), _vec(p, at), yaw)


func _pane(p: Dictionary, settings: Dictionary, at: Vector3, yaw: float) -> void:
	var size: Array = p.get("size", [1.0, 1.0]) if p.get("size") is Array else [1.0, 1.0]
	var w := float(size[0])
	var h := float(size[1])
	var node := Node3D.new()
	node.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(p.get("yaw", yaw)))), _vec(p.get("position"), at))
	var quad := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(w, h)
	quad.mesh = q
	var mat := StandardMaterial3D.new()
	mat.albedo_color = PANE_COLOUR
	mat.roughness = 0.9
	quad.material_override = mat
	node.add_child(quad)
	var text := String(settings.get("text", settings.get("title", "")))
	if text != "":
		var label := Label3D.new()
		label.text = text
		label.font_size = LABEL_FONT
		label.pixel_size = LABEL_PIXEL
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.width = (w * 0.9) / LABEL_PIXEL
		label.position = Vector3(0, 0, 0.005)
		label.modulate = Color.WHITE
		label.outline_size = 0
		node.add_child(label)
	add_child(node)
	_grow(node.transform * AABB(Vector3(-w * 0.5, -h * 0.5, -0.05), Vector3(w, h, 0.1)))


## A picture as wsd hangs it (voxbuild/pictures.go): the frame's bars, or a plain
## canvas, and the picture cut to fit. A square one while it loads.
func _picture(photos: CreatorPhotos, p: Dictionary, at: Vector3, yaw: float) -> void:
	var tex := photos.texture(String(p.get("file", "")))
	var pixels := Vector2i(tex.get_size()) if tex else Vector2i.ONE
	var frame := String(p.get("frame", ""))
	var fit := CreatorPhotos.fit(pixels.x, pixels.y, float(p.get("size", 2.0)), frame != "")
	var v := CreatorPhotos.FRAME_VOXEL
	var w := float(fit.cells.x) * v
	var h := float(fit.cells.y) * v
	var border := float(fit.border) * v
	var node := Node3D.new()
	node.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(p.get("yaw", yaw)))), _vec(p.get("position"), at))
	add_child(node)
	var cut_out := frame == "" and tex != null and tex.has_alpha()
	if not cut_out:
		var wood := StandardMaterial3D.new()
		wood.albedo_color = Color.html(frame) if Color.html_is_valid(frame) else CANVAS_COLOUR
		wood.roughness = 0.9
		var full := Vector2(w + border * 2.0, h + border * 2.0)
		_slab(node, AABB(Vector3(-full.x * 0.5, 0, 0), Vector3(full.x, full.y, v)), wood)
		if border > 0.0:
			for x: float in [-full.x * 0.5, full.x * 0.5 - border]:
				_slab(node, AABB(Vector3(x, 0, v), Vector3(border, full.y, v)), wood)
			for y: float in [0.0, full.y - border]:
				_slab(node, AABB(Vector3(-w * 0.5, y, v), Vector3(w, border, v)), wood)
	var quad := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(w, h)
	quad.mesh = q
	quad.position = Vector3(0, border + h * 0.5, (0.0 if cut_out else v) + 0.004)
	quad.material_override = _picture_material(tex, fit.part, p.get("lit", false))
	node.add_child(quad)
	_grow(node.transform * AABB(Vector3(-w * 0.5 - border, 0, 0), Vector3(w + border * 2.0, h + border * 2.0, v * 2.0)))


func _picture_material(tex: Texture2D, part: Rect2, lit: bool) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.roughness = 0.9
	if tex == null:
		mat.albedo_color = PANE_COLOUR
		return mat
	mat.albedo_texture = tex
	mat.uv1_scale = Vector3(part.size.x, part.size.y, 1)
	mat.uv1_offset = Vector3(part.position.x, part.position.y, 0)
	mat.texture_repeat = false
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS if maxf(tex.get_width(), tex.get_height()) \
		<= CreatorPhotos.PIXEL_ART else BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	if tex.has_alpha():
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	if lit:
		mat.albedo_color = Color.WHITE * 0.35
		mat.emission_enabled = true
		mat.emission = Color.WHITE * 0.65
		mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
		mat.emission_texture = tex
	return mat


func _slab(node: Node3D, box: AABB, mat: Material) -> void:
	var m := MeshInstance3D.new()
	m.mesh = _box_mesh
	m.position = box.get_center()
	m.scale = box.size
	m.material_override = mat
	node.add_child(m)


func _light(l: Dictionary, at: Vector3) -> void:
	var light := OmniLight3D.new()
	light.position = _vec(l.get("position"), at)
	var c := String(l.get("color", "#ffffff"))
	light.light_color = Color.html(c) if Color.html_is_valid(c) else Color.WHITE
	light.light_energy = float(l.get("energy", 1.0)) * LIGHT_SHARE
	light.omni_range = float(l.get("range", 6.0))
	light.shadow_enabled = false
	add_child(light)


func _portal(p: Dictionary, at: Vector3, yaw: float) -> void:
	var look: Variant = p.get("style")
	var portal := Portal.create(String(p.get("uri", "")), OmiLinkExtension.DEFAULT_SIZE, String(p.get("title", "")),
		PortalStyle.parse(look) if look is Dictionary else null)
	portal.monitoring = false
	portal.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(p.get("yaw", yaw)))), _vec(p.get("position"), at))
	add_child(portal)
	PortalLook.dress(portal, QualityManager.Tier.MID, true)
	var s := OmiLinkExtension.DEFAULT_SIZE
	_grow(portal.transform * AABB(Vector3(-s.x * 0.5, 0, -s.z * 0.5), s))


func _npc(n: Dictionary, at: Vector3, yaw: float) -> void:
	var scene := AvatarCatalog.scene(RemoteAvatar.stand_in_for(String(n.get("avatar", "")), ""))
	var holder := Node3D.new()
	holder.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(n.get("yaw", yaw)))), _vec(n.get("position"), at))
	if scene:
		holder.add_child(scene.instantiate())
	add_child(holder)
	_title(String(n.get("title", "")), holder.position + Vector3.UP * 2.1)
	_grow(AABB(holder.position - Vector3(0.4, 0, 0.4), Vector3(0.8, 1.9, 0.8)))


func _spawn(at: Vector3, yaw: float, title: String) -> void:
	var disc := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = SPAWN_RADIUS
	c.bottom_radius = SPAWN_RADIUS
	c.height = 0.04
	disc.mesh = c
	var arrow := MeshInstance3D.new()
	var a := PrismMesh.new()
	a.size = Vector3(0.3, 0.4, 0.04)
	arrow.mesh = a
	arrow.rotation = Vector3(-PI * 0.5, 0, 0)
	arrow.position = Vector3(0, 0.03, -SPAWN_RADIUS * 0.45)  # points the way people face
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Ui.color(&"accent")
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	disc.material_override = mat
	arrow.material_override = mat
	var node := Node3D.new()
	node.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), at + Vector3.UP * 0.02)
	node.add_child(disc)
	node.add_child(arrow)
	add_child(node)
	_outlines.append(node)
	if title != "":
		_title(title, at + Vector3.UP * 0.6)
	_grow(AABB(at - Vector3(SPAWN_RADIUS, 0, SPAWN_RADIUS), Vector3(SPAWN_RADIUS * 2.0, 0.3, SPAWN_RADIUS * 2.0)))


func _canvas(c: Dictionary, at: Vector3, yaw: float) -> void:
	var size: Array = c.get("size", [8, 8, 8]) if c.get("size") is Array else [8, 8, 8]
	var v := float(c.get("voxel", 0.25))
	var extent := Vector3(float(size[0]), float(size[1]), float(size[2])) * v
	var node := Node3D.new()
	node.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(c.get("yaw", yaw)))), _vec(c.get("position"), at))
	add_child(node)
	var box := _outline_mesh(AABB(Vector3.ZERO, extent), OUTLINE_CANVAS)
	node.add_child(box)
	_outlines.append(node)
	_grow(node.transform * AABB(Vector3.ZERO, extent))


func _outline(box: AABB, colour: Color, round_zone := false) -> void:
	var m := _outline_mesh(box, colour, round_zone)
	add_child(m)
	_outlines.append(m)
	_grow(box)


func _outline_mesh(box: AABB, colour: Color, round_zone := false) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = _drum_mesh() if round_zone else _box_mesh
	m.position = box.get_center()
	m.scale = box.size.max(Vector3.ONE * 0.01)
	var mat := ShaderMaterial.new()
	mat.shader = GHOST_SHADER
	mat.set_shader_parameter("size", box.size)
	mat.set_shader_parameter("color", colour)
	mat.set_shader_parameter("round_shape", round_zone)
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return m


static func _drum_mesh() -> CylinderMesh:
	var drum := CylinderMesh.new()
	drum.top_radius = 0.5
	drum.bottom_radius = 0.5
	drum.height = 1.0
	drum.radial_segments = 48
	drum.rings = 0
	return drum


func _title(text: String, at: Vector3) -> void:
	if text == "":
		return
	var label := Label3D.new()
	label.text = text
	label.font_size = LABEL_FONT
	label.pixel_size = LABEL_PIXEL
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = at
	label.outline_size = 12
	add_child(label)
	_outlines.append(label)


func _marker(kind: String, at: Vector3) -> void:
	marker = Sprite3D.new()
	marker.name = "Marker"
	var t := CreatorLibrary.shared().template(kind)
	marker.texture = Ui.icon(CreatorLibrary.icon_of(t if not t.is_empty() else {"category": "arrive"}), ICON_PX, Color.WHITE)
	marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	marker.fixed_size = true
	marker.pixel_size = ICON_SIZE / float(ICON_PX)
	marker.no_depth_test = true
	marker.render_priority = 3
	marker.position = Vector3(at.x, bounds.end.y + ICON_LIFT, at.z)
	add_child(marker)
	_tint_marker()


func set_selected(on: bool) -> void:
	_selected = on
	_tint_marker()


## A label with the same icon stands in for the marker, which stays where it is
## for taps.
func set_labelled(on: bool) -> void:
	if on != _labelled:
		_labelled = on
		_tint_marker()


## Whether it shows the picture `file`.
func shows(file: String) -> bool:
	return not built_from.is_empty() and String(built_from[3]).contains(JSON.stringify(file))


func _tint_marker() -> void:
	if marker:
		marker.modulate = Color(Color.WHITE if _selected else Ui.color(&"accent").lightened(0.2), 0.0 if _labelled else 1.0)
		marker.scale = Vector3.ONE * (1.35 if _selected else 1.0)


static var _material: StandardMaterial3D


static func _cube_material() -> StandardMaterial3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.vertex_color_use_as_albedo = true
		_material.vertex_color_is_srgb = true
		_material.roughness = 0.85
	return _material


static func _vec(v: Variant, fallback: Vector3) -> Vector3:
	if v is Array and (v as Array).size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	return fallback
