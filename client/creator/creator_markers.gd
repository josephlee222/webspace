class_name CreatorMarkers
extends Node3D
## Every piece of the space in the editor: one CreatorPieceView each, built
## again only when that piece's kind or settings change (sync()), moved without
## a rebuild while it is dragged, and the one picked for a tap (pick()). The
## selected piece's marker is lit and its bounds outlined.

## A picture came in: sync() again to show it.
signal picture_ready

const SELECT_COLOUR := Color(1.0, 0.82, 0.3)

var build := CreatorPieceBuild.new()
var _views := {}  # name -> CreatorPieceView
var _selected := ""
var _markers_shown := true
var _selection := MeshInstance3D.new()
var _selection_material := ShaderMaterial.new()


func _init() -> void:
	name = "Pieces"
	_selection.name = "Selection"
	_selection.mesh = BoxMesh.new()
	_selection_material.shader = CreatorPieceView.GHOST_SHADER
	_selection_material.set_shader_parameter("color", SELECT_COLOUR)
	_selection_material.render_priority = 1
	_selection.material_override = _selection_material
	_selection.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_selection.visible = false
	add_child(_selection)


## Brings the views in line with `pieces`; `moving` (a name) is placed
## without being built again.
func sync(pieces: CreatorPieces, moving := "") -> void:
	var seen := {}
	build.game = pieces.game()
	var teams := JSON.stringify(build.game.get("teams", []))
	for it in pieces.items():
		var n: String = it.name
		seen[n] = true
		var settings := pieces.settings(n)
		var view: CreatorPieceView = _views.get(n)
		if view == null:
			view = CreatorPieceView.new()
			_views[n] = view
			add_child(view)
		var key := [it.kind, it.position, it.yaw, JSON.stringify(settings) + teams]
		if view.built_from != key:
			if n == moving and not view.built_from.is_empty() and view.built_from[0] == it.kind \
					and view.built_from[3] == key[3]:
				view.move_to(it.position, it.yaw)
			else:
				view.build(build, it.kind, n, it.position, it.yaw, settings)
				view.built_from = key
				view.show_markers(_markers_shown)
	for n: String in _views.keys():
		if not seen.has(n):
			var v: CreatorPieceView = _views[n]
			_views.erase(n)
			remove_child(v)
			v.free()
	select(_selected if seen.has(_selected) else "")


## Shows the pictures of `photos`, each piece again once its picture is in.
func use_photos(photos: CreatorPhotos) -> void:
	if build.photos.loaded.is_connected(_on_picture):
		build.photos.loaded.disconnect(_on_picture)
	build.photos = photos
	photos.loaded.connect(_on_picture)


func _on_picture(file: String) -> void:
	var again := false
	for n: String in _views:
		var v: CreatorPieceView = _views[n]
		if v.shows(file):
			v.built_from = []
			again = true
	if again:
		picture_ready.emit()


func clear() -> void:
	for n: String in _views.keys():
		var v: CreatorPieceView = _views[n]
		remove_child(v)
		v.free()
	_views.clear()
	select("")


func select(piece: String) -> void:
	_selected = piece
	for n: String in _views:
		(_views[n] as CreatorPieceView).set_selected(n == piece)
	_outline()


## Markers and outlines show while editing, not in Walk here.
func show_markers(on: bool) -> void:
	_markers_shown = on
	for n: String in _views:
		(_views[n] as CreatorPieceView).show_markers(on)
	_outline()


func view(piece: String) -> CreatorPieceView:
	return _views.get(piece)


func count() -> int:
	return _views.size()


## The piece under the ray (`origin`, unit `dir`) nearest the camera, or
## "", within `max_metres`; `before` (metres along the ray) is what else
## the ray hits first (cubes), so pieces behind walls aren't picked
## unless their marker is (markers draw over everything).
func pick(origin: Vector3, dir: Vector3, max_metres: float, before := INF, marker_px := -1.0,
		project := Callable(), at := Vector2.ZERO) -> String:
	var best := ""
	var best_t := minf(before, max_metres)
	for n: String in _views:
		var v: CreatorPieceView = _views[n]
		var hit: Variant = v.world_bounds().intersects_ray(origin, dir)
		if hit != null:
			var t := origin.distance_to(hit)
			if t < best_t:
				best_t = t
				best = n
	if best != "" or marker_px <= 0.0 or not project.is_valid():
		return best
	var near := marker_px
	for n: String in _views:
		var v: CreatorPieceView = _views[n]
		if v.marker == null or not v.marker.visible:
			continue
		var p: Vector3 = v.transform * v.marker.position
		if (p - origin).dot(dir) <= 0.0:
			continue
		var d := at.distance_to(project.call(p))
		if d < near:
			near = d
			best = n
	return best


func _outline() -> void:
	var v: CreatorPieceView = _views.get(_selected)
	_selection.visible = v != null and _markers_shown
	if v:
		var b := v.world_bounds()
		_selection.position = b.get_center()
		_selection.scale = b.size
		_selection_material.set_shader_parameter("size", b.size)
