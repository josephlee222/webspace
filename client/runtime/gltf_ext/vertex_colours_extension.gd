class_name VertexColours
extends GLTFDocumentExtension
## Mesh colours that look right in a browser.
##
## glTF stores mesh colours linear. Godot's Compatibility renderer (browsers)
## reads a StandardMaterial3D's mesh colours as sRGB whatever the material says,
## so every voxel came out darker and more colourful than in the app. sRGB
## colours with `vertex_color_is_srgb` on are right on every renderer, so files
## are changed to those as they load. Only where it is needed: the app keeps its
## loads as short as they are.
##
## The app's own shaders keep linear mesh colours (looks/light_space.gdshaderinc).

## Tests set it; else whether the running renderer needs it.
static var needed := RenderingServer.get_current_rendering_method() == "gl_compatibility"


func _import_post_parse(state: GLTFState) -> Error:
	if needed:
		for gm: GLTFMesh in state.get_meshes():
			if gm.mesh:
				store_srgb(gm.mesh)
	return OK


## Changes the colours of every surface a StandardMaterial3D colours from its
## mesh. Runs on the loader's worker thread.
static func store_srgb(mesh: ImporterMesh) -> void:
	for s in mesh.get_surface_count():
		var m := mesh.get_surface_material(s) as StandardMaterial3D
		if m == null or not m.vertex_color_use_as_albedo:
			continue
		var arrays := mesh.get_surface_arrays(s)  # the mesh's own array: changed in place
		if arrays[Mesh.ARRAY_COLOR] is PackedColorArray:
			arrays[Mesh.ARRAY_COLOR] = WebspaceGlb.srgb_colors(arrays[Mesh.ARRAY_COLOR])
		m.vertex_color_is_srgb = true
