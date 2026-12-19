class_name OmiLinkExtension
extends GLTFDocumentExtension
## Imports OMI_link (https://github.com/omigroup/gltf-extensions, OMI_link):
## a node with {"uri": "..."} becomes a walk-through portal. The node gets a
## Portal (Area3D) child; the raw uri is kept and resolved against the
## manifest URL when the space is swapped in (SpaceRuntime), since the
## importer does not know where the file came from.
##
## Optional extras on the same node (spec "ws:* extras"):
##   "ws:portal_size": [w, h, d] trigger box in metres (default 1.6 x 2.4 x 0.6)
##   "ws:title": label shown on the preview card before the target answers
##   "ws:link": the uri, for nodes without OMI_link: Blender exports custom
##     properties as extras, so authors need no add-on (docs/authoring.md)
##   "ws:portal_style": frame, surface, particles, label... (PortalStyle,
##     docs/portals.md#styles)

const EXTENSION := "OMI_link"
const EXTRA_LINK := "ws:link"
const META := &"ws_link"
const DEFAULT_SIZE := Vector3(1.6, 2.4, 0.6)
const MAX_URI := 2048


func _get_supported_extensions() -> PackedStringArray:
	return PackedStringArray([EXTENSION])


func _parse_node_extensions(_state: GLTFState, gltf_node: GLTFNode, extensions: Dictionary) -> Error:
	var data = extensions.get(EXTENSION)
	if data is Dictionary and data.get("uri") is String:
		var uri: String = data["uri"]
		if not uri.is_empty() and uri.length() <= MAX_URI:
			gltf_node.set_additional_data(EXTENSION, uri)
	return OK


func _import_node(_state: GLTFState, gltf_node: GLTFNode, json: Dictionary, node: Node) -> Error:
	var extras: Dictionary = json.get("extras", {}) if json.get("extras") is Dictionary else {}
	var uri = gltf_node.get_additional_data(EXTENSION)
	if not uri is String and extras.get(EXTRA_LINK) is String:
		var u: String = extras[EXTRA_LINK]
		if not u.is_empty() and u.length() <= MAX_URI:
			uri = u
	if not uri is String or not node is Node3D:
		return OK
	var size := DEFAULT_SIZE
	var s = extras.get("ws:portal_size")
	if s is Array and s.size() == 3:
		size = Vector3(
			clampf(float(s[0]), 0.2, 50.0), clampf(float(s[1]), 0.2, 50.0), clampf(float(s[2]), 0.2, 50.0)
		)
	var style := PortalStyle.parse(extras.get(PortalStyle.EXTRA))
	var portal := Portal.create(uri, size, str(extras.get("ws:title", "")), style)
	node.add_child(portal)
	node.set_meta(META, uri)
	return OK
