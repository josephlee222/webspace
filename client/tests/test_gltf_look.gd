extends GutTest
## Voxel plan VX-1: glTF extras ws:visible_from / ws:visible_until become
## visibility ranges, QualityManager shortens them on weaker tiers, and a
## space's PNG textures get mipmaps.

const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")

var _path := ""


func after_each() -> void:
	if _path != "":
		DirAccess.remove_absolute(_path)
		_path = ""


func _load(bytes: PackedByteArray) -> Node3D:
	_path = OS.get_user_data_dir().path_join("gltf_look_%d.glb" % randi())
	var f := FileAccess.open(_path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(_path)
	assert_true(r.ok(), r.message)
	add_child_autofree(r.root)
	return r.root


func _mesh(root: Node, name: String) -> MeshInstance3D:
	var n := root.find_child(name, true, false)
	if n is MeshInstance3D:
		return n
	return n.find_children("*", "MeshInstance3D", true, false)[0] if n else null


func test_visible_ranges_from_extras() -> void:
	var root := await _load(GlbBuilder.with_triangle([
		{"name": "Near", "mesh": 0, "extras": {"ws:visible_until": 60}},
		{"name": "Far", "mesh": 0, "extras": {"ws:visible_from": 60.0}},
		{"name": "Group", "extras": {"ws:visible_until": 30}, "children": [4]},
		{"name": "Plain", "mesh": 0},
		{"name": "Leaf", "mesh": 0, "extras": {"ws:visible_until": 500}},
		{"name": "Bad", "mesh": 0, "extras": {"ws:visible_from": 50, "ws:visible_until": 10}},
	]))
	var near := _mesh(root, "Near")
	assert_eq(near.visibility_range_begin, 0.0)
	assert_eq(near.visibility_range_end, 60.0)
	assert_gt(near.visibility_range_end_margin, 0.0, "hysteresis, so the swap doesn't flicker")
	var far := _mesh(root, "Far")
	assert_eq(far.visibility_range_begin, 60.0)
	assert_eq(far.visibility_range_end, 0.0)
	assert_eq(_mesh(root, "Leaf").visibility_range_end, 30.0, "a group's range wins over its children's")
	assert_eq(_mesh(root, "Plain").visibility_range_end, 0.0)
	assert_false(_mesh(root, "Plain").has_meta(WsVisibilityExtension.META))
	assert_eq(_mesh(root, "Bad").visibility_range_end, 0.0, "until below from is ignored")


func test_quality_tiers_shorten_the_ranges() -> void:
	var root := await _load(GlbBuilder.with_triangle([
		{"name": "Near", "mesh": 0, "extras": {"ws:visible_until": 100}},
		{"name": "Far", "mesh": 0, "extras": {"ws:visible_from": 100}},
	]))
	var qm := QualityManager.new()
	qm.target_viewport = SubViewport.new()
	add_child_autofree(qm.target_viewport)
	add_child_autofree(qm)
	qm.set_process(false)
	qm.setup(QualityManager.Tier.LOW)
	qm.apply_to_scene(root)
	var low: float = QualityManager.TIER_SETTINGS[QualityManager.Tier.LOW].view_range
	assert_almost_eq(_mesh(root, "Near").visibility_range_end, 100.0 * low, 0.001)
	assert_almost_eq(_mesh(root, "Far").visibility_range_begin, 100.0 * low, 0.001, "the swap point moves with it")
	qm.setup(QualityManager.Tier.HIGH)
	qm.apply_to_scene(root)
	assert_almost_eq(_mesh(root, "Near").visibility_range_end, 100.0, 0.001, "scaled from the authored distance")


func test_png_textures_get_mipmaps() -> void:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color.ORANGE)
	var out := Image.new()
	var ext := ImageMipmapsExtension.new()
	assert_eq(ext._parse_image_data(GLTFState.new(), img.save_png_to_buffer(), "image/png", out), OK)
	assert_false(out.is_empty())
	assert_true(out.has_mipmaps())
	assert_eq(out.get_size(), Vector2i(16, 16))


func test_ktx2_is_left_to_godot() -> void:
	var out := Image.new()
	var ktx2 := PackedByteArray([0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A])
	assert_eq(ImageMipmapsExtension.new()._parse_image_data(GLTFState.new(), ktx2, "image/ktx2", out), OK)
	assert_true(out.is_empty())


func test_a_space_with_a_png_texture_loads() -> void:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color.ORANGE)
	var root := await _load(GlbBuilder.with_triangle([{"name": "Tile", "mesh": 0}], img.save_png_to_buffer()))
	var mesh := _mesh(root, "Tile")
	var material := mesh.get_active_material(0) as BaseMaterial3D
	assert_not_null(material)
	assert_not_null(material.albedo_texture)
	assert_eq(material.texture_filter, BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS, "the glTF sampler is kept")


func test_the_extensions_are_registered() -> void:
	assert_has(GltfExtensions.EXTENSIONS, WsVisibilityExtension)
	assert_has(GltfExtensions.EXTENSIONS, ImageMipmapsExtension)
