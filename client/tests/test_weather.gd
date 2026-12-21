extends GutTest
## environment.weather (0.4.0 M24-B): rain round the camera, sized per
## quality tier; wet ground; the globals shaders read; Reduce motion.

var _w: SpaceWeather


func before_each() -> void:
	_w = SpaceWeather.new()
	add_child_autofree(_w)


func test_rain_and_wet_from_a_look() -> void:
	_w.apply({"weather": {"rain": 0.5, "wind": 10, "wind_yaw": 90}})
	assert_eq(_w.rain, 0.5)
	assert_eq(_w.wet, 0.5, "rain wets the ground unless told otherwise")
	assert_almost_eq(_w.wind.x, -10.0, 0.001, "the wind blows towards wind_yaw")
	assert_eq(_w.drops(), int(SpaceWeather.DROPS[SpaceWeather.Tier.HIGH] * 0.5))
	var rain := _w.get_node("Rain") as GPUParticles3D
	assert_true(rain.emitting)
	assert_lt((rain.process_material as ParticleProcessMaterial).direction.x, 0.0, "slanted by the wind")
	assert_true(_w.is_processing(), "follows the camera")
	_w.apply({"weather": {"wet": 0.8}})
	assert_eq([_w.rain, _w.wet, _w.drops()], [0.0, 0.8, 0], "wet streets after the rain")
	assert_false(rain.visible)
	_w.apply({"weather": {"rain": 7}})
	assert_eq(_w.rain, 1.0, "clamped")


func test_drops_per_tier() -> void:
	_w.apply({"weather": {"rain": 1.0}})
	_w.set_tier(SpaceWeather.Tier.LOW)
	assert_eq(_w.drops(), 0, "no drops on Low")
	_w.set_tier(SpaceWeather.Tier.MID)
	assert_eq(_w.drops(), SpaceWeather.DROPS[SpaceWeather.Tier.MID])


func test_reduce_motion_holds_the_rain() -> void:
	_w.apply({"weather": {"rain": 1.0}})
	_w.set_still(true)
	assert_eq(_w.drops(), 0)
	assert_eq(_w.wet, 1.0, "the wet look stays")
	_w.set_still(false)
	assert_gt(_w.drops(), 0)


func test_wet_ground_lowers_roughness_once() -> void:
	_w.apply({"weather": {"wet": 1.0}})
	var root := Node3D.new()
	add_child_autofree(root)
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	var m := StandardMaterial3D.new()
	m.roughness = 0.9
	mi.material_override = m
	root.add_child(mi)
	var glass := MeshInstance3D.new()
	glass.mesh = BoxMesh.new()
	var g := StandardMaterial3D.new()
	g.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.material_override = g
	root.add_child(glass)
	_w.apply_to_scene(root)
	_w.apply_to_scene(root)
	assert_almost_eq(m.roughness, 0.9 * SpaceWeather.WET_ROUGHNESS, 0.001, "wet once, not twice")
	assert_eq(g.roughness, 1.0, "see-through materials stay")


func test_reset_dries_everything() -> void:
	_w.apply({"weather": {"rain": 1.0}})
	_w.reset()
	assert_eq([_w.rain, _w.wet, _w.drops()], [0.0, 0.0, 0])


func test_rain_loop_is_seamless() -> void:
	var s := RainSound.make()
	assert_eq(s.loop_mode, AudioStreamWAV.LOOP_FORWARD)
	assert_gt(s.data.size(), 0)
	var d := s.data
	var first := d.decode_s16(0)
	var last := d.decode_s16(d.size() - 2)
	assert_lt(absi(first - last), 4000, "the end runs into the start")
	assert_eq(RainSound.ready(), s, "made once")
