extends GutTest
## v0.2 M8-B: water materials from WS_material and Blender extras, where the
## water is (WaterSurfaces), wading, ripples and the view under water
## (SpaceWater), and a space's lamps (SpaceLights).

const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")
const VOXEL_WATER := {
	"name": "voxel_water", "alphaMode": "BLEND",
	"pbrMetallicRoughness": {"baseColorFactor": [1.0, 1.0, 1.0, 0.72]},
	"extensions": {"WS_material": {"kind": "water", "flow": "TEXCOORD_0", "shore": "TEXCOORD_1"}},
}

var _paths: Array[String] = []
var _look: SpaceEnvironment
var _world: WorldEnvironment


func before_each() -> void:
	_world = WorldEnvironment.new()
	_world.environment = Environment.new()
	add_child_autofree(_world)
	var sun := DirectionalLight3D.new()
	add_child_autofree(sun)
	_look = SpaceEnvironment.new()
	add_child_autofree(_look)
	_look.attach(_world, sun)


func after_each() -> void:
	for p in _paths:
		DirAccess.remove_absolute(p)
	_paths.clear()


func _load(bytes: PackedByteArray) -> Node3D:
	var path := OS.get_user_data_dir().path_join("water_%d.glb" % randi())
	_paths.append(path)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(path)
	assert_true(r.ok(), r.message)
	add_child_autofree(r.root)
	return r.root


func _water_material(root: Node) -> Material:
	var mesh := (root.find_child("Water", true, false) as MeshInstance3D).mesh
	return mesh.surface_get_material(0)


func test_the_extension_is_registered() -> void:
	assert_has(GltfExtensions.EXTENSIONS, WsMaterialExtension)


func test_voxel_water_gets_the_water_shader_and_its_surface() -> void:
	var root := await _load(GlbBuilder.water_square(VOXEL_WATER, 1.5, 4.0))
	var m := _water_material(root) as ShaderMaterial
	assert_not_null(m, "the water shader replaces Godot's material")
	assert_eq(m.shader, WsWater.SHADER)
	assert_almost_eq((m.get_shader_parameter(&"base_color") as Color).a, 0.72, 0.01, "its alpha is kept")
	assert_true(m.get_shader_parameter(&"vertex_flow"), "flow comes from TEXCOORD_0")
	assert_true(m.get_shader_parameter(&"vertex_shore"), "shore comes from TEXCOORD_1")
	assert_not_null(m.get_shader_parameter(&"normal_a"))
	var rects: PackedFloat32Array = root.get_meta(WsMaterialExtension.META)
	assert_eq(rects.size(), WsMaterialExtension.RECT_STRIDE, "both triangles of the square make one rectangle")
	assert_eq(Array(rects.slice(0, 5)), [-2.0, -2.0, 2.0, 2.0, 1.5])


func test_blender_water_from_material_extras() -> void:
	var root := await _load(GlbBuilder.water_square({"name": "pond",
		"pbrMetallicRoughness": {"baseColorFactor": [0.2, 0.4, 0.8, 0.6]},
		"extras": {"ws:kind": "water", "ws:flow": [1.5, -0.5]}}))
	var m := _water_material(root) as ShaderMaterial
	assert_not_null(m)
	assert_false(m.get_shader_parameter(&"vertex_flow"), "Blender UVs are not flow")
	assert_false(m.get_shader_parameter(&"vertex_shore"))
	assert_eq(m.get_shader_parameter(&"flow"), Vector2(1.5, -0.5))
	assert_eq(WsWater.settings_of({"extras": {"ws:kind": "water", "ws:flow": [99, 0]}}).flow,
			Vector2(WsWater.MAX_FLOW, 0), "flow is clamped")


func test_other_materials_are_left_alone() -> void:
	var root := await _load(GlbBuilder.water_square({"name": "stone"}))
	assert_false(_water_material(root) is ShaderMaterial)
	assert_false(root.has_meta(WsMaterialExtension.META))


func test_surfaces_are_found_by_point() -> void:
	var root := await _load(GlbBuilder.water_square(VOXEL_WATER, 1.0, 4.0))
	root.position = Vector3(10, 0, 0)
	var w := WaterSurfaces.new()
	assert_true(w.add(root))
	assert_false(w.add(root), "a root is added once")
	assert_eq(w.surface_at(Vector3(10.5, 0.2, 1.0)), 0, "in the moved square, below its surface")
	assert_eq(w.surface_at(Vector3(0.5, 0.2, 1.0)), -1, "where the square was before it moved")
	assert_eq(w.surface_at(Vector3(10.5, 1.5, 1.0)), -1, "above the water")
	assert_eq(w.surface_at(Vector3(10.5, 1.0 - WaterSurfaces.ABOVE - 1.0, 1.0)), -1, "far below is another place")
	assert_almost_eq(w.height(0), 1.0, 0.001)
	w.remove(root)
	assert_true(w.is_empty())


