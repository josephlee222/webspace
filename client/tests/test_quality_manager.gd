extends GutTest
## M5.5 / M5.9: QualityManager lowers and raises the 3D render scale from
## frame times, applies tier settings, and caps at 30 fps when hot.

var _qm: QualityManager
var _vp: SubViewport
var _thermal := Thermal.State.UNKNOWN


func before_each() -> void:
	_vp = SubViewport.new()
	add_child_autofree(_vp)
	_qm = QualityManager.new()
	_qm.target_viewport = _vp
	_qm.thermal_source = func() -> Thermal.State: return _thermal
	add_child_autofree(_qm)
	_qm.set_process(false)  # frame times come from the test
	_qm.setup(QualityManager.Tier.LOW)


func after_each() -> void:
	Engine.max_fps = 0


func _frames(ms: float, seconds: float) -> void:
	for i in int(seconds * 1000.0 / ms):
		_qm.push_frame_time(ms)


func test_tier_settings() -> void:
	assert_eq(_qm.min_scale(), 0.6)
	assert_eq(_vp.mesh_lod_threshold, 4.0)
	assert_eq(_vp.msaa_3d, Viewport.MSAA_DISABLED)
	_qm.setup(QualityManager.Tier.HIGH)
	assert_eq(_vp.mesh_lod_threshold, 1.0)
	assert_eq(QualityManager.detect_tier(), QualityManager.Tier.HIGH, "desktop test runner")


func test_slow_frames_lower_the_scale_to_the_floor() -> void:
	watch_signals(_qm)
	_frames(25.0, 0.75)  # one slow window
	assert_almost_eq(_qm.render_scale, 0.9, 0.001)
	assert_almost_eq(_vp.scaling_3d_scale, 0.9, 0.001)
	assert_signal_emitted_with_parameters(_qm, "render_scale_changed", [0.9])
	_frames(25.0, 10.0)
	assert_almost_eq(_qm.render_scale, 0.6, 0.001, "stops at the LOW tier floor")


func test_fast_frames_raise_it_slowly_after_a_drop() -> void:
	_frames(25.0, 0.75)
	assert_almost_eq(_qm.render_scale, 0.9, 0.001)
	_frames(16.0, 10.0)
	assert_almost_eq(_qm.render_scale, 0.9, 0.001, "waits 12 s after a drop")
	_frames(16.0, 3.0)
	assert_almost_eq(_qm.render_scale, 0.95, 0.001)
	_frames(16.0, 4.5)
	assert_almost_eq(_qm.render_scale, 1.0, 0.001, "then 0.05 every 4 s, up to 1.0")
	_frames(16.0, 10.0)
	assert_almost_eq(_qm.render_scale, 1.0, 0.001)


func test_frames_just_over_target_hold_steady() -> void:
	_frames(17.5, 20.0)  # 5% over 16.7 ms: neither slow nor fast
	assert_almost_eq(_qm.render_scale, 1.0, 0.001)


func test_hot_device_caps_at_30_fps() -> void:
	watch_signals(_qm)
	_qm.apply_thermal(Thermal.State.SERIOUS)
	assert_eq(Engine.max_fps, 30)
	assert_eq(_qm.fps_cap, 30)
	assert_almost_eq(_qm.target_ms(), 33.33, 0.01)
	assert_signal_emitted_with_parameters(_qm, "fps_cap_changed", [30])
	_frames(33.0, 3.0)
	assert_almost_eq(_qm.render_scale, 1.0, 0.001, "33 ms is on target at 30 fps")
	_qm.apply_thermal(Thermal.State.UNKNOWN)
	assert_eq(Engine.max_fps, 30, "unknown keeps the cap")
	_qm.apply_thermal(Thermal.State.FAIR)
	assert_eq(Engine.max_fps, 0, "cooled down")


func test_thermal_is_polled_in_process() -> void:
	_thermal = Thermal.State.CRITICAL
	_qm._process(0.016)
	assert_eq(_qm.fps_cap, 30)


func test_shadow_distance_per_tier() -> void:
	var root := Node3D.new()
	var sun := DirectionalLight3D.new()
	sun.directional_shadow_max_distance = 200.0
	root.add_child(sun)
	_qm.apply_to_scene(root)
	assert_eq(sun.directional_shadow_max_distance, 40.0)
	root.free()


func test_android_thermal_mapping() -> void:
	assert_eq(Thermal.from_android(-1), Thermal.State.UNKNOWN)
	assert_eq(Thermal.from_android(0), Thermal.State.NOMINAL)
	assert_eq(Thermal.from_android(2), Thermal.State.FAIR)
	assert_eq(Thermal.from_android(3), Thermal.State.SERIOUS)
	assert_eq(Thermal.from_android(6), Thermal.State.CRITICAL)
	assert_eq(Thermal.state(), Thermal.State.UNKNOWN, "desktop reports nothing")


func test_texture_streaming_setting_round_trips() -> void:
	var path := "user://test_settings.cfg"
	DirAccess.remove_absolute(path)
	assert_eq(UserSettings.set_texture_streaming(true, path), OK)
	var cfg := ConfigFile.new()
	assert_eq(cfg.load(path), OK)
	assert_eq(cfg.get_value("rendering", "textures/streaming/enabled"), true)
	assert_eq(ProjectSettings.get_setting("application/config/project_settings_override"), UserSettings.PATH)
	DirAccess.remove_absolute(path)
