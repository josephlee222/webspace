extends GutTest
## Voxel plan VX-1: a space's look (sky colours, sun, ambient light, fog,
## edges, sky image) shows while it is open, and the app's own look comes
## back when it closes.

var _look: SpaceEnvironment
var _world: WorldEnvironment
var _sun: DirectionalLight3D
var _base: Environment
var _files: Array[String] = []


func before_each() -> void:
	_base = Environment.new()
	_base.background_mode = Environment.BG_SKY
	_base.sky = Sky.new()
	_base.sky.sky_material = ProceduralSkyMaterial.new()
	_base.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_world = WorldEnvironment.new()
	_world.environment = _base
	add_child_autofree(_world)
	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-50, 30, 0)
	_sun.shadow_enabled = true
	add_child_autofree(_sun)
	_look = SpaceEnvironment.new()
	add_child_autofree(_look)
	_look.attach(_world, _sun)


func after_each() -> void:
	for f in _files:
		DirAccess.remove_absolute(f)
	_files.clear()


const LOOK := {
	"sky_colors": {"top": "#102030", "horizon": "#405060", "ground": "#708090"},
	"sun": {"yaw": -30.0, "elevation": 55.0, "color": "#fff1d6", "energy": 1.5, "shadows": false},
	"ambient": {"color": "#c9d8ff", "energy": 0.6},
	"fog": {"color": "#dfe9ff", "density": 0.01},
	"edges": "crisp",
}


func test_a_space_gets_its_own_copy_of_the_environment() -> void:
	watch_signals(_look)
	_look.apply({"look": LOOK})
	var env := _world.environment
	assert_ne(env, _base, "the app's Environment is never edited")
	var sky := env.sky.sky_material as ProceduralSkyMaterial
	assert_eq(sky.sky_top_color, Color.html("#102030"))
	assert_eq(sky.sky_horizon_color, Color.html("#405060"))
	assert_eq(sky.ground_horizon_color, Color.html("#405060"))
	assert_eq(sky.ground_bottom_color, Color.html("#708090"))
	assert_ne((_base.sky.sky_material as ProceduralSkyMaterial).sky_top_color, Color.html("#102030"))
	assert_eq(env.ambient_light_source, Environment.AMBIENT_SOURCE_COLOR)
	assert_eq(env.ambient_light_color, Color.html("#c9d8ff"))
	assert_almost_eq(env.ambient_light_energy, 0.6, 0.001)
	assert_true(env.fog_enabled)
	assert_almost_eq(env.fog_density, 0.01, 0.0001)
	assert_eq(env.fog_light_color, Color.html("#dfe9ff"))
	var angles := SpaceEnvironment.sun_angles(_sun.transform.basis)
	assert_almost_eq(angles.x, -30.0, 0.01)
	assert_almost_eq(angles.y, 55.0, 0.01)
	assert_eq(_sun.light_color, Color.html("#fff1d6"))
	assert_almost_eq(_sun.light_energy, 1.5, 0.001)
	assert_false(_sun.shadow_enabled)
	assert_true(_look.crisp_edges)
	assert_signal_emitted_with_parameters(_look, "edges_changed", [true])


func test_reset_brings_back_the_app_look() -> void:
	var basis := _sun.transform.basis
	_look.apply({"look": LOOK})
	_look.reset()
	assert_eq(_world.environment, _base)
	assert_true(_sun.transform.basis.is_equal_approx(basis))
	assert_eq(_sun.light_color, Color.WHITE)
	assert_almost_eq(_sun.light_energy, 1.0, 0.001)
	assert_true(_sun.shadow_enabled)
	assert_false(_look.crisp_edges)


func test_the_next_space_starts_from_the_app_look() -> void:
	_look.apply({"look": LOOK})
	_look.apply({"look": {"sun": {"energy": 2.0}}})
	assert_eq(_world.environment, _base, "no fog or sky from the space before")
	assert_almost_eq(_sun.light_energy, 2.0, 0.001)
	assert_true(_sun.shadow_enabled)
	assert_false(_look.crisp_edges)


