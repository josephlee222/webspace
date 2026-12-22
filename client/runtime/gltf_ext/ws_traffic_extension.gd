class_name WsTrafficExtension
extends GLTFDocumentExtension
## Traffic lanes (0.4.0 M24-B) from node extras the voxel kit writes
## (spacegen.traffic):
##
##     {"name": "traffic_avenue", "children": [<model nodes>],
##      "extras": {"ws:traffic": {"path": [[x, y, z], ...], "loop": true,
##                                "speed": 12.0, "count": 40}}}
##
## Each child is one model (its meshes, front facing -Z, riding the path at
## its point (0, 0, 0)); models take turns along the lane. The model nodes
## are swapped for a TrafficLane that draws them as MultiMeshes. Older
## apps show the model nodes only within 1 cm ("ws:visible_until": 0.01),
## so they see no cars at all.
##
## Runs on the loader's worker thread and keeps no state of its own.

const EXTRA := "ws:traffic"


func _import_post(_state: GLTFState, root: Node) -> Error:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var extras: Variant = node.get_meta(&"extras") if node.has_meta(&"extras") else null
		if extras is Dictionary and extras.has(EXTRA):
			_make_lane(node, root)
			continue
		stack.append_array(node.get_children())
	return OK


static func _make_lane(node: Node, root: Node) -> void:
	var data := TrafficLane.read(node.get_meta(&"extras").get(EXTRA))
	var models: Array = []
	for child in node.get_children():
		var meshes: Array[Mesh] = []
		var found: Array = child.find_children("*", "MeshInstance3D", true, false)
		if child is MeshInstance3D:
			found.push_front(child)
		for mi: MeshInstance3D in found:
			if mi.mesh:
				meshes.append(mi.mesh)
		if not meshes.is_empty() and models.size() < Contract.MAX_LANE_MODELS:
			models.append(meshes)
		node.remove_child(child)
		child.free()
	if data.is_empty():
		push_warning("%s: %s is not a lane this app can draw" % [node.name, EXTRA])
		return
	if models.is_empty():
		return
	var lane := TrafficLane.make(data, models)
	node.add_child(lane)
	lane.owner = root
	for cars in lane.get_children():
		cars.owner = root