func _water_with_avatar(depth: float) -> Array:
	var root := await _load(GlbBuilder.water_square(VOXEL_WATER, depth, 6.0))
	var avatar := AvatarController.new()
	avatar.process_mode = Node.PROCESS_MODE_DISABLED
	add_child_autofree(avatar)
	var water := SpaceWater.new()
	water.avatar = avatar
	water.environment = _look
	var cam := Camera3D.new()
	add_child_autofree(cam)
	cam.global_position = Vector3(0, depth + 2.0, 0)
	water.camera = cam
	add_child_autofree(water)
	water.add(root)
	return [water, avatar, cam, root]


func test_deep_water_slows_the_avatar_and_shallow_water_does_not() -> void:
	var parts: Array = await _water_with_avatar(0.6)
	var water: SpaceWater = parts[0]
	var avatar: AvatarController = parts[1]
	water._physics_process(0.016)
	assert_eq(water.wading_rect, 0)
	assert_eq(avatar.speed_scale, SpaceWater.WADE_SPEED, "0.6 m deep")
	avatar.global_position.y = 0.3
	water._physics_process(0.016)
	assert_eq(avatar.speed_scale, 1.0, "0.3 m deep is a paddle")
	avatar.global_position = Vector3(5, 0, 5)
	water._physics_process(0.016)
	assert_eq(water.wading_rect, -1)


func test_wading_leaves_pooled_ripples() -> void:
	var parts: Array = await _water_with_avatar(0.3)
	var water: SpaceWater = parts[0]
	var avatar: AvatarController = parts[1]
	avatar.velocity = Vector3(1.5, 0, 0)
	for i in 40:
		water._physics_process(SpaceWater.RIPPLE_EVERY)
	assert_between(water.active_ripples(), 1, SpaceWater.RIPPLES, "rings are pooled")
	assert_eq(water.get_child_count(), SpaceWater.RIPPLES, "no more rings than the pool")
	avatar.velocity = Vector3.ZERO
	for i in 10:
		water._physics_process(SpaceWater.RIPPLE_LIFE)
	assert_eq(water.active_ripples(), 0, "standing still, the rings fade")


func test_under_water_the_fog_takes_the_water_colour() -> void:
	var parts: Array = await _water_with_avatar(1.0)
	var water: SpaceWater = parts[0]
	var cam: Camera3D = parts[2]
	var env := _world.environment
	env.fog_enabled = false
	cam.global_position = Vector3(0, 0.5, 0)
	water._physics_process(0.016)
	assert_true(_look.underwater)
	assert_true(_world.environment.fog_enabled)
	assert_almost_eq(_world.environment.fog_density, SpaceEnvironment.UNDERWATER_FOG, 0.001)
	cam.global_position = Vector3(0, 1.5, 0)
	water._physics_process(0.016)
	assert_false(_look.underwater)
	assert_false(_world.environment.fog_enabled, "the space's own fog is back")


func test_closing_the_space_dries_off() -> void:
	var parts: Array = await _water_with_avatar(0.8)
	var water: SpaceWater = parts[0]
	var avatar: AvatarController = parts[1]
	water._physics_process(0.016)
	water.clear()
	assert_eq(avatar.speed_scale, 1.0)
	assert_false(water.is_physics_processing())


## A scene with lamps: n point lights in a row (1 m apart) plus extras.
func _lamps(lights: Array) -> Node3D:
	return await _load(GlbBuilder.water_square({"name": "stone"}, 0.0, 2.0, lights))


func _point(x: float, extras := {}) -> Dictionary:
	var l := {"light": {"type": "point", "intensity": 4.0 * PI * 2.0, "range": 5.0}, "at": [x, 2, 0]}
	if not extras.is_empty():
		l["extras"] = extras
	return l


func _space_lights(root: Node3D, tier: SpaceLights.Tier) -> SpaceLights:
	var lights := SpaceLights.new()
	lights.environment = _look
	var cam := Camera3D.new()
	add_child_autofree(cam)
	lights.camera = cam
	add_child_autofree(lights)
	lights.set_quality(tier)
	lights.add(root)
	lights._pick()
	return lights


func test_lamps_take_their_energy_and_extras() -> void:
	var root := await _lamps([_point(0, {"ws:flicker": 0.5, "ws:pulse": 2.0})])
	var lights := _space_lights(root, SpaceLights.Tier.HIGH)
	assert_eq(lights.lamps.size(), 1)
	var lamp: SpaceLights.Lamp = lights.lamps[0]
	assert_almost_eq(lamp.energy, 2.0, 0.001, "candela back to the kit's energy")
	assert_almost_eq(lamp.flicker, 0.5, 0.001)
	assert_almost_eq(lamp.pulse, 2.0, 0.001)
	assert_true(lamp.light.distance_fade_enabled)
	lights._process(0.1)
	assert_between(lamp.light.light_energy, 0.5, 2.0, "flicker and pulse only dim it")
	lights.add(root)
	assert_eq(lights.lamps.size(), 1, "a light is taken once")