func test_a_space_without_a_look_changes_nothing() -> void:
	var basis := _sun.transform.basis
	_look.apply({"title": "Plain"})
	assert_eq(_world.environment, _base)
	assert_true(_sun.transform.basis.is_equal_approx(basis))


func test_a_partial_sun_keeps_the_other_angle() -> void:
	var before := SpaceEnvironment.sun_angles(_sun.transform.basis)
	_look.apply({"look": {"sun": {"elevation": 20.0}}})
	var after := SpaceEnvironment.sun_angles(_sun.transform.basis)
	assert_almost_eq(after.x, before.x, 0.01)
	assert_almost_eq(after.y, 20.0, 0.01)


func test_sun_angles_round_trip() -> void:
	for yaw in [-170.0, -30.0, 0.0, 90.0, 135.0]:
		for elevation in [0.0, 30.0, 89.0]:
			var a := SpaceEnvironment.sun_angles(SpaceEnvironment.sun_basis(yaw, elevation))
			assert_almost_eq(a.x, yaw, 0.01)
			assert_almost_eq(a.y, elevation, 0.01)
	var down := -SpaceEnvironment.sun_basis(0.0, 90.0).z
	assert_almost_eq(down.y, -1.0, 0.001, "90 degrees shines straight down")


func test_the_sky_image_replaces_the_sky_once_decoded() -> void:
	var path := _png(64, 32)
	_look.apply({"look": LOOK, "sky": "https://a.example/sky.png"})
	_look.show_sky_image("https://a.example/sky.png", path)
	await wait_for_signal(_look.sky_image_shown, 5.0)
	var material := _world.environment.sky.sky_material as PanoramaSkyMaterial
	assert_not_null(material)
	assert_eq(_world.environment.background_mode, Environment.BG_SKY)
	assert_eq(_base.sky.sky_material.get_class(), "ProceduralSkyMaterial", "the app's sky is untouched")


func test_a_sky_image_for_another_space_is_dropped() -> void:
	var path := _png(8, 4)
	watch_signals(_look)
	_look.apply({"sky": "https://a.example/old.png"})
	_look.show_sky_image("https://a.example/other.png", path)
	_look.show_sky_image("https://a.example/old.png", path)
	_look.reset()  # the space closed while the image decoded
	await wait_process_frames(5)
	assert_signal_not_emitted(_look, "sky_image_shown")
	assert_eq(_world.environment, _base)


func test_decode_sky_reads_known_kinds_only() -> void:
	assert_not_null(SpaceEnvironment.decode_sky(_png(8, 4)))
	var junk := OS.get_user_data_dir().path_join("sky_junk_%d.bin" % randi())
	_files.append(junk)
	var f := FileAccess.open(junk, FileAccess.WRITE)
	f.store_buffer("not an image at all".to_utf8_buffer())
	f.close()
	assert_null(SpaceEnvironment.decode_sky(junk))
	assert_null(SpaceEnvironment.decode_sky("user://does_not_exist.png"))


func test_image_kind_by_first_bytes() -> void:
	var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	assert_eq(ImageKind.of(img.save_png_to_buffer()), ImageKind.PNG)
	assert_eq(ImageKind.of(img.save_jpg_to_buffer()), ImageKind.JPEG)
	assert_eq(ImageKind.of(img.save_webp_to_buffer()), ImageKind.WEBP)
	assert_eq(ImageKind.of(PackedByteArray([0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0, 0])), ImageKind.KTX2)
	assert_eq(ImageKind.of(PackedByteArray([1, 2, 3])), ImageKind.UNKNOWN)
	assert_eq(ImageKind.of(PackedByteArray()), ImageKind.UNKNOWN)
	var back := Image.new()
	assert_eq(ImageKind.decode(img.save_webp_to_buffer(), back), OK)
	assert_eq(back.get_size(), Vector2i(4, 4))


func _png(w: int, h: int) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color.CORNFLOWER_BLUE)
	var path := OS.get_user_data_dir().path_join("sky_%d.png" % randi())
	img.save_png(path)
	_files.append(path)
	return path
