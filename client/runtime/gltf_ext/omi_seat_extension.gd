class_name OmiSeatExtension
extends GLTFDocumentExtension
## Imports OMI_seat (0.4.0 M25.4, https://omigroup.github.io/gltf-extensions/OMI_seat):
## the node keeps its transform and gets metadata `ws_seat` = {back, foot,
## knee: Vector3 in the node's space, angle: radians}. SpaceSeats finds
## them after import; "Sit" puts the avatar there.

const EXTENSION := "OMI_seat"
const META := &"ws_seat"
## Coordinates further out than this (metres) are refused, like a bad file.
const MAX_M := 100.0


func _get_supported_extensions() -> PackedStringArray:
	return PackedStringArray([EXTENSION])


func _parse_node_extensions(_state: GLTFState, gltf_node: GLTFNode, extensions: Dictionary) -> Error:
	var data: Variant = extensions.get(EXTENSION)
	if data is Dictionary:
		gltf_node.set_additional_data(EXTENSION, data)
	return OK


func _import_node(_state: GLTFState, gltf_node: GLTFNode, _json: Dictionary, node: Node) -> Error:
	var seat := parse(gltf_node.get_additional_data(EXTENSION))
	if not seat.is_empty():
		node.set_meta(META, seat)
	return OK


## The extension's object as {back, foot, knee, angle}, or {} when a point
## is missing or the three lie on one line (no way to sit).
static func parse(data: Variant) -> Dictionary:
	if not data is Dictionary:
		return {}
	var out := {}
	for key: String in ["back", "foot", "knee"]:
		var p: Variant = _point(data.get(key))
		if p == null:
			return {}
		out[key] = p
	var thigh: Vector3 = out.knee - out.back
	var calf: Vector3 = out.foot - out.knee
	if thigh.cross(calf).length_squared() < 1e-8:
		return {}
	var angle: Variant = data.get("angle", PI * 0.5)
	out["angle"] = clampf(float(angle), 0.0, PI) if (angle is float or angle is int) else PI * 0.5
	return out


static func _point(v: Variant) -> Variant:
	if not v is Array or (v as Array).size() != 3:
		return null
	var p := Vector3.ZERO
	for i in 3:
		if not (v[i] is float or v[i] is int) or absf(float(v[i])) > MAX_M:
			return null
		p[i] = float(v[i])
	return p
