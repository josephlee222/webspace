class_name WsMaterialExtension
extends GLTFDocumentExtension
## WS_material: swaps glTF materials for the app's own shaders before the
## scene is made.
##
## - Water (v0.2 M8.8): a WsWater material, and a record of where the
##   water's surfaces are, so SpaceWater can slow a wading avatar and tint
##   the view under water (M8.9).
## - Neon (0.4.0 M20-A): WsNeon neon glow, holograms and voxels lit by
##   baked neon spill.
##
## Runs on the loader's worker thread and keeps no state of its own (Godot
## shares one instance between loads).

## Root meta: PackedFloat32Array, RECT_STRIDE floats per water surface
## rectangle in the scene root's space: min x, min z, max x, max z, height,
## then the water's colour r, g, b.
const META := &"ws_water"
const RECT_STRIDE := 8
## A triangle whose normal points up this much is part of a surface.
const UP_DOT := 0.7
## Water surfaces above this many rectangles are not recorded (wading then
## simply doesn't happen): a safety cap for huge oceans of tiny quads.
const MAX_RECTS := 20_000


func _get_supported_extensions() -> PackedStringArray:
	return PackedStringArray(["WS_material"])


func _import_post_parse(state: GLTFState) -> Error:
	var json_materials: Array = state.json.get("materials", []) if state.json else []
	var materials := state.get_materials()
	var swapped := {}  # Godot's material -> the app's material
	for i in mini(json_materials.size(), materials.size()):
		var swap := _material(json_materials[i], materials[i]) if json_materials[i] is Dictionary else null
		if swap:
			swapped[materials[i]] = swap
			materials[i] = swap
	if swapped.is_empty():
		return OK
	state.set_materials(materials)
	var water_meshes := {}  # mesh index -> surface indices that are water
	var meshes := state.get_meshes()
	for mi in meshes.size():
		var gm: GLTFMesh = meshes[mi]
		var im: ImporterMesh = gm.mesh
		if im == null:
			continue
		for s in im.get_surface_count():
			var m := im.get_surface_material(s)
			if swapped.has(m):
				im.set_surface_material(s, swapped[m])
				if swapped[m].has_meta(&"ws_water"):
					water_meshes.get_or_add(mi, []).append(s)
		var instance := gm.instance_materials
		for k in instance.size():
			if swapped.has(instance[k]):
				instance[k] = swapped[instance[k]]
		gm.instance_materials = instance
	if not water_meshes.is_empty():
		state.set_additional_data(META, _surfaces(state, water_meshes))
	return OK


## The app's material for a glTF material, or null to keep Godot's.
static func _material(json: Dictionary, source: Material) -> Material:
	var water := WsWater.settings_of(json)
	if not water.is_empty():
		return WsWater.material(source, water)
	var neon := WsNeon.settings_of(json)
	if not neon.is_empty():
		return WsNeon.material(source, neon)
	return null


func _import_post(state: GLTFState, root: Node) -> Error:
	var rects: PackedFloat32Array = state.get_additional_data(META) if state.get_additional_data(META) else PackedFloat32Array()
	if not rects.is_empty():
		root.set_meta(META, rects)
	return OK


## The upward-facing rectangles of every water surface, in root space.
static func _surfaces(state: GLTFState, water_meshes: Dictionary) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var seen := {}
	var nodes := state.get_nodes()
	var meshes := state.get_meshes()
	for ni in nodes.size():
		var node: GLTFNode = nodes[ni]
		if not water_meshes.has(node.mesh):
			continue
		var xf := _global_xform(nodes, ni)
		var im: ImporterMesh = meshes[node.mesh].mesh
		for s in water_meshes[node.mesh]:
			_add_surface(im, s, xf, out, seen)
			if out.size() >= MAX_RECTS * RECT_STRIDE:
				push_warning("water: more than %d surface rectangles; wading is off" % MAX_RECTS)
				return PackedFloat32Array()
	return out


static func _add_surface(im: ImporterMesh, s: int, xf: Transform3D, out: PackedFloat32Array, seen: Dictionary) -> void:
	var arrays := im.get_surface_arrays(s)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors = arrays[Mesh.ARRAY_COLOR]
	var index = arrays[Mesh.ARRAY_INDEX]
	var base := Color.WHITE
	var material := im.get_surface_material(s)
	if material is ShaderMaterial:
		base = material.get_shader_parameter(&"base_color")
	var count: int = index.size() if index != null and index.size() > 0 else verts.size()
	for t in range(0, count - 2, 3):
		var ia: int = index[t] if index != null and index.size() > 0 else t
		var ib: int = index[t + 1] if index != null and index.size() > 0 else t + 1
		var ic: int = index[t + 2] if index != null and index.size() > 0 else t + 2
		var a := xf * verts[ia]
		var b := xf * verts[ib]
		var c := xf * verts[ic]
		var n := (b - a).cross(c - a)
		if n.length_squared() < 1e-12 or absf(n.normalized().y) < UP_DOT:
			continue
		var lo := Vector2(minf(a.x, minf(b.x, c.x)), minf(a.z, minf(b.z, c.z)))
		var hi := Vector2(maxf(a.x, maxf(b.x, c.x)), maxf(a.z, maxf(b.z, c.z)))
		var y := maxf(a.y, maxf(b.y, c.y))
		# Both triangles of a quad have the quad's bounds: keep one.
		var key := Vector4(snappedf(lo.x, 0.001), snappedf(lo.y, 0.001), snappedf(hi.x, 0.001), snappedf(hi.y, 0.001))
		if seen.has(key) and is_equal_approx(seen[key], y):
			continue
		seen[key] = y
		var col := base
		if colors is PackedColorArray and colors.size() > ia:
			col = base * colors[ia]
		out.append_array([lo.x, lo.y, hi.x, hi.y, y, col.r, col.g, col.b])


static func _global_xform(nodes: Array[GLTFNode], i: int) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var guard := 0
	while i >= 0 and i < nodes.size() and guard < 256:
		xf = nodes[i].xform * xf
		i = nodes[i].parent
		guard += 1
	return xf
