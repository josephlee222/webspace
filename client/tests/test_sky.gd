extends GutTest
## v0.2 M8-A: the drawn sky (environment.skybox): presets, the space's own
## fields on top, the day-and-night blend and its shared clock, quality
## tiers, image and cubemap skies over a skybox, and Settings > Animated sky.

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
	_world = WorldEnvironment.new()
	_world.environment = _base
	add_child_autofree(_world)
	_sun = DirectionalLight3D.new()
	add_child_autofree(_sun)
	_look = SpaceEnvironment.new()
	add_child_autofree(_look)
	_look.attach(_world, _sun)


func after_each() -> void:
	for f in _files:
		DirAccess.remove_absolute(f)
	_files.clear()


func test_every_preset_sets_every_field() -> void:
	var keys := (SkyPresets.PRESETS[SkyPresets.DEFAULT] as Dictionary).keys()
	keys.sort()
	for name: String in Contract.SKY_PRESETS:
		var k := (SkyPresets.PRESETS[name] as Dictionary).keys()
		k.sort()
		assert_eq(k, keys, "%s has the same fields as %s" % [name, SkyPresets.DEFAULT])
		assert_true(SkyPresets.look(name).top is Color, "colours are parsed")
	assert_eq(SkyPresets.look(&"aurora"), SkyPresets.look(SkyPresets.DEFAULT), "an unknown preset is the default")


func test_the_space_fields_override_the_preset() -> void:
	var l := SkyPresets.with_space(SkyPresets.look(&"pastel"), {
		"sky_colors": {"top": "#102030"}, "sun": {"elevation": 33.0, "shadows": false},
		"ambient": {"energy": 0.2}, "skybox": {"clouds": {"cover": 0.9, "color": "#ff0000"}},
	})
	assert_eq(l.top, Color.html("#102030"))
	assert_eq(l.horizon, SkyPresets.look(&"pastel").horizon, "unset fields keep the preset")
	assert_eq(l.sun_elevation, 33.0)
	assert_false(l.shadows)
	assert_almost_eq(float(l.ambient_energy), 0.2, 0.001)
	assert_almost_eq(float(l.cloud_cover), 0.9, 0.001)
	assert_eq(l.cloud_color, Color.RED)


func test_a_timed_sky_runs_from_day_through_sunset_to_night() -> void:
	var day := SkyPresets.look(&"pastel")
	var noon := SkyPresets.at_hour(day, 12.0)
	assert_eq(noon.top, day.top, "noon is the day look")
	assert_almost_eq(float(noon.sun_elevation), float(day.sun_elevation), 0.01, "the sun peaks at noon")
	assert_false(noon.light_is_moon)
	var midnight := SkyPresets.at_hour(day, 0.0)
	assert_eq(midnight.top, SkyPresets.look(&"night").top)
	assert_true(midnight.light_is_moon, "the moon lights the night")
	assert_gt(float(midnight.moon_elevation), 0.0, "the moon is up at midnight")
	var dusk := SkyPresets.at_hour(day, 18.2)
	assert_lt(float(dusk.sun_elevation), 0.0)
	assert_ne(dusk.top, day.top)
	assert_ne(dusk.top, SkyPresets.look(&"night").top, "dusk is a blend")
	assert_almost_eq(float(SkyPresets.at_hour(day, 15.0).sun_yaw), float(day.sun_yaw) + 45.0, 0.01, "15 degrees an hour")


func test_everyone_on_the_same_clock_sees_the_same_hour() -> void:
	assert_eq(SkyPresets.hour_at(0.0, 6.0, 10.0), 6.0)
	assert_almost_eq(SkyPresets.hour_at(300.0, 6.0, 10.0), 18.0, 0.0001, "half a 10-minute day")
	assert_almost_eq(SkyPresets.hour_at(600.0 * 1000 + 150.0, 6.0, 10.0), 12.0, 0.001, "days repeat")
	assert_eq(SkyPresets.hour_at(12345.0, 9.5, 0.0), 9.5, "no cycle: the hour stays")


