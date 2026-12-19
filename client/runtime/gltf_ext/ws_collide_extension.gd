class_name WsCollideExtension
extends GLTFDocumentExtension
## Fallback collision: a mesh node with extras {"ws:collide": true} gets a
## static trimesh collider, for authors who did not add OMI_physics_body.
##
## OMI_physics_body / OMI_physics_shape themselves are imported by Godot's
## built-in glTF module; this extension only adds the fallback.
##
## A body with extras {"ws:blocks": "avatars"} (v0.3.1: the invisible walls
## round a voxel space's edge) goes on PhysicsLayers.AVATAR_BLOCK, so it
## stops avatars but not the camera or rays.

const EXTRA_KEY := "ws:collide"
const BLOCKS_KEY := "ws:blocks"


func _import_post(_state: GLTFState, root: Node) -> Error:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if node is MeshInstance3D and _wants_collider(node):
			_add_trimesh_body(node)
		elif node is CollisionObject3D and _extra(node, BLOCKS_KEY) == "avatars":
			(node as CollisionObject3D).collision_layer = PhysicsLayers.AVATAR_BLOCK
			(node as CollisionObject3D).collision_mask = 0
	return OK


static func _extra(node: Node, key: String) -> Variant:
	if not node.has_meta("extras"):
		return null
	var extras = node.get_meta("extras")
	return extras.get(key) if extras is Dictionary else null


static func _wants_collider(node: Node) -> bool:
	if not node.has_meta("extras"):
		return false
	var extras = node.get_meta("extras")
	if not (extras is Dictionary and extras.get(EXTRA_KEY, false) == true):
		return false
	# An OMI collider on the same node (or a body above it) wins.
	for child in node.get_children():
		if child is CollisionObject3D:
			return false
	return not (node.get_parent() is CollisionObject3D)


static func _add_trimesh_body(mesh_node: MeshInstance3D) -> void:
	if mesh_node.mesh == null:
		return
	var shape := mesh_node.mesh.create_trimesh_shape()
	if shape == null:
		return
	var body := StaticBody3D.new()
	body.name = "ws_collide"
	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	mesh_node.add_child(body)
	# Keep ownership consistent with the rest of the generated scene, so the
	# scene can be packed or saved like an imported one.
	body.owner = mesh_node.owner if mesh_node.owner else mesh_node
	col.owner = body.owner
