class_name WsVisibilityExtension
extends GLTFDocumentExtension
## Distance culling and simple LOD from node extras (voxel plan VX-1):
##
##     "extras": {"ws:visible_from": 40, "ws:visible_until": 120}
##
## A node is drawn only while the camera is between the two distances, in
## metres (either may be left out). On a group node the range applies to
## every mesh under it. Pair a detailed node ("ws:visible_until": 60) with a
## coarse one ("ws:visible_from": 60) for a level-of-detail swap.
##
## Godot's visibility ranges do the culling; each end gets a
## small margin so a camera standing on the line does not flicker between
## the two. The authored distances are kept in META so QualityManager can
## shorten them on weaker devices (apply_to_scene).

const FROM_KEY := "ws:visible_from"
const UNTIL_KEY := "ws:visible_until"
## Authored [from, until] (0 = no limit), on each GeometryInstance3D.
const META := &"ws_visible_range"
## Distances above this are clamped (a typo should not keep a mesh forever).
const MAX_DISTANCE := 100_000.0
## Hysteresis at each end: this fraction of the distance, at least MIN_MARGIN.
const MARGIN_FRACTION := 0.05
const MIN_MARGIN := 0.5


func _import_post(_state: GLTFState, root: Node) -> Error:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var span := authored_range(node)
		if span != Vector2.ZERO:
			for geometry in _geometry_at(node):
				geometry.set_meta(META, span)
				apply_range(geometry, 1.0)
			continue  # the outer range wins over ranges set further down
		stack.append_array(node.get_children())
	return OK


## [from, until] from a node's extras; ZERO when it has neither (or both
## are unusable).
static func authored_range(node: Node) -> Vector2:
	if not node.has_meta("extras"):
		return Vector2.ZERO
	var extras = node.get_meta("extras")
	if not extras is Dictionary:
		return Vector2.ZERO
	var from := _distance(extras.get(FROM_KEY))
	var until := _distance(extras.get(UNTIL_KEY))
	if until > 0.0 and until <= from:
		push_warning("%s: %s must be greater than %s" % [node.name, UNTIL_KEY, FROM_KEY])
		return Vector2.ZERO
	return Vector2(from, until)


## Sets a geometry's visibility range from its authored one, multiplied by
## `scale` (QualityManager's per-tier factor).
static func apply_range(geometry: GeometryInstance3D, scale: float) -> void:
	var span: Vector2 = geometry.get_meta(META, Vector2.ZERO)
	var from := span.x * scale
	var until := span.y * scale
	geometry.visibility_range_begin = from
	geometry.visibility_range_begin_margin = _margin(from)
	geometry.visibility_range_end = until
	geometry.visibility_range_end_margin = _margin(until)
	geometry.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED


static func _distance(v: Variant) -> float:
	if not (v is float or v is int):
		return 0.0
	return clampf(float(v), 0.0, MAX_DISTANCE)


static func _margin(d: float) -> float:
	return maxf(d * MARGIN_FRACTION, MIN_MARGIN) if d > 0.0 else 0.0


static func _geometry_at(node: Node) -> Array[GeometryInstance3D]:
	var out: Array[GeometryInstance3D] = []
	if node is GeometryInstance3D:
		out.append(node)
	for child in node.find_children("*", "GeometryInstance3D", true, false):
		out.append(child)
	return out
