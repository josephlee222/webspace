class_name OmiSpawnPointExtension
extends GLTFDocumentExtension
## Imports OMI_spawn_point: the node keeps its transform and gets metadata
## `ws_spawn_point` = {"title": ..., "team": ..., "group": ...}.
## SpaceInfo.spawn_points() finds them after import.
##
## A node without the extension but with the extra "ws:spawn" (true, or a
## title) is a spawn point too: Blender writes custom properties as extras.

const EXTENSION := "OMI_spawn_point"
const META := &"ws_spawn_point"
const EXTRA := "ws:spawn"


func _get_supported_extensions() -> PackedStringArray:
	return PackedStringArray([EXTENSION])


func _parse_node_extensions(_state: GLTFState, gltf_node: GLTFNode, extensions: Dictionary) -> Error:
	var data = extensions.get(EXTENSION)
	if data is Dictionary:
		gltf_node.set_additional_data(EXTENSION, data)
	return OK


func _import_node(_state: GLTFState, gltf_node: GLTFNode, json: Dictionary, node: Node) -> Error:
	var data = gltf_node.get_additional_data(EXTENSION)
	var extras = json.get("extras")
	if not data is Dictionary and extras is Dictionary:
		var mark = extras.get(EXTRA)
		if mark is bool and mark or (mark is float or mark is int) and mark != 0:
			data = {}
		elif mark is String and not mark.is_empty():
			data = {"title": mark}
	if data is Dictionary:
		node.set_meta(META, {
			"title": str(data.get("title", "")),
			"team": str(data.get("team", "")),
			"group": str(data.get("group", "")),
		})
	return OK