func test_a_skybox_draws_the_webspace_sky() -> void:
	_look.apply({"look": {"skybox": {"preset": "night", "horizon": "city"}, "edges": "crisp"}})
	var env := _world.environment
	assert_ne(env, _base, "the app's Environment is never edited")
	var material := env.sky.sky_material as ShaderMaterial
	assert_not_null(material)
	assert_string_contains(material.shader.resource_path, "webspace_sky")
	assert_eq(material.get_shader_parameter(&"horizon_kind"), SkyPresets.HORIZONS.find(&"city"))
	assert_almost_eq(float(material.get_shader_parameter(&"star_amount")), 1.0, 0.001, "night has stars")
	assert_almost_eq(float(material.get_shader_parameter(&"sun_amount")), 0.0, 0.001, "and no sun disc")
	assert_eq(env.ambient_light_source, Environment.AMBIENT_SOURCE_COLOR)
	assert_eq(env.ambient_light_color, SkyPresets.look(&"night").ambient_color)
	assert_almost_eq(_sun.light_energy, float(SkyPresets.look(&"night").sun_energy), 0.001)
	assert_eq(_look.darkness, 1.0)
	assert_true(_look.crisp_edges, "edges still apply")
	_look.reset()
	assert_eq(_world.environment, _base)
	assert_null(_look.space_sky)
	assert_eq(_look.darkness, 0.0)


func test_quality_tiers_pick_the_shader_and_lighting() -> void:
	var low := SpaceSky.from_look({"skybox": {}}, SpaceSky.Tier.LOW, "mobile")
	assert_string_contains(low.material.shader.resource_path, "quarter")
	assert_eq(low.sky.radiance_size, Sky.RADIANCE_SIZE_32)
	assert_eq(low.drift_interval(), -1.0, "clouds stay still on Low")
	var high := SpaceSky.from_look({"skybox": {}}, SpaceSky.Tier.HIGH, "forward_plus")
	assert_string_contains(high.material.shader.resource_path, "webspace_sky.gdshader")
	assert_eq(high.sky.radiance_size, Sky.RADIANCE_SIZE_128)
	assert_eq(high.sky.process_mode, Sky.PROCESS_MODE_INCREMENTAL)
	var compat := SpaceSky.from_look({"skybox": {}}, SpaceSky.Tier.HIGH, "gl_compatibility")
	assert_string_contains(compat.material.shader.resource_path, "inline", "Compatibility has no low-res passes")
	_look.apply({"look": {"skybox": {}}})
	_look.set_quality(SpaceSky.Tier.LOW)
	assert_eq(_world.environment.reflected_light_source, Environment.REFLECTION_SOURCE_DISABLED)
	_look.set_quality(SpaceSky.Tier.MID)
	assert_eq(_world.environment.reflected_light_source, Environment.REFLECTION_SOURCE_SKY)


func test_the_quality_manager_says_when_the_tier_changes() -> void:
	var q := QualityManager.new()
	add_child_autofree(q)
	watch_signals(q)
	q.setup(QualityManager.Tier.LOW)
	assert_signal_emitted_with_parameters(q, "tier_changed", [QualityManager.Tier.LOW])


func test_a_cycling_sky_follows_the_clock() -> void:
	var now := [0.0]
	_look.clock = func() -> float: return now[0]
	watch_signals(_look)
	_look.apply({"look": {"skybox": {"preset": "day", "time": {"hour": 12.0, "cycle_minutes": 10.0}}}})
	assert_true(_look.is_processing(), "a cycling sky ticks")
	assert_eq(_look.darkness, 0.0, "noon at time 0")
	now[0] = 300.0  # half a day later: midnight
	_look.set_quality(SpaceSky.Tier.HIGH)  # ticks at once
	assert_eq(_look.darkness, 1.0)
	assert_signal_emitted(_look, "darkness_changed")
	assert_true(_look.space_sky.look.light_is_moon)


func test_a_still_sky_without_clouds_does_not_tick() -> void:
	_look.apply({"look": {"skybox": {"preset": "day", "clouds": {"speed": 0.0}}}})
	assert_false(_look.is_processing())
	_look.apply({"look": {"sky_colors": {"top": "#102030"}}})
	assert_null(_look.space_sky, "no skybox: the v0.1 sky")
	assert_true(_world.environment.sky.sky_material is ProceduralSkyMaterial)


func test_drifting_clouds_move_a_global_uniform_not_the_material() -> void:
	_look.apply({"look": {"skybox": {"preset": "day"}}})
	_look.set_quality(SpaceSky.Tier.HIGH)
	var material := _look.space_sky.material
	var before: Vector3 = material.get_shader_parameter(&"sun_direction")
	_look._process(1.0)
	_look._process(1.0)
	assert_ne(_look._cloud_offset, Vector2.ZERO, "the clouds moved")
	assert_eq(material.get_shader_parameter(&"sun_direction"), before)
	var still := _look._cloud_offset
	_look.animated = false
	_look._process(1.0)
	assert_eq(_look._cloud_offset, still, "Animated sky off keeps them still")


