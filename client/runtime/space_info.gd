class_name SpaceInfo
extends RefCounted
## Facts about a loaded space that the runtime needs: spawn points and the
## lowest collider (for respawn). Computed once after loading.

## Spawn points by node name (OMI_spawn_point), in scene order.
var spawn_points: Dictionary = {}
## Lowest point of any collision shape, world Y. 0 if there are none.
var lowest_collider_y := 0.0


static func from_scene(root: Node3D) -> SpaceInfo:
	var info := SpaceInfo.new()
	var lowest := INF
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		# Reverse so scene order is kept when popping.
		var kids := node.get_children()
		kids.reverse()
		stack.append_array(kids)
		if node.has_meta(OmiSpawnPointExtension.META) and node is Node3D:
			info.spawn_points[String(node.name)] = node
		if node is CollisionShape3D and node.shape:
			lowest = minf(lowest, _shape_bottom(node))
	info.lowest_collider_y = lowest if lowest != INF else 0.0
	return info


## Where to spawn, by the spec's order: the URL's #name, then the manifest's
## spawn, then the first OMI_spawn_point, then the space origin.
func pick_spawn(fragment := "", manifest_spawn := "") -> Transform3D:
	for name in [fragment, manifest_spawn]:
		if name != "" and spawn_points.has(name):
			return (spawn_points[name] as Node3D).global_transform
	if not spawn_points.is_empty():
		return (spawn_points.values()[0] as Node3D).global_transform
	return Transform3D.IDENTITY


static func _shape_bottom(col: CollisionShape3D) -> float:
	# The debug mesh's AABB covers every shape type (box, capsule, convex,
	# trimesh...). Corners go through the full transform, so rotated and
	# scaled shapes are handled.
	var aabb := col.shape.get_debug_mesh().get_aabb()
	var xf := _global_xform(col)
	var lowest := INF
	for i in 8:
		lowest = minf(lowest, (xf * aabb.get_endpoint(i)).y)
	return lowest


static func _global_xform(node: Node3D) -> Transform3D:
	# Works before the scene is in the tree (global_transform needs the tree).
	var xf := node.transform
	var p := node.get_parent()
	while p is Node3D:
		xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf
