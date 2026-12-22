@tool
extends EditorScenePostImport
## Import script of the built-in avatars: their mesh colours go into the app as
## sRGB with the material saying so, which every renderer shows alike. (glTF's
## linear ones come out dark in browsers, see VertexColours, which does the same
## for files loaded at run time.)


func _post_import(scene: Node) -> Object:
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		var old := mi.mesh as ArrayMesh
		if old == null or old.get_blend_shape_count() > 0:
			continue
		var mesh := ArrayMesh.new()
		mesh.resource_name = old.resource_name
		for s in old.get_surface_count():
			var arrays := old.surface_get_arrays(s)
			var m := old.surface_get_material(s) as StandardMaterial3D
			if m and m.vertex_color_use_as_albedo and arrays[Mesh.ARRAY_COLOR] is PackedColorArray:
				var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
				for i in colours.size():
					colours[i] = colours[i].linear_to_srgb()
				arrays[Mesh.ARRAY_COLOR] = colours
				m.vertex_color_is_srgb = true
			mesh.add_surface_from_arrays(old.surface_get_primitive_type(s), arrays, [], {},
				old.surface_get_format(s) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
			mesh.surface_set_name(s, old.surface_get_name(s))
			mesh.surface_set_material(s, m if m else old.surface_get_material(s))
		mi.mesh = mesh
	return scene
