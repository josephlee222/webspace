extends GutTest
## docs/authoring.md: Blender exports custom properties as glTF extras, so a
## space made in Blender marks spawn points ("ws:spawn") and portals
## ("ws:link") without an add-on. The OMI extensions win when both exist.

const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")

var _path := ""


func after_each() -> void:
	if _path != "":
		DirAccess.remove_absolute(_path)


func _load(nodes: Array) -> Node3D:
	var roots: Array = []
	for i in nodes.size():
		roots.append(i)
	var bytes := GlbBuilder.build({
		"asset": {"version": "2.0", "generator": "Khronos glTF Blender I/O"},
		"scene": 0,
		"scenes": [{"nodes": roots}],
		"nodes": nodes,
	})
	_path = OS.get_user_data_dir().path_join("blender_extras_%d.glb" % randi())
	var f := FileAccess.open(_path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(_path)
	assert_true(r.ok(), r.message)
	add_child_autofree(r.root)
	return r.root


func test_spawn_points_from_custom_properties() -> void:
	var root := await _load([
		{"name": "Entrance", "translation": [1, 0, 2], "extras": {"ws:spawn": true}},
		{"name": "Balcony", "translation": [0, 4, 0], "extras": {"ws:spawn": "Balcony view"}},
		{"name": "Blender int", "extras": {"ws:spawn": 1}},
		{"name": "Off", "extras": {"ws:spawn": false}},
		{"name": "Plain"},
	])
	var info := SpaceInfo.from_scene(root)
	assert_eq(info.spawn_points.keys(), ["Entrance", "Balcony", "Blender int"])
	assert_eq(info.pick_spawn("Balcony").origin, Vector3(0, 4, 0))
	var balcony: Node = info.spawn_points["Balcony"]
	assert_eq(balcony.get_meta(OmiSpawnPointExtension.META).title, "Balcony view")


func test_portals_from_custom_properties() -> void:
	var root := await _load([
		{"name": "ToGallery", "extras": {"ws:link": "../gallery", "ws:title": "Gallery"}},
		{"name": "Both", "extensions": {"OMI_link": {"uri": "../omi"}}, "extras": {"ws:link": "../extra"}},
		{"name": "Empty", "extras": {"ws:link": ""}},
	])
	var portals := root.find_children("*", "Portal", true, false)
	assert_eq(portals.size(), 2, "an empty link makes no portal")
	assert_eq(root.get_node("ToGallery").get_meta(OmiLinkExtension.META), "../gallery")
	assert_eq(root.get_node("Both").get_meta(OmiLinkExtension.META), "../omi", "OMI_link wins over the extra")
