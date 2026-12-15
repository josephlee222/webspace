class_name OmiSpawnPointExtension
extends GLTFDocumentExtension
## Imports OMI_spawn_point: the node keeps its transform and gets metadata
## `ws_spawn_point` = {"title": ..., "team": ..., "group": ...}.
## SpaceInfo.spawn_points() finds them after import.

const EXTENSION := "OMI_spawn_point"
const META := &"ws_spawn_point"


func _get_supported_extensions() -> PackedStringArray:
	return PackedStringArray([EXTENSION])


func _parse_node_extensions(_state: GLTFState, gltf_node: GLTFNode, extensions: Dictionary) -> Error:
	var data = extensions.get(EXTENSION)
	if data is Dictionary:
		gltf_node.set_additional_data(EXTENSION, data)
	return OK


func _import_node(_state: GLTFState, gltf_node: GLTFNode, _json: Dictionary, node: Node) -> Error:
	var data = gltf_node.get_additional_data(EXTENSION)
	if data is Dictionary:
		node.set_meta(META, {
			"title": str(data.get("title", "")),
			"team": str(data.get("team", "")),
			"group": str(data.get("group", "")),
		})
	return OK
