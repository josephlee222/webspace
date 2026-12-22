extends GutTest
## Spaces look alike in a browser (Godot's Compatibility renderer) and in the
## app: what is done for it where files load and where the light is set.
## `build.py looks` compares the pictures themselves.


func after_each() -> void:
	VertexColours.needed = false
	SunPass.needed = false


func _env(ambient := Color(0.8, 0.85, 1.0), energy := 0.6) -> Environment:
	var env := Environment.new()
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = ambient
	env.ambient_light_energy = energy
	return env


func _sun(energy: float, shadows := true) -> DirectionalLight3D:
	var sun: DirectionalLight3D = autofree(DirectionalLight3D.new())
	sun.light_color = Color(1.0, 0.95, 0.85)
	sun.light_energy = energy
	sun.shadow_enabled = shadows
	return sun


func test_the_app_keeps_its_sun() -> void:
	var sun := _sun(1.4)
	SunPass.balance(sun, _env())
	assert_almost_eq(sun.light_energy, 1.4, 1e-5)
	assert_eq(sun.light_color, Color(1.0, 0.95, 0.85))


func test_a_browser_sun_adds_up_to_the_same_screen_colour() -> void:
	SunPass.needed = true
	for ambient: float in [0.05, 0.3, 0.8]:
		for energy: float in [0.1, 1.0, 1.6]:
			var env := _env(Color.WHITE, ambient)
			var added := SunPass.added(ambient, energy, env)
			var white := SunPass._filmic(1.0)
			var k := SunPass.REFERENCE
			var both := SunPass._screen(k * (ambient + energy * SunPass.FACING), true, white)
			var apart := SunPass._screen(k * ambient, true, white) + SunPass._screen(k * added * SunPass.FACING, true, white)
			assert_almost_eq(apart, both, 0.003, "sky %s, sun %s" % [ambient, energy])
			assert_lt(added, energy)


func test_a_browser_sun_without_shadows_or_light_is_left_alone() -> void:
	SunPass.needed = true
	var plain := _sun(1.4, false)  # drawn with everything else: right as it is
	SunPass.balance(plain, _env())
	assert_almost_eq(plain.light_energy, 1.4, 1e-5)
	var night := _sun(0.0)
	SunPass.balance(night, _env())
	assert_eq(night.light_energy, 0.0)


func test_a_second_look_starts_from_the_apps_sun() -> void:
	SunPass.needed = true
	var world: WorldEnvironment = autofree(WorldEnvironment.new())
	world.environment = _env()
	var sun := _sun(1.4)
	var look: SpaceEnvironment = add_child_autofree(SpaceEnvironment.new())
	look.attach(world, sun)
	look.apply({"look": {"sun": {"energy": 1.0}}})
	var once := sun.light_energy
	assert_lt(once, 1.0)
	look.apply({"look": {"sun": {"energy": 1.0}}})
	assert_almost_eq(sun.light_energy, once, 1e-5, "not balanced twice")


func test_mesh_colours_are_stored_for_the_renderer() -> void:
	var before := await _colours()
	assert_false(before.srgb, "the app keeps glTF's linear colours")
	VertexColours.needed = true
	var after := await _colours()
	assert_true(after.srgb)
	assert_gt(before.colours.size(), 0)
	assert_eq(after.colours.size(), before.colours.size())
	for i in mini(before.colours.size(), 200):
		var want := (before.colours[i] as Color).linear_to_srgb()
		assert_almost_eq(after.colours[i].r, want.r, 0.02)
		assert_almost_eq(after.colours[i].b, want.b, 0.02)


## The colours of the scene's first mesh that Godot's own material draws.
func _colours() -> Dictionary:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.plaza_glb())
	assert_true(r.ok(), r.message)
	autofree(r.root)
	for mi: MeshInstance3D in r.root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(s) as StandardMaterial3D
			var colours: Variant = mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_COLOR]
			if m and m.vertex_color_use_as_albedo and colours is PackedColorArray:
				return {srgb = m.vertex_color_is_srgb, colours = colours}
	return {srgb = false, colours = PackedColorArray()}


func test_the_built_in_avatars_say_how_their_colours_are_stored() -> void:
	for id: StringName in AvatarCatalog.MODELS:
		var avatar: Node = autofree((load(AvatarCatalog.MODELS[id]) as PackedScene).instantiate())
		for mi: MeshInstance3D in avatar.find_children("*", "MeshInstance3D", true, false):
			var m := mi.mesh.surface_get_material(0) as StandardMaterial3D
			assert_true(m.vertex_color_is_srgb, "%s: %s" % [id, mi.name])


func test_the_sky_gets_linear_colours_in_a_browser() -> void:
	var look := {"skybox": {"preset": "day"}}
	var app := SpaceSky.from_look(look, SpaceSky.Tier.LOW, "mobile")
	var browser := SpaceSky.from_look(look, SpaceSky.Tier.LOW, "gl_compatibility")
	for sky: SpaceSky in [app, browser]:
		sky.apply(sky.day, null, null)
	var stored: Color = app.material.get_shader_parameter(&"sky_top")
	assert_eq(browser.material.get_shader_parameter(&"sky_top"), stored.srgb_to_linear())


func test_cars_keep_their_colours_in_a_browser() -> void:
	var lane: TrafficLane = null
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb("res://tests/fixtures/traffic/town12/scene.glb")
	assert_true(r.ok(), r.message)
	add_child_autofree(r.root)
	for n in r.root.find_children("*", "Node3D", true, false):
		if n is TrafficLane:
			lane = n
	assert_not_null(lane)
	var cars := lane.find_children("*", "MultiMeshInstance3D", true, false)
	assert_gt(cars.size(), 0)
	# (Without a screen the colours themselves cannot be read back.)
	assert_true((cars[0] as MultiMeshInstance3D).multimesh.use_colors, "black without")
