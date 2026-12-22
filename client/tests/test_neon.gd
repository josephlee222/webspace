extends GutTest
## v0.4.0 M20-A: neon glow, holograms and voxels lit by baked spill
## (WsNeon), from WS_material in the kit's files; animation rows are
## clamped to safe speeds and Reduce motion holds every sign steady.

const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")
const PINK_NEON := {
	"name": "voxel_neon",
	"pbrMetallicRoughness": {"baseColorFactor": [1.0, 0.2, 0.6, 1.0], "roughnessFactor": 0.4},
	"emissiveFactor": [1.0, 0.2, 0.6],
	"extensions": {"WS_material": {"kind": "neon", "strength": "TEXCOORD_1",
		"anims": [{"kind": "pulse", "speed": 1.0, "phase": 0.25}]}},
}

var _paths: Array[String] = []


func after_each() -> void:
	for p in _paths:
		DirAccess.remove_absolute(p)
	_paths.clear()
	WsNeon.set_motion(true)


func _load(bytes: PackedByteArray) -> Node3D:
	var path := OS.get_user_data_dir().path_join("neon_%d.glb" % randi())
	_paths.append(path)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	return await _load_path(path)


func _load_path(path: String) -> Node3D:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(path)
	assert_true(r.ok(), r.message)
	if not r.ok():
		return null
	add_child_autofree(r.root)
	return r.root


func _materials(root: Node) -> Array[Material]:
	var out: Array[Material] = []
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(s)
			if m and not m in out:
				out.append(m)
	return out


func test_settings_of_each_kind() -> void:
	var neon := WsNeon.settings_of(PINK_NEON)
	assert_eq(neon.kind, "neon")
	assert_eq(neon.anims[1], Vector4(WsNeon.ANIMS.pulse, 1.0, 0.25, 0.0), "row 1 is the first animation")
	assert_eq(neon.anims[0], Vector4.ZERO, "row 0 stays still")
	assert_eq(WsNeon.settings_of({"extensions": {"WS_material": {"kind": "holo", "strength": "TEXCOORD_1"}}}).kind,
			"holo")
	assert_eq(WsNeon.settings_of({"extensions": {"WS_material": {"kind": "voxel", "light": "TEXCOORD_1"}}}),
			{"kind": "voxel"})


func test_other_materials_are_not_neon() -> void:
	assert_eq(WsNeon.settings_of({}), {})
	assert_eq(WsNeon.settings_of({"extensions": {"WS_material": {"kind": "water"}}}), {})
	assert_eq(WsNeon.settings_of({"extensions": {"WS_material": {"kind": "voxel", "light": "TEXCOORD_4"}}}), {},
			"a stream this app does not read")
	assert_eq(WsNeon.settings_of({"extensions": {"WS_material": {"kind": "neon"}}}), {}, "no strength stream")
	assert_eq(WsNeon.settings_of({"extensions": "broken"}), {})


func test_animations_are_clamped_and_bad_rows_stay_still() -> void:
	var rows := [
		{"kind": "blink", "speed": 9.0},  # over 3 flashes a second
		{"kind": "strobe", "speed": 1.0},
		{"kind": "scroll", "speed": "fast", "phase": 1.75},
		"junk",
	]
	for i in 20:
		rows.append({"kind": "pulse", "speed": 1.0})
	var t := WsNeon.anim_table(rows)
	assert_eq(t.size(), Contract.MAX_NEON_ANIMS + 1)
	assert_eq(t[1], Vector4(WsNeon.ANIMS.blink, 3.0, 0.0, 0.0), "blink is held at 3 Hz")
	assert_eq(t[2], Vector4.ZERO, "an unknown kind stays still")
	assert_eq(t[3], Vector4(WsNeon.ANIMS.scroll, 1.0, 0.75, 0.0), "speed falls back, phase wraps")
	assert_eq(t[4], Vector4.ZERO)
	assert_eq(t[Contract.MAX_NEON_ANIMS].x, float(WsNeon.ANIMS.pulse), "the table fills up to its last row")
	assert_eq(WsNeon.anim_table("nope").size(), Contract.MAX_NEON_ANIMS + 1)


func test_a_neon_material_gets_the_neon_shader() -> void:
	var root := await _load(GlbBuilder.water_square(PINK_NEON))
	var m := _materials(root)[0] as ShaderMaterial
	assert_not_null(m, "the neon shader replaces Godot's material")
	assert_eq(m.shader, WsNeon.NEON_SHADER)
	assert_eq(m.get_meta(&"ws_neon"), "neon")
	var c := m.get_shader_parameter(&"base_color") as Color
	assert_almost_eq(c.g, Color(1.0, 0.2, 0.6).linear_to_srgb().g, 0.02, "its colour is kept (sRGB, as Godot's)")
	assert_almost_eq(float(m.get_shader_parameter(&"roughness")), 0.4, 0.01)
	var anims: PackedVector4Array = m.get_shader_parameter(&"anims")
	assert_eq(anims[1].x, float(WsNeon.ANIMS.pulse))


func test_plain_glow_stays_godots_material() -> void:
	var glow := {"name": "voxel_glow", "emissiveFactor": [1.0, 0.8, 0.4],
		"pbrMetallicRoughness": {"baseColorFactor": [1.0, 0.8, 0.4, 1.0]}}
	var root := await _load(GlbBuilder.water_square(glow))
	assert_true(_materials(root)[0] is BaseMaterial3D)


func test_reduce_motion_holds_signs_steady() -> void:
	var setting := "shader_globals/%s" % WsNeon.MOTION_GLOBAL
	assert_true(ProjectSettings.has_setting(setting), "the shaders' motion global is declared")
	assert_eq(ProjectSettings.get_setting(setting).get("value"), 1.0, "signs move unless asked not to")
	WsNeon.set_motion(false)
	# The headless test server keeps no globals; a real renderer does.
	var now = RenderingServer.global_shader_parameter_get(WsNeon.MOTION_GLOBAL)
	if now != null:
		assert_eq(now, 0.0)


func test_the_night_corner_has_every_kind_and_its_light() -> void:
	var path := TestSamples.neon_corner_glb()
	assert_true(FileAccess.file_exists(path), "python tools/build.py assets writes the neon corner")
	if not FileAccess.file_exists(path):
		return
	var root := await _load_path(path)
	if root == null:
		return
	var kinds := {}
	for m in _materials(root):
		if m.has_meta(&"ws_neon"):
			kinds[m.get_meta(&"ws_neon")] = true
	assert_eq(kinds.keys().size(), 3, "neon, holo and lit voxels: %s" % [kinds.keys()])
	# Lit voxels carry their baked light in UV2.
	var lit := 0
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(s)
			if m and m.get_meta(&"ws_neon", "") == "voxel":
				var uv2: PackedVector2Array = mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_TEX_UV2]
				assert_eq(uv2.size(), mi.mesh.surface_get_array_len(s))
				for v in uv2:
					if v != Vector2.ZERO:
						lit += 1
	assert_gt(lit, 0, "some voxel corners are lit by a sign")