func test_quality_decides_how_many_lamps_are_lit() -> void:
	var many: Array = []
	for i in 20:
		many.append(_point(float(i)))
	var root := await _lamps(many)
	var lights := _space_lights(root, SpaceLights.Tier.LOW)
	assert_eq(lights.lit(), 8, "Low: the nearest 8")
	assert_true((root.find_child("Lamp0", true, false) as Light3D).visible, "the nearest is lit")
	assert_false((root.find_child("Lamp19", true, false) as Light3D).visible, "the farthest is not")
	lights.set_quality(SpaceLights.Tier.MID)
	lights._pick()
	assert_eq(lights.lit(), 16)
	assert_true(_world.environment.glow_enabled, "bloom from Medium")
	lights.set_quality(SpaceLights.Tier.HIGH)
	lights._pick()
	assert_eq(lights.lit(), 20, "High: all")
	lights.set_quality(SpaceLights.Tier.LOW)
	assert_false(_world.environment.glow_enabled, "no bloom on Low")


func test_night_lamps_follow_the_dark() -> void:
	var root := await _lamps([_point(0, {"ws:night_only": true}), _point(1)])
	var lights := _space_lights(root, SpaceLights.Tier.HIGH)
	assert_eq(lights.lit(), 1, "by day only the plain lamp")
	_look.darkness_changed.connect(lights.set_darkness)
	_look._set_darkness(1.0)
	lights._process(0.01)
	assert_eq(lights.lit(), 2, "at night both")
	assert_almost_eq(lights.lamps[0].light.light_energy, 2.0, 0.01)


func test_only_asked_spots_cast_shadows_and_only_on_high() -> void:
	var spot := {"type": "spot", "intensity": 10.0, "range": 6.0, "spot": {"outerConeAngle": 0.5}}
	var root := await _lamps([
		{"light": spot, "at": [0, 3, 0], "extras": {"ws:shadow": true}, "name": "A"},
		{"light": spot, "at": [1, 3, 0], "extras": {"ws:shadow": true}, "name": "B"},
		{"light": spot, "at": [2, 3, 0], "extras": {"ws:shadow": true}, "name": "C"},
		{"light": spot, "at": [3, 3, 0], "name": "D"},
		_point(4, {"ws:shadow": true}),
	])
	var lights := _space_lights(root, SpaceLights.Tier.HIGH)
	var shadowed: Array = []
	for lamp in lights.lamps:
		if lamp.light.shadow_enabled:
			shadowed.append(String(lamp.light.name))
	assert_eq(shadowed, ["A", "B"], "the nearest two spots that ask")
	lights.set_quality(SpaceLights.Tier.MID)
	lights._pick()
	for lamp in lights.lamps:
		assert_false(lamp.light.shadow_enabled, "no shadows below High")


func test_closing_the_space_forgets_the_lamps() -> void:
	var root := await _lamps([_point(0)])
	var lights := _space_lights(root, SpaceLights.Tier.MID)
	lights.clear()
	assert_eq(lights.lamps.size(), 0)
	assert_false(lights.is_processing())


func test_the_plaza_has_water_and_lamps_and_the_gallery_spotlights() -> void:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.plaza_glb())
	assert_true(r.ok(), r.message)
	add_child_autofree(r.root)
	var w := WaterSurfaces.new()
	assert_true(w.add(r.root), "the fountain's water is recorded")
	assert_gt(w.surface_at(Vector3(2.0, 0.25, 0.0)), -1, "the pool, by the fountain's column")
	var lights := _space_lights(r.root, SpaceLights.Tier.HIGH)
	var night := 0
	var switched := 0
	for lamp in lights.lamps:
		if String(lamp.light.name).begins_with("fountain_light"):
			switched += 1  # the fountain switch's lights (logic), lit by day too
			assert_false(lamp.night_only)
		else:
			night += 1 if lamp.night_only else 0
	assert_eq(switched, 2, "the fountain's two logic lights")
	assert_eq(night, lights.lamps.size() - switched, "every plaza street lamp waits for dusk")
	assert_gt(lights.lamps.size(), 20)
	var g: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.gallery_glb())
	assert_true(g.ok(), g.message)
	add_child_autofree(g.root)
	assert_eq(g.root.find_children("*", "SpotLight3D", true, false).size(), 12, "one spotlight a painting")