func test_an_image_sky_replaces_the_drawn_sky_but_keeps_its_light() -> void:
	var path := _png(64, 32, Color.CORNFLOWER_BLUE)
	_look.apply({"look": {"skybox": {"preset": "sunset", "image": "https://a.example/sky.png"}},
		"sky": "https://a.example/sky.png"})
	_look.show_sky_image("https://a.example/sky.png", path)
	await wait_for_signal(_look.sky_image_shown, 5.0)
	assert_true(_world.environment.sky.sky_material is PanoramaSkyMaterial)
	_look._tick_sky()
	assert_true(_world.environment.sky.sky_material is PanoramaSkyMaterial, "ticks keep the image")
	assert_eq(_world.environment.ambient_light_color, SkyPresets.look(&"sunset").ambient_color)


func test_cubemap_faces_make_a_cubemap_sky() -> void:
	var urls := PackedStringArray()
	var paths := PackedStringArray()
	for i in 6:
		urls.append("https://a.example/f%d.png" % i)
		paths.append(_png(16, 16, Color(i / 6.0, 0.5, 0.5)))
	_look.apply({"look": {"skybox": {"preset": "day"}}, "sky_faces": urls})
	_look.show_sky_faces(urls, paths)
	await wait_for_signal(_look.sky_image_shown, 5.0)
	var material := _world.environment.sky.sky_material as ShaderMaterial
	assert_eq(material.shader, SpaceEnvironment.CUBEMAP_SHADER)
	assert_true(material.get_shader_parameter(&"faces") is Cubemap)


func test_faces_of_different_sizes_are_refused() -> void:
	var urls := PackedStringArray()
	var paths := PackedStringArray()
	for i in 6:
		urls.append("https://a.example/f%d.png" % i)
		paths.append(_png(16 if i < 5 else 32, 16 if i < 5 else 32, Color.WHITE))
	watch_signals(_look)
	_look.apply({"look": {"skybox": {}}, "sky_faces": urls})
	_look.show_sky_faces(urls, paths)
	await wait_process_frames(10)
	_look._wait_for_decode()
	await wait_process_frames(2)
	assert_signal_not_emitted(_look, "sky_image_shown")


func test_the_animated_sky_setting_exists() -> void:
	assert_true(UserSettings.DEFAULTS.has(UserSettings.ANIMATED_SKY))
	assert_true(UserSettings.DEFAULTS[UserSettings.ANIMATED_SKY])


func test_presence_clock_falls_back_to_the_device() -> void:
	var p := PresenceSync.new()
	add_child_autofree(p)
	assert_almost_eq(p.now_unix(), Time.get_unix_time_from_system(), 2.0)


func _png(w: int, h: int, color: Color) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(color)
	var path := OS.get_user_data_dir().path_join("sky_%d.png" % randi())
	img.save_png(path)
	_files.append(path)
	return path


func test_the_megacity_skyline_lights_up_at_night() -> void:
	# 0.4.0 M24-B: skyline "megacity" over a "city" horizon (older apps keep the city).
	_look.apply({"look": {"skybox": {"preset": "night", "horizon": "city", "skyline": "megacity"}}})
	var material := _world.environment.sky.sky_material as ShaderMaterial
	assert_eq(material.get_shader_parameter(&"horizon_kind"), SkyPresets.HORIZONS.find(&"megacity"))
	assert_almost_eq(float(material.get_shader_parameter(&"window_amount")), 1.0, 0.001, "windows lit at night")
	assert_true(_look.space_sky.twinkles())
	assert_true(_look.is_processing(), "the windows twinkle")
	_look.set_quality(SpaceSky.Tier.LOW)
	assert_false(_look.space_sky.twinkles(), "no twinkling on Low")
	_look.apply({"look": {"skybox": {"preset": "day", "horizon": "city", "skyline": "megacity"}}})
	material = _world.environment.sky.sky_material as ShaderMaterial
	assert_almost_eq(float(material.get_shader_parameter(&"window_amount")), 0.0, 0.001, "dark windows by day")
	var glow: Vector3 = material.get_shader_parameter(&"city_glow")
	assert_lt(glow.x, SpaceSky.CITY_GLOW.x, "a faint glow by day")
	_look.apply({"look": {"skybox": {"preset": "night", "horizon": "city", "skyline": "skyscrapers"}}})
	material = _world.environment.sky.sky_material as ShaderMaterial
	assert_eq(material.get_shader_parameter(&"horizon_kind"), SkyPresets.HORIZONS.find(&"city"), "unknown: the city")


func test_twinkle_steps_a_global() -> void:
	assert_eq(SpaceSky.twinkle(4095), 0, "wraps")
	assert_eq(SpaceSky.twinkle(7), 8)
