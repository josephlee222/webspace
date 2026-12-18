class_name WsPaneExtension
extends GLTFDocumentExtension
## Imports WS_pane (v0.2 M11.2): a node where a logic pane shows, facing its
## local +Z, centred on the node:
##
##     "extensions": {"WS_pane": {"pane": "board", "size": [4, 2.25]}}
##
## Blender authors use extras instead (custom properties, docs/authoring.md):
## "ws:pane": "board" and "ws:pane_size": [4, 2.25]. The node gets meta
## ws_pane = {name, size: Vector2}; SpacePanes finds it there and draws the
## pane's document (logic.json panes.<name>.document) on it.

const EXTENSION := "WS_pane"
const META := &"ws_pane"
const MIN_METRES := 0.25
const MAX_METRES := 16.0
const DEFAULT_SIZE := Vector2(2.0, 1.125)


func _get_supported_extensions() -> PackedStringArray:
	return PackedStringArray([EXTENSION])


func _parse_node_extensions(_state: GLTFState, gltf_node: GLTFNode, extensions: Dictionary) -> Error:
	var data: Variant = extensions.get(EXTENSION)
	if data is Dictionary:
		var pane := read(data.get("pane"), data.get("size"))
		if not pane.is_empty():
			gltf_node.set_additional_data(EXTENSION, pane)
	return OK


func _import_node(_state: GLTFState, gltf_node: GLTFNode, json: Dictionary, node: Node) -> Error:
	var pane: Variant = gltf_node.get_additional_data(EXTENSION)
	if not pane is Dictionary:
		var extras: Variant = json.get("extras")
		if extras is Dictionary and extras.has("ws:pane"):
			pane = read(extras.get("ws:pane"), extras.get("ws:pane_size"))
	if pane is Dictionary and not (pane as Dictionary).is_empty() and node is Node3D:
		node.set_meta(META, pane)
	return OK


## {name, size} from the extension's or the extras' values; {} when the
## name is not a logic name. A missing or bad size takes the default.
static func read(name: Variant, size: Variant) -> Dictionary:
	if not LogicDef.is_name(name):
		return {}
	var s := DEFAULT_SIZE
	if size is Array and size.size() == 2 and (size[0] is float or size[0] is int) and (size[1] is float or size[1] is int):
		s = Vector2(clampf(float(size[0]), MIN_METRES, MAX_METRES), clampf(float(size[1]), MIN_METRES, MAX_METRES))
	return {name = name, size = s}
